defmodule Kanban.AgentActivity.Steps.HookRunsTest do
  use ExUnit.Case, async: true

  alias Kanban.AgentActivity.Liveness
  alias Kanban.AgentActivity.Steps
  alias Kanban.AgentActivity.Steps.HookRuns

  @claimed_at ~U[2026-12-01 10:00:00.000000Z]

  describe "runs without attempt numbers" do
    test "a retry in flight is a run of its own, after the failure" do
      events = [ev(1, "started"), ev(5, "failed"), ev(6, "started")]

      assert summary(events) == [{nil, 1, {"failed", 5}}, {nil, 6, nil}]
    end

    test "three tries are three runs whatever order the events arrive in" do
      events = [
        ev(1, "started"),
        ev(2, "failed"),
        ev(3, "started"),
        ev(4, "failed"),
        ev(5, "started"),
        ev(6, "finished")
      ]

      expected = [{nil, 1, {"failed", 2}}, {nil, 3, {"failed", 4}}, {nil, 5, {"finished", 6}}]

      assert summary(events) == expected
      assert summary(Enum.reverse(events)) == expected
      for seed <- 1..10, do: assert(events |> shuffle(seed) |> summary() == expected)
    end

    test "a start repeated before any end stays one run with its first start" do
      assert summary([ev(1, "started"), ev(2, "started")]) == [{nil, 1, nil}]
    end

    test "outcomes with no start between them stay one run with the last outcome" do
      assert summary([ev(1, "failed"), ev(2, "finished")]) == [{nil, nil, {"finished", 2}}]
    end

    test "a start and its end in the same instant are one run" do
      assert summary([ev(1, "finished"), ev(1, "started")]) == [{nil, 1, {"finished", 1}}]
    end
  end

  describe "an unnumbered outcome beside numbered attempts" do
    test "does not end an attempt that started after it" do
      assert summary([ev(5, "failed"), ev(6, "started", 2)]) ==
               [{nil, nil, {"failed", 5}}, {2, 6, nil}]
    end

    test "ends the attempt that was open when it happened" do
      assert summary([ev(1, "started", 1), ev(5, "failed"), ev(6, "started", 2)]) ==
               [{1, 1, {"failed", 5}}, {2, 6, nil}]
    end

    test "each outcome ends its own attempt" do
      events = [ev(1, "started", 1), ev(2, "failed"), ev(3, "started", 2), ev(4, "finished")]

      assert summary(Enum.reverse(events)) == [{1, 1, {"failed", 2}}, {2, 3, {"finished", 4}}]
    end

    test "ends an attempt that started in the same instant" do
      assert summary([ev(5, "failed"), ev(5, "started", 1)]) == [{1, 5, {"failed", 5}}]
    end

    test "after a closed attempt is a run of its own" do
      assert summary([ev(1, "failed", 1), ev(2, "finished")]) ==
               [{1, nil, {"failed", 1}}, {nil, nil, {"finished", 2}}]
    end
  end

  describe "the order of numbered attempts" do
    test "follows the attempt number when the client's clock went back" do
      events = [
        ev(5, "started", 1),
        ev(6, "failed", 1),
        ev(2, "started", 2),
        ev(3, "finished", 2)
      ]

      expected = [{1, 5, {"failed", 6}}, {2, 2, {"finished", 3}}]

      assert summary(events) == expected
      assert summary(Enum.reverse(events)) == expected
    end

    test "holds across several attempts that go back further each time" do
      events = [ev(9, "failed", 1), ev(6, "failed", 2), ev(3, "started", 3)]

      assert [{1, _, _}, {2, _, _}, {3, 3, nil}] = summary(events)
    end

    test "keeps attempts that share an instant in attempt order" do
      events = [ev(1, "started", 3), ev(1, "failed", 2), ev(1, "failed", 1)]

      assert [1, 2, 3] = events |> HookRuns.group() |> Enum.map(& &1.attempt)
    end

    test "an end that arrives with a time before its start stays in its attempt" do
      assert summary([ev(4, "finished", 1), ev(5, "started", 1)]) == [{1, 5, {"finished", 4}}]
    end
  end

  test "no events are no runs" do
    assert HookRuns.group([]) == []
  end

  describe "Steps" do
    test "shows an unnumbered retry as running in the hooks list and the tracker" do
      events = [ev(1, "started"), ev(5, "failed"), ev(6, "started")]

      assert [%{state: "failed", running: false}, %{state: "started", running: true}] =
               Steps.hooks(events, @claimed_at)

      assert {"after_doing", started_at} = Steps.current(events, @claimed_at)
      assert started_at == at(6)
    end

    test "shows a later attempt as running beside an earlier payload outcome" do
      events = [ev(5, "failed"), ev(6, "started", 2)]

      assert [%{attempt: nil, state: "failed"}, %{attempt: 2, running: true}] =
               Steps.hooks(events, @claimed_at)
    end

    test "the last row is the last attempt when the client's clock went back" do
      events = [ev(5, "failed", 1), ev(2, "started", 2), ev(3, "finished", 2)]

      assert [%{attempt: 1}, %{attempt: 2, state: "finished"}] = Steps.hooks(events, @claimed_at)
    end

    test "the tracker shows a passed retry with its own times" do
      events = [ev(1, "started"), ev(2, "failed"), ev(10, "started"), ev(13, "finished")]
      step = events |> Steps.build(@claimed_at) |> Enum.find(&(&1.name == "after_doing"))

      assert %{status: :done, duration_ms: 3_000} = step
      assert step.started_at == at(10)
    end
  end

  describe "the latest hook outcome" do
    test "is the last attempt's when the client's clock went back" do
      events = [ev(6, "failed", 1), ev(2, "started", 2), ev(3, "finished", 2)]

      assert %{attempt: 2, state: "finished"} = Steps.latest_hook_outcome(events, @claimed_at)
    end

    test "is the running attempt's when it started before the failure by its clock" do
      events = [ev(6, "failed", 1), ev(2, "started", 2)]
      outcome = Steps.latest_hook_outcome(events, @claimed_at)

      assert %{attempt: 2, state: "started"} = outcome
      refute Liveness.failed?(outcome)
    end

    test "stays the last attempt's failure after an earlier one passed by a later clock" do
      events = [ev(6, "finished", 1), ev(3, "failed", 2)]

      assert events |> Steps.latest_hook_outcome(@claimed_at) |> Liveness.failed?()
    end

    test "is another hook's when that one reported last" do
      events = [ev(6, "failed", 1), ev(3, "finished", 2), hook_ev("before_review", 7, "failed")]

      assert %{hook: "before_review", state: "failed"} =
               Steps.latest_hook_outcome(events, @claimed_at)
    end

    test "is the next hook's when both follow the clock that went back" do
      events = [ev(6, "failed", 1), ev(3, "finished", 2), hook_ev("before_review", 4, "started")]

      assert %{hook: "before_review"} = Steps.latest_hook_outcome(events, @claimed_at)
    end

    test "is an earlier hook's when it runs again after a later one failed" do
      events = [ev(2, "finished", 1), hook_ev("before_review", 4, "failed"), ev(8, "started", 2)]
      outcome = Steps.latest_hook_outcome(events, @claimed_at)

      assert %{hook: "after_doing", attempt: 2, state: "started"} = outcome
      refute Liveness.failed?(outcome)
    end

    test "is the later hook's when two hooks share an instant" do
      events = [hook_ev("before_review", 4, "finished"), ev(4, "failed", 1)]

      for events <- [events, Enum.reverse(events)] do
        assert %{hook: "before_review"} = Steps.latest_hook_outcome(events, @claimed_at)
      end
    end
  end

  defp summary(events) do
    for run <- HookRuns.group(events) do
      {run.attempt, run.start && second(run.start),
       run.terminal && {run.terminal.state, second(run.terminal)}}
    end
  end

  defp second(event), do: DateTime.diff(event.occurred_at, @claimed_at)

  defp shuffle(events, seed) do
    :rand.seed(:exsss, {seed, seed, seed})
    Enum.shuffle(events)
  end

  defp at(second), do: DateTime.add(@claimed_at, second)

  defp hook_ev(hook, second, state), do: %{ev(second, state) | step: hook}

  defp ev(second, state, attempt \\ nil),
    do: %{step: "after_doing", state: state, occurred_at: at(second), attempt: attempt}
end
