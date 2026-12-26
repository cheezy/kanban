defmodule Kanban.Imports.Mapping.Hierarchy do
  @moduledoc """
  The epic above an imported item (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  section 10.2). Stride's hierarchy is one level deep, so a goal (an epic)
  holds its stories and bugs directly, and a sub-task counts for the epic
  above its story.

  `Kanban.Imports.Mapping.Graph` uses it to place each goal by its
  children, and `Kanban.Imports.Writer` to set each task's parent, so the
  preview and the write agree. Both also give it the parents that are not
  imported (`Kanban.Imports.Planner.map_run/2`), so a done sub-task of a
  story that is rewritten is still found under its epic. Pure; every id stays
  a string.
  """

  alias Kanban.Imports.Item

  @doc """
  Whether `item` could be a goal without breaking Stride's two levels: a
  standard issue with no parent. A goal inside a goal is refused, and a
  sub-task always has a parent.
  """
  @spec can_be_goal?(Item.t()) :: boolean()
  def can_be_goal?(%Item{kind: :issue, parent_external_id: nil}), do: true
  def can_be_goal?(%Item{}), do: false

  @doc """
  The `external_id` of the epic above `item`, given every item by its
  `external_id`: its parent when that is an epic, else the epic above its
  parent. `nil` when there is none, when a parent is not among the items,
  or when the parents loop in bad source data.
  """
  @spec goal_of(Item.t(), %{String.t() => Item.t()}) :: String.t() | nil
  def goal_of(%Item{} = item, by_id) when is_map(by_id), do: goal_of(item, by_id, MapSet.new())

  defp goal_of(%Item{parent_external_id: nil}, _by_id, _seen), do: nil

  defp goal_of(%Item{parent_external_id: parent_id}, by_id, seen) do
    case Map.get(by_id, parent_id) do
      %Item{kind: :epic} -> parent_id
      %Item{} = parent -> climb(parent, by_id, seen)
      nil -> nil
    end
  end

  # `seen` stops a parent loop in bad source data.
  defp climb(%Item{external_id: id} = parent, by_id, seen) do
    if MapSet.member?(seen, id), do: nil, else: goal_of(parent, by_id, MapSet.put(seen, id))
  end
end
