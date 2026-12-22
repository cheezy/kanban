# Android Push Registration

This document is for contributors who work on the native Android app in
`mobile/android`. It describes the Turn on notifications prompt the app shows
once after the first sign-in, how the app asks Android for permission and
Firebase for the device's push token, how `PushRegistration` in `core:push`
sends that token to the server, and where a build gets its Firebase project.
The server's side is in [The device routes](api/me_devices.md) and
[Notification settings](api/me_notification_settings.md); the prompt is
section 6.2 of the [Phase 1 design](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md)
(`AndroidNotify.dc.html` in the design artifact). The iOS app's twin is
[iOS Push Registration](ios-push-registration.md).

## The prompt

`NotifyPromptRoute` in `feature:settings` draws `NotifyPromptScreen` over
`NotifyPromptViewModel`. The app's root shows it in the shell's place, so
nothing of the shell loads behind it
([Android App Shell](android-app-shell.md#the-root)). It shows three example
notifications, what Stride sends, the two modes and quiet hours, with
**Turn on notifications** and **Not now** pinned below. From one and a half
times the normal text size the buttons follow the choices instead, so they
never cover half the screen.

- **Decisions only is chosen.** "Only when it blocks something" comes first.
  When the server already holds the other mode, the prompt shows that, and a
  choice made before the server answers is kept.
- **Quiet hours** read as the server's own start and end in the locale's short
  time style, followed by the zone's name. The zone is the one the server
  holds, or the device's while it holds none. A time is never shifted by a
  zone's offset. The switch starts on and follows the server's answer once it
  comes, unless the person has touched it.
- **Turn on** asks for `POST_NOTIFICATIONS` on Android 13 and later through the
  activity-result launcher; an earlier Android has no permission to ask for.
  Then it reads the settings again and saves the choices with
  `PUT /api/me/notification_settings`. The device's time zone goes along only
  when that second read answered none. The token is registered after the save.
  A denial saves the choices all the same, for when the person allows
  notifications in Android's settings later. Android shows its dialog twice at
  most, and answers a later request with a denial at once, which the prompt
  treats the same way.
- **A failed save** keeps the prompt open with a notice above Turn on.
- **Not now** saves nothing.
- **Once.** Either answer is kept on the device by `PushStore` and survives a
  sign-out, so the prompt does not come back on that install. A push store
  that cannot be read shows the shell, not the prompt.
- **A sign-out** forgets the choices on the prompt and drops what set out
  before it.

The three examples keep the design's own card on Android too, not Material's
notification style: they are one picture of what a notification says, read by
TalkBack as such, and the iOS app draws the same one.

## Sending the token

`PushRegistration` is the only way to the token; no view model names Firebase.
`DevicePushRegistration` implements it over the app's one `StrideApi`:

- **Where.** The token goes only to `PUT /api/me/devices/current`, as
  `push_token` with `push_environment` set to `sandbox` in a debug build and
  `production` in a release build.
- **When.** Each time the shell starts showing and on each return to the front,
  and when Firebase hands `StrideMessagingService` a new token. Nothing is
  asked for while Android's notification switch is off for the app. Below
  Android 13 that switch is on from the start, so there the person must have
  pressed Turn on as well.
- **Only when it changed.** `PushStore` keeps a SHA-256 digest of the
  environment and the token, never the token, and a matching digest sends
  nothing. A failed send keeps no digest, so the next start sends again.
- **Without Google Play services** there is no token. The choices are saved and
  a later start registers.
- **At the end of a session.** `forget()` drops the digest and, when a token may
  have been sent, has Firebase delete it; it sends Stride nothing. It runs before a
  new sign-in is saved and whenever the token store says signed out, as when it
  lost its key and cleared itself (`PushForgettingSignInStore`), and when the
  server refuses a refresh (`PushCleanup`, one of the app's
  `SessionCleanup`s); the server clears the device's token itself when it
  refuses.
- **Until the deletion is done.** Firebase deletes a token only online, so
  `PushStore` marks a deletion as owed before a token is first sent and clears
  the mark when Firebase says the token is gone. While it is owed, each later
  `forget()` tries again, the one at a signed-out launch included, and so does
  `PushDeletionJob`, which needs no one to open the app. A deletion that ends
  after a newer send leaves the mark for the new token.
- **With the app closed.** `forget()` schedules `PushDeletionJob` with
  JobScheduler before it asks Firebase. Android runs the job once a network
  reaches the internet, after a restart of the phone too, which is why
  `core:push` asks for `RECEIVE_BOOT_COMPLETED`, and again at growing intervals
  while the deletion fails. The job deletes nothing when it finds someone
  signed in.
- **Sign out of this device.** `unregister()` waits for a send on its way,
  sends an empty `push_token` and drops the digest whatever the server
  answered, marking the deletion as owed. Settings' sign-out calls it before
  the device is revoked, and `forget()`, which has Firebase delete the token,
  after it; offline it calls only `forget()`
  ([Android Settings](android-settings.md#sign-out-of-this-device)).
- **Secrets.** Never log, print or screenshot the token; the tests use made-up
  text. The store's folder is left out of backups and device transfers, since
  a restored digest would name another device's token.

The generated client writes only the fields a request sets
(`StrideJson.kt` in `core:network`): an unset optional field sent as `null`
would clear the time zone or the push token on the server.

## A push that arrives

`StrideMessagingService.onMessageReceived` asks core:push's `WidgetRefresher` to
draw the home screen widget again from the cached list, and shows nothing itself
until W2855 is built ([Android Widget](android-widget.md#when-it-updates)). The
server sends data-only messages, so Firebase calls it with the app in the
background too
([Push Notifications](push-notifications.md#the-android-message)).
`RouteKeys` and `DecisionPush` name the keys a push carries and the decision
each kind is about; the app's route table reads them
([Android App Shell](android-app-shell.md#taps-from-outside)).

## The Firebase project

No Firebase file or plugin is in the repository. `StrideFirebase.kt` in
`build-logic` gives each build type its own project from Gradle properties, or
from environment variables of the same meaning:

| Gradle property | Environment variable |
|---|---|
| `stride.firebase.<type>.projectId` | `STRIDE_FIREBASE_<TYPE>_PROJECT_ID` |
| `stride.firebase.<type>.appId` | `STRIDE_FIREBASE_<TYPE>_APP_ID` |
| `stride.firebase.<type>.apiKey` | `STRIDE_FIREBASE_<TYPE>_API_KEY` |
| `stride.firebase.<type>.senderId` | `STRIDE_FIREBASE_<TYPE>_SENDER_ID` |

`<type>` is `debug` or `release`. The debug values are the review app's
project and the release values production's, and they must match the project
the server sends with ([Push notifications](push-notifications.md)). Keep them
in `~/.gradle/gradle.properties` or the CI's secrets, not in the repository.

The build refuses some but not all four, a value of the wrong shape, an app id
of another project than the sender id, and one project id or one sender id for
both build types.
With none, the app builds and runs, and asks for no token.
`StrideApplication` starts Firebase from these values, so Firebase's own
startup provider is removed from the manifest, and automatic token creation is
off.

## Seeing and testing it

A debug build signed in through the stub counts the prompt as answered. Name an
answer to show it once signed in:

```bash
adb shell am start -n com.stridelikeaboss.app/.MainActivity \
  --es stride.stubSignIn allow --es stride.stubNotify grant
```

| `stride.stubNotify` | What it does |
|---|---|
| `grant` | Notifications are on, and the save lands |
| `deny` | Notifications are off, and the save lands |
| `fail` | Notifications are on, and each save fails |

The stub answers for Android, so no system dialog shows, no token is asked for
and nothing is kept. A release build has no stub.

- `NotifyPromptViewModelTest`: the choices, the permission, the save, the
  zones, the one answer and what a sign-out drops.
- `NotifyPromptRouteTest`: the system's permission request itself, and a
  rotation while it shows.
- `NotifyPromptScreenTest`, `NotifyPromptLocalesTest` and
  `NotifyPromptScreenshotTest`: what the screen reads as and looks like.
- `QuietHoursTextTest`: times and zone names, half-hour zones among them.
- `PushRegistrationTest`, `PushStoreTest`, `FirebasePushTokensTest`,
  `FirebaseSetupTest` and `PushForgettingSignInStoreTest` in `core:push`.
- `StrideMessagingServiceTest`: a new token registered, and a push that draws
  the widget again.
- `RouteKeysTest`, `RouteKeysIdTest` and `DecisionPushTest`: the keys read and
  written, the ids refused, and each kind's decision.
- `PushDeletionJobTest` in `core:push`: when the job runs and what it does; its
  twin in `:app`'s emulator tests runs it in the device's own JobScheduler.
- `NotificationSettingsRepositoryTest` (`core:data`) and `RequestBodyTest`
  (`core:network`): the requests' bodies and each refusal.
- `NotifyPromptActivityTest` and, on an emulator, `NotifyPromptTest`: the
  running app through the stub.

A push that arrives needs real Firebase values and a device with Google Play
services, so no test here sends one.
