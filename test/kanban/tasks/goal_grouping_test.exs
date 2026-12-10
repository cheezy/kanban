defmodule Kanban.Tasks.GoalGroupingTest do
  use ExUnit.Case, async: true

  alias Kanban.Tasks.GoalGrouping

  # Standalone tasks and goals sort by the relative `inserted_at` values
  # supplied via `at/1` (smaller integer = older, sorts first). A goal's
  # children sort by identifier, with `inserted_at` only breaking ties.
  defp at(seconds_offset) do
    NaiveDateTime.add(~N[2026-01-01 00:00:00], seconds_offset, :second)
  end

  defp task(attrs) do
    defaults = %{
      id: nil,
      identifier: nil,
      type: :work,
      parent_id: nil,
      inserted_at: ~N[2026-01-01 00:00:00]
    }

    struct!(Kanban.Tasks.Task, Map.merge(defaults, attrs))
  end

  describe "sort_by_goal_hierarchy/1" do
    test "returns empty list unchanged" do
      assert GoalGrouping.sort_by_goal_hierarchy([]) == []
    end

    test "standalone tasks come first, sorted by inserted_at" do
      t1 = task(%{id: 1, identifier: "W3", inserted_at: at(2)})
      t2 = task(%{id: 2, identifier: "W1", inserted_at: at(0)})
      t3 = task(%{id: 3, identifier: "W2", inserted_at: at(1)})

      result = GoalGrouping.sort_by_goal_hierarchy([t1, t2, t3])
      assert Enum.map(result, & &1.identifier) == ["W1", "W2", "W3"]
    end

    test "goals appear after standalone tasks with children underneath" do
      standalone = task(%{id: 1, identifier: "W5", inserted_at: at(0)})
      goal = task(%{id: 2, identifier: "G1", type: :goal, inserted_at: at(1)})
      child_a = task(%{id: 3, identifier: "W1", parent_id: 2, inserted_at: at(2)})
      child_b = task(%{id: 4, identifier: "W2", parent_id: 2, inserted_at: at(3)})

      result = GoalGrouping.sort_by_goal_hierarchy([child_b, goal, standalone, child_a])
      assert Enum.map(result, & &1.identifier) == ["W5", "G1", "W1", "W2"]
    end

    test "multiple goals sorted by inserted_at with children grouped" do
      g1 = task(%{id: 1, identifier: "G1", type: :goal, inserted_at: at(0)})
      g2 = task(%{id: 2, identifier: "G2", type: :goal, inserted_at: at(2)})
      g1_child = task(%{id: 3, identifier: "W5", parent_id: 1, inserted_at: at(1)})
      g2_child = task(%{id: 4, identifier: "W10", parent_id: 2, inserted_at: at(3)})

      result = GoalGrouping.sort_by_goal_hierarchy([g2_child, g2, g1_child, g1])
      assert Enum.map(result, & &1.identifier) == ["G1", "W5", "G2", "W10"]
    end

    test "goals with no children in the list still appear" do
      standalone = task(%{id: 1, identifier: "W1", inserted_at: at(0)})
      goal = task(%{id: 2, identifier: "G1", type: :goal, inserted_at: at(1)})

      result = GoalGrouping.sort_by_goal_hierarchy([standalone, goal])
      assert Enum.map(result, & &1.identifier) == ["W1", "G1"]
    end

    test "defects are treated as standalone tasks" do
      defect = task(%{id: 1, identifier: "D1", type: :defect, inserted_at: at(0)})
      work = task(%{id: 2, identifier: "W1", inserted_at: at(1)})

      result = GoalGrouping.sort_by_goal_hierarchy([work, defect])
      assert Enum.map(result, & &1.identifier) == ["D1", "W1"]
    end

    test "child tasks whose parent goal is not in the list still appear" do
      # Simulates the Done column: a goal has some children done and some
      # still in another column. The completed children must not vanish.
      standalone = task(%{id: 1, identifier: "W3", inserted_at: at(0)})
      orphan_child = task(%{id: 2, identifier: "W7", parent_id: 99, inserted_at: at(1)})

      result = GoalGrouping.sort_by_goal_hierarchy([orphan_child, standalone])
      assert Enum.map(result, & &1.identifier) == ["W3", "W7"]
    end

    test "mix of standalone, orphan children, and goals with children" do
      standalone = task(%{id: 1, identifier: "W1", inserted_at: at(0)})
      orphan_child = task(%{id: 2, identifier: "W2", parent_id: 99, inserted_at: at(1)})
      goal = task(%{id: 3, identifier: "G1", type: :goal, inserted_at: at(2)})
      goal_child = task(%{id: 4, identifier: "W5", parent_id: 3, inserted_at: at(3)})

      result =
        GoalGrouping.sort_by_goal_hierarchy([orphan_child, goal_child, goal, standalone])

      assert Enum.map(result, & &1.identifier) == ["W1", "W2", "G1", "W5"]
    end
  end

  describe "a goal's children" do
    setup do
      %{goal: task(%{id: 1, identifier: "G1", type: :goal, inserted_at: at(0)})}
    end

    test "sort by identifier, not by when they were created", %{goal: goal} do
      w3 = task(%{id: 2, identifier: "W3", parent_id: 1, inserted_at: at(1)})
      w1 = task(%{id: 3, identifier: "W1", parent_id: 1, inserted_at: at(3)})
      w2 = task(%{id: 4, identifier: "W2", parent_id: 1, inserted_at: at(2)})

      result = GoalGrouping.sort_by_goal_hierarchy([w3, goal, w2, w1])
      assert Enum.map(result, & &1.identifier) == ["G1", "W1", "W2", "W3"]
    end

    test "compare the identifier's number as a number", %{goal: goal} do
      w10 = task(%{id: 2, identifier: "W10", parent_id: 1})
      w9 = task(%{id: 3, identifier: "W9", parent_id: 1})
      w100 = task(%{id: 4, identifier: "W100", parent_id: 1})

      result = GoalGrouping.sort_by_goal_hierarchy([w100, w10, goal, w9])
      assert Enum.map(result, & &1.identifier) == ["G1", "W9", "W10", "W100"]
    end

    test "sort a batch created at the same moment by identifier", %{goal: goal} do
      children =
        for {identifier, id} <- [{"W3158", 2}, {"W3156", 3}, {"W3157", 4}],
            do: task(%{id: id, identifier: identifier, parent_id: 1, inserted_at: at(5)})

      result = GoalGrouping.sort_by_goal_hierarchy([goal | children])
      assert Enum.map(result, & &1.identifier) == ["G1", "W3156", "W3157", "W3158"]
    end

    test "put defects before work tasks, each in number order", %{goal: goal} do
      w2 = task(%{id: 2, identifier: "W2", parent_id: 1})
      d7 = task(%{id: 3, identifier: "D7", parent_id: 1})
      w1 = task(%{id: 4, identifier: "W1", parent_id: 1})
      d3 = task(%{id: 5, identifier: "D3", parent_id: 1})

      result = GoalGrouping.sort_by_goal_hierarchy([w2, d7, goal, w1, d3])
      assert Enum.map(result, & &1.identifier) == ["G1", "D3", "D7", "W1", "W2"]
    end

    test "put an identifier of another shape last, oldest first", %{goal: goal} do
      later = task(%{id: 2, identifier: nil, parent_id: 1, inserted_at: at(4)})
      odd = task(%{id: 3, identifier: "legacy", parent_id: 1, inserted_at: at(3)})
      w5 = task(%{id: 4, identifier: "W5", parent_id: 1, inserted_at: at(9)})

      result = GoalGrouping.sort_by_goal_hierarchy([later, odd, goal, w5])
      assert Enum.map(result, & &1.id) == [1, 4, 3, 2]
    end

    test "sort the same way in the Archive's goal groups", %{goal: goal} do
      w12 = task(%{id: 2, identifier: "W12", parent_id: 1, inserted_at: at(1)})
      w2 = task(%{id: 3, identifier: "W2", parent_id: 1, inserted_at: at(2)})

      assert [%{key: "goal:1", child_rows: rows}] =
               GoalGrouping.group_rows_by_goal([w12, goal, w2])

      assert Enum.map(rows, & &1.identifier) == ["W2", "W12"]
    end
  end
end
