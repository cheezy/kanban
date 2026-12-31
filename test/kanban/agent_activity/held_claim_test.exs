defmodule Kanban.AgentActivity.HeldClaimTest do
  use ExUnit.Case, async: true

  import Kanban.AgentActivityFixtures, only: [step_event: 5]

  alias Kanban.AgentActivity.HeldClaim

  @base ~U[2026-12-19 10:00:00.000000Z]

  defp event(id, seconds, step, state, extra \\ %{}) do
    fields = %{
      id: id,
      source: "live",
      attempt: nil,
      duration_ms: nil,
      reason_code: nil,
      failed_command: nil
    }

    step_event(@base, seconds, step, state, Map.merge(fields, extra))
  end

  defp claim(events), do: %{claim_at: @base, needs_review: false, events: events}

  defp ids(events), do: Enum.map(events, & &1.id)

  defp add_all(events), do: Enum.reduce(events, claim([]), &HeldClaim.add_event(&2, &1))

  describe "insert_event/2" do
    test "puts an event that arrives late in its place by occurred_at" do
      events = [event(3, 30, "planner", "started"), event(1, 10, "explorer", "started")]
      late = event(2, 20, "explorer", "finished")

      assert events |> Enum.reverse() |> HeldClaim.insert_event(late) |> ids() == [1, 2, 3]
    end

    test "orders events of the same time by id" do
      first = event(1, 10, "explorer", "started")
      second = event(2, 10, "explorer", "finished")

      assert [second] |> HeldClaim.insert_event(first) |> ids() == [1, 2]
      assert [first] |> HeldClaim.insert_event(second) |> ids() == [1, 2]
    end

    test "an event delivered twice is kept once" do
      event = event(1, 10, "explorer", "started")

      assert HeldClaim.insert_event([event], event) == [event]
    end

    test "a live outcome replaces the same hook's outcome from a result payload" do
      result = event(1, 10, "after_doing", "finished", %{source: "result_payload"})
      live = event(2, 5, "after_doing", "finished", %{attempt: 1})

      assert [result] |> HeldClaim.insert_event(live) |> ids() == [2]
    end

    test "a result payload's outcome is not added beside a live one" do
      result = event(2, 10, "after_doing", "failed", %{source: "result_payload"})
      live = event(1, 5, "after_doing", "finished", %{attempt: 1})

      assert HeldClaim.insert_event([live], result) == [live]
    end

    test "a live start, or another hook's outcome, leaves a result outcome alone" do
      result = event(1, 10, "after_doing", "finished", %{source: "result_payload"})

      for other <- [event(2, 5, "after_doing", "started"), event(2, 5, "before_doing", "failed")] do
        assert [result] |> HeldClaim.insert_event(other) |> ids() == [2, 1]
      end
    end
  end

  describe "a second round of the claim" do
    defp second_round(events),
      do: events |> claim() |> Map.put(:returned_at, DateTime.add(@base, 100))

    test "keeps the first round's outcomes beside the second's, in either order" do
      result = event(1, 10, "after_doing", "finished", %{source: "result_payload"})
      live = event(2, 110, "after_doing", "finished", %{attempt: 1})
      assert [result] |> second_round() |> HeldClaim.add_event(live) |> kept() == [1, 2]

      live = event(1, 10, "after_doing", "finished", %{attempt: 1})
      result = event(2, 110, "after_doing", "finished", %{source: "result_payload"})
      assert [live] |> second_round() |> HeldClaim.add_event(result) |> kept() == [1, 2]
    end

    test "a before_review that ends after the return replaces its result from before it" do
      result = event(1, 90, "before_review", "finished", %{source: "result_payload"})
      live = event(2, 105, "before_review", "finished", %{attempt: 1})
      claim = [result] |> second_round() |> HeldClaim.add_event(live)
      assert kept(claim) == [2]

      # The second round's own result is still kept.
      work = event(3, 110, "after_doing", "finished", %{attempt: 2})
      result = event(4, 120, "before_review", "finished", %{source: "result_payload"})
      claim = claim |> HeldClaim.add_event(work) |> HeldClaim.add_event(result)
      assert kept(claim) == [2, 3, 4]
    end

    test "still keeps one outcome of a hook in one round" do
      for at <- [10, 110] do
        result = event(1, at, "after_doing", "finished", %{source: "result_payload"})
        live = event(2, at + 1, "after_doing", "finished", %{attempt: 1})
        assert [result] |> second_round() |> HeldClaim.add_event(live) |> kept() == [2]
        assert [live] |> second_round() |> HeldClaim.add_event(result) |> kept() == [2]
      end
    end

    test "derives the step and the failure from the second round" do
      claim =
        second_round([
          event(1, 10, "explorer", "started"),
          event(2, 50, "before_review", "failed", %{attempt: 1})
        ])

      assert HeldClaim.step_state(claim) == %{step: nil, step_started_at: nil}
      assert HeldClaim.hook_outcome(claim) == nil

      claim = HeldClaim.add_event(claim, event(3, 120, "after_doing", "failed", %{attempt: 1}))
      assert %{failed: true} = HeldClaim.hook_outcome(claim)

      claim = HeldClaim.add_event(claim, event(4, 130, "after_doing", "started", %{attempt: 2}))
      assert %{step: "after_doing", step_started_at: at} = HeldClaim.step_state(claim)
      assert at == DateTime.add(@base, 130)
      assert %{failed: false} = HeldClaim.hook_outcome(claim)
    end

    defp kept(claim), do: ids(claim.events)
  end

  describe "step_opts/1" do
    test "are the claim's review and return, with neither known by default" do
      returned_at = DateTime.add(@base, 100)

      assert HeldClaim.step_opts(%{needs_review: true, returned_at: returned_at}) ==
               [needs_review: true, returned_at: returned_at]

      assert HeldClaim.step_opts(%{needs_review: nil}) == [needs_review: false, returned_at: nil]
    end
  end

  describe "since?/2" do
    test "holds for an event dated and received at the claim or later" do
      event = event(1, 0, "explorer", "started", %{inserted_at: @base})
      assert HeldClaim.since?(event, @base)
    end

    test "is false for an event dated before the claim, however late it was received" do
      event = event(1, -1, "explorer", "started", %{inserted_at: DateTime.add(@base, 60)})
      refute HeldClaim.since?(event, @base)
    end

    test "is false for an event received before the claim, whatever its date" do
      event = event(1, 60, "explorer", "started", %{inserted_at: DateTime.add(@base, -1)})
      refute HeldClaim.since?(event, @base)
    end

    test "goes by the date of an event that carries no time of receipt" do
      assert 1 |> event(0, "explorer", "started") |> HeldClaim.since?(@base)
      refute 1 |> event(-1, "explorer", "started") |> HeldClaim.since?(@base)
    end

    test "is false with no claim time" do
      refute 1 |> event(0, "explorer", "started") |> HeldClaim.since?(nil)
    end
  end

  describe "add_event/2" do
    test "ignores an event from before the claim" do
      claim = claim([])

      assert HeldClaim.add_event(claim, event(1, -1, "explorer", "started")) == claim
    end

    test "ignores an event received before the claim, though a clock ahead dated it after" do
      claim = claim([])
      ahead = event(1, 30, "explorer", "started", %{inserted_at: DateTime.add(@base, -1)})

      assert HeldClaim.add_event(claim, ahead) == claim
    end

    test "keeps an event at the moment of the claim" do
      assert [%{id: 1}] = add_all([event(1, 0, "explorer", "started")]).events
    end

    test "gives one result for every order of arrival" do
      events = [
        event(1, 10, "after_doing", "started", %{attempt: 1}),
        event(2, 20, "after_doing", "failed", %{attempt: 1}),
        event(3, 30, "after_doing", "started", %{attempt: 2}),
        event(4, 40, "after_doing", "finished", %{attempt: 2})
      ]

      in_order = add_all(events)

      for a <- events, b <- events -- [a], c <- events -- [a, b], d <- events -- [a, b, c] do
        assert add_all([a, b, c, d]) == in_order
      end

      assert %{failed: false, last_hook_outcome: %{attempt: 2}} =
               HeldClaim.hook_outcome(in_order)
    end
  end

  describe "step_state/1 and hook_outcome/1" do
    test "are empty for a claim with no events" do
      assert [] |> claim() |> HeldClaim.step_state() == %{step: nil, step_started_at: nil}
      assert [] |> claim() |> HeldClaim.hook_outcome() == nil
    end

    test "a step that finished is no longer running, even when its start arrives last" do
      started = event(1, 10, "explorer", "started")
      finished = event(2, 20, "explorer", "finished")

      assert %{step: "explorer"} = [started] |> add_all() |> HeldClaim.step_state()
      assert add_all([finished, started]) == add_all([started, finished])

      assert %{step: "implementation"} =
               [finished, started] |> add_all() |> HeldClaim.step_state()
    end

    test "an earlier attempt's failure arriving last does not mark a passed hook failed" do
      passed = event(2, 20, "after_doing", "finished", %{attempt: 2})
      failed = event(1, 10, "after_doing", "failed", %{attempt: 1})

      assert %{failed: false} = [passed, failed] |> add_all() |> HeldClaim.hook_outcome()
    end
  end
end
