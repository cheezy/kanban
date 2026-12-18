defmodule Kanban.AgentActivityStepEventsTest do
  # Not async: the telemetry handler is global and the PubSub refutes must
  # not see another test's board.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.Report
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskHistory

  @event [:kanban, :api, :agent_activity_recorded]
  @old_signal ~U[2020-01-01 00:00:00.000000Z]

  setup do
    owner = user_fixture()
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    task = task_fixture(cols["Ready"])

    {:ok, claimed, _hook} = Tasks.claim_next_task([], owner, board.id, task.identifier)

    {1, _} =
      from(t in Task, where: t.id == ^claimed.id)
      |> Repo.update_all(set: [last_signal_at: @old_signal])

    %{owner: owner, board: board, cols: cols, task: claimed, claim_id: claimed.claim_id}
  end

  defp fresh(task), do: Task |> where([t], t.id == ^task.id) |> preload(:column) |> Repo.one!()

  defp record(user, task, params, opts \\ []),
    do: user |> Scope.for_user() |> AgentActivity.record_events(task, params, opts)

  # Each task is read again first, as the views pass it.
  defp state_of(user, tasks) do
    tasks = Enum.map(tasks, &fresh/1)
    user |> Scope.for_user() |> AgentActivity.current_state(tasks)
  end

  defp listed(user, task) do
    task = fresh(task)
    user |> Scope.for_user() |> AgentActivity.list_for_task(task)
  end

  defp unclaim(task, user), do: task |> fresh() |> Tasks.unclaim_task(user, nil)

  defp history_count(task),
    do: TaskHistory |> where([h], h.task_id == ^task.id) |> Repo.aggregate(:count)

  defp steps(claim_id, events, extra \\ %{}),
    do: Map.merge(%{"claim_id" => claim_id, "events" => events}, extra)

  defp step(name, state, extra \\ %{}), do: Map.merge(%{"step" => name, "state" => state}, extra)

  defp rows(task),
    do: ActivityEvent |> where([e], e.task_id == ^task.id) |> order_by(:id) |> Repo.all()

  defp drain_mailbox do
    receive do
      _ -> drain_mailbox()
    after
      0 -> :ok
    end
  end

  describe "record_events/4 storing step events" do
    test "stores explorer started and finished as two live rows", ctx do
      params =
        steps(ctx.claim_id, [step("explorer", "started"), step("explorer", "finished")], %{
          "agent_name" => "Claude Opus",
          "client" => %{"plugin" => "stride", "version" => "1.96.0"}
        })

      assert {:ok, %{accepted: 2, directive: nil}} =
               record(ctx.owner, fresh(ctx.task), params)

      assert [started, finished] = rows(ctx.task)
      assert {started.step, started.state} == {"explorer", "started"}
      assert {finished.step, finished.state} == {"explorer", "finished"}

      for row <- [started, finished] do
        assert row.source == "live"
        assert row.board_id == ctx.board.id
        assert row.owner_id == ctx.owner.id
        assert row.agent_name == "Claude Opus"
        assert {row.client_plugin, row.client_version} == {"stride", "1.96.0"}
        assert row.reason == nil
        refute row.clock_skew
      end

      assert fresh(ctx.task).last_signal_at != @old_signal
    end

    test "stores the reason_code and never the reason text", ctx do
      event = step("planner", "skipped", %{"reason" => "small", "reason_code" => "ran_inline"})

      assert {:ok, _} = record(ctx.owner, fresh(ctx.task), steps(ctx.claim_id, [event]))
      assert [%{reason: nil, reason_code: "ran_inline"}] = rows(ctx.task)
    end

    test "a report mixing heartbeats and steps stores only the steps and counts all", ctx do
      events = [%{"step" => "heartbeat"}, step("claim", "finished"), %{"step" => "heartbeat"}]

      assert {:ok, %{accepted: 3}} =
               record(ctx.owner, fresh(ctx.task), steps(ctx.claim_id, events))

      assert [%{step: "claim"}] = rows(ctx.task)
    end

    test "a hook step, attempt or failed_command stores nothing", ctx do
      for event <- [
            step("after_doing", "failed"),
            step("reviewer", "failed", %{"attempt" => 1}),
            step("reviewer", "failed", %{"failed_command" => "mix test"})
          ] do
        assert {:error, {:invalid_event, _}} =
                 record(ctx.owner, fresh(ctx.task), steps(ctx.claim_id, [event]))
      end

      assert rows(ctx.task) == []
      assert fresh(ctx.task).last_signal_at == @old_signal
    end

    test "stores rows on a task in Review", ctx do
      {1, _} =
        from(t in Task, where: t.id == ^ctx.task.id)
        |> Repo.update_all(set: [column_id: ctx.cols["Review"].id])

      assert {:ok, _} =
               record(
                 ctx.owner,
                 fresh(ctx.task),
                 steps(ctx.claim_id, [step("review_gate", "started")])
               )

      assert [%{step: "review_gate"}] = rows(ctx.task)
    end
  end

  describe "record_events/4 refused step reports" do
    test "any 409 stores no row and extends nothing", ctx do
      task = fresh(ctx.task)
      events = [step("explorer", "started")]

      assert {:error, :not_claim_holder} =
               record(ctx.owner, task, steps(ctx.claim_id + 1, events))

      member = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, member, :modify, ctx.owner)

      assert {:error, :not_claim_holder} = record(member, task, steps(ctx.claim_id, events))

      assert {:error, :not_authorized_write} =
               record(user_fixture(), task, steps(ctx.claim_id, events))

      {1, _} =
        from(t in Task, where: t.id == ^task.id)
        |> Repo.update_all(set: [claim_expires_at: ~U[2020-01-01 00:00:00Z]])

      assert {:error, :claim_expired} =
               record(ctx.owner, fresh(task), steps(ctx.claim_id, events))

      assert fresh(ctx.task).last_signal_at == @old_signal

      # An unclaim clears last_signal_at, so only the rows are checked after it.
      {:ok, _} = unclaim(task, ctx.owner)

      assert {:error, :claim_released} =
               record(ctx.owner, fresh(task), steps(ctx.claim_id, events))

      assert rows(ctx.task) == []
    end

    test "A step report racing a reclaim stores no rows", ctx do
      stale = fresh(ctx.task)
      {:ok, _} = Tasks.unclaim_task(stale, ctx.owner, nil)
      {:ok, _again, _} = Tasks.claim_next_task([], ctx.owner, ctx.board.id, ctx.task.identifier)

      assert {:error, :not_claim_holder} =
               record(ctx.owner, stale, steps(ctx.claim_id, [step("explorer", "started")]))

      assert rows(ctx.task) == []
    end

    test "a claim ending between the check and the write rolls the rows back", ctx do
      stale = fresh(ctx.task)

      {1, _} =
        from(t in Task, where: t.id == ^stale.id)
        |> Repo.update_all(set: [assigned_to_id: nil, claimed_at: nil, status: :open])

      assert {:error, :claim_released} =
               record(ctx.owner, stale, steps(ctx.claim_id, [step("explorer", "started")]))

      assert rows(ctx.task) == []
    end
  end

  describe "record_events/4 clock skew" do
    setup do
      %{now: DateTime.truncate(DateTime.utc_now(), :second)}
    end

    defp at_event(offset_seconds, now) do
      at = now |> DateTime.add(offset_seconds, :second) |> DateTime.to_iso8601()
      step("explorer", "started", %{"at" => at})
    end

    test "keeps an at up to 5 minutes from the receive time, the bound included", ctx do
      events = [at_event(-300, ctx.now), at_event(300, ctx.now), at_event(-10, ctx.now)]

      assert {:ok, _} =
               record(ctx.owner, fresh(ctx.task), steps(ctx.claim_id, events), now: ctx.now)

      stored = rows(ctx.task)
      assert Enum.map(stored, & &1.clock_skew) == [false, false, false]

      assert Enum.map(stored, &DateTime.diff(&1.occurred_at, ctx.now)) == [-300, 300, -10]
    end

    test "stores the receive time with clock_skew for an at outside 5 minutes", ctx do
      events = [at_event(-301, ctx.now), at_event(3600, ctx.now), step("claim", "finished")]

      assert {:ok, _} =
               record(ctx.owner, fresh(ctx.task), steps(ctx.claim_id, events), now: ctx.now)

      assert [late, early, none] = rows(ctx.task)

      for row <- [late, early] do
        assert row.clock_skew
        assert DateTime.compare(row.occurred_at, ctx.now) == :eq
      end

      refute none.clock_skew
      assert DateTime.compare(none.occurred_at, ctx.now) == :eq
    end
  end

  describe "record_events/4 side effects of a stored step" do
    test "leaves updated_at unchanged and writes no history row", ctx do
      {1, _} =
        from(t in Task, where: t.id == ^ctx.task.id)
        |> Repo.update_all(set: [updated_at: ~N[2020-01-01 00:00:00]])

      history = history_count(ctx.task)

      assert {:ok, _} =
               record(
                 ctx.owner,
                 fresh(ctx.task),
                 steps(ctx.claim_id, [step("claim", "finished")])
               )

      assert fresh(ctx.task).updated_at == ~N[2020-01-01 00:00:00]

      assert history_count(ctx.task) ==
               history
    end

    test "A stored step broadcasts one agent_event refresh and a heartbeat none",
         ctx do
      drain_mailbox()
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")
      Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{ctx.board.id}")

      events = [step("explorer", "started"), step("explorer", "finished")]
      assert {:ok, _} = record(ctx.owner, fresh(ctx.task), steps(ctx.claim_id, events))

      task_id = ctx.task.id
      assert_receive {:agent_event, %{kind: :step, task_id: ^task_id}}
      refute_receive _, 100

      heartbeat = steps(ctx.claim_id, [%{"step" => "heartbeat"}])
      assert {:ok, _} = record(ctx.owner, fresh(ctx.task), heartbeat)
      refute_receive _, 100
    end

    test "a refused report broadcasts nothing", ctx do
      drain_mailbox()
      Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{ctx.board.id}")

      assert {:error, :not_claim_holder} =
               record(ctx.owner, fresh(ctx.task), steps(nil, [step("claim", "finished")]))

      refute_receive _, 100
    end

    test "emits agent_activity_recorded per step and state with no names", ctx do
      attach_telemetry([@event])

      events = [
        step("explorer", "started"),
        %{"step" => "heartbeat"},
        step("explorer", "started"),
        step("explorer", "finished")
      ]

      params = steps(ctx.claim_id, events, %{"agent_name" => "Secret Agent Name"})
      assert {:ok, %{accepted: 4}} = record(ctx.owner, fresh(ctx.task), params)

      assert_receive {:telemetry_event, @event, %{count: 2}, m1}
      assert m1 == %{step: :explorer, state: :started}
      assert_receive {:telemetry_event, @event, %{count: 1}, m2}
      assert m2 == %{step: :heartbeat, state: :none}
      assert_receive {:telemetry_event, @event, %{count: 1}, m3}
      assert m3 == %{step: :explorer, state: :finished}
      refute_receive {:telemetry_event, @event, _, _}
    end

    test "the telemetry tag maps cover every accepted step and state" do
      {steps, states} = AgentActivity.telemetry_tag_keys()

      assert Enum.sort(steps) == Enum.sort(["heartbeat" | Report.accepted_steps()])

      assert Enum.sort(states, &(to_string(&1) <= to_string(&2))) ==
               Enum.sort([nil | ActivityEvent.states()], &(to_string(&1) <= to_string(&2)))
    end
  end

  describe "current_state/2" do
    test "returns the current step and its start time", ctx do
      events = [
        step("explorer", "started"),
        step("explorer", "finished"),
        step("planner", "started")
      ]

      assert {:ok, _} = record(ctx.owner, fresh(ctx.task), steps(ctx.claim_id, events))

      assert %{} =
               state = state_of(ctx.owner, [ctx.task])

      assert %{step: "planner", step_started_at: %DateTime{}} = state[ctx.task.id]
    end

    test "a held task with no events maps to a nil step; an unheld task is left out", ctx do
      free = task_fixture(ctx.cols["Ready"])

      state = state_of(ctx.owner, [ctx.task, free])

      assert state == %{ctx.task.id => %{step: nil, step_started_at: nil}}
    end

    test "ignores the events of an earlier claim", ctx do
      assert {:ok, _} =
               record(
                 ctx.owner,
                 fresh(ctx.task),
                 steps(ctx.claim_id, [step("explorer", "started")])
               )

      {:ok, _} = unclaim(ctx.task, ctx.owner)
      {:ok, _again, _} = Tasks.claim_next_task([], ctx.owner, ctx.board.id, ctx.task.identifier)

      state = state_of(ctx.owner, [ctx.task])
      assert state[ctx.task.id] == %{step: nil, step_started_at: nil}
    end

    test "ignores an earlier claim's events beside a task claimed before it", ctx do
      # ctx.task was claimed first, so the events query reaches back to its
      # claim; only the per-task claim time leaves out other's earlier claim.
      other = task_fixture(ctx.cols["Ready"])
      {:ok, held, _} = Tasks.claim_next_task([], ctx.owner, ctx.board.id, other.identifier)

      assert {:ok, _} =
               record(ctx.owner, fresh(held), steps(held.claim_id, [step("explorer", "started")]))

      {:ok, _} = unclaim(held, ctx.owner)
      {:ok, _again, _} = Tasks.claim_next_task([], ctx.owner, ctx.board.id, other.identifier)

      state = state_of(ctx.owner, [ctx.task, other])

      assert state[other.id] == %{step: nil, step_started_at: nil}
      assert Map.has_key?(state, ctx.task.id)
    end

    test "leaves out a task on a board the user cannot read", ctx do
      assert state_of(user_fixture(), [ctx.task]) == %{}
      assert state_of(ctx.owner, []) == %{}
    end
  end

  describe "list_for_task/2" do
    test "lists the task's events oldest first", ctx do
      events = [step("claim", "finished"), step("explorer", "started")]
      assert {:ok, _} = record(ctx.owner, fresh(ctx.task), steps(ctx.claim_id, events))

      assert [%ActivityEvent{step: "claim"}, %ActivityEvent{step: "explorer"}] =
               listed(ctx.owner, ctx.task)
    end

    test "is empty for a user who cannot read the board", ctx do
      assert {:ok, _} =
               record(
                 ctx.owner,
                 fresh(ctx.task),
                 steps(ctx.claim_id, [step("claim", "finished")])
               )

      assert listed(user_fixture(), ctx.task) == []
    end
  end
end
