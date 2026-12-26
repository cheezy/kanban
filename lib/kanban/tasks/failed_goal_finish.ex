defmodule Kanban.Tasks.FailedGoalFinish do
  @moduledoc """
  A person closing a goal whose after-goal step failed (W3370), usually after
  pushing its work by hand. Only a successful report from an agent closes such a
  goal otherwise (D519).

  The goal moves to Done as it does on that report, through
  `Kanban.Tasks.Goals.promote_unless/3`. The stored attempt
  (`Kanban.Tasks.AfterGoalAttempt.by_person/1`) names the person instead of an
  exit code and a duration, since no hook ran and Stride pushed nothing. A goal
  someone already moved to Done by hand stays where it is.

  Callers go through `Kanban.Tasks.finish_failed_goal/3`.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Agents.FailedGoals
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Columns.Column
  alias Kanban.Repo
  alias Kanban.Tasks.AfterGoalAttempt
  alias Kanban.Tasks.Goals
  alias Kanban.Tasks.GoalTargetColumn
  alias Kanban.Tasks.Task

  @type refusal ::
          :not_found
          | :not_authorized
          | :not_failed
          | :no_done_column
          | :open_work
          | :goal_changed

  @typedoc "What the person saw of the goal, as `Kanban.Agents.FailedGoals.list/2` gave it."
  @type shown :: %{attempts: pos_integer(), last_task_id: integer() | nil}

  @doc """
  Closes goal `goal_id` for the user of `scope`.

  The user's access to the goal's own board and the goal's state are read again
  under the goal's lock, in the transaction that writes. A refusal changes
  nothing: the goal is gone or on a board the user cannot see (`:not_found`), the
  user may not change its board (`:not_authorized`), it is archived or no longer
  waits on a failed attempt (`:not_failed`), its board has no Done column
  (`:no_done_column`), it has a task that is not done (`:open_work`), or the step
  was reported again or another task finished since the person looked at the goal
  (`:goal_changed`), whose work they then have not checked (D531). The last is
  asked only when `shown` says what they saw.
  """
  @spec finish(Scope.t() | nil, integer(), shown() | nil) ::
          {:ok, Task.t()} | {:error, refusal() | term()}
  def finish(scope, goal_id, shown \\ nil)

  def finish(%Scope{user: %User{id: user_id}}, goal_id, shown) when is_integer(goal_id) do
    # Asked before the locks too, so nobody can hold up a board they may not change.
    case Task |> Repo.get(goal_id) |> refusal(user_id, shown) do
      nil -> promote(goal_id, user_id, shown)
      reason -> {:error, reason}
    end
  end

  def finish(_scope, _goal_id, _shown), do: {:error, :not_authorized}

  defp promote(goal_id, user_id, shown) do
    attempt = AfterGoalAttempt.by_person(user_id)

    case Goals.promote_unless(goal_id, attempt, &refusal(&1, user_id, shown)) do
      {:skipped, reason} -> {:error, reason}
      result -> result
    end
  end

  # Access comes first, so a user without it learns nothing about the goal.
  defp refusal(nil, _user_id, _shown), do: :not_found

  defp refusal(%Task{} = goal, user_id, shown) do
    board_id = Columns.get_column!(goal.column_id).board_id

    case Boards.get_user_access(board_id, user_id) do
      nil -> :not_found
      :read_only -> :not_authorized
      access when access in [:owner, :modify] -> state_refusal(goal, board_id, shown)
    end
  end

  defp state_refusal(%Task{type: :goal, archived_at: nil} = goal, board_id, shown) do
    if AfterGoalAttempt.failed?(goal),
      do: work_refusal(goal, done_column(board_id)) || change_refusal(goal, shown),
      else: :not_failed
  end

  defp state_refusal(%Task{}, _board_id, _shown), do: :not_failed

  defp work_refusal(_goal, nil), do: :no_done_column

  defp work_refusal(goal, done_column),
    do: if(GoalTargetColumn.open_work?(goal.id, done_column), do: :open_work)

  defp change_refusal(_goal, nil), do: nil

  defp change_refusal(goal, shown),
    do: if(FailedGoals.progress(goal) != shown, do: :goal_changed)

  defp done_column(board_id) do
    from(c in Column, where: c.board_id == ^board_id, order_by: [asc: c.position])
    |> Repo.all()
    |> GoalTargetColumn.find_done_column()
  end
end
