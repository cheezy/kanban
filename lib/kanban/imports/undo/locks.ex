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
       boards against everyone, their columns, their tasks and more, all at
       once or not at all (`Kanban.Boards.ContentLocks`).

  A task's delete holds the task and then clears it from its import link, so
  the tasks must be held before the links are deleted.
  """

  import Ecto.Query, only: [from: 2, lock: 2]

  alias Kanban.Boards.Board
  alias Kanban.Boards.ContentLocks
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Run
  alias Kanban.Imports.RunBoard
  alias Kanban.Repo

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
  def contents(%Run{} = run), do: run |> board_query() |> Repo.all() |> ContentLocks.lock()

  defp board_query(%Run{id: run_id}) do
    created = from(b in RunBoard, where: b.run_id == ^run_id, select: b.board_id)
    from(b in Board, where: b.id in subquery(created), order_by: b.id, select: b.id)
  end

  defp take(query) do
    Repo.all(query)
    :ok
  end
end
