# iOS Push Registration

This document is for contributors who work on the native iOS and iPadOS app in
`mobile/ios`. It describes the Turn on notifications prompt the app shows once
after the first sign-in, how the app asks iOS for permission, there or later
from Settings, and for the device's push token, and how `PushRegistration` in StrideKit sends that token to the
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
  `every`. Once the server answers, the preset its switches match is chosen, as
  in Settings and on the web page, and a choice the person makes before that is
  kept. When the switches match neither, which those two call Custom, the prompt
  has no line for it and chooses the stored mode (W3454). The prompt shows no
  switches; they are in Settings.
- **Quiet hours.** The switch is on, as the server's defaults are, and its
  line reads the server's `quiet_start` and `quiet_end` as clock times in the
  zone, in the locale's own style ("22:00 to 7:00, India Standard Time", or
  "10:00 PM" in a 12-hour locale), followed by the zone's name. The zone is
  the one the server holds, or the device's while it holds none, so a zone
  with a half-hour offset shows the same 22:00, never a time shifted by it.
  Under the switch a line says what quiet hours hold (`QuietHoursNote`,
  W2970): updates held in quiet hours arrive when quiet hours end, and
  decisions wait for one summary then. It names no time, since the server
  sends at the end of the person's own window, and VoiceOver reads it after
  the switch, as its own text.
- **Turn on.** The model asks iOS for permission (alert, badge and sound) and,
  once it is given, asks iOS for the push token; then it saves the choices
  with `PUT /api/me/notification_settings`: quiet hours, a mode the person
  tapped, with all eleven switches of its preset, and the device's time zone
  only when the server holds none, since the server refuses quiet hours without
  one. A mode nobody tapped is not sent, so turning notifications on never
  changes a switch set on the web or another device. The switches go with a
  tapped mode because the server leaves `agent_hook_failed` and `agent_silent`
  alone when only a mode is named (W3454). A
  refused permission still saves the choices, for when the person allows
  notifications in iOS Settings later. A save that fails keeps the prompt
  with a notice, and Turn on tries again. Both buttons wait while a save is on
  its way.
- **Not now** saves nothing and leaves iOS unasked. Settings then offers
  **Turn on notifications** ([iOS Settings](ios-settings.md)).
- **Once.** Either answer is kept in the app's defaults
  (`NotifyPromptState`, `notify.promptAnswered`) and survives a sign-out, so
  the prompt never shows again on that install. On every later start, and each
  time the app comes back to the front with somebody signed in
  (`AppRouter.cameToFront()`), the router looks at iOS's permission and, when
  notifications are allowed, asks iOS for the token again: iOS can hand out a
  new one, and the person may have just allowed them in iOS Settings (D607).
  `PushRegistration` sends it only when it changed. The router never asks the
  person, whatever iOS holds.
- **A sign-out.** An answer that set out before a sign-out closes nothing of
  the next session's prompt. When the sign-in ends while iOS asks or the
  settings are read, Turn on asks for no token and saves no choices, which
  would go to the next person's account, and that person's own prompt still
  waits for an answer. Coming back to the front while Settings signs out asks
  for no token either.

The permission is one of three (`PushPermission`): never asked, allowed or
refused. Never asked and refused are kept apart, since iOS shows its question
only once and a refusal can be changed only in iOS Settings.

## Sending the token

iOS hands the token to `StrideAppDelegate`, which passes it to
`StrideApp.push`, the app's one `PushRegistration`:

