# Forecasting

Stride forecasts when a delivery target or a program will be finished by
simulating its remaining work against the recent throughput of the boards
behind it. Forecasts are computed in the background and stored, so a page
reads one stored row instead of running a simulation on every view. This page
describes the model, where its input comes from, how the rows are stored,
what recomputes them, the load that causes, and how to backfill the
throughput history on a new or restored instance.

## The model

`Kanban.Targets.MonteCarlo` runs a Monte Carlo simulation: each trial starts
on the day of the recompute, or for a target with predecessors on the day
they finish in that trial (see Dependencies below), and, day by day, draws a
daily completed-task count from the sample until the remaining count reaches zero. The trials'
finishing days give three dates, the 50th, 85th and 95th percentiles.
Trials default to 1,000 and are clamped to 100..2,000, and each trial stops
at the simulation horizon, so the worst case is bounded by trials times the
horizon in simulated days.

The remaining count comes from the same assembly the current estimate uses:
`Kanban.Targets.Progress` for a target, and `Kanban.Programs.Progress` for a
program, which pools the goals of every member target. The sample is the
daily completed counts of the distinct boards behind those goals, summed day
by day over the 90 complete UTC days ending yesterday
(`Kanban.Forecasts.Compute.sample_days/0`). A board shared by two member
targets of a program is counted once per day.

### Dependencies

A target that depends on other targets cannot start until they finish, so
each trial of its forecast starts on the latest finish day of its direct
predecessors in that same trial (`Kanban.Forecasts.Chain`). Every incomplete,
unarchived ancestor is simulated inside the dependent's own recompute, from
its own boards' 90-day throughput, its own remaining work and its own seed,
starting each of its trials at the latest finish of its own predecessors. A
predecessor's stored row is never read, because it can be up to an hour
stale, and a predecessor simulated in the chain gives the same dates as its
own row for the same day. Throughput is never pooled across a chain.

- A complete or archived predecessor counts as finished on day 0.
- A predecessor with no throughput never finishes, so its dependents are
  `beyond_horizon`, not `no_throughput`.
- A dependent with nothing remaining stays `nothing_remaining`.
- A shared ancestor (a diamond) is simulated once per recompute.
- A cycle in the stored edges, which dependency writes refuse, is treated as
  finished at the repeated target, with a warning naming its id.

Who can add a dependency, its limits and what each surface shows about it
are in [Target Dependencies](target-dependencies.md).

The recompute reads the closure's edges in one query
(`Kanban.Targets.predecessor_edges/1`) plus one progress read and one
throughput read per incomplete ancestor; a complete ancestor costs only its
progress read, which is how it is found complete, and an archived one costs
nothing. A target with no predecessors
stores exactly the forecast it stored before.

A program follows the critical-path rule (`Kanban.Forecasts.ProgramChain`):
each trial finishes on the later of the pooled finish and the chained finish
of every unarchived member target that waits on an incomplete predecessor,
whether that predecessor is in the program or outside the program, so the
forecast is the later of the pooled estimate and the critical path. Each
waiting member is simulated from its own boards, remaining work and seed,
starting after its predecessors, exactly as above. The predecessor's own work
is never added to the pool. The program recompute reads its members' edges in
one query plus one progress read and one throughput read per incomplete
predecessor and waiting member, and a program with no member waiting on an
incomplete predecessor is unchanged: it stores exactly the pooled forecast.

Every stored row records why its dates are what they are:

- `forecast`: every percentile has a date.
- `beyond_horizon`: at least one percentile fell beyond the horizon, and that
  date is empty.
- `nothing_remaining`: every member goal is complete; all dates are empty.
- `no_throughput`: work remains but the sample window has no completed task
  on any of the boards; all dates are empty.

## The daily throughput rollup

The sample is read from a per-board daily rollup of completed tasks
(`Kanban.Metrics.Throughput`), not from the tasks table.
`Kanban.Metrics.ThroughputRollupWorker` refreshes it on the `:maintenance`
queue:

- every night at 00:19 UTC it refreshes the last three days;
- every Sunday at 00:41 UTC it resyncs the last 90 days, the whole sample
  window.

Board throughput therefore changes once a day, which is why a completion only
recomputes its own target, the targets that depend on it and their programs
(see Triggers).

A Jira import is the exception: it writes done work with its Jira completion
dates, which can be years old. When a run is imported, and when it is undone,
`Kanban.Imports.ThroughputRefresh` enqueues one job that refreshes only the
boards holding the run's done work, from its oldest completion up to
yesterday (`Kanban.Metrics.ThroughputRollupWorker.enqueue_boards/3`). A run
with no work completed before today enqueues none.

