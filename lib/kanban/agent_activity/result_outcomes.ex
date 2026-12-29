defmodule Kanban.AgentActivity.ResultOutcomes do
  @moduledoc """
  Stores a hook outcome from the `*_result` payload an agent sends with a
  claim, complete, mark_reviewed or after_goal request (Live Agent View
  design, sections 11.3 and 13.1, Phase 8), as one
  `Kanban.AgentActivity.ActivityEvent` row with source `result_payload`.

  Agents on older plugins and ports send no live events, and `before_doing`,
  `after_review` and `after_goal` run outside a held claim, so these
  payloads are the only record of those outcomes for many agents.

  Only the outcome is taken from a payload:

    * `exit_code` 0 stores state `finished`, any other integer state
      `failed`; a payload without an integer `exit_code` stores nothing;
    * `duration_ms` when it is a non-negative integer;
    * reason code `timed_out` when a failed payload says `timed_out: true`;
    * `failed_command` when a failed payload names one, after
      `Kanban.AgentActivity.Redactor.redact/1`, with the redaction audited.

  `output`, `stdout`, `stderr` and every other field are never read, so no
  hook output is ever stored (section 11.3, decision 19).

  ## One outcome per hook

  The payloads carry no attempt number, so a task hook's payload outcome is
  skipped when a live outcome (source `live`, state `finished` or `failed`)
  for that hook was stored in the same round of work of the task's latest claim
  (`Kanban.Tasks.TaskClaim`). A return from Review to Doing starts a round, and
  `Kanban.AgentActivity.Steps.Rounds` says which round an outcome is in, so the
  outcomes of the other rounds are kept. The check runs
  under a row lock on the task, the same row `Kanban.AgentActivity` locks when it
  stores a live report, so the two writes run one after the other. A live outcome
  stored after a payload outcome removes it (`supersede/2`), so either order
  leaves one outcome per hook and round. Under the same lock, an outcome whose task was
  claimed again since it was read is skipped: it is not the current claim's. So is
  one of a claim that has stored all it may (`Kanban.AgentActivity.ClaimLimits`).

  An `after_goal` report is stored on the goal, which has no claim, so no
  claim check runs. Its `attempt` is the goal's 1-based attempt count, and a
  partial unique index keeps two reports of the same attempt to one row.

  ## Who an outcome names

  The agent that ran the hook, with the person it worked for (`owner_id`):

    * `before_doing`, `after_doing` and `before_review` belong to a claim, so
      they name the agent that holds it, `claimed_by_agent`, for `assigned_to_id`.
      A task sent back by a review still names the agent of the earlier
      completion, which may be another one. Only a task completed with no claim
      left, as after a reopening (`Kanban.Tasks.Reopening`), names its completer.
    * `after_review` runs after the completion, when the claim may be gone, so it
      names the agent that completed the task, `completed_by_agent`, for
      `completed_by_id`, and else the claim's.
    * `after_goal` runs on a goal, which no agent claims or completes. It names
      the agent that sent the report (`opts[:agent]`) or, when the report names
      none, the one that finished the goal's last task
      (`Kanban.Agents.FailedGoals.last_finisher/1`). With neither, as when a person
      finished that task, it names nobody. The name stays with the attempt, so one
      stored earlier keeps its own when the goal gets more work.

  The name is for display and decides no access.

  Recording is best effort: an error is logged and returned, never raised,
  so it cannot fail the request that carried the payload. Each stored row
  emits `[:kanban, :api, :hook_outcome_recorded]` with source
  `:result_payload` (`Kanban.AgentActivity.ReportTelemetry`) and, once
  committed, is broadcast to the live agent pages
  (`Kanban.Tasks.Broadcaster.broadcast_agent_activity/1`) and, when it failed,
  notifies the agent's followers
  (`Kanban.Notifications.Events.agent_hook_failed/2`). A failed `after_goal`
  notifies nobody from here: `Kanban.Notifications.Events.after_goal_failed/2`,
  called when the report is stored on the goal, tells the followers of the agent
  that finished the goal.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.AgentActivity.ClaimLimits
  alias Kanban.AgentActivity.Redactor
  alias Kanban.AgentActivity.ReportTelemetry
  alias Kanban.AgentActivity.Steps.Rounds
  alias Kanban.Agents.FailedGoals
  alias Kanban.Columns.Column
  alias Kanban.Notifications.Events
  alias Kanban.Repo
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim
  alias Kanban.Telemetry.AfterCommit

  require Logger

  @source "result_payload"
  @outcome_states ["finished", "failed"]
  @task_hooks ActivityEvent.hook_steps()
  @claim_hooks @task_hooks -- ["after_review"]
  @goal_hook "after_goal"
  @attempt_index "(task_id, step, attempt) WHERE source = 'result_payload' AND attempt IS NOT NULL"

  @type result :: {:ok, :recorded | :skipped} | {:error, term()}

  @doc """
  Stores `hook`'s outcome from `payload` on `task`.

  `hook` is a task hook (`before_doing`, `after_doing`, `before_review` or
  `after_review`) or `after_goal`, in which case `task` is the goal as
  updated with the reported attempt. Returns `{:ok, :recorded}`,
  `{:ok, :skipped}` (no integer `exit_code`, a live outcome already stored,
  the task claimed again since, a claim at its event limit, or an attempt already
  recorded) or `{:error, reason}`, which is logged.

  `opts[:now]` is the time stored as `occurred_at` (default
  `DateTime.utc_now/0`). `opts[:agent]`, read for `after_goal` only, is the name
  and the user id of the agent that sent the report, or nil when it named none.
  """
  @spec record(Task.t(), String.t(), term(), keyword()) :: result()
  def record(%Task{} = task, hook, payload, opts \\ [])
      when hook in @task_hooks or hook == @goal_hook do
    case outcome(payload) do
      nil ->
        {:ok, :skipped}

      {outcome, kinds} ->
        # Audited even when the outcome is then skipped: the secret was
        # still received.
        Redactor.audit(task.id, kinds)
        store_safely(task, hook, outcome, opts)
    end
  end

  defp store_safely(task, hook, outcome, opts) do
    safely(task, hook, fn ->
      AfterCommit.after_commit(fn -> store(task, hook, outcome, opts) end)
    end)
  end

  @doc """
  Removes `task_id`'s payload outcomes made redundant by the live `rows`
  just stored: for each hook with a finished or failed live row, the
  payload outcomes of that hook stored during the current round. Run it in
  the transaction that stored the rows. Returns the number removed.
  """
  @spec supersede(integer(), [map()]) :: non_neg_integer()
  def supersede(task_id, rows) when is_integer(task_id) and is_list(rows) do
    case live_outcome_hooks(rows) do
      [] ->
        0

      hooks ->
        ids = for %{source: @source, id: id} <- round_outcomes(task_id, hooks), do: id
        {count, _} = from(e in ActivityEvent, where: e.id in ^ids) |> Repo.delete_all()
        count
    end
  end

  defp live_outcome_hooks(rows) do
    for %{step: step, state: state} <- rows,
        step in @task_hooks and state in @outcome_states,
        uniq: true,
        do: step
  end

  # The outcome fields a payload may give, with the failed_command already
  # redacted, and the kinds redacted; nil when it has no integer exit_code.
  # Nothing else is read from it.
  defp outcome(%{"exit_code" => exit_code} = payload) when is_integer(exit_code) do
    failed? = exit_code != 0
    {command, kinds} = payload |> failed_command(failed?) |> Redactor.redact()

    outcome = %{
      state: if(failed?, do: "failed", else: "finished"),
      duration_ms: duration(payload["duration_ms"]),
      reason_code: if(failed? and payload["timed_out"] == true, do: "timed_out"),
      failed_command: command
    }

    {outcome, kinds}
  end

  defp outcome(_payload), do: nil

  defp duration(ms) when is_integer(ms) and ms >= 0, do: ms
  defp duration(_ms), do: nil

  # Only a failed hook names a failed command.
  defp failed_command(%{"failed_command" => command}, true) when is_binary(command),
    do: command

  defp failed_command(_payload, _failed?), do: nil

  defp safely(task, hook, fun) do
    case fun.() do
      {:error, reason} = error ->
        log_failure(task, hook, reason)
        error

      ok ->
        ok
    end
  rescue
    exception ->
      log_failure(task, hook, exception.__struct__)
      {:error, exception.__struct__}
  end

  defp log_failure(task, hook, reason) do
    Logger.warning(
      "hook outcome from result payload not recorded: hook=#{hook} reason=" <> inspect(reason),
      task_id: task.id
    )
  end

  defp store(task, @goal_hook, outcome, opts) do
    attempt = length(task.after_goal_attempts || [])

    task
    |> changeset(@goal_hook, Map.put(outcome, :attempt, max(attempt, 1)), opts)
    |> insert(task,
      on_conflict: :nothing,
      conflict_target: {:unsafe_fragment, @attempt_index}
    )
  end

  defp store(task, hook, outcome, opts) do
    Repo.transact(fn ->
      lock_task(task.id)

      if claimed_since?(task) or live_outcome?(task.id, hook) or full?(task),
        do: {:ok, :skipped},
        else: task |> changeset(hook, outcome, opts) |> insert(task, [])
    end)
  end

  defp insert(changeset, task, insert_opts) do
    case Repo.insert(changeset, insert_opts) do
      {:ok, %ActivityEvent{id: nil}} -> {:ok, :skipped}
      {:ok, event} -> recorded(event, task)
      {:error, changeset} -> {:error, changeset.errors}
    end
  end

  # The broadcast and the notification wait for the commit (`record/4` holds
  # them), so nobody hears of an outcome that was rolled back.
  defp recorded(event, task) do
    ReportTelemetry.emit_result_outcome(event)

    AfterCommit.defer(fn ->
      event |> ActivityPayload.build(task) |> Broadcaster.broadcast_agent_activity()
      notify_failure(event, task)
    end)

    {:ok, :recorded}
  end

  defp notify_failure(%ActivityEvent{state: "failed"} = event, task),
    do: Events.agent_hook_failed(task, event)

  defp notify_failure(_event, _task), do: :ok

  defp changeset(task, hook, outcome, opts) do
    {agent_name, owner_id} = agent(task, hook, opts)

    %ActivityEvent{task_id: task.id, board_id: board_id(task), owner_id: owner_id}
    |> ActivityEvent.changeset(%{
      agent_name: agent_name,
      step: hook,
      state: outcome.state,
      reason_code: outcome.reason_code,
      duration_ms: outcome.duration_ms,
      attempt: Map.get(outcome, :attempt),
      failed_command: outcome.failed_command,
      source: @source,
      occurred_at: Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)
    })
  end

  # The name and owner of the agent that ran `hook`: see "Who an outcome names".
  defp agent(goal, @goal_hook, opts),
    do: opts[:agent] || FailedGoals.last_finisher(goal.id) || {nil, goal.assigned_to_id}

  defp agent(task, hook, _opts) do
    named =
      if hook in @claim_hooks,
        do: claimer(task) || completer(task),
        else: completer(task) || claimer(task)

    named || {nil, task.assigned_to_id}
  end

  defp claimer(%Task{claimed_by_agent: nil}), do: nil
  defp claimer(%Task{} = task), do: {task.claimed_by_agent, task.assigned_to_id}

  defp completer(%Task{completed_by_agent: nil}), do: nil

  defp completer(%Task{} = task),
    do: {task.completed_by_agent, task.completed_by_id || task.assigned_to_id}

  defp board_id(%Task{column: %Column{board_id: board_id}}), do: board_id

  defp board_id(%Task{column_id: column_id}),
    do: from(c in Column, where: c.id == ^column_id, select: c.board_id) |> Repo.one()

  defp lock_task(task_id),
    do: from(t in Task, where: t.id == ^task_id, select: t.id, lock: "FOR UPDATE") |> Repo.one()

  # The payload came with a claim that is over: the task was released and
  # claimed again since it was read. Events belong to a claim by their time, so
  # this outcome would be shown as the new claim's.
  defp claimed_since?(task), do: TaskClaim.id_of(task) != TaskClaim.latest_id(task.id)

  # The claim already has as many events as it may store.
  defp full?(task), do: task |> TaskClaim.id_of() |> ClaimLimits.full?()

  defp live_outcome?(task_id, hook) do
    task_id
    |> round_outcomes([hook])
    |> Enum.any?(&(&1.source == "live" and &1.state in @outcome_states))
  end

  # The events stored so far of each of `hooks`, in the round an outcome of that
  # hook stored now belongs to. Their time is when they were stored, as the agent's
  # clock can be wrong. A task that was never claimed has one round.
  defp round_outcomes(task_id, hooks) do
    claimed_at = TaskClaim.latest_claims([task_id])[task_id]

    returned_at =
      from(t in Task, where: t.id == ^task_id, select: t.returned_to_doing_at) |> Repo.one()

    events =
      from(e in ActivityEvent,
        where: e.task_id == ^task_id,
        where: e.inserted_at >= ^(claimed_at || ~U[1970-01-01 00:00:00.000000Z]),
        select: %{
          id: e.id,
          step: e.step,
          state: e.state,
          source: e.source,
          occurred_at: e.inserted_at
        }
      )
      |> Repo.all()

    now = DateTime.utc_now()

    for hook <- hooks,
        event <- Rounds.beside(events, %{step: hook, occurred_at: now}, claimed_at, returned_at),
        event.step == hook,
        do: event
  end
end
