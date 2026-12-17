# Android Live Channel

This document is for contributors who work on the native Android app in
`mobile/android`. It describes `LiveChannel` in core:network: how the app keeps
Now and Agents live over one Phoenix socket, why each connect asks for a new
socket token, how it backs off, and how a revoked device signs out. The
channels themselves are in [me channels](api/me_channels.md), the design is
sections 7.7 and 13 of the
[Phase 1 design](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md), and the iOS app's
channel, which this one follows, is in [iOS Live Channel](ios-live-channel.md).

## One socket, two channels

`LiveChannel` opens one WebSocket to `/api/socket` and joins `me:inbox` and
`me:agents` on it. A screen listens with `updates(LiveTopic.INBOX)` or
`updates(LiveTopic.AGENTS)`, a `Flow<LiveUpdate>`:

- A channel is joined only while someone listens to it, and the socket is open
  only while someone listens to either. Two listeners of one channel share one
  join, and the last to stop leaves it.
- Each channel pushes its whole state on join and after each change, the same
  body as `GET /api/me/decisions` or `GET /api/me/agents`. Each push replaces
  the last; none is merged into another, and the same state again is not
  delivered again.
- A new listener gets the newest state at once.
- A push is data from the server: one that does not decode with the API
  client's own JSON is dropped.

`state` is a `StateFlow<LiveState>`: `IDLE`, `CONNECTING`, `LIVE`, `WAITING`,
`SIGNED_OUT` or `UNAVAILABLE`.

Now is the first screen to listen, through core:data's `DecisionRepository`
([Android Now](android-now.md)), so `LiveUpdates`, `LiveUpdate`, `LiveTopic`
and `LiveState` are `public`. The app binds `LiveChannel` as the
`LiveUpdates` the repository takes, and the shell alone calls its
`LiveLifecycle`. The Agents screen listens to `me:agents` the same way,
through core:data's `AgentRepository` ([Android Agents](android-agents.md)).

`LiveChannel` runs on a daemon thread of its own, `stride-live`, which is also
the thread the socket library's callbacks hand their events to, so its state
has one owner.

## A new token for each connect

Each connect asks `POST /api/me/socket_token` through `StrideApi`, which
refreshes an expired access token once. The token is used once and lasts 60
seconds, so `LiveChannel` opens a new WebSocket for every connect, and it is
sent only as the socket's `token` parameter, never the access or refresh token.

`SocketTokenAnswer` reads the answer:

| Answer | Then |
|---|---|
| 201 | connect with the token |
| a refused refresh (`SessionException.SignedOut`) | the sign-in has ended: drop each channel's state and stop (`SIGNED_OUT`); the client has already cleared the tokens |
| 403 `plan_required`, or 426 | stop until a new listener or `resume()` (`UNAVAILABLE`) |
| anything else, or no network | pause, then ask again |

A 401 that reaches `LiveChannel` is in the last row, unlike iOS. On Android a
401 is refreshed by the client's authenticator first, and a refused refresh
arrives as `SessionException.SignedOut`; a 401 left after a good refresh is
asked again, and the next ask's refresh is refused if the device was revoked.

## Reconnecting

After a drop, a refused connect, a refused join or a channel the server closes,
`LiveChannel` closes the socket, pauses and connects again with a new token,
which rejoins every channel listened to. The pause grows with each failure in
a row, 1, 2, 5, 10 and then 30 seconds, and starts over once the server
accepts every channel listened to on that connection: one channel joining while
another is refused still counts as a failure. Asking for a new token is also
how a refused join finds out why: an ended sign-in or a lapsed plan shows in
the token answer.

## The socket library

