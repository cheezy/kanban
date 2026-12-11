# Target Dependencies

A target can depend on other targets. Use a dependency when one delivery
cannot start until another is done, for example a mobile release that needs
the API it calls to ship first. Stride then counts the dependent target's
remaining work from the day its predecessors are estimated to finish, instead
of from today, and says which predecessor it is waiting on.

Dependencies are hidden behind the `:target_dependencies` feature flag until
the whole target dependencies goal ships (see The feature flag below).

## What a dependency means

A dependency is an edge between two targets:

- **the dependent** is the target that waits;
- **the predecessor** is the target it waits on.

A dependent cannot start until each of its predecessors is done. A
predecessor is done when it is archived or has nothing remaining. The two
targets can sit on different boards. A dependency changes only estimates: it
never blocks claiming or completing a task, and it never changes a target's
date.

## Who can add one

- **Only the dependent target's owner** can add or remove its dependencies,
  the same rule that decides who can edit the target.
- **The predecessor must be a target the owner can open**: one they own, or
  one with at least one goal where every one of its goals, archived ones
  included, is on a board the owner can access. Seeing one of a target's
  goals is not enough.
- Dependencies are managed on the **Edit Target** page, which lists what the
  target **Depends on**, each with **Remove**, and the **Available targets**
  it could depend on, each with **Add**. The New Target page has no
  dependency list: create the target first, then edit it.

## The limits

An add is refused, with a message saying why, when:

- **it would create a cycle**, directly or through a chain: if B already
  depends on A, A cannot depend on B. A target that would close a cycle is
  still listed as available, and adding it is refused;
- **the target already has 20 predecessors**: a target can depend on at most
  20 targets directly;
- **either target is archived**: an archived target cannot be a dependency,
  on either end;
- **the edge already exists**, or **the two are the same target**.

Removing a dependency from an archived target is allowed. Deleting either
target deletes the edge.

## How it moves a forecast

A dependent's stored forecast starts from its predecessors' finish in each
trial of the simulation. In every trial, the dependent starts on the latest
day its direct predecessors finish in that same trial, and each predecessor
in turn starts after its own predecessors, all the way up the chain. So the
estimate reflects how uncertain the predecessors' dates are, not just their
median.

- A predecessor that is done counts as finished on day 0, so it does not
  move the date.
- A predecessor with no recent throughput never finishes in the simulation,
  so its dependents' forecasts run past the simulation horizon and they show
  their lead-time estimate instead.
- A target with no predecessors forecasts exactly as it did before
  dependencies existed.

When a target has no usable stored forecast and shows its lead-time
estimate instead, that estimate also counts from the date its
latest-finishing predecessor is estimated to finish. Every viewer sees the
same estimate, whichever predecessors they can see.

Adding or removing a dependency recomputes the dependent, every target that
depends on it and their programs, within about a minute. Completing a task
does the same for its own target and everything downstream of it. A
predecessor is never recomputed because of its dependents.

The full model, its costs and its triggers are in
[Forecasting](forecasting.md#dependencies).

## Why the date moved: waiting on

When a predecessor moves a target's estimate, Stride says which one. The
target is **waiting on** its incomplete direct predecessor with the latest
estimate; when two finish the same day, the one created first is named.

That shows as a **Waits on** line, for example "Waits on Platform beta
(est. Dec 18, 2026)":

- **on the target page**, under the estimate in the header;
- **on the program page**, on that target's row;
- **on `/agents`**, where the risk explainer for a slipped target adds that
  it waits on the predecessor, estimated to finish on that date, so its own
  work is counted from that date.
- **in Why this target is at risk on the target page**, the same reason as
  on `/agents`, for that one target.

No line shows when nothing waits, or when the predecessor it waits on has no
estimate of its own, since then it did not move the date.

The target page also shows a **Depends on** list and a **Blocks** list, the
targets this one waits on and the targets that wait on it, each with its
status and estimate. A predecessor estimated to finish after the target's own
date is flagged: "This target is due Dec 12, 2026, before Platform beta is
estimated to finish (Dec 18, 2026)".

## Programs

A program takes the later of its pooled estimate and its critical path. In
each trial, the program finishes on the later of:

- **the pooled finish**, all member targets' remaining work counted together
  as described in [Programs](programs.md); and
- **the chained finish of every member that waits on an incomplete
  predecessor**, whether that predecessor is in the program or outside it.

The predecessor's own work is never added to the pool. A program with no
member waiting on an incomplete predecessor gets exactly the pooled estimate
it got before.

## Hidden predecessors

A predecessor can sit on a board you cannot access. It still moves the
estimate, because estimates are the same for everyone, but Stride never shows
you its name or its status:

- the **Depends on** list counts it and says "It also depends on 1 target
  you cannot see.";
- the **Blocks** list says "1 target you cannot see also depends on this
  one." for a dependent you cannot see;
- the **Waits on** line says "Waits on another target (est. Dec 18, 2026)";
- the API returns `hidden_dependency_count`, and a `waiting_on` with no id
  or name.

## The feature flag

Everything on this page you can see is behind the `:target_dependencies`
flag, checked for each viewer:

- the Depends on and Blocks lists, and adding and removing dependencies on
  the Edit Target page;
- the Waits on lines on the target and program pages;
- the predecessor reason in the `/agents` risk explainer and in Why this
  target is at risk on the target page;
- the `depends_on`, `hidden_dependency_count` and `waiting_on` fields of
  [`GET /api/me/targets`](api/me_targets.md), which come back empty, `0` and
  null with the flag off.

Turning the flag off hides the feature but keeps the edges, and the edges
keep their effect on estimates: forecasts and lead-time estimates still start
after predecessors finish, on every surface, flag or no flag. Turning it back
on shows the same dependencies as before. The flag is managed like every
other flag, as described in [Feature Flags](feature-flags.md).

## For developers

- Edges live in `target_dependencies` (`Kanban.Targets.TargetDependency`),
  written through `Kanban.Targets.add_dependency/3` and
  `Kanban.Targets.remove_dependency/3`, which delegate to
  `Kanban.Targets.Dependencies`. Every write takes one advisory lock, so two
  concurrent adds cannot together form a cycle.
- `Kanban.Forecasts.Chain` gives each trial its start day, and
  `Kanban.Forecasts.ProgramChain` the program's critical path.
- `Kanban.Targets.PredecessorEstimates` anchors the lead-time estimate and
  picks the predecessor a target is waiting on.
  `KanbanWeb.WaitingOnText` renders the Waits on line.
- Adds and removes emit `[:kanban, :target, :dependency_added]` and
  `[:kanban, :target, :dependency_removed]`, listed under
  [Telemetry Events](telemetry.md#domain-target).
