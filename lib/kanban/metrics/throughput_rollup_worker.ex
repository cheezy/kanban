defmodule Kanban.Metrics.ThroughputRollupWorker do
  @moduledoc """
  Keeps the `board_daily_throughputs` rollup current (W2978), through
  `Kanban.Metrics.Throughput.refresh_days/2`. It holds no queries itself.

  ## Nightly refresh

  `Oban.Plugins.Cron` runs it every day at 00:19 UTC with empty args. It
  rebuilds the last three complete UTC days (the three days before today), so
  a task reopened or completed late within that span is corrected. Today is
  never stored, since forecasts sample only complete past days.

  ## Weekly resync

  A change to an older day — a task reopened, moved to another board, deleted
  or given a back-dated `completed_at` more than three days after the fact —
  is outside the nightly window. So every Sunday at 00:41 UTC a job with
  `%{"mode" => "resync"}` starts a backfill over the last 90 complete days
  (the span a forecast samples), so such a change is corrected within a week.
  Older days are corrected only by a full backfill.

  ## Backfill

  A job with `%{"mode" => "backfill", "to" => "YYYY-MM-DD"}` rebuilds at most
  30 days ending on `to`, then enqueues the next chunk ending the day before,
  until it has covered the earliest completed task, or, when the args carry a
  `"floor"` date, that day. A `to` later than yesterday is treated as
  yesterday, so a backfill never stores today's partial count or walks a chain
  of empty future chunks. Bounded chunks keep any one job short, so none holds
  long locks on the tasks table. Start one with `enqueue_backfill/1`.

  The chunk that ends a chain, the one that enqueues no next chunk, then
  enqueues a forecast recompute for every active target and program through
  `Kanban.Forecasts.Worker.enqueue_all_active/0`, the hourly sweep's own
  fan-out, so stored forecasts reflect the rebuilt history minutes after the
  chain ends rather than at the next sweep. A weekly resync chain ends the same
  way. A failure in that enqueue is logged and never fails the chunk.

  ## Backfill on deploy

  A deploy migration inserts the first chunk with `insert_deploy_backfill/2`,
  straight into `oban_jobs` because Oban is not running during `bin/migrate`.
  The running nodes pick it up, so no manual step is needed after a deploy.

  Args with any other `"mode"`, a `"to"` without a mode, or a backfill
  without a valid `"to"` or `"floor"`, are cancelled rather than run as
  something else.

  Every run is safe to repeat: a refresh replaces its window rather than
  adding to it, so an Oban lifeline re-run, or a nightly run overlapping a
  backfill chunk, leaves the same rows.
  """

  # A failed nightly run is redone by the next night's refresh of the same
  # three days; a failed backfill chunk is redone by the next weekly resync
  # or restarted with enqueue_backfill/1.
  use Oban.Worker, queue: :maintenance, max_attempts: 1

  alias Kanban.Forecasts
  alias Kanban.Metrics.Throughput

  require Logger

  @nightly_days 3
  @resync_days 90
  @chunk_days 30

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"mode" => "backfill", "to" => to} = args}) when is_binary(to) do
    with {:ok, to_day} <- Date.from_iso8601(to),
         {:ok, floor} <- parse_floor(args) do
      yesterday = args |> today() |> Date.add(-1)
      backfill_chunk(earliest_of(to_day, yesterday), floor)
    else
      {:error, :invalid_floor} -> {:cancel, :invalid_floor}
      {:error, _reason} -> {:cancel, :invalid_to}
    end
  end

  def perform(%Oban.Job{args: %{"mode" => "backfill"}}), do: {:cancel, :invalid_to}

  def perform(%Oban.Job{args: %{"mode" => "resync"} = args}) do
    yesterday = args |> today() |> Date.add(-1)
    floor = Date.add(yesterday, -(@resync_days - 1))
    {:ok, _job} = enqueue_backfill(yesterday, floor)
    :ok
  end

  def perform(%Oban.Job{args: %{"mode" => _unknown}}), do: {:cancel, :unknown_mode}

  # A "to" with no mode is a backfill whose mode was dropped, not a nightly run.
  def perform(%Oban.Job{args: %{"to" => _to}}), do: {:cancel, :unknown_mode}

  def perform(%Oban.Job{args: args}) do
    today = today(args)

    from = Date.add(today, -@nightly_days)
    yesterday = Date.add(today, -1)
    {:ok, _written} = Throughput.refresh_days(from, yesterday)

    :ok
  end

  @doc """
  Enqueues the first backfill chunk, ending on `to` (by default yesterday,
  UTC). The chain walks back to the earliest completion, or stops once it has
  covered `floor` when one is given. Returns the result of `Oban.insert/1`.
  """
  @spec enqueue_backfill(Date.t(), Date.t() | nil) :: {:ok, Oban.Job.t()} | {:error, term()}
  def enqueue_backfill(%Date{} = to \\ Date.add(Date.utc_today(), -1), floor \\ nil) do
    to
    |> backfill_args(floor)
    |> new()
    |> Oban.insert()
  end

  @doc """
  Inserts the first backfill chunk, ending yesterday (the day before `today`,
  UTC), through `repo` rather than `Oban.insert/1`, for a migration to call
  while Oban is not running. Returns `:skipped` without inserting when no task
  has ever been completed, since there is nothing to backfill (a fresh or test
  database).
  """
  @spec insert_deploy_backfill(module(), Date.t()) ::
          {:ok, Oban.Job.t()} | {:error, Ecto.Changeset.t()} | :skipped
  def insert_deploy_backfill(repo, %Date{} = today \\ Date.utc_today()) do
    case Throughput.earliest_completion_day() do
      nil -> :skipped
      _day -> today |> Date.add(-1) |> backfill_args(nil) |> new() |> repo.insert()
    end
  end

  defp backfill_chunk(to, floor) do
    from = Date.add(to, -(@chunk_days - 1))
    {:ok, _written} = Throughput.refresh_days(from, to)

    if more_to_backfill?(Throughput.earliest_completion_day(), from, floor) do
      {:ok, _job} = enqueue_backfill(Date.add(from, -1), floor)
    else
      enqueue_forecasts()
    end

    :ok
  end

  # The chain is done: recompute every forecast from the rebuilt history now.
  defp enqueue_forecasts do
    Forecasts.Worker.enqueue_all_active()
  rescue
    exception ->
      Logger.warning("backfill forecast enqueue failed: #{inspect(exception.__struct__)}")
      0
  end

  defp more_to_backfill?(nil, _from, _floor), do: false

  defp more_to_backfill?(earliest, from, nil), do: Date.compare(earliest, from) == :lt

  defp more_to_backfill?(earliest, from, floor),
    do: more_to_backfill?(earliest, from, nil) and Date.compare(floor, from) == :lt

  defp parse_floor(%{"floor" => floor}) when is_binary(floor) do
    case Date.from_iso8601(floor) do
      {:ok, day} -> {:ok, day}
      {:error, _reason} -> {:error, :invalid_floor}
    end
  end

  defp parse_floor(%{"floor" => _not_a_string}), do: {:error, :invalid_floor}
  defp parse_floor(_args), do: {:ok, nil}

  defp earliest_of(a, b) do
    case Date.compare(a, b) do
      :gt -> b
      _not_later -> a
    end
  end

  defp backfill_args(to, nil), do: %{"mode" => "backfill", "to" => Date.to_iso8601(to)}

  defp backfill_args(to, floor),
    do: to |> backfill_args(nil) |> Map.put("floor", Date.to_iso8601(floor))

  defp today(args), do: args |> run_time() |> DateTime.to_date()

  # "now" (ISO 8601) is a test seam; cron jobs carry only their mode.
  defp run_time(%{"now" => iso}) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, datetime, _offset} -> datetime
      _error -> DateTime.utc_now()
    end
  end

  defp run_time(_args), do: DateTime.utc_now()
end
