defmodule Kanban.TasksFixtures do
  @moduledoc """
  This module defines test helpers for creating
  entities via the `Kanban.Tasks` context.
  """

  alias Kanban.Tasks

  @doc """
  Generate a task for a given column.
  """
  def task_fixture(column, attrs \\ %{}) do
    # If dependencies are provided with placeholder identifiers, create actual dependency tasks
    dependencies = Map.get(attrs, :dependencies, Map.get(attrs, "dependencies"))

    attrs =
      if is_list(dependencies) && dependencies != [] do
        # Create actual dependency tasks for each placeholder
        dep_tasks =
          Enum.map(dependencies, fn _placeholder ->
            {:ok, dep} =
              Tasks.create_task(column, %{
                "title" => "Dependency Task #{System.unique_integer([:positive])}"
              })

            dep.identifier
          end)

        Map.put(attrs, :dependencies, dep_tasks)
      else
        attrs
      end

    attrs =
      Enum.into(attrs, %{
        title: "Test Task #{System.unique_integer([:positive])}",
        type: :work,
        priority: :medium
      })

    {:ok, task} = Tasks.create_task(column, attrs)

    task
  end

  @doc """
  Marks a task as claimed by `agent_name` for `user` (the claimer's owner),
  the way the claim writes it: `claimed_by_agent`, `assigned_to_id`,
  `claimed_at`, `status: :in_progress` and `last_signal_at`. The claim fields
  are never cast from params, so this writes them directly. `attrs` overrides
  any of them (for example an old `last_signal_at`).
  """
  def claim_task_fixture(task, agent_name, user, attrs \\ %{}) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    changes =
      Enum.into(attrs, %{
        claimed_by_agent: agent_name,
        assigned_to_id: user && user.id,
        claimed_at: now,
        status: :in_progress,
        last_signal_at: DateTime.utc_now()
      })
      |> Map.update!(:last_signal_at, &usec/1)

    task
    |> Ecto.Changeset.change(changes)
    |> Kanban.Repo.update!()
  end

  # `last_signal_at` is a :utc_datetime_usec column, which refuses a
  # second-precision DateTime.
  defp usec(%DateTime{microsecond: {us, _}} = dt), do: %{dt | microsecond: {us, 6}}
  defp usec(nil), do: nil
end
