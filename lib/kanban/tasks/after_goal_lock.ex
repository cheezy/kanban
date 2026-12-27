defmodule Kanban.Tasks.AfterGoalLock do
  @moduledoc """
  The locks a write to a goal's `after_goal` lifecycle holds (D519), so an
  agent's report and `Kanban.AfterGoal.GraceWorker` never decide on, or
  overwrite, a goal the other has just changed.

  Every function must run inside a `Repo.transaction`, which holds the locks
  until it ends.

  ## Lock order

  Column advisory locks first (`Kanban.Tasks.ColumnLocks`), then the goal's
  row. A write that may move the goal calls `lock_columns/1` and then
  `lock_goal/1`. Waiting for a column while holding the row could deadlock
  against a board move, which holds the columns while it writes the goal. A
  write that never moves the goal takes only the row.

  Finishing the goal's last child locks the row first and places the goal
  after it (`Kanban.Tasks.LockedGoalPlacement`). An approval through
  `Kanban.Reviews` does both in its own transaction, so it still holds the row
  and only tries the columns, never waiting for them. A completion without review
  takes every column of its board first and places the goal before it locks the
  row (W3414). A completion that waits for review, or a
  `mark_reviewed` through the API, has committed, and released the row, before
  it places the goal, so it may wait for the columns.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Repo
  alias Kanban.Tasks.ColumnLocks
  alias Kanban.Tasks.Task

  @doc """
  Takes the advisory lock of every column on the goal's board. All of them,
  because the goal may change column until its row is locked. A goal that is
  gone locks nothing.
  """
  @spec lock_columns(integer()) :: :ok
  def lock_columns(goal_id) do
    goal_id |> board_id() |> lock_board_columns()
  end

  defp board_id(goal_id) do
    from(t in Task, join: c in assoc(t, :column), where: t.id == ^goal_id, select: c.board_id)
    |> Repo.one()
  end

  defp lock_board_columns(nil), do: :ok

  defp lock_board_columns(board_id) do
    ColumnLocks.lock_board_columns(board_id)
    :ok
  end

  @doc """
  Locks the goal's row, waiting for any writer that holds it, and returns the
  goal as it then stands, or `nil` when it is gone.

  `FOR NO KEY UPDATE` rather than `FOR UPDATE`, so a comment or history row
  that names the goal can still be added meanwhile.
  """
  @spec lock_goal(integer()) :: Task.t() | nil
  def lock_goal(goal_id), do: goal_id |> lock_query() |> Repo.one()

  @doc """
  Like `lock_goal/1`, but raises `Ecto.NoResultsError` when the goal is gone.
  """
  @spec lock_goal!(integer()) :: Task.t()
  def lock_goal!(goal_id), do: goal_id |> lock_query() |> Repo.one!()

  defp lock_query(goal_id),
    do: from(t in Task, where: t.id == ^goal_id, lock: "FOR NO KEY UPDATE")
end
