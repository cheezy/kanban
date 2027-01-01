# iOS Settings

This document is for contributors who work on the native iOS and iPadOS app in
`mobile/ios`. It describes the Settings sheet the person's avatar opens: the
notification settings, quiet hours and their zone, **Sign out of this
device**, and the links to the privacy policy and to deleting the account. The
server's side is in
[Notification settings](api/me_notification_settings.md) and
[The device routes](api/me_devices.md); the sheet is sections 6.12 and 7.9 of
the [Phase 1 design](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md)
(`Settings.dc.html` in the design artifact, and `SettingsV11.dc.html` for what
1.1 adds).

## What the sheet shows

`AppRouter.settingsModel()` makes a `SettingsModel` each time the sheet opens,
and `SettingsView` shows it, top to bottom:

- **Close and the title**, in the sheet's content rather than a navigation
  bar, as on the other sheets, stacked at the accessibility text sizes.
- **The person**: their avatar, name and Organization, from `GET /api/me`.
- **Notify me**: the server's two presets, **Only when it blocks something**
  (`decisions`) and **Every event** (`every`), and a **Custom** line, not a
  choice, when the switches follow neither preset.
- **Decisions and Updates**: the eleven switches, one per push event, each with
  its status dot and a line saying when it fires. Decisions are
  `review_requested`, `task_unclaimed`, `claim_expired` and
  `after_goal_failed`; Updates are `task_reviewed`, `goal_completed`,
  `target_status_changed`, `mentioned`, `agent_waiting`, `agent_hook_failed`
  (**Hook failed**) and `agent_silent` (**Agent silent**), the last two since
  1.1 (W3454). An answer without those two, from an older server or a copy
  cached before the update, reads them as off.
- **Quiet hours**: the switch, with the times and the zone's name under it
  ("22:00 to 7:00, United Kingdom Time"), then a line on what quiet hours hold
  (W2970): updates held in quiet hours arrive when quiet hours end, and
  decisions wait for one summary then, with no time named, since the server
  sends at the end of the person's own window; and while it is on, **Starts**,
  **Ends** and **Time zone**. Under them is the row for iOS's own
  permission, below.
- **This device**: its name and when it signed in ("Signed in 2 Nov 2026",
  with "your admin can sign it out" for a member of an Organization who is
  not its admin),
  **Sign out of this device**, and a link to the web's device list.
- **Account** (from version 1.1, W3456): **Privacy Policy** opens the web's
  `/privacy`, and **Delete your account** opens its section on deleting an
  account (`/privacy#privacy-account-deletion`), which leads on to the web's
  Delete account. The app deletes nothing itself. Both open in the browser,
  and VoiceOver reads each as a link, as it does the links to the web's device
  list and to iOS Settings.
- A last line saying the language and appearance follow iOS.

At the accessibility text sizes a chosen mode's check goes above its text,
and each switch and time picker under its name, which keeps its VoiceOver
label: beside them, German words broke mid-word on an iPhone. A row's title,
and a link row's, breaks a word wider than its line with a hyphen
(`HyphenatingText`): SwiftUI hyphenates only the system font, never Geist, so
on the iPhone Duo's outer display at the largest text "Benutzerdefiniert"
broke as "Benutzerdefinie" and "rt" with its line to itself.

## Turning on iOS's notifications

The last row of quiet hours follows what iOS holds of the person's answer
(`NotificationAccess`, D607). iOS shows its question only while it was never
asked, and lists the app's notifications in its Settings only once it was, so
after **Not now** in the first prompt the link alone led nowhere.

| iOS's permission | The row | A tap | Coming back to the front |
|---|---|---|---|
| Not read yet | None | | |
| Never asked | **Turn on notifications** | iOS asks the person, and the app asks for the push token when they allow it | Asks for nothing |
| While iOS asks | **Turn on notifications**, off | Nothing | Asks for nothing |
| Refused | The link **Sounds and banners in iOS Settings** | Opens iOS Settings | Asks for nothing |
| Allowed | The same link | Opens iOS Settings | Asks iOS for the push token again |

The sheet reads the permission each time it opens or comes back to the front,
and an older read never replaces a newer answer. Turning on sends none of the
settings, so the person's choices stay as they saved them, and it works
offline: the token goes to the server once it can. An answer from iOS once a
sign-out is on its way, or the server has ended the sign-in, asks for no token,
and neither does coming back to the front meanwhile, until the Keychain refuses
the sign-out. A question iOS could not show leaves the row to try again. Signed
out, the row is not there and coming back asks for nothing.

