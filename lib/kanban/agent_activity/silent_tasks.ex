defmodule Kanban.AgentActivity.SilentTasks do
  @moduledoc """
  The read `Kanban.Notifications.AgentSilentWorker` sweeps: held tasks whose
  agent went Silent recently. `still?/3` asks the same of one task later, before
  its followers get a push.

  `Kanban.AgentActivity.Liveness` alone decides what is Silent, from
  `Kanban.Agents.signal_thresholds/0`. The query only narrows the rows it is
  asked about. A task whose last hook failed shows as Failed on the agent
  pages; its silence is still listed here, because the rows carry no hook
  outcome and so Liveness judges the silence by itself.

  Call them as `Kanban.AgentActivity.list_newly_silent_tasks/2` and
  `Kanban.AgentActivity.silent_since?/3`.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.AgentActivity.Liveness
  alias Kanban.Agents
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks.Task

  # The ids, and what Liveness reads. The sweep has no user scope, so
  # it loads no title or agent name: FollowEvents reads those for its own task.
  @fields [
    :id,
    :column_id,
    :claimed_at,
    :claim_expires_at,
    :last_signal_at,
    :reviewed_at,
    :returned_to_doing_at,
    :user_wait_kind
  ]

  @doc """
  The tasks that are Silent at `now` and became so within the last
  `lookback_seconds`, oldest signal first. A task whose agent waits for its user
  is not Silent. Each holds only its ids, what Liveness reads and its `:column`'s
  id and name.
  """
  @spec list(DateTime.t(), pos_integer()) :: [Task.t()]
  def list(%DateTime{} = now, lookback_seconds)
      when is_integer(lookback_seconds) and lookback_seconds > 0 do
    thresholds = Agents.signal_thresholds()
    since = DateTime.add(now, -(thresholds.silent_minutes * 60 + lookback_seconds), :second)

    since
    |> signalled_since()
    |> Repo.all()
    |> Enum.filter(&(Liveness.signal_state(&1, thresholds, now) == :silent))
  end

  @doc """
  Whether the task `task_id` is still Silent at `now` in the silence counted from
  `since` (`Kanban.AgentActivity.Liveness.last_signal/1`). False once the agent
  has signalled, waits for its user or no longer has the task in Doing, and for a
  task that is gone.
  """
  @spec still?(integer() | nil, DateTime.t(), DateTime.t()) :: boolean()
  def still?(nil, _since, _now), do: false

  def still?(task_id, %DateTime{} = since, %DateTime{} = now) do
    query = from(t in held(), where: t.id == ^task_id)

    case Repo.one(query) do
      nil ->
        false

      task ->
        last_signal = Liveness.last_signal(task)

        Liveness.signal_state(task, Agents.signal_thresholds(), now) == :silent and
          NaiveDateTime.compare(last_signal, DateTime.to_naive(since)) == :eq
    end
  end

  # Held tasks that last showed life, by a signal or by coming back from Review,
  # at or after `since`.
  defp signalled_since(since) do
    from(t in held(),
      where:
        t.last_signal_at >= ^since or t.reviewed_at >= ^since or
          t.returned_to_doing_at >= ^since,
      order_by: [asc: t.last_signal_at, asc: t.id]
    )
  end

  # Tasks held in Doing.
  defp held do
    from(t in Task,
      join: c in assoc(t, :column),
      as: :column,
      where: ^Columns.name_matches(:column, "Doing"),
      where: t.status != :completed and is_nil(t.archived_at),
      where: t.type in [:work, :defect],
      where: not is_nil(t.claimed_by_agent) and not is_nil(t.assigned_to_id),
      where: not is_nil(t.claimed_at) and not is_nil(t.last_signal_at),
      select: struct(t, ^(@fields ++ [column: [:id, :name]])),
      preload: [column: c]
    )
  end
end
