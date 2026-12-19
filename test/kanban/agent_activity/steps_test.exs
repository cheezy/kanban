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
