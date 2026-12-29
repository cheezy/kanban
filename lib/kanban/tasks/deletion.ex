defmodule Kanban.Tasks.Deletion do
  @moduledoc """
  Deleting one task from a board (`Kanban.Tasks.delete_task/2`).

  The task and, when it was a goal's last child, the goal are deleted in one
  transaction run by `Kanban.LegalHolds.Enforcement`, so a legal hold that
  refuses either one keeps both (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md`
  §6.3, §7.2). Reordering, broadcasts and telemetry run only after the
  deletes commit. Deleting a claimed task also sends a `:change` agent event, so
  open agent pages stop showing it. The notifications about a deleted task go with
  it, so everyone who had one is sent their new unread count. A goal whose last
  open child is deleted is finished when its other live children are completed
  (`Kanban.Tasks.GoalStatus.follow_removal/1`, D524, D588).
  """

  import Ecto.Query, only: [where: 3, select: 3]

  alias Kanban.Accounts.User
  alias Kanban.Columns.Column
  alias Kanban.LegalHolds.Enforcement
  alias Kanban.Notifications
  alias Kanban.Repo
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.DeletedDependencies
  alias Kanban.Tasks.Dependencies
  alias Kanban.Tasks.GoalStatus
  alias Kanban.Tasks.Positioning
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskTelemetry

  @doc """
  Deletes `task` for `user` and reorders the remaining tasks; deletes its goal
  too when it was the goal's last child and no other task depends on the goal.

  Returns `{:error, :legal_hold}` when the task's board is under an active
  legal hold (checked before anything else, and recorded naming `user`),
  and `{:error, :has_dependents}` when other tasks depend on it. An archived
  dependent does not count; the dependency is dropped from it (D586).
  """
  @spec delete_task(Task.t(), User.t()) ::
          {:ok, Task.t()} | {:error, :legal_hold | :has_dependents | Ecto.Changeset.t()}
  def delete_task(%Task{} = task, %User{id: user_id}) do
    ctx = %{user_id: user_id, entity_type: :task, entity_id: task.id, board_id: board_id(task)}

    case Enforcement.guard(ctx, fn -> delete_with_goal(task) end) do
      {:ok, {deleted, goal, notified}} ->
        after_delete(deleted, goal)
        Notifications.announce_unread(notified)
        {:ok, deleted}

      error ->
        error
    end
  end

  defp delete_with_goal(task) do
    if Dependencies.get_dependent_tasks(task) != [] do
      {:error, :has_dependents}
    else
      # The goal may be kept; its users then only hear their unchanged count.
      ids = Enum.reject([task.id, task.parent_id], &is_nil/1)
      notified = Notifications.user_ids_for_tasks(ids)

      with {:ok, deleted} <- Repo.delete(task),
           {:ok, goal} <- delete_goal_if_no_children(task.parent_id) do
        drop_from_archived(deleted, goal)
        {:ok, {deleted, goal, notified}}
      end
    end
  end

  defp drop_from_archived(deleted, goal) do
    gone = for %Task{identifier: identifier} <- [deleted, goal], do: identifier
    DeletedDependencies.drop_from_archived(gone, board_id(deleted))
  end

  defp delete_goal_if_no_children(nil), do: {:ok, nil}

  defp delete_goal_if_no_children(goal_id) do
    remaining = Task |> where([t], t.parent_id == ^goal_id) |> Repo.aggregate(:count)

    case remaining == 0 && Repo.get(Task, goal_id) do
      %Task{} = goal -> delete_goal_unless_depended_on(goal)
      _none -> {:ok, nil}
    end
  end

  # A goal other tasks depend on is kept, as deleting it directly would be
  # refused with :has_dependents; its dependents would otherwise be left
  # blocked on an identifier that no longer exists.
  defp delete_goal_unless_depended_on(goal) do
    case Dependencies.get_dependent_tasks(goal) do
      [] -> Repo.delete(goal)
      _dependents -> {:ok, nil}
    end
  end

  defp after_delete(deleted, goal) do
    Positioning.reorder_after_deletion(deleted)
    # `deleted` still holds its claim, so the agent event names its agent.
    Broadcaster.broadcast_task_change(deleted, :task_deleted, agent_event: :claimed_task_changed)
    TaskTelemetry.deleted(deleted)
    GoalStatus.follow_removal(deleted)

    if goal do
      Positioning.reorder_after_deletion(goal)
      Broadcaster.broadcast_task_change(goal, :task_deleted)
    end
  end

  # Read from the task's current column, as the guard trigger does.
  defp board_id(%Task{column_id: column_id}) do
    Column |> where([c], c.id == ^column_id) |> select([c], c.board_id) |> Repo.one()
  end
end
