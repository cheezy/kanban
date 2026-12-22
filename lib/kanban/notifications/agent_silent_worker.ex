defmodule Kanban.Notifications.AgentSilentWorker do
  @moduledoc """
  Cron sweeper that tells an agent's followers when it went Silent on a task
  it holds in Doing (`Oban.Plugins.Cron`, every five minutes). Silence is the
  absence of a write, so nothing else can report it.

  `Kanban.AgentActivity.list_newly_silent_tasks/2` finds the tasks. It runs
  without a user scope; `Kanban.Notifications.notify/3` still drops a
  follower who is not a member of the task's board. Each silence is notified
  once however many sweeps see it, because the dedupe key holds the claim and
  the time the silence is counted from. The lookback window keeps the first run after a deploy
  from notifying about old silences.

  The lookback defaults to two hours and can be configured with

      config :kanban, Kanban.Notifications.AgentSilentWorker, lookback_seconds: 7200
  """

  # A sweep that fails is simply re-run by the next cron tick.
  use Oban.Worker, queue: :notifications, max_attempts: 1

  alias Kanban.AgentActivity
  alias Kanban.Notifications.Events

  require Logger

  @default_lookback_seconds 2 * 60 * 60

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    silent = args |> sweep_time() |> AgentActivity.list_newly_silent_tasks(lookback_seconds())

    Enum.each(silent, &Events.agent_silent/1)
    log_sweep(length(silent))
    :ok
  end

  # "now" (ISO 8601) is a test seam; cron jobs carry empty args.
  defp sweep_time(%{"now" => iso}) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, datetime, _offset} -> datetime
      _error -> DateTime.utc_now()
    end
  end

  defp sweep_time(_args), do: DateTime.utc_now()

  defp lookback_seconds do
    :kanban
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:lookback_seconds, @default_lookback_seconds)
  end

  defp log_sweep(0), do: :ok
  defp log_sweep(count), do: Logger.info("agent silent sweep: #{count} silent task(s)")
end
