defmodule Kanban.Imports.ThroughputRefreshTest do
  @moduledoc """
  The daily throughput rollup after a Jira import and its undo: what is
  enqueued, over which days and boards, and what the counts come to.

  Not async: feature flags are global, and a refresh takes a global advisory
  lock that the sandbox holds until the test ends.
  """
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ImportsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TargetsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags
  alias Kanban.Forecasts
  alias Kanban.Imports
  alias Kanban.Imports.Importing
  alias Kanban.Imports.Run
  alias Kanban.Imports.RunBoard
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.ThroughputRefresh
  alias Kanban.Imports.Workers.ImportWorker
  alias Kanban.Metrics.DailyThroughput
  alias Kanban.Metrics.Throughput
  alias Kanban.Metrics.ThroughputRollupWorker
  alias Kanban.Tasks.Task

  @oldest ~D[2024-03-05]
  @newer ~D[2025-06-10]

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    workspace = org_workspace_fixture(organization)
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)

    %{
      organization: organization,
      admin: admin,
      scope: Scope.for_user(admin),
      workspace: workspace,
      connection: connection_fixture(workspace, admin)
    }
  end

  # -- helpers -----------------------------------------------------------------

  # An issue in Done since `day`, at the last second of it, created before.
  defp done(key, day, overrides \\ []) do
    jira_item(
      key,
      [
        status: jira_status(:done),
        created_at: ~U[2023-01-02 09:00:00Z],
        resolved_at: DateTime.new!(day, ~T[23:59:59], "Etc/UTC")
      ] ++ overrides
    )
  end

  defp doing(key), do: jira_item(key, status: jira_status(:in_progress))

  # PROJ holds the oldest done issue and two of one later day, one of them
  # under an epic closed long before it, OPS one done issue, and WEB none.
  defp done_items do
    [
      jira_epic("PROJ-1", jira_status(:done),
        created_at: ~U[2022-01-02 09:00:00Z],
        resolved_at: ~U[2022-05-05 10:00:00Z]
      ),
      done("PROJ-2", @oldest),
      done("PROJ-3", @newer, jira_under("PROJ-1")),
      done("PROJ-4", @newer),
      doing("PROJ-5"),
      done("OPS-1", @newer),
      doing("WEB-1")
    ]
  end

  # A run that has started importing `items`, one job per project queued.
  defp importing_run(ctx, items) do
    keys = items |> Enum.map(& &1.container_ref) |> Enum.uniq()

    run =
      run_fixture(ctx.workspace, %{
        status: :fetched,
        connection_id: ctx.connection.id,
        created_by_id: ctx.admin.id,
        scope: %{"projects" => keys, "epics" => [], "closed_work" => "all"}
      })

    stage_full_items(run, items)
    {:ok, importing} = Imports.start_import(ctx.scope, run)
    {importing, keys}
  end

  defp write!(run, key),
    do: :ok = perform_job(ImportWorker, %{run_id: run.id, container_key: key})

  defp imported_run(ctx, items) do
    {run, keys} = importing_run(ctx, items)
    Enum.each(keys, &write!(run, &1))
    %Run{status: :imported} = Repo.reload!(run)
  end

  # The run's board for each Jira project key.
  defp boards(run) do
    from(b in RunBoard, where: b.run_id == ^run.id, select: {b.container_key, b.board_id})
    |> Repo.all()
    |> Map.new()
  end

  defp linked_task(run, key) do
    from(l in TaskLink, join: t in assoc(l, :task), where: l.run_id == ^run.id and l.key == ^key)
    |> select([_l, t], t)
    |> Repo.one!()
  end

  defp yesterday, do: Date.add(Date.utc_today(), -1)

  defp refresh_jobs, do: all_enqueued(worker: ThroughputRollupWorker)

  # Runs the waiting refreshes, as the maintenance queue would.
  defp drain, do: Oban.drain_queue(queue: :maintenance)

  defp counts(board_id) do
    from(d in DailyThroughput,
      where: d.board_id == ^board_id,
      order_by: d.day,
      select: {d.day, d.completed_count}
    )
    |> Repo.all()
  end

  # -- import ------------------------------------------------------------------

  describe "after an import" do
    test "Throughput includes imported work", ctx do
      run = imported_run(ctx, done_items())
      %{"PROJ" => proj, "OPS" => ops, "WEB" => web} = boards(run)

      assert counts(proj) == []
      assert %{success: 1, failure: 0} = drain()

      # The epic is a goal, so its 2022 completion is never counted.
      assert counts(proj) == [{@oldest, 1}, {@newer, 2}]

      assert Throughput.daily_counts_by_board([proj, ops, web], @newer, Date.add(@newer, 1)) ==
               %{proj => [2, 0], ops => [1, 0], web => [0, 0]}
    end

    test "Rollup enqueued with the range", ctx do
      {run, ["PROJ", "OPS", "WEB"]} = importing_run(ctx, done_items())

      write!(run, "PROJ")
      write!(run, "OPS")
      assert refresh_jobs() == []

      write!(run, "WEB")
      %{"PROJ" => proj, "OPS" => ops} = boards(run)

      # One job for the run, its boards with done work only, and nothing but
      # ids and dates in its args. WEB has no done work, and the older epic is
      # a goal, so neither widens it.
      assert [%{args: args, max_attempts: 3}] = refresh_jobs()

      assert args == %{
               "mode" => "boards",
               "board_ids" => Enum.sort([proj, ops]),
               "from" => "2024-03-05",
               "to" => Date.to_iso8601(yesterday())
             }
    end

    test "other boards keep their stored counts", ctx do
      other = board_fixture(ctx.admin)
      Repo.insert!(%DailyThroughput{board_id: other.id, day: @oldest, completed_count: 9})

      imported_run(ctx, done_items())
      assert %{success: 1} = drain()

      assert counts(other.id) == [{@oldest, 9}]
    end

    test "An import with no done work enqueues nothing", ctx do
      imported_run(ctx, [
        jira_epic("PROJ-1", jira_status(:in_progress)),
        doing("PROJ-5"),
        doing("WEB-1")
      ])

      assert refresh_jobs() == []
      assert all_enqueued(worker: Forecasts.Worker) == []
    end

    test "done work of yesterday is refreshed, and today's is left to the nightly run", ctx do
      run = imported_run(ctx, [done("PROJ-1", yesterday())])
      day = Date.to_iso8601(yesterday())

      assert [%{args: %{"from" => ^day, "to" => ^day}}] = refresh_jobs()

      Repo.delete_all(Oban.Job)
      task = linked_task(run, "PROJ-1")
      task |> Ecto.Changeset.change(completed_at: DateTime.utc_now(:second)) |> Repo.update!()

      assert ThroughputRefresh.enqueue(run) == :ok
      assert refresh_jobs() == []
    end

    test "a run with a failed board refreshes the boards it did write", ctx do
      {run, _keys} = importing_run(ctx, done_items())
      write!(run, "PROJ")
      write!(run, "WEB")

      assert Importing.record(run, "OPS", {:fail, "write_failed"}) == :imported

      proj = boards(run)["PROJ"]
      assert [%{args: %{"board_ids" => [^proj], "from" => "2024-03-05"}}] = refresh_jobs()
    end
  end

  # -- undo --------------------------------------------------------------------

  describe "after an undo" do
    setup ctx do
      run = imported_run(ctx, done_items())
      %{success: 1} = drain()
      Repo.delete_all(Oban.Job)
      %{run: run, boards: boards(run)}
    end

    test "Undo refreshes", ctx do
      %{"PROJ" => proj, "OPS" => ops} = ctx.boards
      assert counts(proj) == [{@oldest, 1}, {@newer, 2}]

      assert {:ok, %Run{status: :undone}} = Imports.undo_run(ctx.scope, ctx.run)

      # The counts went with the boards.
      assert Throughput.daily_counts_by_board([proj, ops], @oldest, @oldest) ==
               %{proj => [0], ops => [0]}

      assert [%{args: %{"mode" => "boards", "from" => "2024-03-05"}}] = refresh_jobs()
      assert %{success: 1, failure: 0} = drain()
      assert counts(proj) == []
      assert counts(ops) == []
    end

    test "counts a task moved to another board there, where it stays", ctx do
      %{"OPS" => ops} = ctx.boards
      kept = board_fixture(ctx.admin, %{workspace_id: ctx.workspace.id})
      column = column_fixture(kept)

      from(t in Task, where: t.id == ^linked_task(ctx.run, "PROJ-2").id)
      |> Repo.update_all(set: [column_id: column.id])

      {:ok, %{confirm_name: name}} = Imports.undo_preview(ctx.scope, ctx.run)
      assert {:ok, _undone} = Imports.undo_run(ctx.scope, ctx.run, confirm_name: name)

      assert [%{args: %{"board_ids" => board_ids}}] = refresh_jobs()
      assert kept.id in board_ids and ops in board_ids
      assert %{success: 1} = drain()
      assert counts(kept.id) == [{@oldest, 1}]
    end

    test "recomputes the forecasts of the targets that had a goal on its boards", ctx do
      target = delivery_target_fixture(ctx.admin)
      untouched = delivery_target_fixture(ctx.admin)

      from(t in Task, where: t.id == ^linked_task(ctx.run, "PROJ-1").id)
      |> Repo.update_all(set: [target_id: target.id])

      assert {:ok, _undone} = Imports.undo_run(ctx.scope, ctx.run)

      assert_enqueued(worker: Forecasts.Worker, args: %{"kind" => "target", "id" => target.id})

      refute_enqueued(
        worker: Forecasts.Worker,
        args: %{"kind" => "target", "id" => untouched.id}
      )
    end

    test "a refused undo enqueues nothing", ctx do
      target = delivery_target_fixture(ctx.admin)

      from(t in Task, where: t.id == ^linked_task(ctx.run, "PROJ-1").id)
      |> Repo.update_all(set: [target_id: target.id])

      legal_hold_fixture(ctx.organization, ctx.admin,
        scope_type: :board,
        scope_id: ctx.boards["WEB"]
      )

      assert Imports.undo_run(ctx.scope, ctx.run) == {:error, :legal_hold}
      assert refresh_jobs() == []
      assert all_enqueued(worker: Forecasts.Worker) == []
    end
  end
end
