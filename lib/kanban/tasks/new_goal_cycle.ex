defmodule Kanban.Tasks.NewGoalCycle do
  @moduledoc """
  Finds a task of a goal under creation that would wait for itself (D586).

  `Kanban.Tasks.Dependencies` follows stored rows, which the goal and its tasks do
  not have yet, so this reads only what the request names. It does not follow a
  stored task that names a deleted one whose identifier a new task is given;
  `Kanban.Tasks.DeletedDependencies` keeps deletes from leaving one. The goal is one
  of the new tasks: it waits for the others, so a task that waits for the goal waits
  for itself.
  """

  @typedoc "A new task's identifier and the identifiers it depends on."
  @type child :: {String.t(), [term()]}

  @doc """
  The index in `children` of the first task that waits for itself through another
  one or through its goal `goal_identifier`, or nil. A task that names itself is
  left to `Kanban.Tasks.Task.FieldValidations`, which has its own message for it.
  """
  @spec find(String.t(), [child()]) :: non_neg_integer() | nil
  def find(goal_identifier, children) do
    graph = graph(goal_identifier, children)

    Enum.find_index(children, fn {identifier, _dependencies} ->
      waits_for?(graph, graph[identifier], identifier, MapSet.new())
    end)
  end

  # What each new task, and the goal, waits for.
  defp graph(goal_identifier, children) do
    children
    |> Map.new(fn {own, dependencies} -> {own, Enum.reject(dependencies, &(&1 == own))} end)
    |> Map.put(goal_identifier, Enum.map(children, &elem(&1, 0)))
  end

  defp waits_for?(_graph, [], _awaited, _visited), do: false
  defp waits_for?(_graph, [awaited | _rest], awaited, _visited), do: true

  defp waits_for?(graph, [identifier | rest], awaited, visited) do
    if MapSet.member?(visited, identifier),
      do: waits_for?(graph, rest, awaited, visited),
      else:
        waits_for?(
          graph,
          Map.get(graph, identifier, []) ++ rest,
          awaited,
          MapSet.put(visited, identifier)
        )
  end
end
