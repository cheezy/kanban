defmodule Kanban.AgentActivity.ClaimLimitsTest do
  @moduledoc """
  How many events one claim stores and how many alerts one of its hooks may cause.
  `Kanban.AgentActivityFollowNotificationsTest` covers the alerts followers get,
  and `Kanban.AgentActivity.ClaimLimitsRaceTest` races real connections.
  """
  # Not async: one test attaches a telemetry handler to the repo's queries.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.ClaimLimits
  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskHistory

  @max ClaimLimits.max_stored_events()
  @failed %{"exit_code" => 1, "output" => "boom", "duration_ms" => 1}

  setup do
    owner = user_fixture()
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    ctx = %{owner: owner, board: board, task: task_fixture(cols["Ready"])}

    claim(ctx)
  end

  defp claim(ctx) do
    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], ctx.owner, ctx.board.id, ctx.task.identifier)

    Map.merge(ctx, %{task: claimed, claim_id: claimed.claim_id})
  end

  defp fresh(task), do: Task |> where(id: ^task.id) |> preload(:column) |> Repo.one!()

  defp report(ctx, events) do
    params = %{"claim_id" => ctx.claim_id, "events" => events}
    ctx.owner |> Scope.for_user() |> AgentActivity.record_events(fresh(ctx.task), params)
  end

  defp step(step, extra \\ %{}), do: Map.merge(%{"step" => step, "state" => "started"}, extra)

  defp events(task), do: ActivityEvent |> where(task_id: ^task.id) |> order_by(:id)
  defp stored(task), do: task |> events() |> Repo.aggregate(:count)
  defp steps(task), do: task |> events() |> select([e], e.step) |> Repo.all()

  # Rows as live reports of `ctx`'s claim stored them, `count` of them.
  defp seed(ctx, count, attrs \\ %{}) do
    now = DateTime.utc_now()

    row =
      Map.merge(
        %{
          task_id: ctx.task.id,
          board_id: ctx.board.id,
          step: "explorer",
          state: "started",
          source: "live",
          occurred_at: now,
          inserted_at: now
        },
        attrs
      )

    Repo.insert_all(ActivityEvent, List.duplicate(row, count))
  end

  defp clear_signal(task, fields),
    do: Task |> where(id: ^task.id) |> Repo.update_all(set: fields)

  describe "the events one claim stores" do
    test "the limits are 2,000 events and 5 alerts" do
      assert {ClaimLimits.max_stored_events(), ClaimLimits.max_hook_alerts()} == {2_000, 5}
    end

    test "step events past the claim's limit are accepted but not stored", ctx do
      seed(ctx, @max)
      Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{ctx.board.id}")

      assert report(ctx, [step("planner"), step("implementation")]) ==
               {:ok, %{accepted: 2, directive: nil}}

      assert stored(ctx.task) == @max
      refute_received {:agent_activity, _payload}
    end

    test "a report that crosses the limit stores events only up to it", ctx do
      seed(ctx, @max - 2)
      events = Enum.map(~w(planner implementation reviewer), &step/1)

      assert {:ok, %{accepted: 3}} = report(ctx, events)
      assert ctx.task |> steps() |> Enum.take(-2) == ["planner", "implementation"]
      assert stored(ctx.task) == @max
    end

    test "a claim already past the limit stores nothing more", ctx do
      seed(ctx, @max + 1)

      assert {:ok, %{accepted: 1}} = report(ctx, [step("planner")])
      assert stored(ctx.task) == @max + 1
    end

    test "a heartbeat past the limit still keeps the claim", ctx do
      seed(ctx, @max)
      soon = DateTime.utc_now(:second) |> DateTime.add(60)
      clear_signal(ctx.task, claim_expires_at: soon, last_signal_at: nil)

      assert {:ok, %{accepted: 1}} = report(ctx, [%{"step" => "heartbeat"}])

      task = fresh(ctx.task)
      assert DateTime.diff(task.claim_expires_at, soon) > 50 * 60
      assert task.last_signal_at
    end

    test "a step past the limit still keeps the claim", ctx do
      seed(ctx, @max)
      soon = DateTime.utc_now(:second) |> DateTime.add(60)
      clear_signal(ctx.task, claim_expires_at: soon, last_signal_at: nil)

      assert {:ok, %{accepted: 1}} = report(ctx, [step("planner")])

      task = fresh(ctx.task)
      assert DateTime.diff(task.claim_expires_at, soon) > 50 * 60
      assert task.last_signal_at
    end

    test "two reports at the limit do not store more than it", ctx do
      seed(ctx, @max - 1)
      test_pid = self()
      handler = "claim-limit-order-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        handler,
        [:kanban, :repo, :query],
        fn _event, _measurements, %{query: query}, _config -> send(test_pid, {:query, query}) end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      results =
        ["planner", "reviewer"]
        |> Enum.map(&Elixir.Task.async(fn -> report(ctx, [step(&1)]) end))
        |> Elixir.Task.await_many()

      :telemetry.detach(handler)

      assert Enum.all?(results, &match?({:ok, %{accepted: 1}}, &1))
      assert stored(ctx.task) == @max

      # The sandbox runs the two in turn. What keeps them apart on two connections
      # is that each counts only after its update has locked the task's row.
      kinds = query_kinds()
      assert Enum.count(kinds, &(&1 == :count)) == 2
      assert Enum.dedup(kinds) == [:lock, :count, :lock, :count]
    end

    test "a new claim stores its own events", ctx do
      # Within the allowed clock skew of the new claim, so only the server's time
      # tells the two claims' events apart.
      minute_ago = DateTime.add(DateTime.utc_now(), -60)
      seed(ctx, @max, %{occurred_at: minute_ago, inserted_at: minute_ago})
      {:ok, _} = ctx.task |> fresh() |> Tasks.unclaim_task(ctx.owner, nil)
      ctx = claim(ctx)

      assert {:ok, %{accepted: 1}} = report(ctx, [step("planner")])
      assert stored(ctx.task) == @max + 1
    end

    test "a time the agent sends from before its claim does not hide an event", ctx do
      seed(ctx, @max - 1)
      before_claim = DateTime.utc_now() |> DateTime.add(-240) |> DateTime.to_iso8601()

      assert {:ok, _} = report(ctx, [step("planner", %{"at" => before_claim})])
      assert {:ok, _} = report(ctx, [step("reviewer")])
      assert ctx.task |> steps() |> List.last() == "planner"
      assert stored(ctx.task) == @max
    end

    test "another task's events do not count", ctx do
      other = task_fixture(ctx.task.column)
      seed(%{ctx | task: other}, @max)

      assert {:ok, _} = report(ctx, [step("planner")])
      assert stored(ctx.task) == 1
    end

    test "an outcome from a result payload is not stored past the limit", ctx do
      seed(ctx, @max - 1)

      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(ctx.task, "after_doing", @failed)

      assert {:ok, :skipped} =
               AgentActivity.record_result_outcome(ctx.task, "before_review", @failed)

      assert stored(ctx.task) == @max
    end

    test "a wait past the limit is still kept on the task and in no history", ctx do
      seed(ctx, @max)
      history = Repo.aggregate(TaskHistory, :count)

      assert {:ok, %{accepted: 1}} = report(ctx, [step("user_wait", %{"kind" => "question"})])
      assert fresh(ctx.task).user_wait_kind == :question
      assert Repo.aggregate(TaskHistory, :count) == history
    end
  end

  describe "fitting/2 and full?/1" do
    test "a task that was never claimed is never full" do
      refute ClaimLimits.full?(nil)
    end

    test "a claim is full from its last event on", ctx do
      seed(ctx, @max - 1)
      refute ClaimLimits.full?(ctx.claim_id)
      assert ClaimLimits.fitting([:first, :second], ctx.claim_id) == [:first]

      seed(ctx, 1)
      assert ClaimLimits.full?(ctx.claim_id)
      assert ClaimLimits.fitting([], ctx.claim_id) == []
    end
  end

  describe "alert?/2" do
    defp failed(ctx, attempt) do
      {1, [event]} =
        Repo.insert_all(
          ActivityEvent,
          [
            %{
              task_id: ctx.task.id,
              board_id: ctx.board.id,
              step: "after_doing",
              state: "failed",
              source: "live",
              attempt: attempt,
              occurred_at: DateTime.utc_now(),
              inserted_at: DateTime.utc_now()
            }
          ],
          returning: true
        )

      event
    end

    test "answers for an event as it was when it was stored", ctx do
      events = for attempt <- [nil, 2, 3, 4, 5, 6], do: failed(ctx, attempt)

      assert Enum.map(events, &ClaimLimits.alert?(ctx.claim_id, &1)) ==
               [true, true, true, true, true, false]
    end

    test "an attempt sent again is one attempt, and no number is the first", ctx do
      for attempt <- [nil, 1, 1, 2, 2, 3, 4], do: failed(ctx, attempt)

      assert ClaimLimits.alert?(ctx.claim_id, failed(ctx, 5))
      refute ClaimLimits.alert?(ctx.claim_id, failed(ctx, 6))
    end

    test "another hook and an attempt that did not fail do not count", ctx do
      seed(ctx, 1, %{step: "before_review", state: "failed", attempt: 7})
      seed(ctx, 1, %{step: "after_doing", state: "finished", attempt: 8})
      for attempt <- 1..4, do: failed(ctx, attempt)

      assert ClaimLimits.alert?(ctx.claim_id, failed(ctx, 5))
    end

    test "an outcome that is no stored event is within the limit", ctx do
      for attempt <- 1..6, do: failed(ctx, attempt)

      assert ClaimLimits.alert?(ctx.claim_id, %{step: "after_doing", attempt: 7})
    end
  end

  # The row lock and the count of each report, in the order they ran.
  defp query_kinds do
    receive do
      {:query, "UPDATE \"tasks\"" <> _} -> [:lock | query_kinds()]
      {:query, "SELECT count(" <> _} -> [:count | query_kinds()]
      {:query, _other} -> query_kinds()
    after
      0 -> []
    end
  end
end
