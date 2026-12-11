defmodule KanbanWeb.AgentsLive.InterventionsReassignableTest do
  @moduledoc """
  `KanbanWeb.AgentsLive.Interventions.reassignable_goal_ids/2` against the
  database, since each id is cleared by `Kanban.Tasks.can_intervene?/2`.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Boards
  alias KanbanWeb.AgentsLive.Interventions

  describe "reassignable_goal_ids/2" do
    test "reassignable_goal_ids keeps only goals can_intervene allows" do
      viewer = user_fixture()
      own_goal = viewer |> board_fixture() |> column_fixture() |> task_fixture(%{type: :goal})

      board_owner = user_fixture()
      other_board = board_fixture(board_owner)
      {:ok, _} = Boards.add_user_to_board(other_board, viewer, :modify, board_owner)
      member_goal = other_board |> column_fixture() |> task_fixture(%{type: :goal})

      targets = [
        %{stalled_details: [%{goal: own_goal}, %{goal: member_goal}]},
        %{stalled_details: []}
      ]

      viewer_scope = Scope.for_user(viewer)
      board_owner_scope = Scope.for_user(board_owner)

      assert Interventions.reassignable_goal_ids(viewer_scope, targets) ==
               MapSet.new([own_goal.id])

      assert Interventions.reassignable_goal_ids(board_owner_scope, targets) ==
               MapSet.new([member_goal.id])
    end

    test "is empty with no targets or no scope" do
      viewer = user_fixture()
      goal = viewer |> board_fixture() |> column_fixture() |> task_fixture(%{type: :goal})
      targets = [%{stalled_details: [%{goal: goal}]}]

      viewer_scope = Scope.for_user(viewer)

      assert Interventions.reassignable_goal_ids(viewer_scope, []) == MapSet.new()
      assert Interventions.reassignable_goal_ids(nil, targets) == MapSet.new()
    end
  end
end
