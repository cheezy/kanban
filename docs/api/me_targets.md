# GET /api/me/targets and GET /api/me/targets/:id

The Stride mobile app's Targets list and Target screen
([design](../plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md), §6.16, §6.17,
§7.10): every delivery target the person can see with its status and task
counts, and one target the person may view with its goals and why it is at
risk.

This is not an agent endpoint. Agents keep using the routes in the
[API reference](README.md) with their API token.

## Authentication

A device access token, sent as `Authorization: Bearer <token>`, exactly as for
[GET /api/me](get_me.md#authentication), with the same
[`X-Stride-App` header](get_me.md#the-version-header). An agent API token is
refused with `401`.

Every response here, success or error, is `cache-control: private, no-store`
([caching](README.md#caching-of-the-person-api)).

## Plans

Both routes are plan-gated with the `mobile_app` feature. While paid plans
are enforced, a person whose plan does not include the Stride app gets the
[`plan_required` body](me_reviews.md#plans).

Goals on boards the plan does not unlock are left out, as the app's other
cross-board lists leave them out:

- a target's `goal_count` counts only its goals on unlocked boards, and a
  target with no goal on an unlocked board is not listed;
- the Target screen lists no goal row and no stalled goal from a locked
  board.

A target's `status`, estimate, `completed` and `total` stay the web's, whatever
the plan.

## The status is the web's

Both routes derive the status at read time, as the web does, in the device's
time zone (the `time_zone` sent with
[PUT /api/me/devices/current](me_devices.md)), else UTC. So a target whose date
is today in one zone and yesterday in another can be at risk on one phone and
missed on another, exactly as two browsers in those zones show it. The app
never computes a status.

`status` is one of `on_track`, `at_risk`, `missed` and `complete`, always as
that enum and never as translated text, so the app draws its own words in the
person's language.

## GET /api/me/targets

`200 OK` with the person's targets:

```json
{
  "data": {
    "targets": [
      {
        "id": 3,
        "name": "1.0 launch",
        "status": "at_risk",
        "target_date": "2026-12-15",
        "estimated_completion_date": "2026-12-19",
        "goal_count": 5,
        "completed": 6,
        "total": 20,
        "archived_at": null,
        "owner": true,
        "can_open": true,
        "depends_on": [
          {
            "id": 2,
            "name": "Platform beta",
            "status": "at_risk",
            "estimated_completion_date": "2026-12-18"
          }
        ],
        "hidden_dependency_count": 1
      }
    ]
  }
}
```

### Which targets

The same targets as the web lists on `/agents` and the boards strip: every
active target with at least one member goal on a board the person can see,
soonest target date first. Ownership doesn't limit the list. Archived targets
are left out; they stay on the web.

### A target row

- `status`, `estimated_completion_date`, `completed` and `total` are the
  target's delivery rollup, the same read behind the delivery health band on
  `/agents`. `estimated_completion_date` is `null` when there is no estimate.
- `estimated_completion_date` is the 50th-percentile (p50) date of the
  target's stored Monte Carlo forecast ([Forecasting](../forecasting.md)),
  the same date the web shows. When the target has no stored forecast, its
  forecast has no p50 date (no throughput yet, or past the simulation
  horizon), or the stored row is stale (its p50 date is before yesterday,
  UTC), the date falls back to the median lead-time projection from the
  boards' last 90 days of completions. A p50 date of yesterday (UTC) is
  served as today (UTC), since open work cannot finish in the past. It is
  `null` when neither gives a date, such as when the target has no remaining
  work or its boards have no completions in the last 90 days. The field's name, type and `YYYY-MM-DD` format are
  unchanged, so older app versions read it as before.
- `completed` and `total` count the member goals' child tasks, never the
  goals themselves, as the boards strip counts them.
- `goal_count` is the number of member goals (on boards the plan unlocks).
- `archived_at` is when the target was archived, or `null` while it is
  live, so the app can mark an archived one.
- `owner` is `true` when the person owns the target, so may edit and archive
  it on the web. It is `false` for everyone else, including a read-only
  viewer.
- `can_open` is `true` when `GET /api/me/targets/:id` answers `200` to the
  person: for the owner, and for anyone who can reach the board of every
  member goal, archived goals included (see [Who may open a
  target](#owner-only)). It is `false` otherwise, and the person reaches the
  target's goals through the [Goals list](me_goals.md) instead. It is read for
  the whole list in one query. A program's member-target rows on
  [GET /api/me/programs/:id](me_programs.md) leave it out, so the contract does
  not require it.
- `depends_on` lists the target's direct predecessors (the targets it waits
  on) that the person can open, each with its `id`, `name`, `status` and
  `estimated_completion_date`, ordered by target date, name and id. A
  predecessor that is also a row of the list carries the same `status` and
  estimate as its own row. A predecessor the person cannot open (see [Who may
  open a target](#owner-only)) is never listed or named; it is only counted in
  `hidden_dependency_count`. Both are read for the whole list at once: more
  rows add no query, and only a predecessor that is not itself a row of the
  list adds the queries its own summary needs.
- `hidden_dependency_count` is how many direct predecessors the person cannot
  open.
- `depends_on` is empty and `hidden_dependency_count` is `0` while target
  dependencies are turned off for the person (the `:target_dependencies`
  feature flag), and on a row whose `can_open` is `false`. Both fields are
  additive: a program's member-target rows on
  [GET /api/me/programs/:id](me_programs.md) leave them out, so the contract
  does not require them.

### Check order

1. the person's plan (`403 plan_required`).

## GET /api/me/targets/:id

`200 OK` with the target, its goals and its risk:

```json
{
  "data": {
    "target": {
      "id": 3,
      "name": "1.0 launch",
      "status": "at_risk",
      "target_date": "2026-12-15",
      "estimated_completion_date": "2026-12-19",
      "goal_count": 1,
      "completed": 6,
      "total": 20,
      "archived_at": null,
      "owner": true,
      "can_open": true,
      "depends_on": [
        {
          "id": 2,
          "name": "Platform beta",
          "status": "at_risk",
          "estimated_completion_date": "2026-12-18"
        }
      ],
      "hidden_dependency_count": 1
    },
    "goals": [
      {
        "id": 4790,
        "identifier": "G88",
        "title": "Ship the Stride app",
        "status": "in_progress",
        "board": {"id": 12, "name": "Mobile"},
        "target": {"id": 3, "name": "1.0 launch"},
        "counts": {"total": 9, "completed": 4, "doing": 2, "review": 1, "blocked": 0},
        "waiting_on_you": 1,
        "hook_failed": false
      }
    ],
    "risk": {
      "slipped": {"estimate": "2026-12-19", "target_date": "2026-12-15"},
      "stalled": [
        {
          "id": 4790,
          "identifier": "G88",
          "title": "Ship the Stride app",
          "agents": [{"name": "Claude", "reasons": ["stuck"]}]
        }
      ],
      "waiting_on": {"target_id": 2, "name": "Platform beta", "estimate": "2026-12-18"}
    }
  }
}
```

### Owner only

Who may open a target follows the web's `/targets/:id` (W2975): its owner,
and, read only, anyone who can reach the board of every member goal, archived
goals included. Anyone else gets `404`, never `403`, so the answer never
reveals that the target exists: that includes a person missing the board of
one member goal, and anyone but the owner when the target has no member goals.
If ownership moves to someone else, the old owner keeps reading it only while
they can still reach every member goal's board.

A viewer gets `owner: false`, so the app offers them no owner action. Editing,
archiving and goal assignment stay owner-only on the web.

### The target and its goals

- `target` is the target's row, as on `GET /api/me/targets`, with `owner`
  `true` only for the owner and `can_open` always `true`. Its `completed` and
  `total` are the counts `/targets/:id` shows, and its `goal_count` is the
  number of goal rows.
- `goals` has one row per member goal, as on the
  [Goals list](me_goals.md#a-goal-row): its board, its task counts, its
  pending reviews and whether its `after_goal` hook failed.
- A target the person may view that the web lists nowhere else (archived,
  or, for its owner, with no member goal the person can see) still answers
  `200`: its status and estimate come
  from its own progress, and it has no stalled goals. An archived one carries
  its `archived_at`.

### Risk

`risk` is present only when the target is `at_risk` and there is a stalled
goal or slipped estimate to give, as the risk explanation on `/agents` decides
those two reasons. An `at_risk` target with no estimate is at risk through the
calendar-lag fallback (D495); `/agents` explains that fallback, but `risk` has
no field for it yet, so such a target answers `risk: null`:

- `slipped` is the estimate and the target date when the estimate is past the
  target date, else `null`. Its `estimate` is always the same date as the
  target's `estimated_completion_date`;
- `stalled` lists each member goal that has stalled, by `id`, `identifier`
  and `title`, with the agents stalling it by name and their `reasons`. A goal
  is judged by its own live tasks, its unarchived tasks in Doing or Review: an
  agent holding one of them stalls it when that task is `stuck` (in Doing with
  no activity past the stuck threshold) and/or when the agent is `dormant` (no
  activity past the dormancy threshold), in that order. An agent stuck on
  another goal's task is not `stuck` here, and a goal whose tasks are all done,
  archived or not started never stalls. An archived task left in Doing or
  Review never makes an agent `stuck`, as on
  [GET /api/me/agents](me_agents.md#agents);
- `waiting_on` is the incomplete direct predecessor the target's estimate
  waits on, the one with the latest estimate, as `target_id`, `name` and
  `estimate` (its estimated completion date, or `null` when it has none).
  `target_id` and `name` are `null` when the person cannot open the
  predecessor, so a hidden target is never named. `waiting_on` is `null` when
  nothing waits (every predecessor is complete, or there are none) and while
  target dependencies are turned off for the person. A waiting predecessor
  never makes a `risk` by itself.

Otherwise `risk` is `null`: a missed, on-track or complete target has none,
and neither has an at-risk target with no slipped estimate and no stalled
goal.

### Check order

1. the person's plan (`403 plan_required`);
2. the target: one the person may view (`404`).

## Telemetry

A read that answers `200` emits `[:kanban, :status, :viewed]` with `surface:
:targets` for the list and `surface: :target` for one target, and `via`, the
device's platform; see the [telemetry guide](../telemetry.md#status-events).
It never carries the target or its name. A refused read emits nothing.

## Errors

- `401 {"error": "Missing or invalid Authorization header"}` when no
  `Authorization: Bearer` header is sent.
- `401 {"error": "Invalid access token"}` for an unknown, expired or revoked
  device token, for an agent API token, and for a device revoked while the
  request was in flight.
- `403` with the [`plan_required` body](me_reviews.md#plans).
- `404 {"error": "Not Found"}` for a target the person may not view, an id
  that names no target, or an id that is not a positive integer.
- `426` for an app version below the platform's minimum and `429` after too
  many failed authentications from one address, as for
  [GET /api/me](get_me.md#errors).
