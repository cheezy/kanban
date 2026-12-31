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

  test "an event received before the claim is not in its window, whatever its date" do
    events = [
      ev(50, "after_doing", "failed", %{inserted_at: DateTime.add(@from, -1)}),
      ev(20, "explorer", "started", %{inserted_at: @from})
    ]

    tracker = track(%{}, events, {@from, nil}, false)

    assert Enum.map(tracker.log, & &1.step) == ["explorer"]
    assert tracker.hooks == []
    assert step(tracker, "after_doing").status == :pending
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

  # D529: a task sent back from Review keeps its claim.
  describe "a second round of the claim" do
    @first_round [
      {1, "explorer", "finished"},
      {40, "after_doing", "finished"},
      {41, "complete", "finished"},
      {49, "before_review", "finished"}
    ]

    defp first_round, do: for({s, step, state} <- @first_round, do: ev(s, step, state))

    defp sent_back(attrs \\ %{}) do
      Map.merge(
        %{
          status: :in_progress,
          column: %{name: "Doing"},
          needs_review: true,
          completed_at: nil,
          review_requested_at: at(50),
          returned_to_doing_at: DateTime.add(@from, 100)
        },
        attrs
      )
    end

    defp running(tracker), do: for(%{status: :current, name: name} <- tracker.steps, do: name)

    test "its step runs although later steps are done from the first round" do
      nothing_yet = track(sent_back(), first_round(), {@from, nil}, false)
      assert running(nothing_yet) == []

      events = first_round() ++ [ev(110, "reviewer", "started")]

      assert events |> then(&track(sent_back(), &1, {@from, nil}, false)) |> running() ==
               ["reviewer"]

      events = events ++ [ev(120, "after_doing", "started", %{attempt: 2})]
      tracker = track(sent_back(), events, {@from, nil}, false)
      assert running(tracker) == ["after_doing"]

      assert [
               %{hook: "after_doing", state: "finished", running: false},
               %{hook: "before_review", state: "finished", running: false},
               %{hook: "after_doing", state: "started", running: true}
             ] = tracker.hooks

      assert length(tracker.log) == 6
    end

    test "submitted again, it waits at the gate from that submission" do
      again = sent_back(%{column: %{name: "Review"}, review_requested_at: at(200)})
      waiting = track(again, first_round(), {@from, nil}, false)
      assert %{status: :current, started_at: since} = step(waiting, "review_gate")
      assert since == at(200)

      approved =
        Map.merge(again, %{
          status: :completed,
          column: %{name: "Done"},
          completed_at: at(260),
          reviewed_at: at(260)
        })

      done = track(approved, first_round(), {@from, nil}, true)

      assert %{status: :done, started_at: since, ended_at: ended} = step(done, "review_gate")
      assert {since, ended} == {at(200), at(260)}
    end

    test "submitted again, a gate from a before_review that ended after the return is not kept" do
      again = sent_back(%{column: %{name: "Review"}, review_requested_at: at(200)})
      late = first_round() ++ [ev(101, "before_review", "finished")]

      for events <- [late, late ++ [ev(150, "after_doing", "finished")]] do
        tracker = track(again, events, {@from, nil}, false)
        assert %{status: :current, started_at: since} = step(tracker, "review_gate")
        assert since == at(200)
      end

      # The new submission's own before_review starts its gate.
      own = late ++ [ev(150, "after_doing", "finished"), ev(205, "before_review", "finished")]
      gate = again |> track(own, {@from, nil}, false) |> step("review_gate")
      assert %{status: :current, started_at: since} = gate
      assert since == DateTime.add(@from, 205)
    end

    test "submitted again, its workflow_steps replace the first round's results" do
      first = [ev(30, "reviewer", "failed"), ev(35, "planner", "finished") | first_round()]
      again = %{column: %{name: "Review"}, review_requested_at: at(200)}

      entries = [
        entry("explorer", %{"dispatched" => false, "reason_code" => "decision_matrix_skip"}),
        entry("reviewer", %{"duration_ms" => 9_000}),
        entry("implementation", %{"duration_ms" => 5_000})
      ]

      again = Map.put(again, :workflow_steps, entries)
      events = first ++ [ev(120, "implementation", "failed")]
      tracker = again |> sent_back() |> track(events, {@from, nil}, false)

      assert %{status: :skipped, started_at: nil} = step(tracker, "explorer")
      assert %{status: :done, duration_ms: 9_000, started_at: nil} = step(tracker, "reviewer")
      # Not named again, so it keeps its result; one the new round reported wins.
      assert %{status: :done, ended_at: %DateTime{}} = step(tracker, "planner")
      assert %{status: :failed} = step(tracker, "implementation")
      # The new submission's own time.
      assert %{status: :done, started_at: submitted_at} = step(tracker, "complete")
      assert submitted_at == at(200)

      # Not submitted again yet, the first round's results stay.
      doing = track(sent_back(%{workflow_steps: entries}), first, {@from, nil}, false)
      assert %{status: :failed} = step(doing, "reviewer")
    end

    test "an ended claim that was not submitted again keeps the first round's gate" do
      released = sent_back(%{column: %{name: "Ready"}, status: :open})
      tracker = track(released, first_round(), {@from, nil}, true)
      assert %{status: :done, started_at: since} = step(tracker, "review_gate")
      assert since == DateTime.add(@from, 49)
    end

    test "returned_at/2 is nil for a return outside the claim's window" do
      window = {@from, DateTime.add(@from, 90)}
      assert Tracker.returned_at(sent_back(), {@from, nil}) == DateTime.add(@from, 100)
      assert Tracker.returned_at(sent_back(), window) == nil

      before_claim = sent_back(%{returned_to_doing_at: at(-9)})
      never = task(%{})
      assert Tracker.returned_at(before_claim, {@from, nil}) == nil
      assert Tracker.returned_at(never, {@from, nil}) == nil
    end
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
