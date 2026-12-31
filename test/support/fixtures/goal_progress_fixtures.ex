defmodule Kanban.GoalProgressFixtures do
  @moduledoc """
  Test helpers for the goals a device follows (`Kanban.Push.GoalProgress`).
  """

  alias Kanban.BoardsFixtures
  alias Kanban.ColumnsFixtures
  alias Kanban.Push.GoalProgress
  alias Kanban.Push.GoalProgressFollower
  alias Kanban.Repo
  alias Kanban.TasksFixtures

  @doc """
  Makes the scope user's `device` follow a new goal on a new board of theirs at
  `now`, or on `:board`, and returns the follow.
  """
  def goal_follow_fixture(scope, device, opts \\ []) do
    board = Keyword.get_lazy(opts, :board, fn -> BoardsFixtures.board_fixture(scope.user) end)
    now = Keyword.get(opts, :now, DateTime.utc_now())

    goal =
      board |> ColumnsFixtures.column_fixture() |> TasksFixtures.task_fixture(%{type: :goal})

    attrs = %{"activity_token" => "activity-token-#{goal.id}", "environment" => "production"}
    {:ok, follower} = GoalProgress.follow(scope, device, goal.id, attrs, now)
    follower
  end

  @doc "The follow as it is stored now."
  def reload_follow(%GoalProgressFollower{id: id}), do: Repo.get!(GoalProgressFollower, id)
end
