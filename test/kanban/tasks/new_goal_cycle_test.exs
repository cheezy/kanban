defmodule Kanban.Tasks.NewGoalCycleTest do
  use ExUnit.Case, async: true

  alias Kanban.Tasks.NewGoalCycle

  test "names the first task of a cycle, not one that only waits for the cycle" do
    children = [{"W1", []}, {"W2", ["W3"]}, {"W3", ["W4"]}, {"W4", ["W3"]}]
    assert NewGoalCycle.find("G1", children) == 2
  end

  test "a task that waits for a task that waits for the goal is in a cycle too" do
    assert NewGoalCycle.find("G1", [{"W1", ["W2"]}, {"W2", ["G1"]}]) == 0
  end

  test "stored tasks, other values and a task that names itself make no cycle" do
    assert NewGoalCycle.find("G9", [{"W8", ["W1", "W8", 7, nil]}, {"W9", ["W8", "G1"]}]) == nil
    assert NewGoalCycle.find("G9", [{"W8", ["W8", "W8"]}]) == nil
    assert NewGoalCycle.find("G9", []) == nil
  end
end
