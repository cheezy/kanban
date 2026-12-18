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
  signal.

  Each step event (`Kanban.AgentActivity.Report`) is stored as a
  `Kanban.AgentActivity.ActivityEvent` row with source `live`, in the same
  transaction as that write, so a report the claim-holder check refuses
  stores nothing. A heartbeat is never stored. A step event's `at` is kept as
  `occurred_at` when it is within five minutes of the receive time;
  otherwise the receive time is stored and `clock_skew` is true. Only
  `reason_code` is stored, never the `reason` text. Nothing else is written:
  no `updated_at` bump, no task history and no board broadcast. A report that
  stored a step sends one refresh on `agents:<board_id>`
  (`Kanban.Tasks.Broadcaster.broadcast_agent_event/3`) after the commit, so
  open `/agents` pages re-render; a heartbeat-only report sends none.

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
  alias Kanban.AgentActivity.Report
  alias Kanban.AgentActivity.Steps
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Columns.Column
  alias Kanban.Queries.BoardScope
  alias Kanban.Repo
  alias Kanban.Tasks.AgentWorkflow
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim

  @write_access [:owner, :modify]
  @claimed_columns ["doing", "review"]
  @max_clock_skew_us 5 * 60 * 1_000_000

  @step_tags %{
    "heartbeat" => :heartbeat,
    "claim" => :claim,
    "explorer" => :explorer,
    "planner" => :planner,
    "implementation" => :implementation,
    "reviewer" => :reviewer,
    "complete" => :complete,
    "review_gate" => :review_gate
  }
  @state_tags %{
    nil => :none,
    "started" => :started,
    "finished" => :finished,
    "failed" => :failed,
    "skipped" => :skipped
  }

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
  per distinct step and state it carries, in the order each first appears,
  with `count` the number of its events of that step and state, so the counts
  add up to `n`. A heartbeat is step `:heartbeat` and state `:none`.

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

  @doc """
  The current step of each of `tasks` that is held and on a board `scope`'s
  user can read, as `%{task_id => %{step: name | nil, step_started_at:
  DateTime.t() | nil}}`. Only each task's `:id` is read, so a `%Task{}` and a
  roster projection both work; whether a task is held (claimed, assigned, not
  completed, in Doing or Review) and readable is decided from the database.

  Only the current claim's events count: those at or after the latest
  claim's time (`Kanban.Tasks.TaskClaim`), so a reclaimed task does not show
  the earlier claim's step. The step is derived by
  `Kanban.AgentActivity.Steps.current/3`; a held task with no running step
  maps to a nil step. One query however many tasks and boards, and none for
  an empty list or a scope with no user. No reason text leaves the query.
  """
  @spec current_state(Scope.t(), [%{required(:id) => integer(), optional(atom()) => any()}]) ::
          %{integer() => %{step: String.t() | nil, step_started_at: DateTime.t() | nil}}
  def current_state(%Scope{user: nil}, tasks) when is_list(tasks), do: %{}

  def current_state(%Scope{} = scope, tasks) when is_list(tasks) do
    case tasks |> Enum.map(& &1.id) |> Enum.uniq() do
      [] -> %{}
      ids -> held_states(ids, scope)
    end
  end

  defp held_states(ids, scope) do
    ids
    |> held_claim_events()
    |> BoardScope.apply_board_scope(scope)
    |> Repo.all()
    |> Enum.group_by(& &1.task_id)
    |> Map.new(fn {task_id, rows} -> {task_id, task_step(rows)} end)
  end

  # One row per held task and current-claim event (a single row with a nil
  # step for a task with none), oldest first. The event join compares each
  # task's own claim time, so another task's earlier claim never widens it.
  defp held_claim_events(ids) do
    latest =
      from(c in TaskClaim,
        where: c.task_id in ^ids,
        group_by: c.task_id,
        select: %{task_id: c.task_id, claimed_at: max(c.claimed_at)}
      )

    from(t in Task,
      join: c in assoc(t, :column),
      as: :column,
      left_join: lc in subquery(latest),
      on: lc.task_id == t.id,
      left_join: e in ActivityEvent,
      on: e.task_id == t.id and e.occurred_at >= coalesce(lc.claimed_at, t.claimed_at),
      where: t.id in ^ids and not is_nil(t.assigned_to_id) and not is_nil(t.claimed_at),
      where: t.status != :completed,
      where: ^Columns.name_matches(:column, @claimed_columns),
      order_by: [t.id, e.occurred_at, e.id],
      select: %{
        task_id: t.id,
        needs_review: t.needs_review,
        claim_at: type(coalesce(lc.claimed_at, t.claimed_at), :utc_datetime_usec),
        step: e.step,
        state: e.state,
        occurred_at: e.occurred_at,
        attempt: e.attempt,
        duration_ms: e.duration_ms
      }
    )
  end

  # The task's current step from its own claim's events only.
  defp task_step([%{claim_at: claim_at, needs_review: needs_review} | _] = rows) do
    rows
    |> Enum.reject(&is_nil(&1.step))
    |> Steps.current(claim_at, needs_review: needs_review == true)
    |> step_state()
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

  defp step_state(nil), do: %{step: nil, step_started_at: nil}
  defp step_state({step, started_at}), do: %{step: step, step_started_at: started_at}

  defp readable?(%Task{column: %Column{board_id: board_id}}, user),
    do: Boards.get_user_access(board_id, user.id) != nil

  defp receive_time(opts), do: Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)

  # The claim-holder check, then the write that repeats it. A report with
  # step events writes them in the same transaction, so a write the guard
  # refuses rolls them back; a heartbeat-only report needs no transaction.
  defp signal(task, user, report, opts), do: signal_at(task, user, report, receive_time(opts))

  defp signal_at(task, user, %{claim_id: claim_id} = report, now) do
    with :ok <- holder(task, user, claim_id, now) do
      case event_rows(task, user, report, now) do
        [] -> with :ok <- touch(task, user, claim_id, now), do: {:ok, 0}
        rows -> store(task, user, claim_id, now, rows)
      end
    end
  end

  defp store(task, user, claim_id, now, rows) do
    Repo.transact(fn ->
      with :ok <- touch(task, user, claim_id, now) do
        {count, _} = Repo.insert_all(ActivityEvent, rows)
        {:ok, count}
      end
    end)
  end

  defp event_rows(%Task{column: %Column{board_id: board_id}} = task, user, report, now) do
    now_usec = usec(now)

    for %{step: step} = event <- report.events, step != "heartbeat" do
      {occurred_at, clock_skew} = occurred_at(event.at, now_usec)

      %{
        task_id: task.id,
        board_id: board_id,
        owner_id: user.id,
        agent_name: report.agent_name,
        step: step,
        state: event.state,
        reason_code: event.reason_code,
        duration_ms: event.duration_ms,
        source: "live",
        client_plugin: report.client_plugin,
        client_version: report.client_version,
        clock_skew: clock_skew,
        occurred_at: occurred_at,
        inserted_at: now_usec
      }
    end
  end

  # A client time within the allowed skew of the receive time is kept, the
  # bound included; any other is replaced by the receive time and flagged.
  defp occurred_at(nil, now), do: {now, false}

  defp occurred_at(%DateTime{} = at, now) do
    if abs(DateTime.diff(at, now, :microsecond)) <= @max_clock_skew_us,
      do: {at, false},
      else: {now, true}
  end

  defp usec(%DateTime{microsecond: {microsecond, _precision}} = datetime),
    do: %{datetime | microsecond: {microsecond, 6}}

  defp accepted(task, report, stored) do
    if stored > 0,
      do: Broadcaster.broadcast_agent_event(task, :task_step_recorded, task.column.board_id)

    emit_recorded(report.events)
    {:ok, %{accepted: report.count, directive: nil}}
  end

  defp emit_recorded(events) do
    events
    |> Enum.map(&{step_tag(&1.step), state_tag(&1.state)})
    |> tally_in_order()
    |> Enum.each(fn {{step, state}, count} ->
      Kanban.Telemetry.emit(
        [:kanban, :api, :agent_activity_recorded],
        %{count: count},
        %{step: step, state: state}
      )
    end)
  end

  # Counts each distinct pair, keeping the order in which it first appears.
  defp tally_in_order(pairs) do
    counts = Enum.frequencies(pairs)
    pairs |> Enum.uniq() |> Enum.map(&{&1, Map.fetch!(counts, &1)})
  end

  # Telemetry tags are atoms from these fixed maps, never made from input.
  defp step_tag(step), do: Map.fetch!(@step_tags, step)
  defp state_tag(state), do: Map.fetch!(@state_tags, state)

  @doc false
  # The tag maps' keys, so a test can check they cover every accepted value.
  def telemetry_tag_keys, do: {Map.keys(@step_tags), Map.keys(@state_tags)}

  defp authorize(%Task{column: %Column{board_id: board_id}}, user) do
    if Boards.get_user_access(board_id, user.id) in @write_access,
      do: :ok,
      else: {:error, :not_authorized_write}
  end

  defp holder(%Task{} = task, user, claim_id, now) do
    latest = TaskClaim.latest_id(task.id)

    cond do
      is_nil(claim_id) or claim_id != latest -> {:error, :not_claim_holder}
      not held?(task) -> {:error, :claim_released}
      task.assigned_to_id != user.id -> {:error, :not_claim_holder}
      expired?(task, now) -> {:error, :claim_expired}
      true -> :ok
    end
  end

  # `claim_expires_at` is stored to the second, and the claim query frees a
  # task only once `claim_expires_at < now`, so compare at that precision.
  defp expired?(%Task{claim_expires_at: nil}, _now), do: false

  defp expired?(%Task{claim_expires_at: %DateTime{} = expires_at}, now),
    do: DateTime.before?(expires_at, DateTime.truncate(now, :second))

  defp held?(%Task{assigned_to_id: nil}), do: false
  defp held?(%Task{claimed_at: nil}), do: false
  defp held?(%Task{status: :completed}), do: false

  defp held?(%Task{column: %Column{name: name}}),
    do: Columns.normalize_name(name) in @claimed_columns

  # The write repeats the holder and expiry checks in SQL, so a claim that
  # ends, changes hands or expires between the check and the write updates no
  # row. It extends the claim in the same statement that records the signal.
  # `update_all` sets neither `updated_at` nor anything a broadcast listens
  # to, and GREATEST keeps racing heartbeats from moving `last_signal_at` or
  # `claim_expires_at` backwards.
  #
  # Two guards cover what the latest-claim subquery cannot see: it reads the
  # statement's snapshot, so a claim committed while this write waits on the
  # row lock is missed, but its new `claimed_at` is not. And the expiry is
  # checked again against the database clock at the write, so a heartbeat
  # received inside the expiry second but written after it, once the expiry
  # sweep may already have reported the claim, extends nothing.
  defp touch(%Task{} = task, user, claim_id, now) do
    now_second = DateTime.truncate(now, :second)
    expires_at = DateTime.add(now_second, AgentWorkflow.claim_duration_seconds(), :second)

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
          set: [
            last_signal_at: fragment("GREATEST(?, ?)", t.last_signal_at, ^now),
            claim_expires_at:
              fragment(
                "GREATEST(?, ?)",
                t.claim_expires_at,
                type(^expires_at, :utc_datetime)
              )
          ]
        ]
      )

    case Repo.update_all(query, []) do
      {1, _} -> :ok
      {0, _} -> recheck(task, user, claim_id, now)
    end
  end

  # The claim changed between the check and the write: answer with what the
  # task is now, and never accept a report the write refused. The expiry is
  # judged at the later of the receive time and now, as the write judged it.
  defp recheck(%Task{id: id}, user, claim_id, now) do
    query = from(t in Task, where: t.id == ^id, preload: :column)
    now = Enum.max([now, DateTime.utc_now()], DateTime)

    with %Task{} = task <- Repo.one(query),
         :ok <- holder(task, user, claim_id, now) do
      {:error, :claim_released}
    else
      nil -> {:error, :claim_released}
      error -> error
    end
  end
end
