defmodule Kanban.Imports.Mapping.HierarchyTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping.Hierarchy

  defp item(id, kind, parent \\ nil),
    do: %Item{external_id: id, external_key: "K-" <> id, kind: kind, parent_external_id: parent}

  defp index(items), do: Map.new(items, &{&1.external_id, &1})

  test "can_be_goal?/1 is true only for an issue with no parent" do
    assert "1" |> item(:issue) |> Hierarchy.can_be_goal?()
    refute "1" |> item(:issue, "9") |> Hierarchy.can_be_goal?()

    for kind <- [:epic, :subtask, :initiative],
        do: refute("1" |> item(kind) |> Hierarchy.can_be_goal?())
  end

  describe "goal_of/2" do
    test "a story's goal is its epic" do
      epic = item("1", :epic)
      story = item("2", :issue, "1")

      assert Hierarchy.goal_of(story, index([epic, story])) == "1"
    end

    test "a sub-task's goal is the epic above its story" do
      items = [item("1", :epic), item("2", :issue, "1"), item("3", :subtask, "2")]

      assert items |> List.last() |> Hierarchy.goal_of(index(items)) == "1"
    end

    test "an item with no epic above it has no goal" do
      story = item("2", :issue)
      sub_task = item("3", :subtask, "2")

      assert Hierarchy.goal_of(story, index([story, sub_task])) == nil
      assert Hierarchy.goal_of(sub_task, index([story, sub_task])) == nil
    end

    test "a parent that is not among the items gives no goal" do
      assert "2" |> item(:issue, "missing") |> Hierarchy.goal_of(%{}) == nil
    end

    test "a parent loop in bad source data gives no goal" do
      items = [item("1", :issue, "2"), item("2", :issue, "1")]

      assert items |> hd() |> Hierarchy.goal_of(index(items)) == nil
    end
  end
end
