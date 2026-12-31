# Programs

A program groups delivery targets the way a target groups goals. Use one when
several targets have to land together, for example a launch that needs the
web release, the iPhone release and the Android release, and you want one
date, one status and one estimate for the whole effort.

A program has no goals or tasks of its own. Everything it shows comes from its
member targets' goals, counted together.

## What a program is

A program has:

- **a name**, required, up to 255 characters;
- **a target date**, required: the day the whole program should be done;
- **a description**, optional;
- **an owner**: whoever created it. Only the owner can edit it, add or
  remove its targets, open its page, archive it or unarchive it, and only the
  owner is emailed about it. A target's own owner can also take their target
  out of the program (see Leaving a program). Deleting the owner's account deletes the programs they
  own; their member targets stay, free to join another program.

## One level, one parent

Programs are one level deep:

- **A program holds targets, and nothing else.** It cannot hold goals
  directly, and it cannot hold another program, so programs never nest.
- **A target is in at most one program.** Adding a target that is already in
  another program is refused; Stride never moves it for you. The program form
  lists such targets under **Unavailable Targets** and names the program that
  holds each one. To move a target, remove it from its program first.
- **A target you can change can join**, as long as it is not archived and is
  in no program. You can change a target you own, or one with a goal on a
  board you can edit (owner or modify access). Seeing a target is not enough:
  someone who can only read its boards cannot add it to their program, the
  same rule that keeps them from adding goals to a target. A target you can
  see is one with at least one goal on a board you can access.
- **An archived target cannot be added**, but a member that is archived later
  stays a member and keeps counting.

Goals still belong to targets exactly as before, so a goal reaches a program
only through its target.

## The pooled numbers

A program's numbers come from every goal of every member target, pooled, as
if they were one big target:

- **Progress** is the completed child tasks over all child tasks of those
  goals, shown as `completed/total` and a percentage. It counts tasks, never
  goals or targets.
- **The estimate** is the remaining child tasks across all member targets,
  times the median time a task takes from creation to completion on the boards
  behind those goals, counting only tasks completed since midnight UTC on the
  first of the 90 complete UTC days ending yesterday, the same days the stored
  throughput forecast samples, so a stored forecast and this fallback always
  count the same history. It is
  shown as a calendar day. It is not the latest
  member target's own estimate, unless that member waits on a predecessor
  (below), and two targets that each look fine can pool into an estimate later
  than either.
- **Dependencies** follow the critical-path rule: the estimate is the later of
  the pooled estimate and the critical path, the latest finish of any member
  target that waits on an incomplete predecessor, whether that predecessor is
  in the program or outside the program. A waiting member cannot use its
  boards until its predecessor finishes, so the pool alone is too early when
  the member's boards differ from its predecessor's, or when the predecessor
  sits outside the program. The predecessor's own work is never added to the
  pool. Two members chained on the same boards already behave like work in
  series in the pool, so their estimate stays close to the pooled one. A
  program with no member waiting on an incomplete predecessor is unchanged.
  The same rule applies to the stored forecast and to the lead-time fallback,
  and the status is still derived from the resulting date.
- There is **no estimate** when every goal is complete, when nothing is left
  to do, or when those boards have no tasks completed in that window to
  learn from.
- When a stored throughput forecast exists, the estimate is instead the
  stored program forecast's 50th-percentile (p50) date, and each member
  target row shows its own stored target forecast's p50 date. The status
  reads at risk when that same date is after the target date. A program or
  target with no stored forecast date, or a stale one from before yesterday
  (UTC), falls back to the median lead-time estimate above. Every viewer who can
  see the program and has remaining work in view gets the same forecast date;
  the progress counts stay the viewer's own, so a viewer whose visible goals
  are all done sees no estimate.
  See [Forecasting](forecasting.md).

Only goals on boards you can access are counted, so two people can see
different numbers for the same program. Archiving uses the owner's numbers.

A program with a single member target shows exactly that target's progress.
Its estimate and status can still differ from the target's: the program and
the target each keep their own stored forecast, so when only one of them has a
current forecast date the other uses the lead-time estimate. With no estimate
at all, the program measures the calendar from its own creation day (see
Statuses).

## Statuses

A program is always in one of four statuses: **On track**, **At risk**,
**Missed** or **Complete**. The first rule that matches decides it:

1. No goals yet: **On track**.
2. Every goal complete: **Complete**, even after the target date.
3. Today is after the target date: **Missed**.
4. With an estimate, the estimate decides: one that falls after the target
   date is **At risk**, and one on or before it is **On track** however far
   the work lags the calendar. The strip and the program page mark an estimate
   after the target date **Slipped**. Only with no estimate does the calendar
   fallback apply: completed work trailing the calendar by more than
   15 percentage points is **At risk**. The calendar runs from the day the
   program was created to its target date, both read in your time zone; a goal
   with no child tasks counts as one unit of work, so a program of such goals
   can be at risk while its progress reads `0/0`.
5. Anything else: **On track**.

These are the same rules a target uses, applied to the program's own target
date and creation day. Archived is not a status: archiving is separate, and
only a complete program can be archived.

## Where programs show

### On the boards page

