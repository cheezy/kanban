defmodule Kanban.Targets.StatusTest do
  # Pure derivation — no DB, so plain ExUnit (not Kanban.DataCase) and async.
  use ExUnit.Case, async: true

  alias Kanban.Programs.Program
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Targets.Status

  # Builds a plain %DeliveryTarget{} struct (no DB) with an explicit creation
  # date (inserted_at is :utc_datetime_usec) and target_date.
  defp target(created_on, target_date) do
    %DeliveryTarget{
      inserted_at: DateTime.new!(created_on, ~T[00:00:00.000000], "Etc/UTC"),
      target_date: target_date
    }
  end

  # Convenience builder for the per-goal progress maps.
  defp goal(completed, total, complete?) do
    %{completed_children: completed, total_children: total, goal_complete?: complete?}
  end

  describe "derive/4 with a Program" do
    test "derive/4 accepts a Program" do
      # A program reads only target_date and inserted_at, so every branch
      # matches the equivalent target's.
      created_on = ~D[2026-01-01]
      inserted_at = DateTime.new!(created_on, ~T[00:00:00.000000], "Etc/UTC")
      program = %Program{inserted_at: inserted_at, target_date: ~D[2026-01-11]}
      t = target(created_on, ~D[2026-01-11])

      cases = [
        {[], ~D[2026-01-05], nil, :on_track},
        {[goal(3, 3, true)], ~D[2026-02-01], nil, :complete},
        {[goal(1, 3, false)], ~D[2026-01-20], nil, :missed},
        {[goal(2, 10, false)], ~D[2026-01-09], nil, :at_risk},
        {[goal(5, 10, false)], ~D[2026-01-05], ~D[2026-01-12], :at_risk},
        {[goal(5, 10, false)], ~D[2026-01-05], ~D[2026-01-11], :on_track},
        # D495: pooled lagging goals with an early estimate follow the forecast.
        {[goal(2, 10, false)], ~D[2026-01-09], ~D[2026-01-10], :on_track}
      ]

      for {goals, today, estimate, expected} <- cases do
        assert Status.derive(program, goals, today, estimate) == expected
        assert Status.derive(t, goals, today, estimate) == expected
      end
    end
  end

  describe "derive/4 with a zoned now" do
    # A DateTime `now` puts both today and the creation day in now's zone, so
    # a viewer far from UTC measures the window on one calendar.

    test "a program created moments ago is not at risk in a UTC+14 zone" do
      # Created 20:43Z on Nov 29 = Nov 30 in Kiritimati, its target date.
      program = %Program{
        inserted_at: ~U[2026-11-29 20:43:00.000000Z],
        target_date: ~D[2026-11-30]
      }

      now = DateTime.shift_zone!(~U[2026-11-29 20:44:00Z], "Pacific/Kiritimati")

      assert Status.derive(program, [goal(0, 1, false)], now) == :on_track
      # A bare Date keeps the UTC creation day, the old reading.
      assert Status.derive(program, [goal(0, 1, false)], DateTime.to_date(now)) == :at_risk
    end

    test "half the local window gone with no work is at risk in a UTC-11 zone" do
      # Created 05:00Z on Nov 29 = 18:00 Nov 28 in Pago_Pago; due Nov 30.
      program = %Program{
        inserted_at: ~U[2026-11-29 05:00:00.000000Z],
        target_date: ~D[2026-11-30]
      }

      now = DateTime.shift_zone!(~U[2026-11-29 20:00:00Z], "Pacific/Pago_Pago")

      assert Status.derive(program, [goal(0, 1, false)], now) == :at_risk
      assert Status.derive(program, [goal(0, 1, false)], DateTime.to_date(now)) == :on_track
    end

    test "a UTC now reads exactly like the UTC date" do
      t = target(~D[2026-01-01], ~D[2026-01-11])
      now = ~U[2026-01-09 12:00:00Z]

      for goals <- [[], [goal(2, 10, false)], [goal(9, 10, false)], [goal(3, 3, true)]] do
        assert Status.derive(t, goals, now) == Status.derive(t, goals, ~D[2026-01-09])
      end
    end
  end

  describe "derive/3 :complete" do
    test "all member goals complete -> :complete, even past the target date" do
      # Completion beats missed: today (Feb 1) is well past target (Jan 10),
      # but every goal is complete, so :complete wins by branch precedence.
      t = target(~D[2026-01-01], ~D[2026-01-10])
      goals = [goal(3, 3, true), goal(0, 0, true)]

      assert Status.derive(t, goals, ~D[2026-02-01]) == :complete
    end
  end

  describe "derive/3 :missed" do
    test "past the target date and not complete -> :missed" do
      # today (Jan 20) is strictly after target (Jan 10); goal is incomplete.
      t = target(~D[2026-01-01], ~D[2026-01-10])
      goals = [goal(1, 3, false)]

      assert Status.derive(t, goals, ~D[2026-01-20]) == :missed
    end

    test "today == target_date is NOT past, so not :missed" do
      # window = diff(Jan 11, Jan 01) = 10; today == target -> elapsed = 10/10 = 1.0.
      # work = 9/10 = 0.9; gap = 1.0 - 0.9 = 0.1, which is <= 0.15 -> :on_track.
      # Date.compare(today, target) == :eq (not :gt), so the target is not missed.
      t = target(~D[2026-01-01], ~D[2026-01-11])
      goals = [goal(9, 10, false)]

      assert Status.derive(t, goals, ~D[2026-01-11]) == :on_track
    end
  end

  describe "derive/3 :at_risk" do
    test "work lags elapsed calendar by more than the threshold -> :at_risk" do
      # window = 10 days; today (Jan 09) -> elapsed = 8/10 = 0.8.
      # work = 2/10 = 0.2; gap = 0.6 > 0.15 -> :at_risk. today is before target.
      t = target(~D[2026-01-01], ~D[2026-01-11])
      goals = [goal(2, 10, false)]

      assert Status.derive(t, goals, ~D[2026-01-09]) == :at_risk
    end

    test "mixed goals with children, work lags elapsed -> :at_risk" do
      # window = 10; today (Jan 10) -> elapsed = 9/10 = 0.9.
      # work = (10 + 0) / (10 + 10) = 0.5; gap = 0.4 > 0.15 -> :at_risk.
      t = target(~D[2026-01-01], ~D[2026-01-11])
      goals = [goal(10, 10, true), goal(0, 10, false)]

      assert Status.derive(t, goals, ~D[2026-01-10]) == :at_risk
    end
  end

  describe "derive/3 :on_track" do
    test "work keeps pace with elapsed calendar -> :on_track" do
      # window = 10; today (Jan 06) -> elapsed = 5/10 = 0.5.
      # work = 5/10 = 0.5; gap = 0.0 -> :on_track.
      t = target(~D[2026-01-01], ~D[2026-01-11])
      goals = [goal(5, 10, false)]

      assert Status.derive(t, goals, ~D[2026-01-06]) == :on_track
    end

    test "gap EXACTLY equal to the threshold -> :on_track (strict boundary)" do
      # window = diff(Apr 11, Jan 01) = 100 days; today (Mar 02) = created + 60
      # -> elapsed = 60/100 = 0.60. work = 45/100 = 0.45.
      # gap = 0.60 - 0.45 == exactly the 0.15 threshold, so NOT at_risk.
      #
      # Float note: 0.6 - 0.45 does NOT equal 0.15 in IEEE-754 — it lands one
      # ULP off (0.14999999999999997 or 0.15000000000000002 depending on the
      # platform). The module rounds the gap to 9 places before comparing, so
      # it ties the 0.15 threshold and is NOT strictly greater -> :on_track.
      t = target(~D[2026-01-01], ~D[2026-04-11])
      goals = [goal(45, 100, false)]

      assert 60 == Date.diff(~D[2026-03-02], ~D[2026-01-01])
      assert 100 == Date.diff(~D[2026-04-11], ~D[2026-01-01])
      # The raw subtraction carries last-bit noise (platform-dependent)...
      refute 0.6 - 0.45 == 0.15
      # ...which the module's 9-place rounding erases, tying the threshold.
      assert Float.round(0.6 - 0.45, 9) == 0.15

      assert Status.derive(t, goals, ~D[2026-03-02]) == :on_track
    end

    test "empty goal list -> :on_track (neutral, not vacuously complete)" do
      t = target(~D[2026-01-01], ~D[2026-01-11])

      assert Status.derive(t, [], ~D[2026-01-20]) == :on_track
    end

    test "zero-length creation->target window -> :on_track (div-by-zero guard)" do
      # created_on == target_date == today: window = 0. today is not past the
      # target (compare == :eq), goals incomplete, so the at_risk math is
      # skipped by the guard -> :on_track.
      t = target(~D[2026-05-01], ~D[2026-05-01])
      goals = [goal(0, 2, false)]

      assert Status.derive(t, goals, ~D[2026-05-01]) == :on_track
    end

    test "negative creation->target window -> :on_track (defensive guard)" do
      # Degenerate: target_date (May 01) precedes created_on (May 10); today
      # (Apr 25) is before the target so not missed, and window = -9 <= 0, so
      # the guard skips the division -> :on_track.
      t = target(~D[2026-05-10], ~D[2026-05-01])
      goals = [goal(0, 4, false)]

      assert Status.derive(t, goals, ~D[2026-04-25]) == :on_track
    end

    test "childless goals counted via goal_complete? fallback -> :on_track" do
      # window = 10; today (Jan 06) -> elapsed = 5/10 = 0.5.
      # Two childless goals: one complete (1/1), one not (0/1).
      # work = (1 + 0) / (1 + 1) = 0.5; gap = 0.0 -> :on_track.
      # Not all complete (one goal_complete? is false), so not :complete.
      t = target(~D[2026-01-01], ~D[2026-01-11])
      goals = [goal(0, 0, true), goal(0, 0, false)]

      assert Status.derive(t, goals, ~D[2026-01-06]) == :on_track
    end

    test "today before created_on clamps elapsed to 0.0 -> :on_track" do
      # created_on = Jun 01, target = Jun 30 (window = 29). today = May 15 is
      # before creation, so Date.diff(today, created_on) is negative and
      # elapsed_share clamps to 0.0. work = 0.0; gap = 0.0 -> :on_track.
      t = target(~D[2026-06-01], ~D[2026-06-30])
      goals = [goal(0, 5, false)]

      assert Status.derive(t, goals, ~D[2026-05-15]) == :on_track
    end
  end

  describe "slipped?/2" do
    # Public since W1952 so the badge and the three surfaces that explain it
    # share one comparison instead of three copies of it.
    test "an estimate strictly after the target date is a slip" do
      assert Status.slipped?(~D[2026-07-27], ~D[2026-07-26])
    end

    test "an estimate exactly on the target date is not a slip" do
      refute Status.slipped?(~D[2026-07-26], ~D[2026-07-26])
    end

    test "an estimate before the target date is not a slip" do
      refute Status.slipped?(~D[2026-07-25], ~D[2026-07-26])
    end

    test "a nil on either side is never a slip" do
      refute Status.slipped?(nil, ~D[2026-07-26])
      refute Status.slipped?(~D[2026-07-27], nil)
      refute Status.slipped?(nil, nil)
    end

    test "agrees with the verdict derive/4 reaches for the same dates" do
      # The whole point of making it public: a target the badge calls :at_risk
      # for a slip must be one the predicate also calls slipped.
      t = target(~D[2026-01-01], ~D[2026-01-11])
      goals = [goal(5, 10, false)]

      assert Status.slipped?(~D[2026-01-12], ~D[2026-01-11])
      assert Status.derive(t, goals, ~D[2026-01-06], ~D[2026-01-12]) == :at_risk

      refute Status.slipped?(~D[2026-01-11], ~D[2026-01-11])
      assert Status.derive(t, goals, ~D[2026-01-06], ~D[2026-01-11]) == :on_track
    end
  end

  describe "derive/4 estimate slip" do
    # Baseline: the on-track fixture above (window 10, elapsed 0.5, work 0.5,
    # gap 0.0), so any :at_risk verdict here comes from the estimate, not lag.
    setup do
      %{
        target: target(~D[2026-01-01], ~D[2026-01-11]),
        goals: [goal(5, 10, false)],
        today: ~D[2026-01-06]
      }
    end

    test "estimate one day past the target date -> :at_risk", ctx do
      assert Status.derive(ctx.target, ctx.goals, ctx.today, ~D[2026-01-12]) == :at_risk
    end

    test "estimate exactly ON the target date is not a slip -> :on_track", ctx do
      # Date.compare(estimate, target_date) == :eq, not :gt — the same strict
      # boundary past_target?/2 and the lag threshold use.
      assert Status.derive(ctx.target, ctx.goals, ctx.today, ~D[2026-01-11]) == :on_track
    end

    test "estimate before the target date -> :on_track", ctx do
      assert Status.derive(ctx.target, ctx.goals, ctx.today, ~D[2026-01-05]) == :on_track
    end

    # With a stored forecast the estimate is its p50 date; Status
    # receives it exactly as it receives a lead-time estimate (W2982).
    test "derive/4 reads at_risk when the forecast estimate is after the target date", ctx do
      p50 = ~D[2026-01-14]

      assert Status.derive(ctx.target, ctx.goals, ctx.today, p50) == :at_risk
      assert Status.slipped?(p50, ctx.target.target_date)
    end

    test "a forecast estimate exactly on the target date is not a slip", ctx do
      p50 = ctx.target.target_date

      assert Status.derive(ctx.target, ctx.goals, ctx.today, p50) == :on_track
      refute Status.slipped?(p50, ctx.target.target_date)
    end

    test "a forecast estimate behind today is not a slip", ctx do
      # ForecastEstimates drops a stored date before today as stale, so none
      # reaches Status; Status itself still never reads one as a slip.
      assert Status.derive(ctx.target, ctx.goals, ctx.today, ~D[2026-01-04]) == :on_track
    end

    test "nil estimate reproduces the no-estimate result (non-lagging)", ctx do
      # The back-compat contract itself: the 4-arity nil form and the 3-arity
      # form must agree, not merely both happen to be :on_track.
      assert Status.derive(ctx.target, ctx.goals, ctx.today, nil) ==
               Status.derive(ctx.target, ctx.goals, ctx.today)

      assert Status.derive(ctx.target, ctx.goals, ctx.today, nil) == :on_track
    end

    test "nil estimate reproduces the no-estimate result (lagging)", ctx do
      # elapsed 0.8 vs work 0.2 -> gap 0.6 > 0.15, so :at_risk from lag alone.
      goals = [goal(2, 10, false)]

      assert Status.derive(ctx.target, goals, ~D[2026-01-09], nil) ==
               Status.derive(ctx.target, goals, ~D[2026-01-09])

      assert Status.derive(ctx.target, goals, ~D[2026-01-09], nil) == :at_risk
    end

    test "all goals complete beats a slipping estimate -> :complete" do
      t = target(~D[2026-01-01], ~D[2026-01-10])
      goals = [goal(3, 3, true)]

      assert Status.derive(t, goals, ~D[2026-02-01], ~D[2026-03-01]) == :complete
    end

    test "past the target date beats a slipping estimate -> :missed" do
      t = target(~D[2026-01-01], ~D[2026-01-10])
      goals = [goal(1, 3, false)]

      assert Status.derive(t, goals, ~D[2026-01-20], ~D[2026-01-25]) == :missed
    end

    test "zero-length window with a slipping estimate -> :at_risk" do
      # Same fixture as the zero-window :on_track case above: lagging?/3 skips
      # the division and returns false, so the slip is what raises :at_risk.
      t = target(~D[2026-05-01], ~D[2026-05-01])
      goals = [goal(0, 2, false)]

      assert Status.derive(t, goals, ~D[2026-05-01]) == :on_track
      assert Status.derive(t, goals, ~D[2026-05-01], ~D[2026-05-02]) == :at_risk
    end

    test "negative window with a slipping estimate -> :at_risk" do
      t = target(~D[2026-05-10], ~D[2026-05-01])
      goals = [goal(0, 4, false)]

      assert Status.derive(t, goals, ~D[2026-04-25]) == :on_track
      assert Status.derive(t, goals, ~D[2026-04-25], ~D[2026-05-02]) == :at_risk
    end

    test "empty goal list stays :on_track even with a slipping estimate" do
      # The empty arm precedes both :at_risk causes. Unreachable from Progress
      # (a childless target's remaining count is 0, so its estimate is nil),
      # pinned here for direct callers.
      t = target(~D[2026-01-01], ~D[2026-01-11])

      assert Status.derive(t, [], ~D[2026-01-20], ~D[2026-02-01]) == :on_track
    end

    test "childless goals with a slipping estimate -> :at_risk", ctx do
      # work 0.5 vs elapsed 0.5 -> not lagging; the slip alone raises :at_risk.
      goals = [goal(0, 0, true), goal(0, 0, false)]

      assert Status.derive(ctx.target, goals, ctx.today) == :on_track
      assert Status.derive(ctx.target, goals, ctx.today, ~D[2026-01-12]) == :at_risk
    end
  end

  describe "derive/4 when an estimate is supplied, the forecast decides (D495)" do
    # Lagging fixture: window 10 days, today Jan 9 -> elapsed 0.8, work 0.2,
    # gap 0.6 > 0.15. With no estimate this is :at_risk from lag alone.
    setup do
      %{
        target: target(~D[2026-01-01], ~D[2026-01-11]),
        lagging: [goal(2, 10, false)],
        today: ~D[2026-01-09]
      }
    end

    test "lagging work share with an estimate before target_date returns :on_track", ctx do
      assert Status.derive(ctx.target, ctx.lagging, ctx.today) == :at_risk
      assert Status.derive(ctx.target, ctx.lagging, ctx.today, ~D[2026-01-10]) == :on_track
    end

    test "lagging work share with an estimate exactly on target_date returns :on_track", ctx do
      assert Status.derive(ctx.target, ctx.lagging, ctx.today, ~D[2026-01-11]) == :on_track
    end

    test "lagging work share with an estimate one day after target_date returns :at_risk",
         ctx do
      assert Status.derive(ctx.target, ctx.lagging, ctx.today, ~D[2026-01-12]) == :at_risk
    end

    test "estimate one day after target_date returns :at_risk even when work share is ahead of calendar",
         ctx do
      # work 0.9 vs elapsed 0.8 -> ahead of the calendar, so not lagging.
      ahead = [goal(9, 10, false)]

      assert Status.derive(ctx.target, ahead, ctx.today) == :on_track
      assert Status.derive(ctx.target, ahead, ctx.today, ~D[2026-01-12]) == :at_risk
    end

    test "nil estimate with lagging work returns :at_risk (fallback kept)", ctx do
      assert Status.derive(ctx.target, ctx.lagging, ctx.today, nil) == :at_risk
    end

    test "all goals complete beats a slipping estimate; past target date returns :missed regardless of estimate",
         ctx do
      complete = [goal(10, 10, true)]

      assert Status.derive(ctx.target, complete, ctx.today, ~D[2026-02-01]) == :complete
      assert Status.derive(ctx.target, complete, ~D[2026-01-20], ~D[2026-01-10]) == :complete

      for estimate <- [nil, ~D[2026-01-10], ~D[2026-01-11], ~D[2026-02-01]] do
        assert Status.derive(ctx.target, ctx.lagging, ~D[2026-01-12], estimate) == :missed
      end
    end

    test "empty goal list stays :on_track with any estimate", ctx do
      for estimate <- [nil, ~D[2026-01-10], ~D[2026-01-11], ~D[2026-02-01]] do
        assert Status.derive(ctx.target, [], ctx.today, estimate) == :on_track
      end
    end

    test "degenerate window with an estimate before due returns :on_track" do
      t = target(~D[2026-05-10], ~D[2026-05-01])

      assert Status.derive(t, [goal(0, 4, false)], ~D[2026-04-25], ~D[2026-04-30]) == :on_track
    end

    test "a zoned now follows the same rule", ctx do
      now = DateTime.new!(ctx.today, ~T[12:00:00], "Etc/UTC")

      assert Status.derive(ctx.target, ctx.lagging, now) == :at_risk
      assert Status.derive(ctx.target, ctx.lagging, now, ~D[2026-01-10]) == :on_track
      assert Status.derive(ctx.target, ctx.lagging, now, ~D[2026-01-12]) == :at_risk
    end

    test "on a Program, pooled lagging goals with an early estimate return :on_track", ctx do
      program = %Program{inserted_at: ctx.target.inserted_at, target_date: ctx.target.target_date}

      assert Status.derive(program, ctx.lagging, ctx.today) == :at_risk
      assert Status.derive(program, ctx.lagging, ctx.today, ~D[2026-01-10]) == :on_track
      assert Status.derive(program, ctx.lagging, ctx.today, ~D[2026-01-12]) == :at_risk
    end
  end
end
