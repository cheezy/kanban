# The me:inbox and me:agents channels

The Stride mobile app's two live channels
([design](../plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md), §7.7), joined on
the socket at `/api/socket`. `me:inbox` keeps the Now screen's decisions up
to date and `me:agents` keeps the Agents tab's roster and goal progress up to
date, so the app does not poll.

This is not an agent surface. Agents keep using the routes in the
[API reference](README.md) with their API token.

## Joining

First connect the socket with a single-use socket token, as
[POST /api/me/socket_token](me_socket_token.md#connecting) describes. Then
join `me:inbox`, `me:agents` or both. Join parameters are ignored: each
channel is always the connected person's own.

A join is checked again, even though the connect was accepted:

- the device must still be signed in and its user still enabled. A device
  revoked after the connect cannot join, and revoking it later closes the
  socket and every channel on it
  ([revoking](me_socket_token.md#revoking-the-device-closes-the-socket));
- while paid plans are enforced, the person's plan must include the Stride
  app (the `mobile_app` feature).

A refused join gets an error reply with one `reason`:

| `reason` | Why |
|---|---|
| `"unauthorized"` | The device was revoked, or its user disabled, after the connect. |
| `"plan_required"` | Paid plans are enforced and the person's plan does not include the Stride app. |

A plan refusal emits `[:kanban, :plan, :feature_refused]` with
`feature: :mobile_app` and `surface: :channel`
([telemetry](../telemetry.md)).

Every rebuild repeats these checks on a freshly read device, user and
Organization membership. When one fails — the device was revoked, the user
disabled, or the plan no longer includes the app — the channel closes with no
reason and pushes nothing more. Rejoining then gets the `unauthorized` or
`plan_required` reply that says why.

## Events

Each channel pushes one event, always with the full state:

| Channel | Event | Payload |
|---|---|---|
| `me:inbox` | `decisions` | The same body as [GET /api/me/decisions](me_decisions.md#get-apimedecisions) for this device: `{"data": {"items": [...], "summary": {...}}}` |
| `me:agents` | `agents` | The same body as [GET /api/me/agents](me_agents.md#get-apimeagents), taken in the device's time zone: `{"data": {"agents": [...], "goals": [...], "idle_hours": 24, "signal_minutes": {...}}}` |

The keys are the REST keys, with the same contract: fields are added, never
removed or renamed.

- **On join** the channel pushes its event straight away, so an app that
  reconnects gets the full state and never merges events it missed.
- **After a change** the channel rebuilds the whole state and pushes it only
  when it differs from the last one it pushed. It never pushes a partial
  diff, and an unchanged rebuild pushes nothing.
- **At most once a second.** The first change schedules a rebuild one
  second later; every change until then is covered by that one rebuild. A
  burst of a hundred task changes costs one rebuild and at most one push.
- **Steps wait up to five seconds.** On `me:agents`, a step or a hook outcome
  an agent reports schedules the rebuild five seconds later, and every step
  until then shares it, so agents that report often do not cause a push each
  time. A heartbeat that asks for a rebuild
  ([below](#what-triggers-a-rebuild)) waits the same five seconds, so ten agents
  heard again in the same second make one push. A failed step or hook and the
  start or end of a wait for the user do not wait: they bring the rebuild forward
  to one second later. So does any other change.

## What triggers a rebuild

`me:inbox` listens to the person's notification topic and to the task topic
of every board it covers. Any message on them asks for a rebuild: a task
created, moved, claimed, completed or reviewed (approved, or sent back with
a request for changes, which leaves the task where it is), a membership
change, a new notification or a notification marked read.

`me:agents` listens to the agents feed of every board it covers (a task
created, claimed, completed or reviewed, a claimed task archived,
unarchived, deleted or moved to another column by a person, or given a
new assignee, review setting, status or goal, a goal given a new status, a
goal's after-goal step that passed or failed, an agent's owner given a new name, a step an agent
reports, a hook outcome sent with a claim or a completion, a start, change or
end of an agent's wait for its user, a heartbeat that is the first signal of a
claim or that ends a Quiet or a Silent, and a session
between tasks that starts, ends on a claim or is swept), to every change of a goal
whose after-goal step was tried, such as a person marking it as finished, to every
change of a task of a goal it lists, whoever made it, to each of
those boards' membership changes, and to `board_access_changed` notifications. The
membership change is what drops a board the person lost when no
notification is sent, for example when an Organization admin is removed
from the Organization, a person is deprovisioned or the board's owner
deletes the board; when the plan no
longer includes the app after that change, the rebuild closes the channel
instead. Other messages on the board's task topic, and other
notifications, are ignored.

A heartbeat ends a Quiet or a Silent when the task's last signal before it is more
than `signal_minutes.quiet` minutes old (2 by default); one exactly that old counts
as Active. A heartbeat during an agent's wait for its user ends neither, as the light
stays `waiting_for_you`.

Any other heartbeat asks for no rebuild, so `last_active_at`, `last_signal_at` and
`signal` can be older than the agent's last heartbeat until the next push. Nor is
anything pushed when a signal turns Quiet: the app ages it itself, from
`last_signal_at` and
[`signal_minutes`](me_agents.md#get-apimeagents). The app counts from the last signal
it was sent, and the server from the last one it received, so an agent whose
heartbeats come closer together than the limit sends no push, and an app can draw it
Quiet until the next one. `GET /api/me/agents` has the newest time.

The channel checks for three of the changes that come with time alone: a task in
Doing that goes silent or `stuck`, or whose claim ends while its agent waits for
its user; a session between tasks that has gone silent; and midnight in the
device's time zone when an agent had finished a task that day, so that `today`
starts again. Each is pushed within about two seconds of its time, with no event
from the agent. Others, such as `last_7d` when nobody finished a task that day,
come with the next push.

Both channels also listen to the person's own board-access topic. A board
the person gains is the one board whose topics the channel is not
subscribed to yet, so the gains that send no `board_access_changed`
notification also send a signal there: a board created by the person, or
created in or moved into an Organization workspace where the person is an
Organization admin or a member of the board, and the person being made an
Organization admin. The signal names board ids only. When it names a
board the channel does not cover yet it asks for a rebuild; when it names
only boards the channel already covers it is ignored, since those boards'
own topics already reach the channel. Joining an Organization as an
ordinary member grants no board access, so it sends nothing. A workspace
import sends nothing either: it runs as a separate command outside the web
servers, so the boards it creates reach an open channel on its next
rebuild, or when the app joins again.

## Which boards are covered

Both channels cover every board the person can access, in every workspace,
including the boards an Organization admin reaches without a membership,
and only the boards the plan unlocks: the boards the REST bodies read. A
board the person cannot see is never subscribed to.

Every rebuild re-reads those boards first, then subscribes to the boards the
person gained and drops the boards they lost. So being added to a board, being
removed from one, or the board being deleted, is picked up by the rebuild the change itself triggers (a
`board_access_changed` notification, the board's membership change, or the
board-access signal), and
the removed board's changes stop reaching the channel. Every push is built
for the person from their current access, never forwarded from a broadcast,
so a subscription that is briefly stale can cause an extra rebuild but never
shows a board the person lost.

## Telemetry

Every `me:inbox` rebuild builds the decisions with source `channel`, so it
emits `[:kanban, :decisions, :built]` with `source: :channel`, as the REST
route emits it with `source: :api` ([decisions telemetry](me_decisions.md#telemetry)).
