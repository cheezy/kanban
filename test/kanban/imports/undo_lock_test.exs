defmodule Kanban.Imports.UndoLockTest do
  @moduledoc """
  Shows that Undo import (`Kanban.Imports.Undo.undo/3`) and the deletion of an
  account that uploaded the run's source files take their locks in the same
  order (the Organization row, then the user row, then the rest), so the
  deletion waits for the undo instead of deadlocking, using real, separate
  Postgres sessions.

  Deleting a user sets `uploaded_by_id` to NULL on their files, in the order
  the database finds them, while an undo deletes the same files board by
  board. The fixtures put the file of the board deleted last first, so each
  session held a file the other needed next, and Postgres aborted one with
  `40P01`.

  The interleaving is made deterministic by a third session that holds the
  second board's column. The undo deletes the first board and blocks there,
  then the deletion starts and blocks, and `pg_stat_activity` confirms each is
  waiting before the column is released.

  The second half of the module does the same for people working on the run's
  boards during an undo (`Kanban.Imports.Undo.Locks`): one deletes a task or
  a board, adds a task or uploads a file. There each session stops itself at
  a chosen statement (`pause_at/1`) and goes on when the test says so.

  The test sandbox never commits, so these sessions cannot see sandboxed rows.
  This module therefore checks out unsandboxed connections and commits its
  fixtures for real, which is why it is not async; `on_exit` deletes them. The
  undo and the deletion each run inside a transaction that is always rolled
  back, so neither commits an audit row, which could never be deleted.
  """
  use ExUnit.Case, async: false

  import Ecto.Query
  import Kanban.AttachmentsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WebhooksFixtures
  import Kanban.WorkspacesFixtures

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Accounts
  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Attachments.BlobDeletion
  alias Kanban.Attachments.Usage
  alias Kanban.AuditLog
  alias Kanban.Boards
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns.Column
  alias Kanban.FeatureFlags
  alias Kanban.Imports.Run
  alias Kanban.Imports.RunBoard
  alias Kanban.Imports.Undo
  alias Kanban.Organizations.Organization
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.ColumnLocks
  alias Kanban.Workspaces.Workspace

  @password "hello world!"

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    uniq = System.unique_integer([:positive])
    # Registered before the first insert, so a setup that fails part-way
    # still deletes whatever it committed.
    on_exit(fn -> delete_committed(uniq) end)

    importer = committed_user("importer", uniq)
    uploader = committed_user("uploader", uniq)
    member = committed_user("member", uniq)
    organization = organization_fixture(name: name(uniq))
    organization_member_fixture(organization, importer, :org_admin)
    workspace = org_workspace_fixture(organization, name: name(uniq))
    run = run_fixture(workspace, status: :imported)

    [first, second] =
      for key <- ["A", "B"] do
        board = Repo.insert!(%Board{name: "#{key} #{uniq}", workspace_id: workspace.id})

        %RunBoard{run_id: run.id, board_id: board.id, container_key: key, status: :written}
        |> Repo.insert!()

        board
      end

    for board <- [second, first] do
      run |> rewrite_fixture(board) |> rewrite_file_fixture(uploaded_by_id: uploader.id)
    end

    %{
      importer: importer,
      uploader: uploader,
      member: member,
      organization: organization,
      run: run,
      first: first,
      second: second
    }
  end

  test "an admin deleting a source file's uploader waits for an undo, without a deadlock", ctx do
    assert {:ok, %User{}} = delete_during_undo(ctx, fn -> delete_as_admin(ctx) end)
  end

  test "the deletion waits before it touches the uploader's endpoints on the run's boards", ctx do
    webhook_endpoint_fixture(ctx.second, created_by_id: ctx.uploader.id)

    assert {:ok, %User{}} = delete_during_undo(ctx, fn -> delete_as_admin(ctx) end)
  end

  test "a member deleting their own account waits for an undo, without a deadlock", ctx do
    organization_member_fixture(ctx.organization, ctx.uploader)

    assert {:ok, %{user: %User{}}} =
             delete_during_undo(ctx, fn -> delete_own_account(ctx.uploader) end)
  end

  describe "someone working on the run's boards during an undo" do
    setup ctx do
      attach_pauses()
      column = Repo.insert!(%Column{name: "Doing", position: 0, board_id: ctx.first.id})
      goal = insert_task(column, :goal, 0)
      child = insert_task(column, :work, 1, parent_id: goal.id)

      for {task, id} <- [{goal, "1"}, {child, "2"}],
          do: task_link_fixture(ctx.first, task, run_id: ctx.run.id, external_id: id)

      %{column: column, goal: goal, child: child}
    end

    test "a task delete waits for an undo that has deleted the links", ctx do
      undo = start_undo(ctx, ~s(DELETE FROM "import_task_links"))
      undo_pid = await_paused()
      delete = start_rolled_back(fn -> Tasks.delete_task(ctx.child, ctx.importer) end)
      await_lock_waiters(1)

      send(undo_pid, :resume)
      finish_undo(undo)
      assert {:error, {:rolled_back, {:ok, %Tasks.Task{}}}} = Task.await(delete)
    end

    test "a board delete waits for an undo that holds the rewrites", ctx do
      Repo.insert!(%BoardUser{board_id: ctx.first.id, user_id: ctx.importer.id, access: :owner})
      undo = start_undo(ctx, ~r/FROM "import_rewrites".*FOR UPDATE/s)
      undo_pid = await_paused()
      delete = start_rolled_back(fn -> Boards.delete_board(ctx.first, ctx.importer) end)
      await_lock_waiters(1)

      send(undo_pid, :resume)
      finish_undo(undo)
      assert {:error, {:rolled_back, {:ok, %Board{}}}} = Task.await(delete)
    end

    # The undo holds the tasks, and the board's cascade then needs the
    # membership the account deletion has already deleted.
    test "a member with no files on the boards deleting their account waits for an undo", ctx do
      Repo.insert!(%BoardUser{board_id: ctx.first.id, user_id: ctx.member.id, access: :modify})
      ctx.child |> Ecto.Changeset.change(assigned_to_id: ctx.member.id) |> Repo.update!()

      undo = start_undo(ctx, ~r/FROM "tasks".*FOR UPDATE$/s)
      undo_pid = await_paused()
      deletion = start_rolled_back(fn -> delete_own_account(ctx.member) end)
      await_lock_waiters(1)

      send(undo_pid, :resume)
      finish_undo(undo)
      assert {:error, {:rolled_back, {:ok, %{user: %User{}}}}} = Task.await(deletion)
    end

    # The delete of a goal's last task goes on to the goal, which comes first
    # by id.
    test "an undo holds no other task while it waits for one", ctx do
      delete =
        start_rolled_back(fn ->
          pause_at(~s(DELETE FROM "tasks"))
          Tasks.delete_task(ctx.child, ctx.importer)
        end)

      delete_pid = await_paused()
      undo = start_undo(ctx, ~r/FROM "tasks".*FOR UPDATE$/s)
      undo_pid = await_paused()

      send(delete_pid, :resume)
      assert {:error, {:rolled_back, {:ok, %Tasks.Task{}}}} = Task.await(delete)
      send(undo_pid, :resume)
      finish_undo(undo)
    end

    test "an undo waits for a task being added under a goal", ctx do
      add =
        start_rolled_back(fn ->
          ColumnLocks.lock_board_columns(ctx.first.id)
          insert_task(ctx.column, :work, 2, parent_id: ctx.goal.id)
          pause()
          ctx.goal |> Ecto.Changeset.change(position: 9) |> Repo.update()
        end)

      add_pid = await_paused()
      undo = start_undo(ctx)
      await_lock_waiters(1)

      send(add_pid, :resume)
      assert {:error, {:rolled_back, {:ok, %Tasks.Task{position: 9}}}} = Task.await(add)
      finish_undo(undo)
    end

    test "an undo waits for a file being uploaded", ctx do
      upload =
        start_rolled_back(fn ->
          pause_at(~r/FROM "boards".*FOR KEY SHARE/s)
          Usage.lock_for_upload(ctx.child.id, board_id: ctx.first.id)
        end)

      upload_pid = await_paused()
      undo = start_undo(ctx)
      await_lock_waiters(1)

      send(upload_pid, :resume)
      assert {:error, {:rolled_back, {:ok, {:organization, _id}}}} = Task.await(upload)
      finish_undo(undo)
    end
  end

  # The undo's own part went through, audit row included.
  defp finish_undo(undo) do
    assert_receive {:undo_done, {:ok, %Run{status: :undone}}, 1 = _audit_rows}, 6_000
    send(undo.pid, :finish)
    assert Task.await(undo) == {:error, :rolled_back}
  end

  defp insert_task(column, type, position, fields \\ []) do
    %Tasks.Task{
      title: "Imported",
      type: type,
      priority: :medium,
      position: position,
      identifier: "X#{System.unique_integer([:positive])}",
      column_id: column.id
    }
    |> struct!(fields)
    |> Repo.insert!()
  end

  # -- pauses -------------------------------------------------------------------

  # Lets a session stop itself right after it has sent a statement.
  defp attach_pauses do
    handler = {__MODULE__, make_ref()}
    on_query = &__MODULE__.pause_after/4
    :ok = :telemetry.attach(handler, [:kanban, :repo, :query], on_query, self())
    on_exit(fn -> :telemetry.detach(handler) end)
  end

  @doc false
  def pause_after(_event, _measurements, %{query: query}, test_pid) do
    case Process.get(:pause_at) do
      {^test_pid, text} -> if query =~ text, do: pause()
      nil -> :ok
    end
  end

  # From the next statement that matches `text`, once.
  defp pause_at(nil), do: :ok
  defp pause_at(text), do: Process.put(:pause_at, {hd(Process.get(:"$callers")), text})

  defp pause do
    Process.delete(:pause_at)
    send(hd(Process.get(:"$callers")), {:paused, self()})
    receive do: (:resume -> :ok)
  end

  defp await_paused do
    assert_receive {:paused, pid}, 5_000
    pid
  end

  defp delete_as_admin(ctx),
    do: Accounts.delete_user(ctx.uploader, %{ctx.importer | type: :admin})

  defp delete_own_account(user) do
    user |> Scope.for_user() |> Accounts.delete_own_account(@password, "delete my account")
  end

  # Runs `delete_fun` while the undo is between its two boards, asserts the
  # undo completes with its audit row, and returns what the deletion then did.
  defp delete_during_undo(ctx, delete_fun) do
    holder = hold_new_column(ctx.second)
    await_lock_waiters(0)
    undo = start_undo(ctx)
    await_lock_waiters(1)
    deletion = start_rolled_back(delete_fun)
    await_lock_waiters(2)

    send(holder.pid, :proceed)
    assert Task.await(holder) == {:ok, :released}
    assert_receive {:undo_done, {:ok, %Run{status: :undone}}, 1 = _audit_rows}, 6_000
    await_lock_waiters(1)

    send(undo.pid, :finish)
    assert Task.await(undo) == {:error, :rolled_back}
    assert {:error, {:rolled_back, result}} = Task.await(deletion)
    result
  end

  # The real undo, in a transaction that waits for :finish and is then rolled
  # back. The flag is set inside it, so it is rolled back too.
  defp start_undo(ctx, pause_at \\ nil) do
    test_pid = self()

    start_transaction(fn ->
      :ok = FeatureFlags.enable_for_user(:jira_import, ctx.importer)
      scope = Scope.for_user(ctx.importer)
      pause_at(pause_at)
      result = Undo.undo(scope, ctx.run, confirm_name: ctx.first.name)
      # A deadlock on the audit row's insert only loses the row, so count it.
      filters = [action: :import_run_undone, organization_id: ctx.organization.id]
      send(test_pid, {:undo_done, result, length(AuditLog.list_events(filters))})
      receive do: (:finish -> Repo.rollback(:rolled_back))
    end)
  end

  defp start_rolled_back(fun),
    do: start_transaction(fn -> Repo.rollback({:rolled_back, fun.()}) end)

  # A deadlock surfaces as a Postgrex.Error (40P01) from whichever session
  # Postgres aborts; it is returned so the assertions show it. lock_timeout
  # turns a wait that never ends into an error too.
  defp start_transaction(fun) do
    Task.async(fn ->
      :ok = Sandbox.checkout(Repo, sandbox: false)

      try do
        Repo.transaction(fn ->
          Repo.query!("SET LOCAL lock_timeout = '5s'")
          fun.()
        end)
      rescue
        error in Postgrex.Error -> {:raised, error.postgres && error.postgres.code}
      end
    end)
  end

  # A session that key-share locks a column added to `board`, the first thing
  # on it the undo deletes, so it stops there until told to proceed.
  defp hold_new_column(board) do
    column = Repo.insert!(%Column{name: "Doing", position: 0, board_id: board.id})
    test_pid = self()
    config = Keyword.drop(Repo.config(), [:pool, :pool_size, :ownership_timeout])
    {:ok, conn} = Postgrex.start_link(config)

    holder =
      Task.async(fn ->
        Postgrex.transaction(conn, fn c ->
          Postgrex.query!(c, "SELECT id FROM columns WHERE id = $1 FOR KEY SHARE", [column.id])

          send(test_pid, :holding)
          receive do: (:proceed -> :released)
        end)
      end)

    assert_receive :holding, 5_000
    holder
  end

  defp await_lock_waiters(expected, attempts \\ 300)

  defp await_lock_waiters(expected, 0),
    do: flunk("expected #{expected} sessions waiting on a lock, saw #{lock_waiters()}")

  defp await_lock_waiters(expected, attempts) do
    if lock_waiters() == expected do
      :ok
    else
      Process.sleep(10)
      await_lock_waiters(expected, attempts - 1)
    end
  end

  defp lock_waiters do
    %{rows: [[count]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_stat_activity " <>
          "WHERE datname = current_database() AND wait_event_type = 'Lock'"
      )

    count
  end

  defp name(uniq), do: "Undo lock #{uniq}"
  defp email(who, uniq), do: "undo-lock-#{who}-#{uniq}@example.com"

  defp committed_user(who, uniq) do
    Repo.insert!(%User{email: email(who, uniq), hashed_password: Bcrypt.hash_pwd_salt(@password)})
  end

  # on_exit runs in its own process, which needs its own connection. The run
  # goes with its workspace, and the rewrites, files and endpoints with their
  # boards. The board trigger queues the files' blobs, which never existed.
  defp delete_committed(uniq) do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    workspaces = from(w in Workspace, where: w.name == ^name(uniq))
    organizations = from(o in Organization, where: o.name == ^name(uniq))
    boards = from(b in Board, where: b.workspace_id in subquery(select(workspaces, [w], w.id)))

    board_ids = boards |> select([b], b.id) |> Repo.all()
    Repo.delete_all(boards)

    for id <- board_ids do
      from(d in BlobDeletion, where: like(d.storage_key, ^"boards/#{id}/%"))
      |> Repo.delete_all()
    end

    Repo.delete_all(workspaces)

    from(m in OrganizationMember,
      where: m.organization_id in subquery(select(organizations, [o], o.id))
    )
    |> Repo.delete_all()

    Repo.delete_all(organizations)

    emails = Enum.map(["importer", "uploader", "member"], &email(&1, uniq))
    from(u in User, where: u.email in ^emails) |> Repo.delete_all()
  end
end
