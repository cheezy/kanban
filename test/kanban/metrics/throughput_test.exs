defmodule Kanban.Metrics.ThroughputTest do
  # Not async: refresh_days/2 takes a global advisory lock that the sandbox
  # holds until the test ends, so concurrent tests would wait on each other.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Metrics.DailyThroughput
  alias Kanban.Metrics.Throughput
  alias Kanban.Repo
  alias Kanban.Tasks.Task

  setup do
    user = user_fixture()
    board = board_fixture(user)
    other_board = board_fixture(user)

    %{
      user: user,
      board: board,
      column: column_fixture(board),
      other_board: other_board,
      other_column: column_fixture(other_board)
    }
  end

  defp completed!(column, completed_at, attrs \\ %{}) do
    column
    |> task_fixture(attrs)
    |> Ecto.Changeset.change(completed_at: completed_at)
    |> Repo.update!()
  end

  defp rows do
    from(d in DailyThroughput,
      order_by: [d.board_id, d.day],
      select: {d.board_id, d.day, d.completed_count}
    )
    |> Repo.all()
  end

  describe "refresh_days/2" do
    test "refresh_days/2 stores one row per board per UTC day with the completed non-goal count",
         ctx do
      completed!(ctx.column, ~U[2026-11-01 09:00:00Z])
      completed!(ctx.column, ~U[2026-11-01 17:30:00Z])
      completed!(ctx.column, ~U[2026-11-03 12:00:00Z])
      completed!(ctx.other_column, ~U[2026-11-02 08:00:00Z])

      assert {:ok, 3} = Throughput.refresh_days(~D[2026-11-01], ~D[2026-11-03])

      assert rows() ==
               Enum.sort([
                 {ctx.board.id, ~D[2026-11-01], 2},
                 {ctx.board.id, ~D[2026-11-03], 1},
                 {ctx.other_board.id, ~D[2026-11-02], 1}
               ])
    end

    test "a task completed at 23:59:59 UTC counts on that day and one at 00:00:00 on the next",
         ctx do
      completed!(ctx.column, ~U[2026-11-01 23:59:59Z])
      completed!(ctx.column, ~U[2026-11-02 00:00:00Z])
      completed!(ctx.column, ~U[2026-11-02 00:00:00Z])
      # Just past the window: never counted.
      completed!(ctx.column, ~U[2026-11-03 00:00:00Z])
      # Just before the window: never counted.
      completed!(ctx.column, ~U[2026-10-31 23:59:59Z])

      assert {:ok, 2} = Throughput.refresh_days(~D[2026-11-01], ~D[2026-11-02])

      assert rows() == [
               {ctx.board.id, ~D[2026-11-01], 1},
               {ctx.board.id, ~D[2026-11-02], 2}
             ]
    end

    test "re-running refresh_days/2 drops the count of a task reopened since", ctx do
      reopened = completed!(ctx.column, ~U[2026-11-01 10:00:00Z])
      completed!(ctx.column, ~U[2026-11-02 10:00:00Z])
      completed!(ctx.column, ~U[2026-11-02 11:00:00Z])

      assert {:ok, 2} = Throughput.refresh_days(~D[2026-11-01], ~D[2026-11-02])

      reopened |> Ecto.Changeset.change(completed_at: nil) |> Repo.update!()

      assert {:ok, 1} = Throughput.refresh_days(~D[2026-11-01], ~D[2026-11-02])
      assert rows() == [{ctx.board.id, ~D[2026-11-02], 2}]
    end

    test "re-running refresh_days/2 over the same window is idempotent", ctx do
      completed!(ctx.column, ~U[2026-11-01 10:00:00Z])

      assert {:ok, 1} = Throughput.refresh_days(~D[2026-11-01], ~D[2026-11-01])
      assert {:ok, 1} = Throughput.refresh_days(~D[2026-11-01], ~D[2026-11-01])
      assert rows() == [{ctx.board.id, ~D[2026-11-01], 1}]
    end

    test "rows outside the window are left untouched", ctx do
      completed!(ctx.column, ~U[2026-11-01 10:00:00Z])
      assert {:ok, 1} = Throughput.refresh_days(~D[2026-11-01], ~D[2026-11-01])

      Repo.delete_all(Task)

      assert {:ok, 0} = Throughput.refresh_days(~D[2026-11-02], ~D[2026-11-03])
      assert rows() == [{ctx.board.id, ~D[2026-11-01], 1}]
    end

    test "goal-type tasks and tasks without completed_at are never counted", ctx do
      completed!(ctx.column, ~U[2026-11-01 10:00:00Z], %{type: :goal})
      task_fixture(ctx.column)
      completed!(ctx.column, ~U[2026-11-01 11:00:00Z], %{type: :defect})

      assert {:ok, 1} = Throughput.refresh_days(~D[2026-11-01], ~D[2026-11-01])
      assert rows() == [{ctx.board.id, ~D[2026-11-01], 1}]

      assert Throughput.daily_counts_by_board([ctx.board.id], ~D[2026-11-01], ~D[2026-11-01]) ==
               %{ctx.board.id => [1]}
    end

    test "a task moved to another board after completion counts on the board it is on", ctx do
      task = completed!(ctx.column, ~U[2026-11-01 10:00:00Z])
      assert {:ok, 1} = Throughput.refresh_days(~D[2026-11-01], ~D[2026-11-01])
      assert rows() == [{ctx.board.id, ~D[2026-11-01], 1}]

      task |> Ecto.Changeset.change(column_id: ctx.other_column.id) |> Repo.update!()

      assert {:ok, 1} = Throughput.refresh_days(~D[2026-11-01], ~D[2026-11-01])
      assert rows() == [{ctx.other_board.id, ~D[2026-11-01], 1}]
    end

    test "deleting a board deletes its rows", ctx do
      completed!(ctx.column, ~U[2026-11-01 10:00:00Z])
      completed!(ctx.other_column, ~U[2026-11-01 10:00:00Z])
      assert {:ok, 2} = Throughput.refresh_days(~D[2026-11-01], ~D[2026-11-01])

      Repo.delete!(ctx.board)

      assert rows() == [{ctx.other_board.id, ~D[2026-11-01], 1}]
    end

    test "a window with no completions stores nothing", ctx do
      task_fixture(ctx.column)
      completed!(ctx.column, ~U[2026-10-31 23:59:59Z])
      completed!(ctx.column, ~U[2026-12-01 00:00:00Z])

      assert {:ok, 0} = Throughput.refresh_days(~D[2026-11-01], ~D[2026-11-30])
      assert rows() == []
    end

    test "returns an error when from is after to" do
      assert {:error, :invalid_range} = Throughput.refresh_days(~D[2026-11-02], ~D[2026-11-01])
    end
  end

  describe "refresh_boards/3" do
    test "rebuilds the given boards' rows in the window and no other", ctx do
      completed!(ctx.column, ~U[2026-11-01 09:00:00Z])
      completed!(ctx.column, ~U[2026-11-03 23:59:59Z])
      completed!(ctx.column, ~U[2026-11-04 00:00:00Z])
      completed!(ctx.other_column, ~U[2026-11-02 08:00:00Z])

      # Stale rows: one inside the window, one before it, one of another board.
      for {board, day} <- [
            {ctx.board, ~D[2026-11-02]},
            {ctx.board, ~D[2026-10-31]},
            {ctx.other_board, ~D[2026-11-01]}
          ],
          do: Repo.insert!(%DailyThroughput{board_id: board.id, day: day, completed_count: 7})

      assert {:ok, 2} =
               Throughput.refresh_boards([ctx.board.id], ~D[2026-11-01], ~D[2026-11-03])

      # In board then day order; other_board was created second.
      assert rows() == [
               {ctx.board.id, ~D[2026-10-31], 7},
               {ctx.board.id, ~D[2026-11-01], 1},
               {ctx.board.id, ~D[2026-11-03], 1},
               {ctx.other_board.id, ~D[2026-11-01], 7}
             ]
    end

    test "a deleted board's id and an empty list write nothing", ctx do
      completed!(ctx.column, ~U[2026-11-01 09:00:00Z])
      Repo.delete!(ctx.other_board)

      assert {:ok, 0} =
               Throughput.refresh_boards([ctx.other_board.id], ~D[2026-11-01], ~D[2026-11-01])

      assert {:ok, 0} = Throughput.refresh_boards([], ~D[2026-11-01], ~D[2026-11-01])
      assert rows() == []
    end

    test "returns an error when from is after to", ctx do
      assert {:error, :invalid_range} =
               Throughput.refresh_boards([ctx.board.id], ~D[2026-11-02], ~D[2026-11-01])
    end
  end

  describe "daily_counts_by_board/3" do
    test "daily_counts_by_board/3 zero-fills days and boards with no completions", ctx do
      completed!(ctx.column, ~U[2026-11-01 10:00:00Z])
      completed!(ctx.column, ~U[2026-11-03 10:00:00Z])
      completed!(ctx.column, ~U[2026-11-03 11:00:00Z])
      assert {:ok, 2} = Throughput.refresh_days(~D[2026-11-01], ~D[2026-11-04])

      assert Throughput.daily_counts_by_board(
               [ctx.board.id, ctx.other_board.id],
               ~D[2026-11-01],
               ~D[2026-11-04]
             ) == %{
               ctx.board.id => [1, 0, 2, 0],
               ctx.other_board.id => [0, 0, 0, 0]
             }
    end

    test "only the requested boards and days are returned", ctx do
      completed!(ctx.column, ~U[2026-11-01 10:00:00Z])
      completed!(ctx.column, ~U[2026-11-05 10:00:00Z])
      completed!(ctx.other_column, ~U[2026-11-02 10:00:00Z])
      assert {:ok, 3} = Throughput.refresh_days(~D[2026-11-01], ~D[2026-11-05])

      assert Throughput.daily_counts_by_board([ctx.board.id], ~D[2026-11-02], ~D[2026-11-04]) ==
               %{ctx.board.id => [0, 0, 0]}
    end

    test "a reversed window gives every board an empty list", ctx do
      assert Throughput.daily_counts_by_board([ctx.board.id], ~D[2026-11-02], ~D[2026-11-01]) ==
               %{ctx.board.id => []}
    end

    test "daily_counts_by_board/3 returns %{} for an empty board id list without a query" do
      test_pid = self()
      handler_id = "throughput-no-query-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        handler_id,
        [:kanban, :repo, :query],
        fn _event, _measurements, _metadata, _config ->
          if self() == test_pid, do: send(test_pid, :repo_query)
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler_id) end)

      # Proves the handler sees this process's queries.
      Repo.aggregate(DailyThroughput, :count)
      assert_received :repo_query

      assert Throughput.daily_counts_by_board([], ~D[2026-11-01], ~D[2026-11-30]) == %{}
      refute_received :repo_query
    end
  end

  describe "earliest_completion_day/0" do
    test "returns nil when nothing has been completed", ctx do
      task_fixture(ctx.column)
      assert Throughput.earliest_completion_day() == nil
    end

    test "returns the UTC day of the earliest counted completion, ignoring goals", ctx do
      completed!(ctx.column, ~U[2026-01-01 10:00:00Z], %{type: :goal})
      completed!(ctx.column, ~U[2026-03-04 23:59:59Z])
      completed!(ctx.other_column, ~U[2026-05-01 10:00:00Z])

      assert Throughput.earliest_completion_day() == ~D[2026-03-04]
    end
  end
