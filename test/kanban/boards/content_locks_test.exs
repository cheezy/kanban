defmodule Kanban.Boards.ContentLocksTest do
  @moduledoc """
  Shows that what other people do on a board while it is deleted, by
  `Kanban.Boards.delete_board/2` or with its owner's account, waits for the
  delete, or the delete for it, instead of deadlocking
  (`Kanban.Boards.ContentLocks`), using real, separate Postgres sessions
  (`Kanban.LockSessions`).

  It commits its fixtures for real (`Kanban.CommittedBoards`), which is why it
  is not async; `on_exit` deletes them.
  """
  use ExUnit.Case, async: false

  import Ecto.Query
  import Kanban.AttachmentsFixtures, only: [attachment_fixture: 2, rewrite_file_fixture: 1]
  import Kanban.CommittedBoards
  import Kanban.ImportsFixtures
  import Kanban.LockSessions
  import Kanban.OrganizationsFixtures
  import Kanban.RowLockHelpers
  import Kanban.WorkspacesFixtures

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Accounts
  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.AgentActivity.Sessions
  alias Kanban.ApiTokens
  alias Kanban.ApiTokens.ApiToken
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Boards
  alias Kanban.Boards.Board
  alias Kanban.Boards.ContentLocks
  alias Kanban.Columns.Column
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.RewriteFile
  alias Kanban.Notifications
  alias Kanban.Notifications.Notification
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.BulkActions
  alias Kanban.Tasks.ColumnLocks
  alias Kanban.Tasks.Task
  alias Kanban.Workspaces
  alias Kanban.Workspaces.InvitationAcceptance

  # The statement that locks the tasks, also when it gave up on one.
  @tasks_tried ~r/FROM "tasks".*FOR UPDATE$/s

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    uniq = System.unique_integer([:positive])
    on_exit(fn -> delete_committed(uniq) end)

    owner = committed_user("owner", uniq)
    member = committed_user("member", uniq)
    {:ok, workspace} = Workspaces.ensure_personal_workspace(owner)
    board = committed_board(workspace, owner, uniq)

    attach_pauses()
    Map.merge(board, %{uniq: uniq, owner: owner, member: member, workspace: workspace})
  end

  for {name, delete} <- [
        {"a board delete", :delete_board},
        {"the owner's account deletion", :delete_account}
      ] do
    describe name do
      @describetag delete: delete

      # The token's insert needs the user and the board after the mint has
      # locked the membership.
      test "waits for the owner creating an API token", ctx do
        board = ctx.board |> Ecto.Changeset.change(ai_optimized_board: true) |> Repo.update!()

        mint =
          start_paused(
            fn -> ApiTokens.create_api_token_for_member(ctx.owner, board, %{name: "Agent"}) end,
            ~r/FROM "board_users".*FOR SHARE$/s
          )

        deletion = start_waiting(fn -> delete(ctx) end, 1)

        resume(mint)
        assert {:ok, {%ApiToken{}, _token}} = result(mint)
        assert_deleted(deletion)
      end

      # The session's insert needs the user and the board after the signal has
      # locked its token.
      test "waits for an agent's activity signal", ctx do
        token = insert_token(ctx.board, ctx.owner)
        key = String.duplicate("a", 64)
        signal = fn -> Sessions.record_signal(token, %{session_key: key, agent_name: "Agent"}) end

        signalling = start_paused(signal, ~r/FROM "api_tokens".*FOR UPDATE$/s)
        deletion = start_waiting(fn -> delete(ctx) end, 1)

        resume(signalling)
        assert {:ok, :inserted, _session} = result(signalling)
        assert_deleted(deletion)
      end

      # A completion, an unclaim or an assignment sends one, and so does a new
      # member. Its row needs the user and the board too.
      test "waits for a notification to a member", ctx do
        notify = fn ->
          attrs = %{board_id: ctx.board.id, title: "Board", dedupe_key: "lock-#{ctx.uniq}"}
          Notifications.notify(:board_access_changed, [%{id: ctx.owner.id}], attrs)
        end

        notifying = start_paused(notify, ~r/FROM "board_users".*FOR SHARE$/s)
        deletion = start_waiting(fn -> delete(ctx) end, 1)

        resume(notifying)
        assert {:ok, [%Notification{}]} = result(notifying)
        assert_deleted(deletion)
      end

      # A move writes its task twice, and Postgres then checks everyone the
      # task names.
      test "waits for a move of a task the owner created", ctx do
        task = ctx.first |> Ecto.Changeset.change(created_by_id: ctx.owner.id) |> Repo.update!()
        column = Repo.get!(Column, ctx.last.column_id)

        moving =
          start_paused(fn -> Tasks.move_task(task, column, 0) end, "pg_advisory_xact_lock($1)")

        deletion = start_waiting(fn -> delete(ctx) end, 1)

        resume(moving)
        assert {:ok, %Task{}} = result(moving)
        assert_deleted(deletion)
      end

      # As the account deletion of someone who uploads two files at the last
      # moment does.
      test "waits for someone named on the board after it read whom to lock", ctx do
        deletion = start_paused(fn -> delete(ctx) end, ~r/FROM "users".*FOR KEY SHARE$/s)

        [last, first] =
          for task <- [ctx.last, ctx.first],
              do: attachment_fixture(task, uploaded_by_id: ctx.member.id)

        leaving =
          start_paused(
            fn ->
              from(u in User, where: u.id == ^ctx.member.id, lock: "FOR UPDATE") |> Repo.one!()
              for file <- [last, first], do: clear_uploader(file)
            end,
            ~s(UPDATE "task_attachments")
          )

        resume(deletion)
        await_lock_waiters(1)
        resume(leaving)
        assert result(leaving) == [{1, nil}, {1, nil}]
        assert_deleted(deletion)
      end

      # The bulk action locks the tasks in id order, and the cascade deletes
      # them column by column: the last column's first, then the held one, then
      # the first column's, against the first column's and then the last's.
      test "waits for a bulk action on its tasks", ctx do
        [held, first] =
          for %{column_id: id} <- [ctx.last, ctx.first], do: insert_task(%{id: id}, position: 1)

        archive = fn ->
          scope = Scope.for_user(ctx.owner)
          BulkActions.archive(scope, ctx.board, [ctx.last.id, held.id, first.id])
        end

        holder = hold(held, "FOR SHARE")
        archiving = start_waiting(archive, 1)
        deletion = start_paused_or_waiting(fn -> delete(ctx) end, @tasks_tried, 2)

        release(holder)
        resume(deletion)
        assert {:ok, _summary} = result(archiving)
        assert_deleted(deletion)
      end

      # As removing a member does, whose claims go back to Ready.
      test "holds no column while it waits for a member change", ctx do
        removal =
          start_paused(
            fn ->
              from(b in Board, where: b.id == ^ctx.board.id, lock: "FOR UPDATE") |> Repo.one!()
              ColumnLocks.lock([ctx.first.column_id])
            end,
            ~r/FROM "boards".*FOR UPDATE$/s
          )

        deletion = start_waiting(fn -> delete(ctx) end, 1)

        resume(removal)
        assert result(removal) == [ctx.first.column_id]
        assert_deleted(deletion)
      end

      # As a review does, and then a write that names the board.
      test "holds no column and no board while it waits for a task", ctx do
        review =
          start_paused(
            fn ->
              from(t in Task, where: t.id == ^ctx.last.id, lock: "FOR UPDATE") |> Repo.one!()
              insert_token(ctx.board, ctx.member)
              ColumnLocks.lock([ctx.last.column_id])
            end,
            ~r/FROM "tasks".*FOR UPDATE$/s
          )

        deletion = start_paused_or_waiting(fn -> delete(ctx) end, @tasks_tried, 1)
        resume(deletion)
        resume(review)

        assert result(review) == [ctx.last.column_id]
        assert_deleted(deletion)
      end

      test "waits for a sign-off that then writes to the board", ctx do
        rewrite = rewrite_on(ctx)

        sign_off =
          start_paused(
            fn ->
              from(r in Rewrite, where: r.id == ^rewrite.id, lock: "FOR UPDATE") |> Repo.one!()
              ColumnLocks.lock([ctx.first.column_id])
            end,
            ~r/FROM "import_rewrites".*FOR UPDATE$/s
          )

        deletion = start_waiting(fn -> delete(ctx) end, 1)

        resume(sign_off)
        assert result(sign_off) == [ctx.first.column_id]
        assert_deleted(deletion)
      end

      # As the copy of a rewrite's file onto a task does. The delete clears the
      # link from the other board's task after it has deleted the file.
      for {name, field} <- [{"child", :parent_id}, {"duplicate", :duplicate_of_id}] do
        test "waits for a file copied onto a #{name} on another board", ctx do
          file = ctx |> rewrite_on() |> rewrite_file_fixture()
          {:ok, workspace} = Workspaces.ensure_personal_workspace(ctx.member)
          %{first: elsewhere} = committed_board(workspace, ctx.member, ctx.uniq)

          elsewhere
          |> Ecto.Changeset.change([{unquote(field), ctx.first.id}])
          |> Repo.update!()

          copying =
            start_paused(
              fn ->
                from(t in Task, where: t.id == ^elsewhere.id, lock: "FOR UPDATE") |> Repo.one!()
                from(f in RewriteFile, where: f.id == ^file.id) |> Repo.delete_all()
              end,
              ~r/FROM "tasks".*FOR UPDATE$/s
            )

          deletion = start_waiting(fn -> delete(ctx) end, 1)

          resume(copying)
          assert result(copying) == {1, nil}
          assert_deleted(deletion)
        end
      end

      test "makes accepting an invitation sent after it read them wait", ctx do
        their_read = ~r/FROM "workspace_invitations".*"board_id" (= ANY|IN)/s
        deletion = start_paused(fn -> delete(ctx) end, their_read)

        invitation =
          invitation_fixture(ctx.workspace,
            email: ctx.member.email,
            role: nil,
            board_id: ctx.board.id,
            board_access: :modify,
            invited_by_id: ctx.owner.id
          )

        accepting =
          start_paused_or_waiting(
            fn -> InvitationAcceptance.run(ctx.member, id: invitation.id) end,
            ~r/FROM "workspace_invitations".*FOR UPDATE$/s,
            1
          )

        resume(deletion)
        await_lock_waiters(1)
        resume(accepting)
        assert_deleted(deletion)
        assert {:ok, %{board: %Board{}}} = result(accepting)
      end
    end
  end

  # Rows that go with one board and name a task on the other are deleted by both
  # cascades: by the first in the order they were written, and by the second
  # column by column. Each held one the other needed next.
  for {name, rows} <- [{"source links", :source_links}, {"notifications", :notifications}] do
    test "deletes of a board and of the one its tasks moved to wait on their #{name}", ctx do
      {:ok, workspace} = Workspaces.ensure_personal_workspace(ctx.member)
      other = committed_board(workspace, ctx.member, ctx.uniq)
      second = insert_task(%{id: other.first.column_id}, position: 1)

      [_last, held, _first] = insert_rows(unquote(rows), ctx, [other.last, second, other.first])

      holder = hold(held, "FOR SHARE")
      deletion = start_waiting(fn -> Boards.delete_board(ctx.board, ctx.owner) end, 1)
      other_deletion = start_waiting(fn -> Boards.delete_board(other.board, ctx.member) end, 2)

      release(holder)
      assert {:ok, %Board{}} = result(deletion)
      assert {:ok, %Board{}} = result(other_deletion)
    end
  end

  # A new table whose rows go with a board and name a task has to be added to
  # ContentLocks, or deleting two boards that share one can deadlock again.
  test "covers every foreign key to tasks on a row that goes with a board" do
    %{rows: rows} =
      Repo.query!("""
      WITH RECURSIVE keys AS (
        SELECT c.conrelid, c.confrelid, a.attname, c.confdeltype
        FROM pg_constraint c
        JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
        WHERE c.contype = 'f'
      ),
      deleted (id) AS (
        SELECT 'boards'::regclass::oid
        UNION
        SELECT keys.conrelid FROM keys JOIN deleted ON keys.confrelid = deleted.id
        WHERE keys.confdeltype = 'c' AND keys.conrelid <> 'tasks'::regclass
      )
      SELECT keys.conrelid::regclass::text, keys.attname::text FROM keys
      WHERE keys.confrelid = 'tasks'::regclass AND keys.conrelid IN (SELECT id FROM deleted)
      """)

    covered =
      for {source, field} <- ContentLocks.task_columns(), do: [table(source), to_string(field)]

    assert Enum.sort(covered) == Enum.sort(rows)
  end

  test "a delete goes on when a task is let go", ctx do
    holder = hold(ctx.first, "FOR SHARE")
    deletion = start_paused(fn -> Boards.delete_board(ctx.board, ctx.owner) end, @tasks_tried)

    resume(deletion)
    release(holder)
    assert {:ok, %Board{}} = result(deletion)
  end

  test "lock/1 locks nothing without a board" do
    {result, locks} = row_locks(fn -> Repo.transact(fn -> {:ok, ContentLocks.lock([])} end) end)

    assert result == {:ok, :ok}
    assert locks != []
    assert for({_table, _strength, [_ | _]} = lock <- locks, do: lock) == []
  end

  describe "at_once/1" do
    test "returns what the function returns and puts the lock_timeout back" do
      Repo.transact(fn ->
        Repo.query!("SET LOCAL lock_timeout = '7s'")

        assert ContentLocks.at_once(fn -> {:locked, lock_timeout()} end) == {:locked, "50ms"}
        assert lock_timeout() == "7s"
        {:ok, :done}
      end)
    end

    test "lets go of every lock before it tries again", ctx do
      holder = hold(ctx.last, "FOR UPDATE")

      locking =
        start_paused(
          fn ->
            ContentLocks.at_once(fn ->
              for %{id: id} <- [ctx.first, ctx.last],
                  do: from(t in Task, where: t.id == ^id, lock: "FOR UPDATE") |> Repo.one!()
            end)
          end,
          "ROLLBACK TO SAVEPOINT"
        )

      other = hold(ctx.first, "FOR UPDATE NOWAIT")
      release(other)
      release(holder)
      resume(locking)
      assert [%Task{}, %Task{}] = result(locking)
    end

    test "raises any other error at once" do
      assert_raise Postgrex.Error, ~r/division_by_zero/, fn ->
        Repo.transact(fn ->
          ContentLocks.at_once(fn ->
            send(self(), :tried)
            Repo.query!("SELECT 1/0")
          end)
        end)
      end

      assert_received :tried
      refute_received :tried
    end
  end

  defp lock_timeout do
    %{rows: [[timeout]]} = Repo.query!("SELECT current_setting('lock_timeout')")
    timeout
  end

  defp clear_uploader(%{id: id}),
    do:
      from(a in TaskAttachment, where: a.id == ^id) |> Repo.update_all(set: [uploaded_by_id: nil])

  defp delete(%{delete: :delete_board} = ctx), do: Boards.delete_board(ctx.board, ctx.owner)

  defp delete(%{delete: :delete_account} = ctx) do
    ctx.owner
    |> Scope.for_user()
    |> Accounts.delete_own_account(committed_password(), "delete my account")
  end

  defp assert_deleted(deletion) do
    case result(deletion) do
      {:ok, %{user: %User{}}} -> :ok
      other -> assert {:ok, %Board{}} = other
    end
  end

  defp table(name) when is_binary(name), do: name
  defp table(schema), do: schema.__schema__(:source)

  defp insert_rows(:source_links, ctx, tasks) do
    rewrite = rewrite_on(ctx)

    for {task, index} <- Enum.with_index(tasks),
        do: source_link_fixture(rewrite, task, external_id: "link-#{index}")
  end

  defp insert_rows(:notifications, ctx, tasks) do
    for task <- tasks do
      Repo.insert!(%Notification{
        board_id: ctx.board.id,
        task_id: task.id,
        user_id: ctx.owner.id,
        event_type: :board_access_changed,
        title: "Board access changed",
        dedupe_key: "content-locks-#{task.id}"
      })
    end
  end

  # Import runs belong to an Organization's workspace. The board's own
  # workspace does not matter to a sign-off's locks.
  defp rewrite_on(ctx) do
    organization = organization_fixture(name: committed_name(ctx.uniq))

    organization
    |> org_workspace_fixture(name: committed_name(ctx.uniq))
    |> run_fixture(status: :imported)
    |> rewrite_fixture(ctx.board)
  end
end
