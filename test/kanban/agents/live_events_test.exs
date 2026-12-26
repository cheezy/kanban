defmodule Kanban.Agents.LiveEventsTest do
  @moduledoc """
  `LiveRoster.apply_event/2` and `LivePanel.apply_events/2` (W3292): what a
  page holds after a broadcast equals what a new read gives, with no query.
  """
  # Not async: the query counter is a global telemetry handler.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.AgentActivityFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.Agents.LivePanel
  alias Kanban.Agents.LiveRoster
  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.Task

  @agent "Claude Opus 5.5"
  @timezone "Etc/UTC"

  setup do
    owner = user_fixture()
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})

    ctx = %{
      owner: owner,
      scope: Scope.for_user(owner),
      board: board,
      cols: cols,
      id: {@agent, to_string(owner.id)}
    }

    Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{board.id}")
    Map.put(ctx, :task, claim(ctx))
  end

  defp claim(ctx, agent \\ @agent) do
    task = task_fixture(ctx.cols["Ready"])

    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], ctx.owner, ctx.board.id, task.identifier, agent)

    claimed
  end

  defp fresh(task), do: Task |> where([t], t.id == ^task.id) |> preload(:column) |> Repo.one!()

  # Reports `events` and returns the payloads that were broadcast.
  defp report(ctx, task, events) do
    params = %{"claim_id" => task.claim_id, "agent_name" => @agent, "events" => events}
    {:ok, _} = AgentActivity.record_events(ctx.scope, fresh(task), params)
    payloads()
  end

  defp payloads do
    receive do
      {:agent_activity, payload} -> [payload | payloads()]
    after
      0 -> []
    end
  end

  defp step(name, state, extra \\ %{}), do: Map.merge(%{"step" => name, "state" => state}, extra)

  # An event stored `seconds` after the claim, and the payload it broadcasts.
  defp stored(ctx, seconds, step, state, extra \\ %{}) do
    at = DateTime.add(ctx.task.claimed_at, seconds)
    attrs = Map.merge(%{step: step, state: state, occurred_at: at}, extra)

    ctx.task
    |> activity_event_fixture(Map.merge(%{reason: nil, reason_code: nil}, attrs), ctx.owner)
    |> ActivityPayload.build(fresh(ctx.task))
  end

  defp sets(ctx), do: LiveRoster.fetch(ctx.scope, nil)

  defp apply_all(sets, payloads), do: Enum.reduce(payloads, sets, &LiveRoster.apply_event(&2, &1))

  defp agents(sets), do: LiveRoster.agents(sets, @timezone)

  defp panel(ctx) do
    {:ok, panel} = LivePanel.build(ctx.scope, ctx.id, timezone: @timezone)
    panel
  end

  # What a viewer sees: a log row is a stored event or a payload, so by id.
  defp shown(panel) do
    cards = for card <- panel.cards, do: %{card | log: Enum.map(card.log, & &1.id)}
    panel |> Map.delete(:source) |> Map.put(:cards, cards)
  end

  defp count_queries(fun) do
    test = self()
    ref = make_ref()
    id = "w3292-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      id,
      [:kanban, :repo, :query],
      fn _event, _measurements, _metadata, _config -> send(test, ref) end,
      nil
    )

    result = fun.()
    :telemetry.detach(id)
    {result, drain(ref, 0)}
  end

  defp drain(ref, count) do
    receive do
      ^ref -> drain(ref, count + 1)
    after
      0 -> count
    end
  end

  describe "LiveRoster.apply_event/2" do
    test "gives the agents a new fetch gives, with no query", ctx do
      before = sets(ctx)

      payloads =
        report(ctx, ctx.task, [
          step("implementation", "started"),
          step("after_doing", "failed", %{"attempt" => 1, "failed_command" => "mix test"})
        ])

      {agents, queries} = count_queries(fn -> before |> apply_all(payloads) |> agents() end)

      assert queries == 0
      assert agents == agents(sets(ctx))
      assert [%{failed: true}] = agents
    end

    test "gives the same after a burst of 20 events, in any order", ctx do
      before = sets(ctx)
      events = for _ <- 1..10, state <- ~w(started finished), do: step("implementation", state)
      payloads = report(ctx, ctx.task, events)

      assert length(payloads) == 20
      assert before |> apply_all(payloads) |> agents() == agents(sets(ctx))
      assert before |> apply_all(Enum.reverse(payloads)) |> agents() == agents(sets(ctx))
    end

    test "a signal ends Stuck", ctx do
      signal = DateTime.add(DateTime.utc_now(), -45, :minute)
      claimed = signal |> DateTime.add(-5, :minute) |> DateTime.truncate(:second)

      Task
      |> where([t], t.id == ^ctx.task.id)
      |> Repo.update_all(set: [claimed_at: claimed, last_signal_at: signal])

      before = sets(ctx)
      assert [%{stuck: true}] = agents(before)

      payloads = report(ctx, ctx.task, [step("implementation", "started")])
      assert [%{stuck: false}] = before |> apply_all(payloads) |> agents()
    end

    test "a signal never moves backwards", ctx do
      before = sets(ctx)
      [first] = report(ctx, ctx.task, [step("explorer", "started")])
      [second] = report(ctx, ctx.task, [step("explorer", "finished")])

      signals = fn sets ->
        Enum.map(sets.roster_tasks, &{&1.last_signal_at, &1.claim_expires_at})
      end

      assert before |> apply_all([second, first]) |> signals.() ==
               before |> apply_all([first, second]) |> signals.()
    end

    test "the claim's end comes back when a wait for the user ends, in any order", ctx do
      wait = &%{"step" => "user_wait", "state" => &1, "kind" => "question"}
      before = sets(ctx)
      [start] = report(ctx, ctx.task, [wait.("started"), step("planner", "started")])

      held = fn sets ->
        for task <- sets.roster_tasks,
            do: Map.take(task, [:claim_expires_at, :user_wait_kind, :user_wait_started_at])
      end

      held_now = fn -> ctx |> sets() |> held.() end
      waiting = apply_all(before, [start])
      assert held.(waiting) == held_now.()
      assert [%{user_wait_kind: :question, user_wait_started_at: %DateTime{}}] = held.(waiting)

      [ended] = report(ctx, ctx.task, [wait.("finished"), step("planner", "finished")])
      assert DateTime.before?(ended.signal.claim_expires_at, start.signal.claim_expires_at)
      assert before |> apply_all([start, ended]) |> held.() == held_now.()
      assert before |> apply_all([ended, start]) |> held.() == held_now.()
      assert [%{user_wait_kind: nil, user_wait_started_at: nil}] = held_now.()
    end

    test "an event of a task claimed since, or of no task, changes nothing", ctx do
      before = sets(ctx)
      [payload] = report(ctx, claim(ctx), [step("planner", "started")])

      assert LiveRoster.apply_event(before, payload) == before
      assert LiveRoster.apply_event(before, %{payload | task_id: -1}) == before
      assert LiveRoster.apply_event(LiveRoster.empty(), payload) == LiveRoster.empty()
    end

    test "an event of a task deleted since is applied to what is still held", ctx do
      before = sets(ctx)
      [payload] = report(ctx, ctx.task, [step("planner", "started")])
      ctx.task |> fresh() |> Repo.delete!()

      {agents, queries} = count_queries(fn -> before |> apply_all([payload]) |> agents() end)
      assert {[%{name: @agent}], 0} = {agents, queries}
    end
  end

  describe "LivePanel.apply_events/2" do
    test "gives the panel a new build gives, with no query", ctx do
      before = panel(ctx)

      payloads =
        report(ctx, ctx.task, [
          step("implementation", "started"),
          step("implementation", "finished"),
          step("after_doing", "failed", %{"attempt" => 1, "failed_command" => "mix test"})
        ])

      {panel, queries} = count_queries(fn -> LivePanel.apply_events(before, payloads) end)

      assert queries == 0
      assert shown(panel) == shown(panel(ctx))
      assert [%{log: [_, _, %{failed_command: "mix test"}]}] = panel.cards
    end

    test "events out of order end in the order of occurred_at", ctx do
      before = panel(ctx)

      payloads = [
        stored(ctx, 1, "after_doing", "started", %{attempt: 1}),
        stored(ctx, 2, "after_doing", "failed", %{attempt: 1}),
        stored(ctx, 3, "after_doing", "started", %{attempt: 2}),
        stored(ctx, 4, "after_doing", "finished", %{attempt: 2})
      ]

      for order <- [payloads, Enum.reverse(payloads), Enum.sort_by(payloads, & &1.state)] do
        panel = LivePanel.apply_events(before, order)

        assert [%{log: log}] = panel.cards
        assert Enum.map(log, & &1.id) == Enum.map(payloads, & &1.id)
        assert shown(panel) == shown(panel(ctx))
      end
    end

    test "one event at a time, or delivered twice, ends the same", ctx do
      before = panel(ctx)
      payloads = [stored(ctx, 1, "planner", "started"), stored(ctx, 2, "planner", "finished")]
      at_once = LivePanel.apply_events(before, payloads)

      assert Enum.reduce(payloads ++ payloads, before, &LivePanel.apply_events(&2, [&1])) ==
               at_once
    end

    test "a live outcome replaces the one from the hook's result payload", ctx do
      stored(ctx, 1, "after_doing", "finished", %{source: "result_payload"})
      before = panel(ctx)
      live = stored(ctx, 2, "after_doing", "failed", %{attempt: 1})

      assert [%{log: [%{source: "live", state: "failed"}]}] =
               LivePanel.apply_events(before, [live]).cards
    end

    test "events of another agent's task, or of an unknown one, change nothing", ctx do
      other = claim(ctx, "Codex")
      before = panel(ctx)
      [payload] = report(ctx, other, [step("planner", "started")])

      assert LivePanel.apply_events(before, [payload]) == before
      assert LivePanel.apply_events(before, [%{payload | task_id: -1}]) == before
      assert LivePanel.apply_events(before, []) == before
    end

    test "only the reporting task's card changes when the agent holds two", ctx do
      second = claim(ctx)
      before = panel(ctx)
      [payload] = report(ctx, second, [step("planner", "started")])

      logs =
        for card <- LivePanel.apply_events(before, [payload]).cards,
            into: %{},
            do: {card.task.id, length(card.log)}

      assert logs == %{ctx.task.id => 0, second.id => 1}
    end

    test "an event from before the claim is not shown", ctx do
      before = panel(ctx)
      early = stored(ctx, -60, "planner", "started")

      assert shown(LivePanel.apply_events(before, [early])) == shown(before)
    end
  end
end
