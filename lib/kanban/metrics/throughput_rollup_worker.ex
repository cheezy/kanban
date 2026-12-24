defmodule Kanban.Metrics.ThroughputRollupWorker do
  @moduledoc """
  Keeps the `board_daily_throughputs` rollup current (W2978), through
  `Kanban.Metrics.Throughput.refresh_days/2` and
  `Kanban.Metrics.Throughput.refresh_boards/3`. It holds no queries itself.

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

  ## Some boards only

  A job with `%{"mode" => "boards", "board_ids" => [id], "from" =>
  "YYYY-MM-DD", "to" => "YYYY-MM-DD"}` rebuilds those boards' rows for those
  days and no other row, for a change that wrote old completions on boards it
  knows: a Jira import or its undo
  (`Kanban.Imports.ThroughputRefresh`). It runs as one job however long the
  range is, since it reads the tasks of those boards only. It then enqueues a
  forecast recompute for the targets and programs with a goal on one of them
  (`Kanban.Forecasts.Worker.enqueue_for_boards/1`). A failure in that enqueue
  is logged and never fails the job. Enqueue one with `enqueue_boards/3`.

  ## Refused args

  Args with any other `"mode"`, a `"to"` without a mode, a backfill without a
  valid `"to"` or `"floor"`, or a boards job without valid ids and days, are
  cancelled rather than run as something else.

  Every run is safe to repeat: a refresh replaces its window rather than
  adding to it, so an Oban lifeline re-run, or a nightly run overlapping a
  backfill chunk, leaves the same rows.
  """

  # A failed nightly run is redone by the next night's refresh of the same
  # three days; a failed backfill chunk is redone by the next weekly resync
  # or restarted with enqueue_backfill/1. A boards job has no later run that
  # covers its whole range, so enqueue_boards/3 gives it more attempts.
  use Oban.Worker, queue: :maintenance, max_attempts: 1

  alias Kanban.Forecasts
  alias Kanban.Metrics.Throughput

  require Logger

  @nightly_days 3
  @resync_days 90
  @chunk_days 30
  @boards_attempts 3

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

  def perform(%Oban.Job{args: %{"mode" => "boards"} = args}) do
    yesterday = args |> today() |> Date.add(-1)

    case parse_boards(args) do
      {:ok, board_ids, from, to} -> refresh_boards(board_ids, from, earliest_of(to, yesterday))
      {:error, reason} -> {:cancel, reason}
    end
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
  Enqueues a rebuild of the rows of `board_ids` for the UTC days `from`
  through `to`, inclusive. The args hold the ids and the two days only, the
  ids sorted and each once. While a job with the same args waits to run, a
  second call returns that job; a running one never blocks a new one. Returns
  the result of `Oban.insert/1`, so inside a transaction the job is there only
  once it commits.
  """
  @spec enqueue_boards([pos_integer(), ...], Date.t(), Date.t()) ::
          {:ok, Oban.Job.t()} | {:error, term()}
  def enqueue_boards([_ | _] = board_ids, %Date{} = from, %Date{} = to) do
    %{
      "mode" => "boards",
      "board_ids" => board_ids |> Enum.uniq() |> Enum.sort(),
      "from" => Date.to_iso8601(from),
      "to" => Date.to_iso8601(to)
    }
    |> new(
      max_attempts: @boards_attempts,
      unique: [
        period: :infinity,
        fields: [:worker, :args],
        states: [:available, :scheduled, :retryable]
      ]
    )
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

  defp refresh_boards(board_ids, from, to) do
    case Throughput.refresh_boards(board_ids, from, to) do
      {:ok, _written} -> enqueue_board_forecasts(board_ids)
      {:error, reason} -> {:cancel, reason}
    end
  end

  defp enqueue_board_forecasts(board_ids) do
    Forecasts.Worker.enqueue_for_boards(board_ids)
  rescue
    exception ->
      Logger.warning("boards forecast enqueue failed: #{inspect(exception.__struct__)}")
      :ok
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

  defp parse_boards(args) do
    with {:ok, board_ids} <- parse_board_ids(args["board_ids"]),
         {:ok, from} <- parse_day(args["from"], :invalid_from),
         {:ok, to} <- parse_day(args["to"], :invalid_to),
         do: {:ok, board_ids, from, to}
  end

  defp parse_board_ids([_ | _] = ids) do
    if Enum.all?(ids, &(is_integer(&1) and &1 > 0)),
      do: {:ok, ids},
      else: {:error, :invalid_board_ids}
  end

  defp parse_board_ids(_ids), do: {:error, :invalid_board_ids}

  defp parse_day(day, reason) when is_binary(day) do
    case Date.from_iso8601(day) do
      {:ok, date} -> {:ok, date}
      {:error, _reason} -> {:error, reason}
    end
  end

  defp parse_day(_not_a_string, reason), do: {:error, reason}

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
