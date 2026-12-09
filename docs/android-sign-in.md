# Android Sign-in

This document is for contributors who work on the native Android app in
`mobile/android`. It describes the parts of device sign-in the app has so far:
the redirect it sends, the callback it receives and the checks it makes. The
server's side of the flow is in [Device sign-in: the OAuth flow](api/oauth.md),
and the iOS app's twin is [iOS Sign-in](ios-sign-in.md). The Sign in screen,
the browser tab and the token exchange come with a later task (W2829); they
build on the pieces below.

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
by the server, never by build type alone. The app's App Link filter names only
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
end a newer one. A callback is handed to the waiting attempt once, and only when it is to the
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
| The merged release manifest has no custom scheme and one verified filter | `app/src/test/.../ReleaseManifestTest.kt`, which reads the manifest the app convention plugin hands it |
| The callback activity and the browser choice | `app/src/test/.../auth/OAuthCallbackActivityTest.kt` (Robolectric) |
| Which links the installed debug app answers, and that no other Stride page or callback look-alike opens it | `app/src/androidTest/.../auth/OAuthCallbackFilterTest.kt` and `OAuthCallbackOtherPagesTest.kt` (emulator) |
| The manifests and the contract's values, without Gradle | `test/kanban/mobile/android_project_test.exs` |

Checking that the App Link verifies needs a build signed with a listed
certificate on a device: run `adb shell pm get-app-links com.stridelikeaboss.app`
and look for `www.stridelikeaboss.com: verified`.
