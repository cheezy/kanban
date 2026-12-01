# Stride iOS data: live updates

The live channel, its one-use socket token, sign-out and the fetch-versus-live race.

## Live updates

- The socket token from `POST /api/me/socket_token` works for one connect and
  60 seconds, so `LiveChannel` builds a new SwiftPhoenixClient `Socket` for each
  connect and lets the library reconnect nothing: its own reconnect resends the
  used token and is refused with a bare 403 (W2792).
- A revoke closes the socket with a plain 1000 and no message, so a client
  cannot tell it from a drop; it shows only when the next token request fails
  as `signedOut` (W2792).
- Test an actor that runs its own loop through injected closures (token, connect,
  pause, sign-out) and a fake connection the test sends events on, then wait
  with `eventually` from `FakeLiveServer.swift`, which polls every 10 ms, rather
  than sleeping a fixed time (W2792).
- SwiftPhoenixClient's `Message.payload` for a `phx_reply` is already the
  reply's `response`, so a join refusal's reason is `payload["reason"]`, not
  `payload["response"]["reason"]`. Test the socket code through the `Socket`
  initialiser's `transport:` closure with a fake `PhoenixTransport` that answers
  through its delegate with JSON arrays, not by mocking the library (W2792).
- An actor that keeps the last state it was sent (here `LiveChannel.latest`)
  must drop it on a sign-out, or the next person's first listener gets the last
  person's data; the review flagged it as a security finding (W2792).
- `listMyDecisions`'s items carry `summary` as an object; to make a second,
  different state from the fixture change `since` with `FixtureChange.firstItem`
  (W2792).
- A screen that both fetches and follows a channel needs a version counter: a
  fetch that set out before a live list arrived must not replace it, and a
  session counter drops anything that set out before a sign-out (`NowModel`,
  W2793).
