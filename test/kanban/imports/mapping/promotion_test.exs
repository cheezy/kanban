defmodule Kanban.Imports.Mapping.PromotionTest do
  # Pure functions over hand-built items: no Repo.
  use ExUnit.Case, async: true

  import Kanban.ImportsFixtures

  alias Kanban.Imports.Mapping.Defaults
  alias Kanban.Imports.Mapping.Promotion

  defp promoted(items, changes) do
    mapping = items |> Defaults.from_items() |> struct!(changes)
    promoted = Promotion.promote(items, mapping)
    assert Enum.map(promoted, & &1.external_key) == Enum.map(items, & &1.external_key)
    for item <- promoted, item.kind == :epic, do: item.external_key
  end

  defp count(items), do: Promotion.count(items, Defaults.from_items(items))

  test "a story with an imported sub-task becomes a goal only with the choice on" do
    items = [
      jira_item("PROJ-1"),
      jira_item("PROJ-2", jira_subtask_of("PROJ-1")),
      jira_item("PROJ-3")
    ]

    assert promoted(items, stories_as_goals: true) == ["PROJ-1"]
    assert promoted(items, stories_as_goals: false) == []
    assert count(items) == 1
  end

  test "an issue under an epic or an initiative never becomes a goal, staged or not" do
    for parent <- [jira_under("PROJ-10"), jira_under("PROJ-10", :initiative)] do
      items = [
        jira_item("PROJ-1", parent),
        jira_item("PROJ-2", jira_subtask_of("PROJ-1"))
      ]

      assert promoted(items, stories_as_goals: true, types: %{"Story" => "goal"}) == []
      assert count(items) == 0
    end
  end

  test "sub-tasks closed without being done make no goal, unless they are back on the board" do
    cancelled = [status: jira_status(:done), resolution: "Won't Do"]

    items = [
      jira_item("PROJ-1"),
      jira_item("PROJ-2", cancelled ++ jira_subtask_of("PROJ-1"))
    ]

    assert promoted(items, stories_as_goals: true) == []
    assert count(items) == 0

    # Done is mapped to Review, so the sub-task is live work.
    statuses = %{"5" => %{"column" => "Review", "status" => "in_progress"}}
    assert promoted(items, stories_as_goals: true, statuses: statuses) == ["PROJ-1"]
  end

  test "a sub-task whose story is not imported makes no goal" do
    items = [jira_item("PROJ-2", jira_subtask_of("PROJ-1")), jira_item("PROJ-3")]
    assert promoted(items, stories_as_goals: true) == []
  end

  test "a type mapped to goal makes each of its issues that can be one a goal" do
    items = [
      jira_item("PROJ-1", source_type: "Initiative brief"),
      jira_item("PROJ-2", [source_type: "Initiative brief"] ++ jira_under("PROJ-9")),
      jira_item("PROJ-3")
    ]

    assert promoted(items, types: %{"Initiative brief" => "goal"}) == ["PROJ-1"]
  end

  test "a sub-task is never a goal, whatever its type is mapped to" do
    items = [jira_item("PROJ-1"), jira_item("PROJ-2", jira_subtask_of("PROJ-1"))]
    assert promoted(items, types: %{"Sub-task" => "goal"}) == []
  end
end
