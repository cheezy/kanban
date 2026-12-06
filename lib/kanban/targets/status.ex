defmodule Kanban.Targets.Status do
  @moduledoc """
  Derives a delivery target's status at read time — never a stored column.

  A `Kanban.Targets.DeliveryTarget` groups member goals toward a dated
  outcome. Rather than persisting a status that could drift from the goals,
  this module computes one of four values on demand from an explicit snapshot
  of member-goal progress plus a caller-supplied `today`:

    * `:complete`  — every member goal is complete.
    * `:missed`    — `today` is strictly past the `target_date` and the target
      is not complete.
    * `:at_risk`   — when the caller supplies an estimated completion date,
      exactly when that estimate falls strictly after the `target_date` (the
      forecast decides, D495). Only when there is NO estimate (`nil`) does the
      fallback apply: the share of goal *work* completed lags the share of
      *calendar time* elapsed (from the target's creation date to its
      `target_date`) by more than `@lag_threshold`.
    * `:on_track`  — everything else.

  ## Programs

  A `Kanban.Programs.Program` is derived by exactly the same rules, from the
  pooled goals of all its member targets (`Kanban.Programs.Progress`). The
  derivation reads only `target_date` and `inserted_at`, which both structs
  carry, so `derive/4` accepts either one and never copies the logic.

  ## Purity

  This module is pure: `derive/4` takes `today` as a required `Date`, or the
  caller's zoned `now` as a `DateTime`. It never calls `Date.utc_today/0`. Anchoring "now" is the caller's job (mirroring the
  `_from`/`today` split in `Kanban.Agents.Metrics`), which keeps the derivation
  deterministic and trivially testable. The estimated completion date is
  injected exactly the same way: this module never computes an estimate, never
  queries a lead-time sample, and never reads a clock — `Kanban.Targets.Progress`
  computes the estimate at its impure boundary and passes it down.

  ## Input shape

  `derive/4` receives one `t:goal_progress/0` map per member goal:

      %{
        completed_children: non_neg_integer(),
        total_children: non_neg_integer(),
        goal_complete?: boolean()
      }

  `goal_complete?` mirrors the stored `goal.status == :completed` flag — the
  "every goal complete" check trusts that stored field and does NOT re-derive
  completion from the goal's children.

  ## Work share (child-fraction vs goal-fraction)

  "Share of goal work completed" is ambiguous: it could mean the fraction of
  *goals* done, or the fraction of *child tasks* done. This module resolves
  that in favour of child-task work:

      work_share = sum(completed_children) / sum(total_children)

  across all member goals, so a large goal counts for more than a small one.

  A childless goal (`total_children == 0`) would contribute nothing to either
  sum, so it is treated as **one unit of work**, done iff its stored status is
  complete: it adds `goal_complete? && 1 || 0` to the numerator and `1` to the
  denominator. Consequently the denominator is always `>= 1` for a non-empty
  list, so the work-share division cannot hit zero.

  ## Elapsed calendar share

      created_on    = target.inserted_at as a calendar day
      elapsed_share = Date.diff(today, created_on) / Date.diff(target_date, created_on)

  clamped to `[0.0, 1.0]` — a `today` before creation reads as `0.0`, and a
  `today` at/after the target reads as `1.0`.

  When `derive/4` is given a `DateTime` `now`, both `today` and `created_on`
  are days in `now`'s time zone, so a viewer far from UTC measures the window
  on one calendar. Given a bare `Date`, `created_on` is the UTC day.

  ## Lag threshold

  `@lag_threshold` is `0.15` (15 percentage points). The lag rule is the
  **no-estimate fallback only** (D495): it is evaluated only when `estimate` is
  `nil`. A target with no estimate is `:at_risk` only when work completion
  trails calendar elapsed by MORE than this cushion:

      at_risk?  when  elapsed_share - completed_share > @lag_threshold

  The comparison is strictly greater — a gap of exactly the threshold is
  `:on_track`, not `:at_risk`. 15 points tolerates the normal front-loaded
  ramp of a delivery effort (planning, setup, and dependency work land before
  visible task completion) without crying wolf, while still flagging a target
  that has fallen meaningfully behind its calendar.

  ### Float noise

  `elapsed_share - completed_share` is IEEE-754 subtraction, so an intended gap
  of `0.15` can compute as `0.15000000000000002` (e.g. `0.6 - 0.45`). Comparing
  that raw value against `0.15` would spuriously flip an exactly-on-threshold
  target to `:at_risk`. The gap is therefore rounded to 9 decimal places before
  the comparison — far finer than any meaningful lag, but coarse enough to
  erase last-bit subtraction noise so the boundary is exact.

  ## Estimated completion slip (D182)

  The fourth argument is the target's estimated completion date, `Date.t()` or
  `nil`. An estimate strictly after the `target_date` is a *slip*. When an
  estimate is supplied it is the SOLE `:at_risk` signal (D495): a slip raises
  `:at_risk` even when the work share is ahead of the calendar, and an estimate
  on or before the `target_date` derives `:on_track` even when the work share
  lags the calendar. The forecast already accounts for the pace of work, so
  letting the calendar lag override it would badge a target At-risk next to a
  shown estimate that says it lands in time.

    * `nil` means "this caller does not estimate" and keeps the calendar-lag
      rule as the fallback, so a caller that supplies none sees no change.
    * The test is `Date.compare(estimate, target_date) == :gt` — strictly
      after, the same strictness `past_target?/2` and the lag threshold use, so
      an estimate landing exactly ON the target date is not a slip.
    * Every badge-rendering read path supplies a real estimate, from one
      batched sample (see the "Estimated completion" and "Batched lead-time
      sample" sections of `Kanban.Targets.Progress`). The archive gate is the
      one caller that passes `nil`, deliberately — it reads only `:complete`.
    * Where a current stored forecast exists, the estimate is its p50 date
      (`Kanban.Targets.ForecastEstimates`), chosen in `Kanban.Targets.Progress`;
      this module only ever receives the date, so the same strict `:gt` test
      applies to it and the badge agrees with the date shown.
    * A lead-time estimate is always `today + n` for `n >= 0`, so its slip can
      only be observed while `today <= target_date` — that is, on a target
      that is not already `:missed`. A stored forecast date is never behind
      `now`'s UTC date: `Kanban.Targets.ForecastEstimates` drops an older one as
      stale and reads yesterday's (UTC) as today (UTC). For a viewer ahead of
      UTC that date can be a day behind their own `today`, which is still on or
      before any target date that is not `:missed`, so it never reads as a
      slip. No extra guard is needed for either.

  ## Edge cases

    * **No member goals** → `:on_track`. A target with no goals is neutral, not
      vacuously `:complete` (an empty target has delivered nothing). The empty
      arm precedes both `:at_risk` arms, so such a target stays `:on_track`
      even if a slipping estimate is supplied — and `Progress` never produces
      that pair anyway, because a childless target's remaining count is `0` and
      its estimate is therefore `nil`.
    * **Degenerate window** — if `Date.diff(target_date, created_on) <= 0`
      (target created on or after its own target date), the elapsed-share
      division is undefined, so the lag *math* is skipped. Such a target is
      `:on_track` unless its estimate slips: the slip check is independent of
      the creation→target window, so it still fires here, and an estimate on
      or before the target date reads `:on_track`. This branch is only
      reachable when the target is not complete and `today` is not past the
      target date (otherwise `:complete` or `:missed` already won).
    * **Estimate exactly on the target date** → not a slip, so the target is
      `:on_track` (unless complete or missed), however far its work lags.

  ## Branch precedence

  `derive/4` evaluates, in order: empty list → all complete → past target date
  → (no estimate AND lagging) → estimate slip → else. The order is deliberate:
  an all-complete target past its date is still `:complete` (completion beats
  missed, and beats a slipping estimate); `:missed` is still checked before
  either `:at_risk` arm, so a target already past its date is missed, not at
  risk. The two `:at_risk` arms are mutually exclusive by construction: the lag
  arm requires `is_nil(estimate)`, and `slipped?/2` is never true for a `nil`
  estimate, so exactly one cause can ever apply to a given call — the forecast
  when there is one, the calendar lag when there is not (D495). The slip arm
  does not depend on the creation→target window, which is what lets a slip
  raise `:at_risk` when the window is degenerate and `lagging?/4`
  short-circuits to `false` before its division.
  """

  alias Kanban.Programs.Program
  alias Kanban.Targets.DeliveryTarget

  @typedoc "Progress snapshot for a single member goal."
  @type goal_progress :: %{
          completed_children: non_neg_integer(),
          total_children: non_neg_integer(),
          goal_complete?: boolean()
        }

  @type status :: :complete | :missed | :at_risk | :on_track

  # A target is at risk only when completed work trails elapsed calendar time
  # by MORE than this fraction (15 percentage points). See the moduledoc.
  @lag_threshold 0.15

  # Decimal places the lag is rounded to before the threshold comparison, to
  # erase IEEE-754 subtraction noise (0.6 - 0.45 == 0.15000000000000002).
  @lag_precision 9

  @doc """
  Derives the status of `target` — a `DeliveryTarget` or a `Program` — from a
  per-goal `goal_progress` snapshot, an explicit `today`, and the estimated
  completion date.

  `estimate` defaults to `nil`, which means "this caller does not estimate" and
  keeps the calendar-lag rule as the at-risk fallback. A non-nil estimate is the
  sole at-risk signal: strictly after the `target_date` is `:at_risk`, on or
  before it is `:on_track` (D495) — see the moduledoc's "Estimated completion
  slip" section.

  See the moduledoc for the full semantics, the work-share definition, the
  `0.15` lag threshold, and the empty-list / degenerate-window edge cases.
  """
  @spec derive(
          DeliveryTarget.t() | Program.t(),
          [goal_progress()],
          Date.t() | DateTime.t(),
          Date.t() | nil
        ) :: status()
  def derive(target, goal_progress, today_or_now, estimate \\ nil)

  def derive(%struct{} = target, goal_progress, %DateTime{} = now, estimate)
      when struct in [DeliveryTarget, Program] do
    created_on = Kanban.Timezone.local_date(target.inserted_at, now.time_zone)
    decide(target, goal_progress, DateTime.to_date(now), created_on, estimate)
  end

  def derive(%struct{} = target, goal_progress, %Date{} = today, estimate)
      when struct in [DeliveryTarget, Program] do
    decide(target, goal_progress, today, DateTime.to_date(target.inserted_at), estimate)
  end

  defp decide(target, goal_progress, today, created_on, estimate) do
    cond do
      goal_progress == [] -> :on_track
      all_complete?(goal_progress) -> :complete
      past_target?(target, today) -> :missed
      is_nil(estimate) and lagging?(target, goal_progress, today, created_on) -> :at_risk
      slipped?(estimate, target.target_date) -> :at_risk
      true -> :on_track
    end
  end

  @doc """
  Whether `estimate` is a *slip* — strictly after `target_date` (D182).

  Public because the badge and the three surfaces that explain it must make
  exactly this comparison, never their own copy of it: `KanbanWeb.TargetsStrip`,
  `KanbanWeb.TargetProgressHeader`, and `KanbanWeb.TargetRiskExplainer` all call
  it so a target can never be badged `:at_risk` for a slip the explanation does
  not recognise (W1952). D123 and D182 were both defects of exactly that shape.

  `nil` on either side — no estimate available, or a caller that does not
  estimate — is never a slip, which is what reproduces the pre-D182 behaviour
  for callers that supply none. The comparison is strictly `:gt`, so an estimate
  landing exactly ON the target date is not a slip.
  """
  @spec slipped?(Date.t() | nil, Date.t() | nil) :: boolean()
  def slipped?(%Date{} = estimate, %Date{} = target_date) do
    Date.compare(estimate, target_date) == :gt
  end

  def slipped?(_estimate, _target_date), do: false

  # Every member goal complete, per the stored goal_complete? flag (never
  # re-derived from children). Only reached for a non-empty list.
  defp all_complete?(goal_progress), do: Enum.all?(goal_progress, & &1.goal_complete?)

  # today strictly after the target date.
  defp past_target?(%{target_date: target_date}, today) do
    Date.compare(today, target_date) == :gt
  end

  # Work completion trails calendar elapsed by more than @lag_threshold. Only
  # consulted when there is no estimate (D495): with an estimate, the forecast
  # alone decides. Guards the degenerate creation->target window (<= 0 days) so
  # the elapsed-share division is never undefined; a degenerate window is
  # treated as not lagging — but it can still be :at_risk via slipped?/2, so do
  # not "fix" this guard by hoisting it into decide/5.
  defp lagging?(target, goal_progress, today, created_on) do
    window_days = Date.diff(target.target_date, created_on)

    if window_days <= 0 do
      false
    else
      gap = elapsed_share(created_on, today, window_days) - work_share(goal_progress)
      Float.round(gap, @lag_precision) > @lag_threshold
    end
  end

  # Fraction of the creation->target calendar window elapsed as of `today`,
  # clamped to [0.0, 1.0]. Caller guarantees window_days > 0.
  defp elapsed_share(created_on, today, window_days) do
    clamp(Date.diff(today, created_on) / window_days)
  end

  # Fraction of child-task work completed across member goals, with a childless
  # goal counting as one unit done iff its stored status is complete. The
  # denominator is always >= 1 for a non-empty list; the guard is defensive.
  defp work_share(goal_progress) do
    {done, total} =
      Enum.reduce(goal_progress, {0, 0}, fn gp, {done, total} ->
        {num, denom} = work_units(gp)
        {done + num, total + denom}
      end)

    if total <= 0, do: 0.0, else: done / total
  end

  # A childless goal is one unit of work, done iff complete; otherwise the goal
  # contributes its completed/total child counts directly.
  defp work_units(%{total_children: 0, goal_complete?: complete?}), do: {unit(complete?), 1}
  defp work_units(%{completed_children: completed, total_children: total}), do: {completed, total}

  defp unit(true), do: 1
  defp unit(false), do: 0

  defp clamp(value) when value < 0.0, do: 0.0
  defp clamp(value) when value > 1.0, do: 1.0
  defp clamp(value), do: value
end
