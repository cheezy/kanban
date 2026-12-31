defmodule Kanban.AgentActivity.StepsTest do
  use ExUnit.Case, async: true

  import Kanban.AgentActivityFixtures, only: [step_event: 5]

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.Liveness
  alias Kanban.AgentActivity.Steps
  alias Kanban.AgentActivity.Steps.Step
  alias Kanban.Tasks.WorkflowSteps

  @claimed_at ~U[2026-12-17 10:00:00Z]

  defp ev(seconds, step, state, extra \\ %{}),
    do: step_event(@claimed_at, seconds, step, state, extra)

  defp statuses(steps), do: Map.new(steps, &{&1.name, &1.status})
  defp step(steps, name), do: Enum.find(steps, &(&1.name == name))

  defp at(seconds), do: DateTime.add(@claimed_at, seconds, :second)

  describe "build/3" do
    test "returns nothing without a claim" do
      assert Steps.build([ev(1, "explorer", "started")], nil) == []
    end

    test "a fresh claim has claim done and every other step pending" do
      steps = Steps.build([], @claimed_at)

      assert %Step{status: :done, started_at: @claimed_at} = step(steps, "claim")
      assert steps |> tl() |> Enum.all?(&(&1.status == :pending))
    end

    test "names follow ActivityEvent.steps/0 order" do
      names = [] |> Steps.build(@claimed_at, needs_review: true) |> Enum.map(& &1.name)
      assert names == ActivityEvent.steps()
    end

    test "a full workflow without review omits the review gate and after_review" do
      events = full_workflow()
      steps = Steps.build(events, @claimed_at)

      refute step(steps, "review_gate")
      refute step(steps, "after_review")
      assert steps |> statuses() |> Map.values() |> Enum.all?(&(&1 in [:done, :skipped]))
      assert Steps.current(events, @claimed_at) == nil
    end

    test "a full workflow needing review keeps the review gate and after_review" do
      events = full_workflow()
      steps = Steps.build(events, @claimed_at, needs_review: true)

      assert %Step{status: :current, started_at: started, inferred: true} =
               step(steps, "review_gate")

      assert started == at(80)
      assert step(steps, "after_review").status == :pending
      assert Steps.current(events, @claimed_at, needs_review: true) == {"review_gate", at(80)}
    end

    test "after_review events keep the review steps even without needs_review" do
      events = full_workflow() ++ [ev(100, "after_review", "started")]
      steps = Steps.build(events, @claimed_at)

      assert step(steps, "review_gate").status == :done
      assert step(steps, "after_review").status == :current
    end

    test "claim and complete are instant: a started event alone counts as done" do
      events = [ev(70, "complete", "started")]

      assert %Step{status: :done} = step(Steps.build(events, @claimed_at), "complete")
      assert Steps.current(events, @claimed_at) == nil
    end

    test "a skipped step carries its reason and reason_code" do
      events = [
        ev(1, "explorer", "skipped", %{reason: "small task", reason_code: "decision_matrix_skip"})
      ]

      assert %Step{status: :skipped, reason: "small task", reason_code: "decision_matrix_skip"} =
               step(Steps.build(events, @claimed_at), "explorer")
    end

    test "a finished step reports its own duration, or the time between start and end" do
      events = [
        ev(1, "explorer", "started"),
        ev(4, "explorer", "finished"),
        ev(5, "planner", "started"),
        ev(9, "planner", "finished", %{duration_ms: 1234})
      ]

      steps = Steps.build(events, @claimed_at)
      assert step(steps, "explorer").duration_ms == 3000
      assert step(steps, "planner").duration_ms == 1234
    end
  end

  describe "inferred Implementation" do
    test "Steps infers Implementation between planner finished and reviewer started" do
      events = [
        ev(1, "explorer", "started"),
        ev(60, "explorer", "finished"),
        ev(61, "planner", "started"),
        ev(120, "planner", "finished")
      ]

      steps = Steps.build(events, @claimed_at)

      assert %Step{status: :current, started_at: started, inferred: true} =
               step(steps, "implementation")

      assert started == at(120)
      assert Steps.current(events, @claimed_at) == {"implementation", at(120)}

      later = events ++ [ev(600, "reviewer", "started")]
      implementation = step(Steps.build(later, @claimed_at), "implementation")

      assert %Step{status: :done, ended_at: ended, duration_ms: 480_000} = implementation
      assert ended == at(600)
      assert Steps.current(later, @claimed_at) == {"reviewer", at(600)}
    end

    test "after_doing starting ends Implementation when the reviewer is skipped" do
      events = [
        ev(1, "explorer", "finished"),
        ev(2, "planner", "finished"),
        ev(300, "reviewer", "skipped"),
        ev(301, "after_doing", "started", %{attempt: 1})
      ]

      steps = Steps.build(events, @claimed_at)

      assert step(steps, "implementation").status == :done
      assert step(steps, "implementation").ended_at == at(300)
      assert Steps.current(events, @claimed_at) == {"after_doing", at(301)}
    end

    test "Steps with skipped explorer and planner still infers Implementation" do
      events = [
        ev(1, "explorer", "skipped", %{reason_code: "decision_matrix_skip"}),
        ev(2, "planner", "skipped", %{reason_code: "decision_matrix_skip"})
      ]

      steps = Steps.build(events, @claimed_at)

      assert step(steps, "explorer").status == :skipped
      assert step(steps, "planner").status == :skipped
      assert Steps.current(events, @claimed_at) == {"implementation", at(2)}
    end

    test "with the planner not reached, the explorer's end starts Implementation" do
      events = [ev(1, "explorer", "started"), ev(30, "explorer", "finished")]
      assert Steps.current(events, @claimed_at) == {"implementation", at(30)}
    end

    test "a running planner does not start Implementation" do
      events = [ev(1, "explorer", "finished"), ev(2, "planner", "started")]

      steps = Steps.build(events, @claimed_at)
      assert step(steps, "implementation").status == :pending
      assert Steps.current(events, @claimed_at) == {"planner", at(2)}
    end

    test "a reported implementation event wins over inference" do
      events = [ev(1, "explorer", "finished"), ev(5, "implementation", "started")]

      assert %Step{status: :current, inferred: false} =
               step(Steps.build(events, @claimed_at), "implementation")

      assert Steps.current(events, @claimed_at) == {"implementation", at(5)}
    end
  end

  describe "the claim window" do
    test "Steps ignores events from before the current claim" do
      events = [
        ev(-600, "explorer", "started"),
        ev(-500, "explorer", "finished"),
        ev(-400, "reviewer", "started")
      ]

      steps = Steps.build(events, @claimed_at)

      assert step(steps, "explorer").status == :pending
      assert step(steps, "reviewer").status == :pending
      assert Steps.current(events, @claimed_at) == nil
    end

    test "an event whose occurred_at equals claimed_at is kept" do
      events = [ev(0, "explorer", "started")]
      assert Steps.current(events, @claimed_at) == {"explorer", @claimed_at}
    end

    test "a microsecond event after a second-precision claim is kept" do
      events = [
        %{step: "explorer", state: "started", occurred_at: ~U[2026-12-17 10:00:00.000001Z]}
      ]

      assert {"explorer", _} = Steps.current(events, @claimed_at)
    end
  end

  describe "order and attempts" do
    test "events arriving out of order: finished before started is still done" do
      events = [ev(10, "explorer", "finished"), ev(1, "explorer", "started")]

      assert %Step{status: :done, started_at: started, ended_at: ended} =
               step(Steps.build(events, @claimed_at), "explorer")

      assert started == at(1)
      assert ended == at(10)
    end

    test "a second reviewer run is the current step, from its own start" do
      events = [
        ev(1, "reviewer", "started"),
        ev(40, "reviewer", "finished"),
        ev(60, "reviewer", "started")
      ]

      assert Steps.current(events, @claimed_at) == {"reviewer", at(60)}

      assert %Step{status: :current, ended_at: nil, duration_ms: nil} =
               step(Steps.build(events, @claimed_at), "reviewer")
    end

    test "a second explorer run is the current step, not the implementation after the first" do
      first = [ev(1, "explorer", "started"), ev(40, "explorer", "finished")]
      assert Steps.current(first, @claimed_at) == {"implementation", at(40)}

      second = first ++ [ev(60, "explorer", "started")]
      assert Steps.current(second, @claimed_at) == {"explorer", at(60)}
      assert step(Steps.build(second, @claimed_at), "implementation").status == :pending
    end

    test "a step that ended again shows its first start and its last end" do
      events = [
        ev(1, "reviewer", "started"),
        ev(40, "reviewer", "failed"),
        ev(60, "reviewer", "started"),
        ev(90, "reviewer", "finished")
      ]

      assert %Step{status: :done, started_at: started, ended_at: ended} =
               step(Steps.build(events, @claimed_at), "reviewer")

      assert {started, ended} == {at(1), at(90)}
      assert Steps.current(events, @claimed_at) == nil
    end

    test "two runs side by side are done once one of them ended after both started" do
      events = [
        ev(1, "explorer", "started"),
        ev(2, "explorer", "started"),
        ev(40, "explorer", "finished")
      ]

      assert %Step{status: :done, started_at: started} =
               step(Steps.build(events, @claimed_at), "explorer")

      assert started == at(1)
    end

    test "a start in the same instant as the end is no second run" do
      events = [ev(40, "reviewer", "finished"), ev(40, "reviewer", "started")]
      assert step(Steps.build(events, @claimed_at), "reviewer").status == :done
    end

    test "a second run left behind by a later step keeps the result of the first" do
      events = [
        ev(1, "explorer", "started"),
        ev(40, "explorer", "failed"),
        ev(60, "explorer", "started"),
        ev(80, "reviewer", "started")
      ]

      assert %Step{status: :failed, started_at: started, ended_at: ended, duration_ms: 39_000} =
               step(Steps.build(events, @claimed_at), "explorer")

      assert {started, ended} == {at(1), at(40)}
      assert Steps.current(events, @claimed_at) == {"reviewer", at(80)}
    end

    test "a second run cut off by the end of the claim keeps the result of the first" do
      events = [
        ev(1, "explorer", "started"),
        ev(40, "explorer", "finished"),
        ev(60, "explorer", "started")
      ]

      assert %Step{status: :done, started_at: started, ended_at: ended, duration_ms: 39_000} =
               step(Steps.build(events, @claimed_at, ended: true), "explorer")

      assert {started, ended} == {at(1), at(40)}
    end

    test "a second review once after_doing has failed is the current step" do
      events = [
        ev(1, "reviewer", "started"),
        ev(40, "reviewer", "finished"),
        ev(50, "after_doing", "started", %{attempt: 1}),
        ev(60, "after_doing", "failed", %{attempt: 1}),
        ev(70, "reviewer", "started")
      ]

      assert Steps.current(events, @claimed_at) == {"reviewer", at(70)}
      assert step(Steps.build(events, @claimed_at), "after_doing").status == :failed

      retried = events ++ [ev(90, "after_doing", "started", %{attempt: 2})]
      assert Steps.current(retried, @claimed_at) == {"after_doing", at(90)}
    end

    test "a second review beside a running after_doing leaves the hook as the current step" do
      events = [
        ev(1, "reviewer", "started"),
        ev(40, "reviewer", "finished"),
        ev(50, "after_doing", "started", %{attempt: 1}),
        ev(70, "reviewer", "started")
      ]

      assert Steps.current(events, @claimed_at) == {"after_doing", at(50)}
      assert step(Steps.build(events, @claimed_at), "reviewer").status == :done
    end

    test "a second review in the instant after_doing failed is not the current step" do
      events = [
        ev(40, "reviewer", "finished"),
        ev(60, "after_doing", "failed", %{attempt: 1}),
        ev(60, "reviewer", "started")
      ]

      assert Steps.current(events, @claimed_at) == nil
    end

    test "a second exploration once the plan has ended holds the implementation back" do
      events = [
        ev(1, "explorer", "started"),
        ev(20, "explorer", "finished"),
        ev(21, "planner", "started"),
        ev(40, "planner", "finished"),
        ev(60, "explorer", "started")
      ]

      assert Steps.current(events, @claimed_at) == {"explorer", at(60)}
      steps = Steps.build(events, @claimed_at)
      assert step(steps, "planner").status == :done
      assert %Step{status: :pending, started_at: nil} = step(steps, "implementation")

      ended = events ++ [ev(80, "explorer", "finished")]
      assert Steps.current(ended, @claimed_at) == {"implementation", at(40)}
    end

    test "a second exploration after the review keeps the time of the implementation" do
      events = [
        ev(1, "explorer", "started"),
        ev(40, "explorer", "finished"),
        ev(100, "reviewer", "started"),
        ev(120, "reviewer", "finished"),
        ev(130, "explorer", "started")
      ]

      assert Steps.current(events, @claimed_at) == {"explorer", at(130)}

      implementation = events |> Steps.build(@claimed_at) |> step("implementation")
      assert %Step{status: :done, duration_ms: 60_000} = implementation
      assert {implementation.started_at, implementation.ended_at} == {at(40), at(100)}
    end

    test "with two steps running again the later step is the current one" do
      events = [
        ev(1, "explorer", "finished"),
        ev(40, "reviewer", "finished"),
        ev(70, "reviewer", "started"),
        ev(80, "explorer", "started")
      ]

      assert Steps.current(events, @claimed_at) == {"reviewer", at(70)}
      assert step(Steps.build(events, @claimed_at), "explorer").status == :done
    end

    test "a second exploration beside a first review leaves the review as the current step" do
      events = [
        ev(1, "explorer", "finished"),
        ev(40, "reviewer", "started"),
        ev(60, "explorer", "started")
      ]

      assert Steps.current(events, @claimed_at) == {"reviewer", at(40)}
    end

    test "a second review after the completion leaves the task at its review gate" do
      events = [
        ev(40, "reviewer", "finished"),
        ev(50, "complete", "finished"),
        ev(60, "before_review", "finished"),
        ev(70, "reviewer", "started")
      ]

      assert Steps.current(events, @claimed_at, needs_review: true) == {"review_gate", at(60)}

      assert events |> Enum.reject(&(&1.step == "before_review")) |> Steps.current(@claimed_at) ==
               nil

      assert step(Steps.build(events, @claimed_at), "reviewer").status == :done
    end

    test "a claim reported again is no step to go back to" do
      events = [
        ev(1, "claim", "finished"),
        ev(5, "planner", "finished"),
        ev(6, "claim", "started")
      ]

      assert step(Steps.build(events, @claimed_at), "claim").status == :done
      assert {"implementation", _started_at} = Steps.current(events, @claimed_at)
    end

    test "a completion sent again keeps the end of the first" do
      events = [ev(70, "complete", "finished"), ev(80, "complete", "started")]

      assert %Step{status: :done, ended_at: ended} =
               step(Steps.build(events, @claimed_at), "complete")

      assert ended == at(70)
      assert Steps.current(events, @claimed_at) == nil
    end

    test "after_doing retries show the latest attempt" do
      first = [
        ev(1, "after_doing", "started", %{attempt: 1}),
        ev(40, "after_doing", "failed", %{attempt: 1, failed_command: "mix credo --strict"})
      ]

      assert %Step{status: :failed, attempt: 1} =
               step(Steps.build(first, @claimed_at), "after_doing")

      retry = first ++ [ev(100, "after_doing", "started", %{attempt: 2})]

      assert %Step{status: :current, attempt: 2} =
               step(Steps.build(retry, @claimed_at), "after_doing")

      third =
        retry ++
          [
            ev(150, "after_doing", "failed", %{attempt: 2}),
            ev(200, "after_doing", "finished", %{attempt: 3})
          ]

      assert %Step{status: :done, attempt: 3} =
               step(Steps.build(third, @claimed_at), "after_doing")
    end

    test "a timed-out hook is failed with reason_code timed_out" do
      events = [
        ev(1, "before_review", "started", %{attempt: 1}),
        ev(600, "before_review", "failed", %{attempt: 1, reason_code: "timed_out"})
      ]

      assert %Step{status: :failed, reason_code: "timed_out"} =
               step(Steps.build(events, @claimed_at), "before_review")

      assert Steps.current(events, @claimed_at) == nil
    end

    test "a running step left behind by a later step shows as done" do
      events = [ev(1, "explorer", "started"), ev(50, "reviewer", "started")]
      steps = Steps.build(events, @claimed_at)

      assert step(steps, "explorer").status == :done
      assert Enum.count(steps, &(&1.status == :current)) == 1
    end
  end

  describe "latest_hook_outcome/2 and failed?/1" do
    test "Steps latest_hook_outcome picks the newest outcome of the current claim" do
      events = [
        ev(1, "before_doing", "finished", %{attempt: 1, duration_ms: 900}),
        ev(20, "explorer", "finished"),
        ev(61, "after_doing", "started", %{attempt: 1}),
        ev(70, "after_doing", "failed", %{
          attempt: 1,
          duration_ms: 9000,
          failed_command: "mix test",
          reason: "3 tests failed"
        }),
        ev(80, "reviewer", "started")
      ]

      outcome = Steps.latest_hook_outcome(events, @claimed_at)

      assert outcome == %{
               hook: "after_doing",
               attempt: 1,
               state: "failed",
               duration_ms: 9000,
               failed_command: "mix test",
               timed_out: false
             }

      refute Map.has_key?(outcome, :reason)
    end

    test "Liveness failed? is true for a failed or timed-out latest outcome" do
      failed = [
        ev(61, "after_doing", "started", %{attempt: 1}),
        ev(70, "after_doing", "failed", %{attempt: 1, failed_command: "mix credo"})
      ]

      timed_out = [
        ev(61, "after_doing", "started", %{attempt: 1}),
        ev(70, "after_doing", "failed", %{attempt: 1, reason_code: "timed_out"})
      ]

      assert failed |> Steps.latest_hook_outcome(@claimed_at) |> Liveness.failed?()

      outcome = Steps.latest_hook_outcome(timed_out, @claimed_at)
      assert %{timed_out: true, state: "failed"} = outcome
      assert Liveness.failed?(outcome)
    end

    test "Liveness failed? is false once a newer attempt has started" do
      events = [
        ev(61, "after_doing", "started", %{attempt: 1}),
        ev(70, "after_doing", "failed", %{attempt: 1, failed_command: "mix test"}),
        ev(90, "after_doing", "started", %{attempt: 2})
      ]

      outcome = Steps.latest_hook_outcome(events, @claimed_at)

      assert %{hook: "after_doing", attempt: 2, state: "started", failed_command: nil} = outcome
      refute Liveness.failed?(outcome)
    end

    test "a later outcome of another hook clears Failed" do
      events = [
        ev(70, "after_doing", "failed", %{attempt: 1}),
        ev(90, "before_review", "finished", %{attempt: 1})
      ]

      outcome = Steps.latest_hook_outcome(events, @claimed_at)

      assert %{hook: "before_review", state: "finished"} = outcome
      refute Liveness.failed?(outcome)
    end

    test "Liveness failed? ignores outcomes from an earlier claim of the task" do
      earlier = [ev(-60, "after_doing", "failed", %{attempt: 1, failed_command: "mix test"})]

      assert Steps.latest_hook_outcome(earlier, @claimed_at) == nil
      refute earlier |> Steps.latest_hook_outcome(@claimed_at) |> Liveness.failed?()

      current = earlier ++ [ev(5, "before_doing", "finished", %{attempt: 1})]

      assert %{hook: "before_doing", state: "finished"} =
               Steps.latest_hook_outcome(current, @claimed_at)
    end

    test "Steps latest_hook_outcome is nil for a task with no outcomes" do
      assert Steps.latest_hook_outcome([], @claimed_at) == nil
      assert Steps.latest_hook_outcome([ev(5, "explorer", "started")], @claimed_at) == nil
      assert Steps.latest_hook_outcome([ev(5, "after_doing", "failed")], nil) == nil
    end

    test "a legacy result_payload outcome with no attempt and no start" do
      events = [
        ev(1, "before_doing", "finished", %{source: "result_payload"}),
        ev(70, "after_doing", "failed", %{source: "result_payload", failed_command: "mix test"})
      ]

      outcome = Steps.latest_hook_outcome(events, @claimed_at)

      assert %{hook: "after_doing", attempt: nil, state: "failed"} = outcome
      assert Liveness.failed?(outcome)
    end

    test "a task in Review whose before_review failed and was retried" do
      failed = [
        ev(80, "before_review", "failed", %{attempt: 1, failed_command: "git merge"})
      ]

      retried = failed ++ [ev(95, "before_review", "started", %{attempt: 2})]

      assert failed |> Steps.latest_hook_outcome(@claimed_at) |> Liveness.failed?()
      refute retried |> Steps.latest_hook_outcome(@claimed_at) |> Liveness.failed?()
    end

    test "at the same instant the later hook, then the later attempt, then a terminal event wins" do
      same_attempt = [
        ev(70, "after_doing", "failed", %{attempt: 1}),
        ev(70, "after_doing", "started", %{attempt: 1})
      ]

      retry = [
        ev(70, "after_doing", "failed", %{attempt: 1}),
        ev(70, "after_doing", "started", %{attempt: 2})
      ]

      two_hooks = [
        ev(70, "before_review", "finished", %{attempt: 1}),
        ev(70, "after_doing", "failed", %{attempt: 2})
      ]

      assert %{state: "failed"} = Steps.latest_hook_outcome(same_attempt, @claimed_at)

      retried = Steps.latest_hook_outcome(retry, @claimed_at)
      assert %{attempt: 2, state: "started"} = retried
      refute Liveness.failed?(retried)

      assert %{hook: "before_review", state: "finished"} =
               Steps.latest_hook_outcome(two_hooks, @claimed_at)
    end
  end

  describe "build/3 for an ended claim" do
    test "shows no current step, and one still running as done" do
      events = [ev(1, "explorer", "finished"), ev(5, "planner", "started")]

      assert %{"planner" => :current} = events |> Steps.build(@claimed_at) |> statuses()

      ended = Steps.build(events, @claimed_at, ended: true)
      assert %{"explorer" => :done, "planner" => :done} = statuses(ended)
      refute Enum.any?(ended, &(&1.status == :current))
      assert Steps.current(events, @claimed_at, ended: true) == nil
    end
  end

  describe "hooks/3" do
    test "keeps every attempt of every hook, oldest first" do
      events = [
        ev(90, "after_doing", "started", %{attempt: 2}),
        ev(61, "after_doing", "started", %{attempt: 1}),
        ev(70, "after_doing", "failed", %{attempt: 1, failed_command: "mix test", reason: "no"}),
        ev(3, "before_doing", "finished", %{attempt: 1, duration_ms: 2_500}),
        ev(5, "explorer", "started")
      ]

      assert [before_doing, failed, retry] = Steps.hooks(events, @claimed_at)

      assert %{hook: "before_doing", attempt: 1, state: "finished", duration_ms: 2_500} =
               before_doing

      assert failed == %{
               hook: "after_doing",
               attempt: 1,
               state: "failed",
               running: false,
               started_at: at(61),
               ended_at: at(70),
               duration_ms: 9_000,
               failed_command: "mix test",
               timed_out: false
             }

      assert %{attempt: 2, state: "started", running: true, ended_at: nil, duration_ms: nil} =
               retry
    end

    test "an attempt that never reported its end is not running once later work started" do
      events = [
        ev(1, "before_doing", "started", %{attempt: 1}),
        ev(5, "explorer", "started")
      ]

      assert [%{state: "started", running: false}] = Steps.hooks(events, @claimed_at)

      open = [ev(1, "after_doing", "started", %{attempt: 1})]
      assert [%{running: true}] = Steps.hooks(open, @claimed_at)
      assert [%{running: false}] = Steps.hooks(open, @claimed_at, ended: true)
    end

    test "an unnumbered outcome ends the newest open attempt, else is its own row" do
      outcome = ev(70, "after_doing", "finished", %{source: "result_payload"})

      open = [
        ev(50, "after_doing", "failed", %{attempt: 1}),
        ev(61, "after_doing", "started", %{attempt: 2}),
        outcome
      ]

      assert [%{attempt: 1, state: "failed"}, %{attempt: 2, state: "finished", ended_at: ended}] =
               Steps.hooks(open, @claimed_at)

      assert ended == at(70)

      assert [%{attempt: nil, state: "finished", started_at: nil}] =
               Steps.hooks([outcome], @claimed_at)

      closed = [ev(50, "after_doing", "failed", %{attempt: 1}), outcome]

      assert [%{attempt: 1, state: "failed"}, %{attempt: nil, state: "finished"}] =
               Steps.hooks(closed, @claimed_at)
    end

    test "leaves out an earlier claim's runs and returns nothing without a claim" do
      events = [ev(-5, "after_doing", "failed", %{attempt: 1})]

      assert Steps.hooks(events, @claimed_at) == []
      assert Steps.hooks(events, nil) == []
    end
  end

  # A task sent back from Review keeps its claim. D529.
  describe "a second round of one claim" do
    @returned_at DateTime.add(@claimed_at, 1_000)
    @second [needs_review: true, returned_at: @returned_at]

    defp first_round, do: full_workflow()
    defp current(events, opts \\ @second), do: Steps.current(events, @claimed_at, opts)
    defp second(events, opts \\ @second), do: Steps.build(events, @claimed_at, opts)

    test "steps: a step reported after a return to Doing is the current one" do
      events = first_round() ++ [ev(1_100, "explorer", "started")]
      assert current(events) == {"explorer", at(1_100)}

      events = events ++ [ev(1_200, "explorer", "finished")]
      assert current(events) == {"implementation", at(1_200)}

      events = events ++ [ev(1_300, "reviewer", "started")]
      assert current(events) == {"reviewer", at(1_300)}
      assert %{duration_ms: 100_000} = events |> second() |> step("implementation")

      events = events ++ [ev(1_400, "after_doing", "started", %{attempt: 2})]
      assert current(events) == {"after_doing", at(1_400)}
      assert events |> second() |> Enum.count(&(&1.status == :current)) == 1
    end

    test "steps: the review gate of the second round starts at its own before_review" do
      events =
        first_round() ++
          [ev(1_500, "complete", "finished"), ev(1_510, "before_review", "finished")]

      assert current(events) == {"review_gate", at(1_510)}
    end

    test "steps: a running hook in the second round is Running" do
      # Counted on from the first round, from 1 again, or not at all.
      for attempt <- [2, 1, nil] do
        events = first_round() ++ [ev(1_100, "after_doing", "started", %{attempt: attempt})]
        runs = Steps.hooks(events, @claimed_at, @second)

        assert [
                 %{hook: "before_doing", running: false},
                 %{hook: "after_doing", state: "finished", running: false},
                 %{hook: "before_review", state: "finished", running: false},
                 %{hook: "after_doing", state: "started", running: true, attempt: ^attempt}
               ] = runs
      end
    end

    test "steps: the first round's results are kept" do
      first = Steps.build(first_round(), @claimed_at, needs_review: true)
      events = first_round() ++ [ev(1_300, "reviewer", "started")]
      steps = second(events)

      for name <- ~w(claim before_doing explorer planner implementation after_doing complete) do
        assert step(steps, name) == step(first, name), name
      end

      assert %Step{status: :current, started_at: started} = step(steps, "reviewer")
      assert started == at(1_300)

      runs = Steps.hooks(first_round(), @claimed_at)
      assert Steps.hooks(events, @claimed_at, @second) == runs
    end

    test "steps: a return with no new events shows no current step" do
      assert {"review_gate", _at} = current(first_round(), needs_review: true)
      assert current(first_round()) == nil

      gate = first_round() |> second() |> step("review_gate")
      assert gate.status == :done
      refute first_round() |> hooks(@second) |> Enum.any?(& &1.running)
    end

    test "steps: only the latest round decides the current step" do
      second_round = [
        ev(1_100, "reviewer", "started"),
        ev(1_200, "after_doing", "finished", %{attempt: 2}),
        ev(1_300, "before_review", "finished", %{attempt: 2})
      ]

      third = [needs_review: true, returned_at: at(2_000)]
      events = first_round() ++ second_round

      assert current(events) == {"review_gate", at(1_300)}
      assert current(events, third) == nil

      events = events ++ [ev(2_100, "planner", "started")]
      assert current(events, third) == {"planner", at(2_100)}

      after_doing = for %{hook: "after_doing"} = run <- hooks(events, third), do: run.attempt
      assert after_doing == [1, 2]
    end

    test "steps: a third round keeps the two before it apart" do
      third = [needs_review: true, returned_at: at(2_000)]

      # An agent that reports no hook run sends outcomes with no attempt number, and
      # one that lost its place counts from 1 again.
      for attempt <- [nil, 1] do
        round = fn from ->
          [
            ev(from, "explorer", "started"),
            ev(from + 10, "explorer", "finished"),
            ev(from + 50, "before_review", "finished", %{attempt: attempt})
          ]
        end

        events = round.(100) ++ round.(1_100)
        runs = hooks(events, third)
        assert Enum.map(runs, & &1.ended_at) == [at(150), at(1_150)]

        # The step's own time in the second round, not the time across both.
        explorer = events |> second(third) |> step("explorer")
        assert %{status: :done, duration_ms: 10_000} = explorer
        assert explorer.started_at == at(1_100)
      end
    end

    defp hooks(events, opts), do: Steps.hooks(events, @claimed_at, opts)

    test "steps: a late event of an earlier round does not become current" do
      late = ev(990, "before_review", "started", %{attempt: 2})
      assert current(first_round() ++ [late]) == nil

      working = ev(1_100, "explorer", "started")
      assert current(first_round() ++ [working, late]) == {"explorer", at(1_100)}
      runs = hooks(first_round() ++ [working, late], @second)
      refute Enum.any?(runs, & &1.running)
    end

    test "steps: an after_review about the first round does not hide the second round's step" do
      after_review = ev(1_001, "after_review", "started", %{attempt: 1})
      assert current(first_round() ++ [after_review]) == nil

      events = first_round() ++ [after_review, ev(1_100, "explorer", "started")]
      assert current(events) == {"explorer", at(1_100)}

      submitted = [
        ev(1_200, "before_review", "finished"),
        ev(1_300, "after_review", "started", %{attempt: 2})
      ]

      assert current(events ++ submitted) == {"after_review", at(1_300)}
    end

    test "steps: a return from before the claim starts no round" do
      after_review = [ev(100, "after_review", "started")]

      for returned_at <- [at(-5), at(0), nil] do
        opts = [needs_review: true, returned_at: returned_at]
        assert current(first_round(), opts) == {"review_gate", at(80)}
        assert current(after_review, opts) == {"after_review", at(100)}
      end
    end

    test "steps: a first-round failure is not the second round's outcome" do
      failed = first_round() ++ [ev(90, "before_review", "failed", %{attempt: 2})]
      assert %{state: "failed"} = Steps.latest_hook_outcome(failed, @claimed_at)
      assert Steps.latest_hook_outcome(failed, @claimed_at, @second) == nil

      again = failed ++ [ev(1_100, "after_doing", "failed", %{attempt: 2})]

      assert %{hook: "after_doing", state: "failed"} =
               Steps.latest_hook_outcome(again, @claimed_at, @second)
    end

    test "steps: an ended claim shows each step's last result and no current one" do
      events =
        first_round() ++
          [ev(1_100, "reviewer", "started"), ev(1_160, "reviewer", "finished")]

      steps = second(events, [ended: true] ++ @second)
      assert %{status: :done, duration_ms: 60_000} = step(steps, "reviewer")
      assert %{status: :done, duration_ms: 8_000} = step(steps, "explorer")
      refute Enum.any?(steps, &(&1.status == :current))
    end
  end

  describe "vocabulary" do
    test "Steps names agree with WorkflowSteps.canonical_step_names" do
      canonical = WorkflowSteps.canonical_step_names()
      assert Enum.filter(ActivityEvent.steps(), &(&1 in canonical)) == canonical
    end
  end

  defp full_workflow do
    [
      ev(1, "before_doing", "finished", %{attempt: 1}),
      ev(2, "explorer", "started"),
      ev(10, "explorer", "finished"),
      ev(11, "planner", "skipped", %{reason_code: "decision_matrix_skip"}),
      ev(50, "reviewer", "started"),
      ev(60, "reviewer", "finished"),
      ev(61, "after_doing", "started", %{attempt: 1}),
      ev(70, "after_doing", "finished", %{attempt: 1}),
      ev(71, "complete", "finished"),
      ev(72, "before_review", "started", %{attempt: 1}),
      ev(80, "before_review", "finished", %{attempt: 1})
    ]
  end
end
