defmodule Kanban.Metrics.ThroughputRollupWorkerTest do
  # Not async: Throughput.refresh_days/2 takes a global advisory lock that the
  # sandbox holds until the test ends.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Metrics.DailyThroughput
  alias Kanban.Metrics.ThroughputRollupWorker
  alias Kanban.Repo

  setup do
    user = user_fixture()
    board = board_fixture(user)
    %{user: user, board: board, column: column_fixture(board)}
  end

  defp completed!(column, completed_at) do
    column
    |> task_fixture()
    |> Ecto.Changeset.change(completed_at: completed_at)
    |> Repo.update!()
  end

  defp stored_days do
    from(d in DailyThroughput, order_by: d.day, select: {d.day, d.completed_count})
    |> Repo.all()
  end

  describe "cron configuration" do
    test "the worker is registered in the Oban cron crontab" do
      plugins = :kanban |> Application.fetch_env!(Oban) |> Keyword.fetch!(:plugins)
      {Oban.Plugins.Cron, opts} = List.keyfind(plugins, Oban.Plugins.Cron, 0)

      assert {"19 0 * * *", ThroughputRollupWorker} in Keyword.fetch!(opts, :crontab)

      assert {"41 0 * * 0", ThroughputRollupWorker, args: %{"mode" => "resync"}} in Keyword.fetch!(
               opts,
               :crontab
             )

      assert ThroughputRollupWorker.__opts__()[:queue] == :maintenance
    end
  end

  describe "nightly run" do
    test "the nightly run refreshes the last three complete UTC days", ctx do
      completed!(ctx.column, ~U[2026-11-28 12:00:00Z])
      completed!(ctx.column, ~U[2026-11-29 00:00:00Z])
      completed!(ctx.column, ~U[2026-11-30 12:00:00Z])
      completed!(ctx.column, ~U[2026-12-01 23:59:59Z])
      completed!(ctx.column, ~U[2026-12-02 00:10:00Z])

      # A stale count inside the window is corrected.
      Repo.insert!(%DailyThroughput{
        board_id: ctx.board.id,
        day: ~D[2026-11-30],
        completed_count: 7
      })

      assert :ok = perform_job(ThroughputRollupWorker, %{"now" => "2026-12-02T00:19:00Z"})

      assert stored_days() == [
               {~D[2026-11-29], 1},
               {~D[2026-11-30], 1},
               {~D[2026-12-01], 1}
             ]
    end

    test "a cron run with empty args refreshes the days before today", ctx do
      yesterday = Date.add(Date.utc_today(), -1)
      completed!(ctx.column, DateTime.new!(yesterday, ~T[12:00:00], "Etc/UTC"))

      assert :ok = perform_job(ThroughputRollupWorker, %{})
      assert stored_days() == [{yesterday, 1}]
    end
  end

  describe "backfill" do
    test "a backfill job processes at most 30 days and enqueues the next chunk until the earliest completion",
         ctx do
      # 2026-06-01 is the first day of the 30-day chunk ending 2026-06-30;
      # 2026-05-31 is the last day of the next chunk.
      completed!(ctx.column, ~U[2026-06-01 08:00:00Z])
      completed!(ctx.column, ~U[2026-05-31 08:00:00Z])

      assert :ok =
               perform_job(ThroughputRollupWorker, %{"mode" => "backfill", "to" => "2026-06-30"})

      assert stored_days() == [{~D[2026-06-01], 1}]

      assert_enqueued(
        worker: ThroughputRollupWorker,
        args: %{"mode" => "backfill", "to" => "2026-05-31"}
      )

      assert :ok =
               perform_job(ThroughputRollupWorker, %{"mode" => "backfill", "to" => "2026-05-31"})

      assert stored_days() == [{~D[2026-05-31], 1}, {~D[2026-06-01], 1}]
      refute_enqueued(worker: ThroughputRollupWorker, args: %{"to" => "2026-05-01"})
    end

    test "the chunk that ends a chain enqueues a forecast recompute for every active target",
         ctx do
      target = delivery_target_fixture(ctx.user)
      completed!(ctx.column, ~U[2026-06-01 08:00:00Z])
      completed!(ctx.column, ~U[2026-05-31 08:00:00Z])

      assert :ok =
               perform_job(ThroughputRollupWorker, %{"mode" => "backfill", "to" => "2026-06-30"})

      refute_enqueued(worker: Kanban.Forecasts.Worker)

      assert :ok =
               perform_job(ThroughputRollupWorker, %{"mode" => "backfill", "to" => "2026-05-31"})

      assert_enqueued(
        worker: Kanban.Forecasts.Worker,
        args: %{"kind" => "target", "id" => target.id}
      )
    end

    test "insert_deploy_backfill/2 inserts the first chunk ending yesterday through the repo",
         ctx do
      completed!(ctx.column, ~U[2026-06-01 08:00:00Z])

      assert {:ok, %Oban.Job{}} =
               ThroughputRollupWorker.insert_deploy_backfill(Repo, ~D[2026-12-04])

      assert_enqueued(
        worker: ThroughputRollupWorker,
        queue: :maintenance,
        args: %{"mode" => "backfill", "to" => "2026-12-03"}
      )
    end

    test "insert_deploy_backfill/2 skips a database with no completed task" do
      assert ThroughputRollupWorker.insert_deploy_backfill(Repo, ~D[2026-12-04]) == :skipped
      refute_enqueued(worker: ThroughputRollupWorker)
    end

    test "the deploy migration has run and calls insert_deploy_backfill/2" do
      assert 20_261_204_000_000 in Ecto.Migrator.migrated_versions(Repo)

      source =
        File.read!("priv/repo/migrations/20261204000000_enqueue_throughput_backfill.exs")

      assert source =~ "ThroughputRollupWorker.insert_deploy_backfill(repo())"
      assert source =~ "def down, do: :ok"
    end

    test "a backfill with no completions enqueues nothing" do
      assert :ok =
               perform_job(ThroughputRollupWorker, %{"mode" => "backfill", "to" => "2026-06-30"})

      assert stored_days() == []
      refute_enqueued(worker: ThroughputRollupWorker)
    end

    test "a backfill with an invalid date is cancelled" do
      assert {:cancel, :invalid_to} =
               perform_job(ThroughputRollupWorker, %{"mode" => "backfill", "to" => "not-a-date"})

      assert {:cancel, :invalid_to} =
               perform_job(ThroughputRollupWorker, %{"mode" => "backfill", "to" => 20_260_630})

      refute_enqueued(worker: ThroughputRollupWorker)
    end

    test "enqueue_backfill/1 inserts the first chunk" do
      assert {:ok, _job} = ThroughputRollupWorker.enqueue_backfill(~D[2026-06-30])

      assert_enqueued(
        worker: ThroughputRollupWorker,
        queue: :maintenance,
        args: %{"mode" => "backfill", "to" => "2026-06-30"}
      )
    end

    test "enqueue_backfill/0 starts from yesterday" do
      assert {:ok, _job} = ThroughputRollupWorker.enqueue_backfill()
      yesterday = Date.utc_today() |> Date.add(-1) |> Date.to_iso8601()

      assert_enqueued(
        worker: ThroughputRollupWorker,
        args: %{"mode" => "backfill", "to" => yesterday}
      )
    end

    test "a backfill whose to is after yesterday starts from yesterday", ctx do
      completed!(ctx.column, ~U[2026-12-01 08:00:00Z])
      completed!(ctx.column, ~U[2026-12-02 00:05:00Z])

      assert :ok =
               perform_job(ThroughputRollupWorker, %{
                 "mode" => "backfill",
                 "to" => "2027-03-01",
                 "now" => "2026-12-02T09:00:00Z"
               })

      # Today's partial count is never stored, and the chain does not walk
      # back through empty future chunks.
      assert stored_days() == [{~D[2026-12-01], 1}]
      refute_enqueued(worker: ThroughputRollupWorker)
    end

    test "a floor stops the chain once the chunk covers it", ctx do
      completed!(ctx.column, ~U[2026-01-01 08:00:00Z])

      assert :ok =
               perform_job(ThroughputRollupWorker, %{
                 "mode" => "backfill",
                 "to" => "2026-06-30",
                 "floor" => "2026-06-01"
               })

      refute_enqueued(worker: ThroughputRollupWorker)

      assert :ok =
               perform_job(ThroughputRollupWorker, %{
                 "mode" => "backfill",
                 "to" => "2026-06-30",
                 "floor" => "2026-05-31"
               })

      assert_enqueued(
        worker: ThroughputRollupWorker,
        args: %{"mode" => "backfill", "to" => "2026-05-31", "floor" => "2026-05-31"}
      )
    end

    test "a backfill with an invalid floor is cancelled" do
      assert {:cancel, :invalid_floor} =
               perform_job(ThroughputRollupWorker, %{
                 "mode" => "backfill",
                 "to" => "2026-06-30",
                 "floor" => "June"
               })

      assert {:cancel, :invalid_floor} =
               perform_job(ThroughputRollupWorker, %{
                 "mode" => "backfill",
                 "to" => "2026-06-30",
                 "floor" => 20_260_601
               })

      assert stored_days() == []
      refute_enqueued(worker: ThroughputRollupWorker)
    end

    test "enqueue_backfill/2 carries the floor" do
      assert {:ok, _job} = ThroughputRollupWorker.enqueue_backfill(~D[2026-06-30], ~D[2026-04-02])

      assert_enqueued(
        worker: ThroughputRollupWorker,
        args: %{"mode" => "backfill", "to" => "2026-06-30", "floor" => "2026-04-02"}
      )
    end
  end

  describe "weekly resync" do
    test "a resync starts a backfill over the last 90 complete days", ctx do
      completed!(ctx.column, ~U[2026-12-01 08:00:00Z])

      assert :ok =
               perform_job(ThroughputRollupWorker, %{
                 "mode" => "resync",
                 "now" => "2026-12-06T00:41:00Z"
               })

      # It only enqueues; the chunks do the refreshing.
      assert stored_days() == []

      assert [job] = all_enqueued(worker: ThroughputRollupWorker)

      assert job.args == %{
               "mode" => "backfill",
               "to" => "2026-12-05",
               "floor" => "2026-09-07"
             }
    end

    test "a resync chain corrects a stale day older than the nightly window", ctx do
      completed!(ctx.column, ~U[2026-10-01 08:00:00Z])

      Repo.insert!(%DailyThroughput{
        board_id: ctx.board.id,
        day: ~D[2026-10-02],
        completed_count: 4
      })

      now = "2026-12-06T00:41:00Z"
      assert :ok = perform_job(ThroughputRollupWorker, %{"mode" => "resync", "now" => now})

      run_chain(now)

      assert stored_days() == [{~D[2026-10-01], 1}]
    end
  end

  describe "some boards only" do
    defp boards_args(board_ids, from, to, extra \\ %{}),
      do:
        Map.merge(
          %{"mode" => "boards", "board_ids" => board_ids, "from" => from, "to" => to},
          extra
        )

    test "rebuilds the days of the given boards in one job, however long the range", ctx do
      other = ctx.user |> board_fixture() |> column_fixture()
      completed!(ctx.column, ~U[2019-01-15 12:00:00Z])
      completed!(ctx.column, ~U[2026-11-30 12:00:00Z])
      completed!(other, ~U[2026-11-30 12:00:00Z])

      assert :ok =
               perform_job(
                 ThroughputRollupWorker,
                 boards_args([ctx.board.id], "2019-01-15", "2026-11-30")
               )

      assert stored_days() == [{~D[2019-01-15], 1}, {~D[2026-11-30], 1}]
      refute_enqueued(worker: ThroughputRollupWorker)
    end

    test "never stores today, whatever to says", ctx do
      completed!(ctx.column, ~U[2026-12-01 12:00:00Z])
      completed!(ctx.column, ~U[2026-12-02 00:10:00Z])

      assert :ok =
               perform_job(
                 ThroughputRollupWorker,
                 boards_args([ctx.board.id], "2026-12-01", "2026-12-05", %{
                   "now" => "2026-12-02T09:00:00Z"
                 })
               )

      assert stored_days() == [{~D[2026-12-01], 1}]
    end

    test "then recomputes the forecasts of the boards' own targets only", ctx do
      target = delivery_target_fixture(ctx.user)
      elsewhere = delivery_target_fixture(ctx.user)

      ctx.column
      |> task_fixture(%{type: :goal})
      |> Ecto.Changeset.change(target_id: target.id)
      |> Repo.update!()

      assert :ok =
               perform_job(
                 ThroughputRollupWorker,
                 boards_args([ctx.board.id], "2026-06-01", "2026-06-30")
               )

      assert [%{args: %{"kind" => "target", "id" => id}}] =
               all_enqueued(worker: Kanban.Forecasts.Worker)

      assert id == target.id and id != elsewhere.id
    end

    test "is cancelled without valid board ids and days", ctx do
      completed!(ctx.column, ~U[2026-06-01 08:00:00Z])
      id = ctx.board.id

      for {args, reason} <- [
            {boards_args([], "2026-06-01", "2026-06-30"), :invalid_board_ids},
            {boards_args(nil, "2026-06-01", "2026-06-30"), :invalid_board_ids},
            {boards_args([id, "#{id}"], "2026-06-01", "2026-06-30"), :invalid_board_ids},
            {boards_args([id], "2026-06-31", "2026-06-30"), :invalid_from},
            {boards_args([id], nil, "2026-06-30"), :invalid_from},
            {boards_args([id], "2026-06-01", "June"), :invalid_to},
            {boards_args([id], "2026-06-02", "2026-06-01"), :invalid_range}
          ] do
        assert {:cancel, ^reason} = perform_job(ThroughputRollupWorker, args)
      end

      assert stored_days() == []
    end

    test "enqueue_boards/3 inserts one waiting job of ids and dates only", ctx do
      id = ctx.board.id

      assert {:ok, %Oban.Job{conflict?: false} = job} =
               ThroughputRollupWorker.enqueue_boards(
                 [id + 1, id, id],
                 ~D[2026-06-01],
                 ~D[2026-06-30]
               )

      assert Repo.reload!(job).args == boards_args([id, id + 1], "2026-06-01", "2026-06-30")
      assert {job.queue, job.max_attempts} == {"maintenance", 3}

      assert {:ok, %Oban.Job{conflict?: true}} =
               ThroughputRollupWorker.enqueue_boards([id, id + 1], ~D[2026-06-01], ~D[2026-06-30])

      # One that already runs read the tasks before this change.
      job |> Ecto.Changeset.change(state: "executing") |> Repo.update!()

      assert {:ok, %Oban.Job{conflict?: false}} =
               ThroughputRollupWorker.enqueue_boards([id, id + 1], ~D[2026-06-01], ~D[2026-06-30])
    end
  end

  describe "unrecognised args" do
    test "an unknown mode is cancelled without refreshing", ctx do
      yesterday = Date.add(Date.utc_today(), -1)
      completed!(ctx.column, DateTime.new!(yesterday, ~T[12:00:00], "Etc/UTC"))

      assert {:cancel, :unknown_mode} =
               perform_job(ThroughputRollupWorker, %{"mode" => "backfil", "to" => "2026-06-30"})

      assert {:cancel, :unknown_mode} =
               perform_job(ThroughputRollupWorker, %{"to" => "2026-06-30"})

      assert stored_days() == []
      refute_enqueued(worker: ThroughputRollupWorker)
    end
  end

  # Runs every enqueued backfill chunk, in order, until none is left.
  defp run_chain(now) do
    case all_enqueued(worker: ThroughputRollupWorker) do
      [] ->
        :ok

      [job | _rest] ->
        Repo.delete!(job)
        assert :ok = perform_job(ThroughputRollupWorker, Map.put(job.args, "now", now))
        run_chain(now)
    end
  end
end
