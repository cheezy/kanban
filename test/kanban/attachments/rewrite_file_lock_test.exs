defmodule Kanban.Attachments.RewriteFileLockTest do
  @moduledoc """
  Shows how `Kanban.Attachments.Usage.lock_for_rewrite_file/3` meets another
  session on the same rewrite, using real, separate Postgres sessions:

    * while the other session holds the rewrite `FOR UPDATE`, as Undo import
      and a sign-off do, the lock is refused at once with
      `:storage_unavailable`. Waiting there, with the board key-share locked,
      would deadlock with an undo, which goes on to delete the board;
    * while the other session holds the board or the uploader, or has deleted
      the board without committing, it is refused in the same way: an undo of
      a large import can stay open for longer than the database timeout;
    * while the lock is held, the other session cannot change the rewrite's
      status, so a Leave in Jira waits until the file's row has committed.

  The test sandbox never commits, so a second session cannot see sandboxed
  rows. This module therefore checks out unsandboxed connections and commits
  its fixtures for real, which is why it is not async. `on_exit` deletes them
  by this test's unique slug.
  """
  use ExUnit.Case, async: false

  import Ecto.Query
  import Kanban.ImportsFixtures

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Accounts.User
  alias Kanban.Attachments.Usage
  alias Kanban.Boards.Board
  alias Kanban.Repo
  alias Kanban.Workspaces.Workspace

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    uniq = System.unique_integer([:positive])
    slug = "rewrite-file-lock-#{uniq}"
    # Registered before the first insert, so a setup that fails part-way
    # still deletes whatever it committed.
    on_exit(fn -> delete_committed(slug) end)

    workspace =
      Repo.insert!(%Workspace{name: "Rewrite file lock #{uniq}", slug: slug, personal: true})

    board = Repo.insert!(%Board{name: "Rewrite file lock #{uniq}", workspace_id: workspace.id})
    rewrite = rewrite_fixture(run_fixture(workspace, status: :imported), board)

    uploader = Repo.insert!(%User{email: "#{slug}@example.com"})

    %{board: board, rewrite: rewrite, uploader: uploader}
  end

  test "a rewrite another session has locked is refused at once, and free again after", ctx do
    {:ok, :released} =
      Postgrex.transaction(second_session(), fn other ->
        Postgrex.query!(other, "SELECT id FROM import_rewrites WHERE id = $1 FOR UPDATE", [
          ctx.rewrite.id
        ])

        assert lock(ctx) == {:error, :storage_unavailable}

        # The refusal holds nothing, so the other session can take the board.
        Postgrex.query!(other, "SELECT id FROM boards WHERE id = $1 FOR UPDATE NOWAIT", [
          ctx.board.id
        ])

        :released
      end)

    assert lock(ctx) == {:ok, {:board, ctx.board.id}}
  end

  test "a board another session has locked is refused at once, and free again after", ctx do
    assert_refused_while_locked(ctx, "boards", ctx.board.id)
  end

  test "an uploader another session has locked is refused at once, and free again after", ctx do
    assert_refused_while_locked(ctx, "users", ctx.uploader.id)
  end

  test "a board another session deletes is refused, then gone", ctx do
    other = second_session()

    {:ok, :deleted} =
      Postgrex.transaction(other, fn other ->
        Postgrex.query!(other, "DELETE FROM boards WHERE id = $1", [ctx.board.id])
        assert lock(ctx) == {:error, :storage_unavailable}
        :deleted
      end)

    assert lock(ctx) == {:error, :not_found}
  end

  test "the rewrite cannot change status until the file's transaction ends", ctx do
    other = second_session()

    # Transitions update the row without touching its key: FOR NO KEY UPDATE.
    claim = "SELECT id FROM import_rewrites WHERE id = $1 FOR NO KEY UPDATE NOWAIT"

    {:ok, :stored} =
      Repo.transact(fn ->
        assert {:ok, _scope} = Usage.lock_for_rewrite_file(ctx.rewrite.id, ctx.board.id, nil)

        assert {:error, %Postgrex.Error{postgres: %{code: :lock_not_available}}} =
                 Postgrex.query(other, claim, [ctx.rewrite.id])

        {:ok, :stored}
      end)

    assert {:ok, %{num_rows: 1}} = Postgrex.query(other, claim, [ctx.rewrite.id])
  end

  defp assert_refused_while_locked(ctx, table, id) do
    {:ok, :released} =
      Postgrex.transaction(second_session(), fn other ->
        Postgrex.query!(other, "SELECT id FROM #{table} WHERE id = $1 FOR UPDATE", [id])
        assert lock(ctx) == {:error, :storage_unavailable}
        :released
      end)

    assert lock(ctx) == {:ok, {:board, ctx.board.id}}
  end

  # A lock_timeout turns a wait into an error, so waiting fails the test
  # instead of hanging it.
  defp lock(ctx) do
    Repo.transact(fn ->
      Repo.query!("SET LOCAL lock_timeout = '2s'")
      Usage.lock_for_rewrite_file(ctx.rewrite.id, ctx.board.id, ctx.uploader.id)
    end)
  end

  # A raw connection outside the sandbox, linked to the test process, so it
  # closes with the test.
  defp second_session do
    config = Keyword.drop(Repo.config(), [:pool, :pool_size, :ownership_timeout])
    {:ok, conn} = Postgrex.start_link(config)
    conn
  end

  # on_exit runs in its own process, which needs its own connection. The run
  # is deleted with its workspace, and the rewrite with its board.
  defp delete_committed(slug) do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    workspaces = from(w in Workspace, where: w.slug == ^slug)

    from(b in Board, where: b.workspace_id in subquery(select(workspaces, [w], w.id)))
    |> Repo.delete_all()

    Repo.delete_all(workspaces)
    from(u in User, where: u.email == ^"#{slug}@example.com") |> Repo.delete_all()
  end
end
