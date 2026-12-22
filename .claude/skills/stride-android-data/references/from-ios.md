# Stride Android: what the iOS app learned

Each Android piece in Phase 1c has an iOS twin that is built, reviewed and
documented. Read the twin and its doc before building the Android one: the
server behaviour it handles is the same, and so are most of the traps. The
iOS lessons in full are in `.claude/skills/stride-ios-data/` and its
references.

| Android piece | iOS twin | Doc |
|---|---|---|
| `core:network` client, interceptors, 426 | `StrideKit/API/` (`APIClient`), `AppUpdateState` | `mobile/ios/CLAUDE.md` ("Reach the API through `StrideAPI`") |
| `core:auth` token store (`TokenStore`, built in W2827) | `StrideKit/Auth/` (`AuthStore`, `TokenPair`) | `mobile/ios/CLAUDE.md` ("Keep device tokens in `AuthStore`") |
| Sign-in screen and callback | `OAuthAttempt`, `OAuthFlow`, `OAuthRedirect`, `SignInModel` | [docs/ios-sign-in.md](../../../../docs/ios-sign-in.md) |
| Approval key and signing | `StrideKit/Approval/` (`ApprovalSigner`, `ApprovalPayload`) | [docs/ios-approval-signer.md](../../../../docs/ios-approval-signer.md) |
| Room cache | `StrideKit/Cache/` (`Cache`, `CacheKind`) | [docs/ios-cache.md](../../../../docs/ios-cache.md) |
| Live updates (core:network's `LiveChannel`, built in W2835) | `StrideKit/Live/` (`LiveChannel`, `PhoenixConnection`) | [docs/ios-live-channel.md](../../../../docs/ios-live-channel.md), [docs/android-live-channel.md](../../../../docs/android-live-channel.md) |
| FCM registration | `StrideKit/Push/` (`PushRegistration`, `PushTokenMemory`) | [docs/ios-push-registration.md](../../../../docs/ios-push-registration.md) |
| Settings and sign-out | `SettingsModel`, `DeviceSignOut` | [docs/ios-settings.md](../../../../docs/ios-settings.md) |
| Glance widget (`:widget`'s `DecisionsWidgetData` and `DecisionsWidgetLoader`, built in W2858) | `Stride/Widget/` (`DecisionsWidgetContent`) | [docs/ios-widget.md](../../../../docs/ios-widget.md), [docs/android-widget.md](../../../../docs/android-widget.md) |
| Navigation and routes (`:app`'s `RouteTable` and `RouteResolver` over core:push's `RouteKeys`, W2858, and App Links through `LinkActivity`, W2856) | `AppRouter`, `RouteInbox`, `RouteResolver` | [docs/ios-app-shell.md](../../../../docs/ios-app-shell.md), [docs/android-app-shell.md](../../../../docs/android-app-shell.md) |

## The server facts both apps rely on

- Access tokens last an hour; refresh tokens rotate and expire after 30 days
  without use and 90 days after sign-in. **Reusing an old refresh token
  revokes the device**, so a refresh must never run twice for one token.
- An expired device access token answers 401 but does not count toward the
  per-IP failure limit; refresh and revoke are also limited per presented
  token, and a 429 there is uniform for live, revoked and unknown tokens.
- A device token works only on `/api/me/*` and `/api/socket`; the refresh
  token goes only in the body of `/oauth/token` and `/oauth/revoke`.
- `/api/me` responses are `cache-control: private, no-store`.
- The `Idempotency-Key` on an approval lets the app resend once after a
  transport failure; a new tap starts from a new challenge.
- The approval challenge binds the task, `review_requested_at` and the
  decision; the signing string is `Kanban.Reviews.ApprovalSignature`'s five
  lines.

## Traps the iOS app hit, in Android terms

- **Two clients, two refreshes.** iOS keeps one `APIClient`; Android keeps one
  `OkHttpClient` and one `Authenticator` behind a lock. A second client
  anywhere (a widget, a worker) that refreshes is a device revocation waiting
  to happen: give the widget and workers read access only.
- **Signed out versus locked.** iOS's Keychain refuses reads until the first
  unlock; Android's token key needs no user authentication, so a lock-screen
  change keeps it, but a restore arrives without it and the Keystore can stop
  being able to use it. Both are "sign in again", never "crash" and never
  "signed out" shown as an error. Confirmed on Android in W2827: `TokenStore`
  clears what it can't decrypt and reads as signed out.
- **The stale answer.** A list fetched before a sign-out, or a reload that
  fails after a newer one landed, overwrote state on iOS until every screen
  got a request counter and the cache an epoch (W2793, W2797, W2808, W2814).
- **Late answers after a decision.** After an approval, the review is
  forgotten in the cache, and an answer that set out before the decision must
  not bring it back (W2799, W3030).
- **Pushes and links are routes, never actions.** A tap opens a screen after
  the route is checked; it never approves, moves or sends (W2813).
- **Nothing sensitive leaves the app.** iOS prints `TokenPair(redacted)`,
  `SignedApproval` redacted, and never logs a `ClientError`; the Android types
  do the same, and the app has no logging at all.
- **The callback is checked on its raw text (W2966).** iOS compares the
  callback's scheme, host and path with `URLComponents` and refuses a port, a
  user and a trailing slash. On Android, `android.net.Uri` and OkHttp's
  `HttpUrl` drop an empty user and an explicit `:443`, so `core:auth`'s
  `CallbackCheck` uses `java.net.URI`'s `rawAuthority` and `rawPath`.
- **`web=1` cannot be excluded on Android (W2966).** iOS's association file
  excludes `web=1` links, so a callback with no sign-in waiting opens on the
  web. An Android intent filter has no exclude, so `WebFallback` opens the
  marked page in a browser named with `setPackage`.
- **A library can add a scheme (W2966).** AppAuth's `RedirectUriReceiverActivity`
  registers a scheme filter in every build. `ReleaseManifestTest` reads the
  merged release manifest, so the task that adds AppAuth removes that activity
  with `tools:node="remove"` and receives the callback in `OAuthCallbackActivity`.
- **An exported callback activity takes forged callbacks (W2966).** iOS
  receives the callback through `ASWebAuthenticationSession`, which only its
  own browser sheet can answer. Android's callback activity is exported for
  the App Link, so any app can send it an explicit intent. `SignInCallbacks`
  hands a callback to the waiting attempt only when `OAuthAttempt.owns` it
  (redirect and `state`); anything else leaves the attempt waiting.
