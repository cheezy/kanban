defmodule Kanban.AgentActivity.Retention do
  @moduledoc """
  Cron job that deletes old agent activity rows (`Oban.Plugins.Cron`, every
  five minutes). It is the one retention worker for agent activity.

  Each run does two things:

    * It deletes every `agent_activity_events` row inserted more than
      `retention_days` before the run. An event inserted exactly at the cutoff
      is kept. The setting is read at run time from

          config :kanban, Kanban.AgentActivity.Retention,
            retention_days: 30,
            batch_size: 1_000

      `config/config.exs` sets the 30-day default (design decision 3). A
      missing setting, or one that is not a positive whole number of days,
      deletes no events and logs a warning, so a mistake in the setting can
      never empty the table. Events are deleted in batches of `batch_size`
      (default 1,000), one `DELETE` per batch, and the run stops when a batch
      deletes fewer rows than the batch size. Each batch locks its rows with
      `FOR UPDATE SKIP LOCKED`, so two overlapping runs take different rows
      and each row is deleted, and counted, once. A legal hold on a board does
      not keep its events.

    * It deletes every `agent_sessions` row whose `last_signal_at` is older
      than the Silent threshold (`Kanban.Agents.signal_thresholds/0`) through
      `Kanban.AgentActivity.Sessions.sweep_stale/1`, which broadcasts
      `:session_swept` on each deleted row's board. A row exactly at the
      threshold is kept. The sessions table holds only live sessions, so this
      delete is not batched. It runs whatever `retention_days` says.

  It touches only `agent_activity_events` and `agent_sessions`, never
  `audit_events` or any other retention-managed table.

  Every run emits `[:kanban, :agent_activity, :retention_swept]` with the
  number of events and sessions it deleted, and no metadata.

  An optional `"now"` ISO-8601 argument sets the time the cutoffs are measured
  from, for tests.
  """

  # A run that fails is simply re-run by the next cron tick.
  use Oban.Worker, queue: :maintenance, max_attempts: 1

  import Ecto.Query, warn: false

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.Sessions
  alias Kanban.Repo

  require Logger

  @default_batch_size 1_000
  @seconds_per_day 24 * 60 * 60

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    now = run_time(args)
    settings = Application.get_env(:kanban, __MODULE__, [])

    events =
      settings
      |> retention_days()
      |> delete_events(now, settings)

    {:ok, sessions} = Sessions.sweep_stale(now: now)

    Kanban.Telemetry.emit(
      [:kanban, :agent_activity, :retention_swept],
      %{events: events, sessions: sessions},
      %{}
    )

    :ok
  end

  defp delete_events({:ok, days}, now, settings) do
    now
    |> DateTime.add(-days * @seconds_per_day, :second)
    |> delete_events_before(batch_size(settings))
  end

  defp delete_events(:error, _now, settings) do
    Logger.warning(
      "agent activity retention skipped: retention_days must be a positive integer, got " <>
        inspect(Keyword.get(settings, :retention_days))
    )

    0
  end

  @doc """
  Deletes `agent_activity_events` rows inserted before `cutoff`, `batch_size`
  rows at a time, and returns how many it deleted.

  An event inserted exactly at `cutoff` is kept. Rows another run has locked
  are skipped, so overlapping calls never count a row twice.
  """
  @spec delete_events_before(DateTime.t(), pos_integer()) :: non_neg_integer()
  def delete_events_before(%DateTime{} = cutoff, batch_size)
      when is_integer(batch_size) and batch_size > 0 do
    delete_batches(cutoff, batch_size, 0)
  end

  defp delete_batches(cutoff, batch_size, removed) do
    {:ok, count} = Repo.transaction(fn -> delete_batch(cutoff, batch_size) end)

    case count < batch_size do
      true -> removed + count
      false -> delete_batches(cutoff, batch_size, removed + count)
    end
  end

  # Two statements in one transaction rather than `DELETE ... WHERE id IN
  # (subquery)`: Postgres plans that form as a hash join over a scan of the
  # whole table, while a delete by an id list uses the primary key. The select
  # uses the inserted_at index, and its locks are held until the delete.
  defp delete_batch(cutoff, batch_size) do
    expired =
      from e in ActivityEvent,
        where: e.inserted_at < ^cutoff,
        limit: ^batch_size,
        select: e.id,
        lock: "FOR UPDATE SKIP LOCKED"

    ids = Repo.all(expired)

    {count, _rows} =
      from(e in ActivityEvent, where: e.id in ^ids)
      |> Repo.delete_all()

    count
  end

  defp retention_days(settings) do
    case Keyword.get(settings, :retention_days) do
      days when is_integer(days) and days > 0 -> {:ok, days}
      _invalid -> :error
    end
  end

  # An invalid batch size falls back to the default rather than skipping the
  # run: it changes only how the work is split, never what is deleted.
  defp batch_size(settings) do
    case Keyword.get(settings, :batch_size) do
      size when is_integer(size) and size > 0 -> size
      _other -> @default_batch_size
    end
  end

  # "now" (ISO 8601) is a test seam; cron jobs carry empty args.
  defp run_time(%{"now" => iso}) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, datetime, _offset} -> datetime
      _error -> DateTime.utc_now()
    end
  end

  defp run_time(_args), do: DateTime.utc_now()
end
