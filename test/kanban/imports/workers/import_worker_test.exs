defmodule Kanban.Imports.Workers.ImportWorkerTest do
  # Feature flags and plan enforcement are global state.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import ExUnit.CaptureLog
  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.Boards.Board
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Connection
  alias Kanban.Imports.Importing
  alias Kanban.Imports.Queries
  alias Kanban.Imports.RunBoard
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.Workers.AttachmentWorker
  alias Kanban.Imports.Workers.ImportWorker
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Tasks.Task

  @silent_workers [
    Kanban.Notifications.EmailWorker,
    Kanban.Notifications.GoalCompletedWorker,
    Kanban.Notifications.TargetStatusWorker,
    Kanban.Webhooks.DeliveryWorker,
    Kanban.Push.PushWorker,
    Kanban.AfterGoal.GraceWorker,
    Kanban.Forecasts.Worker,
    Kanban.AuditStream.DispatchWorker
  ]

  @board_events [[:kanban, :board, :creation], [:kanban, :column, :created]]

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    workspace = org_workspace_fixture(organization, name: "Platform")
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)
    connection = connection_fixture(workspace, admin)

    run =
      run_fixture(workspace, %{
        status: :fetched,
        connection_id: connection.id,
        created_by_id: admin.id,
        scope: %{"projects" => ["STRA", "OPS"], "epics" => []}
      })

    stage_full_items(run, jira_board_items())

    %{admin: admin, workspace: workspace, connection: connection, run: run}
  end

  # -- helpers -----------------------------------------------------------------

  defp start(%{admin: admin, run: run}) do
    {:ok, importing} = admin |> Scope.for_user() |> Imports.start_import(run)
    importing
  end

  defp perform(run, key), do: perform_job(ImportWorker, %{run_id: run.id, container_key: key})

  defp entry(run, key), do: run |> Repo.reload!() |> Importing.board_entries() |> by_key(key)

  defp by_key(entries, key), do: Enum.find(entries, &(&1.key == key))

  defp board_count(workspace),
    do: from(b in Board, where: b.workspace_id == ^workspace.id) |> Repo.aggregate(:count)

  defp staged_count(run),
    do: from(s in StagedItem, where: s.run_id == ^run.id) |> Repo.aggregate(:count)

  # Each board and column event this process receives, with whether a
  # transaction was still open when its handler ran.
  defp attach_board_events do
    test_pid = self()
    handler_id = "import-worker-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach_many(
        handler_id,
        @board_events,
        fn event, _measurements, metadata, _config ->
          if self() == test_pid,
            do: send(test_pid, {:board_event, event, metadata, Repo.in_transaction?()})
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  defp board_events(acc \\ []) do
    receive do
      {:board_event, event, metadata, in_transaction?} ->
        board_events([{event, metadata, in_transaction?} | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  # -- the worker ----------------------------------------------------------------

  describe "perform/1" do
    test "ImportWorker writes the board and marks it done", ctx do
      attach_board_events()
      run = start(ctx)
      Phoenix.PubSub.subscribe(Kanban.PubSub, "import_run:#{run.id}")

      # One job per board, its args the run's id and the board's key only.
      jobs = all_enqueued(worker: ImportWorker)
      assert length(jobs) == 2
      assert Enum.all?(jobs, &(Map.keys(&1.args) == ["container_key", "run_id"]))
      assert jobs |> Enum.map(& &1.args["container_key"]) |> Enum.sort() == ["OPS", "STRA"]
      assert Enum.all?(jobs, &(&1.max_attempts == 3 and &1.queue == "imports"))

      assert :ok = perform(run, "STRA")

      assert %{status: :written, board_id: board_id, error: nil} = entry(run, "STRA")
      assert %{status: :pending} = entry(run, "OPS")
      assert %{status: :importing} = Repo.reload!(run)
      assert Repo.get_by!(RunBoard, run_id: run.id, container_key: "STRA").board_id == board_id
      assert %Board{workspace_id: workspace_id} = Repo.get!(Board, board_id)
      assert workspace_id == ctx.workspace.id

      assert :ok = perform(run, "OPS")

      assert %{status: :written} = entry(run, "OPS")
      assert %{status: :imported, imported_at: %DateTime{}, error: nil} = Repo.reload!(run)
      assert_receive {:import_run_updated, %{status: :imported}}

      # The board and column telemetry came after each board's commit.
      events = board_events()

      assert Enum.count(events, fn {event, _, _} -> event == [:kanban, :board, :creation] end) ==
               2

      assert Enum.count(events, fn {event, _, _} -> event == [:kanban, :column, :created] end) ==
               10

      assert Enum.all?(events, fn {_event, _metadata, in_transaction?} -> not in_transaction? end)

      for worker <- @silent_workers, do: refute_enqueued(worker: worker)

      # Beside the import's own jobs, one refresh of the throughput of its done
      # issue (Kanban.Imports.ThroughputRefreshTest).
      assert Enum.sort(
               Enum.map(all_enqueued(), & &1.worker) -- List.duplicate(inspect(ImportWorker), 2)
             ) ==
               ["Kanban.Metrics.ThroughputRollupWorker"]
    end

    test "One failing board leaves the run imported", ctx do
      run = start(ctx)
      from(s in StagedItem, where: s.run_id == ^run.id and s.key == "OPS-3") |> Repo.delete_all()

      capture_log(fn ->
        assert :ok = perform(run, "STRA")
        assert :ok = perform(run, "OPS")
      end)

      assert %{status: :written} = entry(run, "STRA")
      assert %{status: :failed, error: "nothing_to_write", board_id: nil} = entry(run, "OPS")
      assert %{status: :imported, error: nil} = Repo.reload!(run)
      assert board_count(ctx.workspace) == 1
      # Kept for a later retry of the failed board.
      assert staged_count(run) > 0
    end

    test "All failing leaves the run failed", ctx do
      attach_board_events()
      run = start(ctx)
      # The connection is gone, so no board can name its source.
      Repo.delete!(%Connection{id: ctx.connection.id})

      capture_log(fn ->
        assert :ok = perform(run, "STRA")
        assert :ok = perform(run, "OPS")
      end)

      assert %{status: :failed, error: "connection_missing"} = entry(run, "STRA")
      assert %{status: :failed, error: "connection_missing"} = entry(run, "OPS")
      assert %{status: :failed, error: "import_failed"} = Repo.reload!(run)
      assert board_count(ctx.workspace) == 0
      assert staged_count(run) == 0
      assert board_events() == []
    end

    test "A retry after commit is a no-op", ctx do
      attach_board_events()
      run = start(ctx)
      assert :ok = perform(run, "STRA")
      %{board_id: board_id} = entry(run, "STRA")
      assert [{_, _, false} | _] = board_events()
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{board_id}")
      before = {board_count(ctx.workspace), Repo.aggregate(Task, :count)}

      # The board committed and the job's record was lost: the entry is still
      # pending when Oban retries it.
      current = Repo.reload!(run)
      boards = Enum.map(current.progress["boards"], &reset_entry(&1, "STRA"))
      {:ok, _run} = Queries.put_progress(current, Map.put(current.progress, "boards", boards))
      assert %{status: :pending} = entry(run, "STRA")

      assert :ok = perform(run, "STRA")

      assert {board_count(ctx.workspace), Repo.aggregate(Task, :count)} == before
      assert %{status: :written, board_id: ^board_id} = entry(run, "STRA")
      assert board_events() == []
      refute_receive {Kanban.Columns, :columns_changed, ^board_id}

      # A recorded board's job stops before writing anything.
      assert :ok = perform(run, "STRA")
      assert {board_count(ctx.workspace), Repo.aggregate(Task, :count)} == before
    end

    test "a written board whose issues have files gets one job to copy them", ctx do
      file = %{external_id: "7", filename: "a.txt", size: 1, restricted?: false}
      doing = jira_status(:in_progress)
      stage_full_items(ctx.run, [jira_item("OPS-90", status: doing, attachments: [file])])
      run = start(ctx)

      assert :ok = perform(run, "STRA")
      refute_enqueued(worker: AttachmentWorker)

      assert :ok = perform(run, "OPS")
      %{board_id: board_id} = entry(run, "OPS")
      assert [%{args: args}] = all_enqueued(worker: AttachmentWorker)
      assert args == %{"run_id" => run.id, "board_id" => board_id}

      # The run does not wait for the files.
      assert %{status: :imported} = Repo.reload!(run)
    end

    test "a creator who is no longer an org-admin fails the board", ctx do
      run = start(ctx)
      # Still a member of the workspace, so the role check is what refuses.
      workspace_member_fixture(ctx.workspace, ctx.admin, :member)

      OrganizationMember
      |> where([m], m.user_id == ^ctx.admin.id)
      |> Repo.update_all(set: [role: :member])

      capture_log(fn -> assert :ok = perform(run, "STRA") end)

      assert %{status: :failed, error: "not_allowed"} = entry(run, "STRA")
      assert board_count(ctx.workspace) == 0
      assert [refused] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert refused.metadata["action"] == "import"
      assert refused.metadata["run_id"] == run.id
      assert refused.metadata["surface"] == "oban"
    end

    test "the flag turned off fails the board", ctx do
      run = start(ctx)
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.admin)

      capture_log(fn -> assert :ok = perform(run, "STRA") end)

      assert %{status: :failed, error: "not_allowed"} = entry(run, "STRA")
      assert board_count(ctx.workspace) == 0
    end

    test "a cancelled run writes nothing", ctx do
      run = start(ctx)
      {:ok, _cancelled} = Queries.transition_run(run, :cancelled)

      assert :ok = perform(run, "STRA")
      assert board_count(ctx.workspace) == 0
    end

    test "a board the run does not have writes nothing", ctx do
      run = start(ctx)
      Phoenix.PubSub.subscribe(Kanban.PubSub, "import_run:#{run.id}")

      assert :ok = perform(run, "NOPE")
      assert board_count(ctx.workspace) == 0
      # Nothing was recorded against the run either.
      refute_received {:import_run_updated, _run}

      assert [%{status: :pending}, %{status: :pending}] =
               run |> Repo.reload!() |> Importing.board_entries()
    end

    test "args it does not know end the job" do
      assert :ok = perform_job(ImportWorker, %{})
      assert :ok = perform_job(ImportWorker, %{run_id: "1", container_key: "STRA"})
    end

    test "a crash on the last attempt fails the board", ctx do
      run = start(ctx)

      # OPS is still waiting, so the run is too.
      capture_log(fn -> assert :importing = Importing.give_up(run.id, "STRA") end)
      assert %{status: :failed, error: "write_failed"} = entry(run, "STRA")
      assert %{status: :importing} = Repo.reload!(run)
    end
  end

  describe "the write span and the import_run_imported audit row" do
    @write_stop [:kanban, :import, :write, :stop]
    @imported [:kanban, :audit, :import_run_imported]

    defp board_tasks(board_id) do
      from(t in Task,
        join: c in Kanban.Columns.Column,
        on: c.id == t.column_id,
        where: c.board_id == ^board_id
      )
      |> Repo.aggregate(:count)
    end

    defp imported_rows, do: AuditLog.list_events([action: "import_run_imported"], order: :asc)

    test "a written board's span counts it and the last board writes one audit row", ctx do
      attach_telemetry([@write_stop, @imported])
      run = start(ctx)

      assert :ok = perform(run, "STRA")
      %{board_id: stra} = entry(run, "STRA")

      assert_receive {:telemetry_event, @write_stop, measurements, metadata}
      assert metadata.outcome == :written
      assert metadata.board_id == stra
      assert metadata.source == :jira_cloud
      assert metadata.run_id == run.id
      assert measurements.tasks == board_tasks(stra)
      assert measurements.tasks > 0
      assert is_integer(measurements.comments) and is_integer(measurements.warnings)
      assert is_integer(measurements.duration)
      refute inspect(metadata) =~ "STRA"

      # Only the first of two boards: the run is still importing.
      assert imported_rows() == []
      refute_received {:telemetry_event, @imported, _, _}

      assert :ok = perform(run, "OPS")
      %{board_id: ops} = entry(run, "OPS")

      assert [row] = imported_rows()
      assert row.actor_user_id == ctx.admin.id
      assert row.metadata["run_id"] == run.id
      assert row.metadata["workspace_id"] == ctx.workspace.id
      assert row.metadata["organization_id"] == ctx.workspace.organization_id
      assert row.metadata["board_count"] == 2
      assert row.metadata["task_count"] == board_tasks(stra) + board_tasks(ops)

      assert_receive {:telemetry_event, @imported, _measurements, imported}
      assert imported.board_count == 2
      assert imported.run_id == run.id
    end

    test "a retry after commit is :already_written, and a recorded board :skipped", ctx do
      run = start(ctx)
      assert :ok = perform(run, "STRA")

      current = Repo.reload!(run)
      boards = Enum.map(current.progress["boards"], &reset_entry(&1, "STRA"))
      {:ok, _run} = Queries.put_progress(current, Map.put(current.progress, "boards", boards))

      attach_telemetry(@write_stop)
      assert :ok = perform(run, "STRA")

      assert_receive {:telemetry_event, @write_stop, retried, %{outcome: :already_written} = meta}
      assert retried.tasks == 0 and retried.comments == 0 and retried.warnings == 0
      assert meta.board_id == nil

      assert :ok = perform(run, "STRA")
      assert_receive {:telemetry_event, @write_stop, _, %{outcome: :skipped, board_id: nil}}
    end

    test "a refused board is :failed, and one written board still audits the run", ctx do
      run = start(ctx)
      from(s in StagedItem, where: s.run_id == ^run.id and s.key == "OPS-3") |> Repo.delete_all()
      attach_telemetry(@write_stop)

      capture_log(fn ->
        assert :ok = perform(run, "STRA")
        assert :ok = perform(run, "OPS")
      end)

      assert_receive {:telemetry_event, @write_stop, _, %{outcome: :written}}
      assert_receive {:telemetry_event, @write_stop, failed, %{outcome: :failed, board_id: nil}}
      assert failed.tasks == 0

      assert [row] = imported_rows()
      assert row.metadata["board_count"] == 1
    end

    test "a board the writer refuses is :failed, and a run with every board failed is not audited",
         ctx do
      run = start(ctx)
      Repo.delete!(%Connection{id: ctx.connection.id})
      attach_telemetry(@write_stop)

      capture_log(fn ->
        assert :ok = perform(run, "STRA")
        assert :ok = perform(run, "OPS")
      end)

      assert_receive {:telemetry_event, @write_stop, _, %{outcome: :failed}}
      assert_receive {:telemetry_event, @write_stop, _, %{outcome: :failed}}
      assert %{status: :failed} = Repo.reload!(run)
      assert imported_rows() == []
    end

    test "a creator no longer allowed to import is :failed before any write", ctx do
      run = start(ctx)
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.admin)
      attach_telemetry(@write_stop)

      capture_log(fn -> assert :ok = perform(run, "STRA") end)

      assert_receive {:telemetry_event, @write_stop, measured, %{outcome: :failed, board_id: nil}}
      assert measured.tasks == 0
    end
  end

  describe "options" do
    test "a second job for the same board is not queued", %{run: run} do
      args = %{run_id: run.id, container_key: "STRA"}

      assert {:ok, %Oban.Job{conflict?: false}} = args |> ImportWorker.new() |> Oban.insert()
      assert {:ok, %Oban.Job{conflict?: true}} = args |> ImportWorker.new() |> Oban.insert()

      assert {:ok, %Oban.Job{conflict?: false}} =
               %{args | container_key: "OPS"} |> ImportWorker.new() |> Oban.insert()
    end

    test "the timeout stays under Lifeline's hour" do
      timeout = ImportWorker.timeout(%Oban.Job{})
      lifeline = Application.fetch_env!(:kanban, Oban) |> Keyword.get(:lifeline, [])

      assert timeout < to_timeout(minute: 60)
      assert Keyword.get(lifeline, :rescue_after, {60, :minutes}) == {60, :minutes}
    end
  end

  defp reset_entry(%{"key" => key} = entry, key),
    do: %{entry | "status" => "pending", "board_id" => nil}

  defp reset_entry(entry, _key), do: entry
end
