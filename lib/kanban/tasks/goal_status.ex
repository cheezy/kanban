defmodule Kanban.Tasks.GoalStatus do
  @moduledoc """
  Keeps a goal in step with a child whose status was changed by an edit (D524).

  A move between columns re-places the goal, and a goal's status follows its
  column (`Kanban.Tasks.GoalPlacement`). An edit changes a child's status and
  leaves the child where it is, so re-placing the goal is not always enough: a
  child reopened in the Done column leaves its goal there too. That goal is then
  reopened in its place, as a drag of the child out of Done reopens it, and is
  completed again, with a new time, once every live child is completed: by an
  edit (`follow_child/1`), by a move inside Done (`finish_goal/1`), or because
  the last open child is archived or deleted (`follow_removal/1`) or leaves the goal
  in another way (`finish_without_open_work/1`, D585). Removing a goal's last open
  child also finishes a goal that lies outside Done, and a child or a goal restored
  from the archive settles the goal again (`follow_restore/1`, D588).
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Columns.Stage
  alias Kanban.Notifications.Events
  alias Kanban.Repo
  alias Kanban.Tasks.AfterGoalLock
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.Dependencies
  alias Kanban.Tasks.Goals
  alias Kanban.Tasks.Reopening
  alias Kanban.Tasks.Task

  require Logger

  # The fields of a child that its goal's status and counts depend on.
  @goal_fields [:status, :parent_id, :column_id, :dependencies]

  @doc """
  Puts the stored parent goal in the task that `changeset` changes, when it
  changes something a goal depends on.

  An edit form can hold a copy from before the task moved to another goal. The
  goal that the edit concerns, or that the task leaves, is then the one it is in
  now. The changes stay as they are, so an old copy moves no task back.
  """
  @spec with_stored_goal(Ecto.Changeset.t(Task.t())) :: Ecto.Changeset.t(Task.t())
  def with_stored_goal(%Ecto.Changeset{data: task, changes: changes} = changeset) do
    stored = from(t in Task, where: t.id == ^task.id, select: t.parent_id)

    with true <- Enum.any?(@goal_fields, &is_map_key(changes, &1)),
         [goal_id] <- Repo.all(stored) do
      %{changeset | data: %{task | parent_id: goal_id}}
    else
      _unchanged_or_gone -> changeset
    end
  end

  @doc """
  Re-places the parent goal of `child`, whose saved status is new, and settles
  the status of a goal that stays in Done. A task without a parent goal changes
  nothing. Call it once the child's own write has committed: a database error
  here is logged, not raised, so it never becomes an error of the save.

  A goal outside Done is re-placed only when every live child is completed. A
  placement counts a child in the Done column as done whatever its status, so it
  would complete a goal with a child reopened there.

  The goal's row is locked before its children are read, so of two children saved
  at once the later one decides on both.
  """
  @spec follow_child(Task.t()) :: :ok
  def follow_child(%Task{parent_id: nil}), do: :ok

  def follow_child(%Task{parent_id: goal_id} = child) do
    log_errors(goal_id, fn ->
      if place?(goal_id), do: Goals.update_parent_goal_position_locked(child)
      settle(goal_id, &status_after_edit(&1, &2, child.id))
    end)

    :ok
  end

  @doc """
  Completes the parent goal of `child`, which was completed by a move inside
  Done, when the goal waits in Done for it alone. Runs inside the move's
  transaction, after its column locks (`Kanban.Tasks.AfterGoalLock`).
  """
  @spec finish_goal(Task.t()) :: :ok
  def finish_goal(%Task{parent_id: goal_id, status: :completed}) when not is_nil(goal_id) do
    settle(goal_id, &status_when_finished/2)
    :ok
  end

  def finish_goal(%Task{}), do: :ok

  @doc """
  Completes the parent goal of `child`, which was archived or deleted, when every
  live child left is completed, and unblocks the goal's dependents. Call it after
  the child's own write, like `follow_child/1`.

  A goal outside Done is placed as after a drag of its last child to Done, so one
  that waits for its `after_goal` report stays where it is. A goal with no live
  child left stays as it is too, as nothing was done for it.
  """
  @spec follow_removal(Task.t()) :: :ok
  def follow_removal(%Task{parent_id: goal_id}), do: finish_without_open_work(goal_id)

  @doc """
  `follow_removal/1` for the goal `goal_id` itself, after a write that took open
  work from it in another way: a child moved to another goal or deleted with its
  column, or the goal came back from the archive (D585). `nil` changes nothing, and
  neither does a goal that is gone.
  """
  @spec finish_without_open_work(integer() | nil) :: :ok
  def finish_without_open_work(nil), do: :ok

  def finish_without_open_work(goal_id) do
    log_errors(goal_id, fn ->
      goal = place_finished(goal_id) || settle(goal_id, &status_when_finished/2)
      if goal, do: Dependencies.unblock_dependent_tasks(goal.identifier, goal.column.board_id)
    end)

    :ok
  end

  @doc """
  Settles the parent goal of `child`, which was restored from the archive, as
  after an edit of its status (`follow_child/1`): an open child reopens a finished
  goal, and one whose live children are all completed again is finished, which
  unblocks its dependents (D588). A goal still in the archive stays as it is.

  A restored goal is finished itself when none of its live children is open any more,
  as one may have been deleted while the goal was in the archive (D585).
  """
  @spec follow_restore(Task.t()) :: :ok
  def follow_restore(%Task{type: :goal, id: goal_id}), do: finish_without_open_work(goal_id)
  def follow_restore(%Task{parent_id: nil}), do: :ok

  def follow_restore(%Task{parent_id: goal_id} = child) do
    follow_child(child)

    log_errors(goal_id, fn ->
      goal = get_goal(goal_id)
      if goal, do: Dependencies.unblock_dependent_tasks(goal.identifier, goal.column.board_id)
    end)

    :ok
  end

  defp log_errors(goal_id, fun) do
    fun.()
  rescue
    error in [Postgrex.Error, DBConnection.ConnectionError] ->
      Logger.warning("Goal #{goal_id} did not follow its child: #{Exception.message(error)}")
  end

  # Returns the goal as it is after its placement, else nil. A goal the placement
  # left unfinished unblocks nothing: its dependents check its status.
  defp place_finished(goal_id) do
    if finished_outside_done?(get_goal(goal_id)) do
      Goals.update_parent_goal_position_locked(%Task{parent_id: goal_id})
      get_goal(goal_id)
    end
  end

  defp finished_outside_done?(%Task{type: :goal, archived_at: nil} = goal),
    do: not in_done?(goal) and goal |> child_statuses() |> all_completed?()

  defp finished_outside_done?(_no_live_goal), do: false

  defp get_goal(goal_id), do: Task |> Repo.get(goal_id) |> Repo.preload(:column)

  defp place?(goal_id) do
    case get_goal(goal_id) do
      %Task{archived_at: nil} = goal -> in_done?(goal) or all_completed?(child_statuses(goal))
      _no_live_goal -> false
    end
  end

  # Returns the goal when its status changed, else nil.
  defp settle(goal_id, decide) do
    {:ok, changed} =
      Repo.transaction(fn ->
        goal_id |> AfterGoalLock.lock_goal() |> Repo.preload(:column) |> settle_locked(decide)
      end)

    announce(changed)
    changed
  end

  defp settle_locked(%Task{type: :goal, archived_at: nil} = goal, decide) do
    if in_done?(goal), do: goal |> decide.(child_statuses(goal)) |> store(goal)
  end

  defp settle_locked(_no_live_goal, _decide), do: nil

  defp in_done?(goal), do: Stage.known_stage(goal.column.name) == :done

  # Only live children on the goal's own board count, as in
  # `Kanban.Tasks.GoalTargetColumn`.
  defp child_statuses(goal) do
    query =
      from t in Task,
        join: c in assoc(t, :column),
        where: t.parent_id == ^goal.id and is_nil(t.archived_at),
        where: c.board_id == ^goal.column.board_id,
        select: {t.id, t.status}

    query |> Repo.all() |> Map.new()
  end

  # An edited child that does not count (archived, or on another board) decides
  # nothing.
  defp status_after_edit(goal, statuses, child_id) do
    cond do
      not Map.has_key?(statuses, child_id) -> nil
      all_completed?(statuses) -> status_when_finished(goal, statuses)
      goal.status == :completed -> :open
      true -> nil
    end
  end

  defp status_when_finished(goal, statuses),
    do: if(goal.status != :completed and all_completed?(statuses), do: :completed)

  defp all_completed?(statuses) do
    map_size(statuses) > 0 and Enum.all?(statuses, fn {_id, status} -> status == :completed end)
  end

  defp store(nil, _goal), do: nil

  # What a move out of Done and one into it write
  # (`Kanban.Tasks.GoalPlacement`).
  defp store(:open, goal) do
    cleared = Reopening.reopen(goal, :open)
    update(goal, Map.merge(cleared, %{status: :open, completed_at: nil}))
  end

  defp store(:completed, goal) do
    update(goal, status: :completed, completed_at: DateTime.utc_now(:second), changed_files: [])
  end

  defp update(goal, changes), do: goal |> Ecto.Changeset.change(changes) |> Repo.update!()

  # As a re-placed goal is announced: the board hears of it, no webhook is sent,
  # and a completed goal's notification waits for the commit.
  defp announce(nil), do: :ok

  defp announce(goal) do
    Broadcaster.broadcast_task_change(goal, :task_status_changed, webhook: false)
    Events.goal_completed_after_commit(goal)
  end
end
