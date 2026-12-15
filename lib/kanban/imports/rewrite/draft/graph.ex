defmodule Kanban.Imports.Rewrite.Draft.Graph do
  @moduledoc """
  The dependency checks of a rewrite draft (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  sections 6A.5 and 10.7), for `Kanban.Imports.Rewrite.Draft`.

  A draft's tasks have no ids yet, so their `dependencies` are indexes into
  the draft, and the changeset's own cycle check, which walks rows already
  written, cannot see them. Here:

    * `dependencies/1` turns each task's indexes into edges, refusing an
      index out of range, a task depending on itself, and anything that is
      not an index;
    * `jira_edges/3` adds the dependencies the bundle's Jira *blocks* links
      will add at sign-off: every task covering the blocked issue depends on
      every task covering the blocking one, placed through the coverage map.
      A link between two issues one task covers is not an edge, and a link
      to an issue no task covers adds nothing here;
    * `cycle_errors/3` finds every cycle the two sets of edges make together.

  An edge `{a, b}` means task `a` depends on task `b`.
  """

  @type edge :: {non_neg_integer(), non_neg_integer()}

  @doc """
  The edges of `tasks`' index dependencies, and the errors in them.

      iex> Kanban.Imports.Rewrite.Draft.Graph.dependencies([%{}, %{"dependencies" => [0]}])
      {[{1, 0}], []}
  """
  @spec dependencies([term()]) :: {[edge()], [map()]}
  def dependencies(tasks) when is_list(tasks) do
    count = length(tasks)

    {edges, errors} =
      tasks
      |> Enum.with_index()
      |> Enum.flat_map(&task_dependencies(&1, count))
      |> Enum.split_with(&match?({:edge, _edge}, &1))

    {edges |> values() |> Enum.uniq() |> Enum.sort(), values(errors)}
  end

  defp values(tagged), do: Enum.map(tagged, &elem(&1, 1))

  defp task_dependencies({%{"dependencies" => deps}, index}, count) when is_list(deps) do
    deps
    |> Enum.with_index()
    |> Enum.map(fn {dep, position} -> dependency(dep, {index, position}, count) end)
  end

  defp task_dependencies({%{"dependencies" => deps}, index}, _count) when not is_nil(deps),
    do: [{:error, error(index, "", "must be a list of task indexes")}]

  defp task_dependencies(_task, _count), do: []

  defp dependency(index, {index, position}, _count),
    do: {:error, error(index, "[#{position}]", "cannot depend on itself")}

  defp dependency(dep, {index, _position}, count)
       when is_integer(dep) and dep >= 0 and dep < count,
       do: {:edge, {index, dep}}

  defp dependency(_dep, {index, position}, count) do
    message = "must be the index of another task in the draft, from 0 to #{count - 1}"
    {:error, error(index, "[#{position}]", message)}
  end

  defp error(index, suffix, message),
    do: %{index: index, field: "goals[0].tasks[#{index}].dependencies#{suffix}", message: message}

  @doc """
  The `{dependent, blocker}` edges the *blocks* links in `bundle_json` add,
  placed on tasks through the well-formed `coverage_map`. Only a
  `task_index` below `task_count` places a link, so the edges never name a
  task the draft does not hold, and there are at most `task_count` tasks per
  key however often the map repeats one. Sorted, without duplicates. The
  bundle is Stride's own stored bytes.

      iex> bundle = ~s({"items":[{"key":"PAY-1","links":[{"type":"blocks","direction":"outward","key":"PAY-2"}]}]})
      iex> coverage = %{"tasks" => [
      ...>   %{"task_index" => 0, "covers" => [%{"key" => "PAY-1"}]},
      ...>   %{"task_index" => 1, "covers" => [%{"key" => "PAY-2"}]}
      ...> ]}
      iex> Kanban.Imports.Rewrite.Draft.Graph.jira_edges(bundle, coverage, 2)
      [{1, 0}]
  """
  @spec jira_edges(String.t() | nil, map(), non_neg_integer()) :: [edge()]
  def jira_edges(nil, _coverage_map, _task_count), do: []

  def jira_edges(bundle_json, coverage_map, task_count) when is_binary(bundle_json) do
    covering = covering_tasks(coverage_map, task_count)

    bundle_json
    |> Jason.decode!()
    |> Map.get("items", [])
    |> Enum.flat_map(&blocks/1)
    |> Enum.reduce(MapSet.new(), &add_link_edges(&1, &2, covering))
    |> Enum.sort()
  end

  # Each task covering the blocked issue depends on each task covering the
  # blocking one; a task covering both is not an edge. Every index is below
  # the task count (at most 200), so a link adds at most 200 x 199 edges, and
  # the set keeps only the distinct ones.
  defp add_link_edges({blocker, blocked}, edges, covering) do
    for dependent <- Map.get(covering, blocked, MapSet.new()),
        task <- Map.get(covering, blocker, MapSet.new()),
        dependent != task,
        reduce: edges do
      acc -> MapSet.put(acc, {dependent, task})
    end
  end

  # Jira key => the set of indexes, below `task_count`, of the tasks covering it.
  defp covering_tasks(coverage_map, task_count) do
    coverage_map
    |> Map.get("tasks", [])
    |> Enum.filter(&in_draft?(&1, task_count))
    |> Enum.reduce(%{}, &add_covers/2)
  end

  defp in_draft?(%{"task_index" => index}, task_count),
    do: is_integer(index) and index >= 0 and index < task_count

  defp in_draft?(_entry, _task_count), do: false

  defp add_covers(%{"task_index" => index, "covers" => covers}, covering) when is_list(covers) do
    for %{"key" => key} <- covers, reduce: covering do
      acc -> Map.update(acc, key, MapSet.new([index]), &MapSet.put(&1, index))
    end
  end

  defp add_covers(_entry, covering), do: covering

  # {blocking key, blocked key} for each blocks link of an item.
  defp blocks(%{"key" => key, "links" => links}) when is_binary(key) and is_list(links),
    do: Enum.flat_map(links, &block(key, &1))

  defp blocks(_item), do: []

  defp block(key, %{"type" => "blocks", "direction" => "outward", "key" => other})
       when is_binary(other),
       do: [{key, other}]

  defp block(key, %{"type" => "blocks", "direction" => "inward", "key" => other})
       when is_binary(other),
       do: [{other, key}]

  defp block(_key, _link), do: []

  @doc """
  One error per cycle the `draft_edges` and `jira_edges` make among
  `task_count` tasks, naming the tasks in it, and whether Jira links are part
  of it.

      iex> Kanban.Imports.Rewrite.Draft.Graph.cycle_errors(2, [{0, 1}, {1, 0}], [])
      [%{index: 0, field: "goals[0].tasks", message: "tasks 0 and 1 depend on each other in a cycle"}]
  """
  @spec cycle_errors(non_neg_integer(), [edge()], [edge()]) :: [map()]
  def cycle_errors(task_count, draft_edges, jira_edges) do
    task_count
    |> cycles(draft_edges ++ jira_edges)
    |> Enum.map(&cycle_error(&1, jira_edges))
  end

  # The strongly connected components with a cycle, each sorted. The graph's
  # ETS tables are deleted whatever happens.
  defp cycles(task_count, edges) do
    graph = :digraph.new()

    try do
      graph
      |> add_all(task_count, edges)
      |> :digraph_utils.cyclic_strong_components()
      |> Enum.map(&Enum.sort/1)
      |> Enum.sort()
    after
      :digraph.delete(graph)
    end
  end

  defp add_all(graph, task_count, edges) do
    Enum.each(0..(task_count - 1)//1, &:digraph.add_vertex(graph, &1))
    Enum.each(edges, fn {from, to} -> :digraph.add_edge(graph, from, to) end)
    graph
  end

  defp cycle_error([first | _] = tasks, jira_edges) do
    members = MapSet.new(tasks)
    jira? = Enum.any?(jira_edges, fn {from, to} -> from in members and to in members end)

    suffix =
      if jira?, do: ", counting the dependencies Jira blocks links add at sign-off", else: ""

    %{
      index: first,
      field: "goals[0].tasks",
      message: "tasks #{join(tasks)} depend on each other in a cycle#{suffix}"
    }
  end

  defp join(tasks) do
    {init, [last]} = Enum.split(tasks, -1)
    Enum.join(init, ", ") <> " and #{last}"
  end
end
