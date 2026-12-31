defmodule Kanban.AgentActivity.LivenessTest do
  @moduledoc """
  The signal light of one held task (Live Agent View design, section 10.1):
  every state, the threshold boundaries, the precedence, and the heartbeat and
  last-signal rules it shares with `Kanban.Agents.Roster`.
  """
  use ExUnit.Case, async: true

  alias Kanban.AgentActivity.Liveness
  alias Kanban.Agents.Roster

  @now ~N[2026-12-19 12:00:00]
  @claimed_at ~U[2026-12-17 09:00:00Z]
  @thresholds %{active_minutes: 2, silent_minutes: 30, stuck_minutes: 60}

  defp ago(seconds), do: NaiveDateTime.add(@now, -seconds, :second)
  defp minutes_ago(minutes), do: ago(minutes * 60)

  defp task(column, attrs) do
    Map.merge(
      %{
        column: %{name: column},
        inserted_at: @claimed_at,
        claimed_at: @claimed_at,
        completed_at: nil,
        last_signal_at: nil,
        reviewed_at: nil,
        last_hook_outcome: nil
      },
      attrs
    )
  end

  defp doing(last_signal_at, attrs \\ %{}),
    do: task("Doing", Map.put(attrs, :last_signal_at, last_signal_at))

  defp review(last_signal_at, attrs \\ %{}),
    do: task("Review", Map.put(attrs, :last_signal_at, last_signal_at))

  defp state(task, thresholds \\ @thresholds, now \\ @now),
    do: Liveness.signal_state(task, thresholds, now)

  defp outcome(state, extra \\ %{}) do
    Map.merge(
      %{
        hook: "after_doing",
        attempt: 1,
        state: state,
        duration_ms: 9000,
        failed_command: nil,
        timed_out: false
      },
      extra
    )
  end

  describe "signal_state/3 active" do
    test "Liveness returns active for a signal under the active threshold" do
      assert state(doing(ago(30))) == :active
      assert state(doing(ago(90))) == :active
    end

    test "a signal one second under the active threshold is active" do
      assert state(doing(ago(119))) == :active
      assert state(review(ago(119))) == :active
    end

    test "a signal a moment ago is active in Doing and in Review" do
      assert state(doing(ago(1))) == :active
      assert state(review(ago(1))) == :active
    end

    test "a signal slightly in the future from clock skew is active" do
      assert state(doing(ago(-1))) == :active
      assert state(doing(ago(-30))) == :active
      assert state(review(ago(-5))) == :active
    end

    test "a signal at the same instant as now is active" do
      assert state(doing(@now)) == :active
    end
  end

  describe "signal_state/3 quiet" do
    test "Liveness returns quiet between the active and silent thresholds" do
      assert state(doing(minutes_ago(5))) == :quiet
      assert state(doing(minutes_ago(15))) == :quiet
      assert state(doing(minutes_ago(29))) == :quiet
    end

    test "a signal one second past the active threshold is quiet" do
      assert state(doing(ago(121))) == :quiet
      assert state(review(ago(121))) == :quiet
    end

    test "a signal one second under the silent threshold is quiet" do
      assert state(doing(ago(30 * 60 - 1))) == :quiet
    end
  end

  describe "signal_state/3 silent" do
    test "Liveness returns silent past the silent threshold for a Doing task" do
      assert state(doing(minutes_ago(31))) == :silent
      assert state(doing(minutes_ago(90))) == :silent
      assert state(doing(minutes_ago(24 * 60))) == :silent
    end

    test "a signal one second past the silent threshold is silent" do
      assert state(doing(ago(30 * 60 + 1))) == :silent
    end

    test "Liveness never returns silent for a task in Review" do
      refute state(review(minutes_ago(31))) == :silent
      refute state(review(minutes_ago(120))) == :silent
      refute state(review(minutes_ago(24 * 60))) == :silent
    end

    test "a Review task with an old signal is quiet, not silent" do
      assert state(review(minutes_ago(31))) == :quiet
      assert state(review(ago(30 * 60 + 1))) == :quiet
      assert state(review(minutes_ago(24 * 60))) == :quiet
    end

    test "a Review task is never silent past the stuck threshold either" do
      assert state(review(minutes_ago(61))) == :quiet
      assert state(review(minutes_ago(600))) == :quiet
    end

    test "a task in neither Doing nor Review is never silent" do
      assert state(task("Ready", %{last_signal_at: minutes_ago(90)})) == :quiet
      assert state(task("Done", %{last_signal_at: minutes_ago(90)})) == :quiet
    end

    test "a column that is missing or has no name is never silent" do
      stale = %{claimed_at: @claimed_at, last_signal_at: minutes_ago(90)}

      assert state(Map.put(stale, :column, nil)) == :quiet
      assert state(Map.put(stale, :column, %{})) == :quiet
    end

    test "a column name is matched as Roster matches it, trimmed and without case" do
      assert state(task(" doing ", %{last_signal_at: minutes_ago(90)})) == :silent
      assert state(task("REVIEW", %{last_signal_at: minutes_ago(90)})) == :quiet
    end
  end

  describe "signal_state/3 boundaries" do
    test "Liveness at exactly 2 and exactly 30 minutes" do
      assert state(doing(minutes_ago(2))) == :quiet
      assert state(doing(minutes_ago(30))) == :quiet
    end

    test "exactly 2 minutes is quiet, one second either side is not" do
      assert state(doing(ago(119))) == :active
      assert state(doing(ago(120))) == :quiet
      assert state(doing(ago(121))) == :quiet
    end

    test "exactly 30 minutes is quiet, one second over is silent" do
      assert state(doing(ago(1799))) == :quiet
      assert state(doing(ago(1800))) == :quiet
      assert state(doing(ago(1801))) == :silent
    end

    test "exactly 2 and 30 minutes in Review are quiet" do
      assert state(review(minutes_ago(2))) == :quiet
      assert state(review(minutes_ago(30))) == :quiet
    end

    test "the silent boundary agrees with Roster.stuck_task?/2 one second either side" do
      for seconds <- [1799, 1800, 1801] do
        task = doing(ago(seconds))

        assert state(task) == :silent == Roster.stuck_task?(task, @now)
      end
    end

    test "the boundaries follow the thresholds passed in" do
      custom = %{active_minutes: 5, silent_minutes: 10, stuck_minutes: 60}

      assert state(doing(minutes_ago(4)), custom) == :active
      assert state(doing(minutes_ago(5)), custom) == :quiet
      assert state(doing(minutes_ago(10)), custom) == :quiet
      assert state(doing(ago(601)), custom) == :silent
    end

    test "a microsecond signal inside the boundary second sorts by the microsecond" do
      boundary = minutes_ago(2)
      just_inside = NaiveDateTime.add(boundary, 1, :microsecond)
      just_outside = NaiveDateTime.add(boundary, -1, :microsecond)

      assert state(doing(just_inside)) == :active
      assert state(doing(just_outside)) == :quiet
    end

    test "a stuck_minutes threshold that is missing is not read" do
      assert state(doing(minutes_ago(45)), %{active_minutes: 2, silent_minutes: 30}) == :silent
    end
  end

  describe "signal_state/3 misconfigured thresholds" do
    test "active_minutes equal to silent_minutes leaves no quiet window" do
      equal = %{active_minutes: 10, silent_minutes: 10, stuck_minutes: 60}

      assert state(doing(ago(599)), equal) == :active
      assert state(doing(ago(600)), equal) == :quiet
      assert state(doing(ago(601)), equal) == :silent
    end

    test "active_minutes over silent_minutes lets silent win in Doing" do
      inverted = %{active_minutes: 30, silent_minutes: 10, stuck_minutes: 60}

      assert state(doing(minutes_ago(5)), inverted) == :active
      assert state(doing(minutes_ago(20)), inverted) == :silent
      assert state(doing(minutes_ago(40)), inverted) == :silent
    end

    test "active_minutes over silent_minutes still gives a Review task active or quiet" do
      inverted = %{active_minutes: 30, silent_minutes: 10, stuck_minutes: 60}

      assert state(review(minutes_ago(20)), inverted) == :active
      assert state(review(minutes_ago(40)), inverted) == :quiet
    end

    test "failed still wins over silent when the thresholds are inverted" do
      inverted = %{active_minutes: 30, silent_minutes: 10, stuck_minutes: 60}
      task = doing(minutes_ago(40), %{last_hook_outcome: outcome("failed")})

      assert state(task, inverted) == :failed
    end
  end

  describe "signal_state/3 failed" do
    test "Liveness returns failed when the latest hook outcome failed or timed out with no newer attempt" do
      failed = outcome("failed", %{failed_command: "mix test"})
      timed_out = outcome("failed", %{timed_out: true})

      assert state(doing(ago(30), %{last_hook_outcome: failed})) == :failed
      assert state(doing(ago(30), %{last_hook_outcome: timed_out})) == :failed
    end

    test "a failed hook in Review is failed" do
      assert state(review(ago(30), %{last_hook_outcome: outcome("failed")})) == :failed
    end

    test "a failed hook followed by a newer attempt that is running is not failed" do
      running = outcome("started", %{attempt: 2})

      assert state(doing(ago(30), %{last_hook_outcome: running})) == :active
      assert state(doing(minutes_ago(10), %{last_hook_outcome: running})) == :quiet
      assert state(review(minutes_ago(10), %{last_hook_outcome: running})) == :quiet
    end

    test "a failed hook followed by a newer attempt that finished is not failed" do
      finished = outcome("finished", %{attempt: 2})

      assert state(doing(ago(30), %{last_hook_outcome: finished})) == :active
      assert state(doing(minutes_ago(45), %{last_hook_outcome: finished})) == :silent
    end

    test "a newer attempt that is running does not hide silence" do
      running = outcome("started", %{attempt: 2})

      assert state(doing(minutes_ago(45), %{last_hook_outcome: running})) == :silent
    end

    test "failed wins over silent" do
      task = doing(minutes_ago(45), %{last_hook_outcome: outcome("failed")})

      assert state(task) == :failed
    end

    test "failed wins over quiet" do
      task = doing(minutes_ago(10), %{last_hook_outcome: outcome("failed")})

      assert state(task) == :failed
    end

    test "failed wins over active" do
      task = doing(ago(10), %{last_hook_outcome: outcome("failed")})

      assert state(task) == :failed
    end

    test "failed wins over silent in Review, where silent never applies" do
      task = review(minutes_ago(45), %{last_hook_outcome: outcome("failed")})

      assert state(task) == :failed
    end

    test "a hook outcome that finished, or none, is not failed" do
      assert state(doing(ago(30), %{last_hook_outcome: outcome("finished")})) == :active
      assert state(doing(ago(30), %{last_hook_outcome: nil})) == :active
    end
  end

  describe "signal_state/3 with no heartbeat" do
    test "Liveness returns nil for a task whose claim has sent no heartbeat" do
      assert state(doing(nil)) == nil
      assert state(review(nil)) == nil
    end

    test "a failed hook gives no state while the claim has sent no heartbeat" do
      failed = %{last_hook_outcome: outcome("failed")}

      assert state(doing(nil, failed)) == nil
      assert state(doing(@claimed_at, failed)) == nil
      assert state(review(nil, failed)) == nil
    end

    test "a last_signal_at in the claim's own second is not a heartbeat" do
      assert state(doing(~U[2026-12-17 09:00:00.000000Z])) == nil
      assert state(doing(~U[2026-12-17 09:00:00.999999Z])) == nil
      assert state(doing(~N[2026-12-17 09:00:00.500000])) == nil
    end

    test "a last_signal_at before the claim is not a heartbeat" do
      assert state(doing(~U[2026-12-17 08:59:59Z])) == nil
    end

    test "a signal in the second after the claim is a heartbeat" do
      assert state(doing(~U[2026-12-17 09:00:01Z])) == :silent
    end

    test "a task with no claimed_at has no heartbeat" do
      assert state(doing(ago(30), %{claimed_at: nil})) == nil
    end

    test "a task with no heartbeat gets nil however old its activity is" do
      assert state(doing(nil, %{reviewed_at: minutes_ago(500)})) == nil
      assert state(review(nil)) == nil
    end

    test "a legacy Doing task is nil, and left to the 60-minute stuck rule" do
      legacy = doing(@claimed_at)

      assert state(legacy) == nil
      assert Roster.stuck_task?(legacy, @now)
    end

    test "a legacy task returned to Doing is stuck 60 minutes after the return" do
      returned = &doing(@claimed_at, %{returned_to_doing_at: &1})

      assert 60 |> minutes_ago() |> returned.() |> state() == nil
      refute 60 |> minutes_ago() |> returned.() |> Roster.stuck_task?(@now)
      assert (60 * 60 + 1) |> ago() |> returned.() |> Roster.stuck_task?(@now)
    end
  end

  describe "signal_state/3 returning from review" do
    test "a Doing task returned from Review counts reviewed_at as the last sign of life" do
      returned = doing(minutes_ago(120), %{reviewed_at: minutes_ago(1)})

      assert state(returned) == :active
    end

    test "a Doing task returned from Review a while ago is quiet, not silent" do
      returned = doing(minutes_ago(120), %{reviewed_at: minutes_ago(10)})

      assert state(returned) == :quiet
    end

    test "a Doing task returned from Review goes silent once reviewed_at is old too" do
      returned = doing(minutes_ago(120), %{reviewed_at: minutes_ago(45)})

      assert state(returned) == :silent
    end

    test "a reviewed_at older than last_signal_at changes nothing" do
      assert state(doing(ago(30), %{reviewed_at: minutes_ago(120)})) == :active
      assert state(doing(minutes_ago(45), %{reviewed_at: minutes_ago(240)})) == :silent
    end

    test "a Review task waiting on a person keeps its signal age" do
      waiting = review(minutes_ago(120), %{reviewed_at: nil})

      assert state(waiting) == :quiet
    end

    test "reviewed_at agrees with Roster.stuck_task?/2" do
      for reviewed <- [1, 10, 45] do
        task = doing(minutes_ago(120), %{reviewed_at: minutes_ago(reviewed)})

        assert state(task) == :silent == Roster.stuck_task?(task, @now)
      end
    end

    test "Liveness counts silence from the return to Doing, not from an older verdict" do
      # Both after the claim, two days ago.
      old = minutes_ago(40 * 60)

      for verdict <- [nil, old], signal <- [minutes_ago(120), old] do
        returned = fn at -> doing(signal, %{reviewed_at: verdict, returned_to_doing_at: at}) end
        state_after = fn seconds -> seconds |> ago() |> returned.() |> state() end

        assert state_after.(5) == :active
        assert state_after.(10 * 60) == :quiet
        # Exactly at the threshold, then one second past it.
        assert state_after.(30 * 60) == :quiet
        assert state_after.(30 * 60 + 1) == :silent
        assert ago(5) |> returned.() |> Liveness.last_signal() == ago(5)
      end
    end

    test "a later signal or verdict still outranks the return to Doing" do
      old = %{returned_to_doing_at: minutes_ago(120)}

      assert state(doing(ago(30), old)) == :active
      verdict = Map.put(old, :reviewed_at, minutes_ago(10))
      assert state(doing(minutes_ago(240), verdict)) == :quiet
    end

    test "returned_to_doing_at agrees with Roster.stuck_task?/2" do
      for returned <- [1, 10, 45] do
        task = doing(minutes_ago(120), %{returned_to_doing_at: minutes_ago(returned)})

        assert Roster.stuck_task?(task, @now) == (returned == 45)
        assert state(task) == :silent == Roster.stuck_task?(task, @now)
      end
    end
  end

  describe "signal_state/3 inputs" do
    test "a DateTime last_signal_at and a NaiveDateTime last_signal_at give the same state" do
      for seconds <- [30, 120, 600, 1800, 1801, 7200] do
        naive = ago(seconds)
        aware = DateTime.from_naive!(naive, "Etc/UTC")

        assert state(doing(aware)) == state(doing(naive))
      end
    end

    test "now as a DateTime and as a NaiveDateTime give the same state" do
      aware = DateTime.from_naive!(@now, "Etc/UTC")

      for seconds <- [30, 120, 600, 1800, 1801, 7200] do
        assert state(doing(ago(seconds)), @thresholds, aware) == state(doing(ago(seconds)))
      end
    end

    test "claimed_at as a NaiveDateTime and as a DateTime give the same heartbeat" do
      signal = ago(30)

      assert state(doing(signal, %{claimed_at: ~N[2026-12-17 09:00:00]})) == :active
      assert state(doing(signal, %{claimed_at: ~U[2026-12-17 09:00:00Z]})) == :active
    end

    test "reviewed_at as a DateTime is read as a NaiveDateTime is" do
      reviewed_at = 30 |> ago() |> DateTime.from_naive!("Etc/UTC")
      returned = doing(minutes_ago(120), %{reviewed_at: reviewed_at})

      assert state(returned) == :active
    end

    test "a task with only the keys it needs gives a state, missing keys counting as nil" do
      minimal = %{column: %{name: "Doing"}, claimed_at: @claimed_at, last_signal_at: ago(30)}

      assert state(minimal) == :active
    end

    test "a task with no last_signal_at key has no heartbeat" do
      assert state(%{column: %{name: "Doing"}, claimed_at: @claimed_at}) == nil
    end

    test "a task with no claimed_at key has no heartbeat" do
      assert state(%{column: %{name: "Doing"}, last_signal_at: ago(30)}) == nil
    end

    test "a task with no last_hook_outcome key is not failed" do
      task = 30 |> ago() |> doing() |> Map.delete(:last_hook_outcome)

      assert state(task) == :active
    end

    test "a task with no reviewed_at key reads only last_signal_at" do
      task = 45 |> minutes_ago() |> doing() |> Map.delete(:reviewed_at)

      assert state(task) == :silent
    end

    test "the task's own id and unrelated keys are ignored" do
      assert state(doing(ago(30), %{id: 7, title: "x", archived_at: nil})) == :active
    end
  end

  describe "failed?/1" do
    test "is true for a failed outcome, which a timeout also is" do
      assert "failed" |> outcome() |> Liveness.failed?()
      assert "failed" |> outcome(%{timed_out: true}) |> Liveness.failed?()
    end

    test "is false for a started or finished outcome, which a newer attempt makes" do
      refute "started" |> outcome() |> Liveness.failed?()
      refute "finished" |> outcome() |> Liveness.failed?()
    end

    test "is false for no outcome" do
      refute Liveness.failed?(nil)
    end

    test "is false for a map with no state" do
      refute Liveness.failed?(%{})
      refute Liveness.failed?(%{hook: "after_doing"})
    end
  end

  describe "heartbeat?/1" do
    @claimed ~U[2026-01-01 10:00:00Z]

    test "only a signal in a later second than the claim is a heartbeat" do
      refute Liveness.heartbeat?(%{claimed_at: @claimed, last_signal_at: nil})
      refute Liveness.heartbeat?(%{claimed_at: nil, last_signal_at: @claimed})

      refute Liveness.heartbeat?(%{
               claimed_at: @claimed,
               last_signal_at: ~U[2026-01-01 10:00:00.999Z]
             })

      assert Liveness.heartbeat?(%{
               claimed_at: @claimed,
               last_signal_at: ~U[2026-01-01 10:00:01Z]
             })

      assert Liveness.heartbeat?(%{
               claimed_at: @claimed,
               last_signal_at: ~N[2026-01-01 10:05:00]
             })
    end

    test "a signal in the claim's own second is not a heartbeat, at any microsecond" do
      for micro <- [0, 1, 500_000, 999_999] do
        signal = DateTime.add(@claimed, micro, :microsecond)

        refute Liveness.heartbeat?(%{claimed_at: @claimed, last_signal_at: signal})
      end
    end

    test "a signal before the claim is not a heartbeat" do
      refute Liveness.heartbeat?(%{
               claimed_at: @claimed,
               last_signal_at: ~U[2026-01-01 09:59:59Z]
             })
    end

    test "a signal exactly one second after the claim is a heartbeat" do
      assert Liveness.heartbeat?(%{
               claimed_at: @claimed,
               last_signal_at: ~U[2026-01-01 10:00:01Z]
             })

      assert Liveness.heartbeat?(%{
               claimed_at: @claimed,
               last_signal_at: ~U[2026-01-01 10:00:01.000001Z]
             })
    end

    test "a claimed_at with microseconds is compared by its second" do
      claimed = ~U[2026-01-01 10:00:00.900000Z]

      refute Liveness.heartbeat?(%{
               claimed_at: claimed,
               last_signal_at: ~U[2026-01-01 10:00:00.999Z]
             })

      assert Liveness.heartbeat?(%{
               claimed_at: claimed,
               last_signal_at: ~U[2026-01-01 10:00:01.000Z]
             })
    end

    test "DateTime and NaiveDateTime inputs compare alike" do
      for claimed <- [~U[2026-01-01 10:00:00Z], ~N[2026-01-01 10:00:00]] do
        refute Liveness.heartbeat?(%{
                 claimed_at: claimed,
                 last_signal_at: ~N[2026-01-01 10:00:00.5]
               })

        assert Liveness.heartbeat?(%{
                 claimed_at: claimed,
                 last_signal_at: ~N[2026-01-01 10:00:01]
               })
      end
    end

    test "missing keys are no heartbeat" do
      refute Liveness.heartbeat?(%{})
      refute Liveness.heartbeat?(%{claimed_at: @claimed})
      refute Liveness.heartbeat?(%{last_signal_at: ~U[2026-01-01 10:05:00Z]})
    end
  end

  describe "last_signal/1" do
    test "is last_signal_at when there is no reviewed_at" do
      assert Liveness.last_signal(%{last_signal_at: ~N[2026-01-01 10:05:00]}) ==
               ~N[2026-01-01 10:05:00]

      assert Liveness.last_signal(%{last_signal_at: ~N[2026-01-01 10:05:00], reviewed_at: nil}) ==
               ~N[2026-01-01 10:05:00]
    end

    test "is reviewed_at when the task returned from Review after its last signal" do
      task = %{last_signal_at: ~U[2026-01-01 10:05:00Z], reviewed_at: ~U[2026-01-01 11:00:00Z]}

      assert Liveness.last_signal(task) == ~N[2026-01-01 11:00:00]
    end

    test "is last_signal_at when it is later than reviewed_at" do
      task = %{last_signal_at: ~U[2026-01-01 12:00:00Z], reviewed_at: ~U[2026-01-01 11:00:00Z]}

      assert Liveness.last_signal(task) == ~N[2026-01-01 12:00:00]
    end

    test "is always a NaiveDateTime, whichever the inputs" do
      assert %NaiveDateTime{} = Liveness.last_signal(%{last_signal_at: ~U[2026-01-01 10:05:00Z]})
      assert %NaiveDateTime{} = Liveness.last_signal(%{last_signal_at: ~N[2026-01-01 10:05:00]})
      assert %NaiveDateTime{} = Liveness.last_signal(%{reviewed_at: ~U[2026-01-01 10:05:00Z]})
    end

    test "keeps microseconds" do
      assert Liveness.last_signal(%{last_signal_at: ~U[2026-01-01 10:05:00.123456Z]}) ==
               ~N[2026-01-01 10:05:00.123456]
    end

    test "is reviewed_at alone when there is no signal" do
      assert Liveness.last_signal(%{last_signal_at: nil, reviewed_at: ~U[2026-01-01 11:00:00Z]}) ==
               ~N[2026-01-01 11:00:00]
    end

    test "is nil when the task has neither, or the keys are missing" do
      assert Liveness.last_signal(%{last_signal_at: nil, reviewed_at: nil}) == nil
      assert Liveness.last_signal(%{}) == nil
    end
  end

  describe "signal_state/3 while the agent waits for its user" do
    defp waiting(last_signal_at, attrs \\ %{}) do
      doing(
        last_signal_at,
        Map.merge(%{user_wait_kind: :question, claim_expires_at: ~U[2026-12-19 12:00:00Z]}, attrs)
      )
    end

    test "a waiting task waits for you, however old or new its last signal" do
      for signal <- [ago(0), ago(30), minutes_ago(31), minutes_ago(239)],
          do: assert(state(waiting(signal)) == :waiting_for_you)
    end

    # Edge case: a failed hook and a wait on one task.
    test "a task that failed a hook and waits counts as waiting" do
      failed = %{last_hook_outcome: outcome("failed")}
      assert state(waiting(minutes_ago(60), failed)) == :waiting_for_you

      # The wait's end shows the failure again.
      over = Map.put(failed, :user_wait_kind, nil)
      assert state(waiting(minutes_ago(60), over)) == :failed
    end

    test "a task with no wait keeps the light it had" do
      for {signal, light} <- [
            {ago(30), :active},
            {minutes_ago(10), :quiet},
            {minutes_ago(60), :silent},
            {@claimed_at, nil}
          ] do
        over = %{user_wait_kind: nil, user_wait_started_at: nil}
        assert state(waiting(signal, over)) == light
        assert state(doing(signal)) == light
      end
    end

    # Edge case: the claim ran out while the agent waited.
    test "a task whose claim ran out is no longer shown as waiting" do
      ran_out = %{claim_expires_at: ~U[2026-12-19 11:59:59Z]}
      assert state(waiting(minutes_ago(60), ran_out)) == :silent
      assert state(waiting(ago(30), ran_out)) == :active
      assert minutes_ago(60) |> waiting(ran_out) |> Liveness.user_wait(@now) == nil

      # The claim's last second still counts.
      last = %{claim_expires_at: ~U[2026-12-19 12:00:00Z]}
      assert state(waiting(minutes_ago(60), last)) == :waiting_for_you
    end

    # Edge case: a wait that starts as soon as the agent has the task.
    test "a wait in the claim's own second, or with no signal at all, shows" do
      assert state(waiting(@claimed_at)) == :waiting_for_you
      assert state(waiting(nil)) == :waiting_for_you
    end

    test "a wait left on a task in Review gives neither the light nor a wait" do
      left = 10 |> minutes_ago() |> waiting() |> Map.put(:column, %{name: "Review"})

      assert state(left) == :quiet
      assert Liveness.user_wait(left, @now) == nil
    end
  end

  describe "user_wait/2" do
    @started ~U[2026-12-19 11:55:00Z]

    test "gives the kind and the start of a wait that is on, and nothing else" do
      for kind <- [:permission, :question, :sometime_later] do
        task = waiting(ago(0), %{user_wait_kind: kind, user_wait_started_at: @started})
        assert Liveness.user_wait(task, @now) == %{kind: kind, started_at: @started}
      end
    end

    test "is nil with no wait, and has no start for a map without one" do
      assert 0 |> ago() |> doing() |> Liveness.user_wait(@now) == nil
      assert 0 |> ago() |> waiting() |> Liveness.user_wait(@now) |> Map.fetch!(:started_at) == nil
    end
  end

  describe "gone_quiet?/3" do
    defp gone_quiet?(task, thresholds \\ @thresholds, now \\ @now),
      do: Liveness.gone_quiet?(task, thresholds, now)

    # Edge case: a signal exactly at the active limit.
    test "exactly at the limit is not quiet yet, and one second over is" do
      refute gone_quiet?(doing(ago(119)))
      refute gone_quiet?(doing(ago(120)))
      assert gone_quiet?(doing(ago(121)))
    end

    test "sorts a signal inside the limit's second by the microsecond" do
      limit = minutes_ago(2)

      refute gone_quiet?(doing(NaiveDateTime.add(limit, 1, :microsecond)))
      assert gone_quiet?(doing(NaiveDateTime.add(limit, -1, :microsecond)))
    end

    test "holds for a Silent task, either side of the silent limit" do
      for seconds <- [1799, 1800, 1801, 86_400] do
        task = seconds |> ago() |> doing()
        assert gone_quiet?(task)
      end
    end

    test "is true wherever the light is Quiet or Silent, but for the limit itself" do
      for seconds <- [0, 1, 60, 119, 121, 600, 1800, 1801, 7_200],
          column <- [&doing/1, &review/1] do
        task = seconds |> ago() |> column.()
        assert gone_quiet?(task) == state(task) in [:quiet, :silent]
      end
    end

    test "is false for a claim with no heartbeat, however old" do
      refute gone_quiet?(doing(nil))
      refute gone_quiet?(doing(@claimed_at))
      refute gone_quiet?(%{})
    end

    test "is false for a signal later than now" do
      refute gone_quiet?(doing(ago(-30)))
      refute gone_quiet?(doing(ago(-600)))
    end

    test "is false while the agent waits for its user, and true again when the claim ran out" do
      refute gone_quiet?(waiting(minutes_ago(3)))
      refute gone_quiet?(waiting(minutes_ago(60)))
      assert gone_quiet?(waiting(minutes_ago(3), %{claim_expires_at: ~U[2026-12-19 11:59:59Z]}))
    end

    test "counts a return from Review as life" do
      refute gone_quiet?(doing(minutes_ago(40), %{returned_to_doing_at: minutes_ago(1)}))
      assert gone_quiet?(doing(minutes_ago(40), %{returned_to_doing_at: minutes_ago(3)}))
    end

    test "follows the thresholds passed in, and takes a DateTime" do
      custom = %{active_minutes: 5, silent_minutes: 10, stuck_minutes: 60}
      now = DateTime.from_naive!(@now, "Etc/UTC")

      refute gone_quiet?(doing(ago(300)), custom, now)
      assert gone_quiet?(doing(ago(301)), custom, now)
    end

    test "a silent limit under the active one still counts a Silent task" do
      inverted = %{active_minutes: 30, silent_minutes: 10, stuck_minutes: 60}

      refute gone_quiet?(doing(minutes_ago(5)), inverted)
      assert gone_quiet?(doing(minutes_ago(20)), inverted)
      refute gone_quiet?(review(minutes_ago(20)), inverted)
    end
  end

  describe "waiting?/2" do
    test "holds through the claim's last second, for either kind of time" do
      task = waiting(ago(0))

      for last <- [@now, ~U[2026-12-19 12:00:00.900000Z]],
          do: assert(Liveness.waiting?(task, last))

      for later <- [NaiveDateTime.add(@now, 1), ~U[2026-12-19 12:00:01Z]],
          do: refute(Liveness.waiting?(task, later))
    end

    test "is false with no wait stored or none known, and true for a claim with no end" do
      refute Liveness.waiting?(%{}, @now)
      refute 0 |> ago() |> waiting(%{user_wait_kind: nil}) |> Liveness.waiting?(@now)
      assert 0 |> ago() |> waiting(%{claim_expires_at: nil}) |> Liveness.waiting?(@now)
    end
  end

  describe "stalls_at/3" do
    defp stalls_at(task), do: Liveness.stalls_at(task, @thresholds, @now)
    defp naive(at), do: DateTime.to_naive(at)

    test "is a second past the silent threshold of a heartbeating task" do
      assert stalls_at(doing(minutes_ago(10))) == ~U[2026-12-19 12:20:01Z]
    end

    test "is a second past the stuck threshold of a task with no heartbeat" do
      claimed = %{claimed_at: ~U[2026-12-19 11:50:00Z]}
      assert stalls_at(doing(nil, claimed)) == ~U[2026-12-19 12:50:01Z]
    end

    test "counts from the time the task was made when nobody claimed it" do
      made = %{claimed_at: nil, inserted_at: ~N[2026-12-19 11:50:00]}
      assert stalls_at(doing(nil, made)) == ~U[2026-12-19 12:50:01Z]
    end

    test "is the first second in which the task is stuck, with a signal between seconds" do
      task = doing(~U[2026-12-19 11:59:59.900000Z])
      at = task |> stalls_at() |> naive() |> NaiveDateTime.truncate(:second)

      assert Roster.stuck_task?(task, at)
      refute Roster.stuck_task?(task, NaiveDateTime.add(at, -1))
    end

    test "is nil for a task that is Silent or Stuck already" do
      assert stalls_at(doing(minutes_ago(31))) == nil
      assert stalls_at(doing(nil)) == nil
    end

    test "is nil for a task in Review" do
      assert stalls_at(review(minutes_ago(1))) == nil
    end

    test "is the end of the claim while the agent waits for its user" do
      ends = %{claim_expires_at: ~U[2026-12-19 13:00:00Z]}
      assert stalls_at(waiting(minutes_ago(60), ends)) == ~U[2026-12-19 13:00:01Z]
    end

    test "is nil for a wait whose claim has no end" do
      assert stalls_at(waiting(minutes_ago(60), %{claim_expires_at: nil})) == nil
    end
  end

  describe "next_stall_at/1" do
    test "is the earliest of the tasks the agents hold" do
      agents = [
        %{current_tasks: [%{stalls_at: ~U[2026-12-19 12:30:00Z]}, %{stalls_at: nil}]},
        %{current_tasks: [%{stalls_at: ~U[2026-12-19 12:10:00Z]}]}
      ]

      assert Liveness.next_stall_at(agents) == ~U[2026-12-19 12:10:00Z]
    end

    test "is nil with no agent, no task and no time" do
      assert Liveness.next_stall_at([]) == nil
      assert Liveness.next_stall_at([%{current_tasks: []}, %{current_tasks: [%{id: 1}]}]) == nil
    end
  end
end
