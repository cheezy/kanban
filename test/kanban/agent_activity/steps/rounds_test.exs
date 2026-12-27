defmodule Kanban.AgentActivity.Steps.RoundsTest do
  use ExUnit.Case, async: true

  alias Kanban.AgentActivity.Steps.Rounds

  @claimed_at ~U[2026-12-17 10:00:00.250000Z]
  @returned_at ~U[2026-12-17 11:00:00.600123Z]

  defp ev(at, step \\ "explorer"), do: %{step: step, state: "started", occurred_at: at}

  describe "split/3" do
    test "leaves out events from before the claim and those with no time" do
      before = ev(~U[2026-12-17 09:59:59.000000Z])
      at_claim = ev(@claimed_at)

      assert Rounds.split([before, at_claim, ev(nil)], @claimed_at, nil) == {[], [at_claim]}
    end

    test "starts the latest round at the return" do
      first = ev(~U[2026-12-17 10:30:00.000001Z])
      second = ev(~U[2026-12-17 11:30:00.000001Z])

      assert Rounds.split([second, first], @claimed_at, @returned_at) == {[[first]], [second]}
    end

    test "tells the earlier rounds apart by their submissions" do
      [work, hook, submitted, gate, again, resubmitted] =
        for {step, minute} <-
              Enum.with_index(
                ~w(explorer after_doing before_review review_gate after_doing complete),
                10
              ),
            do: ev(DateTime.add(@claimed_at, minute, :minute), step)

      events = [resubmitted, gate, work, again, submitted, hook]

      assert Rounds.split(events, @claimed_at, @returned_at) ==
               {[[work, hook, submitted, gate], [again, resubmitted]], []}
    end

    test "events of one instant follow the order of the steps" do
      hook = ev(@claimed_at, "after_doing")
      submitted = ev(@claimed_at, "before_review")

      assert Rounds.split([submitted, hook], @claimed_at, @returned_at) ==
               {[[hook, submitted]], []}
    end

    test "a return that is not after the claim starts no round" do
      # A review step with no submission before it, which a round would hand back.
      event = ev(~U[2026-12-17 10:30:00.000001Z], "after_review")

      for returned_at <- [nil, @claimed_at, DateTime.add(@claimed_at, -60)] do
        assert Rounds.split([event], @claimed_at, returned_at) == {[], [event]}
      end
    end

    test "review steps belong to the earlier round until the task is submitted again" do
      stray = ev(~U[2026-12-17 11:00:01.000001Z], "after_review")
      submitted = ev(~U[2026-12-17 11:30:00.000001Z], "complete")
      own = ev(~U[2026-12-17 11:40:00.000001Z], "after_review")

      assert Rounds.split([stray], @claimed_at, @returned_at) == {[[stray]], []}

      assert Rounds.split([stray, submitted, own], @claimed_at, @returned_at) ==
               {[[stray]], [submitted, own]}

      # Also when the new round's work has already started.
      work = ev(@returned_at)

      assert Rounds.split([work, stray, submitted, own], @claimed_at, @returned_at) ==
               {[[stray]], [work, submitted, own]}
    end
  end

  describe "split/3 with a before_review that ends after the return" do
    @started ~U[2026-12-17 10:59:00.000001Z]

    test "it belongs to the submission that was sent back" do
      started = ev(@started, "before_review")
      ended = ev(~U[2026-12-17 11:00:05.000001Z], "before_review")
      work = ev(~U[2026-12-17 11:01:00.000001Z])

      assert Rounds.split([started, ended], @claimed_at, @returned_at) ==
               {[[started, ended]], []}

      assert Rounds.split([started, ended, work], @claimed_at, @returned_at) ==
               {[[started, ended]], [work]}
    end

    test "one after other work, or after a complete, is the new round's" do
      for step <- ["after_doing", "complete"] do
        first = ev(~U[2026-12-17 11:01:00.000001Z], step)
        hook = ev(~U[2026-12-17 11:02:00.000001Z], "before_review")

        assert Rounds.split([first, hook], @claimed_at, @returned_at) == {[], [first, hook]}
      end
    end
  end

  test "split/3 compares an event at its own precision" do
    # Whole seconds, milliseconds and microseconds, as clients send them.
    for at <- [
          ~U[2026-12-17 11:00:00.000000Z],
          ~U[2026-12-17 11:00:00Z],
          ~U[2026-12-17 11:00:00.600000Z],
          @returned_at
        ] do
      assert Rounds.split([ev(at)], @claimed_at, @returned_at) == {[], [ev(at)]}
    end

    for at <- [
          ~U[2026-12-17 10:59:59.000000Z],
          ~U[2026-12-17 11:00:00.599000Z],
          ~U[2026-12-17 11:00:00.600122Z]
        ] do
      assert Rounds.split([ev(at)], @claimed_at, @returned_at) == {[[ev(at)]], []}
    end
  end

  describe "beside/4" do
    @first ~U[2026-12-17 10:30:00.000001Z]
    @second ~U[2026-12-17 11:30:00.000001Z]

    test "is the events of the round the event is in" do
      [hook, submitted] = for step <- ~w(after_doing before_review), do: ev(@first, step)
      work = ev(@second)
      events = [hook, submitted, work]

      assert Rounds.beside(events, ev(@first), @claimed_at, @returned_at) == [hook, submitted]
      assert Rounds.beside(events, ev(@second, "reviewer"), @claimed_at, @returned_at) == [work]
      assert Rounds.beside(events, ev(@claimed_at), @claimed_at, nil) == events
    end

    test "a before_review after the return is beside the submission it is about" do
      hook = ev(@first, "after_doing")
      late = ev(@second, "before_review")

      assert Rounds.beside([hook], late, @claimed_at, @returned_at) == [hook]
      assert Rounds.beside([hook, ev(@second)], late, @claimed_at, @returned_at) == [ev(@second)]
    end

    test "is empty for an event from before the claim, and every event is in an unrecorded one" do
      before = ev(~U[2026-12-17 09:00:00.000000Z])

      assert Rounds.beside([ev(@first)], before, @claimed_at, nil) == []
      assert Rounds.beside([ev(@first)], before, nil, nil) == [ev(@first)]
    end
  end
end
