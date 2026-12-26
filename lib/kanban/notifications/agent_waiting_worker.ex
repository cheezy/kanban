defmodule Kanban.Notifications.AgentWaitingWorker do
  @moduledoc """
  Tells an agent's followers that it waits for its user, two minutes after the
  wait began (`Kanban.Notifications.Events.agent_waiting/2`). Someone sitting
  at the machine answers many prompts at once, so nothing is sent earlier, and
  nothing at all when the wait is over by then.

  `Kanban.AgentActivity` calls `schedule/2` in the transaction that stores the
  wait. A job holds the task and the time its wait began and is unique by both
  in every job state, so a repeated start, which keeps the first start time,
  adds no second job, and a new wait has its own. What the agent waits for is
  not in it: that can change during the wait, and is read when the job runs.
  """

  use Oban.Worker,
    queue: :notifications,
    max_attempts: 3,
    unique: [
      period: :infinity,
      fields: [:worker, :args],
      keys: [:task_id, :started_at],
      states: :all
    ]

  alias Kanban.Notifications.Events

  @delay_seconds 120

  @doc "Schedules the job for the wait of the task `task_id` that began at `started_at`."
  @spec schedule(integer(), DateTime.t()) :: {:ok, Oban.Job.t()} | {:error, Ecto.Changeset.t()}
  def schedule(task_id, %DateTime{} = started_at) do
    %{task_id: task_id, started_at: DateTime.to_iso8601(started_at)}
    |> new(scheduled_at: DateTime.add(started_at, @delay_seconds, :second))
    |> Oban.insert()
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"task_id" => task_id, "started_at" => started_at}}) do
    case DateTime.from_iso8601(started_at) do
      {:ok, started_at, _offset} -> Events.agent_waiting(task_id, started_at)
      {:error, reason} -> {:cancel, reason}
    end
  end
end
