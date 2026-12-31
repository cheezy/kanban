defmodule Kanban.Push.GoalProgressSender do
  @moduledoc """
  Sends one message about a followed goal's progress to the device that follows
  it, for `Kanban.Push.GoalProgressWorker`.

  Everything the message depends on is read just before it is sent, because any
  of it can change while the job waits: the device and its person, the goal, the
  person's access to its board (`Kanban.Workspaces.Policy`), the plan, the
  counts and whether titles are hidden. So a person who was removed from the
  board gets no counts, whatever queued the job.

  ## An update

  `send_update/2` sends the goal's counts when they differ from the last ones
  the device was sent:

    * a device that is revoked, or whose person is disabled, gets nothing;
    * a follow that is over (its goal finished, archived or deleted, the board
      lost, 12 hours old) is ended, which queues its end message;
    * without a plan that allows pushes, or without a token, nothing is sent and
      nothing remembered, so the next change is sent once there is one.

  ## The end

  `send_end/1` sends the last message of a follow that ended. While the person
  can still see the goal it holds the counts as they are now, and the iPhone
  keeps a finished goal's for four hours. Otherwise, for a deleted goal, a lost
  board or a lost plan, it says only that the progress is over: every count is
  0, there is no title, the identifier is `#` and the goal's id, and the iPhone
  removes it at once.

  ## Results

  Each try to send a message emits `[:kanban, :push, :goal_progress_attempted]`
  with the platform and the result, and nothing else, also when it never reached
  Apple or Google. A dead activity token ends that one follow, and never touches
  the device's own push token; Android has only that one, so a dead one is
  cleared. No token, title or count is ever logged.
  """

  import Ecto.Query, only: [from: 2, where: 3]

  alias Kanban.Accounts.User
  alias Kanban.Devices.Device
  alias Kanban.Devices.PushTokens
  alias Kanban.Organizations
  alias Kanban.Plans
  alias Kanban.Push
  alias Kanban.Push.Adapter
  alias Kanban.Push.GoalProgressEnding
  alias Kanban.Push.GoalProgressFollower
  alias Kanban.Push.GoalProgressQueue
  alias Kanban.Push.ProgressPayload
  alias Kanban.Push.PushWorker
  alias Kanban.Repo
  alias Kanban.Tasks.GoalCounts
  alias Kanban.Tasks.Task
  alias Kanban.Workspaces.Policy

  require Logger

  @slow_down [:rate_limited, :unavailable]
  @no_counts %{total: 0, completed: 0, doing: 0, review: 0, blocked: 0}

  @doc """
  Sends the follow with `follower_id` its goal's counts, in the turn taken at
  `taken_at`. Returns `:again` when the message should have another turn: Apple
  or Google asked to slow down, or the token was replaced while it was sent.
  """
  @spec send_update(integer(), DateTime.t()) :: :ok | :again
  def send_update(follower_id, taken_at) do
    with %GoalProgressFollower{ended_at: nil} = follower <- load(follower_id),
         true <- reachable?(follower) do
      update(follower, taken_at)
    else
      _nobody_to_tell -> :ok
    end
  end

  defp update(follower, taken_at) do
    cond do
      over?(follower, taken_at) -> end_follow(follower)
      not unlocked?(follower) -> :ok
      not token?(follower) -> :ok
      true -> send_changed(follower, counts(follower.goal), taken_at)
    end
  end

  defp over?(%{goal: goal} = follower, now) do
    ends_at = GoalProgressFollower.ends_at(follower)
    goal_over?(goal) or DateTime.compare(ends_at, now) != :gt or not reads_board?(follower)
  end

  defp goal_over?(nil), do: true
  defp goal_over?(%Task{status: status, archived_at: at}), do: status == :completed or at != nil

  # The start time keeps a new follow of the same goal running.
  defp end_follow(follower) do
    follower |> same_follow() |> GoalProgressEnding.with_message(DateTime.utc_now())
    :ok
  end

  defp send_changed(follower, counts, taken_at) do
    state = Map.new(counts, fn {name, count} -> {Atom.to_string(name), count} end)

    if state == follower.last_state do
      :ok
    else
      payload =
        ProgressPayload.update(follower.goal, counts,
          hide_titles: hide_titles?(follower),
          at: taken_at
        )

      follower |> deliver(payload) |> after_update(follower, state, taken_at)
    end
  end

  defp after_update(:sent, follower, state, taken_at) do
    case GoalProgressQueue.record_sent(follower, taken_at, state) do
      :ok -> :ok
      :stale -> :again
    end
  end

  # A message that was not answered may have arrived all the same, so what the
  # device shows is not known and the next message goes whatever it holds.
  defp after_update(:unavailable, follower, _state, taken_at) do
    GoalProgressQueue.record_sent(follower, taken_at, nil)
    :again
  end

  defp after_update(:rate_limited, _follower, _state, _taken_at), do: :again

  defp after_update(:unregistered, follower, _state, _taken_at) do
    drop_dead_token(follower)
    :ok
  end

  defp after_update(_refused, _follower, _state, _taken_at), do: :ok

  # An app that replaced the token meanwhile keeps its follow.
  defp drop_dead_token(%{device: %Device{platform: :ios}} = follower) do
    follower
    |> same_follow()
    |> GoalProgressQueue.with_token(follower.activity_token)
    |> GoalProgressEnding.quietly(DateTime.utc_now())
  end

  defp drop_dead_token(%{device: %Device{} = device}), do: PushTokens.clear(device)

  defp same_follow(%GoalProgressFollower{id: id, started_at: started_at}),
    do: where(GoalProgressFollower, [f], f.id == ^id and f.started_at == ^started_at)

  @doc """
  Sends the end message of the follow with `follower_id`, unless it was sent
  already or the goal was followed again, and closes the follow. Returns
  `{:slow_down, follower}`, and leaves it open, when Apple or Google asked to
  slow down.
  """
  @spec send_end(integer()) :: :ok | {:slow_down, GoalProgressFollower.t()}
  def send_end(follower_id) do
    case load(follower_id) do
      %GoalProgressFollower{ended_at: %DateTime{}, message_due_at: %DateTime{}} = follower ->
        finish(follower)

      _sent_or_followed_again ->
        :ok
    end
  end

  defp finish(follower) do
    result = if reachable?(follower) and token?(follower), do: deliver(follower, last(follower))

    if result in @slow_down, do: {:slow_down, follower}, else: close(follower, result)
  end

  defp close(%{device: %Device{platform: :android} = device} = follower, :unregistered) do
    PushTokens.clear(device)
    GoalProgressEnding.close(follower)
  end

  defp close(follower, _result), do: GoalProgressEnding.close(follower)

  defp last(follower) do
    now = DateTime.utc_now()

    if follower.goal != nil and reads_board?(follower) and unlocked?(follower) do
      opts = [hide_titles: hide_titles?(follower), at: now] ++ dismissal(follower.goal, now)
      ProgressPayload.finish(follower.goal, counts(follower.goal), opts)
    else
      %{id: follower.goal_id, identifier: nil, title: nil, status: :open}
      |> ProgressPayload.finish(@no_counts, hide_titles: true, at: now, dismiss_at: now)
    end
  end

  # Only a finished goal is worth looking at once its progress is over.
  defp dismissal(%Task{status: :completed, archived_at: nil}, _now), do: []
  defp dismissal(%Task{}, now), do: [dismiss_at: now]

  defp load(follower_id) do
    from(f in GoalProgressFollower,
      join: d in assoc(f, :device),
      join: u in assoc(d, :user),
      left_join: g in assoc(f, :goal),
      left_join: c in assoc(g, :column),
      where: f.id == ^follower_id,
      preload: [device: {d, user: u}, goal: {g, column: c}]
    )
    |> Repo.one()
  end

  defp reachable?(%{device: %Device{revoked_at: nil, user: %User{} = user}}),
    do: is_nil(user.disabled_at) and not is_nil(user.confirmed_at)

  defp reachable?(_follower), do: false

  defp reads_board?(follower),
    do: Policy.effective_board_access(follower.goal.column.board_id, follower.device.user) != nil

  defp unlocked?(%{device: %Device{user: user}, goal: goal}),
    do: Plans.user_unlocked?(user) and Plans.board_unlocked?(goal.column.board_id)

  defp token?(follower), do: match?({:ok, _token}, Adapter.progress_token(follower))

  defp hide_titles?(%{device: %Device{user: user}}), do: Organizations.hide_titles?(user)

  defp counts(%Task{id: id}),
    do: [id] |> GoalCounts.children_by_goal() |> Map.get(id, []) |> GoalCounts.counts()

  defp deliver(%{device: device} = follower, payload) do
    result =
      case Push.send_progress(follower, payload) do
        :ok -> :sent
        :unregistered -> :unregistered
        {:error, reason} -> PushWorker.failure_reason(reason)
      end

    if result != :sent do
      Logger.warning(
        "goal progress not sent (follower_id=#{follower.id}, device_id=#{device.id}): #{result}"
      )
    end

    Kanban.Telemetry.emit([:kanban, :push, :goal_progress_attempted], %{count: 1}, %{
      platform: device.platform,
      result: result
    })

    result
  end
end