The boards page always has **New Program** and **Archived programs** links.
When you can see at least one active program, a Programs strip appears above
the Targets strip. Each card shows the program's name, its target date
(**Due.**), its estimate (**Est.**), its status, how many member targets you
can see, and its progress bar, soonest target date first.

Your own programs are always in the strip, even a new one with no targets yet
or one whose goals have all been deleted or moved, so you can always reach and
edit them.

The strip also lists programs other people own when you can see one of their
targets. Only the owner can open a program's page, so only the owner's cards
are links; anyone else sees the same card as plain text.

### Creating and editing

**New Program** opens a form for the name, target date and description. Save
the program first; then the edit form lets you add targets from
**Available Targets** and remove them from **Member Targets**. Available
Targets lists only the targets you can change. Member Targets lists every
member, including one whose goals you can no longer see, so you can always
take it out; such a member shows as **A target you can no longer see**,
without its name or date.

### Leaving a program

A target's owner can take their target out of any program, whoever owns the
program: the target's page shows **Remove from program** while the target is
in one. So a target can never be kept in a program its owner does not want
it in.

### The program page

The owner's program page shows the pooled status, progress and estimate, and
one row per member target with that target's own status and progress, each
linking to the target. **Edit Program** opens the form. **Archive program**
appears only while the program is complete.

### Archiving

Archiving takes a complete program off the boards page and the app's list and
moves it to **Archived programs**, newest first. The archived list shows no
status, progress or estimate, and lists the archived programs you can see the
same way the strip does. Only the owner's rows show the description, link to
the program page and offer **Unarchive**; the owner can unarchive a program at any time, complete
or not, and it appears on the boards page again. Archiving counts as the
program reaching complete, so a program that slips after it is unarchived
emails again.

### Email

Stride checks every active program once an hour. When a program becomes
**At risk** or **Missed**, its owner gets an email, **Program status changed**,
linking to the program page. A program moving back to on track or complete
sends nothing, so a later slip emails again, and a status that has not changed
never emails twice. A program with no member target whose goals the owner can
see is checked as on track, so one that is emptied and refilled emails again
if it slips. The owners of its member targets are not told. The email
is on by default and can be turned off under **Program status** in your
notification settings; it is never sent as a push notification. While paid
plans are enforced, only an owner with paid access, such as an Organization
member, is told; anyone else still sees the badge change but gets no email or
notification.

The hourly check uses the day in the time zone of your push settings, on your
[notification preferences](push-notifications.md#quiet-hours), or in UTC when
you have none, while the boards page uses your browser's time zone. So when the
two differ, the email can arrive a few hours before or after the badge you see
changes. Changing the time zone does not send the same slip twice; see
[the day a status is judged on](dates-and-times.md#the-day-a-status-is-judged-on).

## The API

The Stride app reads programs through two person routes, documented in
[the Programs list and Program screen](api/me_programs.md):

- `GET /api/me/programs` lists the active programs the strip shows, with
  `status`, `target_date`, `estimated_completion_date`, `target_count`,
  `completed`, `total` and `owner`.
- `GET /api/me/programs/:id` returns one program you own with its member
  targets; anyone else gets `404`.

Both are read-only, need a device access token rather than an agent API
token, and are part of the Stride app plan. The status is worked out in the
device's time zone, else UTC. The plan also hides member targets that have no
goal on a board the plan unlocks, so `target_count` and the target rows can be
smaller than the web's, and a program with no such member target is left out
of the list altogether. The status, estimate, `completed` and `total` are
always the web's ([Plans](api/me_programs.md#plans)).

## For developers

- `Kanban.Programs` is the context: create, update, assign and unassign
  targets, archive and unarchive, and the list and progress reads. Every write
  checks ownership through `get_owned_program/2`.
- `Kanban.Programs.Queries` holds the queries. Program visibility is built on
  `Kanban.Targets.Queries.member_target_ids_query/1`, the one definition of
  target visibility. The one-program-per-target rule is a conditional update
  on `delivery_targets.program_id`, so two programs can never both claim a
  target, and it refuses a target archived in the meantime. Assigning a
  target and archiving both lock the program row first
  (`Kanban.Programs.Queries.lock_program/1`), so an archive never judges a
  program complete while an unfinished target is joining it.
- `Kanban.Programs.Membership` holds the membership rules that
  `Kanban.Programs` delegates to: who may add a target
  (`Kanban.Programs.Membership.changeable_target_ids/2`: the target's owner, or someone with write access
  to one of its goals' boards), removing, `leave_program/2` for a target's
  owner, and the owner's member list, which loads only `id` and `program_id`
  for a member they can no longer see.
- `Kanban.Programs.Progress` pools member goals through the target modules
  and calls `Kanban.Targets.Status.derive/4`, so a program can never be
  measured differently from a target.
- `Kanban.Notifications.TargetStatusWorker` sweeps programs after targets,
  and `Kanban.Programs.StatusWatermark` records the last status it saw so a
  change is emailed once.
- `Kanban.Programs.AppPrograms` builds the API rows.
- The web pages are `KanbanWeb.ProgramLive.Form`, `KanbanWeb.ProgramLive.Show`
  and `KanbanWeb.ProgramLive.Archived`, and the strip is
  `KanbanWeb.ProgramsStrip`. The routes are in the signed-in `live_session`,
  with `/programs/archived` declared before `/programs/:id`.
- Programs are not behind a feature flag.
