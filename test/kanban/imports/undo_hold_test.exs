defmodule Kanban.Imports.UndoHoldTest do
  @moduledoc """
  Undo import while a legal hold covers a board of the run
  (`Kanban.Imports.Undo.Refusal`).
  """
  # Feature flags are global state.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.Boards.Board
  alias Kanban.Columns
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Run
  alias Kanban.Imports.RunBoard
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Undo.Refusal
  alias Kanban.Imports.Workers.AttachmentWorker
  alias Kanban.Imports.Workers.ImportWorker

  @keys ["OPS", "STRA"]

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    workspace = org_workspace_fixture(organization, name: "Platform")
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)
    scope = Scope.for_user(admin)

    run =
      run_fixture(workspace, %{
        status: :fetched,
        connection_id: connection_fixture(workspace, admin).id,
        created_by_id: admin.id,
        scope: %{"projects" => @keys, "epics" => []}
      })

    stage_full_items(run, jira_board_items())
    {:ok, _importing} = Imports.start_import(scope, run)
    for key <- @keys, do: :ok = perform_job(ImportWorker, %{run_id: run.id, container_key: key})

    %{
      organization: organization,
      admin: admin,
      workspace: workspace,
      scope: scope,
      run: %Run{status: :imported} = Repo.reload!(run)
    }
  end

  defp board_ids(run) do
    from(rb in RunBoard,
      join: b in Board,
      on: b.id == rb.board_id,
      where: rb.run_id == ^run.id,
      select: b.id,
      order_by: b.id
    )
    |> Repo.all()
  end

  defp hold_board(ctx, board_id),
    do: legal_hold_fixture(ctx.organization, ctx.admin, scope_type: :board, scope_id: board_id)

  defp events(action), do: AuditLog.list_events([action: action], order: :asc)

  defp jobs(run) do
    args = %{run_id: run.id, container_key: "STRA"}
    {:ok, import} = args |> ImportWorker.new() |> Oban.insert()

    {:ok, copy} = AttachmentWorker.enqueue(run.id, 1)
    [import, copy]
  end

  defp job_states(jobs), do: jobs |> Enum.map(&Repo.reload!/1) |> Enum.map(& &1.state)

  defp links(run), do: TaskLink |> where(run_id: ^run.id) |> Repo.aggregate(:count)

  # The statements this process ran against the jobs, besides reading them.
  defp job_writes(writes \\ []) do
    receive do
      {:telemetry_event, [:kanban, :repo, :query], _measurements, %{query: query}} ->
        if query =~ "oban_jobs" and query =~ "UPDATE",
          do: job_writes([query | writes]),
          else: job_writes(writes)
    after
      0 -> writes
    end
  end

  # Nothing the undo would change has changed.
  defp assert_untouched(run, ids, jobs, links) do
    assert board_ids(run) == ids
    assert links(run) == links
    assert %Run{status: :imported} = Repo.reload!(run)
    assert job_states(jobs) == ["available", "available"]
    assert events("import_run_undone") == []
  end

  describe "undo_run/3" do
    test "Hold refuses before cancelling", ctx do
      [_first, last] = ids = board_ids(ctx.run)
      jobs = jobs(ctx.run)
      links = links(ctx.run)
      hold_board(ctx, last)
      attach_telemetry([:kanban, :repo, :query])

      assert Imports.undo_run(ctx.scope, ctx.run) == {:error, :legal_hold}

      # Rolling back would put a cancelled job back too, so the state alone
      # does not say that none was cancelled.
      assert job_writes() == []
      assert links > 0
      assert_untouched(ctx.run, ids, jobs, links)
    end

    for scope_type <- [:workspace, :organization] do
      test "a hold on the #{scope_type} refuses as well", ctx do
        ids = board_ids(ctx.run)
        scope_id = Map.fetch!(ctx, unquote(scope_type)).id

        legal_hold_fixture(ctx.organization, ctx.admin,
          scope_type: unquote(scope_type),
          scope_id: scope_id
        )

        assert Imports.undo_run(ctx.scope, ctx.run) == {:error, :legal_hold}
        assert board_ids(ctx.run) == ids
        assert [_refused] = events("import_undo_refused")
      end
    end

    test "Audit row written", ctx do
      [first, second] = board_ids(ctx.run)
      hold_board(ctx, second)
      hold = hold_board(ctx, first)
      attach_telemetry([:kanban, :audit, :import_undo_refused])

      assert Imports.undo_run(ctx.scope, ctx.run) == {:error, :legal_hold}

      expected = %{
        user_id: ctx.admin.id,
        organization_id: ctx.organization.id,
        workspace_id: ctx.workspace.id,
        run_id: ctx.run.id,
        reason: "legal_hold"
      }

      assert [event] = events("import_undo_refused")
      assert event.metadata == Map.new(expected, fn {key, value} -> {to_string(key), value} end)
      assert event.actor_user_id == ctx.admin.id
      assert event.organization_id == ctx.organization.id

      assert_receive {:telemetry_event, [:kanban, :audit, :import_undo_refused], %{count: 1},
                      ^expected}

      # The refused delete leaves its own record, once, with the board.
      assert [%{metadata: refused}] = events("legal_hold_deletion_refused")
      assert %{"entity_type" => "board", "board_id" => ^first} = refused
      assert refused["hold_ids"] == [hold.id]
    end

    test "the run keeps the refusal and its page is told", ctx do
      [board_id | _rest] = board_ids(ctx.run)
      hold_board(ctx, board_id)
      before = ctx.run.progress
      assert Refusal.last(ctx.run) == nil
      Phoenix.PubSub.subscribe(Kanban.PubSub, "import_run:#{ctx.run.id}")

      assert Imports.undo_run(ctx.scope, ctx.run) == {:error, :legal_hold}

      refused = Repo.reload!(ctx.run)
      assert %{reason: :legal_hold, at: at} = Refusal.last(refused)
      assert abs(DateTime.diff(at, DateTime.utc_now(), :second)) < 60
      assert Map.delete(refused.progress, "undo_refused") == before

      assert_receive {:import_run_updated, %{status: :imported, progress: progress}}
      assert progress == refused.progress
    end

    test "a hold placed after the confirmation refuses", ctx do
      ids = board_ids(ctx.run)
      task_fixture(backlog(hd(ids)), %{title: "Added in Stride"})
      {:ok, %{confirm_name: name}} = Imports.undo_preview(ctx.scope, ctx.run)
      hold_board(ctx, List.last(ids))

      assert Imports.undo_run(ctx.scope, ctx.run, confirm_name: name) == {:error, :legal_hold}
      # The hold is the answer whatever was typed.
      assert Imports.undo_run(ctx.scope, ctx.run) == {:error, :legal_hold}
      assert board_ids(ctx.run) == ids
      assert length(events("import_undo_refused")) == 2
    end

    # The hold lands while the undo locks the rewrites, once it has checked and
    # has cancelled the jobs: the guard on each delete is what refuses.
    test "a hold placed while the undo runs still refuses, and is recorded", ctx do
      ids = board_ids(ctx.run)
      jobs = jobs(ctx.run)
      links = links(ctx.run)
      test_pid = self()
      handler = {__MODULE__, make_ref()}

      place = fn _event, _measurements, %{query: query}, _config ->
        if query =~ ~s(FROM "import_rewrites") and query =~ "FOR UPDATE" do
          :telemetry.detach(handler)
          hold_board(ctx, List.last(ids))
          send(test_pid, :hold_placed)
        end
      end

      :ok = :telemetry.attach(handler, [:kanban, :repo, :query], place, nil)
      on_exit(fn -> :telemetry.detach(handler) end)

      assert Imports.undo_run(ctx.scope, ctx.run) == {:error, :legal_hold}

      assert_received :hold_placed
      assert_untouched(ctx.run, ids, jobs, links)
      assert [_refused] = events("import_undo_refused")
      assert %{reason: :legal_hold} = ctx.run |> Repo.reload!() |> Refusal.last()
    end

    test "No hold undoes as before", ctx do
      jobs = jobs(ctx.run)
      # A released hold, and one on another workspace.
      released_legal_hold_fixture(ctx.organization, ctx.admin)
      other = org_workspace_fixture(ctx.organization, name: "Other")

      legal_hold_fixture(ctx.organization, ctx.admin, scope_type: :workspace, scope_id: other.id)

      assert {:ok, %Run{status: :undone}} = Imports.undo_run(ctx.scope, ctx.run)

      assert board_ids(ctx.run) == []
      assert job_states(jobs) == ["cancelled", "cancelled"]
      assert [_undone] = events("import_run_undone")
      assert events("import_undo_refused") == []
      assert events("legal_hold_deletion_refused") == []
    end
  end

  describe "Refusal.refuse/4" do
    test "names the holds the check found, though they were released since", ctx do
      [board_id | _rest] = board_ids(ctx.run)
      hold = hold_board(ctx, board_id)

      {:error, held} = Refusal.check_holds(ctx.run, ctx.admin)
      release_legal_hold_fixture(hold, ctx.admin)

      assert Refusal.refuse(held, ctx.run, ctx.admin, ctx.workspace) == {:error, :legal_hold}

      assert [%{metadata: refused}] = events("legal_hold_deletion_refused")
      assert refused["hold_ids"] == [hold.id]
      assert refused["board_id"] == board_id
      assert refused["organization_id"] == ctx.organization.id
    end

    test "leaves the progress of a run that is no longer imported", ctx do
      {:ok, undone} = Queries.transition_run(ctx.run, :undone)

      assert Refusal.refuse(:legal_hold, ctx.run, ctx.admin, ctx.workspace) ==
               {:error, :legal_hold}

      assert Repo.reload!(ctx.run).progress == undone.progress
      assert [_refused] = events("import_undo_refused")
    end
  end

  describe "Refusal.last/1" do
    test "is nil for a run without a refusal, and for one it cannot read" do
      last = &Refusal.last(%{progress: %{"undo_refused" => &1}})

      assert Refusal.last(%{progress: nil}) == nil
      assert Refusal.last(%{progress: %{}}) == nil
      assert last.(%{"reason" => "legal_hold", "at" => "yesterday"}) == nil
      assert last.(%{"reason" => "legal_hold", "at" => nil}) == nil
      assert last.(%{"reason" => "other", "at" => "2026-12-31T10:00:00Z"}) == nil

      assert last.(%{"reason" => "legal_hold", "at" => "2026-12-31T10:00:00Z"}) ==
               %{reason: :legal_hold, at: ~U[2026-12-31 10:00:00Z]}
    end
  end

  defp backlog(board_id),
    do: %Board{id: board_id} |> Columns.list_columns() |> Columns.first_named("Backlog")
end
