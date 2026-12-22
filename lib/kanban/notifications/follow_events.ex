defmodule Kanban.Notifications.FollowEvents do
  @moduledoc """
  Tells a followed agent's followers that it failed a hook, went Silent or
  completed a task (Live Agent View design, section 9). Call these through
  `Kanban.Notifications.Events`, whose rules they share: they run after the
  write has committed, never raise and always return `:ok`.

  The agent is the task's claimer, its `claimed_by_agent` and `assigned_to_id`,
  which a completed task keeps. `Kanban.AgentFollows.followers_of/1` names the
  followers and `notify/3` drops those who are not members of the task's
  board. The title is the task's identifier and title, with anything shaped
  like a credential redacted; no failing command, reason or other agent text is
  copied anywhere, only the hook's name, in metadata.

  Dedupe keys make a retried event notify once. The claim id in them is that of
  the claim the task was read under (`Kanban.Tasks.TaskClaim.id_of/1`), so a task
  claimed again before the notice is sent does not use up the new claim's key:

    * a hook failure uses the claim id, the hook and the attempt. An outcome
      with no attempt, as a `*_result` payload has none, counts as attempt 1,
      so a payload and a live report of one failure share a key;
    * going Silent uses the claim id and the time its silence is counted from
      (`Kanban.AgentActivity.Liveness.last_signal/1`: its last signal, or a
      later return from Review), so a later silence of the same claim is a
      new notification;
    * a completion uses the task id and `completed_at`, or
      `review_requested_at` for a task its agent completed that is still
      waiting for review.
  """

  import Ecto.Query, only: [select: 3, where: 3]
  import Kanban.Notifications.EventSupport

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.Liveness
  alias Kanban.AgentActivity.Redactor
  alias Kanban.AgentFollows
  alias Kanban.Agents
  alias Kanban.Notifications
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim

  @hooks ActivityEvent.hook_steps() ++ ActivityEvent.result_steps()

  @doc """
  Notifies followers that a hook of `task` failed. `outcome` holds the hook's
  name as `:step` and its `:attempt`, as a
  `Kanban.AgentActivity.ActivityEvent` does; nothing else in it is read. A nil
  attempt counts as the first.

  Nothing is sent for a name that is not a hook or a task never claimed.
  """
  @spec agent_hook_failed(Task.t(), %{required(:step) => String.t(), optional(any()) => any()}) ::
          :ok
  def agent_hook_failed(%Task{} = task, %{step: step} = outcome) when step in @hooks do
    safely(:agent_hook_failed, task, fn ->
      attempt = Map.get(outcome, :attempt) || 1

      notify_for_claim(:agent_hook_failed, task, "#{step}:#{attempt}", %{
        metadata: %{"hook" => step}
      })
    end)
  end

  def agent_hook_failed(%Task{}, _outcome), do: :ok

  @doc """
  Notifies followers that `task`'s agent went Silent. Only its id, column and
  the times `Kanban.AgentActivity.Liveness.last_signal/1` reads are used: the
  sweep loads no title or agent name, so they are read here. Nothing is sent
  for a task with no `last_signal_at` or never claimed, nor for one that
  signalled, was claimed again, moved to another column, came back from Review
  or was deleted since `task` was read, as that silence is over.
  """
  @spec agent_silent(Task.t()) :: :ok
  def agent_silent(%Task{last_signal_at: nil}), do: :ok

  def agent_silent(%Task{} = swept) do
    safely(:agent_silent, swept, fn ->
      with %Task{} = task <- still_silent(swept) do
        silent_since = task |> Liveness.last_signal() |> unix_us()
        notify_for_claim(:agent_silent, task, "#{silent_since}", %{})
      end
    end)
  end

  @notified_fields [
    :id,
    :identifier,
    :title,
    :column_id,
    :claimed_at,
    :claimed_by_agent,
    :assigned_to_id,
    :last_signal_at,
    :reviewed_at,
    :returned_to_doing_at
  ]

  # A claim and every report write last_signal_at, a completion moves the task
  # and a return from Review is stamped, so a task in the same column with the
  # same last signal is in the silence that was swept.
  defp still_silent(%Task{id: id, column_id: column_id} = swept) do
    task =
      Task
      |> where([t], t.id == ^id and t.column_id == ^column_id)
      |> select([t], struct(t, ^@notified_fields))
      |> Repo.one()

    if task && Liveness.last_signal(task) == Liveness.last_signal(swept), do: task
  end

  @doc """
  Notifies followers that `task`'s agent completed it. Call it once per
  completion: when the task moves to Done, or to Review if it needs review.
  Nothing is sent for a task with neither `completed_at` nor
  `review_requested_at`.
  """
  @spec agent_task_completed(Task.t()) :: :ok
  def agent_task_completed(%Task{completed_at: nil, review_requested_at: nil}), do: :ok

  def agent_task_completed(%Task{} = task) do
    safely(:agent_task_completed, task, fn ->
      completed_at = task.completed_at || task.review_requested_at
      key = "agent_task_completed:#{task.id}:#{unix(completed_at)}"
      notify_followers(:agent_task_completed, task, key, %{})
    end)
  end

  defp notify_for_claim(type, task, suffix, extra) do
    case TaskClaim.id_of(task) do
      nil -> :ok
      claim_id -> notify_followers(type, task, "#{type}:#{claim_id}:#{suffix}", extra)
    end
  end

  defp notify_followers(type, task, dedupe_key, extra) do
    case followers(task) do
      [] ->
        :ok

      recipients ->
        board_id = board_id_for(task)

        attrs =
          task
          |> redact_title()
          |> attrs(board_id, task_path(board_id, task), dedupe_key)
          |> Map.merge(extra)

        Notifications.notify(type, recipients, attrs)
    end
  end

  # The title is free text that reaches an email (section 11.3).
  defp redact_title(task) do
    {title, _kinds} = Redactor.redact(task.title)
    %{task | title: title}
  end

  # Claims.claimer_identity/1 is nil for a Done task, so the identity is built
  # here from the same two fields.
  defp followers(%Task{claimed_by_agent: name, assigned_to_id: owner_id})
       when is_binary(name) do
    owner_key = Agents.owner_key_for_owner(owner_id && %{id: owner_id})

    {name, owner_key} |> AgentFollows.followers_of() |> id_recipients()
  end

  defp followers(_task), do: []
end
