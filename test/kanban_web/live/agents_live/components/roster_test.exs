defmodule KanbanWeb.AgentsLive.Components.RosterTest do
  use ExUnit.Case, async: true

  alias KanbanWeb.AgentsLive.Components.Roster

  @outcome %{hook: "after_doing", attempt: 1, state: "failed"}
  @entry %{identifier: "W42", last_hook_outcome: @outcome, failed: true}
  @other %{identifier: "W43", last_hook_outcome: nil, failed: false}

  @agents [
    %{name: "Ada", owner_key: "1", current_tasks: [@other, @entry]},
    %{name: "Ada", owner_key: "2", current_tasks: [%{identifier: "W42", last_hook_outcome: nil}]}
  ]

  @detail %{current_task: %{identifier: "W42"}}

  describe "selected_outcome_entry/3" do
    test "returns the selected agent's entry for the panel's current task" do
      assert Roster.selected_outcome_entry(@agents, {"Ada", "1"}, @detail) == @entry
    end

    test "matches the owner as well as the name" do
      assert %{last_hook_outcome: nil} =
               Roster.selected_outcome_entry(@agents, {"Ada", "2"}, @detail)
    end

    test "returns nil for an agent the roster does not hold" do
      assert Roster.selected_outcome_entry(@agents, {"Bo", "1"}, @detail) == nil
    end

    test "returns nil when the agent holds no entry for the current task" do
      detail = %{current_task: %{identifier: "W99"}}
      assert Roster.selected_outcome_entry(@agents, {"Ada", "1"}, detail) == nil
    end

    test "returns nil with no selection, no detail or no current task" do
      assert Roster.selected_outcome_entry(@agents, nil, @detail) == nil
      assert Roster.selected_outcome_entry(@agents, {"Ada", "1"}, nil) == nil
      assert Roster.selected_outcome_entry(@agents, {"Ada", "1"}, %{current_task: nil}) == nil
    end
  end
end
