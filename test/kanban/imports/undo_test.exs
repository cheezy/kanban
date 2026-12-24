defmodule Kanban.Imports.UndoTest do
  # Feature flags and plan enforcement are global state.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures
  import Kanban.ImportsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WebhooksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.ApiTokens
  alias Kanban.AuditLog
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.AttachmentLink
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Run
  alias Kanban.Imports.RunBoard
  alias Kanban.Imports.SourceLink
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Undo.Changes
  alias Kanban.Imports.Workers.AttachmentWorker
  alias Kanban.Imports.Workers.FetchWorker
  alias Kanban.Imports.Workers.ImportWorker
  alias Kanban.Imports.Workers.RewriteFileWorker
  alias Kanban.Imports.Workers.TaskFileWorker
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskComment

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

  @keys ["OPS", "STRA"]

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    other_admin = user_fixture()
    organization_member_fixture(organization, other_admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization, name: "Platform")
    workspace_member_fixture(workspace, member, :member)

    for user <- [admin, other_admin, member],
        do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    connection = connection_fixture(workspace, admin)

    ctx = %{
      organization: organization,
      admin: admin,
      other_admin: other_admin,
      member: member,
      workspace: workspace,
      connection: connection
    }

    Map.merge(ctx, %{
      run: imported_run(ctx),
      admin_scope: Scope.for_user(admin),
      other_scope: Scope.for_user(other_admin),
      member_scope: Scope.for_user(member)
    })
  end

  # -- helpers -----------------------------------------------------------------

  # A run fetched with the fixture's STRA and OPS issues and imported through
  # its jobs, as the Preview page and the queue would.
  defp imported_run(ctx) do
    run =
      run_fixture(ctx.workspace, %{
        status: :fetched,
        connection_id: ctx.connection.id,
        created_by_id: ctx.admin.id,
        scope: %{"projects" => @keys, "epics" => []}
      })

    stage_full_items(run, jira_board_items())
    {:ok, _importing} = ctx.admin |> Scope.for_user() |> Imports.start_import(run)

    for key <- @keys,
        do: :ok = perform_job(ImportWorker, %{run_id: run.id, container_key: key})

    %Run{status: :imported} = Repo.reload!(run)
  end

  defp run_board_ids(run) do
    from(rb in RunBoard, where: rb.run_id == ^run.id, select: rb.board_id, order_by: rb.board_id)
    |> Repo.all()
  end

  defp board_ids(workspace) do
    from(b in Board, where: b.workspace_id == ^workspace.id, select: b.id, order_by: b.id)
    |> Repo.all()
  end

  defp task_count(board_ids) do
    from(t in Task,
      join: c in assoc(t, :column),
      where: c.board_id in ^board_ids
    )
    |> Repo.aggregate(:count)
  end

  defp column(board_id, name) do
    %Board{id: board_id} |> Columns.list_columns() |> Columns.first_named(name)
  end

  defp counts(workspace) do
    ids = board_ids(workspace)

    %{
      boards: length(ids),
      tasks: task_count(ids),
      links: from(l in TaskLink, where: l.board_id in ^ids) |> Repo.aggregate(:count)
    }
  end

  defp undone_events, do: AuditLog.list_events([action: "import_run_undone"], order: :asc)

  # A board of the workspace the run did not create.
  defp other_board(ctx) do
    board = Kanban.BoardsFixtures.ai_optimized_board_fixture(ctx.admin, %{name: "Kept board"})

    {1, _} =
      from(b in Board, where: b.id == ^board.id)
      |> Repo.update_all(set: [workspace_id: ctx.workspace.id])

    Repo.reload!(board)
  end

  # A task of the boards `ids` other than those in `except`.
  defp task_on(ids, except) do
    from(t in Task,
      join: c in assoc(t, :column),
      where: c.board_id in ^ids and t.id not in ^except and t.type != :goal,
      order_by: t.id,
      limit: 1
    )
    |> Repo.one!()
  end

  # Puts `task` on a board the run did not create.
  defp move_away(ctx, task) do
    column = ctx |> other_board() |> Map.fetch!(:id) |> column("Backlog")

    {1, _} =
      from(t in Task, where: t.id == ^task.id) |> Repo.update_all(set: [column_id: column.id])
  end

  # -- preview -----------------------------------------------------------------

  describe "preview/2" do
    test "lists the run's boards with their task counts and no changes", ctx do
      ids = run_board_ids(ctx.run)

      assert {:ok, %{boards: boards, changes: changes, confirm_name: nil}} =
               Imports.undo_preview(ctx.admin_scope, ctx.run)

      assert boards |> Enum.map(& &1.id) |> Enum.sort() == ids
      names = Enum.map(boards, & &1.name)
      assert names == Enum.sort(names)
      assert boards |> Enum.map(& &1.task_count) |> Enum.sum() == task_count(ids)
      assert Enum.all?(Changes.kinds(), &(changes[&1] == 0))
    end

    test "counts what changed in Stride and asks for the first board's name", ctx do
      [first | _rest] = ids = run_board_ids(ctx.run)
      added = task_fixture(column(first, "Backlog"), %{title: "Added in Stride"})

      imported =
        from(t in Task,
          join: c in assoc(t, :column),
          where: c.board_id in ^ids and t.id != ^added.id,
          limit: 1
        )
        |> Repo.one!()

      later = NaiveDateTime.add(imported.updated_at, 60) |> NaiveDateTime.truncate(:second)

      {1, _} =
        from(t in Task, where: t.id == ^imported.id) |> Repo.update_all(set: [updated_at: later])

      %TaskComment{task_id: imported.id, content: "Seen", author_user_id: ctx.admin.id}
      |> Repo.insert!()

      %BoardUser{board_id: first, user_id: ctx.member.id, access: :modify} |> Repo.insert!()
      attachment_fixture(added, uploaded_by: ctx.admin)

      {1, _} =
        from(t in Task, where: t.id == ^added.id)
        |> Repo.update_all(set: [completed_by_agent: "Claude"])

      board = Repo.get!(Board, first)
      {:ok, _token} = ApiTokens.create_api_token(ctx.admin, board, %{name: "CI"})
      webhook_endpoint_fixture(board)
      move_away(ctx, task_on(ids, [added.id, imported.id]))

      assert {:ok, preview} = Imports.undo_preview(ctx.admin_scope, ctx.run)

      # One of each kind, so every count is 1.
      assert preview.changes == Map.new(Changes.kinds(), &{&1, 1})
      assert preview.confirm_name == hd(preview.boards).name
    end

    test "a task moved to another board is counted, asks for the name, and stays", ctx do
      ids = run_board_ids(ctx.run)
      imported = task_on(ids, [])
      move_away(ctx, imported)
      # It is this run's task, and no other's.
      other_run = run_fixture(ctx.workspace, %{status: :imported})
      assert %{tasks_moved_away: 0} = Changes.counts(other_run, ids)

      assert {:ok, %{changes: %{tasks_moved_away: 1, tasks_edited: 0}, confirm_name: name}} =
               Imports.undo_preview(ctx.admin_scope, ctx.run)

      assert is_binary(name)
      assert Imports.undo_run(ctx.admin_scope, ctx.run) == {:error, :confirmation_required}
      assert {:ok, _undone} = Imports.undo_run(ctx.admin_scope, ctx.run, confirm_name: name)
      assert Repo.reload(imported)
    end

    test "a goal and a task a sign-off wrote count as moved away too", ctx do
      [board_id | _rest] = ids = run_board_ids(ctx.run)
      column = column(board_id, "Backlog")
      [goal, task] = for title <- ["Goal", "Task"], do: task_fixture(column, %{title: title})

      rewrite =
        rewrite_fixture(ctx.run, Repo.get!(Board, board_id), %{status: :signed_off})
        |> Ecto.Changeset.change(goal_id: goal.id)
        |> Repo.update!()

      %SourceLink{task_id: task.id, rewrite_id: rewrite.id}
      |> SourceLink.changeset(%{external_id: "10052", external_key: "STRA-52"})
      |> Repo.insert!()

      assert %{tasks_moved_away: 0} = Changes.counts(ctx.run, ids)
      move_away(ctx, goal)
      move_away(ctx, task)
      assert %{tasks_moved_away: 2} = Changes.counts(ctx.run, ids)
      assert %{tasks_moved_away: 0} = Changes.counts(ctx.run, [])
    end

    test "does not count a member who is the assignee of an imported task", ctx do
      [first | _rest] = ids = run_board_ids(ctx.run)
      %BoardUser{board_id: first, user_id: ctx.member.id, access: :modify} |> Repo.insert!()
      %BoardUser{board_id: first, user_id: ctx.other_admin.id, access: :modify} |> Repo.insert!()
      assert %{members: 2} = Changes.counts(ctx.run, ids)

      # Set as the import does, with the task's updated_at left alone.
      imported = task_on([first], [])
      assign = &(from(t in Task, where: t.id == ^imported.id) |> Repo.update_all(set: &1))
      assign.(assigned_to_id: ctx.member.id)
      assert %{members: 1, tasks_edited: 0} = Changes.counts(ctx.run, ids)

      # A task made in Stride says nothing about who added its assignee.
      assign.(created_via: nil)
      assert %{members: 2} = Changes.counts(ctx.run, ids)
    end

    test "does not count a file copied from Jira, whatever its time", ctx do
      [first | _rest] = run_board_ids(ctx.run)

      task =
        from(t in Task,
          join: c in assoc(t, :column),
          where: c.board_id == ^first,
          order_by: t.id,
          limit: 1
        )
        |> Repo.one!()

      attachment = attachment_fixture(task)

      %AttachmentLink{task_attachment_id: attachment.id, task_id: task.id, board_id: first}
      |> AttachmentLink.changeset(%{
        source_site: "https://acme.atlassian.net",
        external_id: "10019"
      })
      |> Repo.insert!()

      assert {:ok, %{changes: %{files: 0}, confirm_name: nil}} =
               Imports.undo_preview(ctx.admin_scope, ctx.run)

      attachment_fixture(task)
      assert {:ok, %{changes: %{files: 1}}} = Imports.undo_preview(ctx.admin_scope, ctx.run)
    end

    test "is not found for a member and refuses a run that is not imported", ctx do
      assert Imports.undo_preview(ctx.member_scope, ctx.run) == {:error, :not_found}

      assert Imports.undo_preview(ctx.admin_scope, %{ctx.run | status: :fetched}) ==
               {:error, :invalid_transition}

      assert AuditLog.list_events([action: "import_action_refused"], order: :asc) == []
    end
  end

  # -- undo --------------------------------------------------------------------

  describe "undo_run/3" do
    test "Undo deletes the run's boards", ctx do
      kept = other_board(ctx)
      ids = run_board_ids(ctx.run)
      tasks = task_count(ids)
      attach_telemetry([:kanban, :import, :run_undone])
      Phoenix.PubSub.subscribe(Kanban.PubSub, "import_run:#{ctx.run.id}")

      assert {:ok, %Run{status: :undone} = undone} = Imports.undo_run(ctx.admin_scope, ctx.run)

      assert board_ids(ctx.workspace) == [kept.id]
      assert task_count(ids) == 0
      assert %Run{status: :undone} = Repo.reload!(ctx.run)
      assert from(s in StagedItem, where: s.run_id == ^undone.id) |> Repo.aggregate(:count) == 0

      assert [event] = undone_events()
      assert event.metadata["user_id"] == ctx.admin.id
      assert event.metadata["run_id"] == ctx.run.id
      assert event.metadata["workspace_id"] == ctx.workspace.id
      assert event.metadata["board_count"] == length(ids)
      assert event.metadata["task_count"] == tasks

      assert_receive {:telemetry_event, [:kanban, :import, :run_undone], measurements, metadata}
      assert measurements == %{count: 1, boards: length(ids), tasks: tasks}
      assert metadata == %{source: :jira_cloud, run_id: ctx.run.id}

      assert_receive {:import_run_updated, %{id: id, status: :undone}} when id == ctx.run.id
    end

    test "Undo deletes the run's links", ctx do
      [board_id | _rest] = run_board_ids(ctx.run)
      task = task_fixture(column(board_id, "Backlog"), %{title: "Signed off"})
      rewrite = rewrite_fixture(ctx.run, %Board{id: board_id}, status: :signed_off)
      source_link_fixture(rewrite, task)

      # Links of this run on a board it did not create are not deleted with
      # a board, so only deleting them by run removes them (the review's H3).
      kept = other_board(ctx)
      backlog = column(kept.id, "Backlog")
      kept_task = task_fixture(backlog)
      linked_task = task_fixture(backlog)
      other_run = run_fixture(ctx.workspace, %{status: :imported, created_by_id: ctx.admin.id})

      task_link_fixture(kept, kept_task, %{
        run_id: other_run.id,
        key: "OPS-90",
        external_id: "10090"
      })

      task_link_fixture(kept, linked_task, %{
        run_id: ctx.run.id,
        key: "OPS-91",
        external_id: "10091"
      })

      kept_rewrite = rewrite_fixture(ctx.run, kept, status: :signed_off)
      source_link_fixture(kept_rewrite, linked_task)

      assert from(l in TaskLink, where: l.run_id == ^ctx.run.id) |> Repo.aggregate(:count) > 0

      # The task added on the board asks for its name.
      name = first_name(ctx)
      assert {:ok, _undone} = Imports.undo_run(ctx.admin_scope, ctx.run, confirm_name: name)

      assert from(l in TaskLink, where: l.run_id == ^ctx.run.id) |> Repo.aggregate(:count) == 0
      assert Repo.aggregate(SourceLink, :count) == 0
      assert [%TaskLink{run_id: other_run_id}] = Repo.all(TaskLink)
      assert other_run_id == other_run.id

      # The board it did not create keeps its tasks.
      assert Repo.get(Board, kept.id)
      assert Repo.get(Task, kept_task.id) && Repo.get(Task, linked_task.id)
    end

    test "Re-import after undo writes the same counts", ctx do
      before = counts(ctx.workspace)
      assert before.boards == 2 and before.tasks > 0 and before.links > 0

      assert {:ok, _undone} = Imports.undo_run(ctx.admin_scope, ctx.run)
      assert counts(ctx.workspace) == %{boards: 0, tasks: 0, links: 0}

      _again = imported_run(ctx)
      assert counts(ctx.workspace) == before
    end

    test "Undo by a non-owner org-admin", ctx do
      ids = run_board_ids(ctx.run)

      refute from(u in BoardUser,
               where: u.board_id in ^ids and u.user_id == ^ctx.other_admin.id
             )
             |> Repo.exists?()

      assert {:ok, %Run{status: :undone}} = Imports.undo_run(ctx.other_scope, ctx.run)
      assert board_ids(ctx.workspace) == []
      assert [%{metadata: %{"user_id" => user_id}}] = undone_events()
      assert user_id == ctx.other_admin.id
    end

    test "Undo refused for a member", ctx do
      ids = run_board_ids(ctx.run)

      assert Imports.undo_run(ctx.member_scope, ctx.run) == {:error, :forbidden}

      assert board_ids(ctx.workspace) == ids
      assert %Run{status: :imported} = Repo.reload!(ctx.run)
      assert undone_events() == []

      assert [event] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert event.metadata["action"] == "undo"
      assert event.metadata["run_id"] == ctx.run.id
    end

    test "refuses an org-admin demoted between the confirmation and Undo", ctx do
      assert {:ok, _preview} = Imports.undo_preview(ctx.other_scope, ctx.run)

      # Still a member of the workspace, so the role is what refuses.
      workspace_member_fixture(ctx.workspace, ctx.other_admin, :member)

      {1, _} =
        from(m in OrganizationMember, where: m.user_id == ^ctx.other_admin.id)
        |> Repo.update_all(set: [role: :member])

      assert Imports.undo_run(ctx.other_scope, ctx.run) == {:error, :forbidden}
      assert board_ids(ctx.workspace) == run_board_ids(ctx.run)
      assert %Run{status: :imported} = Repo.reload!(ctx.run)
    end

    test "No notification job", ctx do
      Repo.delete_all(Oban.Job)

      assert {:ok, _undone} = Imports.undo_run(ctx.admin_scope, ctx.run)

      for worker <- @silent_workers, do: refute_enqueued(worker: worker)

      # Undo cancels jobs. The one it enqueues refreshes the throughput of the
      # imported done issue (Kanban.Imports.ThroughputRefreshTest).
      assert Enum.map(all_enqueued(), & &1.worker) == ["Kanban.Metrics.ThroughputRollupWorker"]
    end

    test "cancels the run's jobs before it deletes anything", ctx do
      {:ok, job} =
        %{run_id: ctx.run.id, container_key: "STRA"} |> ImportWorker.new() |> Oban.insert()

      {:ok, fetch} = %{run_id: ctx.run.id} |> FetchWorker.new() |> Oban.insert()
      {:ok, copy} = RewriteFileWorker.enqueue(%Rewrite{run_id: ctx.run.id, id: 1})
      {:ok, task_copy} = TaskFileWorker.enqueue(%Rewrite{run_id: ctx.run.id, id: 1})
      {:ok, files} = AttachmentWorker.enqueue(ctx.run.id, 1)

      other = run_fixture(ctx.workspace, %{status: :imported, created_by_id: ctx.admin.id})

      {:ok, kept} =
        %{run_id: other.id, container_key: "STRA"} |> ImportWorker.new() |> Oban.insert()

      assert {:ok, _undone} = Imports.undo_run(ctx.admin_scope, ctx.run)

      assert Repo.reload!(job).state == "cancelled"
      assert Repo.reload!(fetch).state == "cancelled"
      assert Repo.reload!(copy).state == "cancelled"
      assert Repo.reload!(task_copy).state == "cancelled"
      assert Repo.reload!(files).state == "cancelled"
      assert Repo.reload!(kept).state == "available"
    end

    # Deleting a user writes their row before their files', and so does an
    # undo whose boards hold files copied from Jira.
    test "locks who uploaded the files on the run's boards", ctx do
      [first | _rest] = run_board_ids(ctx.run)
      author = user_fixture()
      attachment_fixture(task_fixture(column(first, "Backlog")), uploaded_by: author)
      {:ok, %{confirm_name: name}} = Imports.undo_preview(ctx.admin_scope, ctx.run)
      attach_telemetry([:kanban, :repo, :query])

      assert {:ok, _undone} = Imports.undo_run(ctx.admin_scope, ctx.run, confirm_name: name)
      assert author.id in locked_users()
    end

    defp locked_users(ids \\ []) do
      receive do
        {:telemetry_event, [:kanban, :repo, :query], _measurements,
         %{source: "users", query: query, result: {:ok, %{rows: rows}}}} ->
          if query =~ "FOR KEY SHARE",
            do: locked_users(List.flatten(rows) ++ ids),
            else: locked_users(ids)

        {:telemetry_event, [:kanban, :repo, :query], _measurements, _metadata} ->
          locked_users(ids)
      after
        0 -> ids
      end
    end

    # The sign-off held the rewrites as the undo cancelled the jobs, and
    # enqueued its copy before it let them go: the job is there once the undo
    # has the locks.
    test "cancels the copy of a sign-off that commits while the undo waits for it", ctx do
      run_id = ctx.run.id
      test_pid = self()
      handler = {__MODULE__, make_ref()}

      enqueue = fn _event, _measurements, %{query: query}, _config ->
        if query =~ ~s(FROM "import_rewrites") and query =~ "FOR UPDATE" do
          :telemetry.detach(handler)
          {:ok, job} = TaskFileWorker.enqueue(%Rewrite{run_id: run_id, id: 1})
          send(test_pid, {:enqueued, job})
        end
      end

      :ok = :telemetry.attach(handler, [:kanban, :repo, :query], enqueue, nil)
      on_exit(fn -> :telemetry.detach(handler) end)

      assert {:ok, _undone} = Imports.undo_run(ctx.admin_scope, ctx.run)
      assert_received {:enqueued, job}
      assert Repo.reload!(job).state == "cancelled"
    end

    test "asks for the board's name when something changed in Stride", ctx do
      [board_id | _rest] = run_board_ids(ctx.run)
      task_fixture(column(board_id, "Backlog"), %{title: "Added in Stride"})
      name = first_name(ctx)

      assert Imports.undo_run(ctx.admin_scope, ctx.run) == {:error, :confirmation_required}

      assert Imports.undo_run(ctx.admin_scope, ctx.run, confirm_name: "Not it") ==
               {:error, :confirmation_required}

      assert %Run{status: :imported} = Repo.reload!(ctx.run)
      assert board_ids(ctx.workspace) != []

      assert {:ok, %Run{status: :undone}} =
               Imports.undo_run(ctx.admin_scope, ctx.run, confirm_name: "  #{name} ")

      assert board_ids(ctx.workspace) == []
    end

    test "a second Undo of the same run is stale", ctx do
      assert {:ok, _undone} = Imports.undo_run(ctx.admin_scope, ctx.run)
      assert Imports.undo_run(ctx.admin_scope, ctx.run) == {:error, :stale}
      assert [_one] = undone_events()
    end

    test "refuses a run that is not imported", ctx do
      fetched = %{ctx.run | status: :fetched}
      assert Imports.undo_run(ctx.admin_scope, fetched) == {:error, :invalid_transition}
    end

    test "an archived workspace refuses the undo", ctx do
      ids = run_board_ids(ctx.run)

      ctx.workspace
      |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second))
      |> Repo.update!()

      assert Imports.undo_run(ctx.admin_scope, ctx.run) == {:error, :workspace_archived}
      assert board_ids(ctx.workspace) == ids
      assert %Run{status: :imported} = Repo.reload!(ctx.run)
      assert undone_events() == []
    end

    test "a board under a legal hold refuses the whole undo", ctx do
      [board_id | _rest] = ids = run_board_ids(ctx.run)

      legal_hold_fixture(ctx.organization, ctx.admin, scope_type: :board, scope_id: board_id)

      assert Imports.undo_run(ctx.admin_scope, ctx.run) == {:error, :legal_hold}
      assert board_ids(ctx.workspace) == ids
      assert %Run{status: :imported} = Repo.reload!(ctx.run)
      assert from(l in TaskLink, where: l.run_id == ^ctx.run.id) |> Repo.aggregate(:count) > 0
      assert undone_events() == []
    end

    test "a sign-off after Undo finds its rewrite gone", ctx do
      [board_id | _rest] = run_board_ids(ctx.run)
      rewrite = drafted_rewrite_fixture(ctx.run, %Board{id: board_id})

      # The rewrite as its Rewrite page loaded it, before the undo.
      seen = Repo.preload(rewrite, :run)

      assert {:ok, _undone} = Imports.undo_run(ctx.admin_scope, ctx.run)

      admin_scope =
        ctx.admin
        |> Scope.for_user()
        |> Scope.put_organization_membership(Kanban.Organizations.get_membership(ctx.admin))
        |> Scope.put_workspace(ctx.workspace)

      assert Imports.sign_off(admin_scope, seen) == {:error, :stale}
      assert task_count([board_id]) == 0
    end
  end

  defp first_name(ctx) do
    {:ok, %{boards: [%{name: name} | _rest]}} = Imports.undo_preview(ctx.admin_scope, ctx.run)
    name
  end
end