## Storage

`Kanban.Forecasts` stores one row per target in `target_forecasts` and one
row per program in `program_forecasts`, upserted on every recompute. A row
holds only dates, counts, the outcome and `computed_at`: no titles and no
task data. A target row also holds `start_p50_date`, the median day the
target can start once its predecessors finish, when that is after today, and
`nil` otherwise. A recompute of a missing or archived subject deletes its row.

The rows are computed unscoped, once per subject, so every viewer sees the
same row. **A page that shows a forecast must first decide whether the viewer
may see the target or program**; `Kanban.Forecasts.list_target_forecasts/1`
and `Kanban.Forecasts.list_program_forecasts/1` do not.

## Triggers

`Kanban.Forecasts.Worker` recomputes one subject per job on the `:forecasts`
queue. Its args are only a kind and an id, `%{"kind" => "target", "id" => 42}`
or `%{"kind" => "program", "id" => 7}`; any other args are cancelled.

### After a completion

Each of the four ways a task enters or leaves Done enqueues a recompute of the
task's own target (the target of its parent goal, or of the goal itself),
every active target that depends on it directly or through a chain, and the
active program of each (`Kanban.Forecasts.subjects_for_task/1`). A dependent's
chained forecast starts when its predecessors finish, so it moves whenever
their work does. Its predecessors are never enqueued: their forecasts do not
read their dependents. A diamond enqueues the shared descendant once:

1. an agent completion that moves the task straight to Done
   (`Kanban.Tasks.AgentWorkflow.Support.finalize_completion/5`);
2. an agent completion that moves a `needs_review` task to Review
   (`Kanban.Tasks.AgentWorkflow.Completion`);
3. a move into or out of Done on the board (`Kanban.Tasks.Positioning.move_task/3`);
   a move out of Done counts because the remaining count went back up;
4. a human review approval (`Kanban.Reviews.ReviewCommit`), enqueued only
   after the approval's transaction commits, so a rolled-back approval
   enqueues nothing.

A task with no parent goal or a goal with no target enqueues nothing. An
archived target enqueues only its active program, which still pools the goals
of its archived members. Other targets on the same board are never enqueued unless
they depend on the task's target: their remaining counts did not change, and
their throughput only changes at the nightly rollup.

### After a dependency change

Adding or removing a dependency (`Kanban.Targets.add_dependency/3`,
`Kanban.Targets.remove_dependency/3`) enqueues a recompute of the dependent
target, every active target that depends on it, and their programs
(`Kanban.Forecasts.Worker.enqueue_for_target/1`), once the edge's transaction
has committed. The predecessor is not enqueued, and a refused write enqueues
nothing. These jobs share the debounce and uniqueness below.

The job is scheduled 60 seconds out and is unique on its kind and id for 60
seconds over the `available` and `scheduled` states. A burst of completions
on one target therefore leaves one scheduled job for the target and one for
its program. `executing` is deliberately not in those states: a completion
that arrives while the subject's recompute is running schedules a fresh job,
so its change is never lost. A failure to insert the job is logged and never
fails the completion.

### After a Jira import or its undo

Once the refresh of the imported boards has run, it enqueues a recompute of
every active target with a goal on one of them, the targets that depend on it
and their programs (`Kanban.Forecasts.Worker.enqueue_for_boards/1`), or, for
an archived target, its active program only. An undo deletes those goals with
their boards, so it reads the same targets first and enqueues their recompute
itself, once it has committed. These jobs share the debounce and uniqueness
above. A new import's boards usually back no target yet, so an import usually
enqueues none.

### The hourly sweep

`Kanban.Notifications.TargetStatusWorker` runs at minute 17 of every hour.
After it derives and notifies target and program statuses, it enqueues a
recompute, available at once, for every active target and program
(`Kanban.Forecasts.Worker.enqueue_all_active/0`). This is the freshness
backstop: it picks up the nightly throughput rollup, and any change no
completion path enqueued: creating a child task, deleting or archiving an
unfinished one, editing a task's status or goal, assigning a goal's target,
moving a target between programs, or a bulk move. It also enqueues every
archived target or program that still has a stored row, so that row is
deleted within the hour.

The sweep inserts its jobs with `Oban.insert_all/1` in chunks of 500, so it
never holds one long transaction. Bulk inserts skip Oban's unique check, so
the sweep first leaves out every subject that already has an available or
scheduled job. Only a job the worker would run counts, one whose id is a JSON
integer: a job with a malformed id neither hides its subject nor stops the
sweep. A completion racing the sweep can still add one extra job;
that is harmless, because a recompute is an idempotent upsert.

