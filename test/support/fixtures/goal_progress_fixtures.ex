defmodule Kanban.GoalProgressFixtures do
  @moduledoc """
  Test helpers for the goals a device follows (`Kanban.Push.GoalProgress`).
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.BoardsFixtures
  alias Kanban.ColumnsFixtures
  alias Kanban.Push.APNsMock
  alias Kanban.Push.FCMMock
  alias Kanban.Push.GoalProgress
  alias Kanban.Push.GoalProgressFollower
  alias Kanban.Repo
  alias Kanban.TasksFixtures
  alias Kanban.Workspaces.Policy

  @doc """
  Makes the scope user's `device` follow a new goal on a new board of theirs at
  `now`, or one on `:board`, or `:goal` itself, and returns the follow.
  """
  def goal_follow_fixture(scope, device, opts \\ []) do
    now = Keyword.get(opts, :now, DateTime.utc_now())
    goal = Keyword.get_lazy(opts, :goal, fn -> new_goal(scope, opts[:board]) end)

    attrs = %{"activity_token" => "activity-token-#{goal.id}", "environment" => "production"}
    {:ok, follower} = GoalProgress.follow(scope, device, goal.id, attrs, now)
    follower
  end

  defp new_goal(scope, board) do
    (board || BoardsFixtures.board_fixture(scope.user))
    |> ColumnsFixtures.column_fixture()
    |> TasksFixtures.task_fixture(%{type: :goal})
  end

  @doc "The follow as it is stored now."
  def reload_follow(%GoalProgressFollower{id: id}), do: Repo.get!(GoalProgressFollower, id)

  @doc """
  The follows of `goal` that are live at `now`, oldest first: neither they nor
  what they depend on is over (`Kanban.Push.GoalProgress`).
  """
  def live_follows(goal, now \\ DateTime.utc_now()) do
    from(f in GoalProgressFollower,
      join: d in assoc(f, :device),
      join: u in assoc(d, :user),
      join: g in assoc(f, :goal),
      join: c in assoc(g, :column),
      where: f.goal_id == ^goal.id and is_nil(f.ended_at),
      where: is_nil(d.revoked_at) and is_nil(u.disabled_at),
      where: g.status != :completed and is_nil(g.archived_at),
      order_by: f.id,
      select: {f, d.user_id, c.board_id}
    )
    |> Repo.all()
    |> Enum.filter(fn {follower, user_id, board_id} ->
      ends_at = GoalProgressFollower.ends_at(follower)
      DateTime.after?(ends_at, now) and Policy.effective_board_access(board_id, user_id) != nil
    end)
    |> Enum.map(&elem(&1, 0))
  end

  @doc """
  Answers every message about a goal's progress with `result`, on both
  platforms, and keeps it for `sent_progress/0`.
  """
  def answer_progress(result \\ :ok) do
    Mox.stub(APNsMock, :send_progress, keep_progress(result))
    Mox.stub(FCMMock, :send_progress, keep_progress(result))
    :ok
  end

  @doc """
  Answers the next message for an iPhone with `result`, and the ones after it
  with `:ok`. A function is called with the follow while the message is being
  sent, and returns the result.
  """
  def answer_next_progress(result) do
    Mox.expect(APNsMock, :send_progress, keep_progress(result))
    # An expectation drops the stub that was there.
    Mox.stub(APNsMock, :send_progress, keep_progress(:ok))
    :ok
  end

  defp keep_progress(result) do
    test_pid = self()

    fn follower, payload ->
      send(test_pid, {:progress, follower.device_id, payload})
      if is_function(result, 1), do: result.(follower), else: result
    end
  end

  @doc """
  Runs the progress jobs that wait, the ones they queue and the ones due later,
  until none is left.
  """
  def run_progress_jobs,
    do: Oban.drain_queue(queue: :push, with_scheduled: true, with_recursion: true)

  @doc "The messages sent since the last call, as `{device_id, payload}`, oldest first."
  def sent_progress do
    receive do
      {:progress, device_id, payload} -> [{device_id, payload} | sent_progress()]
    after
      0 -> []
    end
  end
end
