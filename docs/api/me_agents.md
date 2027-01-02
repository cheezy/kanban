# GET /api/me/agents and GET /api/me/goals/:id/after_goal

The Stride mobile app's Agents tab
([design](../plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md), §6.10, §7.10,
decision 9): the person's agents, the open goals they are working on or whose
after-goal step failed, and a goal's last `after_goal` attempt.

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

- `GET /api/me/agents` leaves out every board the plan does not unlock, as the
  app's other cross-board lists do: an agent's work on such a board counts
  toward nothing, and no goal on one is listed.
- `GET /api/me/goals/:id/after_goal` checks the goal's board's plan too, and
  only once the person is known to see the goal, so a `403` never reveals a
  goal.

## GET /api/me/agents

`200 OK` with the roster and its [goals](#goals):

```json
{
  "data": {
    "agents": [
      {
        "name": "Claude Opus 4.6",
        "owner": {"id": 12, "name": "Sam Rivera"},
        "status": "working",
        "stuck": false,
        "signal": "active",
        "live_reporting": true,
        "dormant": false,
        "last_active_at": "2026-11-20T09:14:02Z",
        "idle_until": null,
        "current_task": {"identifier": "W2711", "title": "Add the member table"},
        "current_tasks": [
          {
            "id": 4711,
            "board_id": 55,
            "identifier": "W2711",
            "title": "Add the member table",
            "column": "doing",
            "claimed_at": "2026-11-20T08:40:00Z",
            "via": "stride:task-runner",
            "step": "implementation",
            "step_started_at": "2026-11-20T08:52:00Z",
            "signal": "active",
            "last_signal_at": "2026-11-20T09:14:02Z",
            "failed_hook": null,
            "waiting": null
          }
        ],
        "between_tasks": [
          {"activity": "after_review", "last_signal_at": "2026-11-20T09:13:40Z"}
        ],
        "today": 3,
        "last_7d": 14,
        "via": ["stride:task-runner"]
      }
    ],
    "goals": [
      {
        "id": 4790,
        "identifier": "G88",
        "title": "Organization members",
        "status": "in_progress",
        "board_id": 55,
        "counts": {"total": 9, "completed": 4, "doing": 1, "review": 1, "blocked": 0},
        "hook_failed": false
      }
    ],
    "idle_hours": 24,
    "signal_minutes": {"quiet": 2, "silent": 30}
  }
}
```

`idle_hours` is how many hours after its last activity an idle agent stays
current, the number for a line such as *Show 4 not seen in 24 hours*. It is 24
unless the server sets another
([`idle_hours`](../live-agent-view.md#the-idle-agents)). Each agent's
`idle_until` is counted with it. The two fields are newer than the rest, so the
contract does not require them: an older server, or a roster an app saved
before, has neither.

`signal_minutes` has the two limits an app ages a signal by on its own clock,
counted from the task's `last_signal_at`: a signal is Quiet from `quiet` minutes
on, 2 by default, and Silent after more than `silent` minutes, 30 by default, for
a task in Doing only. They are `active_minutes` and `silent_minutes` of the
server's `config :kanban, Kanban.Agents`. This field, `signal`, `live_reporting`
and the live fields of `current_tasks` are newer too, so the contract requires
none of them either.

### agents

The agents the web page `/agents` is built from, worked out the same way
(`Kanban.Agents.Roster`) from the same tasks: every work and defect task on a
board the person can see. The page shows them as tiles, one for each task an
agent holds, and a strip of idle agents; this list has one entry for each agent.
The page also folds the idle agents that are no longer current into one line.
This list keeps them, in the order below, and says when each idle agent stops
being current (`idle_until`), so the app does the folding. An agent is every name that created or completed
one of those tasks, kept apart by the person who runs it, so an agent that
works on two boards is one agent.

Agents come in the order of the [tiles](../live-agent-view.md#the-tiles-and-cards)
on `/agents`, so what needs a person is first
(`Kanban.Agents.Wall.order_agents/1`):

1. An agent that waits for its user, the longest waiting first.
2. An agent whose latest hook failed on a task it holds, the longest in its
   step first.
3. An agent with a stalled task, **Silent** or **Stuck** on `/agents`, the
   longest in its step first.
4. An agent with a task waiting for review, the longest waiting first.
5. An agent working on a task in Doing, the longest in its step first.
6. An agent with a live session between tasks, the newest signal first.
7. An agent whose task in Review waits for no decision, such as one a reviewer
   sent back and the agent has not moved to Doing yet, the longest in Review
   first.
8. An idle agent, the newest activity first.

An agent in more than one of these takes the first. A step counts from its
start, or from the claim when no step is known, and a task in Review from when
it went there. Equal agents come by name, then by owner, so the order is the
same on every read until something changes. `signal`, `failed_hook` and `waiting`
say why an agent is where it is; an older app gets that as
[text](#the-text-for-older-apps).

A subagent's work is rolled up under its parent agent, on `/agents` and here
alike (`Kanban.Agents.list_rolled_up_agents_from/2`). A subagent is named
after its parent with its own name in one trailing parenthesised part, such
as `Claude Opus 5.5 (stride:task-runner)`, whose parent is `Claude Opus 5.5`
(`Kanban.Agents.Rollup.split/1`). A name that does not split this way, such
as `Bot ()` or `Claude (Opus) 5.5`, is an agent of its own.

- A subagent has no entry of its own. Its tasks count under its parent, run
  by the same person, so a task its parent created and it claimed counts
  once, and a parent and its subagent count as one working agent.
- The parent gets an entry even when only its subagent did any work.
- The parent's status, `stuck`, `current_task`, `current_tasks` and counts
  read its own tasks and its subagents' together.

Dormant agents (no activity for 14 days) are left out
(`Kanban.Agents.displayed_roster/1`). Their tasks still count everywhere
else: a goal a dormant agent still holds a task under in Doing or Review is
still in `goals`.

- `owner` is the person who runs the agent, by `id` and `name` only, or
  `null` when none is known. It never carries an email address.
- `status` is `working` when the agent has a task in Doing, `waiting` when it
  has one in Review and none in Doing, and `idle` otherwise. An agent with a
  live session between tasks (a signal within the Silent threshold and no
  claim) keeps its status but counts toward the working count, once for each
  such session (the count also adds one for each task an agent holds in Doing), and an agent with only such a session is listed as `idle`, or `working` for [an older app](#agents-with-no-task-in-doing).
- `stuck` is `true` when one of its Doing tasks has stalled: 30 minutes with
  no heartbeat when the agent's current claim has sent one, or 60 minutes with
  no activity when it has not (an agent on an older plugin). The claim itself
  is not a heartbeat, and neither is a heartbeat in the same second as the
  claim. A task returned to Doing from Review counts its silence from the
  return, and a task in Review never makes an agent stuck. Nor does a task
  whose agent [waits for its user](post_tasks_id_activity.md#waiting-for-the-user),
  until its claim runs out: the web `/agents` page shows such an agent as
  **Waiting for you**. Its `status` here is `working` and its `signal`
  `waiting_for_you`, and the wait does not make it `stuck`, though another stalled
  task it holds still does. The web `/agents` page calls a stalled task
  **Silent** for an agent that reports live, and **Stuck** only for one that
  does not (see [the signal light](../live-agent-view.md#the-signal-light)).
  Version 1.0 of the iPhone and Android apps shows Stuck for both, but for a
  Silent agent the [text for older apps](#the-text-for-older-apps) says so. The
  30 and 60 minutes are defaults: `silent_minutes` and `stuck_minutes` under
  `config :kanban, Kanban.Agents` set them, so a Stride server can run with
  other values.
  `dormant` is `true` when the agent has had no activity for 14 days.
  Dormant agents are left out of the list, as `/agents` leaves them out, so
  `dormant` is always `false` here. The field stays so older apps still
  decode the list.
- `signal` is the worst signal of its `current_tasks`: `waiting_for_you`, then
  `failed`, `silent`, `quiet` and `active`, the states of
  [the signal light](../live-agent-view.md#the-signal-light) on `/agents`. It is
  `null` when none of them has one: the agent is on an older plugin, or holds no
  task.
- `live_reporting` is `true` when the agent has a signal, a task that reports live
  or a live session between tasks. It is `false` for an agent on an older plugin
  and for an idle one, so an app says *No live reporting* only of an agent with a
  task in Doing.
- `idle_until` is the ISO 8601 UTC time an idle agent stops being current: its
  `last_active_at` plus `idle_hours`. An app folds an agent whose `idle_until`
  is before now, as `/agents` does (`Kanban.Agents.fold_idle/2`, which compares
  whole seconds). It is `null` for an agent that is always shown, because it
  holds a task or has a session between tasks, and `1970-01-01T00:00:00Z` for
  an idle agent whose last activity is not known, so that one is folded. It is
  a time and not a yes or no, so it stays right in a roster the app saved, and
  the [`me:agents` channel](me_channels.md) sends nothing when it passes.
- `current_task` is its task in Doing, or `null`. An older app gets a
  [text about the agent](#the-text-for-older-apps) in its `title`, and for some
  agents with no task in Doing a
  [text in place of `null`](#agents-with-no-task-in-doing).
- `current_tasks` lists every task the agent holds in Doing or Review, Doing
  first and newest activity first within each, or `[]` when it is idle. Each
  item carries only `id` and `board_id`, which an app opens the task with
  ([`GET /api/me/tasks/:id`](me_tasks.md)), `identifier`, `title`, `column`
  (`doing` or `review`), `claimed_at`, the ISO 8601 UTC time of the claim, or
  `null` for a task its creator holds without a claim, and its live fields. The
  two ids are newer than the rest, so the contract requires neither. The live
  fields are:
  - `via` is the subagent that claimed the task, or `null` when the agent claimed
    it itself.
  - `step` is the [workflow step](post_tasks_id_activity.md) the claim is in, such
    as `implementation` or `after_doing`, and `step_started_at` when it started.
    An app shows the name of a step it does not know as it was sent. A task in Review keeps its
    step, as a rule `review_gate`. Both are `null` when no step is known or none
    runs, and in Review for an agent that does not report live.
  - `signal` is the task's own, with the values above. A task in Review is never
    `silent`. `last_signal_at` is the time it was judged from, for an app to age it
    by `signal_minutes`. Both are `null` for a claim that has sent no heartbeat,
    except that a wait gives a signal before the first one.
  - `failed_hook` is the name of the task's latest hook when it failed or timed
    out, such as `after_doing`, and `null` once a hook runs again or the task goes
    back from Review to Doing. The command that failed and its output are never sent. It can be set while `signal` is
    `null`, as an older plugin sends its hooks' results too.
  - `waiting` is `null`, or says that the task's agent
    [waits for its user](post_tasks_id_activity.md#waiting-for-the-user): its
    `kind`, `permission` or `question`, and its `started_at`. Every member of the
    board gets the same two, and never what was asked.

  `current_task` stays for apps that read one task.
- `between_tasks` lists the agent's live sessions between tasks, newest
  signal first, or `[]` when it has none. Each item carries only `activity`,
  the activity the agent last reported (`after_review` or `after_goal`) or
  `null` when it sent none, and
  `last_signal_at`, the ISO 8601 UTC time of its last signal. It never
  carries the session key, a token or a board. Such a session leaves
  `status` unchanged, but for [an older app](#agents-with-no-task-in-doing), and counts toward the working count (the
  `agents_working` of [`GET /api/me/decisions`](me_decisions.md)), once for
  each session.
- `today` and `last_7d` count the tasks it completed today and in the last 7
  days, in the device's time zone (as registered with
  [the device](me_devices.md)), else UTC.
- `via` lists the subagent names whose work the entry counts, sorted, such
  as `["stride:task-runner"]` on the entry for `Claude Opus 5.5`, or `[]`
  when there are none.

By rule, `status`, `stuck`, `current_task` and `current_tasks` read only the
agent's tasks that are not archived. An archived task is no current work, even when it was archived
while still in Doing or Review: it never makes an agent `working`, `waiting`
or `stuck`, and it is never the `current_task` or in `current_tasks`. It is still work the agent
did, so `today`, `last_7d` and `last_active_at` count it, and so does
`dormant`. An agent whose only tasks are archived stays in the list as
`idle`.

#### The text for older apps

App 1.0 shows `current_task` as its identifier and title, and nothing else of
what the agent does. So for a device whose `app_version` is below 1.1.0, the
`title` of `current_task` is a display text with the agent's state in front of
the task's title:

| `title` | When |
|---|---|
| `Needs your permission · Add the member table` | The agent [waits for its user](post_tasks_id_activity.md#waiting-for-the-user) to allow something |
| `Has a question for you · Add the member table` | It waits for an answer |
| `after_doing failed · Add the member table` | The latest hook failed. The command is never sent |
| `Silent · Add the member table` | It reports live and has sent no signal for 30 minutes |
| `Implementing · Add the member table` | None of these: the step it is in, by the name `/agents` gives it |

The first two rows are for the user's own agents. Only its own user can answer
an agent, so another person's agent reads `Needs permission · …` or
`Asked a question · …` instead, as on `/agents`.

The first row that applies is the one used. An agent with several tasks in
Doing shows the one that comes first on `/agents`, with its own `identifier`,
and the text ends with ` · +2 more` for the others. An agent that does not
report live keeps the plain title. The text is in the device's language, on one
line, and holds no time (`KanbanWeb.API.Me.AgentRowText`).

##### Agents with no task in Doing

The same app shows next to nothing for an agent whose `current_task` is
`null`, so for those versions it is the first of these:

| `identifier` | `title` | When |
|---|---|---|
| `W2711` | `Waiting for review · Add the member table` | It has a task waiting for review: the one that has waited longest |
| `W2711` | `Changes requested · Add the member table` | None waits, and a reviewer asked for changes on a task still in Review |
| `W2711` | `Add the member table` | Its task in Review waits for nothing, such as an approved one that has not moved yet |
| `Between tasks` | `Running after_review` | It has a live session between tasks: what the newest one runs, or `Working` when it named no activity |
| `Finished today` | `3` | It is idle and its `today` is not 0 |

` · +1 more` at the end counts its other tasks in the same state. With none of
these, `current_task` stays `null`. The app prints `identifier` and `title`
with ` · ` between them, so the last two put a phrase where the identifier is:
it names no task.

For those versions an agent between tasks also has the `status` `working`
instead of `idle`, so its row does not say Idle while the working count
includes it. The working count itself is the same for every version.

##### Which apps get it

It is a text for old versions and not a new meaning of the field: show it as it
is and never parse it. From 1.1.0 on, `title` is the plain title, and
`current_tasks` has the plain titles for every version. The version is the one
in the [device record](me_devices.md), not the one in the `X-Stride-App`
header, so an app that was updated gets the text until it sends its new
`app_version` with `PUT /api/me/devices/current`. A device with no version, or
one that is not `MAJOR.MINOR.PATCH` with an optional build number, gets the
plain title. The [`me:agents` channel](me_channels.md) pushes the same text.

A deployment changes the 1.1.0 for a platform with
`STRIDE_IOS_LIVE_AGENTS_VERSION` or `STRIDE_ANDROID_LIVE_AGENTS_VERSION`, then
restarts (`config :kanban, :mobile_live_agents_versions`).

### goals

The goals that need attention now, each once, newest first:

- the open goals that have an agent on them: the goal of each roster task
  in Doing or Review that is not archived, when the goal is neither completed
  nor archived. An archived task left in Doing or Review does not keep its
  goal on the list;
- the goals whose after-goal step failed, with or without an agent on them:
  the ones the web page `/agents` shows under **Needs you**. The step runs when
  the goal's last task is done, so usually no agent is left on the goal. The
  goal stays on the list, with `hook_failed` `true`, until a later attempt
  succeeds or a person marks the goal as finished.

The full list of goals is [GET /api/me/goals](me_goals.md).

`counts` are the goal's own tasks. The goal itself is never one of them: the
web's goal tree counts it as one of its own tasks (`total` is 1 plus its
tasks), and this route does not.

- `total` and `completed` count the goal's tasks as the `/agents` goal rows
  count them: a live task counts, an archived task that was completed counts
  as done work, and an archived task that was not completed counts in
  neither.
- `doing`, `review` and `blocked` count the goal's live tasks in the Doing and
  Review columns, and with the blocked status. `review` is what waits on the
  person, and `doing` what is in progress.
- `hook_failed` is `true` when the goal is waiting on `after_goal` and its
  last attempt's exit code is not `0`. The attempt itself is read with
  `GET /api/me/goals/:id/after_goal`.

### Check order

1. the person's plan (`403 plan_required`).

## GET /api/me/goals/:id/after_goal

`200 OK` with the goal's last `after_goal` attempt, the latest one an agent
reported:

```json
{
  "data": {
    "goal_id": 4790,
    "identifier": "G88",
    "status": "pending",
    "exit_code": 1,
    "duration_ms": 4000,
    "reported_at": "2026-11-20T09:14:02Z",
    "failed": true
  }
}
```

- `status` is `pending` while the goal waits on its `after_goal` hook,
  `succeeded` once the hook passed, and `null` before the goal's last task
  completed.
- `exit_code`, `duration_ms` and `reported_at` are the attempt's. All three
  are `null` for a goal no agent has reported an attempt for, and a value of
  the wrong type in a stored attempt is `null` rather than passed on.
- `failed` is `true` when `status` is `pending` and the exit code is not `0`,
  a missing one included, which is how Stride decides an attempt failed.

**The hook's output is never returned.** It can hold secrets or internal
paths, so the app shows it only where the web goal page shows it, with the
same redaction (decision 9). No web page shows it, so the response has no
`output` field.

Any member of the goal's board, read-only included, may read it, as on the
web.

### Check order

1. the person's plan (`403 plan_required`);
2. the goal: a goal that is not archived, on a board the person holds access
   to (`404`);
3. the board's plan (`403 plan_required`).

## Errors

- `401 {"error": "Missing or invalid Authorization header"}` when no
  `Authorization: Bearer` header is sent.
- `401 {"error": "Invalid access token"}` for an unknown, expired or revoked
  device token, for an agent API token, and for a device revoked while the
  request was in flight.
- `403` with the [`plan_required` body](me_reviews.md#plans).
- `404 {"error": "Not Found"}` for a goal on a board the person holds no
  access to, an archived goal, an id that names a work or defect task or no
  task at all, or an id that is not a positive integer.
