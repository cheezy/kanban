defmodule Kanban.Metrics.Throughput do
  @moduledoc """
  Daily per-board throughput: how many tasks each board completed on each UTC
  calendar day, kept in the `board_daily_throughputs` rollup
  (`Kanban.Metrics.DailyThroughput`) so a forecast can sample it without
  rescanning the tasks table (W2978).

  The rollup is rebuilt from the tasks table rather than incremented on
  completion. Completion is written on several paths and can be undone (moving
  a task back out of Done clears `completed_at`), and a counter would drift on
  any path it missed. `refresh_days/2` instead recomputes a whole window of
  days, so running it again always converges on what the tasks table says.
  `Kanban.Metrics.ThroughputRollupWorker` runs it nightly and in backfill
  chunks. `refresh_boards/3` does the same for some boards only, for a change
  that wrote old completions, such as a Jira import.

  A task is counted when it mirrors the lead-time sample in
  `Kanban.Targets.Queries.list_completed_lead_times_by_board/2`: it has a
  `completed_at` and is not a goal. Archived tasks are counted just as that
  query counts them, so the two samples agree about a board. It is counted on
  the board its column belongs to when the window is refreshed, on the UTC
  calendar day of its `completed_at`.
  """
  import Ecto.Query, warn: false

  alias Kanban.Boards.Board
  alias Kanban.Metrics.DailyThroughput
  alias Kanban.Repo
  alias Kanban.Tasks.Task

  @lock_key "board_daily_throughputs.refresh"

  @doc """
  Rebuilds the rollup rows for every board for the UTC days `from` through
  `to`, inclusive, and returns `{:ok, rows_written}`.

  The window's existing rows are deleted and re-inserted from the tasks table
  in one transaction, so a day whose last completed task was reopened since
  the previous run loses its row rather than keeping a stale count. Refreshes
  take a transaction-scoped advisory lock and so run one at a time; running
  the same window twice, or two overlapping windows at once, leaves one row
  per board and day. A board deleted while a refresh runs is skipped.

  Returns `{:error, :invalid_range}` when `from` is after `to`.
  """
  @spec refresh_days(Date.t(), Date.t()) ::
          {:ok, non_neg_integer()} | {:error, :invalid_range}
  def refresh_days(%Date{} = from, %Date{} = to) do
    case Date.compare(from, to) do
      :gt -> {:error, :invalid_range}
      _in_order -> Repo.transaction(fn -> rebuild_window(from, to, :all) end)
    end
  end

  @doc """
  Rebuilds the rollup rows of the boards in `board_ids` only, for the UTC days
  `from` through `to`, inclusive, as `refresh_days/2` does for every board and
  under the same lock. Every other board's rows are left as they are. An id
  with no board is skipped, and an empty list writes nothing.

  Returns `{:ok, rows_written}`, or `{:error, :invalid_range}` when `from` is
  after `to`.
  """
  @spec refresh_boards([pos_integer()], Date.t(), Date.t()) ::
          {:ok, non_neg_integer()} | {:error, :invalid_range}
  def refresh_boards(board_ids, %Date{} = from, %Date{} = to) when is_list(board_ids) do
    case Date.compare(from, to) do
      :gt -> {:error, :invalid_range}
      _in_order -> Repo.transaction(fn -> rebuild_window(from, to, board_ids) end)
    end
  end

  defp rebuild_window(from, to, boards) do
    Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [@lock_key])

    stored =
      from(d in DailyThroughput, where: d.day >= ^from and d.day <= ^to) |> stored_on(boards)

    :ok = lock_boards(stored)
    Repo.delete_all(stored)

    {written, _rows} =
      Repo.insert_all(DailyThroughput, insert_source(from, to, boards),
        on_conflict: {:replace, [:completed_count, :updated_at]},
        conflict_target: [:board_id, :day]
      )

    written
  end

  # The boards before their rows, the order a board delete takes them in: it
  # holds its board and then deletes the rows with it. Deleting the rows first
  # and then waiting for the board in insert_source/3 would deadlock with it.
  defp lock_boards(stored) do
    from(b in Board,
      where: b.id in subquery(from(d in stored, select: d.board_id)),
      order_by: b.id,
      select: b.id,
      lock: "FOR KEY SHARE"
    )
    |> Repo.all()

    :ok
  end

  defp stored_on(query, :all), do: query
  defp stored_on(query, board_ids), do: where(query, [d], d.board_id in ^board_ids)

  defp completed_on(query, :all), do: query
  defp completed_on(query, board_ids), do: where(query, [_t, c], c.board_id in ^board_ids)

  # `completed_at` is a `timestamp` without time zone holding UTC, so a plain
  # date cast buckets by the UTC day whatever the session time zone is. The
  # window is a half-open range on the column itself so the read stays a range
  # scan.
  defp daily_counts_query(from, to) do
    from t in Task,
      join: c in assoc(t, :column),
      where: not is_nil(t.completed_at),
      where: t.type != ^:goal,
      where: t.completed_at >= ^day_start(from),
      where: t.completed_at < ^day_start(Date.add(to, 1)),
      group_by: [c.board_id, fragment("CAST(? AS date)", t.completed_at)],
      select: %{
        board_id: c.board_id,
        day: fragment("CAST(? AS date)", t.completed_at),
        completed_count: type(count(t.id), :integer)
      }
  end

  # Joining the board row FOR KEY SHARE makes a refresh wait for a board
  # delete in flight; once that delete commits, the row is gone and the board
  # is skipped, rather than the insert failing its foreign key. `b1` is the
  # alias Ecto gives the board binding (the subquery is `s0`);
  # Kanban.Metrics.ThroughputRaceTest fails if the lock stops applying.
  defp insert_source(from, to, boards) do
    now = DateTime.utc_now(:second)

    from s in subquery(from |> daily_counts_query(to) |> completed_on(boards)),
      join: b in Board,
      on: b.id == s.board_id,
      lock: "FOR KEY SHARE OF b1",
      select: %{
        board_id: s.board_id,
        day: s.day,
        completed_count: s.completed_count,
        inserted_at: type(^now, :utc_datetime),
        updated_at: type(^now, :utc_datetime)
      }
  end

  defp day_start(%Date{} = day), do: DateTime.new!(day, ~T[00:00:00], "Etc/UTC")

  @doc """
  Returns, for every board id in `board_ids`, its daily completed counts for
  the UTC days `from` through `to`, oldest first, with `0` for each day that
  has no row: `%{board_id => [count_from, ..., count_to]}`.

  Like `Kanban.Targets.Queries.list_completed_lead_times_by_board/2` it takes
  pre-resolved board ids rather than a scope: callers pass ids they have
  already scope-filtered, or deliberately unscoped ones (the forecaster), and
  this function never widens the set it is handed. An empty id list returns
  `%{}` without a query.
  """
  @spec daily_counts_by_board([pos_integer()], Date.t(), Date.t()) ::
          %{pos_integer() => [non_neg_integer()]}
  def daily_counts_by_board([], _from, _to), do: %{}

  def daily_counts_by_board(board_ids, %Date{} = from, %Date{} = to) when is_list(board_ids) do
    counts =
      from(d in DailyThroughput,
        where: d.board_id in ^board_ids,
        where: d.day >= ^from and d.day <= ^to,
        select: {{d.board_id, d.day}, d.completed_count}
      )
      |> Repo.all()
      |> Map.new()

    days = window_days(from, to)

    Map.new(board_ids, fn board_id ->
      {board_id, Enum.map(days, &Map.get(counts, {board_id, &1}, 0))}
    end)
  end

  defp window_days(from, to) do
    case Date.compare(from, to) do
      :gt -> []
      _in_order -> from |> Date.range(to) |> Enum.to_list()
    end
  end

  @doc """
  Returns the UTC day of the earliest completion the rollup counts (a
  non-goal task with a `completed_at`), or `nil` when there is none. The
  backfill walks back until it has covered this day.
  """
  @spec earliest_completion_day() :: Date.t() | nil
  def earliest_completion_day do
    from(t in Task,
      join: c in assoc(t, :column),
      where: not is_nil(t.completed_at),
      where: t.type != ^:goal,
      select: min(t.completed_at)
    )
    |> Repo.one()
    |> to_day()
  end

  defp to_day(nil), do: nil
  defp to_day(%DateTime{} = completed_at), do: DateTime.to_date(completed_at)
  defp to_day(%NaiveDateTime{} = completed_at), do: NaiveDateTime.to_date(completed_at)
end