- **Where.** It sends the token only to the device endpoint,
  `PUT /api/me/devices/current`, as `push_token` in lower-case hex with
  `push_environment` set to `sandbox` in a debug build and `production` in a
  release build. The device's locale and zone already go with the sign-in,
  and a zone that changes later goes on its own ([The time zone](#the-time-zone)).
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
  sheet's Sign out of this device calls it before it revokes the device
  ([iOS Settings](ios-settings.md)). That sign-out then has iOS drop the
  token too (`PushAuthorizing.unregisterForRemoteNotifications()`), whatever
  the server answered and offline, so a push the server still holds the
  token for is never shown; the next sign-in asks iOS for a token again.
- **Secrets.** Never log, print or snapshot the token; the tests use made-up
  bytes.

## The time zone

The server works out a target's today, and the agents' and programs' dates,
from the zone it holds for the device. The sign-in sends the zone once, so
`StrideApp.zone`, the app's one `DeviceZone`, sends it again when it changes,
as `time_zone` alone to the same `PUT /api/me/devices/current`:

- **When.** Each time the app comes to the front with somebody signed in
  (`AppRouter.cameToFront()`), and each time the connection returns while the
  shell shows (`AppRouter.followDeviceZone()`), whether notifications are
  allowed or not. Once after each sign-in is kept too, in case the device moved
  since its details were read. Never with another request.
- **Only when it differs** from the last zone the server took, which
  `DeviceZoneMemory` keeps across starts (`device.sentTimeZone` in the app's
  defaults). A sign-in records the zone its token exchange sent, so the next
  start sends nothing. An app signed in before it kept the zone sends it once.
- **A failed send records nothing**, so the next return to the app or to the
  network tries again with the zone the device is in then. The old zone is
  forgotten as the send sets out, since the server may have taken a zone whose
  answer was lost; a device back in its old zone then sends that one again. One
  send goes at a time, so an older zone never lands after a newer one.
- **The Targets list is read again** once the server took a new zone, because
  the list `refresh()` asks for at the same moment can still be worked out in
  the old one. A Target screen that is already open keeps what it shows until it
  loads again: on a pull to refresh, when it is opened again or when the
  connection returns.
- **A sign-out** forgets the zone (`AppRouter.follow(_:)`) and drops the answer
  to a send on its way.

Quiet hours keep the zone the server holds for them, whatever zone the phone is
in ([iOS Settings](ios-settings.md)).

## Notification categories and the service extension

A tap on any notification opens the app, and none can approve: approving needs
the review screen and Face ID (design section 6.13). At launch
`StrideAppDelegate` registers one `UNNotificationCategory` per event type,
named by the `kind` the server puts beside `aps`: the four decisions
(`review_requested`, `task_unclaimed`, `claim_expired`, `after_goal_failed`),
the seven updates (`task_reviewed`, `goal_completed`,
`target_status_changed`, `mentioned`, `agent_waiting`, `agent_hook_failed`,
`agent_silent`) and `quiet_hours_summary`
(`NotificationKind`). Each has one foreground action, `open`: "Open review"
on a review and "Open" on the rest, from the `mobile` strings
`notify_action_open_review` and `notify_action_open`. StrideKit has no
strings, so the app passes the titles to `NotificationCategories.all`. One
more category, `review_requested.reply`, is a review's with a second action,
**Request changes**, which takes text
([Replying to a review](#replying-to-a-review)).

The server sets no `aps.category`, so `StrideNotificationService` sets it.
For every visible push, which carries `mutable-content`, it calls
`NotificationPayload.deliver`, which copies the server's content, gives it the
category of its `kind` and the badge of `aps.badge` (the decisions count,
where 0 clears the icon), and asks WidgetKit to reload the widget's timelines
(design section 7.8). A review whose push names its submission gets the
category with the reply instead, and the extension writes on it the sign-in the
device had when it arrived, which it reads from the Keychain and never changes. The widget only reads the list the app last cached, so
a push that arrives while the app is closed shows there once the app has
fetched the list again ([iOS Widget](ios-widget.md#when-it-updates)). An unknown or missing `kind` keeps the system's default
category, which still only opens the app, and a missing, negative, fractional
or Boolean count leaves the badge alone. It never changes or adds a title,
body, subtitle or attachment, so a push sent with
`hide_titles_in_notifications` on shows only the server's generic text (design
section 9.4). The work is synchronous, so it ends well inside the extension's
time limit; if iOS calls `serviceExtensionTimeWillExpire` first, the push is
delivered as the server sent it, without the reply. `PendingDelivery` holds the handler and calls
it exactly once, whichever comes first. A silent push carries no
`mutable-content`, so the extension never sees it.

## Opening a push

`StrideAppDelegate` is the notification centre's delegate from launch. A tap
on the banner and its Open action turn the push's structured keys into a
`Route` (`Route(push:)`), and a dismissal opens nothing. The route goes
through the same table, and the same check against the server, as a widget
tap and a universal link, so a review that was decided since the push opens
the read-only task saying so. [The app shell](ios-app-shell.md#taps-and-links)
has the table.

iOS hands the delegate a handler to call once the notification is dealt with,
and UIKit requires that call on the main thread. `opened(action:userInfo:completion:)`
hands over the route, if there is one, and then calls the handler, once for
each notification, a dismissed one included. It waits for neither the server
nor a sign-in, since the route waits in `RouteInbox`. Keep the delegate method
in the form with a completion handler: behind the `async` form Swift calls the
handler from a background thread, UIKit raises an exception, and the tap closes
the app instead of opening it (D606).

## Replying to a review

The notification of a review has a second action, **Request changes**, whose
text field sends what to change without opening the app (W3455, design section
6.13). iOS asks for the phone to be unlocked first
(`authenticationRequired`), starts the app in the background if it is closed,
and hands the text to `StrideAppDelegate`, which makes a `ReviewReply` of it
and waits for `NotificationReply` before it tells iOS that it is done.

Only a push that carries `review_requested_at` offers the reply. A push without
it, from a server or a notification older than that, and one the extension
could not read the sign-in for, offers only **Open review**. The app never asks
for the current submission to fill the value in: the note would land on a
version the person had not read.

`NotificationReply` sends the note through `RequestChangesFlow`, as the
[Request changes sheet](ios-app-shell.md#requesting-changes) does, with the
same rules for a blank or too long note and the time the push carried. It asks
iOS for background time first (`BackgroundTime`) and says so when that runs out.

| How it ends | Sent | The note | The notice says | A tap opens |
|---|---|---|---|---|
| The changes went through | once, or twice with one key after a lost answer | removed | nothing | |
| Blank | nothing | not kept | write what needs to change | Request changes, empty or with an older note |
| Over 10,000 characters | nothing | kept | how long it may be | Request changes with it |
| No connection, twice | twice, one key | kept | there was no connection | Request changes with it |
| The time ran out, or an answer the app cannot read | once | kept | it could not be sent | Request changes with it |
| Refused (403 or 422) | once | kept | the review screen's words for it | Request changes with it; the review when the plan leaves out the app |
| Submitted again (409) | once | removed | there is a new version | the review |
| Already decided (409) | once | removed | who decided it, and how | the review's task |
| No longer waiting, with no decision (409) | once | removed | the review no longer waits for the person | the task |
| Gone (404) | once | removed | the task is gone, with no title | the task, which says so |
| The sign-in cannot be read, as before the first unlock after a restart | nothing | kept | open the app | Request changes with it |
| Another sign-in, or none, since the push arrived | nothing | not kept | the sign-in changed | Now |

The notice is a local notification, so it shows while the app is closed, and
over the app too, the only notification that does. It never holds the note, and
shows the task's title only when the push did, so an Organization that hides
titles stays hidden. A later notice for the same task replaces the earlier one,
and it goes once it says nothing true any more: when a reply lands, when the
Request changes sheet opens, and when the app finds that the review was decided
or is gone.

`KeptReviewNotes` keeps an unsent note, the latest for each task, in one file in
the app's own Application Support folder: protected until the first unlock
(`completeUntilFirstUserAuthentication`), out of backups, and not in the app
group, so no extension reads it. A note is handed only to the sign-in its push
arrived under, and a file the app cannot read yet is never written over. It
goes when it is sent, when the sheet takes it, when its review is decided or
gone, and at a sign-out or under another sign-in, which also take the notices
about it away. A sheet that another
screen closes gives its unsent note back, unless the server answered for that
submission meanwhile: the sheet can take a note that is still on its way from
the notification. From then on the sheet has it: should that send fail, no
notice shows, and Cancel discards the note as it does any other text there. If the file cannot be
written the note lives in memory only, and is lost when iOS ends the app. The
sign-in is told apart by a SHA-256 digest of its approval key's public half
(`AuthStore.signInID()`), which a new sign-in changes: the same person signed in
again cannot send the reply of an older notification, and is told so. It names
who was signed in when the push arrived, not whom the server sent it to; the
server still checks the person's access and the submission on every request.

Nothing here logs or prints the note or the push.

## Seeing and testing it

A debug build that signs in through the stub (`-StrideStubSignIn allow`)
counts the prompt as answered, so other UI tests never meet it. Add
`-StrideStubNotify` followed by `grant`, `deny` or `fail` to show it once
signed in, with iOS's permission given, refused, or given with every save
answered 503 (`StubNotify`). The stub's settings hold no time zone, so the
prompt shows the device's, which a test sets with `TZ`. `notnow` starts after
**Not now** instead: no prompt, and Settings offers **Turn on notifications**.

`RouteOpeningTests` cover the handler: called on the main thread and once for a
tap, the Open action and a dismissal, after the route, for a push with no usable
route or no data, and for two notifications in a row. One of them calls the
delegate method as iOS does, with a response `NotificationResponseCoder` makes.
To see it happen, allow notifications on a simulator, send a push with
`xcrun simctl push <UDID> com.stridelikeaboss.app <file.apns>` and tap it with
the app closed; a crash leaves a `Stride-*.ips` file in
`~/Library/Logs/DiagnosticReports/`. `simctl push` does not run the
service extension, so to see the reply give the file
`"category": "review_requested.reply"` in `aps` and the keys `kind`, `task_id`,
`board_id`, `review_requested_at` and `stride_sign_in` beside it.

`NotificationReplyTests` cover each way a reply ends, a lost answer, the
background time, a sign-in that changes before or during the send and two
replies at once; `ReplyNoticeTests` what each notice says and opens and what is
read from the push; `KeptReviewNotesTests` the file, whose notes they are and
when they go; and `ReplyOpeningTests` iOS's own call with the typed text and the
sheet the notice opens. `-StrideStubOpenReview kept` shows that sheet
([the app shell](ios-app-shell.md#requesting-changes)).

`DeviceZoneTests` cover when the zone goes and what is remembered of it, and
`PushRegistrationTests` in StrideKit cover the body, the environments, a
changed token, the next start, a failed send, `forget`, `unregister` and the
races. `NotifyPromptModelTests` cover the preselected preset, the one chosen
when the switches and the stored mode differ, and quiet hours in half-hour
zones, German, a 12-hour locale, what Turn on asks and sends with permission
given and refused, a failed save, one save at a time, the prompt showing once,
the token asked for again on a later start, the sign-out, a token asked for
again after Sign out of this device, and an answer from before one, iOS's or
the server's. `AppRouterTests` cover coming back to the front with notifications
newly allowed, still refused or never asked, with the prompt open, signed out
and during a sign-out; `SettingsModelTests` and
`NotificationAccessTests` cover turning on from Settings. `NotificationPayloadTests` in StrideKit cover a
category for every event, the reply on a review alone and only when its push can
be answered, the sign-in written on it, the badge from the count, an unknown
or missing kind, a missing or malformed count, the text left as sent and the
quiet-hours summary; `PendingDeliveryTests` the one delivery when the time
limit comes first or the two race; and `NotificationCategoryTests` the titles
in three languages and the registration at launch.
`Kanban.Mobile.NotificationKindsTest` fails when the app's `NotificationKind`
and the server's push kinds differ. `NotifyUITests` audits the prompt in light
and dark and in German at the largest text, closes it through each answer,
shows the failed save and reads quiet hours in India's zone.
