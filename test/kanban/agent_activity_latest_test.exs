defmodule Kanban.AgentActivityLatestTest do
  @moduledoc "The scope, limit and query of AgentActivity.list_latest/2 (W3340)."
  use Kanban.DataCase, async: true

  import Ecto.Query, only: [where: 3]
  import Kanban.AccountsFixtures
  import Kanban.AgentActivityFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.Agents
  alias Kanban.Agents.LatestActivity
  alias Kanban.Agents.LiveRoster
  alias Kanban.Columns
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim

  @agent "Claude Opus 5.6"

  setup do
    owner = user_fixture()

    Map.merge(
      %{owner: owner, scope: Scope.for_user(owner), now: DateTime.utc_now()},
      board(owner)
    )
  end

  defp board(owner) do
    board = ai_optimized_board_fixture(owner)
    %{board: board, cols: board |> Columns.list_columns() |> Map.new(&{&1.name, &1})}
  end

  # A user with a board of their own.
  defp stranger do
    user = user_fixture()
    Map.merge(%{owner: user, scope: Scope.for_user(user)}, board(user))
  end

  defp hold(ctx), do: ctx.cols["Doing"] |> task_fixture() |> claim_task_fixture(@agent, ctx.owner)

  # A listed event, `seconds` before now; the fixture's default is a skipped one.
  defp event(task, now, seconds, attrs \\ %{}) do
    attrs =
      Enum.into(attrs, %{
        step: "planner",
        state: "started",
        reason: nil,
        reason_code: nil,
        occurred_at: DateTime.add(now, -seconds, :second)
      })

    activity_event_fixture(task, attrs)
  end

  defp ids(rows), do: Enum.map(rows, & &1.id)
  defp latest(scope, opts \\ []), do: scope |> AgentActivity.list_latest(opts) |> ids()

  defp query_count(fun) do
    attach_telemetry([:kanban, :repo, :query])
    fun.()
    count_queries(0)
  end

  defp count_queries(count) do
    receive do
      {:telemetry_event, [:kanban, :repo, :query], _measurements, _metadata} ->
        count_queries(count + 1)
    after
      0 -> count
    end
  end

  describe "list_latest/2 access" do
    test "list_latest/2 leaves out events of a board the user cannot read", ctx do
      own = ctx |> hold() |> event(ctx.now, 60)
      other = stranger()
      foreign = hold(other)
      for seconds <- 1..3, do: event(foreign, ctx.now, seconds)

      # The newer foreign events never use up the limit either.
      assert latest(ctx.scope, limit: 1) == [own.id]
      assert latest(ctx.scope) == [own.id]
      assert latest(ctx.scope, board_id: other.board.id) == []
    end

    test "list_latest/2 for a scope with no user runs no query", ctx do
      ctx |> hold() |> event(ctx.now, 1)

      assert query_count(fn -> assert latest(%Scope{user: nil}) == [] end) == 0
    end

    test "list_latest/2 runs one query however many boards", ctx do
      first = ctx |> hold() |> event(ctx.now, 1)
      second = %{ctx | cols: board(ctx.owner).cols} |> hold() |> event(ctx.now, 2)
      third = %{ctx | cols: board(ctx.owner).cols} |> hold() |> event(ctx.now, 3)

      assert query_count(fn ->
               assert latest(ctx.scope) == [first.id, second.id, third.id]
             end) == 1
    end

    test "a task moved to another board is read by its current board", ctx do
      task = hold(ctx)
      moved = event(task, ctx.now, 1)
      other = stranger()

      task |> Ecto.Changeset.change(column_id: other.cols["Doing"].id) |> Repo.update!()

      # The stored event still names the old board.
      assert Repo.get!(ActivityEvent, moved.id).board_id == ctx.board.id
      assert latest(ctx.scope) == []
      assert latest(other.scope) == [moved.id]
      assert latest(other.scope, board_id: other.board.id) == [moved.id]
      assert latest(other.scope, board_id: ctx.board.id) == []
    end

    test "a deleted task's events are gone with it", ctx do
      gone = hold(ctx)
      kept = ctx |> hold() |> event(ctx.now, 2)
      event(gone, ctx.now, 1)

      Repo.delete!(gone)

      assert latest(ctx.scope) == [kept.id]
    end
  end

  describe "list_latest/2 rows" do
    test "are the newest across tasks, whichever tasks they are on", ctx do
      [busy, quiet, old] = for _ <- 1..3, do: hold(ctx)
      e1 = event(busy, ctx.now, 1)
      e2 = event(busy, ctx.now, 2)
      e3 = event(quiet, ctx.now, 3)
      e4 = event(busy, ctx.now, 4)
      e5 = event(old, ctx.now, 5)

      assert latest(ctx.scope) == [e1.id, e2.id, e3.id, e4.id, e5.id]
      assert latest(ctx.scope, limit: 2) == [e1.id, e2.id]
      assert latest(ctx.scope, limit: 4) == [e1.id, e2.id, e3.id, e4.id]
    end

    test "at the same microsecond come highest id first", ctx do
      [a, b] = for _ <- 1..2, do: hold(ctx)
      events = for task <- [a, b, a, b], do: event(task, ctx.now, 1)
      expected = events |> ids() |> Enum.sort(:desc)

      assert latest(ctx.scope) == expected
      assert latest(ctx.scope, limit: 2) == Enum.take(expected, 2)
    end

    test "are narrowed to one board by board_id", ctx do
      other = board(ctx.owner)
      here = ctx |> hold() |> event(ctx.now, 2)
      there = %{ctx | cols: other.cols} |> hold() |> event(ctx.now, 1)

      assert latest(ctx.scope) == [there.id, here.id]
      assert latest(ctx.scope, board_id: nil) == [there.id, here.id]
      assert latest(ctx.scope, board_id: ctx.board.id) == [here.id]
      assert latest(ctx.scope, board_id: other.board.id) == [there.id]
    end

    test "a board_id that is not an id raises instead of reading every board", ctx do
      assert_raise FunctionClauseError, fn -> latest(ctx.scope, board_id: "all") end
    end

    test "are at most read_limit/0 and at least 1, whatever limit is asked for", ctx do
      task = hold(ctx)
      most = LatestActivity.read_limit()
      assert most == 2 * LatestActivity.limit()
      for seconds <- 1..(most + 2), do: event(task, ctx.now, seconds)

      for {limit, count} <-
            [{nil, most}, {1000, most}, {most + 1, most}, {most, most}] ++
              [{1, 1}, {0, 1}, {-5, 1}] do
        assert length(latest(ctx.scope, limit: limit)) == count
      end

      assert length(latest(ctx.scope)) == most
    end

    test "leave out skipped, claim and complete steps, which use up no limit", ctx do
      task = hold(ctx)
      listed = event(task, ctx.now, 60)
      event(task, ctx.now, 3, %{step: "claim", state: "finished"})
      event(task, ctx.now, 2, %{state: "skipped"})
      event(task, ctx.now, 1, %{step: "complete", state: "finished"})

      assert latest(ctx.scope, limit: 1) == [listed.id]
    end

    test "carry the task and the redacted command, and no reason text", ctx do
      task = hold(ctx)

      failed =
        event(task, ctx.now, 1, %{
          step: "after_doing",
          state: "failed",
          attempt: 2,
          duration_ms: 900,
          reason: "a reason",
          failed_command: "mix credo --strict"
        })

      assert AgentActivity.list_latest(ctx.scope) == [
               %{
                 id: failed.id,
                 task_id: task.id,
                 identifier: task.identifier,
                 title: task.title,
                 claimed_by_agent: @agent,
                 assigned_to_id: ctx.owner.id,
                 agent_name: nil,
                 owner_id: nil,
                 step: "after_doing",
                 state: "failed",
                 attempt: 2,
                 duration_ms: 900,
                 reason_code: nil,
                 failed_command: "mix credo --strict",
                 source: "live",
                 occurred_at: failed.occurred_at
               }
             ]
    end

    test "list_latest/2 includes an after_goal outcome with its goal", ctx do
      goal = task_fixture(ctx.cols["Doing"], %{type: :goal, title: "Ship it"})

      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(goal, "after_goal", %{"exit_code" => 0})

      assert [%{step: "after_goal", state: "finished", title: "Ship it"} = row] =
               AgentActivity.list_latest(ctx.scope)

      assert {row.task_id, row.identifier} == {goal.id, goal.identifier}
    end
  end

  describe "Agents.latest_activity/3" do
    test "merges the stored events with the loaded tasks' moments in one query", ctx do
      task = hold(ctx)
      event = event(task, ctx.now, -5)
      silent = hold(ctx)
      tasks = LiveRoster.fetch(ctx.scope).roster_tasks

      assert query_count(fn ->
               assert ctx.scope |> Agents.latest_activity(tasks) |> ids() ==
                        [{:event, event.id}, {:claim, silent.id}, {:claim, task.id}]
             end) == 1
    end

    test "at the cap, reads the older event that takes the place of a reordered one", ctx do
      %{now: now} = ctx
      base = now |> DateTime.add(-60) |> DateTime.truncate(:second)
      at = fn seconds -> DateTime.add(base, round(seconds * 1000), :millisecond) end
      [done, other] = [hold(ctx), hold(ctx)]

      claimed_at = DateTime.add(base, -60)
      Repo.update_all(Task, set: [needs_review: false, claimed_at: claimed_at])
      Task |> where([t], t.id == ^done.id) |> Repo.update_all(set: [completed_at: base])

      newer = for n <- 9..1//-1, do: event(other, now, 0, %{occurred_at: at.(10 + n)}).id
      older = event(other, now, 0, %{occurred_at: at.(0.9)})

      payload = %{step: "after_doing", state: "finished", source: "result_payload"}
      event(done, now, 0, Map.put(payload, :occurred_at, at.(1.4)))

      # The payload's outcome sorts below the completion, so the older event is
      # the tenth entry, though ten events have a newer stored time.
      tasks = LiveRoster.fetch(ctx.scope).roster_tasks

      assert ctx.scope |> Agents.latest_activity(tasks) |> ids() |> Enum.take(-2) ==
               [{:event, List.last(newer)}, {:event, older.id}]
    end

    test "lists a claim above another task's event from earlier in its second", ctx do
      [busy, claimed] = [hold(ctx), hold(ctx)]
      second = ctx.now |> DateTime.add(-60) |> DateTime.truncate(:second)
      recorded = DateTime.add(second, 700, :millisecond)
      event = event(busy, ctx.now, 0, %{occurred_at: DateTime.add(second, 100, :millisecond)})

      Task |> where([t], t.id == ^claimed.id) |> Repo.update_all(set: [claimed_at: second])
      Task |> where([t], t.id == ^busy.id) |> Repo.update_all(set: [claimed_at: nil])

      {:ok, _id} = TaskClaim.record(claimed.id, recorded)

      tasks = LiveRoster.fetch(ctx.scope).roster_tasks

      assert [%{kind: :claim, at: ^second, task_id: id}, %{id: {:event, event_id}}] =
               Agents.latest_activity(ctx.scope, tasks)

      assert {id, event_id} == {claimed.id, event.id}
    end

    test "passes its options to the read", ctx do
      ctx |> hold() |> event(ctx.now, 1)
      other = board(ctx.owner)

      assert Agents.latest_activity(ctx.scope, [], board_id: other.board.id) == []
    end
  end
end
