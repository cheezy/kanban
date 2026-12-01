# Stride iOS data: push registration

Push token registration, notification settings times, the service extension and route checks for a tapped push.

## Push registration

- `PushRegistration` (StrideKit, an actor) keeps a SHA256 digest of
  "environment:hex" in `PushTokenMemory`, never the token, and records it
  only after a 200 whose session still matches, so `forget()` on a sign-out
  drops an answer on its way. `follow(non-shell)` calls `forget()` on every
  sign-out, and Settings' Sign out of this device calls `unregister()`
  before it revokes the device, while the device's token still works
  (W2811, W2814).
- The notification settings PUT refuses quiet hours while the server holds
  no `time_zone` (422), so the prompt sends the device's zone only when the
  GET answered none; the device's locale and zone otherwise travel with the
  sign-in (W2811).
- Format a server's "HH:MM" as a clock time in the zone itself: build the
  date with a gregorian calendar in that zone on a day with no clock change
  and format it with `Date.FormatStyle(date: .omitted, time: .shortened,
  locale:, calendar:, timeZone:)`. A break that formats in UTC shows 16:30
  for 22:00 in Kolkata. The short style drops the hour's leading zero in
  en_GB and German ("7:00"), so expect that, not the artboard's "07:00"
  (W2811).
- An actor's in-flight marker cleared in a `defer` must check the epoch
  too: after a `forget()`, a send from before it otherwise clears the marker
  of the next sign-in's send of the same token, and a third callback sends it
  again (`oldAnswerKeepsNewSend`, found in W2811's skill review).
- Keep a store an actor reads and writes between its guards synchronous
  (`PushTokenMemory` has no `async`): each `await` on it is a suspension a
  sign-out can slip into, between the epoch check and the record. And a
  clear such as `unregister()` must bump the epoch, then wait for every send
  still on its way before sending its own, or an older send lands after the
  clear and puts the token back (`unregisterAfterSend`, W2811's review).
- The app signs out on a refused refresh and cannot clear its push token
  then, since its tokens no longer work, so the server clears it as it
  refuses (`Kanban.Devices.RefreshTokens`, expiry, a disabled account and
  overdue two-factor); the device is not revoked and its refresh token is not
  used up (W2811's review).
- A save that must not overwrite a server value with a device default (the
  push settings' `time_zone`) reads the settings again when no read has
  answered, and saves nothing when that read fails too, rather than guessing
  that the server holds none (`readAgainBeforeSave`, W2811's review).
- The server sets no `aps.category`, so the notification service extension
  gives each push its category from the `kind` beside `aps`; the only count is
  `aps.badge`, and a silent push has no `mutable-content`, so the extension
  never runs for one (W2812).
- `mix ios.lessons` scans `Stride/`, StrideKit's sources and the three test
  folders (`StrideTests`, `StrideKit/Tests`, `StrideUITests`), not `StrideNotificationService/` or `StrideWidgets/`, so keep an
  extension's logic in StrideKit (`NotificationPayload.deliver`, and
  `PendingDelivery` for the handler-once and time-limit path), where the
  lessons and the unit tests reach it, and the extension a thin caller
  (W2812).
- A JSON `true` bridges to an `NSNumber` that `as? Int` reads as 1; refuse a
  Boolean with `CFGetTypeID(n) != CFBooleanGetTypeID()` before taking a count
  from a push (`NotificationPayload`, W2812).

- A tapped push, a widget tap and a link become a `Route` and open only after
  `RouteResolver` asks the server whether they still apply. Ask with the
  endpoint whose 404 means "not for this person" (`getMyReview` for a pending
  review, `getMyTarget` for an owned target): a review push whose review was
  decided opens the read-only task with `alreadyDecided`, while a link to it
  opens the task as any task link does, and a check that cannot reach the
  server opens the screen unchecked. `AppRouter.open(_:)` compares the session
  after the check's `await`, so a check that outlives a sign-out opens nothing;
  `RouteOpeningTests.routeAfterSignOut` holds the check with a semaphore in
  `isOffline` (W2813).
