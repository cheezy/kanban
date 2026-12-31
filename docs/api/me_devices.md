# The device routes: /api/me/devices

The routes the Stride mobile apps use to list, sign out and revoke a person's
devices, to keep the current device's push token, locale and time zone up to
date, and to prove that a device runs the real app ([design](../plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md), §7.10,
§9.5, §16).

| Method | Path | What it does |
|---|---|---|
| GET | `/api/me/devices` | Lists the person's signed-in devices |
| PUT | `/api/me/devices/current` | Updates the device making the request |
| DELETE | `/api/me/devices/current` | Signs the device making the request out |
| POST | `/api/me/devices/current/attestation_challenge` | Gives the device a one-time challenge for its check |
| POST | `/api/me/devices/current/attestation` | Checks what the device proves itself with: Apple's statement or Google's integrity token |
| DELETE | `/api/me/devices/:id` | Revokes one of the person's devices |

These are not agent endpoints. Agents keep using the routes in the
[API reference](README.md) with their API token.

## Authentication

A device access token, sent as `Authorization: Bearer <token>`, exactly as for
[GET /api/me](get_me.md#authentication). The app sends the same
[`X-Stride-App` header](get_me.md#the-version-header), and an outdated app is
answered `426` before its token is checked.

These routes are **never plan-gated** (design §10). A person on a plan that does
not include the app can still see and sign out their devices.

A person sees and revokes only their own devices. Another person's device
answers `404`, the same as an id that names no device.

A device revoked while one of its own requests is in flight, from another of
the person's devices or by refresh-token reuse, gets
`401 {"error": "Invalid access token"}` from every route here, exactly as its
token would on the next request. It sees no device list, changes nothing and
revokes nothing, itself included. The two routes of its [check](#check-a-device)
may still answer with a challenge or a refusal, which changes nothing either.

Every response here, success or error, is `cache-control: private, no-store`
([caching](README.md#caching-of-the-person-api)).

## GET /api/me/devices

`200 OK` with the person's devices that are signed in, newest first:

```json
{
  "data": [
    {
      "id": 42,
      "name": "Jane's iPhone",
      "platform": "ios",
      "device_class": "phone",
      "model": "iPhone16,1",
      "os_version": "18.1",
      "app_version": "1.0.0",
      "locale": "en_GB",
      "time_zone": "Europe/London",
      "push_environment": "production",
      "push_registered": true,
      "attestation_kind": "app_attest",
      "attestation_checked_at": "2026-11-01T08:00:05Z",
      "current": true,
      "last_seen_at": "2026-11-18T09:30:00Z",
      "signed_in_at": "2026-11-01T08:00:00Z"
    }
  ]
}
```

`current` is `true` for the device whose token made the request.
`push_registered` says whether the device has a push token. The token itself is
never returned, nor the device's approval key, the key of its check or any
token hash. `attestation_kind` and `attestation_checked_at` say which
[check](#check-a-device) the device passed and when, and both are `null` until
it passes one.

## PUT /api/me/devices/current

Updates the device whose token made the request. The body may carry any of
these keys. Any other key is ignored, and a key that is not sent is left as it
is:

| Key | Value |
|---|---|
| `push_token` | The APNs or FCM token. `""` or `null` clears it, so the device gets no pushes |
| `push_environment` | `"sandbox"` or `"production"` |
| `locale` | A BCP 47 language tag, or the platform form with underscores, such as `en_GB`. Pushes use the matching translated locale, else the tag's base language (`de-AT` is German), else English |
| `time_zone` | An IANA time zone name, such as `Europe/London`. `""`, a value of only spaces or `null` clears it, and the device's target status is then read in UTC until it sends a zone again; any other value that is not a known zone answers `422` |
| `app_version` | The app's version |

```json
{"push_token": "<APNs token>", "push_environment": "production", "time_zone": "Europe/London"}
```

`200 OK` returns the device in the shape `GET /api/me/devices` uses.

A `time_zone` sent here also becomes the person's
[push settings](me_notification_settings.md) zone when that zone is still
`null`; a zone already set there is never moved.

A push token belongs to one app install, so it is unique among devices. If
another of the person's own devices still holds the token, for example the
device the same phone was signed in as before, the token **moves**: it is
cleared from the other device and set on this one, and the
[goals the other device follows](me_goals.md#follow-a-goals-progress) end. Two
of the person's devices registering the same token at the same moment are
handled one after the other: both answer `200`, and the device that registered
last holds the token.

The install that registers a token last gets it, even when another person's
device holds it. APNs and FCM issue a token to one app install, so the install
registering it is the one that holds it now, and the other device is one that
install was signed in as before: a phone handed to someone else without
signing out, or reset and set up again. Otherwise the first person's pushes,
with their task titles, would keep reaching a phone they no longer hold. The
request answers `200`, the other device keeps its sign-in but its push token
is cleared, so it gets no more pushes, the
[goals it follows](me_goals.md#follow-a-goals-progress) end, and a `device_push_token_moved` event
is written to the other person's audit log with their device, never with who
took the token. That person can sign in on their own phone again to register
its token.

Errors:

- `422` when a field is invalid: an unknown `push_environment`, a time zone the
  tz database does not know exactly as sent, a malformed locale, a value that
  is too long, one carrying a character that cannot be stored, such as a NUL
  byte. The body is `{"errors": {"<field>": ["<message>"]}}`. It never
  echoes the value sent.
- `401 {"error": "Invalid access token"}` when the device was revoked while the
  request was in flight. That is the same response a revoked device's token
  gets, so the app handles both the same way.

## Check a device

A device can prove that the real Stride app is running on a real device: an
iPhone or iPad with Apple's
[App Attest](https://developer.apple.com/documentation/devicecheck/validating-apps-that-connect-to-your-server),
and an Android device with Google's
[Play Integrity](https://developer.android.com/google/play/integrity/classic).
The check is optional. A device that never sends one, or whose check is refused
or cannot be made, works as before: it signs in, and it approves up to Stride's
own limits. The result decides one thing. An Organization may
[let phones approve larger changes](../organization-security-policies.md#approval-limits)
than 10 files or 500 changed lines, and that counts only on a phone that passed
its check.

Both start with a challenge from
`POST /api/me/devices/current/attestation_challenge` and end with
`POST /api/me/devices/current/attestation`. The device's own platform, which it
gave when it signed in, decides which check it is.

On an iPhone or iPad:

1. The app makes a key with `generateKey`, which returns the key's id.
2. It calls `attestKey` with that id and a `clientDataHash`, the SHA-256 of the
   challenge's text in UTF-8, exactly as the server sent it. Hash the text, not
   the bytes the base64url stands for.
3. It sends the challenge, the key's id and Apple's statement.

On an Android device:

1. The app makes a classic request for an integrity token, with `setNonce` and
   the challenge's text, exactly as the server sent it. A standard request, with
   `setRequestHash`, is refused.
2. It sends the challenge and the token as Google Play returned it. The app
   cannot read the token: the server has Google decode it.

A device passes the check once per sign-in. Signing in again makes a new device,
which starts unchecked.

### POST /api/me/devices/current/attestation_challenge

Takes no body. `201 Created`:

```json
{
  "data": {
    "challenge": "EXAMPLE0challenge0value0for0documentation00",
    "expires_at": "2026-12-31T09:20:00Z"
  }
}
```

The challenge is 43 characters of unpadded base64url. It is valid for 5 minutes,
works once, and only for the device that asked for it. Stride keeps only its
SHA-256 hash.

An Android device on a server without
[Google's settings](../android-release.md#7-turn-on-play-integrity) gets no
challenge:

- `422 {"error": "attestation_not_enabled", "message": "This server cannot check this device."}`

The app then leaves the check out, asks Google Play for nothing and carries on.

### POST /api/me/devices/current/attestation

The body has the challenge and the strings of the device's own platform, all
required for it:

| Key | Platform | Value |
|---|---|---|
| `challenge` | Both | The challenge, as the server sent it |
| `key_id` | iPhone and iPad | The key's id, as `generateKey` returned it: 32 bytes in padded base64 |
| `attestation` | iPhone and iPad | The statement `attestKey` returned, in padded base64, at most 16 KiB before encoding |
| `integrity_token` | Android | The integrity token, as Google Play returned it |

`200 OK` returns the device in the shape `GET /api/me/devices` uses, with
`attestation_kind` `"app_attest"` or `"play_integrity"` and the time of the
check.

**Apple's statement.** The server follows
[Apple's steps](https://developer.apple.com/documentation/devicecheck/validating-apps-that-connect-to-your-server):
the certificate chain up to Apple's App Attest root, the challenge, the key's id,
the app id, a counter of 0 and the environment. The app id is the team and
bundle id of the
[app's own links](../universal-links.md#environment-variables), so a server
without them refuses every check. Production takes only statements made in
Apple's production environment, so a build signed for development is refused
there. Stride keeps the key's id, its public key and a counter, never the
statement.

**Google's integrity token.** The server sends the token to Google, which
answers with its verdict, and takes it only when all of this holds:

- Google Play knows this version of the app (`PLAY_RECOGNIZED`). An app that was
  changed, or was not installed from Google Play, is refused.
- The app that was checked, and the one that asked, has the package name of the
  [app's own links](../universal-links.md#environment-variables), and is signed
  with their certificates only.
- The device passes Google's check (`MEETS_DEVICE_INTEGRITY`). Its basic check
  alone is not enough, and neither is an emulator's.
- The nonce is this challenge.
- Google Play made the token at most 5 minutes ago, as long as a challenge
  lives. Exactly 5 minutes passes, and a time up to a minute ahead of the
  server's clock does too.
- It is not a test response set for a tester in the Play Console.

A verdict with a missing part is refused. Stride keeps that the device passed
and when, and never the token or Google's verdict.

Errors:

- `409 {"error": "already_attested", "message": "This device was already checked."}`
  when the device passed the check before. Nothing changes, and its first check
  stays. Of two sent at the same moment, one is kept and the other gets this
  answer.
- `422 {"error": "attestation_refused", "message": "This device could not be checked."}`
  when a value is missing or what was sent does not hold. The answer never says
  which step failed, and the message is in the device's language. What was
  checked has used its challenge up, so ask for a new one, and make a new key or
  ask for a new token, before trying again.
- `422 {"error": "attestation_not_enabled", "message": "This server cannot check this device."}`
  for an Android device on a server without
  [Google's settings](../android-release.md#7-turn-on-play-integrity). Nothing
  changes, and the challenge stays unused.
- `503 {"error": "attestation_unavailable", "message": "This device cannot be checked right now. Please try again later."}`
  for an Android device, when Google does not answer in time, answers with an
  error or refuses the server's account. The device stays as it was. The
  challenge is used up, so that one challenge never has two tokens decoded: try
  again later with a new challenge and a new token.
- `413` when the body is over 32 KiB (32,768 bytes). It is refused before it is
  read in full ([the body](README.md#400-for-a-malformed-query-string-or-body)).
- `429 {"error": "rate_limited", "message": "Too many requests. Try again later."}`
  with `retry-after`, past 10 requests a minute from one device to the two routes
  together, or past 20 integrity tokens a day from one person's Android devices.
  The second has used the challenge up too.
- `401 {"error": "Invalid access token"}` when the device was revoked while the
  request was in flight.

Each refusal writes one line to the server's log with its reason, such as
`App Attest refused: app_id` or `Play Integrity refused: device`, and never the
statement, the key, the token, Google's verdict or the challenge. A check Google
did not answer writes `Play Integrity unavailable:` and
[what failed](../android-release.md#7-turn-on-play-integrity).

## DELETE /api/me/devices/current

Signs the device making the request out. The device is revoked, its push token
and its [check](#check-a-device) are cleared, the
[goals it follows](me_goals.md#follow-a-goals-progress) end, and all of its
tokens expire, so every later call with them answers `401`. `204 No Content`.

A repeat sign-out answers `401 {"error": "Invalid access token"}`: the request
authenticates with the device's own access token, which stopped working when the
device was revoked, so it never reaches the sign-out and records nothing. Signing
out is the same as [POST /oauth/revoke](post_oauth_token.md) with the device's
refresh token.

## DELETE /api/me/devices/:id

Revokes one of the person's devices, this one or another, in the same way.
`204 No Content`.

A device that is already revoked answers `204` and changes nothing, so a retry
after a lost response is safe. Another person's device, a missing device, and an
id that is not a positive integer answer `404 {"error": "Not Found"}`.

## What a revocation records

However a device is revoked, once the revocation commits Stride:

- writes a `device_revoked` audit event with a `reason`:
  - `sign_out`: the app signed itself out, through
    `DELETE /api/me/devices/current` or `POST /oauth/revoke`;
  - `user`: the person revoked it through `DELETE /api/me/devices/:id`, or
    from the Devices section of `/users/settings`;
  - `org_admin`: an Organization admin revoked it, or all of a member's
    devices, from the Members section of the org console (`/org`);
  - `reuse_detected`: an old refresh token, or an authorization code that was
    already redeemed, was presented again (see
    [POST /oauth/token](post_oauth_token.md));
  - `password_changed`: the person reset their password or changed it on
    `/users/settings`. That signs out every device they hold, in the same
    transaction as the new password, so no old access or refresh token
    outlives it. The same transaction expires every authorization code the
    person has not yet redeemed, and a code is issued only while the
    password the person signed in with is still theirs, so no code issued
    before or during the change can sign a new device in after it;
  - `account_disabled`: a site admin disabled the account from
    `/admin/users`, or SCIM deprovisioning disabled an account the
    Organization manages. That signs out every device the person holds, in
    the same transaction as the disable, and expires their unredeemed
    authorization codes. The devices stay revoked, so enabling the account
    again does not bring any old access or refresh token back. An account
    disabled before Stride revoked devices on a disable may still hold
    some, so enabling it, by a site admin or by SCIM, revokes them with
    the same reason.
- emits `[:kanban, :device, :revoked]` with the platform and the reason
  ([telemetry](../telemetry.md#mobile-app-events)).
- broadcasts a `disconnect` on the PubSub topic `device:<id>`, so a socket the
  device opened is closed.
- broadcasts `{:device_revoked, device_id}` on the owner's PubSub topic
  `user_devices:<user id>`, so an open Devices section of `/users/settings`,
  and an org-admin's open list of that member's devices in `/org`, drop the
  device at once instead of on the next action.

A device that was already revoked records nothing again, and revoking it again
from either page says it was already signed out. Neither the audit event
nor the telemetry carries a token, and the telemetry never carries the device's
name.

## When the device lists show

- the Devices section of `/users/settings`, and its tab, shows for everyone;
  with no device it says so. Until the app shipped it was behind the
  `:mobile_app_preview` feature flag, which W2913 removed
  ([The mobile app preview](../feature-flags.md#the-mobile-app-preview)).
- a member's **Devices** button in the Members section of the org console
  shows only while that member has a device that is not revoked. Revoking
  their last one closes the list and removes the button. The console reads
  which members have one in a single query
  (`Kanban.Devices.users_with_active_devices/2`), limited to the org-admin's
  own Organization.

