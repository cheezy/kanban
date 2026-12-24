defmodule Kanban.Archives.RetentionRestoreRaceTest do
  @moduledoc """
  Shows that the purge keeps a task restored while its DELETE runs, using two
  real Postgres sessions: one restores the task and holds its row, the purge
  selects the task from its older snapshot and waits for that row, and the
  restore then commits.

  The sandbox never commits, so this checks out unsandboxed connections and
  commits its fixtures, which is why it is not async. They are inserted
  straight through `Repo`, so they write no audit row, and `on_exit` deletes
  them. The purge runs in a transaction that is always rolled back
  (`Kanban.LockSessions`).
  """
  use ExUnit.Case, async: false

  import Ecto.Query
  import Kanban.LockSessions, only: [start_waiting: 2, result: 1]

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Archives
  alias Kanban.Boards.Board
  alias Kanban.Columns.Column
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Workspaces.Workspace

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    name = "retention-restore-race-#{System.unique_integer([:positive])}"
    # Registered before the first insert, so a setup that fails part-way still
    # deletes whatever it committed.
    on_exit(fn -> delete_committed(name) end)

    workspace = Repo.insert!(%Workspace{name: name, slug: name, personal: true})
    board = Repo.insert!(%Board{name: name, workspace_id: workspace.id})
    column = Repo.insert!(%Column{board_id: board.id, name: "Done", position: 0})
    archived_at = :second |> DateTime.utc_now() |> DateTime.add(-60, :day)

    [restored, old] =
      for position <- 0..1 do
        Repo.insert!(%Tasks.Task{
          title: name,
          column_id: column.id,
          position: position,
          type: :work,
          archived_at: archived_at
        })
      end

    %{board: board, restored: restored, old: old}
  end

  test "a task restored while the purge waits for its row is kept", ctx do
    restore = hold_restore(ctx.restored)
    cutoff = DateTime.add(DateTime.utc_now(), -30, :day)

    purge =
      start_waiting(
        fn ->
          purged = Archives.purge_archived_before(cutoff, 100, [ctx.board.id])

          {purged,
           from(t in Tasks.Task, where: t.title == ^ctx.old.title, select: t.id) |> Repo.all()}
        end,
        1
      )

    send(restore.pid, :commit)
    assert Task.await(restore) == {:ok, :restored}

    assert result(purge) == {{1, 1}, [ctx.restored.id]}
  end

  # A session that has restored `task` and commits when told to.
  defp hold_restore(task) do
    test_pid = self()
    config = Keyword.drop(Repo.config(), [:pool, :pool_size, :ownership_timeout])
    {:ok, conn} = Postgrex.start_link(config)

    session =
      Task.async(fn ->
        Postgrex.transaction(conn, fn c ->
          Postgrex.query!(c, "UPDATE tasks SET archived_at = NULL WHERE id = $1", [task.id])
          send(test_pid, :restored)
          receive do: (:commit -> :restored)
        end)
      end)

    assert_receive :restored, 5_000
    session
  end

  # on_exit runs in its own process, which needs its own connection.
  defp delete_committed(name) do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    from(t in Tasks.Task, where: t.title == ^name) |> Repo.delete_all()
    boards = from(b in Board, where: b.name == ^name, select: b.id)
    from(c in Column, where: c.board_id in subquery(boards)) |> Repo.delete_all()
    from(b in Board, where: b.name == ^name) |> Repo.delete_all()
    from(w in Workspace, where: w.slug == ^name) |> Repo.delete_all()
  end
end
