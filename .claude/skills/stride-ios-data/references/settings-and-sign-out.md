# Stride iOS data: settings and sign-out

Notification settings saves, quiet hours and the device sign-out order.

## Settings and sign-out

- `SettingsModel` sends one `PUT /api/me/notification_settings` at a time,
  each built against the server's last answer, and shows that answer with
  the changes still on their way applied (`SettingsChange.applied(to:)`), so two
  quick taps never undo each other and a refused change goes back alone. A
  mode change sends the mode with all eight of its preset's switches, since
  the server changes no switch when the mode is the one it holds (W2814).
- Quiet hours are clock times in the zone the server holds, so a picker reads
  and writes them in that zone (`.environment(\.timeZone, zone)` on the
  `DatePicker`, `ClockTime(date:in:)`), never the phone's. The server's 422
  for a start equal to its end is on `quiet_end`, and a zone's on
  `time_zone` (W2814).
- `DeviceSignOut` runs `unregister()`, the revoke, `Cache.wipe()` and
  `AuthStore.clear()` in that order and runs the local steps whatever the
  server calls do; offline it skips the server calls, which would only wait
  for a timeout. Only a refused Keychain clear keeps the person signed in, so
  the sheet lets them try again. Test that path with a store whose `clear()`
  throws (`StrideTests/Support/RefusingSignInStore.swift`): the stub's
  `MemorySignInStore` refusal applies to saves, not to clears (W2814).
- Clearing the push token on the server is not enough for a sign-out: the
  clear and the revoke can both fail, and offline neither is sent, so the
  server keeps the token and the service extension would still show its
  pushes. `DeviceSignOut` has iOS drop the token through
  `PushAuthorizing.unregisterForRemoteNotifications()` whatever the server
  answered; the next sign-in's `registerForRemoteNotifications()` gets a
  token again, which `PushRegistration` sends because `forget()` dropped its
  digest. Test each server answer (taken, the revoke refused, both refused)
  and offline, and the next sign-in at the router
  (`NotifyPromptModelTests.signOutThenSignIn`, W2814's review).
