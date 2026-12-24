defmodule Kanban.Attachments.ImportFileLockTest do
  @moduledoc """
  Shows how `Kanban.Attachments.import_attachment/4` meets another session on
  its run, using real, separate Postgres sessions:

    * while the other session holds the run `FOR UPDATE`, as Undo import does
      before it deletes the run's boards, the store is refused at once with
      `:storage_unavailable` and holds no lock on the board. Waiting there, or
      taking the board first, would deadlock with the undo;
    * once that session has moved the run to `undone`, the store is refused
      for good;
    * a task another session is moving to another column still gets its file,
      once the move has committed.

  The test sandbox never commits, so a second session cannot see sandboxed
  rows. This module therefore checks out unsandboxed connections and commits
  its fixtures for real, which is why it is not async. `on_exit` deletes them
  by this test's unique slug.
  """
  use ExUnit.Case, async: false

  import Ecto.Query
  import Kanban.AttachmentHookStorage, only: [use_hook_storage: 0]
  import Kanban.ImportsFixtures

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Attachments
  alias Kanban.Attachments.BlobDeletion
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Boards.Board
  alias Kanban.Columns.Column
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias Kanban.Workspaces.Workspace

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    use_hook_storage()

    uniq = System.unique_integer([:positive])
    slug = "import-file-lock-#{uniq}"
    # Registered before the first insert, so a setup that fails part-way
    # still deletes whatever it committed.
    on_exit(fn -> delete_committed(slug) end)

    workspace =
      Repo.insert!(%Workspace{name: "Import file lock #{uniq}", slug: slug, personal: true})

    board = Repo.insert!(%Board{name: "Import file lock #{uniq}", workspace_id: workspace.id})
    column = Repo.insert!(%Column{name: "Doing", position: 0, board_id: board.id})

    task =
      Repo.insert!(%Task{
        title: "Imported",
        position: 0,
        type: :work,
        priority: :medium,
        identifier: "W#{uniq}",
        column_id: column.id
      })

    run = run_fixture(workspace, status: :imported)
    %{board: board, run: run, link: task_link_fixture(board, task, run_id: run.id)}
  end

  test "a run another session has locked is refused at once, and free again after", ctx do
    {:ok, :released} =
      Postgrex.transaction(second_session(), fn other ->
        lock_run(other, ctx)
        assert import_file(ctx) == {:error, :storage_unavailable}

        # The refusal holds nothing, so the undo can delete the board.
        Postgrex.query!(other, "SELECT id FROM boards WHERE id = $1 FOR UPDATE NOWAIT", [
          ctx.board.id
        ])

        :released
      end)

    assert {:ok, %TaskAttachment{}} = import_file(ctx)
  end

  test "a run another session undoes is refused for good", ctx do
    {:ok, :undone} =
      Postgrex.transaction(second_session(), fn other ->
        lock_run(other, ctx)

        Postgrex.query!(other, "UPDATE import_runs SET status = 'undone' WHERE id = $1", [
          ctx.run.id
        ])

        assert import_file(ctx) == {:error, :storage_unavailable}
        :undone
      end)

    assert import_file(ctx) == {:error, :import_closed}
  end

  test "the undo waits for a file that is being stored", ctx do
    # Right after the store has inserted the attachment, still in its
    # transaction and before the link, whose own reference locks the run too.
    try_lock_after(~s(INSERT INTO "task_attachments"), "import_runs", ctx.run.id)
    assert {:ok, %TaskAttachment{}} = import_file(ctx)

    assert_received {:locked, {:error, %Postgrex.Error{postgres: %{code: :lock_not_available}}}}
  end

  test "a job listing files as not copied waits for a file that is being stored", ctx do
    # The last statement of the store's transaction that names the list. The
    # link lists nothing yet, so the lock is all that holds the other job.
    try_lock_after(~s(FROM "import_attachment_links"), "import_task_links", ctx.link.id)
    assert {:ok, %TaskAttachment{}} = import_file(ctx)

    assert {:error, %Postgrex.Error{postgres: %{code: :lock_not_available}}} = last_try()
  end

  test "a file is stored on a task that is moved to another column meanwhile", ctx do
    done = Repo.insert!(%Column{name: "Done", position: 1, board_id: ctx.board.id})
    other = second_session()

    {:ok, store} =
      Postgrex.transaction(other, fn other ->
        Postgrex.query!(other, "UPDATE tasks SET column_id = $1 WHERE id = $2", [
          done.id,
          ctx.link.task_id
        ])

        store = Elixir.Task.async(fn -> import_file_unsandboxed(ctx) end)
        await_waiting(~s(FROM "tasks"))
        store
      end)

    assert {:ok, %TaskAttachment{}} = Elixir.Task.await(store)
  end

  defp import_file_unsandboxed(ctx) do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    import_file(ctx)
  end

  # Until a session waits for a lock with a query that holds `text`.
  defp await_waiting(text, attempts \\ 300) do
    %{rows: [[waiting]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() " <>
          "AND wait_event_type = 'Lock' AND strpos(query, $1) > 0",
        [text]
      )

    cond do
      waiting > 0 ->
        :ok

      attempts == 0 ->
        flunk("no session waits for a lock with #{text}")

      true ->
        Process.sleep(10)
        await_waiting(text, attempts - 1)
    end
  end

  # Every time this process has sent a query with `text`, another session
  # tries to lock the row `id` of `table`, and the test is told.
  defp try_lock_after(text, table, id) do
    other = second_session()
    test_pid = self()
    handler = {__MODULE__, make_ref()}

    try_lock = fn _event, _measurements, %{query: query}, _config ->
      if self() == test_pid and query =~ text do
        sql = "SELECT id FROM #{table} WHERE id = $1 FOR UPDATE NOWAIT"
        send(test_pid, {:locked, Postgrex.query(other, sql, [id])})
      end
    end

    :ok = :telemetry.attach(handler, [:kanban, :repo, :query], try_lock, nil)
    on_exit(fn -> :telemetry.detach(handler) end)
  end

  defp last_try(last \\ nil) do
    receive do
      {:locked, result} -> last_try(result)
    after
      0 -> last
    end
  end

  defp lock_run(other, ctx),
    do:
      Postgrex.query!(other, "SELECT id FROM import_runs WHERE id = $1 FOR UPDATE", [ctx.run.id])

  defp import_file(ctx) do
    {:ok, path} = Plug.Upload.random_file("import-file-lock")
    File.write!(path, "notes")
    upload = %{path: path, filename: "notes.txt", content_type: "text/plain"}
    Attachments.import_attachment(ctx.link, "77", upload, %{})
  end

  # A raw connection outside the sandbox, linked to the test process, so it
  # closes with the test.
  defp second_session do
    config = Keyword.drop(Repo.config(), [:pool, :pool_size, :ownership_timeout])
    {:ok, conn} = Postgrex.start_link(config)
    conn
  end

  # Runs in on_exit's own process, so it checks out its own connection. The
  # deleted attachments queue their blobs, so those rows go too.
  defp delete_committed(slug) do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    workspaces = from(w in Workspace, where: w.slug == ^slug)
    boards = from(b in Board, where: b.workspace_id in subquery(select(workspaces, [w], w.id)))
    prefixes = boards |> select([b], b.id) |> Repo.all() |> Enum.map(&"boards/#{&1}/%")

    Repo.delete_all(boards)
    Repo.delete_all(workspaces)

    for prefix <- prefixes,
        do: from(d in BlobDeletion, where: like(d.storage_key, ^prefix)) |> Repo.delete_all()
  end
end
