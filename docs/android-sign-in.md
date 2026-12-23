# Android Sign-in

This document is for contributors who work on the native Android app in
`mobile/android`. It describes how the app signs a device in: the Sign in
screen, the browser tab, the approval key, the redirect it sends, the callback
it receives, the checks it makes and the token exchange, and how to see and
test all of it without a server. The server's side of the flow is in
[Device sign-in: the OAuth flow](api/oauth.md), and the iOS app's twin is
[iOS Sign-in](ios-sign-in.md).

## The Sign in screen

The Sign in screen (W2829) is the first screen of a device that is not signed
in. It is built from the `AndroidOnboarding` artboard of the Stride Mobile 1.0
design: the logo, the name, the tagline, three points, the Sign in button, a
note and a link to create an account on the web. The first point names what
the device approves with, read again each time the app comes to the front: a
fingerprint or face when a strong biometric is set up, the screen lock
otherwise; on Android 9 and 10, which approve only with a biometric, it names
the fingerprint or face whether or not one is set up yet. The words a point's
string marks with `**` are drawn semibold in
the text colour, wherever the language puts them.

`SignInScreen` in the app's `signin` package draws a `SignInUiState` and sends
three events back; `SignInViewModel` decides everything else. `StrideApp`
shows the screen in the app's place while `SignInUiState.showsScreen` is true:

| Phase | What shows |
|---|---|
| `Starting`, until the token store answers | The app's placeholder, so a signed-in device never flashes Sign in |
| `SignedOut` | Sign in, with a message above the button after an attempt that failed |
| `SigningIn` | Sign in, with "Signing in" and a spinner on the button |
| `Locked` | Sign in, with the locked panel in the button's place |
| `SignedIn` | The app |

The token store alone says whether the device is signed in. A sign-in that
worked shows when the store holds its pair, and a sign-out anywhere, a
refused refresh included, shows Sign in again.

The design has no artboard for the message, the signing-in button, the locked
panel or the tablet, so those follow the iOS app's Sign in screen. On a
window wider than the column the content is centred in a column 480 dp wide,
640 dp from a font scale of 1.5.

## Signing in

A press of Sign in runs `OAuthFlow.signIn` in `core:auth`, in the iOS app's
order:

1. **The approval key.** `KeystoreApprovalKeyMaker` makes it before anything
   opens (see below). A device with no screen lock stops here: the screen says
   to set one, and no browser opens. So does a device on Android 9 or 10 with
   no fingerprint or face set up, which is told to add one.
2. **The authorize page.** `OAuthAttempt.start` makes the PKCE pair and the
   `state`, and the flow waits on the callback before the page is asked for.
   `MainActivity` opens the URL with `AppAuthBrowser`: AppAuth picks the
   person's browser, the default one first, and the page opens in a Custom Tab
   where that browser offers one and in the browser itself otherwise, so it
   has the person's web session, company sign-in and two-step check. It never
   opens in a WebView. AppAuth does nothing else: its own redirect activities
   are removed from the manifest, since they would register a custom scheme
   in the release build. `core:auth`'s own test APK merges AppAuth's manifest
   too, so `core/auth/src/androidTest/AndroidManifest.xml` removes the same
   two activities; without it that APK does not build, since no build sets
   the scheme placeholder they name.
