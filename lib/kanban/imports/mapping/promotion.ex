defmodule Kanban.Imports.Mapping.Promotion do
  @moduledoc """
  The issues a run's mapping turns into goals
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 10.2 and 11.4).

  Stride has two levels, so only an issue with no parent can become a goal
  (`Kanban.Imports.Mapping.Hierarchy.can_be_goal?/1`). It does when its type is
  mapped to `goal`, or when **Stories with sub-tasks become goals** is on and
  one of its sub-tasks is imported and was not closed without being done: a
  goal made only for sub-tasks nobody did would be an open goal with no work.

  `promote/2` gives such an issue the kind `:epic`. Everything after it, from
  the hierarchy and the goal's board and column to the dependencies, then treats
  it as the epic of its sub-tasks, with no rule of its own. What reads the staged
  issues instead (the split between rewritten and imported work, the report) still
  sees a story. Pure.
  """

  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Closed
  alias Kanban.Imports.Mapping.Defaults
  alias Kanban.Imports.Mapping.Hierarchy

  @doc "`items`, in order, with the kind `:epic` on each one `mapping` turns into a goal."
  @spec promote([Item.t()], Mapping.t()) :: [Item.t()]
  def promote(items, %Mapping{} = mapping) when is_list(items) do
    parents = if mapping.stories_as_goals, do: parents(items, mapping), else: MapSet.new()

    Enum.map(items, fn item ->
      if Hierarchy.can_be_goal?(item) and
           (mapping.types[item.source_type] == "goal" or item.external_id in parents),
         do: %{item | kind: :epic},
         else: item
    end)
  end

  @doc """
  How many of `items` **Stories with sub-tasks become goals** turns into goals
  under `mapping`, whether it is on or not.
  """
  @spec count([Item.t()], Mapping.t()) :: non_neg_integer()
  def count(items, %Mapping{} = mapping) when is_list(items) do
    parents = parents(items, mapping)
    Enum.count(items, &(Hierarchy.can_be_goal?(&1) and &1.external_id in parents))
  end

  # The ids of the issues with a sub-task that will be on the board.
  defp parents(items, mapping) do
    for %Item{kind: :subtask, parent_external_id: id} = item when is_binary(id) <- items,
        not closed?(item, mapping),
        into: MapSet.new(),
        do: id
  end

  # Closed without being done, as `Kanban.Imports.Mapping.Closed` counts it.
  defp closed?(%Item{} = item, mapping),
    do: Closed.reason(item) != nil and status(item, mapping) == "completed"

  defp status(%Item{status: status}, mapping),
    do: get_in(mapping.statuses, [Defaults.status_key(status), "status"])
end