[iOS Push Registration](ios-push-registration.md) has the token's side.

## Saving a change

A change shows at once and is sent through `PUT /api/me/notification_settings`,
one request at a time, each built against the settings the server last
answered (`SettingsChange`, `SettingsValues`). What shows is the server's
answer with every change still on its way applied, so two quick taps never
undo each other.

- **A preset presets the switches.** Choosing a mode sends the mode with
  all eleven of its preset's switches. The server changes no switch when the
  mode is the one it already holds, and never changes `agent_hook_failed` or
  `agent_silent` by a mode alone, so the app names them: **Every event** turns
  both on and **Only when it blocks something** turns both off, as on the web.
  The sheet shows the preset at once. A switch changed after that sends only
  that switch, and the Custom line shows. The mode shown is the one whose
  preset the eleven switches match, never the stored mode alone, so the app
  and the web page read one answer the same way: somebody who chose **Every
  event** in 1.0 sees Custom until the two are on. `PushSwitchSet` holds the
  switches as the server names them.
- **Quiet hours keep their zone.** The times are clock times in the zone the
  server holds, not the phone's: a phone in another zone shows and picks them
  in that zone (`ClockTime`). Turning quiet hours on while the server holds no
  zone sends the phone's, since the server refuses quiet hours with none.
  Times that start when they end are refused before they are sent, as the
  server would refuse them.
- **The Time zone list** (`TimeZonePicker`) lists every zone iOS knows by its
  city and its localized name, searched by either or by its identifier,
  ignoring case and accents (`TimeZoneSearch`). Choosing one saves it. The
  search field shows the one word **Search**, which fits its single line at
  every text size, and VoiceOver reads it as "Search time zones".
- **A refused or failed save goes back.** The change is dropped, so its
  switch or time goes back to what the server holds, and a notice says why: a
  422 on the zone or a quiet-hours time names it, and anything else, a failed
  call included, says the change was not saved (`SettingsNotice`).

## Offline, failures and the plan

`SettingsModel` keeps the settings and the person in the cache under the
`settings` kind (`CacheKey.notificationSettings`, `CacheKey.me`) and shows the
cached copies with their fetch time while offline. Nothing can change until the
device is online again, and a line says so; the model reads the settings again
when the connection comes back. Offline with nothing saved, the sheet says so.
A read that fails with nothing to show offers **Try again**. A 403 for a plan
without the app's notifications shows the plan line in place of the settings.
Sign out and the two links under **Account** show in every state, and the links
are never off: `SettingsModel.accountLinks` lists them whatever the state is,
and `StrideWeb` builds their addresses from the app's one server, never from an
answer.

While nothing can change, the rows are drawn with their text in `ink-3`
(`SettingsRowText`, `SettingsRowButtonStyle`), never faded: a faded row's
`ink-3` line fell below 4.5:1, which the accessibility audit caught offline.

## Sign out of this device

**Sign out of this device** asks first, in the system's action sheet, or at
the accessibility text sizes in an alert (`SettingsModel.askToSignOut(inAlert:)`,
`isConfirmingSignOutInAlert`): an iPad shows the action sheet as a popover
256 points wide, where at the largest German text the message ran under the
answer and the window's bottom edge cut the answer's second line, while an
alert sits in the middle of the window, scrolls its message and keeps its
answers whole. The action sheet hangs on the Sign out button
(`SettingsDeviceSection`), so its popover comes from the button; on iOS 27.2
a phone shows it as a popover from the button too, 240 points wide on the
iPhone 18 Pro, with no Cancel button, and a tap outside it closes it. Then
`DeviceSignOut` runs, in order:

1. `PushRegistration.unregister()`, which clears the push token on the server
   while the device's token still works.
2. `DELETE /api/me/devices/current`, which revokes the device.
3. `UIApplication.unregisterForRemoteNotifications()`, through
   `PushAuthorizing`, so iOS drops the push token and shows no push the
   server still sends to it. This runs whatever the server answered, and
   offline too, when the server is never told. The next sign-in asks iOS for
   a token again and, with the digest forgotten, sends it to the server.
