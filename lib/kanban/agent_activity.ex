defmodule Kanban.AgentActivity do
  @moduledoc """
  Activity reports from the agent that holds a task's claim
  (`POST /api/tasks/:id/activity`).

  In this phase a report carries heartbeats only: proof that the claim holder
  is still working, so the apps stop showing a working agent as Stuck. An
  accepted heartbeat moves the task's `last_signal_at` to the server's
  receive time and its `claim_expires_at` to the claim duration
  (`Kanban.Tasks.AgentWorkflow.claim_duration_seconds/0`, 60 minutes) after
  that time, in one write, so a claim expires only after that long without a
  signal. It stores nothing else: no event row, no `updated_at` bump, no board
  broadcast and no task history. Step events arrive in a later phase.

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
  alias Kanban.AgentActivity.Report
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Columns.Column
  alias Kanban.Repo
  alias Kanban.Tasks.AgentWorkflow
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim

  @write_access [:owner, :modify]
  @claimed_columns ["doing", "review"]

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
  events accepted, or `{:error, reason}` with a reason listed in the
  moduledoc. Emits `[:kanban, :api, :agent_activity_recorded]` for an accepted
  report.

  `opts[:now]` is the receive time (default `DateTime.utc_now/0`); the expiry
  check and the write both use it.
  """
  @spec record_events(Scope.t(), Task.t(), map(), keyword()) ::
          {:ok, %{accepted: pos_integer(), directive: nil}} | {:error, error()}
  def record_events(%Scope{user: user}, %Task{column: %Column{}} = task, params, opts \\ [])
      when is_map(params) do
    with :ok <- authorize(task, user),
         {:ok, report} <- Report.validate(params),
         :ok <- signal(task, user, report, receive_time(opts)) do
      accepted(report.count)
    end
  end

  defp receive_time(opts), do: Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)

  # The claim-holder check, then the write that repeats it.
  defp signal(task, user, %{claim_id: claim_id}, now) do
    with :ok <- holder(task, user, claim_id, now), do: touch(task, user, claim_id, now)
  end

  defp accepted(count) do
    Kanban.Telemetry.emit(
      [:kanban, :api, :agent_activity_recorded],
      %{count: count},
      %{step: :heartbeat, state: :none}
    )

    {:ok, %{accepted: count, directive: nil}}
  end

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
