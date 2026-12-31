defmodule Kanban.AgentActivityBroadcastTest do
  @moduledoc """
  The `{:agent_activity, payload}` broadcast of a stored step or hook outcome
  (W3292) and what its payload holds.
  """
  # Not async: the query counter and the telemetry handler are global.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.AgentActivityFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.Agents.LatestActivity
  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias Kanban.Telemetry.AfterCommit

  @agent "Claude Opus 5.5"
  @payload_keys ~w(agent_name assigned_to_id attempt board_id claimed_by_agent client_plugin
                   client_version duration_ms failed_command id identifier inserted_at name occurred_at
                   owner_id owner_key reason reason_code signal source state step task_id title)a

  setup do
    owner = user_fixture()
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    ctx = %{owner: owner, board: board, cols: cols}
    task = claim(ctx, @agent)

    Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{board.id}")
    Map.put(ctx, :task, task)
  end

  defp claim(ctx, agent) do
    task = task_fixture(ctx.cols["Ready"])

    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], ctx.owner, ctx.board.id, task.identifier, agent)

    claimed
  end

  defp fresh(task), do: Task |> where([t], t.id == ^task.id) |> preload(:column) |> Repo.one!()

  defp report(ctx, task, events) do
    params = %{"claim_id" => task.claim_id, "agent_name" => @agent, "events" => events}
    ctx.owner |> Scope.for_user() |> AgentActivity.record_events(fresh(task), params)
  end

  defp step(name, state, extra \\ %{}), do: Map.merge(%{"step" => name, "state" => state}, extra)

  # Built at run time so no token-shaped literal sits in the source.
  defp stride_token, do: "stride_" <> "dev_" <> String.duplicate("Ab1", 12)

  # Every broadcast payload so far; the broadcast is done when the write returns.
  defp payloads do
    receive do
      {:agent_activity, payload} -> [payload | payloads()]
    after
      0 -> []
    end
  end

  defp stored_ids(task) do
    ActivityEvent
    |> where([e], e.task_id == ^task.id)
    |> order_by(:id)
    |> select([e], e.id)
    |> Repo.all()
  end

  describe "a live report" do
    test "Storing a step event broadcasts agent_activity on the board topic", ctx do
      assert {:ok, _} = report(ctx, ctx.task, [step("explorer", "started")])

      assert [payload] = payloads()
      assert payload.task_id == ctx.task.id
      assert payload.board_id == ctx.board.id
      assert [payload.id] == stored_ids(ctx.task)
      assert {payload.name, payload.owner_key} == {@agent, to_string(ctx.owner.id)}
      assert {payload.step, payload.state, payload.source} == {"explorer", "started", "live"}
      assert payload |> Map.keys() |> Enum.sort() == @payload_keys
    end

    test "A heartbeat broadcasts no agent_activity", ctx do
      assert {:ok, _} = report(ctx, ctx.task, [%{"step" => "heartbeat"}])

      assert payloads() == []
    end

    test "a heartbeat beside a step broadcasts the step alone", ctx do
      events = [%{"step" => "heartbeat"}, step("planner", "started"), %{"step" => "heartbeat"}]
      assert {:ok, _} = report(ctx, ctx.task, events)

      assert [%{step: "planner"}] = payloads()
    end

    test "carries the signal the report moved", ctx do
      assert {:ok, _} = report(ctx, ctx.task, [step("planner", "started")])

      task = fresh(ctx.task)
      assert [%{signal: signal}] = payloads()
      assert DateTime.compare(signal.last_signal_at, task.last_signal_at) == :eq
      assert DateTime.compare(signal.claim_expires_at, task.claim_expires_at) == :eq
    end

    test "a refused report broadcasts nothing", ctx do
      assert {:error, _} = report(ctx, ctx.task, [step("no_such_step", "started")])
      assert {:error, _} = report(ctx, %{ctx.task | claim_id: 0}, [step("planner", "started")])

      assert payloads() == []
    end

    test "reaches only the task's own board", ctx do
      other = ai_optimized_board_fixture(ctx.owner)
      Phoenix.PubSub.unsubscribe(Kanban.PubSub, "agents:#{ctx.board.id}")
      Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{other.id}")

      assert {:ok, _} = report(ctx, ctx.task, [step("planner", "started")])

      assert payloads() == []
    end

    test "names the parent agent for a subagent's claim", ctx do
      task = claim(ctx, "#{@agent} (task-runner)")
      assert {:ok, _} = report(ctx, task, [step("planner", "started")])

      assert [%{name: @agent}] = payloads()
    end
  end

  describe "the failing command" do
    test "The payload holds the redacted failing command and no output key", ctx do
      token = stride_token()

      event =
        step("after_doing", "failed", %{
          "attempt" => 1,
          "failed_command" => "deploy --token #{token}"
        })

      assert {:ok, _} = report(ctx, ctx.task, [event])

      assert [payload] = payloads()
      assert payload.failed_command =~ "[redacted: stride_token]"
      refute inspect(payload) =~ token
      refute Map.has_key?(payload, :output)
    end

    test "a hook result's output never reaches the payload", ctx do
      token = stride_token()

      result = %{
        "exit_code" => 1,
        "output" => "hook-output-marker #{token}",
        "duration_ms" => 9,
        "failed_command" => "curl -H '#{token}'"
      }

      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(ctx.task, "after_doing", result)

      assert [payload] = payloads()
      refute inspect(payload) =~ "hook-output-marker"
      refute inspect(payload) =~ token
    end

    test "a reason is the stored, redacted one", ctx do
      event = step("planner", "skipped", %{"reason" => "see #{stride_token()}"})
      assert {:ok, _} = report(ctx, ctx.task, [event])

      reason_query = from e in ActivityEvent, select: e.reason
      assert [%{reason: reason}] = payloads()
      assert reason == Repo.one!(reason_query)
      refute reason =~ stride_token()
    end
  end

  describe "a wait for the user" do
    defp wait(state, kind \\ "question"),
      do: %{"step" => "user_wait", "state" => state, "kind" => kind}

    defp agent_events do
      receive do
        {:agent_event, payload} -> [payload | agent_events()]
      after
        0 -> []
      end
    end

    test "its start, change and end each send one :user_wait event naming the agent", ctx do
      task_id = ctx.task.id
      board_id = ctx.board.id
      last_heard(ctx.task, 1)
      _claimed = agent_events()

      for events <- [
            [wait("started")],
            [wait("started", "permission")],
            [wait("finished")]
          ] do
        assert {:ok, _} = report(ctx, ctx.task, events)

        assert [%{kind: :user_wait, task_id: ^task_id, board_id: ^board_id} = event] =
                 agent_events()

        assert event.agent_name == @agent
        assert payloads() == []
      end
    end

    test "a report that leaves the wait as it was sends none", ctx do
      last_heard(ctx.task, 1)
      _claimed = agent_events()
      assert {:ok, _} = report(ctx, ctx.task, [wait("finished")])
      assert {:ok, _} = report(ctx, ctx.task, [wait("started"), wait("finished")])
      assert agent_events() == []

      assert {:ok, _} = report(ctx, ctx.task, [wait("started")])
      assert [%{kind: :user_wait}] = agent_events()

      assert {:ok, _} = report(ctx, ctx.task, [wait("started")])
      assert {:ok, _} = report(ctx, ctx.task, [%{"step" => "heartbeat"}])
      assert {:error, _} = report(ctx, ctx.task, [wait("finished", "coffee")])
      assert agent_events() == []
    end

    test "a step's payload carries the wait the task has after the report", ctx do
      assert {:ok, _} = report(ctx, ctx.task, [step("planner", "started")])
      assert [%{signal: %{user_wait: nil}}] = payloads()

      assert {:ok, _} = report(ctx, ctx.task, [wait("started")])
      started_at = fresh(ctx.task).user_wait_started_at

      # Read before the wait: the payload takes the stored one.
      params = %{"claim_id" => ctx.task.claim_id, "events" => [step("planner", "finished")]}
      stale = %{fresh(ctx.task) | user_wait_kind: nil, user_wait_started_at: nil}
      scope = Scope.for_user(ctx.owner)
      assert {:ok, _} = AgentActivity.record_events(scope, stale, params)

      assert [%{signal: %{user_wait: user_wait}}] = payloads()
      assert user_wait == %{kind: :question, started_at: started_at}
    end
  end

  describe "an agent heard from again (W3415)" do
    defp last_heard(task, minutes) do
      now = DateTime.utc_now()

      task
      |> Ecto.Changeset.change(
        claimed_at: now |> DateTime.add(-3, :hour) |> DateTime.truncate(:second),
        last_signal_at: minutes && DateTime.add(now, -minutes, :minute)
      )
      |> Repo.update!()
    end

    defp heartbeat(ctx),
      do: assert({:ok, _} = report(ctx, ctx.task, [%{"step" => "heartbeat"}]))

    test "the first heartbeat of a claim sends one :heard event naming the agent", ctx do
      last_heard(ctx.task, nil)
      heartbeat(ctx)

      task_id = ctx.task.id
      assert_receive {:agent_event, %{kind: :heard, task_id: ^task_id, agent_name: @agent}}
      heartbeat(ctx)
      refute_received {:agent_event, _}
    end

    test "a heartbeat that ends a silence sends one", ctx do
      last_heard(ctx.task, 31)
      heartbeat(ctx)
      assert_received {:agent_event, %{kind: :heard}}
    end

    test "a heartbeat of an agent that was heard lately sends none", ctx do
      last_heard(ctx.task, 29)
      heartbeat(ctx)
      refute_received {:agent_event, _}
    end

    test "a step that ends a silence sends its own event alone", ctx do
      last_heard(ctx.task, 31)
      assert {:ok, _} = report(ctx, ctx.task, [step("explorer", "started")])
      assert_received {:agent_event, %{kind: :step}}
      refute_received {:agent_event, _}
    end

    test "a refused report sends none", ctx do
      last_heard(ctx.task, 31)
      earlier = %{ctx.task | claim_id: ctx.task.claim_id - 1}
      assert {:error, _} = report(ctx, earlier, [%{"step" => "heartbeat"}])
      refute_received {:agent_event, _}
    end
  end

  describe "the claim's end around a wait" do
    test "a step's payload carries the end the task has, on either side of the wait's end", ctx do
      wait = &%{"step" => "user_wait", "state" => &1, "kind" => "question"}

      ends =
        for events <- [
              [wait.("started"), step("planner", "started")],
              [step("planner", "finished")],
              [wait.("finished"), step("reviewer", "started")]
            ] do
          assert {:ok, _} = report(ctx, ctx.task, events)
          assert [%{signal: signal}] = payloads()
          assert signal.claim_expires_at == fresh(ctx.task).claim_expires_at
          DateTime.diff(signal.claim_expires_at, ctx.task.claimed_at)
        end

      assert [waiting, waiting, after_wait] = ends
      assert waiting in 14_400..14_410
      assert after_wait in 3600..3610
    end
  end

  describe "the task's name" do
    test "a payload carries its task's identifier and title", ctx do
      assert {:ok, _} = report(ctx, ctx.task, [step("planner", "started")])

      assert [payload] = payloads()
      assert {payload.identifier, payload.title} == {ctx.task.identifier, ctx.task.title}
    end

    test "an after_goal payload carries the goal's", ctx do
      goal = task_fixture(ctx.cols["Doing"], %{type: :goal, title: "Ship it"})

      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(goal, "after_goal", %{"exit_code" => 0})

      assert [%{step: "after_goal", title: "Ship it"} = payload] = payloads()
      assert {payload.task_id, payload.identifier} == {goal.id, goal.identifier}
    end
  end

  describe "a hook outcome from a result payload" do
    test "broadcasts once, with no signal", ctx do
      result = %{"exit_code" => 0, "output" => "ok", "duration_ms" => 1200}

      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(ctx.task, "before_doing", result)

      assert [%{step: "before_doing", state: "finished", duration_ms: 1200} = payload] =
               payloads()

      assert {payload.source, payload.signal} == {"result_payload", nil}
    end

    test "one the live report already gave is not broadcast again", ctx do
      event = step("after_doing", "finished", %{"attempt" => 1, "duration_ms" => 5})
      assert {:ok, _} = report(ctx, ctx.task, [event])
      assert [_live] = payloads()

      result = %{"exit_code" => 0, "output" => "ok", "duration_ms" => 1200}
      AgentActivity.record_result_outcome(ctx.task, "after_doing", result)

      assert payloads() == []
    end

    test "waits for the caller's commit, and a rolled-back one broadcasts nothing", ctx do
      result = %{"exit_code" => 0, "output" => "ok", "duration_ms" => 1}

      in_transaction = fn ending ->
        AfterCommit.after_commit(fn ->
          Repo.transaction(fn ->
            AgentActivity.record_result_outcome(ctx.task, "before_doing", result)
            assert payloads() == []
            ending.()
          end)
        end)
      end

      in_transaction.(fn -> Repo.rollback(:undone) end)
      assert payloads() == []

      in_transaction.(fn -> :kept end)
      assert [%{step: "before_doing"}] = payloads()
    end
  end

  describe "a burst of 20 events in one report" do
    setup ctx do
      events = for _ <- 1..10, state <- ~w(started finished), do: step("implementation", state)
      {:ok, %{accepted: 20}} = report(ctx, ctx.task, events)
      %{burst: payloads()}
    end

    test "broadcasts each event once", ctx do
      assert length(ctx.burst) == 20
      assert ctx.burst |> Enum.map(& &1.id) |> Enum.sort() == stored_ids(ctx.task)
    end

    test "broadcasts them in the order they were reported", ctx do
      assert Enum.map(ctx.burst, & &1.id) == stored_ids(ctx.task)

      assert Enum.map(ctx.burst, & &1.state) ==
               ~w(started finished) |> List.duplicate(10) |> List.flatten()
    end

    test "gives every event the same signal", ctx do
      assert [_one] = ctx.burst |> Enum.map(& &1.signal) |> Enum.uniq()
    end
  end

  describe "ActivityPayload.build/3" do
    test "falls back to the event's agent and owner when the task has no claimer", ctx do
      event = activity_event_fixture(ctx.task, %{agent_name: "Codex"}, ctx.owner)
      task = %{fresh(ctx.task) | claimed_by_agent: nil, assigned_to_id: nil}

      payload = ActivityPayload.build(event, task)
      assert {payload.name, payload.owner_key} == {"Codex", to_string(ctx.owner.id)}
      assert payload.signal == nil
    end

    test "the latest activity names the event's sender, live as after a reload", ctx do
      activity_event_fixture(ctx.task, %{agent_name: "Codex", state: "started"}, ctx.owner)
      task = %{fresh(ctx.task) | claimed_by_agent: @agent}
      payload = ActivityEvent |> Repo.one!() |> ActivityPayload.build(task)

      assert payload.name == @agent
      assert [%{name: "Codex"} = entry] = LatestActivity.add([], payload, [])

      assert ctx.owner
             |> Scope.for_user()
             |> AgentActivity.list_latest()
             |> LatestActivity.merge([]) == [entry]
    end
  end
end
