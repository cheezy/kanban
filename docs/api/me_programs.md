# GET /api/me/programs and GET /api/me/programs/:id

The Stride mobile app's Programs list and Program screen (W2941): every
program the person can see with its status and task counts, and one program
the person owns with its member targets. A program groups delivery targets
the way a target groups goals, so these are the program counterparts of the
[Targets routes](me_targets.md).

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

Member targets with no goal on a board the plan unlocks are left out, as the
app's other cross-board lists leave them out:

- a program's `target_count` counts only its member targets with a goal on an
  unlocked board, and a program with no such member target is not listed;
- the Program screen lists no member target row without a goal on an
  unlocked board, and each row's `goal_count` counts only its goals on
  unlocked boards.

A program's `status`, estimate, `completed` and `total` stay the web's,
whatever the plan, and so do each member target row's.

## The status is the web's

Both routes derive the status at read time, as the web does, in the device's
time zone (the `time_zone` sent with
[PUT /api/me/devices/current](me_devices.md)), else UTC. So a program whose
date is today in one zone and yesterday in another can be at risk on one
phone and missed on another, exactly as two browsers in those zones show it.
The app never computes a status.

`status` is one of `on_track`, `at_risk`, `missed` and `complete`, always as
that enum and never as translated text, so the app draws its own words in the
person's language.

## GET /api/me/programs

`200 OK` with the person's programs:

```json
{
  "data": {
    "programs": [
      {
        "id": 7,
        "name": "Mobile 1.0",
        "status": "at_risk",
        "target_date": "2027-01-31",
        "estimated_completion_date": "2027-02-06",
        "target_count": 2,
        "completed": 9,
        "total": 31,
        "archived_at": null,
        "owner": true
      }
    ]
  }
}
```

With no program to list, `programs` is an empty array:
`{"data": {"programs": []}}`.

### Which programs

The programs the web lists in the Programs strip on the boards page: every
active program with at least one member target the person can see, soonest
target date first, then by id. Ownership doesn't limit the list. Archived
programs are left out; they stay on the web. A program with no member target
that has a goal on a board the plan unlocks is left out too, though the
strip still shows it ([Plans](#plans)).

### A program row

- `status`, `estimated_completion_date`, `completed` and `total` are the
  program's pooled progress, the same read behind the Programs strip: every
  member target's goals counted together. `estimated_completion_date` is
  `null` when there is no estimate.
- `estimated_completion_date` is the 50th-percentile (p50) date of the
  program's stored Monte Carlo forecast ([Forecasting](../forecasting.md)),
  the same date the Programs strip shows; each member-target row on the
  program detail carries its own target's forecast date the same way. When
  there is no stored forecast, it has no p50 date (no throughput yet, or past
  the simulation horizon), or the stored row is stale (its p50 date is before
  yesterday, UTC), the date falls back to the median lead-time projection
  from the boards' last 90 days of completions. A p50 date of yesterday
  (UTC) is served as today (UTC), since open work cannot finish in the past.
  It is `null` when neither gives a date, such as when nothing remains or
  the boards have no completions in the last 90 days. The field's name, type and `YYYY-MM-DD` format are
  unchanged, so older app versions read it as before.
- `completed` and `total` count the member goals' child tasks, never the
  goals or the targets themselves.
- `target_count` is the number of member targets (with a goal on a board the
  plan unlocks).
- `archived_at` is when the program was archived, or `null` while it is
  live, so the app can mark an archived one.
- `owner` is `true` when the person owns the program. Only the owner can open
  it with `GET /api/me/programs/:id`; everyone else reaches its targets
  through the [Targets list](me_targets.md).

### Check order

1. the person's plan (`403 plan_required`).

## GET /api/me/programs/:id

`200 OK` with the program and its member targets:

```json
{
  "data": {
    "program": {
      "id": 7,
      "name": "Mobile 1.0",
      "status": "at_risk",
      "target_date": "2027-01-31",
      "estimated_completion_date": "2027-02-06",
      "target_count": 2,
      "completed": 9,
      "total": 31,
      "archived_at": null,
      "owner": true
    },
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
        "owner": true
      },
      {
        "id": 5,
        "name": "1.0 store listing",
        "status": "on_track",
        "target_date": "2027-01-31",
        "estimated_completion_date": "2027-02-06",
        "goal_count": 2,
        "completed": 3,
        "total": 11,
        "archived_at": null,
        "owner": false
      }
    ]
  }
}
```

### Owner only

Only the program's owner may read it. Anyone else gets `404`, never `403`, so
the answer never reveals that the program exists. If ownership moves to
someone else, the old owner's next read is a `404`.

### The program and its targets

- `program` is the program's row, as on `GET /api/me/programs`, with `owner`
  always `true`. Its status, estimate, `completed` and `total` are the ones
  `/programs/:id` shows, and its `target_count` is the number of member
  target rows.
- `targets` has one row per member target, soonest target date first, then
  by id, as on the
  [Targets list](me_targets.md#a-target-row): its status, estimate, goal
  count, task counts and `owner`, but no `can_open`. Open one the person
  may view with `GET /api/me/targets/:id`.
- An archived program the person owns still answers `200`, with its
  `archived_at` set, as
  `/programs/:id` still shows it, and so does an owned program with no member
  target the person can see, with an empty `targets` array.

### Check order

1. the person's plan (`403 plan_required`);
2. the program: one the person owns (`404`).

## Telemetry

A read that answers `200` emits `[:kanban, :status, :viewed]` with `surface:
:programs` for the list and `surface: :program` for one program, and `via`,
the device's platform; see the
[telemetry guide](../telemetry.md#status-events).
It never carries the program or its name. A refused read emits nothing.

## Errors

- `401 {"error": "Missing or invalid Authorization header"}` when no
  `Authorization: Bearer` header is sent.
- `401 {"error": "Invalid access token"}` for an unknown, expired or revoked
  device token, for an agent API token, and for a device revoked while the
  request was in flight.
- `403` with the [`plan_required` body](me_reviews.md#plans).
- `404 {"error": "Not Found"}` for a program the person does not own, an id
  that names no program, or an id that is not a positive integer.
- Both routes are read only: `POST`, `PATCH`, `PUT` and `DELETE` are not
  routed on these paths.
- `426` for an app version below the platform's minimum and `429` after too
  many failed authentications from one address, as for
  [GET /api/me](get_me.md#errors).
