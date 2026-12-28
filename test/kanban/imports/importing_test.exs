defmodule Kanban.Imports.ImportingTest do
  # Feature flags and plan enforcement are global state.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.RunArchiveFixtures, only: [archive_of: 1, run_archive_fixture: 1]
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Importing
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.Workers.ImportWorker

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization, name: "Platform")
    workspace_member_fixture(workspace, member, :member)
    for user <- [admin, member], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)
    connection = connection_fixture(workspace, admin)

    run =
      run_fixture(workspace, %{
        status: :fetched,
        connection_id: connection.id,
        created_by_id: admin.id,
        scope: %{"projects" => ["STRA", "OPS"], "epics" => []},
        progress: %{"done" => 9, "total" => 9, "pages" => 1, "phase" => "issues"}
      })

    stage_full_items(run, jira_board_items())

    %{
      admin: Scope.for_user(admin),
      member: Scope.for_user(member),
      workspace: workspace,
      run: run
    }
  end

  # The preview is read in the destination workspace.
  defp preview(ctx),
    do: Imports.preview(%Scope{user: ctx.admin.user, workspace: ctx.workspace}, ctx.run.id)

  describe "start_import/3" do
    test "moves the run to importing with every board waiting and one job each", ctx do
      Phoenix.PubSub.subscribe(Kanban.PubSub, "import_run:#{ctx.run.id}")

      assert {:ok, %Run{status: :importing} = run} = Imports.start_import(ctx.admin, ctx.run)

      # In the plan's order.
      assert [
               %{key: "OPS", status: :pending, board_id: nil, error: nil},
               %{key: "STRA", status: :pending, board_id: nil, error: nil}
             ] = Imports.import_boards(run)

      # The fetch counts are kept.
      assert %{"done" => 9, "total" => 9, "phase" => "boards"} = run.progress
      assert %{status: :importing} = Repo.reload!(ctx.run)

      assert_enqueued(worker: ImportWorker, args: %{run_id: run.id, container_key: "STRA"})
      assert_enqueued(worker: ImportWorker, args: %{run_id: run.id, container_key: "OPS"})
      assert length(all_enqueued()) == 2
      assert_receive {:import_run_updated, %{id: id, status: :importing}} when id == run.id
    end

    test "an epic left in Jira on a project with nothing else to import is audited", ctx do
      stage_full_items(ctx.run, [
        jira_epic("PAY-1", jira_status(:todo)),
        jira_item("PAY-2", jira_under("PAY-1"))
      ])

      left = %{
        "PAY-1" => %{
          "epic_key" => "PAY-1",
          "project" => "PAY",
          "reason" => "Payments keeps it",
          "by_id" => ctx.admin.user.id,
          "at" => "2026-12-13T10:00:00Z"
        }
      }

      run =
        ctx.run
        |> Ecto.Changeset.change(
          options: %{"left_in_jira" => left},
          scope: %{"projects" => ["STRA", "OPS", "PAY"], "epics" => []}
        )
        |> Repo.update!()

      attach_telemetry([:kanban, :audit, :import_rewrite_left_in_jira])

      assert {:ok, started} = Imports.start_import(ctx.admin, run)

      # PAY gets no board, so no job writes its rewrite.
      refute "PAY" in (started |> Imports.import_boards() |> Enum.map(& &1.key))

      assert [event] =
               Kanban.AuditLog.list_events([action: "import_rewrite_left_in_jira"], order: :asc)

      assert event.metadata["user_id"] == ctx.admin.user.id
      assert event.metadata["run_id"] == run.id
      assert event.metadata["workspace_id"] == ctx.workspace.id
      assert event.metadata["left_in_jira_reason"] == "Payments keeps it"
      refute Map.has_key?(event.metadata, "rewrite_id")

      assert_receive {:telemetry_event, [:kanban, :audit, :import_rewrite_left_in_jira], _m,
                      metadata}

      refute Map.has_key?(metadata, :left_in_jira_reason)
    end

    test "an epic left in Jira on a board that is written is not audited at start", ctx do
      left = %{
        "no_epic:STRA" => %{"project" => "STRA", "reason" => "Later", "by_id" => nil}
      }

      stage_full_items(ctx.run, [jira_item("STRA-60")])
      run = ctx.run |> Ecto.Changeset.change(options: %{"left_in_jira" => left}) |> Repo.update!()

      assert {:ok, _started} = Imports.start_import(ctx.admin, run)
      assert Kanban.AuditLog.list_events(action: "import_rewrite_left_in_jira") == []
    end

    test "a Leave in Jira with nothing left to leave is dropped, and the others are kept", ctx do
      stage_full_items(ctx.run, [
        jira_epic("PAY-1", jira_status(:in_progress)),
        jira_item("PAY-2", jira_under("PAY-1") ++ [status: jira_status(:in_progress)]),
        jira_item("STRA-60")
      ])

      later = %{"reason" => "Later", "by_id" => nil}
      left = %{"PAY-1" => later, "no_epic:STRA" => later}
      options = %{"left_in_jira" => left, "link_only" => true}

      run =
        ctx.run
        |> Ecto.Changeset.change(
          options: options,
          scope: %{"projects" => ["STRA", "OPS", "PAY"], "epics" => []}
        )
        |> Repo.update!()

      assert {:ok, started} = Imports.start_import(ctx.admin, run)
      assert started.options == %{options | "left_in_jira" => %{"no_epic:STRA" => later}}
      assert Repo.reload!(started).options == started.options
    end

    test "Two Import clicks in two tabs start one import", ctx do
      assert {:ok, _run} = Imports.start_import(ctx.admin, ctx.run)
      assert {:error, :stale} = Imports.start_import(ctx.admin, ctx.run)

      assert length(all_enqueued(worker: ImportWorker)) == 2
    end

    test "a run with a blocking error is not started", ctx do
      # An issue that cannot be decoded blocks Import.
      from(s in StagedItem, where: s.run_id == ^ctx.run.id and s.key == "OPS-3")
      |> Repo.update_all(set: [data: %{"broken" => true}])

      assert {:error, :not_importable} = Imports.start_import(ctx.admin, ctx.run)
      assert %{status: :fetched} = Repo.reload!(ctx.run)
      assert all_enqueued() == []
    end

    test "starts only while the run still has the preview that was shown", ctx do
      {:ok, %{run: run, plan: plan}} = preview(ctx)
      shown = %{plan: plan, mapping_version: run.mapping_version}

      # The same plan, of an older mapping: a label's color is not in the plan.
      newer = %{shown | mapping_version: run.mapping_version - 1}
      assert {:error, :plan_changed} = Imports.start_import(ctx.admin, ctx.run, shown: newer)

      # The same mapping, and an issue the page did not show.
      stage_full_items(ctx.run, [jira_item("STRA-90", status: jira_status(:in_progress))])
      assert {:error, :plan_changed} = Imports.start_import(ctx.admin, ctx.run, shown: shown)

      assert %{status: :fetched} = Repo.reload!(ctx.run)
      assert all_enqueued() == []

      {:ok, %{plan: plan}} = preview(ctx)

      assert {:ok, %Run{status: :importing}} =
               Imports.start_import(ctx.admin, ctx.run, shown: %{shown | plan: plan})
    end

    # A run at the staging limits takes longer to plan than the 15 seconds a
    # transaction gets by default. Waiting for that here would be too slow, so
    # the option itself is checked, by tracing the call.
    test "the transaction that builds the plan has no timeout", ctx do
      task =
        Task.async(fn ->
          receive do
            :start -> Imports.start_import(ctx.admin, ctx.run)
          end
        end)

      :erlang.trace(task.pid, true, [:call])
      :erlang.trace_pattern({Repo, :transact, 2}, true, [])
      on_exit(fn -> :erlang.trace_pattern({Repo, :transact, 2}, false, []) end)

      send(task.pid, :start)
      assert {:ok, %Run{status: :importing}} = Task.await(task)
      assert_received {:trace, _pid, :call, {Repo, :transact, [_fun, [timeout: :infinity]]}}
    end

    test "a plan that became blocked is not importable, whatever was shown", ctx do
      {:ok, %{plan: plan}} = preview(ctx)

      from(s in StagedItem, where: s.run_id == ^ctx.run.id and s.key == "OPS-3")
      |> Repo.update_all(set: [data: %{"broken" => true}])

      assert {:error, :not_importable} =
               Imports.start_import(ctx.admin, ctx.run, shown: %{plan: plan, mapping_version: 0})
    end

    test "a run with nothing staged is not started", ctx do
      from(s in StagedItem, where: s.run_id == ^ctx.run.id) |> Repo.delete_all()

      assert {:error, :not_importable} = Imports.start_import(ctx.admin, ctx.run)
      assert all_enqueued() == []
    end

    test "a member who is not an org-admin is refused", ctx do
      assert {:error, :forbidden} = Imports.start_import(ctx.member, ctx.run)
      assert %{status: :fetched} = Repo.reload!(ctx.run)
      assert all_enqueued() == []
    end

    test "with the flag off nothing starts", ctx do
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.admin.user)

      assert {:error, _hidden} = Imports.start_import(ctx.admin, ctx.run)
      assert %{status: :fetched} = Repo.reload!(ctx.run)
      assert all_enqueued() == []
    end

    test "a run that is not fetched cannot start", ctx do
      draft = %{ctx.run | status: :draft}
      assert {:error, :invalid_transition} = Imports.start_import(ctx.admin, draft)
      assert all_enqueued() == []
    end

    test "an archived workspace refuses the start", ctx do
      ctx.workspace
      |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second))
      |> Repo.update!()

      assert {:error, _refused} = Imports.start_import(ctx.admin, ctx.run)
      assert %{status: :fetched} = Repo.reload!(ctx.run)
      assert all_enqueued() == []
    end
  end

  describe "board_entries/1" do
    test "reads each well-formed board entry and leaves out the rest" do
      progress = %{
        "boards" => [
          %{"key" => "A", "status" => "written", "board_id" => 7, "error" => nil},
          %{"key" => "B", "status" => "failed", "board_id" => nil, "error" => "invalid_row"},
          %{"key" => "C", "status" => "failed", "board_id" => nil, "error" => "<script>"},
          %{"key" => "D", "status" => "lost"},
          %{"status" => "pending"},
          "E"
        ]
      }

      assert Importing.board_entries(%{progress: progress}) == [
               %{key: "A", status: :written, board_id: 7, error: nil},
               %{key: "B", status: :failed, board_id: nil, error: "invalid_row"},
               %{key: "C", status: :failed, board_id: nil, error: nil}
             ]
    end

    test "is empty before Import" do
      assert Importing.board_entries(%{progress: %{"done" => 3}}) == []
      assert Importing.board_entries(%{progress: nil}) == []
    end
  end

  describe "record/3" do
    test "a board already written is never recorded as failed", ctx do
      {:ok, run} = Imports.start_import(ctx.admin, ctx.run)
      {:ok, _run} = record_written(run, "STRA", 42)

      assert :importing =
               run |> Repo.reload!() |> Importing.record("STRA", {:fail, "write_failed"})

      assert %{status: :written, board_id: 42} = entry(run, "STRA")
    end

    test "an unknown code is recorded as write_failed", ctx do
      {:ok, run} = Imports.start_import(ctx.admin, ctx.run)

      assert :importing = Importing.record(run, "STRA", {:error, :something_new})
      assert %{status: :failed, error: "write_failed"} = entry(run, "STRA")
    end

    test "a run no longer importing is left as it is", ctx do
      {:ok, run} = Imports.start_import(ctx.admin, ctx.run)
      {:ok, _cancelled} = Queries.transition_run(run, :cancelled)

      assert :skipped = Importing.record(run, "STRA", {:fail, "write_failed"})
      assert %{status: :pending} = entry(run, "STRA")
    end

    test "an already-written answer with no run board is recorded as write_failed", ctx do
      {:ok, run} = Imports.start_import(ctx.admin, ctx.run)

      assert :importing = Importing.record(run, "STRA", {:ok, :already_written})
      assert %{status: :failed, board_id: nil, error: "write_failed"} = entry(run, "STRA")
    end
  end

  describe "give_up/2" do
    test "fails a pending board of an importing run", ctx do
      {:ok, run} = Imports.start_import(ctx.admin, ctx.run)

      assert :importing = Importing.give_up(run.id, "OPS")
      assert %{status: :failed, error: "write_failed"} = entry(run, "OPS")
    end

    test "leaves a run that is no longer importing", ctx do
      {:ok, run} = Imports.start_import(ctx.admin, ctx.run)
      {:ok, _cancelled} = Queries.transition_run(run, :cancelled)

      assert :skipped = Importing.give_up(run.id, "OPS")
      assert %{status: :pending} = entry(run, "OPS")
    end
  end

  describe "give_up_stranded/0" do
    test "gives up a board whose job was discarded, and the last one settles the run", ctx do
      {:ok, run} = Imports.start_import(ctx.admin, ctx.run)

      discard_job(run, "OPS")
      assert Importing.give_up_stranded() == 1
      assert %{status: :failed, error: "write_failed"} = entry(run, "OPS")
      assert %{status: :pending} = entry(run, "STRA")
      assert %Run{status: :importing} = Repo.reload!(run)

      discard_job(run, "STRA")
      assert Importing.give_up_stranded() == 1
      assert %Run{status: :failed, error: "import_failed"} = Repo.reload!(run)
    end

    test "a run whose every board failed loses its archive, not before", ctx do
      run_archive_fixture(ctx.run)
      {:ok, run} = Imports.start_import(ctx.admin, ctx.run)

      assert :importing = Importing.give_up(run.id, "OPS")
      assert archive_of(run)

      Importing.give_up(run.id, "STRA")
      assert %Run{status: :failed, error: "import_failed"} = Repo.reload!(run)
      assert archive_of(run) == nil
    end

    test "a run with a written board fails when its workspace is archived, archive and all",
         ctx do
      run_archive_fixture(ctx.run)
      {:ok, run} = Imports.start_import(ctx.admin, ctx.run)
      :importing = Importing.record(run, "OPS", {:ok, %{board: %{id: 1}}})

      ctx.workspace
      |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second))
      |> Repo.update!()

      assert Importing.give_up(run.id, "STRA") == :failed

      assert %Run{status: :failed, error: "workspace_archived"} = Repo.reload!(run)
      assert archive_of(run) == nil
      refute StagedItem |> where([s], s.run_id == ^run.id) |> Repo.exists?()
    end

    test "leaves every board whose job is waiting, retrying or running", ctx do
      {:ok, run} = Imports.start_import(ctx.admin, ctx.run)
      set_job_state(run, "OPS", "executing")
      set_job_state(run, "STRA", "retryable")

      assert Importing.give_up_stranded() == 0

      assert [%{status: :pending}, %{status: :pending}] =
               run |> Repo.reload!() |> Importing.board_entries()
    end

    test "leaves a board already recorded", ctx do
      {:ok, run} = Imports.start_import(ctx.admin, ctx.run)
      :importing = Importing.record(run, "OPS", {:fail, "not_allowed"})
      discard_job(run, "OPS")

      assert Importing.give_up_stranded() == 0
      assert %{status: :failed, error: "not_allowed"} = entry(run, "OPS")
    end
  end

  describe "Queries" do
    test "put_progress/2 on a run that is gone is stale", ctx do
      run = run_fixture(ctx.workspace, %{status: :fetched})
      Repo.delete!(run)

      assert {:error, :stale} = Queries.put_progress(run, %{"phase" => "boards"})
    end

    test "lock_live_workspace/1 refuses an archived workspace, and one that is gone", ctx do
      assert Queries.lock_live_workspace(ctx.workspace.id) == :ok

      ctx.workspace
      |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second))
      |> Repo.update!()

      assert Queries.lock_live_workspace(ctx.workspace.id) == {:error, :workspace_archived}
      assert Queries.lock_live_workspace(0) == {:error, :workspace_archived}
    end

    test "run_board_id/2 is nil for a board the run did not write", ctx do
      assert Queries.run_board_id(ctx.run.id, "STRA") == nil
    end
  end

  defp discard_job(run, key), do: set_job_state(run, key, "discarded")

  defp set_job_state(run, key, state) do
    {1, _} =
      Oban.Job
      |> where([j], fragment("?->>'container_key'", j.args) == ^key)
      |> where([j], fragment("?->>'run_id'", j.args) == ^Integer.to_string(run.id))
      |> Repo.update_all(set: [state: state])

    :ok
  end

  defp entry(run, key),
    do: run |> Repo.reload!() |> Importing.board_entries() |> Enum.find(&(&1.key == key))

  defp record_written(run, key, board_id) do
    boards =
      Enum.map(run.progress["boards"], fn
        %{"key" => ^key} = entry -> %{entry | "status" => "written", "board_id" => board_id}
        entry -> entry
      end)

    Queries.put_progress(run, Map.put(run.progress, "boards", boards))
  end
end
