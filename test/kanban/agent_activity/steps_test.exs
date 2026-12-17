defmodule Kanban.AgentActivity.StepsTest do
  use ExUnit.Case, async: true

  import Kanban.AgentActivityFixtures, only: [step_event: 5]

  alias Kanban.AgentActivity.ActivityEvent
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
