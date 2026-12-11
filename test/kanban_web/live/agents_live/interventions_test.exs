defmodule KanbanWeb.AgentsLive.InterventionsTest do
  use ExUnit.Case, async: true

  alias Kanban.Accounts.User
  alias Kanban.Tasks.Task
  alias KanbanWeb.AgentsLive.Interventions

  require Interventions

  describe "build_reassign_state/1 (D385)" do
    test "offers enabled board members as owners and leaves disabled accounts out" do
      members = [
        %{user: %User{id: 1, name: "Ada", email: "ada@example.test", disabled_at: nil}},
        %{
          user: %User{
            id: 2,
            name: "Gone",
            email: "gone@example.test",
            disabled_at: ~U[2026-10-01 00:00:00Z]
          }
        },
        %{user: %User{id: 3, name: nil, email: "eve@example.test", disabled_at: nil}}
      ]

      state = Interventions.build_reassign_state(%{goal: :goal, children: [], members: members})

      assert state.member_options == [{"Ada", 1}, {"eve@example.test", 3}]
      assert state.goal == :goal
    end
  end

  describe "find_stalled_goal/2" do
    setup do
      goal = %Task{id: 7, title: "Ship the API"}
      other = %Task{id: 9}

      targets = [
        %{stalled_details: [%{goal: goal}]},
        %{stalled_details: [%{goal: other}]},
        %{stalled_details: []}
      ]

      %{goal: goal, other: other, targets: targets}
    end

    test "finds a stalled goal in the page's targets by its id",
         %{goal: goal, other: other, targets: targets} do
      assert Interventions.find_stalled_goal(targets, "7") == goal
      assert Interventions.find_stalled_goal(targets, "9") == other
    end

    test "find_stalled_goal refuses a goal not in the page's rollup", %{targets: targets} do
      assert Interventions.find_stalled_goal(targets, "8") == nil
      assert Interventions.find_stalled_goal([], "7") == nil
    end

    test "find_stalled_goal refuses a non-integer id", %{targets: targets} do
      for goal_id <- ["7abc", "abc", "", " 7", "7.0", 7, nil, %{"id" => "7"}] do
        assert Interventions.find_stalled_goal(targets, goal_id) == nil
      end
    end
  end

  describe "handle_event/4 guards" do
    test "an intervention event is recognised and any other event is not" do
      assert Interventions.is_intervention_event("open_reassign")
      assert Interventions.is_intervention_event("undo_intervention")
      refute Interventions.is_intervention_event("archive_target")
      refute Interventions.is_intervention_event("toggle_detail_section")
    end
  end

  describe "clear_undo/2" do
    test "clears the snapshot only for its own token" do
      token = make_ref()
      socket = %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}, undo: %{token: token}}}

      assert Interventions.clear_undo(socket, token).assigns.undo == nil
      assert Interventions.clear_undo(socket, make_ref()).assigns.undo == %{token: token}

      cleared = %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}, undo: nil}}
      assert Interventions.clear_undo(cleared, token).assigns.undo == nil
    end
  end
end
