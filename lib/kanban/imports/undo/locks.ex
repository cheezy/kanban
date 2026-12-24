defmodule Kanban.Imports.Undo.Locks do
  @moduledoc """
  The rows and columns `Kanban.Imports.Undo` locks before it deletes
  anything, so that what other people do on the run's boards at that moment
  waits for the undo, or the undo for them, and Postgres aborts neither with
  a deadlock (`40P01`).

  Call them inside the undo's transaction, in this order, with the run
  already locked:

    1. `boards/1` locks the run's boards against a board delete, which holds
       its board and then deletes the rewrites on it. A sign-off, which holds
       its rewrite and then writes to the board, is not held up.
    2. `rewrites/1` locks the run's rewrites, waiting for such a sign-off.
    3. `contents/1` takes what a task's delete, move or upload may hold: the
       columns, as every writer that moves tasks does first
       (`Kanban.Tasks.ColumnLocks`), then the boards against everyone, then
       their tasks.

  A task's delete holds the task and then clears it from its import link, so
  the tasks must be held before the links are deleted. No single order suits
  every holder of several tasks: deleting the last task of a goal goes on to
  the goal, while deleting a goal goes on to its tasks. So the tasks are
  taken all at once or not at all, and tried again: while the undo waits for
  one it holds none. After `@attempts` tries it waits like anyone else.
  """

  import Ecto.Query, only: [from: 2, lock: 2]

  alias Kanban.Boards.Board
  alias Kanban.Columns.Column
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Run
  alias Kanban.Imports.RunBoard
  alias Kanban.Repo
  alias Kanban.Tasks.ColumnLocks
  alias Kanban.Tasks.Task

  @attempts 100
  @pause_ms 50

  @doc "Locks the boards `run` created: see the moduledoc."
  @spec boards(Run.t()) :: :ok
  def boards(%Run{} = run), do: run |> board_query() |> lock("FOR NO KEY UPDATE") |> take()

  @doc "Locks the rewrites of `run`, waiting for a sign-off that holds one."
  @spec rewrites(Run.t()) :: :ok
  def rewrites(%Run{id: run_id}) do
    from(r in Rewrite, where: r.run_id == ^run_id, order_by: r.id, select: r.id)
    |> lock("FOR UPDATE")
    |> take()
  end

  @doc "Locks everything on the boards `run` created: see the moduledoc."
  @spec contents(Run.t()) :: :ok
  def contents(%Run{} = run) do
    boards = board_query(run)

    from(c in Column, where: c.board_id in subquery(boards), select: c.id)
    |> Repo.all()
    |> ColumnLocks.lock()

    boards |> lock("FOR UPDATE") |> take()
    boards |> task_query() |> take_tasks(@attempts)
  end

  defp board_query(%Run{id: run_id}) do
    created = from(b in RunBoard, where: b.run_id == ^run_id, select: b.board_id)
    from(b in Board, where: b.id in subquery(created), order_by: b.id, select: b.id)
  end

  defp task_query(boards) do
    columns = from(c in Column, where: c.board_id in subquery(boards), select: c.id)
    from(t in Task, where: t.column_id in subquery(columns), order_by: t.id, select: t.id)
  end

  defp take_tasks(tasks, 0), do: tasks |> lock("FOR UPDATE") |> take()

  # The savepoint lets go of the tasks a failed try did lock, and keeps the
  # transaction usable.
  defp take_tasks(tasks, attempts) do
    tasks |> lock("FOR UPDATE NOWAIT") |> Repo.all(mode: :savepoint)
    :ok
  rescue
    error in Postgrex.Error ->
      if error.postgres[:code] != :lock_not_available, do: reraise(error, __STACKTRACE__)
      Process.sleep(@pause_ms)
      take_tasks(tasks, attempts - 1)
  end

  defp take(query) do
    Repo.all(query)
    :ok
  end
end