end

defmodule Kanban.Metrics.ThroughputRaceTest do
  @moduledoc """
  Runs refresh_days/2 against real, separate Postgres sessions: two
  overlapping refreshes, and a refresh racing a board delete.

  The test sandbox never commits, so a second session cannot see sandboxed
  rows. This module checks out unsandboxed connections and commits its
  fixtures for real, which is why it is not async. Its completions sit in
  January 2001, a window no other test uses, and `on_exit` deletes them.
  """
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Boards.Board
  alias Kanban.Boards.ContentLocks
  alias Kanban.Columns.Column
  alias Kanban.Metrics.DailyThroughput
  alias Kanban.Metrics.Throughput
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Workspaces.Workspace

  @from ~D[2001-01-01]
  @to ~D[2001-01-03]

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    uniq = System.unique_integer([:positive])
    # Registered before the first insert, so a setup that fails part-way
    # still deletes whatever it committed.
    on_exit(fn -> delete_committed(uniq) end)

    workspace =
      Repo.insert!(%Workspace{
        name: "Throughput race #{uniq}",
        slug: "throughput-race-#{uniq}",
        personal: true
      })

    boards =
      for suffix <- ["a", "b"] do
        board =
          Repo.insert!(%Board{
            name: "Throughput race #{uniq} #{suffix}",
            workspace_id: workspace.id
          })

        column = Repo.insert!(%Column{board_id: board.id, name: "Done", position: 0})

        for {completed_at, position} <-
              Enum.with_index([~U[2001-01-01 10:00:00Z], ~U[2001-01-02 10:00:00Z]]) do
          Repo.insert!(%Tasks.Task{
            title: "Throughput race task",
            column_id: column.id,
            position: position,
            type: :work,
            completed_at: completed_at
          })
        end

        board
      end

    %{boards: boards}
  end

  test "two overlapping refresh_days/2 calls for the same window leave one row per board and day",
       %{boards: boards} do
    holder = hold(fn -> {:ok, _written} = Throughput.refresh_days(@from, @to) end)

    second =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo, sandbox: false)
        Throughput.refresh_days(@from, @to)
      end)

    await_lock_waiters(1)
    send(holder.pid, :proceed)
    assert {:ok, _result} = Task.await(holder)
    assert {:ok, 4} = Task.await(second)

    board_ids = Enum.map(boards, & &1.id)

    assert window_rows(board_ids) ==
             Enum.sort(
               for board_id <- board_ids, day <- [~D[2001-01-01], ~D[2001-01-02]] do
                 {board_id, day, 1}
               end
             )
  end

  test "a board deleted while a refresh runs is skipped rather than failing the refresh",
       %{boards: [doomed, survivor]} do
    holder = hold(fn -> Repo.delete!(doomed) end)

    refresh =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo, sandbox: false)
        Throughput.refresh_days(@from, @to)
      end)

    await_lock_waiters(1)
    send(holder.pid, :proceed)
    assert {:ok, _result} = Task.await(holder)

    assert {:ok, 2} = Task.await(refresh)

    assert window_rows([doomed.id, survivor.id]) == [
             {survivor.id, ~D[2001-01-01], 1},
             {survivor.id, ~D[2001-01-02], 1}
           ]
  end

  # An import undone while its boards are refreshed: the undo locks the board
  # and what is on it, and only then deletes it with its stored rows.
  test "a refresh waits for a delete that holds the board without a deadlock",
       %{boards: [first, second]} do
    refreshes = [
      {first, fn -> Throughput.refresh_boards([first.id], @from, @to) end},
      {second, fn -> Throughput.refresh_days(@from, @to) end}
    ]

    assert {:ok, 4} = Throughput.refresh_days(@from, @to)

    for {board, refresh} <- refreshes do
      holder = hold(fn -> ContentLocks.lock([board.id]) end, fn -> Repo.delete!(board) end)

      waiting =
        Task.async(fn ->
          :ok = Sandbox.checkout(Repo, sandbox: false)
          refresh.()
        end)

      await_lock_waiters(1)
      send(holder.pid, :proceed)

      assert {:ok, %Board{}} = Task.await(holder)
      assert {:ok, 0} = Task.await(waiting)
      assert window_rows([board.id]) == []
    end
  end

  # A second session that runs `fun` inside a transaction, then holds the
  # transaction open until told to proceed, then runs `last` and commits. It
  # returns only once `fun` has run, so the holder has its locks before the
  # test starts the session that must wait on them: returning at once let that
  # session take the lock first under the partitioned suite's load, and nothing
  # ever waited.
  defp hold(fun, last \\ fn -> :ok end) do
    test = self()

    holder =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo, sandbox: false)

        Repo.transaction(fn ->
          fun.()
          send(test, {:held, self()})

          receive do
            :proceed -> last.()
          after
            5_000 -> Repo.rollback(:timeout)
          end
        end)
      end)

    holder_pid = holder.pid
    assert_receive {:held, ^holder_pid}, 5_000
    holder
  end

  defp window_rows(board_ids) do
    from(d in DailyThroughput,
      where: d.board_id in ^board_ids,
      order_by: [d.board_id, d.day],
      select: {d.board_id, d.day, d.completed_count}
    )
    |> Repo.all()
  end

  # Up to 30 s: on a loaded machine the second session can take longer than
  # the 5 s this used to allow to reach its lock wait. A match returns at once.
  defp await_lock_waiters(expected, attempts \\ 3_000)

  defp await_lock_waiters(expected, 0),
    do: flunk("expected #{expected} sessions waiting on a lock, saw #{lock_waiters()}")

  defp await_lock_waiters(expected, attempts) do
    if lock_waiters() == expected do
      :ok
    else
      Process.sleep(10)
      await_lock_waiters(expected, attempts - 1)
    end
  end

  defp lock_waiters do
    %{rows: [[count]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_stat_activity " <>
          "WHERE datname = current_database() AND wait_event_type = 'Lock'"
      )

    count
  end

  # Boards cascade to their columns, tasks and rollup rows.
  defp delete_committed(uniq) do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    prefix = "Throughput race #{uniq}"

    from(b in Board, where: like(b.name, ^"#{prefix}%")) |> Repo.delete_all()
    from(w in Workspace, where: w.name == ^prefix) |> Repo.delete_all()
  end
end
