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

  Dedupe keys make a retried event notify once:

    * a hook failure uses the claim id, the hook and the attempt;
    * going Silent uses the claim id and the `last_signal_at` it went silent
      after, so a later silence of the same claim is a new notification;
    * a completion uses the task id and `completed_at`.
  """

  import Kanban.Notifications.EventSupport

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.Redactor
  alias Kanban.AgentFollows
  alias Kanban.Agents
  alias Kanban.Notifications
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim

  @hooks ActivityEvent.hook_steps() ++ ActivityEvent.result_steps()

  @doc """
  Notifies followers that a hook of `task` failed. `outcome` holds the hook's
  name as `:step` and its `:attempt`, as a
  `Kanban.AgentActivity.ActivityEvent` does; nothing else in it is read.

  Nothing is sent for a name that is not a hook or a task never claimed.
  """
  @spec agent_hook_failed(Task.t(), %{required(:step) => String.t(), optional(any()) => any()}) ::
          :ok
  def agent_hook_failed(%Task{} = task, %{step: step} = outcome) when step in @hooks do
    safely(:agent_hook_failed, task, fn ->
      attempt = Map.get(outcome, :attempt)

      notify_for_claim(:agent_hook_failed, task, "#{step}:#{attempt}", %{
        metadata: %{"hook" => step}
      })
    end)
  end

  def agent_hook_failed(%Task{}, _outcome), do: :ok

  @doc """
  Notifies followers that `task`'s agent went Silent. Nothing is sent for a
  task with no `last_signal_at` or never claimed.
  """
  @spec agent_silent(Task.t()) :: :ok
  def agent_silent(%Task{last_signal_at: nil}), do: :ok

  def agent_silent(%Task{last_signal_at: last_signal_at} = task) do
    safely(:agent_silent, task, fn ->
      notify_for_claim(:agent_silent, task, "#{unix_us(last_signal_at)}", %{})
    end)
  end

  @doc """
  Notifies followers that `task` was completed. Nothing is sent for a task
  with no `completed_at`.
  """
  @spec agent_task_completed(Task.t()) :: :ok
  def agent_task_completed(%Task{completed_at: nil}), do: :ok

  def agent_task_completed(%Task{completed_at: completed_at} = task) do
    safely(:agent_task_completed, task, fn ->
      key = "agent_task_completed:#{task.id}:#{unix(completed_at)}"
      notify_followers(:agent_task_completed, task, key, %{})
    end)
  end

  defp notify_for_claim(type, task, suffix, extra) do
    case TaskClaim.latest_id(task.id) do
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
