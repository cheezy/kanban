# Android Settings

This document is for contributors who work on the native Android app in
`mobile/android`. It describes the Settings screen in `:feature:settings`: the
notification settings, quiet hours and their zone, what shows offline and
without the plan, and **Sign out of this device**. The server's side is in
[Notification settings](api/me_notification_settings.md) and
[The device routes](api/me_devices.md); the screen is sections 6.12 and 7.9 of
the [Phase 1 design](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md)
(the AndroidSettings board of the Stride Mobile 1.0 design artifact) and
behaves as [iOS Settings](ios-settings.md) does.

## Where it opens

The avatar on Now, or the rail's last row on a window of 600 dp and wider,
opens Settings as a screen pushed over the whole shell
([Android App Shell](android-app-shell.md)), with a back arrow and no Close
button. It stays a pushed screen on a tablet too, in a column of at most
640 dp, as the board's note says. `ShellViewModel` tells the screen when it
opens, when it closes and when nobody is signed in any more, through
`SettingsSession`.

## What it shows

`SettingsScreen` shows `SettingsUiState`, top to bottom:

- **The person**: their avatar, name and Organization, from `GET /api/me`.
- **Notify me**: the two presets, `decisions` and `every`, and a **Custom**
  line, not a choice, when the switches follow neither.
- **Decisions and Updates**: the nine switches, one for each push event, with
  its status dot and a line saying when it fires.
- **Quiet hours**: the switch, with its times and the zone's name under it, and
  while it is on **Starts**, **Ends** and **Time zone**.
- **Sound and vibration for each event in Android settings**: opens Android's
  own notification settings of the app, since each event has a channel there.
  The app has no sound settings of its own.
- **This device**: its model and the day it signed in, with "your admin can
  sign it out" for a member of an Organization who is not its admin; **Sign out
  of this device**; and a link to the web's device list.
- **Account**: **Privacy Policy** opens the web's `/privacy`, and **Delete your
  account** opens the web's Delete account section
  (`/users/settings?section=danger_zone`). Google Play asks for both inside an
  app whose sign-in leads to a sign-up. They show in every state, offline too,
  and open in the browser, where the person may have to sign in again.
- A line saying that language and light or dark follow Android's settings.

Times follow the phone's 12- or 24-hour setting, read again on each return to
the app (`SettingsClock`). From a font scale of 1.5 a check, a switch or a value
goes under its label (`SettingsLayout.stacks`), and long words break with a
hyphen.

## Saving a change

`SettingsViewModel` shows a change at once and sends it through
`PUT /api/me/notification_settings`, one request at a time, oldest first. What
shows is the server's last answer with the changes still on their way made on
top (`SettingsUiState.settings`), so two quick taps never undo each other.

- **A mode sends its nine switches with it.** The server changes no switch
  when the mode is the one it already holds. A switch sends only itself.
- **Quiet hours keep their zone.** The times are clock times in the zone the
  server holds, never the phone's. Turning quiet hours on while the server
  holds no zone sends the phone's, since the server refuses them without one.
- **A start equal to the end is refused** before it is sent, as the server
  would refuse it.
- **The Time zone list** (`ZoneList`) holds one entry for each place Android
  knows, named in the reader's language and searched by city, name or IANA id,
  ignoring case, accents, width and, in Japanese, hiragana against katakana.
  Its **Close** button leaves the zone as it was, so no swipe is needed.
- **A change that was not saved goes back** by itself, and a notice under its
  own field says why: a 422 on the time zone or the hours names it, and
  anything else says the change was not saved.
- **A read never undoes a save.** An answer that set out before a save landed,
  before a newer read answered or before a sign-out is dropped.

## Offline, failures and the plan

`SettingsRepository` in core:data caches the settings and the person under the
`settings` kind ([Android Cache](android-cache.md)). Offline, or when a read
fails, the last copy shows with the time it was fetched, a line says that a
change needs a connection, and the rows are drawn in `ink-3`, never faded. An
open dialog that changes a setting closes. Settings reads again when the
connection comes back; **Try again** shows only while the phone is online.
Offline with nothing cached, the screen says so. A 403 `plan_required`, on a
read or a save, shows the plan line in place of the settings.

The person, this device and Sign out show in every state.

## Sign out of this device

It asks first, in a Material confirmation dialog, which the board does not
draw. `DeviceSignOut` then runs, in this order:

1. `PushRegistration.unregister()` clears the push token on the server while
   the device's own token still works.
2. `DELETE /api/me/devices/current` revokes the device.
3. `PushRegistration.forget()` has Firebase delete the push token
   ([Android Push Registration](android-push-registration.md)). It also leaves
   a JobScheduler job, `PushDeletionJob`, for a deletion that fails. Android
   runs it once a network reaches the internet, after a restart of the phone
   too (`RECEIVE_BOOT_COMPLETED`), and again at growing intervals while the
   deletion fails. The job deletes nothing once someone has signed in again.
4. `Cache.wipe()` empties the cache.
5. `SessionClear` in core:auth deletes the approval key and then the token
   pair. The empty token store takes the app to Sign in, and the shell forgets
   what every screen held.

Offline, the first two are skipped: they would only wait. No failure of a step
stops the ones after it, so a server that refuses the revoke leaves nothing of
the person on the device; the web's device list can still sign it out. The
approval key and the token pair are each tried three times. When the tokens
will not go, the device is still signed in, Settings stays open and Sign out
can be tried again. Back waits while the sign-out runs, and the changes still
on their way are dropped.

Nothing here logs, prints or draws a push token, a refresh token or the
approval key. When the token store says signed out, the home screen widget is
drawn again ([Android Widget](android-widget.md)) and the notifications still
shown are taken away
([Android Push Registration](android-push-registration.md#what-a-notification-shows)).

## Seeing and testing it

A debug build signed in through the stub
([Android Sign-in](android-sign-in.md#the-stub-sign-in)) opens Settings on the
shared fixtures (`StubSettings`), which keep each change until the app's process
ends. Its Sign out returns to Sign in and leaves the device's own tokens, cache
and key alone.

- `SettingsViewModelTest`: saving, refusals, late answers, the connection, the
  plan and the sign-out, on virtual time.
- `DeviceSignOutTest`: the order of the steps, each one failing, and offline.
- `SettingsScreenTest`, `SettingsRouteTest` and `SettingsLocalesTest`: what
  shows and is sent back, in TalkBack's words and in all seven locales.
- `ZoneListTest`, `QuietHoursTextTest`, `SettingsUiStateTest` and
  `SettingsWordsTest`: the search and the words.
- `SettingsScreenshotTest`, `SettingsEmptyScreenshotTest` and
  `SettingsDialogsScreenshotTest`: the screen's states and its dialogs in both
  themes, at 100% and at 200% in German, on the phone and the tablet.
- `SettingsRepositoryTest`, `SettingsStatusTest` and `StoredDeviceSessionTest`
  in core:data, and `SessionClearTest` in core:auth: the requests, the statuses
  the contract names and the cache.
- `PushDeletionJobTest` in core:push: when the job runs and what it does then;
  its twin in `:app`'s emulator tests runs it in the device's own JobScheduler.
- `SignOutGraphTest` in `:app`: the sign-out through the app's real graph and
  client, against a local server; `SettingsActivityTest`: Settings in the
  running app through the stub.
