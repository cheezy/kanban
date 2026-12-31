# Universal Links and App Links

A link to a Stride page opens the Stride app instead of the browser when the
phone has the app installed and the page is one the app shows. iOS calls these
universal links and Android calls them App Links. Both work only when this site
publishes a file saying which app may handle its links. Stride serves both
files (W2764, design §6.20 in
[NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md)):

| Path | For | Content |
|---|---|---|
| `/.well-known/apple-app-site-association` | iOS | `applinks.details`, with the app id and the paths that open the app, and `webcredentials.apps`, with the same app id |
| `/.well-known/assetlinks.json` | Android | One `handle_all_urls` statement, with the package name and certificate fingerprints |

Both are public JSON (`application/json`), served to anyone without signing in.
They go through the router's `:well_known` pipeline next to the audit signing
keys, which fetches no session, sets no cookie, checks no CSRF token and never
redirects. Apple and Google refuse a file behind a redirect, so these routes
must never move to the `:browser` pipeline. The Apple file has no extension.
Both send `cache-control: public, max-age=3600`.

`KanbanWeb.AppLinksController` builds both files.

## Which links open the app

Only these seven pages open the app. Every other link stays in the browser.

| Page | Path |
|---|---|
| Review queue | `/review` |
| Agents | `/agents` |
| Board | `/boards/:id` |
| Goal | `/boards/:id/goals/:goal_id` |
| Task | `/boards/:id/tasks/:task_id/edit` |
| Target | `/targets/:id` |
| Sign-in callback | `/oauth/callback` |

The sign-in callback is the claimed HTTPS redirect URI of device sign-in
([the two redirect URIs](api/oauth.md#the-two-redirect-uris)). Listing it lets
the redirect that carries the authorization code open the app, so no other app
on the phone can take the code. When the link opens in a browser instead, the
page there only asks the person to open the app and start signing in again
([GET /oauth/callback](api/oauth.md#get-oauthcallback)). Its query string, the
code and the state, does not change which entry matches.

The Apple file also names the app under `webcredentials`, and the app's
entitlements claim `webcredentials:www.stridelikeaboss.com` beside
`applinks:`. From iOS 17.4 the app's sign-in session waits on the HTTPS
callback itself, and iOS gives it that callback only when the host is
associated with the app as a web credentials domain (W2965,
[iOS sign-in](ios-sign-in.md)). With no app configured, `webcredentials.apps`
is empty, as `applinks.details` is.

The Apple file lists them as `components`, which Apple reads in order, where
the first pattern that matches decides. In a pattern `*` matches any run of
characters, `/` included, and `?` exactly one. So `/boards/?*` on its own
would also match `/boards/new` and `/boards/7/settings`. Each wildcard is
therefore preceded by `exclude` entries for the routes it would otherwise
catch, and no entry is a bare `*`. The controller test reads the served list
and checks it against every GET route in the router, so a new route that
one of the patterns would catch fails that test until the list excludes it.

A page the app itself opens on the web, such as a review too large to approve
on a phone, a task, goal or board the app can no longer show or a target
its owner edits on the web, would otherwise come straight back into the app. The app adds `web=1`
to those links (`StrideWeb` in the iOS app), and the list starts with
`exclude` entries for `/review`, `/agents`, any page on a board (a `*` spans
slashes, so one entry covers the task and goal pages), the target page and the
sign-in callback that match that query item, so such a link stays in the
browser. Every page the app claims needs one: without it a `web=1` link to that
path would go back and forth between the app and iOS. The sign-in callback is
no exception: when it reaches the app outside a sign-in, `Route(url:)` treats
it as a Stride page with no screen and opens it on the web with `web=1`.

The Android file has no paths. An Android app declares the paths it handles in
the intent filters of its own manifest. This file only says which signed app
may handle this host's links.

The Android app claims the same seven pages, in two `android:autoVerify="true"`
filters on `https://www.stridelikeaboss.com`: `/oauth/callback` on
`OAuthCallbackActivity` (W2966) and the six pages on `LinkActivity` (W2856).
Android 12 and later read the manifest's `pathAdvancedPattern`, which tells
`/boards/7` from `/boards/new` and `/boards/7/settings`. Android 9 to 11 skip
those entries, so there a board, goal or target link stays in the browser, and
only the Review queue, Agents and a task open the app.

Android checks this file when the app is installed; on a device,
`adb shell pm get-app-links com.stridelikeaboss.app` shows whether the host
verified, and `adb shell pm verify-app-links --re-verify com.stridelikeaboss.app`
checks again. It verifies only for a build signed with a certificate listed in
`STRIDE_ANDROID_CERT_FINGERPRINTS`; until it does, Android 12 and later open
the link in the browser.

An Android filter cannot exclude a query, so a `web=1` link comes back to the
app, where iOS leaves it in the browser. The app opens such a page, a page a
filter let in that it has no screen for, and a callback that arrives outside a
sign-in, with `web=1` in a browser it names by package, never through a plain
link, so the page does not go back and forth.
[Android App Shell](android-app-shell.md#taps-from-outside) has the route of
each page, and [Android sign-in](android-sign-in.md) the callback.

## Environment variables

`config/runtime.exs` reads these variables in every environment. Each value is
trimmed, and a value that is empty or only whitespace counts as unset. Each
platform is listed only when all of its variables are set; with none set, both
files list no apps.

| Variable | Platform | Value |
|---|---|---|
| `STRIDE_IOS_TEAM_ID` | iOS | The 10-character Apple team id, in capitals |
| `STRIDE_IOS_BUNDLE_ID` | iOS | The iOS app's bundle id, such as `com.example.stride` |
| `STRIDE_ANDROID_PACKAGE` | Android | The Android app's package name |
| `STRIDE_ANDROID_CERT_FINGERPRINTS` | Android | The SHA-256 fingerprints of the app's signing certificates, comma-separated, each as 32 hex pairs joined by colons (`AA:BB:…`). Case does not matter. List the Play app signing certificate and, for builds you install yourself, the upload certificate |

The Apple app id is the team id and the bundle id joined by a dot. The
[check of an iPhone or iPad](api/me_devices.md#check-a-device) uses the same app
id, and refuses every device while the two iOS variables are unset. The
[check of an Android device](android-release.md#7-turn-on-play-integrity) uses
the same package name and fingerprints, and needs both. These cases
stop the boot with an error that names the variable and never prints its
value:

- One of a platform's variables is set without the other.
- A value does not have its shape.

Every value here is public: Apple and Google publish nothing secret in these
files. Never put a signing key, a keystore password or any other secret in
these variables. These are separate from `APNS_TEAM_ID` and `APNS_TOPIC`
([Push Notifications](push-notifications.md)), so links work on a server that
sends no pushes.

In tests, `config/test.exs` sets fake ids for both platforms. In development,
nothing is set, so both files list no apps.

## Checking a deployment

After setting the variables, fetch both files and check the ids:

```bash
curl -i https://<host>/.well-known/apple-app-site-association
curl -i https://<host>/.well-known/assetlinks.json
```

Each answers `200` with `application/json` and no `location` or `set-cookie`
header. Then run each file through its platform's validator: Apple's App
Search API Validation Tool or `swcutil` on a Mac for the Apple file, and
Google's Statement List Generator and Tester for the Android file.
