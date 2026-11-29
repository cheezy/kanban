# iOS Push Registration

This document is for contributors who work on the native iOS and iPadOS app in
`mobile/ios`. It describes the Turn on notifications prompt the app shows once
after the first sign-in, how the app asks iOS for permission and the device's
push token, and how `PushRegistration` in StrideKit sends that token to the
server. The server's side is in [The device routes](api/me_devices.md) and
[Notification settings](api/me_notification_settings.md); the prompt is
section 6.2 of the [Phase 1 design](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md)
(`IosNotify.dc.html` in the design artifact).

## The prompt

The first time the shell shows after a sign-in, `AppRouter` opens the
`notify` sheet, `NotifyPromptView` over `NotifyPromptModel`. It shows three
example notifications, written with the texts the server's pushes use (a task
ready for review that holds up three tasks, an expired claim and a failed
after-goal hook), what Stride sends, the two presets and quiet hours, with
**Turn on notifications** and **Not now** below. The buttons are pinned under
the scrolled content, and at the accessibility text sizes they follow the
choices instead, so a pinned bar never covers half the screen. The sheet
closes only through its buttons.

- **Decisions only is chosen.** The presets are the server's two modes,
  `decisions` ("Only when it blocks something") first and chosen, then
  `every`. When the server already holds `every`, the prompt shows that, and
  a choice the person makes before the server answers is kept.
- **Quiet hours.** The switch is on, as the server's defaults are, and its
  line reads the server's `quiet_start` and `quiet_end` as clock times in the
  zone, in the locale's own style ("22:00 to 7:00, India Standard Time", or
  "10:00 PM" in a 12-hour locale), followed by the zone's name. The zone is
  the one the server holds, or the device's while it holds none, so a zone
  with a half-hour offset shows the same 22:00, never a time shifted by it.
- **Turn on.** The model asks iOS for permission (alert, badge and sound) and,
  once it is given, asks iOS for the push token; then it saves the choices
  with `PUT /api/me/notification_settings`: the mode, whose preset sets the
  switches on the server, quiet hours, and the device's time zone only when
  the server holds none, since the server refuses quiet hours without one. A
  refused permission still saves the choices, for when the person allows
  notifications in iOS Settings later. A save that fails keeps the prompt
  with a notice, and Turn on tries again. Both buttons wait while a save is on
  its way.
- **Not now** saves nothing.
- **Once.** Either answer is kept in the app's defaults
  (`NotifyPromptState`, `notify.promptAnswered`) and survives a sign-out, so
  the prompt never shows again on that install. On every later start, when
  iOS says notifications are allowed, the router asks iOS for the token again,
  since iOS can hand out a new one; `PushRegistration` sends it only when it
  changed.
- **A sign-out.** An answer that set out before a sign-out closes nothing of
  the next session's prompt.

## Sending the token

iOS hands the token to `StrideAppDelegate`, which passes it to
`StrideApp.push`, the app's one `PushRegistration`:

- **Where.** It sends the token only to the device endpoint,
  `PUT /api/me/devices/current`, as `push_token` in lower-case hex with
  `push_environment` set to `sandbox` in a debug build and `production` in a
  release build. The device's locale and zone already go with the sign-in.
- **Only when it changed.** It keeps a digest of the environment and the
  token (`PushTokenMemory`, `push.registeredDigest` in the app's defaults),
  never the token itself, and sends nothing when the digest matches. A failed
  send records nothing, so the next start sends again, and the same token
  while its request is on its way is sent once.
- **A sign-out.** `AppRouter.follow(_:)` calls `forget()` on every sign-out,
  which clears the digest so the next sign-in sends the token again, and drops
  an answer that set out before it. When the server refuses a refresh,
  for an expired token, a disabled account or two-factor that is now
  required, the app signs out, and the server clears that device's push token
  as it refuses, so no push reaches a phone that is signed out; a revoked
  device gets no push either. `unregister()` clears the token on the server
  with an empty one, after any send still on its way has landed; the Settings
  screen's sign-out will call it before signing out, once that screen is
  built.
- **Secrets.** Never log, print or snapshot the token; the tests use made-up
  bytes.

## Seeing and testing it

A debug build that signs in through the stub (`-StrideStubSignIn allow`)
counts the prompt as answered, so other UI tests never meet it. Add
`-StrideStubNotify` followed by `grant`, `deny` or `fail` to show it once
signed in, with iOS's permission given, refused, or given with every save
answered 503 (`StubNotify`). The stub's settings hold no time zone, so the
prompt shows the device's, which a test sets with `TZ`.

`PushRegistrationTests` in StrideKit cover the body, the environments, a
changed token, the next start, a failed send, `forget`, `unregister` and the
races. `NotifyPromptModelTests` cover the preselected preset and quiet hours
in half-hour zones, German, a 12-hour locale, what Turn on asks and sends with
permission given and refused, a failed save, one save at a time, the prompt
showing once, the token asked for again on a later start, the sign-out and an
answer from before one. `NotifyUITests` audits the prompt in light and dark
and in German at the largest text, closes it through each answer, shows the
failed save and reads quiet hours in India's zone.
