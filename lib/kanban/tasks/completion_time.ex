defmodule Kanban.Tasks.CompletionTime do
  @moduledoc """
  Keeps a task's completion time in step with its status when it is edited
  through `Kanban.Tasks.Lifecycle.update_task/3` (D524).

  A task that becomes completed gets the time of the save, and one that leaves
  completed loses its time, as on a move between columns
  (`Kanban.Tasks.Positioning.determine_status_for_column/2`). A save that
  leaves the status alone leaves the time alone.

  Trusted code can record a time of its own by passing `completed_at` with the
  status completed. The task form drops a submitted one first
  (`KanbanWeb.TaskLive.Form.Save`).
  """

  import Ecto.Changeset,
    only: [cast: 3, changed?: 2, force_change: 3, get_change: 2, get_field: 2]

  import Ecto.Query, only: [from: 2]

  alias Kanban.Repo
  alias Kanban.Tasks.Task

  @doc """
  `Kanban.Tasks.Task.changeset/2` for `attrs` (string or atom keys), with the
  completion time that goes with the status they set.

  `task` may have been loaded before another person changed the task, so the
  stored row decides what a new status means: a task completed meanwhile keeps
  the time it was completed at when this save completes it too, and loses it
  when this save gives it another status.
  """
  @spec changeset(Task.t(), map()) :: Ecto.Changeset.t()
  def changeset(%Task{} = task, attrs) do
    submitted = cast(task, attrs, [:status, :completed_at])

    cond do
      needs_time?(submitted) ->
        Task.changeset(task, put_time(attrs, task.id))

      sets_other_status?(submitted) ->
        task |> Task.changeset(attrs) |> force_change(:completed_at, nil)

      true ->
        Task.changeset(task, attrs)
    end
  end

  # Also true for an old completed task that has no time: the changeset refuses
  # one, so a form that names its status could not save it.
  defp needs_time?(submitted) do
    Map.has_key?(submitted.params, "status") and
      get_field(submitted, :status) == :completed and
      is_nil(get_change(submitted, :completed_at)) and
      (changed?(submitted, :status) or is_nil(submitted.data.completed_at))
  end

  # The time is cleared by force, because the loaded task may not have the one
  # the row holds.
  defp sets_other_status?(submitted),
    do: changed?(submitted, :status) and get_field(submitted, :status) != :completed

  defp put_time(attrs, id) do
    key = if Map.has_key?(attrs, :status), do: :completed_at, else: "completed_at"
    Map.put(attrs, key, stored_time(id) || DateTime.utc_now(:second))
  end

  defp stored_time(id) do
    query = from t in Task, where: t.id == ^id and t.status == :completed, select: t.completed_at
    Repo.one(query)
  end
end