3. **The callback.** `OAuthCallbackActivity` hands it to `SignInCallbacks`
   (see [The callback](#the-callback)).
4. **The exchange.** `ApiTokenExchange` in `core:network` sends the code once
   to `/oauth/token` through the app's one API client, with the PKCE
   verifier, the same `redirect_uri` the authorize page got, `platform`,
   `device_class`, the device details and `approval_public_key`. A redirect
   the contract does not list is not sent, so no code is spent on it.
5. **The pair.** `TokenStore.save` keeps it, and the store's `signedIn` flow
   takes the screen away.

How an attempt can end:

| What happened | What the screen shows |
|---|---|
| Cancel on the authorize page (`error=access_denied`), or the browser closed with no callback | Sign in, with no message |
| No screen lock | "Set a screen lock on this device first…" |
| Android 9 or 10 with no fingerprint or face set up | "Add a fingerprint or face to this device first…" |
| The exchange could not reach the server | "Couldn't reach Stride…" |
| The server refused the code, the callback carried another error, no browser could open the page, or the pair could not be stored | "Sign-in didn't finish. Try again." |

The app learns that the browser closed from its own lifecycle: after the
browser took the page, the app leaving the front and coming back with no
callback ends the attempt as a cancel. A callback that arrives while the app
is behind the browser ends the wait first, so the return that follows cancels
nothing. A window that never leaves the front, as beside a browser in
multi-window, gets no such signal: the button stays on "Signing in" until the
callback comes or the app is next sent to the back and returned. A stop that
is only a new configuration, as when that window is resized, is not the app
leaving the front, so the sign-in keeps waiting.

New to Stride opens `/users/register` on the server, and the locked panel's
See the plans opens `/pricing`, both in a browser named by package through
`WebFallback`.

## The approval key

`KeystoreApprovalKeyMaker` makes the key the server checks approvals against
(design §6.6): P-256 in the Android Keystore under the alias `stride.approval`,
for signing with SHA-256 only, never exportable, invalidated when a biometric
is enrolled and no screen lock could unlock it. Every use of the key needs the
person, on every Android release the app runs on, and no key is usable for a
time after an unlock. From Android 11 a use asks for a strong biometric or the
screen lock. Android 9 and 10 can ask at every use only for a biometric, so
what the device has set up decides there:

| Android | The device has | The key |
|---|---|---|
| 11 and later | a strong biometric or the screen lock | asks for either at every use |
| 9 and 10 | a strong biometric | asks for the biometric at every use; a new enrolment invalidates it, and the person signs in again |
| 9 and 10 | the screen lock alone | is not made: the device cannot sign in until a fingerprint or face is added |

On Android 9 and 10 the Keystore's only rule for the screen lock is a key that
stays usable for some seconds after any unlock, the lock screen's included,
which would leave asking before each approval to the app's own code. The app
makes no such key and turns the device away instead
(`SystemDeviceSecurity.approvalUnlock` answers `BIOMETRIC_MISSING`, and the
sign-in ends with `SignInError.BIOMETRIC_NOT_SET`). Each sign-in makes a new
key under the one alias, so the public key the server holds is always the
stored key's.

Only the public half leaves the Keystore: the uncompressed point (`0x04`, X,
Y) as unpadded base64url, 87 characters. `ApprovalKey` prints as
`ApprovalKey(redacted)`. The Keystore refuses a key that needs the person on a
device with no screen lock; `SystemDeviceSecurity.hasScreenLock` asks first,
and a refusal after the lock was removed reads as no screen lock too, as one
after the biometric was removed on Android 9 or 10 reads as no biometric.

The app asks for `USE_BIOMETRIC` (and `USE_FINGERPRINT` on Android 9), which
`androidx.biometric` adds to the merged manifest.

## Signing an approval

`ApprovalSigner` in core:auth signs an approval with that key, as the iOS app's
signer does ([ios-approval-signer.md](ios-approval-signer.md)); the server's
side is [api/me_review_approval.md](api/me_review_approval.md). It never makes
or registers a key. `sign` takes the prompt's text from the app, the app's
sign-in and the call that fetches the challenge, and in order:

1. **Opens the key** through `KeystoreApprovalKeySource`. With no key, or one
   the Keystore can no longer use (`KeyPermanentlyInvalidatedException`, or an
   `InvalidKeyException` or `UnrecoverableKeyException` with no transient
   cause), it deletes what is left and runs the sign-in once; that sign-in's
   `OAuthFlow` makes the new key. A key the new sign-in made that still cannot
   be opened ends as `ApprovalFailure.KEY_UNUSABLE`, never a second sign-in. A
   refusal that says nothing about the key fails the approval and keeps the key.
2. **Fetches the challenge** once, after the key opens, and builds the signing
   string from it: `stride-approval-v1`, the nonce, the task id,
   `review_requested_at` or an empty line, and `approve`, joined by a line feed
   with none at the end, in UTF-8. A challenge whose nonce is empty or holds a
   character outside base64url, whose task id is not positive, whose
   `review_requested_at` holds a line break, or whose version or decision is
   another, is refused before the prompt (`INVALID_CHALLENGE`). An error
   fetching the challenge is passed on unchanged.
3. **Asks the person** through `BiometricPromptUnlocker`, a BiometricPrompt over
   a `CryptoObject` holding the key's `Signature`. From Android 11 it offers a
   strong biometric or the screen lock. On Android 9 and 10 it offers the
   biometric and a Cancel button, since the key there asks only for one. A
   closed prompt or a stopped sign-in is `ApprovalOutcome.Cancelled`, never an
   error.
4. **Signs** the string with ECDSA P-256 over SHA-256 and returns the DER
   signature as unpadded base64url in a `SignedApproval`, with the task id, the
   nonce and `review_requested_at` the approve request sends back.

`ApprovalChallenge`, `SignedApproval`, `ApprovalOutcome.Signed` and
`UnlockResult.Unlocked` print as redacted, since they hold the nonce or the
signature. On a device with StrongBox (`FEATURE_STRONGBOX_KEYSTORE`) the
sign-in makes the key there; when StrongBox has no room for it
(`StrongBoxUnavailableException`) it makes the same key in the TEE, which
still asks for the person at every use. Any other refusal fails the sign-in.
`BiometricPromptUnlocker` shows the prompt only while the activity is
started, since BiometricPrompt shows nothing once the activity has saved its
state; a stopped or replaced activity ends the prompt as a cancel.
A prompt that reports success with no `Signature` (`unlockedWith`) fails the
approval as `ApprovalFailure.FAILED`, and an `IllegalStateException` or
`IllegalArgumentException` from the Keystore while opening the key or signing
does too, while a cancel stays a cancel. The same exceptions while deleting an
invalidated key leave it in place, and the one new sign-in makes its
replacement under the same alias.

`ApprovalPrompt` carries the title, an optional subtitle and description (the
design's third line), and the Cancel label Android 9 and 10 show. The signer,
its `ApprovalSigning` interface and its result types are `public`, since the
Review screen's `ApproveFlow` in feature:review uses them
([Android Review](android-review.md#approving)). That flow passes a sign-in
that fails, so a missing or invalidated key ends the approval as refused
rather than leaving the review for a sign-in. The app's `ActivityUnlocker`
shows the prompt over the activity on screen, which `MainActivity` attaches
as it is made and detaches as it goes.

The design's `AndroidApprove` artboard draws Use PIN and Cancel together. The
system draws the real prompt, and BiometricPrompt refuses an app's Cancel
button beside the screen lock, so from Android 11 the prompt offers the screen
lock with the system's own Cancel (on API 37 a PIN pad), and on Android 9 and
10 it offers the app's Cancel and no screen lock. The user approved this
departure, and the board carries the "as built" note
`android-approve-w2841` (the user, 2026-12-16).

## The device details

`ThisDevice.details` reads what the server records about the device, and
`DeviceDetails.of` makes each field one the server takes, by the iOS app's
rule. The name is the one the person gave the device
(`Settings.Global.DEVICE_NAME`), without its control, direction and other
invisible format characters, keeping the joiners and tags emoji are written
with; a name with nothing that shows, one of variation selectors alone
included, is sent as the model, and a model like that as "Android". Every field is cut to 255 code points without splitting a
character. The device class is tablet from a smallest width of 600 dp.

## The plan

After every sign-in, and at launch on a device already signed in,
`ApiAppAccess` asks `GET /api/me`. `app_unlocked: false` shows the locked
panel on the Sign in screen, and the app asks again each time it returns to
the front, so a person who joins an Organization gets in without signing in
again. When `/api/me` cannot be reached or read, the app stays signed in and
asks again on the next return; a person already locked stays locked.

## The stub sign-in

A debug build signs in without a server when it is launched with the
`stride.stubSignIn` extra, as the iOS app does with `-StrideStubSignIn`:

```bash
adb shell am start -n com.stridelikeaboss.app/.MainActivity --es stride.stubSignIn allow
```

| Mode | What it does |
|---|---|
| `allow` | The web allows the device, and the plan includes the app |
| `cancel` | The person presses Cancel on the authorize page |
| `locked` | The web allows the device, and the plan does not include the app |
| `offline` | The token exchange cannot reach the server |
| `waiting` | The person is still on the authorize page, so the screen stays on Signing in |
| `large` | As `allow`, with the first review a large change, which a tablet may approve and a phone may not |
| `nomatch` | As `allow`, with a first approval whose prompt closes without a match; the next one is signed |

`StubSignIn` in `app/src/debug` runs the real view model and `OAuthFlow` with
a browser that answers at once (or, for `waiting`, not at all), the shared
fixtures for a server and a store in memory, so nothing leaves the device and
nothing is kept. Sign out of this device in Settings empties that store, which
returns to Sign in ([Android Settings](android-settings.md)). The stub's key
maker suspends once, as the Keystore's does on its own
dispatcher, so the page opens after the press has returned. A release build
has no such source set and ignores the extra. A stub sign-in opens on the shell; the
`stride.stubNotify` extra shows the notifications prompt first
([Android Push Registration](android-push-registration.md#seeing-and-testing-it)).

## The redirect

The Android app sends the claimed HTTPS redirect from its first release
(W2966), as the iOS app does from iOS 17.4:

| Build and server | Redirect URI |
|---|---|
| Any build, an `https` server | `https://<server host>/oauth/callback` |
| A debug build, an `http` server on `localhost`, `127.0.0.1` or `10.0.2.2` | `com.stridelikeaboss.app:/oauth/callback` |

A local server cannot use the HTTPS redirect: the server builds it from its own
URL, and Android cannot verify an App Link for a local host. So a debug build
pointed at a local server sends the private-use scheme, which the server still
accepts. A release build never sends it and does not register it.

A debug build pointed at an `https` server other than the local one, the
review app or production, still sends the HTTPS redirect: the scheme is chosen
by the server, never by build type alone. The app's App Link filters name only
`www.stridelikeaboss.com`, and a debug-signed build is not in the published
`assetlinks.json`, so on Android 12 and later the callback to production opens
in the browser rather than the app (Android 9 to 11 may ask which app opens
it); a callback to a review app always opens in the browser, since the app has
no filter for that host. Sign in to a review app or production from a debug build only to
check the browser side, and use a local server to check the app side.

`OAuthRedirect.forServer` in `core:auth` makes the choice from a `ServerConfig`,
and `OAuthAttempt` keeps it for the whole attempt: the authorize page and the
token exchange get the same `redirect_uri`, since the server binds the code to
it.

## The server URL

`BuildConfig.STRIDE_SERVER_URL` names the server. A release build always uses
`https://www.stridelikeaboss.com`. A debug build uses `http://10.0.2.2:4000`,
the Mac's port 4000 seen from the emulator, unless Gradle is given another:

```bash
./gradlew installDebug -Pstride.serverUrl=http://localhost:4000
```

`ServerConfig.parse` refuses a URL that is not `https` with no port, or `http`
to one of the three local hosts (`localhost`, `127.0.0.1`, `10.0.2.2`) with a
port from 1 to 65535 in a debug build, and a URL with a user, a path, a query
or a fragment. The debug build checks `stride.serverUrl` by the same rules, so
a mistyped one, or a LAN address for a physical phone, fails the build rather
than the first sign-in. A physical device reaches the Mac's server through
`adb reverse tcp:4000 tcp:4000` and `-Pstride.serverUrl=http://localhost:4000`,
which keeps the server on `127.0.0.1`.

## Each attempt

`OAuthAttempt.start` makes a new PKCE verifier and `state` for each press of
Sign in: 32 random bytes each from `SecureRandom`, unpadded base64url. The
challenge is the S256 of the verifier. `authorizeUrl` builds the authorize
page's URL with `client_id=stride-android` and every value percent-encoded
except letters, digits and `-._~`. The verifier never appears in it.

## The callback

`OAuthCallbackActivity` receives the callback. It has no screen: it hands the
link to `SignInCallbacks` and finishes. It never logs the link, which carries
the code and the state.

| Build | Intent filters |
|---|---|
| Release (`src/main`) | `https://www.stridelikeaboss.com/oauth/callback`, exact path, `android:autoVerify="true"` |
| Debug (`src/debug` adds) | the `com.stridelikeaboss.app` scheme |

The app's other pages open through `LinkActivity`'s own verified filter
([Android App Shell](android-app-shell.md#taps-from-outside)).

The HTTPS filter is a verified App Link: Android gives it to this app alone,
once the host's `assetlinks.json` lists the app's signing certificate
([universal links](universal-links.md)). Until it does, Android 12 and later
open the link in the browser; Android 9 to 11 may ask which app should open it,
and another app that claims the same link can be offered. A code that reaches
another app is still useless without the attempt's PKCE verifier, which never
leaves this one.

`OAuthAttempt.check` reads a callback the way the iOS app does, in this order:

1. The scheme, host and path match the attempt's redirect exactly: no port
   (not even `:443`), no user (not even an empty one), no trailing slash and
   no other host, and no authority at all on the scheme redirect (not even an
   empty one, as in `com.stridelikeaboss.app:///oauth/callback`). The raw
   text is compared, never a normalised URL.
2. A query item counts only when it appears once.
3. The `state` equals the attempt's, before anything else is read.
4. `error=access_denied` is a cancel; any other error is a failure.
5. There is one `code`, not empty.

`CallbackResult.Code` prints as `Code(redacted)`.

## A callback with no sign-in waiting

At most one attempt waits. A new attempt replaces the waiting one, which is
told `Cancelled` so a caller suspended on it resumes, and `cancel(attempt)`
stops only that attempt waiting, so a late cancel from an earlier press cannot
end a newer one. An end no callback brings, the browser closed or no browser
to open the page, goes to whichever attempt waits (`end`), and changes nothing
once a callback was taken. A callback is handed to the waiting attempt once, and only when it is to the
attempt's redirect with the attempt's `state` (`OAuthAttempt.owns`). The
callback activity is exported, so any app on the device can send it a made-up
callback; one the attempt does not own leaves the attempt waiting and is
treated as below, so it can neither cancel nor use up a real sign-in.

When a callback reaches the app with no sign-in waiting, it is a Stride page
the app has no screen for. The iOS app opens such a page on the web with
`web=1`, and its association file excludes `web=1` links so they stay in the
browser. An Android intent filter cannot exclude a query, so a plain link would
come straight back to the app. `WebFallback` opens the page with `web=1` in a
browser it names by package: the default browser when there is one, otherwise
the first that opens web pages, never this app; with no browser installed the
app opens instead (`CallbackNavigation`). A link that is not a page on the
server's host opens the app.

## Tests

| What | Where |
|---|---|
| The challenge, the authorize URL, the redirect choice, the callback checks, the waiting attempt | `core/auth/src/test` (JVM) |
| The flow's order and every way it ends, the device name, the key's parameters and public key encoding, the screen lock and biometric checks, the browser choice | `core/auth/src/test` (`OAuthFlowTest`, `DeviceNameTest`, `ApprovalKeySpecTest`, `KeystoreApprovalKeyMakerTest`, `ApprovalPublicKeyTest`, `SystemDeviceSecurityTest`, `AppAuthBrowserTest`, `AppAuthBrowserFinderTest`) |
| The exchange's request and failures, and `/api/me`'s answers, a 200 with no body among them | `core/network/src/test` (`ApiTokenExchangeTest`, `ApiAppAccessTest`, `ApiFailureTest`, `ApiClientTest`) |
| What the screen shows after each event, and which phase shows which part | `app/src/test/.../signin/SignInViewModelTest.kt`, over the real `OAuthFlow` with fakes, and `SignInUiStateTest.kt` |
| The device details the app sends | `app/src/test/.../signin/ThisDeviceTest.kt` (Robolectric) |
| The screen's text, bold spans, buttons and TalkBack checks, and each state's look in both themes, at 200% in German, on the phone and the tablet | `app/src/test/.../signin/SignInScreenTest.kt`, `MarkedTextTest.kt` and `SignInScreenshotTest.kt` (Robolectric) |
| Which of Sign in, the locked panel and the app the root shows | `app/src/test/.../StrideAppTest.kt` (Robolectric) |
| The key in a real Keystore | `core/auth/src/androidTest/.../KeystoreApprovalKeyTest.kt` (emulator; it sets a PIN and clears it) |
| The signing string, its refusals, the signature's encoding, the one sign-in for a missing or invalidated key, the cancels and the prompt for each release | `core/auth/src/test/.../ApprovalSignerTest.kt` (Robolectric, with a software P-256 key and a fake prompt) |
| A signature from the Keystore key a sign-in made, after the person presses the PIN on the real prompt's pad, and a cancel closing the prompt | `core/auth/src/androidTest/.../ApprovalKeyTest.kt` (emulator, Android 11 and later) |
| The stub sign-in's allow, cancel, locked and offline modes in the installed app | `app/src/androidTest/.../signin/SignInTest.kt` (emulator) |
| The merged release manifest has no custom scheme, one verified filter for the callback, no AppAuth activity and only the permissions the test lists: network, biometric, notifications, Firebase's two (receiving a push and staying awake to hand it over), WorkManager's for work in the foreground and `androidx.core`'s own for the app's receivers | `app/src/test/.../ReleaseManifestTest.kt`, which reads the manifest the app convention plugin hands it |
| The callback activity and the browser choice | `app/src/test/.../auth/OAuthCallbackActivityTest.kt` (Robolectric) |
| What the activity does with a web page the screen asks for: a browser named by package, nothing with no browser, and no crash when the browser has gone; and, with the browser open, that a new configuration keeps the sign-in waiting while leaving the front and coming back shows Sign in again | `app/src/test/.../MainActivityTest.kt` (Robolectric, through the stub sign-in) |
| Which links the installed debug app answers, and that no callback look-alike and no page the app does not claim opens it | `app/src/androidTest/.../auth/OAuthCallbackFilterTest.kt` and `OAuthCallbackOtherPagesTest.kt` (emulator) |
| The manifests, the contract's values, and that only debug sources hold or provide the stub sign-in, without Gradle | `test/kanban/mobile/android_project_test.exs` |

Checking that the App Link verifies needs a build signed with a listed
certificate on a device: run `adb shell pm get-app-links com.stridelikeaboss.app`
and look for `www.stridelikeaboss.com: verified`. A sign-in through a real
company sign-in and two-step check needs the same build and a real account, so
no test here makes one.