`PhoenixSocket` is the one file that names
[JavaPhoenixClient](https://github.com/dsrees/JavaPhoenixClient), pinned
exactly in `gradle/libs.versions.toml`. The library reconnects and rejoins by
itself, and its `Socket` owns a thread pool it never shuts down, so
`PhoenixSocket` keeps one `Socket` for the process and turns both off:

- It disconnects as soon as the library reports a close, and sets the
  library's reconnect and rejoin delays to never, so nothing reconnects with a
  used token.
- It reads the token from a parameter closure at each connect, so the same
  `Socket` sends each connect's own token.
- It removes every channel when a connection ends, so the next connection
  rejoins none of them by itself.
- It ignores what a socket it has left behind still reports, a late open
  included, and what a channel it has left still reports.
- It sends no join after a connection ends, so a join meant for the old
  connection never reaches the next one.

Its WebSocket client is its own `OkHttpClient`, with no bearer, no
authenticator, no logging and no redirects, so it never refreshes or sends a
token of the API client's. The library brings OkHttp 4 and Gson, and the
catalog's OkHttp 5 wins. `PhoenixSocketTest` runs the library against a
MockWebServer WebSocket that answers as Phoenix does, and `LiveChannelTest`
runs `LiveChannel` against a fake `LiveConnector`.

## The app's lifecycle

The shell's `ShellViewModel` drives `LiveChannel` through `LiveLifecycle`:

- `resume()` when the shell starts showing in front, and when the app comes
  back to the front with the shell showing. It connects again at once with a
  new token, with no pause, so each channel sends its full state. It does
  nothing while nobody listens.
- `stop()` when the app leaves the front, and when another screen than Sign in
  replaces the shell (Update required, the blank root). It closes the socket,
  keeps each channel's last state for the return, and connects nothing until
  `resume()`.
- `forget()` when the root shows Sign in. It closes the socket and drops each
  channel's last state, so whoever signs in next never gets the last person's
  decisions or agents.

`AppGraphTest` checks that the `LiveLifecycle` the graph gives is its one
`LiveChannel`, and `ShellViewModelTest` checks each call
above.

`LiveChannel` is no `SessionCleanup`: the API client it asks for tokens holds
that set, so it would depend on itself. A refused refresh reaches it as a
refused socket token, which drops the state, and the root's move to Sign in
calls `forget()`.

## Revoking a device

When a device is revoked, the server closes its socket with a plain close and
sends no message, so a revoke looks like any other drop. The next connect asks
for a token, the API answers 401, the refresh is refused, and the client clears
the tokens and runs every sign-out cleanup. `LiveChannel` reports `SIGNED_OUT`,
drops each channel's state and stops, and the app root shows Sign in.

## Tests

- `LiveChannelTest` (core:network): joins once the socket opens and delivery,
  one socket and one join shared, a channel kept while one listener stays and
  its state dropped when the last leaves, the newest state for a new listener,
  dropped pushes, the reconnect with a new token, the back-off and when it
  starts over (a channel listened to again joining first, and a resume),
  sign-out, unavailable, `stop`, `resume` and `forget`, and the state's order,
  against a fake `LiveConnector` on virtual time.
- `LiveChannelCreateTest` (core:network): the channel `LiveChannel.create`
  builds, against a MockWebServer: the socket's path and token from a server
  origin with a trailing slash, no `Authorization` header on the upgrade, no
  redirect followed, and its thread a daemon.
- `PhoenixSocketTest` (core:network): JavaPhoenixClient against a MockWebServer
  WebSocket that answers as Phoenix does: the URL and token, a refused or
  closed socket, no reconnect or rejoin of the library's own, joins, refused
  and timed-out joins, pushes and closed channels, no join sent after a
  connection ends, and an old connection's close or late open leaving the new
  one alone.
- `SocketTokenAnswerFailureTest` (core:network): each failure of the token
  request, one row each, as its answer.
- `SocketTokenAnswerTest` (core:network): a token's answer, a token that
  prints redacted, and a cancellation passed through.
- `SocketTokenAnswerApiTest` (core:network): each answer the contract names
  for the token request, through the real API client: a token, an empty 201, a
  403 for the plan, a 426, a refused refresh, a 401 after a good refresh, a
  400, a 406 and a 429.
- `LiveUpdateTest` (core:network): each channel's push decodes to the
  fixture's own decisions, agents and goal, and a push of the wrong shape or
  with a date with no offset is dropped.
- `android_project_test.exs` (ExUnit): only `PhoenixSocket` names
  JavaPhoenixClient, and only core:network takes it, as `implementation` and
  in no `api` configuration.
