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

  A task on another board can have its goal, or the task it duplicates, on a
  deleted one. The delete clears that link from it, so it is locked too. So is
  a task on another board that a row of the deleted one names, such as a
  notification: a delete of the task's own board deletes the same row.

  That leaves the other tasks on other people's boards. Deleting a user clears
  them from those one by one, as it always has.
  """

  import Ecto.Query, only: [from: 2, union_all: 2]

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.ApiTokens.ApiToken
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardUser
  alias Kanban.Boards.DeletionLocks
  alias Kanban.Columns.Column
  alias Kanban.Decisions.DecisionAction
  alias Kanban.Imports.AttachmentLink
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.SourceLink
  alias Kanban.Imports.TaskLink
  alias Kanban.Labels.Label
  alias Kanban.Notifications.Notification
  alias Kanban.Repo
  alias Kanban.Tasks.ColumnLocks
  alias Kanban.Tasks.Task
  alias Kanban.Workspaces.Invitation

  @attempts 100
  # Far below Postgres' deadlock_timeout of a second.
  @lock_timeout "50ms"
  @pause_ms 50

  # Every column that names a task on a row that goes with a board, whichever
  # board the task is on, with the column that leads from the row to the board,
  # or to a row of the board's and its schema. test/kanban/boards/content_locks_test.exs
  # compares the list with the database's foreign keys.
  @task_columns [
    {ActivityEvent, :task_id, :board_id},
    {AttachmentLink, :task_id, :board_id},
    {DecisionAction, :task_id, :board_id},
    {Notification, :task_id, :board_id},
    {Rewrite, :goal_id, :board_id},
    {SourceLink, :task_id, {:rewrite_id, Rewrite}},
    {TaskLink, :task_id, :board_id},
    {"task_labels", :task_id, {:label_id, Label}}
  ]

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
  can hold while it needs something else, the tasks on other boards whose goal
  or duplicate is on them or that their rows name, and the users their rows
  name, who can no longer change. Call it in `at_once/1`.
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

    task_ids = from(t in Task, where: t.column_id in ^column_ids) |> for_update()

    from(t in Task, where: t.parent_id in ^task_ids or t.duplicate_of_id in ^task_ids)
    |> for_update()

    from(t in Task, where: t.id in subquery(named_task_ids(board_ids))) |> for_update()

    DeletionLocks.key_share(nil, DeletionLocks.user_ids(board_ids))
  end

  @doc false
  @spec task_columns() :: [{module() | String.t(), atom()}]
  def task_columns, do: Enum.map(@task_columns, fn {source, field, _key} -> {source, field} end)

  defp named_task_ids(board_ids) do
    @task_columns
    |> Enum.map(fn {source, field, key} -> named_by(source, field, key, board_ids) end)
    |> Enum.reduce(&union_all(&2, ^&1))
  end

  defp named_by(source, field, :board_id, board_ids),
    do: from(r in source, where: r.board_id in ^board_ids, select: field(r, ^field))

  defp named_by(source, field, {key, schema}, board_ids) do
    from(r in source,
      join: p in ^schema,
      on: p.id == field(r, ^key),
      where: p.board_id in ^board_ids,
      select: field(r, ^field)
    )
  end

  defp for_update(query),
    do: from(r in query, order_by: r.id, select: r.id, lock: "FOR UPDATE") |> Repo.all()
end
