defmodule Kanban.AgentActivity do
  @moduledoc """
  Activity reports from the agent that holds a task's claim
  (`POST /api/tasks/:id/activity`).

  A report carries heartbeats and workflow step events. Any accepted report
  is proof that the claim holder is still working, so the apps stop showing a
  working agent as Stuck: it moves the task's `last_signal_at` to the
  server's receive time and its `claim_expires_at` to the claim duration
  (`Kanban.Tasks.AgentWorkflow.claim_duration_seconds/0`, 60 minutes) after
  that time, in one write, so a claim expires only after that long without a
  signal, or four hours after the agent started to wait for its user.

  Each step event (`Kanban.AgentActivity.Report`) is stored as a
  `Kanban.AgentActivity.ActivityEvent` row with source `live`, in the same
  transaction as that write, so a report the claim-holder check refuses
  stores nothing. A heartbeat is never stored. The rows are built by
  `Kanban.AgentActivity.EventRows`: a step event's `at` is kept as
  `occurred_at` when it is within five minutes of the receive time,
  otherwise the receive time is stored and `clock_skew` is true. A hook step
  event is a hook outcome and also stores its `attempt` and, when it failed,
  its `failed_command`, and removes any outcome of that hook stored from a
  `*_result` payload in the same round of work (`record_result_outcome/4`),
  so a hook has one outcome a round. Every `reason` and `failed_command` passes through
  `Kanban.AgentActivity.Redactor` before it is stored or broadcast, and a
  redaction raises the Redactor's audit event (task id and kinds only).

  A `user_wait` event starts or ends the agent's wait for its user
  (`Kanban.AgentActivity.UserWait`). It stores no row: the same write sets or
  clears the task's `user_wait_kind` and `user_wait_started_at`, and a report
  without one never touches them. While the wait is on the claim ends four hours
  after its start (`Kanban.Tasks.AgentWorkflow.waiting_claim_seconds/0`),
  whatever else is reported; its end brings that back to 60 minutes. A new wait
  also schedules, in that transaction, the job that tells the agent's followers
  two minutes later if it is still on (`Kanban.Notifications.AgentWaitingWorker`).

  Nothing else is written: no `updated_at` bump, no task history and no board
  broadcast. After the commit each stored event, live or from a `*_result`
  payload, is sent once on `agents:<board_id>` as `{:agent_activity, payload}`
  (`Kanban.AgentActivity.ActivityPayload`), which the live agent pages apply
  without a read. A report that stored a step also sends one `{:agent_event, _}`
  of kind `:step` there (`Kanban.Tasks.Broadcaster.broadcast_agent_event/3`),
  which refreshes the apps' roster. A report that changed the wait sends one of
  kind `:user_wait`, on which open agent pages read again. A heartbeat-only
  report sends none of them, except when it is the first signal of its claim or ends
  a Quiet or a Silent (`Kanban.AgentActivity.Liveness.gone_quiet?/3`): it then sends
  one of kind `:heard`, for the apps, which hear of no other heartbeat.
  Each stored hook outcome that failed or timed out then notifies the agent's
  followers (`Kanban.Notifications.Events.agent_hook_failed/2`), which logs a
  failure of its own and never changes the answer.

  One claim stores at most 2,000 events, and a follower gets at most 5 alerts for
  one hook of it (`Kanban.AgentActivity.ClaimLimits`). A report past the limit is
  accepted and keeps the claim alive, but what does not fit is not stored, sent
  to a page or alerted.

  ## Who may report

  Only the claim holder, decided without the agent name:

    * the token's user has write access (`:owner` or `:modify`) to the task's
      board, else `{:error, :not_authorized_write}`;
    * the report names the task's latest claim (`Kanban.Tasks.TaskClaim`) as
      `claim_id`. A missing id, the id of an earlier claim or of another
      task's claim is `{:error, :not_claim_holder}`;
    * that claim is still held: the task is claimed, in Doing or Review and
      not completed, else `{:error, :claim_released}`;
    * it is held by the token's user, else `{:error, :not_claim_holder}`;
    * and it has not expired: a report received after the claim's
      `claim_expires_at` second is `{:error, :claim_expired}` and extends
      nothing. A report in that same second is still accepted, as the claim
      query (`claim_expires_at < now`) does not yet treat the task as free,
      unless the database clock has passed that second by the time it is
      written: then it too is `{:error, :claim_expired}`.

  The checks run in that order, so once another agent has claimed the task
  the earlier `claim_id` is `:not_claim_holder`, never `:claim_expired`. Only
  this endpoint answers `:claim_expired`.

  A field error in the body is `{:error, {:invalid_event, errors}}`
  (`Kanban.AgentActivity.Report`).
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.AgentActivity.ClaimLimits
  alias Kanban.AgentActivity.EventRows
  alias Kanban.AgentActivity.FailedHook
  alias Kanban.AgentActivity.HeldClaim
  alias Kanban.AgentActivity.LatestEvents
  alias Kanban.AgentActivity.Liveness
  alias Kanban.AgentActivity.Redactor
  alias Kanban.AgentActivity.Report
  alias Kanban.AgentActivity.ReportTelemetry
  alias Kanban.AgentActivity.ResultOutcomes
  alias Kanban.AgentActivity.SilentTasks
  alias Kanban.AgentActivity.UserWait
  alias Kanban.Agents
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Columns.Column
  alias Kanban.Notifications.AgentWaitingWorker
  alias Kanban.Notifications.Events
  alias Kanban.Queries.BoardScope
  alias Kanban.Repo
  alias Kanban.Tasks.AgentWorkflow
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.ClaimHolder
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim

  @write_access [:owner, :modify]
  # The columns of a held-claim row that describe the claim, not its event.
  @claim_keys [:task_id, :needs_review, :claim_at, :returned_at, :task]

  @type error ::
          :not_authorized_write
          | :not_claim_holder
          | :claim_released
          | :claim_expired
          | {:invalid_event, Report.errors()}

  @doc """
  Records the activity report `params` from `scope`'s user on `task`, whose
  `:column` must be loaded.

  Returns `{:ok, %{accepted: n, directive: nil}}`, where `n` is the number of
  events accepted (heartbeats included), or `{:error, reason}` with a reason
  listed in the moduledoc.

  An accepted report emits `[:kanban, :api, :agent_activity_recorded]` once
  per distinct step and state it carries, with counts that add up to `n`,
  and `[:kanban, :api, :hook_outcome_recorded]` for each finished or failed
  hook step event (`Kanban.AgentActivity.ReportTelemetry`).

  `opts[:now]` is the receive time (default `DateTime.utc_now/0`); the expiry
  check, the write and the clock-skew rule all use it.
  """
  @spec record_events(Scope.t(), Task.t(), map(), keyword()) ::
          {:ok, %{accepted: pos_integer(), directive: nil}} | {:error, error()}
  def record_events(%Scope{user: user}, %Task{column: %Column{}} = task, params, opts \\ [])
      when is_map(params) do
    with :ok <- authorize(task, user),
         {:ok, report} <- Report.validate(params),
         {:ok, stored} <- signal(task, user, report, opts) do
      accepted(task, report, stored)
    end
  end

  # The claim-holder check, then the write that repeats it. A report with
  # step events or a wait writes them in the same transaction, so a write the
  # guard refuses rolls them back; a heartbeat-only report needs no transaction.
  # The rows are redacted before the transaction, and a redaction is audited
  # even if the write is then refused: the secret was still received.
  defp signal(task, user, report, opts), do: signal_at(task, user, report, receive_time(opts))

  defp signal_at(task, user, %{claim_id: claim_id} = report, now) do
    with :ok <- ClaimHolder.check(task, user, claim_id, now) do
      {rows, kinds} = EventRows.build(task, user, report, now)
      Redactor.audit(task.id, kinds)

      with {:ok, stored} <- write(task, user, report, now, rows),
           do: {:ok, Map.put(stored, :heard?, heard?(task, now))}
    end
  end

  defp write(task, user, report, now, rows) do
    if Enum.all?(report.events, &(&1.step == "heartbeat")),
      do: touch_only(task, user, report.claim_id, now),
      else: store(task, user, report, now, rows)
  end

  defp touch_only(task, user, claim_id, now) do
    with {:ok, signal} <- touch(task, user, claim_id, now, []),
         do: {:ok, %{events: [], signal: signal, wait_changed?: false}}
  end

  defp store(task, user, report, now, rows) do
    Repo.transact(fn ->
      {wait_fields, wait_changed?} = UserWait.advance(task.id, report.events, now)

      with {:ok, signal} <- touch(task, user, report.claim_id, now, wait_fields) do
        if wait_changed?, do: schedule_notice(task.id, wait_fields[:user_wait_started_at])
        # Counted here, under the row lock `touch/5` took.
        rows = ClaimLimits.fitting(rows, report.claim_id)
        {_count, events} = Repo.insert_all(ActivityEvent, rows, returning: true)
        ResultOutcomes.supersede(task.id, rows)
        {:ok, %{events: events, signal: signal, wait_changed?: wait_changed?}}
      end
    end)
  end

  # The job is unique by the wait's start, so a wait that only took a new kind
  # keeps the job it has.
  defp schedule_notice(_task_id, nil), do: :ok

  defp schedule_notice(task_id, started_at),
    do: {:ok, _job} = AgentWaitingWorker.schedule(task_id, started_at)

  defp accepted(task, report, stored) do
    broadcast(task, stored)
    broadcast_wait(task, stored)
    broadcast_heard(task, stored)
    ReportTelemetry.emit(report.events)
    notify_failures(task, stored.events)
    {:ok, %{accepted: report.count, directive: nil}}
  end

  # A timed out hook is stored as failed too. Events sends nothing for a
  # failed step that is not a hook.
  defp notify_failures(task, events) do
    for %{state: "failed"} = event <- events, do: Events.agent_hook_failed(task, event)
    :ok
  end

  # Runs after the commit, so a page never hears of an event it cannot read.
  defp broadcast(_task, %{events: []}), do: :ok

  defp broadcast(task, %{events: events, signal: signal}) do
    Broadcaster.broadcast_agent_event(task, :task_step_recorded, task.column.board_id)

    for event <- events do
      signal = Map.put(signal, :last_signal_at, event.inserted_at)
      event |> ActivityPayload.build(task, signal) |> Broadcaster.broadcast_agent_activity()
    end

    :ok
  end

  defp broadcast_wait(_task, %{wait_changed?: false}), do: :ok

  defp broadcast_wait(task, _stored),
    do: Broadcaster.broadcast_agent_event(task, :user_wait_changed, task.column.board_id)

  # `task` is as it was read before the report. A signal in the claim's own second is
  # not one yet (`Liveness.heartbeat?/1`), so the next one is still the first.
  defp heard?(task, now),
    do:
      not Liveness.heartbeat?(task) or
        Liveness.gone_quiet?(task, Agents.signal_thresholds(), now)

  # A step or a changed wait has sent its own event already.
  defp broadcast_heard(task, %{events: [], wait_changed?: false, heard?: true}),
    do: Broadcaster.broadcast_agent_event(task, :agent_heard, task.column.board_id)

  defp broadcast_heard(_task, _stored), do: :ok

  @doc """
  Stores `hook`'s outcome from the `*_result` `payload` sent with a claim,
  complete, mark_reviewed or after_goal request, as one event with source
  `result_payload`, taking only its exit status, duration and a redacted
  `failed_command`, never its output. Skipped when a live outcome for that
  hook was stored in the same round of work. Best effort: an error is logged
  and returned, never raised. See `Kanban.AgentActivity.ResultOutcomes`.
  """
  @spec record_result_outcome(Task.t(), String.t(), term(), keyword()) ::
          ResultOutcomes.result()
  defdelegate record_result_outcome(task, hook, payload, opts \\ []),
    to: ResultOutcomes,
    as: :record

  @doc """
  The tasks whose agent is Silent at `now` and went Silent within the last
  `lookback_seconds`, on any board: a system read for
  `Kanban.Notifications.AgentSilentWorker`, with no scope. A task in Review
  and one whose claim never sent a heartbeat are never listed. See
  `Kanban.AgentActivity.SilentTasks`.
  """
  @spec list_newly_silent_tasks(DateTime.t(), pos_integer()) :: [Task.t()]
  defdelegate list_newly_silent_tasks(now, lookback_seconds), to: SilentTasks, as: :list

  @doc """
  Whether the task `task_id` is at `now` still in the silence counted from
  `since`: a system read for `Kanban.Push.FollowCheck`, with no scope. See
  `Kanban.AgentActivity.SilentTasks.still?/3`.
  """
  @spec silent_since?(integer() | nil, DateTime.t(), DateTime.t()) :: boolean()
  defdelegate silent_since?(task_id, since, now), to: SilentTasks, as: :still?

  @doc """
  Whether a failed `attempt` of `hook` is still the latest hook outcome of the
  claim `claim_id` of the task `task_id`: a system read for
  `Kanban.Push.FollowCheck`, with no scope. See
  `Kanban.AgentActivity.FailedHook`.
  """
  @spec hook_failed?(integer() | nil, integer(), String.t(), pos_integer()) :: boolean()
  defdelegate hook_failed?(task_id, claim_id, hook, attempt), to: FailedHook, as: :latest?

  @doc """
  The current claim of each of `tasks` that is held and on a board `scope`'s
  user can read, with its events so far, as `%{task_id =>
  Kanban.AgentActivity.HeldClaim.t()}`. Only each task's `:id` is read, so a
  `%Task{}` and a roster projection both work; whether a task is held
  (claimed, assigned, not completed, in Doing or Review) and readable is
  decided from the database.

  Only the current claim's events count: those at or after the latest
  claim's time (`Kanban.Tasks.TaskClaim`), so a reclaimed task does not show
  the earlier claim's step or failure. The claim carries when the task last went
  back from Review to Doing (`returned_at`), which starts a new round of the same
  claim. `Kanban.AgentActivity.HeldClaim`
  derives the step and the hook outcome. One query however many tasks and
  boards, and none for an empty list or a scope with no user. The
  `failed_command` returned is the stored, already redacted text; no reason
  text leaves the query.
  """
  @spec held_claims(Scope.t(), [%{required(:id) => integer(), optional(atom()) => any()}]) ::
          %{integer() => HeldClaim.t()}
  def held_claims(%Scope{user: nil}, tasks) when is_list(tasks), do: %{}

  def held_claims(%Scope{} = scope, tasks) when is_list(tasks) do
    case tasks |> Enum.map(& &1.id) |> Enum.uniq() do
      [] -> %{}
      ids -> read_held_claims(ids, scope)
    end
  end

  defp read_held_claims(ids, scope) do
    ids
    |> held_claim_events()
    |> BoardScope.apply_board_scope(scope)
    |> Repo.all()
    |> Enum.group_by(& &1.task_id)
    |> Map.new(fn {task_id, rows} -> {task_id, held_claim(rows)} end)
  end

  defp held_claim([row | _] = rows) do
    events = rows |> Enum.reject(&is_nil(&1.id)) |> Enum.map(&Map.drop(&1, @claim_keys))
    row |> Map.take([:claim_at, :needs_review, :returned_at, :task]) |> Map.put(:events, events)
  end

  # One row per held task and current-claim event (a single row with a nil
  # event id for a task with none), oldest first. The event join compares each
  # task's own claim time, so another task's earlier claim never widens it. An
  # agent whose clock is ahead can date an event after the next claim, so the
  # server's own time of receipt has to be in the claim too.
  # `task` is what `Kanban.Agents.LivePanel.Tracker` reads of it; its
  # `workflow_steps` are only on the task's first row, the one `held_claim/1` takes.
  defp held_claim_events(ids) do
    from(t in Task,
      join: c in assoc(t, :column),
      as: :column,
      left_join: lc in subquery(latest_claims(ids)),
      on: lc.task_id == t.id,
      left_join: e in ActivityEvent,
      on:
        e.task_id == t.id and e.occurred_at >= coalesce(lc.claimed_at, t.claimed_at) and
          e.inserted_at >= coalesce(lc.claimed_at, t.claimed_at),
      where: t.id in ^ids and not is_nil(t.assigned_to_id) and not is_nil(t.claimed_at),
      where: t.status != :completed,
      where: ^Columns.name_matches(:column, ClaimHolder.claimed_columns()),
      order_by: [t.id, e.occurred_at, e.id],
      windows: [rows: [partition_by: t.id, order_by: [e.occurred_at, e.id]]],
      select: %{
        task_id: t.id,
        task: %{
          status: t.status,
          column: %{name: c.name},
          needs_review: t.needs_review,
          review_requested_at: t.review_requested_at,
          reviewed_at: t.reviewed_at,
          completed_at: t.completed_at,
          returned_to_doing_at: t.returned_to_doing_at,
          workflow_steps:
            fragment("CASE WHEN ? = 1 THEN ? END", over(row_number(), :rows), t.workflow_steps)
        },
        needs_review: t.needs_review,
        claim_at: type(coalesce(lc.claimed_at, t.claimed_at), :utc_datetime_usec),
        returned_at: t.returned_to_doing_at,
        id: e.id,
        source: e.source,
        step: e.step,
        state: e.state,
        occurred_at: e.occurred_at,
        attempt: e.attempt,
        duration_ms: e.duration_ms,
        failed_command: e.failed_command,
        reason_code: e.reason_code
      }
    )
  end

  # Each task's latest claim time.
  defp latest_claims(ids) do
    from(c in TaskClaim,
      where: c.task_id in ^ids,
      group_by: c.task_id,
      select: %{task_id: c.task_id, claimed_at: max(c.claimed_at)}
    )
  end

  @doc """
  Every stored event of `task` (with `:column` loaded), oldest first, or `[]`
  when `scope`'s user cannot read its board. For the apps' own views only:
  no API endpoint returns events to an agent.
  """
  @spec list_for_task(Scope.t(), Task.t()) :: [ActivityEvent.t()]
  def list_for_task(%Scope{user: user}, %Task{column: %Column{}} = task) do
    if readable?(task, user) do
      from(e in ActivityEvent, where: e.task_id == ^task.id, order_by: [e.occurred_at, e.id])
      |> Repo.all()
    else
      []
    end
  end

  @doc """
  The stored events of each task in `task_ids`, as `%{task_id => events}` with
  each list oldest first: `list_for_task/2` for several tasks in one query,
  with the same rule that only a board `scope`'s user can read counts. A task
  with no event has no key. No query runs for an empty list or a scope with
  no user. For the apps' own views only, as `list_for_task/2` is.
  """
  @spec list_for_tasks(Scope.t(), [integer()]) :: %{integer() => [ActivityEvent.t()]}
  def list_for_tasks(_scope, []), do: %{}
  def list_for_tasks(%Scope{user: nil}, task_ids) when is_list(task_ids), do: %{}

  def list_for_tasks(%Scope{} = scope, task_ids) when is_list(task_ids) do
    from(e in ActivityEvent,
      join: t in Task,
      on: t.id == e.task_id,
      join: c in assoc(t, :column),
      as: :column,
      where: e.task_id in ^task_ids,
      order_by: [e.task_id, e.occurred_at, e.id]
    )
    |> BoardScope.apply_board_scope(scope)
    |> Repo.all()
    |> Enum.group_by(& &1.task_id)
  end

  @doc """
  The newest step and hook events of the tasks and goals on boards `scope`'s
  user can read, newest first (then highest id), each with its task's
  identifier and title; an `after_goal` outcome's are the goal's. One query
  however many boards, and none for a scope with no user.

  `opts[:board_id]` narrows it to one board, by the task's current board.
  `opts[:limit]` (default and most `Kanban.Agents.LatestActivity.read_limit/0`) is applied in the database.

  A skipped step and the `claim` and `complete` steps are left out: the list
  this feeds, `Kanban.Agents.latest_activity/3`, takes claims and completions
  from the tasks. No reason text leaves the query. For the apps' own views
  only, as `list_for_task/2` is. See `Kanban.AgentActivity.LatestEvents`.
  """
  @spec list_latest(Scope.t(), keyword()) :: [LatestEvents.row()]
  defdelegate list_latest(scope, opts \\ []), to: LatestEvents, as: :list

  defp readable?(%Task{column: %Column{board_id: board_id}}, user),
    do: Boards.get_user_access(board_id, user.id) != nil

  defp receive_time(opts), do: Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)

  defp authorize(%Task{column: %Column{board_id: board_id}}, user) do
    if Boards.get_user_access(board_id, user.id) in @write_access,
      do: :ok,
      else: {:error, :not_authorized_write}
  end

  # The write repeats the holder and expiry checks in SQL, so a claim that
  # ends, changes hands or expires between the check and the write updates no
  # row. It extends the claim in the same statement that records the signal.
  # `update_all` sets neither `updated_at` nor anything a broadcast listens
  # to, and GREATEST keeps racing heartbeats from moving `last_signal_at` or
  # `claim_expires_at` backwards. Only a wait that ends brings the claim's end
  # back.
  #
  # Two guards cover what the latest-claim subquery cannot see: it reads the
  # statement's snapshot, so a claim committed while this write waits on the
  # row lock is missed, but its new `claimed_at` is not. And the expiry is
  # checked again against the database clock at the write, so a heartbeat
  # received inside the expiry second but written after it, once the expiry
  # sweep may already have reported the claim, extends nothing.
  #
  # `wait_fields` are `UserWait.advance/3`'s: none unless the report starts or
  # ends a wait. Returns the wait and the claim's end the task has after the
  # write.
  defp touch(%Task{} = task, user, claim_id, now, wait_fields) do
    now_second = DateTime.truncate(now, :second)

    query =
      from(t in Task,
        where: t.id == ^task.id and t.assigned_to_id == ^user.id,
        where: t.claimed_at == ^task.claimed_at and t.status != :completed,
        where:
          is_nil(t.claim_expires_at) or
            (t.claim_expires_at >= ^now_second and
               fragment(
                 "? >= date_trunc('second', clock_timestamp() AT TIME ZONE 'UTC')",
                 t.claim_expires_at
               )),
        where:
          fragment(
            "(SELECT max(c.id) FROM task_claims AS c WHERE c.task_id = ?) = ?",
            t.id,
            ^claim_id
          ),
        update: [
          set: [last_signal_at: fragment("GREATEST(?, ?)", t.last_signal_at, ^now)]
        ],
        update: [set: ^wait_fields],
        select: map(t, [:claim_expires_at, :user_wait_kind, :user_wait_started_at])
      )

    case query |> extend_claim(wait_fields, now) |> Repo.update_all([]) do
      {1, [row]} ->
        {:ok, %{claim_expires_at: row.claim_expires_at, user_wait: UserWait.stored(row)}}

      {0, _} ->
        recheck(task, user, claim_id, now)
    end
  end

  # A report that starts, repeats or ends a wait brings the claim's end with it.
  # For any other the row decides, as it is when the write gets its lock:
  # `UserWait.claim_end/2`, in SQL.
  defp extend_claim(query, wait_fields, now) do
    if Keyword.has_key?(wait_fields, :claim_expires_at),
      do: query,
      else: extend_claim(query, now)
  end

  defp extend_claim(query, now) do
    from(t in query,
      update: [
        set: [
          claim_expires_at:
            fragment(
              "CASE WHEN ? IS NULL THEN GREATEST(?, ?) ELSE date_trunc('second', ?) + ? * interval '1 second' END",
              t.user_wait_kind,
              t.claim_expires_at,
              type(^UserWait.claim_end(nil, now), :utc_datetime),
              t.user_wait_started_at,
              ^AgentWorkflow.waiting_claim_seconds()
            )
        ]
      ]
    )
  end

  # The claim changed between the check and the write: answer with what the
  # task is now, and never accept a report the write refused. The expiry is
  # judged at the later of the receive time and now, as the write judged it.
  defp recheck(%Task{id: id}, user, claim_id, now) do
    query = from(t in Task, where: t.id == ^id, preload: :column)
    now = Enum.max([now, DateTime.utc_now()], DateTime)

    with %Task{} = task <- Repo.one(query),
         :ok <- ClaimHolder.check(task, user, claim_id, now) do
      {:error, :claim_released}
    else
      nil -> {:error, :claim_released}
      error -> error
    end
  end
end
