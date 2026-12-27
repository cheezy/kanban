defmodule Kanban.Agents.LatestSignalsTest do
  @moduledoc """
  The last signals an open page reads before it calls an agent Quiet, Silent or Stuck
  (D541).
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.AgentSessionsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Agents.LatestSignals
  alias Kanban.Agents.LiveRoster
  alias Kanban.Agents.Queries
  alias Kanban.Columns
  alias Kanban.Tasks.Task

  @now ~U[2026-06-01 12:00:00.000000Z]

  # What a page holds of one task, claimed three hours ago with its last signal
  # `seconds` ago.
  defp sets(seconds, attrs \\ %{}) do
    task =
      Map.merge(
        %{
          id: 1,
          column: %{name: "Doing"},
          claimed_at: DateTime.add(@now, -3, :hour),
          last_signal_at: DateTime.add(@now, -seconds, :second),
          claim_expires_at: DateTime.add(@now, 1, :hour),
          completed_at: nil,
          reviewed_at: nil,
          user_wait_kind: nil,
          user_wait_started_at: nil
        },
        attrs
      )

    %{LiveRoster.empty() | roster_tasks: [task], claims: %{1 => %{}}}
  end

  defp due?(sets), do: LatestSignals.due(sets, @now).tasks == [1]

  describe "due/2" do
    test "tick: a signal exactly at the limit follows the guide" do
      # Quiet from exactly 2 minutes, and read from one tick and a second before.
      assert due?(sets(120))
      assert due?(sets(104))
      refute due?(sets(103))
    end

    test "a Quiet, a Silent and a Quiet task in Review are due" do
      assert due?(sets(29 * 60))
      assert due?(sets(31 * 60))
      assert due?(sets(31 * 60, %{column: %{name: "Review"}}))
    end

    test "a claim with no heartbeat known is due, as its first one gives it a light" do
      assert due?(sets(0, %{claimed_at: @now, last_signal_at: @now}))
      assert due?(sets(0, %{last_signal_at: nil}))
    end

    test "a wait for the user is due once its last signal is old" do
      wait = %{user_wait_kind: :question, user_wait_started_at: @now}

      assert due?(sets(120, wait))
      refute due?(sets(60, wait))
    end

    test "a session is due one tick before it goes Silent" do
      session = &%{id: 7, last_signal_at: DateTime.add(@now, -&1, :second)}
      due = &LatestSignals.due(%{LiveRoster.empty() | sessions: [session.(&1)]}, @now).sessions

      assert due.(30 * 60) == [7]
      assert due.(30 * 60 - 16) == [7]
      assert due.(30 * 60 - 17) == []
    end

    test "a completed task and one nobody holds are not due" do
      refute due?(sets(31 * 60, %{column: %{name: "Review"}, completed_at: @now}))
      refute due?(%{sets(31 * 60) | claims: %{}})
      assert LatestSignals.due(LiveRoster.empty()) == %{tasks: [], sessions: []}
    end
  end

  describe "read/2 and LiveRoster.put_signals/2" do
    setup do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)
      doing = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Doing"))
      task = doing |> task_fixture() |> claim_task_fixture("Claude", owner)
      %{scope: Scope.for_user(owner), task: task, board: board}
    end

    defp set(task, attrs),
      do: Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: attrs)

    test "the latest signal, claim expiry and wait replace older ones only", ctx do
      now = DateTime.utc_now()
      old = DateTime.add(now, -40, :minute)
      set(ctx.task, claimed_at: now |> DateTime.add(-3, :hour) |> DateTime.truncate(:second))
      set(ctx.task, last_signal_at: old)
      sets = LiveRoster.fetch(ctx.scope)

      expires = now |> DateTime.add(1, :hour) |> DateTime.truncate(:second)
      started = DateTime.truncate(now, :second)

      set(ctx.task,
        last_signal_at: now,
        claim_expires_at: expires,
        user_wait_kind: :question,
        user_wait_started_at: started
      )

      # Both sets of a page hold the task, and it is read once.
      signals = LatestSignals.read(ctx.scope, [sets, sets])
      assert %{sessions: none} = signals
      assert none == %{}
      assert Map.keys(signals.tasks) == [ctx.task.id]

      assert %{roster_tasks: [task]} = new = LiveRoster.put_signals(sets, signals)
      assert task.last_signal_at == now
      assert task.claim_expires_at == expires
      assert task.user_wait_kind == :question
      assert DateTime.compare(task.user_wait_started_at, started) == :eq

      signal = signals.tasks[ctx.task.id]
      put = &LiveRoster.put_signals(&1, %{tasks: &2, sessions: %{}})
      assert put.(new, %{ctx.task.id => %{signal | last_signal_at: old}}) == new
      assert put.(sets, %{}) == sets
      assert put.(sets, %{0 => signal}) == sets
    end

    test "a session follows the row read, and a new one is not added", ctx do
      token = session_token_fixture(ctx.scope.user, ctx.board)
      old = DateTime.add(DateTime.utc_now(), -31, :minute)
      session = live_session_fixture(token)
      other = live_session_fixture(token)
      sets = %{LiveRoster.empty() | sessions: [%{session | last_signal_at: old}]}

      assert %{sessions: read} = signals = LatestSignals.read(ctx.scope, [sets])
      assert MapSet.new(read, fn {id, _row} -> id end) == MapSet.new([session.id, other.id])

      assert [%{id: id, last_signal_at: at}] = LiveRoster.put_signals(sets, signals).sessions
      assert {id, at} == {session.id, session.last_signal_at}

      stranger = Scope.for_user(user_fixture())
      assert LatestSignals.read(stranger, [sets]).sessions == %{}
    end

    test "a task the viewer cannot see, or without a signal, gives nothing", ctx do
      ids = [ctx.task.id]
      assert %{} = found = Queries.fetch_signals(ctx.scope, ids)
      assert Map.keys(found) == ids

      stranger = Scope.for_user(user_fixture())
      assert Queries.fetch_signals(stranger, ids) == %{}

      set(ctx.task, last_signal_at: nil)
      assert Queries.fetch_signals(ctx.scope, ids) == %{}
    end
  end
end