The status the sweep derives is computed before the recomputes it fans out
run, so it reads forecasts up to an hour old. That lag is accepted.

### Precedence

If the debounce and freshness ever conflict, the debounce wins, because it is
what caps the load. The hourly sweep keeps every forecast at most about an
hour stale.

## Load expectations

- The sweep enqueues one job per active target and program per hour: about
  1,000 upserts an hour for 1,000 active targets.
- Completions add at most one job per target, and one per program, per
  minute, however many tasks of that target complete in that minute.
- Each recompute is one simulation of a few to tens of milliseconds, bounded
  by the trials times the horizon, plus a handful of reads and one upsert.
- The `:forecasts` queue has a depth of 5 (`config/config.exs`), so at most
  five simulations run at once on each node.

A job that raises is retried, up to three attempts in all. A recompute that
cannot store its row because the subject vanished meanwhile is cancelled
rather than retried; the next recompute finds the subject missing and
deletes its row.

## Feature flag

Nothing on this page is behind a feature flag. Each target's and program's
estimated completion date is its stored p50 date, and at-risk is derived from
that same date, on every surface that shows an estimate.
`Kanban.Targets.ForecastEstimates` reads the rows in one query per kind for a
whole list, and a target or program with no stored row, a row with no p50
date, or a stale row keeps the median lead-time estimate. Staleness is judged
on the UTC date, since rows are computed on UTC days: a p50 date before
yesterday (UTC) is stale, and one of yesterday (UTC), the last row before the
next recompute, is shown as today (UTC), so the first sweep after midnight
does not fall back and notify a slip that the recompute takes back an hour
later. A `beyond_horizon` row whose p50 fell past the simulation
horizon stores no p50 date, so it shows the lead-time estimate too; one where
only p85 or p95 fell past keeps its p50 date and shows it. The p85 and p95
dates are still computed and stored, but they do not drive the estimate. The lead-time sample
starts at midnight UTC on the first day of the throughput sample for the
reading UTC day, so for a row computed that day any completion that fed it
also feeds the fallback, and a row with no p50 date does not fall back to a
blank estimate when history exists. A row computed the day before sampled one
earlier day, so until its next recompute a subject whose only completion is
on that earlier day can still show no estimate.

On the web that date appears with no new element: the "Est." date on the
targets and programs strip cards on the boards page, the estimate on the
target and program progress headers and on each program's target rows, and
the date the risk explainer names for a slip. Each of them reads the
summary's `:estimated_completion_date` and decides a slip with
`Kanban.Targets.Status.slipped?/2`, the comparison the at-risk badge is
derived from, so a card's slip highlighting and its badge always agree. No
range or percentile is shown.

Target dependencies are the one exception to "nothing on this page", and only
for what they show. The `:target_dependencies` flag hides the dependency
lists, the Waits on lines and the dependency fields of the API, but not their
effect: the start-day chaining, the program critical path and the dependent
fan-out above run with the flag on or off, so turning it off keeps the edges
and every estimate they move. See
[Target Dependencies](target-dependencies.md#the-feature-flag).

## Backfilling throughput

Backfill is automatic on deploy. A migration inserts the first backfill chunk
straight into `oban_jobs` (Oban is not running during `bin/migrate`), the
running nodes work through the chain of 30-day chunks, and the chunk that ends
the chain enqueues a recompute of every active target and program, so stored
forecasts reflect the full history minutes after a deploy. A database with no
completed task gets no job. Until the recompute stores a row, a target or
program keeps the median lead-time estimate.

An instance restored from an older backup has no rollup history for the
missing days, so every forecast reads `no_throughput` until the rollup has
filled the sample window. Backfill it by hand from a remote console on a
running node, such as `bin/kanban remote`:

```elixir
# Every day from the earliest completion up to yesterday (UTC)
Kanban.Metrics.ThroughputRollupWorker.enqueue_backfill()

# Or only the days from a floor date up to a given day
Kanban.Metrics.ThroughputRollupWorker.enqueue_backfill(~D[2026-11-30], ~D[2026-08-01])
```

The backfill runs as a chain of 30-day chunks on the `:maintenance` queue and
returns as soon as the first chunk is enqueued. Once the last chunk runs, it
enqueues a recompute of every forecast from the full history itself; to
recompute them at any other time, run the sweep's fan-out yourself:

```elixir
Kanban.Forecasts.Worker.enqueue_all_active()
```

## Telemetry

Every recompute that stores a row emits
`[:kanban, :target, :forecast_computed]` with the target and program ids, the
outcome, the trials and the duration. Its row is under the `target` domain in
[Telemetry Events](telemetry.md#domain-target).
