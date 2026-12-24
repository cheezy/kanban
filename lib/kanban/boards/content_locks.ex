defmodule Kanban.Boards.ContentLocks do
  @moduledoc """
  Locks everything on the boards a transaction is about to delete, so that what
  other people do there at that moment (a claim, a move, a bulk action, a
  review, a sign-off, an upload, a notification, a new token or member) waits
  for the delete, or the delete for it, and Postgres aborts neither with a
  deadlock (`40P01`).

  No single order suits all of them: a board's cascade takes the tasks one
  column at a time and a bulk action by id, a review holds its task before it
  takes the Done column, and a notification holds a membership before it needs
  the board. So the locks are taken all at once or not at all: when one of them
  is held, `at_once/1` lets go of the others, waits and tries again.

  `Kanban.Boards.delete_board/2`, an account deletion
  (`Kanban.Accounts.AccountDeletion`) and Undo import
  (`Kanban.Imports.Undo.Locks`) take them after `Kanban.Boards.DeletionLocks`.
  An account deletion takes its user row in the same step: a write that holds a
  task may still need the person the task names.

  That leaves the tasks on other people's boards. Deleting a user clears them
  from those one by one, as it always has.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.ApiTokens.ApiToken
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardUser
  alias Kanban.Boards.DeletionLocks
  alias Kanban.Columns.Column
  alias Kanban.Imports.Rewrite
  alias Kanban.Repo
  alias Kanban.Tasks.ColumnLocks
  alias Kanban.Tasks.Task
  alias Kanban.Workspaces.Invitation

  @attempts 100
  # Far below Postgres' deadlock_timeout of a second.
  @lock_timeout "50ms"
  @pause_ms 50

  @doc """
  Inside the transaction that deletes the boards with ids `board_ids`: `take/1`
  through `at_once/1`.
  """
  @spec lock([integer()]) :: :ok
  def lock(board_ids) when is_list(board_ids), do: at_once(fn -> take(board_ids) end)

  @doc """
  Inside a transaction: runs `fun`, which takes locks and changes nothing, and
  returns its result. When a lock is held for longer than a moment, it lets go
  of every lock `fun` took and runs it again. After `@attempts` tries it waits
  like anyone else.
  """
  @spec at_once((-> result)) :: result when result: var
  def at_once(fun) when is_function(fun, 0) do
    Repo.query!("SAVEPOINT locks_at_once")
    %{rows: [[lock_timeout]]} = Repo.query!("SELECT current_setting('lock_timeout')")

    result = try_at_once(fun, @attempts)

    set_lock_timeout(lock_timeout)
    Repo.query!("RELEASE SAVEPOINT locks_at_once")
    result
  end

  # Going back to the savepoint puts the lock_timeout back too.
  defp try_at_once(fun, 0), do: fun.()

  defp try_at_once(fun, attempts) do
    set_lock_timeout(@lock_timeout)
    fun.()
  rescue
    error in Postgrex.Error ->
      if error.postgres[:code] != :lock_not_available, do: reraise(error, __STACKTRACE__)
      Repo.query!("ROLLBACK TO SAVEPOINT locks_at_once")
      Process.sleep(@pause_ms)
      try_at_once(fun, attempts - 1)
  end

  defp set_lock_timeout(timeout),
    do: Repo.query!("SELECT set_config('lock_timeout', $1, true)", [timeout])

  @doc """
  Locks the boards with ids `board_ids`, everything on them that another write
  can hold while it needs something else, and the users their rows name, who
  can no longer change. Call it in `at_once/1`.
  """
  @spec take([integer()]) :: :ok
  def take(board_ids) when is_list(board_ids) do
    from(b in Board, where: b.id in ^board_ids) |> for_update()

    for schema <- [Invitation, Rewrite, BoardUser, ApiToken],
        do: from(r in schema, where: r.board_id in ^board_ids) |> for_update()

    column_ids =
      from(c in Column, where: c.board_id in ^board_ids, select: c.id)
      |> Repo.all()
      |> ColumnLocks.lock()

    from(t in Task, where: t.column_id in ^column_ids) |> for_update()
    DeletionLocks.key_share(nil, DeletionLocks.user_ids(board_ids))
  end

  defp for_update(query),
    do: from(r in query, order_by: r.id, select: r.id, lock: "FOR UPDATE") |> Repo.all()
end
