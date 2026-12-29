defmodule Kanban.Notifications.FollowEvents do
  @moduledoc """
  Tells a followed agent's followers that it failed a hook, went Silent,
  completed a task or waits for its user (Live Agent View design, section 9). Call these through
  `Kanban.Notifications.Events`, whose rules they share: they run after the
  write has committed, never raise and always return `:ok`.

  The agent is the task's claimer, its `claimed_by_agent` and
  `assigned_to_id`, which a completed task keeps, or its completer when it has
  no claim, as when an agent finishes a reopened task without claiming it
  again. `Kanban.AgentFollows.followers_of/1` names the followers and
  `notify/3` drops those who are not members of the task's board. The title is
  the task's identifier and title, with anything shaped like a credential
  redacted; no failing command, reason or other agent text is copied anywhere,
  only the hook's name, in metadata. The metadata also says which wait, silence or
  failure it is, so that a push held back is dropped once that one is over
  (`Kanban.Push.FollowCheck`).

  A goal has no claimer. When its after-goal step fails, the agent is the one that
  completed its last task (`Kanban.Agents.FailedGoals.finishing_agent/1`), and the
  notification names the goal.

  Dedupe keys make a retried event notify once. The claim id in them is that of
  the claim the task was read under (`Kanban.Tasks.TaskClaim.id_of/1`), so a task
  claimed again before the notice is sent does not use up the new claim's key:

    * a hook failure uses the claim id, the hook and the attempt. An outcome
      with no attempt, as a `*_result` payload has none, counts as attempt 1,
      so a payload and a live report of one failure share a key. Only the first five
      attempts that fail notify (`Kanban.AgentActivity.ClaimLimits.alert?/2`);
    * a failed after-goal step uses the goal's id and where its run of failures
      starts, as the goal's own notification does, so one run notifies once;
    * going Silent uses the claim id and the time its silence is counted from
      (`Kanban.AgentActivity.Liveness.last_signal/1`: its last signal, or a
      later return from Review), so a later silence of the same claim is a
      new notification;
    * a wait uses the claim id and the time it started, so a wait notifies
      once and a later one of the same claim is a new notification;
    * a completion uses the task id and `completion_announced_at`, in
      microseconds, so two real completions in one second are both sent.
  """

  import Ecto.Query, only: [select: 3, where: 3]
  import Kanban.Notifications.EventSupport

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.ClaimLimits
  alias Kanban.AgentActivity.Liveness
  alias Kanban.AgentActivity.Redactor
  alias Kanban.AgentActivity.UserWait
  alias Kanban.AgentFollows
  alias Kanban.Agents
  alias Kanban.Agents.FailedGoals
  alias Kanban.Agents.Rollup
  alias Kanban.Notifications
  alias Kanban.Notifications.Notification
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim
  alias KanbanWeb.AgentKey

  @hooks ActivityEvent.hook_steps()
  @goal_hook "after_goal"
  # The longest url_path a notification holds.
  @url_path_max 255

  @doc """
  Notifies followers that a hook of `task` failed. `outcome` holds the hook's
  name as `:step` and its `:attempt`, as a
  `Kanban.AgentActivity.ActivityEvent` does, and its `:id` when it is a stored one, which
  the limit of alerts is counted by; nothing else in it is read. A nil attempt
  counts as the first.

  Nothing is sent for a name that is not a task's hook, a task never claimed or a
  hook that already notified as often as one claim may.
  A goal's `after_goal` goes through `agent_goal_hook_failed/3`.
  """
  @spec agent_hook_failed(Task.t(), %{required(:step) => String.t(), optional(any()) => any()}) ::
          :ok
  def agent_hook_failed(%Task{} = task, %{step: step} = outcome) when step in @hooks do
    safely(:agent_hook_failed, task, fn ->
      with claim_id when is_integer(claim_id) <- TaskClaim.id_of(task),
           true <- ClaimLimits.alert?(claim_id, outcome),
           do: notify_hook_failed(task, claim_id, outcome)
    end)
  end

  def agent_hook_failed(%Task{}, _outcome), do: :ok

  defp notify_hook_failed(task, claim_id, %{step: hook} = outcome) do
    attempt = Map.get(outcome, :attempt) || 1
    key = "agent_hook_failed:#{claim_id}:#{hook}:#{attempt}"
    metadata = %{"hook" => hook, "attempt" => attempt, "claim_id" => claim_id}
    notify_followers(:agent_hook_failed, task, key, %{metadata: metadata})
  end

  @doc """
  Notifies the followers of the agent that finished `goal` that its after-goal
  step failed. `streak_start` is where the current run of failures starts, and
  `goal_key` the dedupe key of the goal's own notification of it: call this after
  sending that one, because whoever has it is not told again. A follower who does
  not get it, as when they turned it off, is told.

  Nothing is sent for a goal that no agent is recorded as finishing.
  """
  @spec agent_goal_hook_failed(Task.t(), non_neg_integer(), String.t()) :: :ok
  def agent_goal_hook_failed(%Task{} = goal, streak_start, goal_key) do
    safely(:agent_hook_failed, goal, fn ->
      recipients = goal.id |> FailedGoals.finishing_agent() |> followers() |> without(goal_key)
      key = "agent_hook_failed:goal:#{goal.id}:#{streak_start}"

      notify_recipients(:agent_hook_failed, goal, recipients, key, %{
        metadata: %{"hook" => @goal_hook, "streak_start" => streak_start}
      })
    end)
  end

  defp without([], _dedupe_key), do: []

  defp without(recipients, dedupe_key) do
    ids = Enum.map(recipients, & &1.id)

    told =
      Notification
      |> where([n], n.user_id in ^ids and n.dedupe_key == ^dedupe_key)
      |> select([n], n.user_id)
      |> Repo.all()

    id_recipients(ids -- told)
  end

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
        silent_since = Liveness.last_signal(task)

        notify_for_claim(:agent_silent, task, "#{unix_us(silent_since)}", %{
          metadata: %{"silent_since" => NaiveDateTime.to_iso8601(silent_since) <> "Z"}
        })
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
  Notifies followers that `task`'s agent completed it. Call it with the
  `completion_announced_at` recorded for this completion, after its commit
  (`Kanban.Tasks.CompletionAnnouncement`). Nothing is sent for a task without
  one.
  """
  @spec agent_task_completed(Task.t()) :: :ok
  def agent_task_completed(%Task{completion_announced_at: nil}), do: :ok

  def agent_task_completed(%Task{} = task) do
    safely(:agent_task_completed, task, fn ->
      key = "agent_task_completed:#{task.id}:#{unix_us(task.completion_announced_at)}"
      notify_followers(:agent_task_completed, task, key, %{})
    end)
  end

  @doc """
  Notifies followers that the agent of the task `task_id` has waited for its
  user since `started_at`. Call it from a job, never from the request that
  reports the wait (`Kanban.Notifications.AgentWaitingWorker`): the task is
  read again here, and nothing is sent once that wait is over or another has
  replaced it.

  The metadata says whether the agent needs permission or asked a question;
  Stride never receives what it asked. The link opens the agent's details, or
  the task when the agent's name makes that path too long to store.
  """
  @spec agent_waiting(integer(), DateTime.t()) :: :ok
  def agent_waiting(task_id, %DateTime{} = started_at) do
    safely(:agent_waiting, %Task{id: task_id}, fn ->
      with {task, wait} <- UserWait.waiting_task(task_id, started_at, DateTime.utc_now()) do
        metadata = %{
          "kind" => Atom.to_string(wait.kind),
          "started_at" => DateTime.to_iso8601(wait.started_at)
        }

        extra = Map.merge(%{metadata: metadata}, agent_path(agent(task)))
        notify_for_claim(:agent_waiting, task, "#{unix_us(wait.started_at)}", extra)
      end
    end)
  end

  # The agent's own page. A subagent is shown with its parent there.
  defp agent_path(nil), do: %{}

  defp agent_path(identity) do
    path = "/agents/live/" <> (identity |> Rollup.rolled_identity() |> AgentKey.encode())
    if byte_size(path) <= @url_path_max, do: %{url_path: path}, else: %{}
  end

  defp notify_for_claim(type, task, suffix, extra) do
    case TaskClaim.id_of(task) do
      nil -> :ok
      claim_id -> notify_followers(type, task, "#{type}:#{claim_id}:#{suffix}", extra)
    end
  end

  defp notify_followers(type, task, dedupe_key, extra),
    do: notify_recipients(type, task, task |> agent() |> followers(), dedupe_key, extra)

  defp notify_recipients(_type, _task, [], _dedupe_key, _extra), do: :ok

  defp notify_recipients(type, task, recipients, dedupe_key, extra) do
    board_id = board_id_for(task)

    attrs =
      task
      |> redact_title()
      |> attrs(board_id, task_path(board_id, task), dedupe_key)
      |> Map.merge(extra)

    Notifications.notify(type, recipients, attrs)
  end

  # The title is free text that reaches an email (section 11.3).
  defp redact_title(task) do
    {title, _kinds} = Redactor.redact(task.title)
    %{task | title: title}
  end

  # Claims.claimer_identity/1 is nil for a Done task, so the identity is built
  # here from the same two fields.
  defp agent(%Task{claimed_by_agent: name, assigned_to_id: owner_id}) when is_binary(name),
    do: identity(name, owner_id)

  defp agent(%Task{completed_by_agent: name, completed_by_id: owner_id}) when is_binary(name),
    do: identity(name, owner_id)

  defp agent(_task), do: nil

  defp identity(name, owner_id),
    do: {name, Agents.owner_key_for_owner(owner_id && %{id: owner_id})}

  defp followers(nil), do: []
  defp followers(identity), do: identity |> AgentFollows.followers_of() |> id_recipients()
end
