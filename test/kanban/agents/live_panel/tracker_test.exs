defmodule Kanban.Agents.LivePanel.TrackerTest do
  use ExUnit.Case, async: true

  import Kanban.AgentActivityFixtures, only: [step_event: 5]

  alias Kanban.Agents.LivePanel.Tracker

  @from ~U[2026-12-17 10:00:00.500000Z]
  @secret "ghp_abcdefghij0123456789"

  defp ev(seconds, step, state, extra \\ %{}),
    do:
      step_event(
        @from,
        seconds,
        step,
        state,
        Map.merge(%{id: System.unique_integer([:positive, :monotonic]), source: "live"}, extra)
      )

  defp at(seconds), do: @from |> DateTime.add(seconds) |> DateTime.truncate(:second)

  defp task(attrs) do
    Map.merge(
      %{
        status: :completed,
        column: %{name: "Done"},
        needs_review: false,
        review_requested_at: nil,
        reviewed_at: nil,
        completed_at: at(100),
        workflow_steps: nil
      },
      attrs
    )
  end

  defp track(attrs, events, window, ended),
    do: attrs |> task() |> Tracker.build(events, window, ended)

  defp step(%{steps: steps}, name), do: Enum.find(steps, &(&1.name == name))
  defp entry(name, attrs \\ %{}), do: Map.merge(%{"name" => name, "dispatched" => true}, attrs)

  test "only events inside the claim's window count, oldest first" do
    events = [
      ev(50, "planner", "started"),
      ev(-1, "explorer", "failed"),
      ev(0, "explorer", "started"),
      ev(90, "reviewer", "started")
    ]

    tracker = track(%{}, events, {@from, DateTime.add(@from, 90)}, true)

    assert Enum.map(tracker.log, & &1.step) == ["explorer", "planner"]
    assert step(tracker, "reviewer").status == :pending
    assert tracker.source == :events
  end

  test "workflow_steps fill the steps no event reported and never replace a reported one" do
    events = [ev(1, "explorer", "started"), ev(11, "explorer", "finished")]

    steps = [
      entry("explorer", %{"duration_ms" => 99}),
      entry("planner", %{"duration_ms" => 2_000}),
      entry("reviewer", %{"dispatched" => false, "reason" => "small"})
    ]

    tracker = track(%{workflow_steps: steps}, events, {@from, nil}, true)

    assert %{status: :done, duration_ms: 10_000} = step(tracker, "explorer")
    assert %{status: :done, duration_ms: 2_000} = step(tracker, "planner")
    assert %{status: :skipped, reason: "small"} = step(tracker, "reviewer")
    assert tracker.source == :events
  end

  test "a legacy task's tracker comes from workflow_steps alone, old step names included" do
    steps = [
      entry("Explore", %{"duration_ms" => 1_000}),
      entry("Plan", %{"skipped" => true, "reason" => "small"}),
      entry("Implement", %{"duration_ms" => "12"}),
      entry("Review", %{"status" => "failed"}),
      entry("Verify"),
      entry("after_doing", %{"duration_ms" => 0, "exit_code" => 1}),
      entry("before_review", %{"duration_ms" => 0}),
      "not a map"
    ]

    tracker = track(%{workflow_steps: steps}, [], {@from, nil}, true)

    assert tracker.source == :workflow_steps
    assert tracker.hooks == [] and tracker.log == []
    assert %{status: :done, duration_ms: 1_000} = step(tracker, "explorer")
    assert %{status: :skipped, reason: "small"} = step(tracker, "planner")
    assert %{status: :done, duration_ms: nil} = step(tracker, "implementation")
    assert step(tracker, "reviewer").status == :failed
    assert %{status: :failed, duration_ms: nil} = step(tracker, "after_doing")
    assert %{status: :done, duration_ms: nil} = step(tracker, "before_review")
    assert %{status: :done, ended_at: ended_at} = step(tracker, "complete")
    assert ended_at == at(100)
    names = Enum.map(tracker.steps, & &1.name)
    assert names == Enum.uniq(names)
  end

  test "a completed task with no claim time still shows its workflow_steps" do
    steps = [entry("explorer"), entry("reviewer")]

    tracker =
      track(
        %{workflow_steps: steps},
        [ev(1, "planner", "started")],
        {nil, nil},
        true
      )

    assert step(tracker, "claim").status == :pending
    assert step(tracker, "explorer").status == :done
    assert step(tracker, "planner").status == :pending
    assert tracker.log == []
    refute step(tracker, "review_gate")
  end

  test "with no claim time and no workflow_steps there is nothing to show" do
    assert %{steps: [], hooks: [], log: [], source: :events} =
             track(%{}, [ev(1, "planner", "started")], {nil, nil}, true)
  end

  test "workflow_steps are left out while the task is back in Doing for changes" do
    doing =
      task(%{
        status: :in_progress,
        column: %{name: "Doing"},
        completed_at: nil,
        review_requested_at: at(50),
        workflow_steps: [entry("explorer")]
      })

    tracker = Tracker.build(doing, [], {@from, nil}, false)

    assert step(tracker, "explorer").status == :pending
    assert step(tracker, "complete").status == :pending
    assert tracker.source == :events
  end

  test "workflow_steps of a later claim are left out of an earlier one" do
    later = task(%{completed_at: at(200), workflow_steps: [entry("explorer")]})
    tracker = Tracker.build(later, [], {@from, DateTime.add(@from, 150)}, true)

    assert step(tracker, "explorer").status == :pending
    assert step(tracker, "complete").status == :pending
  end

  test "a submission in the claim's own second belongs to it" do
    same_second = task(%{completed_at: at(0), workflow_steps: [entry("explorer")]})
    assert DateTime.before?(same_second.completed_at, @from)

    tracker = Tracker.build(same_second, [], {@from, nil}, true)
    assert step(tracker, "explorer").status == :done
  end

  test "a task in Review waits at the review gate, and a reviewed one has passed it" do
    review =
      task(%{
        status: :in_progress,
        column: %{name: "Review"},
        needs_review: true,
        completed_at: nil,
        review_requested_at: at(50),
        workflow_steps: [entry("explorer")]
      })

    waiting = Tracker.build(review, [], {@from, nil}, false)
    assert %{status: :current, started_at: since} = step(waiting, "review_gate")
    assert since == at(50)
    assert step(waiting, "complete").status == :done

    reviewed =
      Map.merge(review, %{
        status: :completed,
        column: %{name: "Done"},
        reviewed_at: at(80),
        completed_at: at(80)
      })

    done = Tracker.build(reviewed, [], {@from, nil}, true)
    assert %{status: :done, ended_at: ended_at} = step(done, "review_gate")
    assert ended_at == at(80)
    refute Enum.any?(done.steps, &(&1.status == :current))
  end

  test "an ended claim left in Review does not wait at the review gate" do
    review = %{
      status: :in_progress,
      column: %{name: "Review"},
      needs_review: true,
      completed_at: nil,
      review_requested_at: at(50)
    }

    events = [ev(1, "explorer", "started")]
    assert step(track(review, events, {@from, nil}, false), "review_gate").status == :current

    ended = track(review, events, {@from, nil}, true)
    assert step(ended, "complete").status == :done
    refute Enum.any?(ended.steps, &(&1.status == :current))
  end

  test "a hook with no end runs only while its step is the current one" do
    open = [ev(1, "before_review", "started")]
    doing = %{status: :in_progress, column: %{name: "Doing"}, completed_at: nil}

    running = track(doing, open, {@from, nil}, false)
    assert step(running, "before_review").status == :current
    assert [%{hook: "before_review", running: true}] = running.hooks

    for needs_review <- [true, false] do
      in_review =
        Map.merge(doing, %{
          column: %{name: "Review"},
          needs_review: needs_review,
          review_requested_at: at(50)
        })

      for hook <- ["after_doing", "before_review"] do
        tracker = track(in_review, [ev(1, hook, "started")], {@from, nil}, false)
        assert [%{hook: ^hook, state: "started", running: running}] = tracker.hooks
        assert running == (step(tracker, hook).status == :current)
      end
    end
  end

  test "a live step left open before a filled later one is not current" do
    tracker =
      track(
        %{workflow_steps: [entry("reviewer")]},
        [ev(1, "explorer", "started")],
        {@from, nil},
        false
      )

    refute Enum.any?(tracker.steps, &(&1.status == :current))
  end

  test "an ended claim has no current step and no running hook" do
    events = [ev(1, "after_doing", "started", %{attempt: 1})]

    live =
      track(%{completed_at: nil, status: :in_progress}, events, {@from, nil}, false)

    assert step(live, "after_doing").status == :current
    assert [%{running: true}] = live.hooks

    ended =
      track(%{completed_at: nil, status: :in_progress}, events, {@from, nil}, true)

    assert step(ended, "after_doing").status == :done
    assert [%{running: false}] = ended.hooks
  end

  test "a secret in a workflow_steps reason is redacted" do
    steps = [entry("planner", %{"skipped" => true, "reason" => "used #{@secret}"})]
    tracker = track(%{workflow_steps: steps}, [], {@from, nil}, true)

    assert "used " <> _ = step(tracker, "planner").reason
    refute inspect(tracker) =~ @secret
  end

  test "hook outcomes stored from a payload do not count as live reporting" do
    outcome = ev(1, "after_doing", "finished", %{source: "result_payload"})
    events = [outcome]

    tracker =
      track(%{workflow_steps: [entry("explorer")]}, events, {@from, nil}, true)

    assert tracker.source == :workflow_steps
    assert [%{hook: "after_doing", state: "finished"}] = tracker.hooks
    refute Tracker.live?(outcome)
  end
end