4. `Cache.wipe()`.
5. `KeptReviewNotes.forget()`, which deletes the notes typed on review
   notifications that were not sent, and takes their notices away
   ([Replying to a review](ios-push-registration.md#replying-to-a-review)).
6. `AuthStore.clear()`, which removes the token pair and the approval key from
   the Keychain. The cleared sign-in takes the app to the Sign in screen, and
   `AppRouter.follow(_:)` clears what the shell shows.

The local steps run even when a server call fails or the device is offline, so
nothing of the person stays on the device; offline, the two server calls are
skipped and `PushRegistration.forget()` runs instead. A device the server still
holds can be signed out from the web's device list. If the Keychain refuses the
clear, the sheet stays and Sign out can be tried again. Changes still on their
way are dropped with any answer to them, so after a refused sign-out only the
changes made since are sent, and Close and the swipe to dismiss wait while
signing out.
Nothing here logs, prints or snapshots a device token, a refresh token or the
approval key.

## Debug stubs and tests

A debug build that signs in through the stub (`-StrideStubSignIn allow`)
answers the settings from `SettingsFixtureServer`, which keeps each saved
change as the server would, so a test can close the sheet and find the change
when it opens again. Add `-StrideStubSettings` followed by `fail`, `offline`, `cached` or
`plan` to show every read failing, the device offline with nothing saved, the
device offline with the settings it read, as a cached copy shows them, or a
plan without the app's notifications (`StubSettings`). The stub's Sign out
clears its own store and returns to Sign in. Add `-StrideStubOpenSettings`,
which takes no value, to open the sheet once the shell first shows
(`StubOpenSettings`, `AppRouter.launchSheet`), so a UI test starts on Settings
without tapping the avatar or the sidebar's last row; it never replaces a sheet
already open, such as the notifications prompt; `LaunchStubTests` covers it.
The stub counts iOS's permission as refused, so the link to iOS Settings shows.
Add `-StrideStubNotify notnow` to start after Not now, with iOS never asked:
Settings then offers **Turn on notifications**, and the stub allows them when
it asks (`StubPushAuthorizing`).
`launchIntoSettings` in
`StubSignIn.swift` uses it; `SettingsUITests.testAModeAndASwitchSave` reopens
Settings by tapping and `testASwitchRowIsTheSwitchAtTheLargestText` opens it by
tapping (W3013).

`SettingsModelTests` covers the presets, a switch that differs from its preset,
a save that fails or is refused, quiet hours in their zone, the offline and
plan states, which row carries the check, the web's device link, the Account
group's links in every state and every language, the row for iOS's permission
and what turning on asks and leaves alone, and Sign out revoking, stopping
pushes and wiping, whether the server takes both calls, refuses the revoke or
refuses both, offline and with a Keychain that refuses, after which a new
change is still sent. `NotifyPromptModelTests` covers the next sign-in asking
iOS for a token again after a Sign out. `NotificationAccessTests` covers the
permission's edge cases: each iOS status, reads and asks that overlap, a change
made in iOS Settings, a question iOS could not show and a sign-out while iOS
asks. `SettingsValueTests` covers the clock times, the presets, the payloads
and the zone search. `StrideWebTests` covers the links' addresses: the anchor,
a trailing slash, a server with a path and a local server. `LocalizationTests`
measures that each word of the two links fits its row at the largest text or
breaks with a hyphen. `SettingsUITests` audits the sheet in both appearances
and at the largest text in German, and covers a mode and a switch saving, the
zone search, the stub states, each with the Account group's links, those links
opening the browser, the offline sheet with its rows off in both appearances,
Turn on notifications becoming the link, in both appearances, in German at the
largest text and after Not now by taps, and Sign out with Cancel and with its
confirmation.

## Where each part lives

| Part | File |
|---|---|
| The model | `Stride/Features/Settings/SettingsModel.swift` |
| The values, changes and notices | `SettingsValues.swift`, `SettingsChange.swift`, `SettingsNotice.swift`, `PushSwitchSet.swift`, `PushEvent.swift`, `ClockTime.swift` |
| iOS's permission and its row | `NotificationAccess.swift`, `NotificationAccessRow.swift`, `SettingsNotificationAccessRow.swift`, `SettingsActionRow.swift` |
| Sign out | `Stride/Features/Settings/DeviceSignOut.swift` |
| The Account group's links and their addresses | `SettingsAccountLink.swift`, `StrideKit/Sources/StrideKit/API/StrideWeb.swift` |
| The sheet and its rows | `SettingsView.swift` and the views beside it |
| The Time zone list | `TimeZonePicker.swift`, `TimeZoneSearch.swift` |
| The cache keys | `StrideKit/Sources/StrideKit/Cache/CacheKey.swift` |
| The debug stubs | `Stride/Debug/StubSettings.swift`, `SettingsFixtureServer.swift` |
