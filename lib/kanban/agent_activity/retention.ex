defmodule Kanban.AgentActivity.Retention do
  @moduledoc """
  Cron job that deletes stale agent activity rows (`Oban.Plugins.Cron`, every
  five minutes).

  It deletes every `agent_sessions` row whose `last_signal_at` is older than
  the Silent threshold (`Kanban.Agents.signal_thresholds/0`) through
  `Kanban.AgentActivity.Sessions.sweep_stale/1`, which broadcasts
  `:session_swept` on each deleted row's board. A row exactly at the
  threshold is kept. A run with no stale rows deletes nothing and broadcasts
  nothing.

  This is the one retention worker for agent activity: Phase 7 of the Live
  Agent View widens it to the activity events (design item 21) rather than
  adding a second worker.

  An optional `"now"` ISO-8601 argument sets the time the threshold is
  measured from, for tests.
  """

  # A run that fails is simply re-run by the next cron tick.
  use Oban.Worker, queue: :maintenance, max_attempts: 1

  alias Kanban.AgentActivity.Sessions

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    {:ok, _count} = Sessions.sweep_stale(now: run_time(args))
    :ok
  end

  defp run_time(%{"now" => now}) when is_binary(now) do
    {:ok, datetime, _offset} = DateTime.from_iso8601(now)
    datetime
  end

  defp run_time(_args), do: DateTime.utc_now()
end
