defmodule Kanban.Push.FollowCheck do
  @moduledoc """
  Whether what a follow type's push tells is still true when it is sent
  (`Kanban.Push.PushWorker`, step 3). A push can wait in the queue, for a retry
  or for quiet hours to end, and by then the agent may be back at work.

  The notification's metadata says which wait, silence or failure it is about
  (`Kanban.Notifications.FollowEvents`), so a later one, which has a push of its
  own, never keeps an earlier push alive. Metadata that is missing or cannot be
  read counts as over.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.UserWait
  alias Kanban.Notifications.Notification
  alias Kanban.Repo
  alias Kanban.Tasks.AfterGoalAttempt
  alias Kanban.Tasks.Task

  @goal_hook "after_goal"

  @doc """
  Whether the push for `notification` still holds at `now`:

    * `agent_waiting`: the same wait is on (`Kanban.AgentActivity.UserWait`);
    * `agent_silent`: the agent has shown no life since, and is still Silent
      (`Kanban.AgentActivity.silent_since?/3`);
    * `agent_hook_failed`: that attempt is still the claim's latest hook outcome
      (`Kanban.AgentActivity.hook_failed?/4`), or for a goal its after-goal step
      still fails, in the same run of failures.

  True for every other type.
  """
  @spec still_on?(Notification.t(), DateTime.t()) :: boolean()
  def still_on?(%Notification{event_type: :agent_waiting} = n, now) do
    with {:ok, started_at} <- time(n.metadata["started_at"]),
         {_task, _wait} <- UserWait.waiting_task(n.task_id, started_at, now) do
      true
    else
      _over -> false
    end
  end

  def still_on?(%Notification{event_type: :agent_silent} = n, now) do
    case time(n.metadata["silent_since"]) do
      {:ok, since} -> AgentActivity.silent_since?(n.task_id, since, now)
      :error -> false
    end
  end

  def still_on?(
        %Notification{event_type: :agent_hook_failed, task_id: id, metadata: about},
        _now
      ),
      do: hook_failed?(id, about)

  def still_on?(%Notification{}, _now), do: true

  defp hook_failed?(goal_id, %{"hook" => @goal_hook, "streak_start" => start})
       when is_integer(goal_id) do
    case goal_id |> goal_query() |> Repo.one() do
      %Task{after_goal_attempts: attempts} = goal ->
        AfterGoalAttempt.failed?(goal) and AfterGoalAttempt.streak_start(attempts) == start

      nil ->
        false
    end
  end

  defp hook_failed?(task_id, %{"hook" => hook, "attempt" => attempt, "claim_id" => claim_id}),
    do: AgentActivity.hook_failed?(task_id, claim_id, hook, attempt)

  defp hook_failed?(_task_id, _metadata), do: false

  defp goal_query(id) do
    from(t in Task,
      where: t.id == ^id and is_nil(t.archived_at),
      select:
        struct(t, [:id, :type, :after_goal_status, :after_goal_result, :after_goal_attempts])
    )
  end

  defp time(iso) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, at, _offset} -> {:ok, at}
      _unreadable -> :error
    end
  end

  defp time(_missing), do: :error
end
