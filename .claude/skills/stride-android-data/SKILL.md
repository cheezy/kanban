---
name: stride-android-data
description: Use with stride-android when a Stride Android change touches core:network, core:auth, core:data or core:push - the generated OpenAPI client, the version header, token refresh and the 426 screen, sign-in with AppAuth and the App Links callback, tokens in DataStore under a Keystore key, the approval key and BiometricPrompt, the Room cache, live updates and FCM - and what the iOS app learned about each.
---

# Stride Android: data, sign-in and the API

Part of the `stride-android` skill, split out by topic. Load `stride-android`
first: it says how a task goes here and names the other topic skills. Read the
checklist every time; `references/from-ios.md` has the iOS app's lessons in
full, each with the iOS type that holds it, so read the iOS code before
building its Android twin. `android-skills:android-data-layer`,
`android-skills:datastore` and `android-skills:kotlin-coroutines` have the
general patterns. The design's sections 7, 9 and 11 are the contract.

## Before you write

**The API client (W2826, W2828)**
- The client is generated in `core:network` by the `stride.android.openapi` convention plugin (openapi-generator 7.28, OkHttp, kotlinx.serialization) from `core/network/openapi.json`, which `mix mobile.api` derives through `Kanban.Mobile.KotlinContract`, into `build/`, never committed (W2826). When the client lacks something or does not compile, change the contract or the derivation, never the generated code; a new generator workaround goes in `StrideApiClient.kt` with its reason.
- Take `StrideApi` (suspend functions over the generated types) in repositories, and `FixtureStrideApi` in their tests and in previews; it is in core:network's debug variant only, with the fixtures as debug Java resources (W2826).
- Expect a response missing a required field to throw kotlinx.serialization's `SerializationException`, and a date with no offset `DateTimeParseException`; the repository maps both to a domain error (W2826).
- Expect a 2xx answer with no body to throw `NullPointerException`: the generated client reads it as null and casts it to the answer's type. `OkHttpStrideApi.call` turns that into a `SerializationException`, which `apiCall` sorts as refused; give a new call that sorts failures a test of an empty 200 through MockWebServer (W2829).
- Keep the generated types inside `core:network` and the repositories; map them to domain models at the repository, so a contract change does not reach a view model.
- Build one `OkHttpClient` and one API client for the process (a Hilt `@Singleton`); two would refresh the same token twice, and the server revokes the device for a reused refresh token (design §7.1).
- Send `X-Stride-App: android/<versionName> (<versionCode>)` on every request through an interceptor (design §7.2).
- Refresh on 401 once through an OkHttp `Authenticator`, serialised by a lock so concurrent 401s share one refresh, and retry the request with the new token; a refused refresh signs the device out, which only the auth store announces.
- On 426, set one app-wide "update required" state with the server's `store_url` when it is a Play Store page and the app's own page otherwise; no view model handles 426.
- Follow no redirect (`followRedirects(false)`), send only to the Stride host, and repeat only reads.
- Build all of it through `ApiClient.create` in core:network (W2828): `AppVersionInterceptor`, `BearerInterceptor`, `UpdateRequiredInterceptor` and `ReadRetryInterceptor` as application interceptors, `RetryAfterStripper` as a network interceptor (OkHttp repeats a 503 with `Retry-After: 0` whatever the method), and `TokenAuthenticator` over `RefreshCoordinator`. The OAuth requests carry no bearer and are never refreshed.
- Run the refresh under one `Mutex`, `NonCancellable`, on its own single-thread dispatcher (`ApiClient`'s "stride-token-refresh" thread), never the client's `io`: a caller cancelled mid-refresh must not leave a rotated pair unsaved, since the server revokes the device for a reused refresh token, and the `runBlocking` bridges below hold `io` threads while they wait, so a refresh queued on `io` deadlocked a one-thread pool (W2828 review).
- On a refused refresh sign out only when the store still holds the refused pair (a sign-in or sign-out during the refresh wins), run every `SessionCleanup` (the `@Multibinds` set; the cache and push stores join it when built; a cleanup that throws, cancellation included, never stops the rest) and clear `TokenStore` up to `RefreshCoordinator.CLEAR_TRIES` (3) times with a short pause between; if it still fails, keep the refused pair in memory so it is never sent again, and try the clear again on each later ask for a pair, rather than deleting the folder (W2828; a clear tried only once left the dead pair stored for good).
- Bridge OkHttp's blocking interceptor and `Authenticator` to suspend code with `runBlocking` and a `// lesson-ok` on the import line too, which `mix android.lessons` flags (W2828); wrap generated calls in `runInterruptible(io)`, and turn the `InterruptedIOException` a cancel causes into the cancellation with `currentCoroutineContext().ensureActive()`.
- Never log a request, a response, a header or an error that holds one: no `HttpLoggingInterceptor` in any build (`stride-android`'s logging lesson)
- Test against `mobile/shared/fixtures/` through OkHttp's `MockWebServer` or a fake call factory, through the same generated decoding. For each call, test every status the contract names (401 with a refused refresh, 403, 404, 409, 422, 426, an empty 2xx) with a body that matches the schema, the ones the screen words alike too; write the status table at planning (W2835 and W2837 each drew this finding in round 1).
- Read a 403 whose body is not `plan_required` as forbidden from the status, since the body may not decode (iOS W2969).

**Sign-in (W2829, W2966)**
- Sign in in a Custom Tab, never a WebView, with PKCE `S256` and a new verifier and `state` for each press, all from `OAuthAttempt`: AppAuth (W2829) only opens the tab on `OAuthAttempt.authorizeUrl`, and makes no second PKCE pair or second `state` check of its own (W2966).
- Wait on the claimed HTTPS callback `https://www.stridelikeaboss.com/oauth/callback` through a verified App Link (`android:autoVerify="true"` on that path only), with the private scheme `com.stridelikeaboss.app:/oauth/callback` only where the HTTPS one cannot work; one attempt keeps one redirect, since the server binds the code to it (iOS `OAuthRedirect`). The server's `assetlinks.json` lists the app only once `STRIDE_ANDROID_PACKAGE` and `STRIDE_ANDROID_CERT_FINGERPRINTS` are set.
- Build on `core:auth`'s `OAuthAttempt`, `OAuthRedirect.forServer` and `SignInCallbacks`, and receive the callback in `OAuthCallbackActivity`; the scheme is registered in `src/debug`'s manifest only, for a debug build against a local `http` server (W2966, `docs/android-sign-in.md`).
- Remove AppAuth's `RedirectUriReceiverActivity` and `AuthorizationManagementActivity` from the merged manifest (`tools:node="remove"`): the first's scheme filter would put the custom scheme back in the release build, and it drops a callback with no sign-in waiting; `ReleaseManifestTest` fails while either is left. A library module whose test APK merges AppAuth (core:auth) removes both in its own `src/androidTest/AndroidManifest.xml`: the test APK does not build without `appAuthRedirectScheme`, which no build sets (W2966, W2829).
- Compare a callback's raw text with `java.net.URI`'s `rawAuthority` and `rawPath`, never `android.net.Uri` or OkHttp's `HttpUrl`, which normalise `:443` and an empty user away (W2966, iOS `OAuthAttempt`).
- Open a `web=1` page in a browser named with `setPackage`: an intent filter cannot exclude a query, so a plain VIEW intent comes back to the verified App Link (W2966).
- Open a page in a Custom Tab (`WebFallback.customTab`) in a browser that serves them, found by querying `CustomTabsService.ACTION_CUSTOM_TABS_CONNECTION`, which Android 11 and later answer only with that action in the manifest's `<queries>`; the default browser first, the plain browser only when none serves them (W2837).
- No task can verify an App Link here: there is no release keystore, and production's `assetlinks.json` lists the app only once `STRIDE_ANDROID_*` are set. When a criterion asks for verification, tell the user at planning so it moves to a follow-up, and test the routing with an instrumented `queryIntentActivities` check, as `OAuthCallbackFilterTest` does (W2966).
- Hand a callback to the waiting attempt only when it owns it (its redirect and its `state`, `OAuthAttempt.owns`): the callback activity is exported, so any app can send a made-up callback, which must not end the real sign-in (W2966).
- Exchange the code once: the server burns a code it refuses.
- Send the device details and the approval public key (uncompressed P-256 point, unpadded base64url, 87 characters) with the exchange; make the key before the browser opens.
- Call `GET /api/me` after every sign-in and at launch; show the locked panel when the plan does not include the app.

**Tokens (W2827)**
- Keep the token pair in core:auth's `TokenStore`: DataStore, encrypted with AES-GCM under a key in the Android Keystore (no user authentication on this key); never in SharedPreferences and never in a backup or a device transfer (`allowBackup` stays false, and the data extraction and backup rules exclude `TokenStore.FOLDER`). Built in W2827.
- Give the pair a `toString()` that prints `TokenPair(redacted)` (W2827).
- Tell a Keystore failure from "signed out": a missing pair is signed out, a key the Keystore lost (a restore) is a sign-in to repeat, not a crash. In `TokenCipher` a failure for good is a `GeneralSecurityException`, which clears the store on a read and fails the save on a write, keeping the stored pair; a Keystore refusal that says nothing about the key is an `IOException`, which keeps the file and fails the call, and `signedIn` fails rather than emit false. `keystoreCall` decides through `keystoreFailure`: `ProviderException`, `IllegalStateException`, `IllegalArgumentException` and any `GeneralSecurityException` with an `android.security.KeyStoreException` whose `isTransientFailure` is true anywhere in its cause chain (API 33 and later, `isTransientKeystoreError`) are "not now"; `loadKeyStore` makes a failed `KeyStore` load "not now" before it gets there, since its `KeyStoreException` (no provider), `NoSuchAlgorithmException` or `CertificateException` would otherwise read as "for good". API 28 to 32 cannot say a refusal is transient: one that surfaces there as an `InvalidKeyException` or `UnrecoverableKeyException` clears the store and asks for a sign-in, while a `ProviderException`, `IllegalStateException` or `IllegalArgumentException` keeps it on every API (W2827).
- Replace a key the Keystore can no longer use when encrypting (`replacesKey`: an `InvalidKeyException` or `UnrecoverableKeyException` with no transient cause), once; never when decrypting, where a lost key clears the store (W2827).
- Expect `clear()` to fail while the Keystore refuses: DataStore reads the file before it writes. Make every caller retry `clear()`, bounded: W2828's refused refresh first, then the sign-out. A decrypt failure sorted "not now" that never passes leaves read, save and clear failing for good; W2828 retries `clear()` three times and then keeps the refused pair in memory, never deleting `TokenStore.FOLDER` behind DataStore's back (W2827 review, W2828).
- Only the app writes the pair; the widget and the messaging service read at most.
- Test the store against a file-backed DataStore in a `TemporaryFolder` on `backgroundScope`, with a fake cipher behind `TokenCipher`; a real Keystore runs only in an instrumented test, which also checks the key's `KeyInfo` (size, mode, no user authentication). Test a check on an `android.security.KeyStoreException` on Robolectric with the real class built through its hidden `(int, String)` constructor, and an older release by setting `Build.VERSION.SDK_INT` with `ReflectionHelpers` (W2827).

**The approval key**
- Make the key in the Keystore through `ApprovalKeySpec`: EC P-256, sign only, `setUserAuthenticationRequired(true)`. On API 30 and later every use asks for a strong biometric or the screen lock (`BIOMETRIC_STRONG or DEVICE_CREDENTIAL`); on 28 and 29, which can ask on every use only for a biometric, `ApprovalKeySpec.of(sdk)` makes a key that asks for one at every use, and a device there with none set up (`DeviceSecurity.approvalUnlock()` answers `BIOMETRIC_MISSING`) is turned away with `SignInError.BIOMETRIC_NOT_SET` before a key is made. Never give a key a validity window (`setUserAuthenticationValidityDurationSeconds`): an unlock of the lock screen opens it too, and the security review grades "user authentication for each use" partial for any device class that has one. The spec asks for invalidation on a new biometric enrolment, and Android invalidates the key only when no screen lock can unlock it (always, for the biometric-only key on 28 and 29). Sign through `BiometricPrompt.CryptoObject` (design §13, W2829).
- Sign only the server's one-time challenge, built from `Kanban.Reviews.ApprovalSignature`'s five lines with no trailing line feed, DER signature in unpadded base64url (iOS W2798).
- A closed prompt is a cancel, never an error; a key that is gone or invalidated is a new sign-in, at most one per approval (iOS W2798, W2799).
- Put the Keystore and BiometricPrompt behind interfaces the app owns, with fakes for tests, and test the error mappings as pure functions.
- Resend an approval only after a transport failure, once, with the same `Idempotency-Key` and body (iOS W2799).
- Approve only while the review's `approvable_here` is true; never compare a size with a limit in the app.

**The cache (W2834)**
- Cache API responses through core:data's `Cache` (Room 2.8, one `cache_entry` row of JSON per response, `stride-cache.db`), each with its fetch time as `Cached.fetchedAt`, which a view model puts in its `UiState` beside the value; each response already has its `CacheKind` and its `CacheKey`, `internal`, as are `forgetReview` and `Connectivity.stateIn`, until code in another module first uses it, when that task makes it `public` (W2834, `docs/android-cache.md`).
- Read `cache.epoch()` before a request and pass it to `store`: a wipe, or a `forgetReview` of that review, after the epoch makes the store throw `Superseded`, so a late answer never stores what was wiped or decided (iOS `Cache.epoch`, W2834).
- Call `forgetReview(taskId)` when a review leaves the person's hands (approved, changes requested, 404, decided elsewhere); it removes the files and scrubs the file, and a scrub that stops short is owed across launches through a marker in `noBackupFilesDir` (iOS W2992, W3030, W2834).
- Run the cache on its own `@CacheDispatcher` (one thread of `Dispatchers.IO`, `DataModule`), never the client's `io`: a refused refresh runs `CacheCleanup`'s wipe while the client's threads wait on that refresh (W2834).
- Reset the file only when it is damaged (`SQLiteDatabaseCorruptException`) or Room cannot vouch for its schema (`IllegalStateException`); any other open failure keeps it and throws `Unavailable` (`openFailure`, W2834).
- Test a corrupt file by throwing `SQLiteDatabaseCorruptException` from a fake open: Android's default error handler deletes a file it finds corrupt as it opens, so garbage bytes alone never reach the app's own reset. Room 2.8's `fallbackToDestructiveMigration` covers a downgrade too; no `OnDowngrade` line is needed (W2834).
- Exclude a new database from backup by name in both rules files with its `-shm` file: Android adds `-journal` and `-wal` to a `database` domain exclude itself, not `-shm` (W2834, `BackupRulesTest`).
- Give a screen that fetches and listens a request counter and a session counter, so a late or failed answer never overwrites a newer one (iOS W2793, W2797).
- Expect an added required field to make an old cached copy fail to decode; make it optional in the contract when an old copy must still show (iOS W3033).
- Never cache a token. Set `FLAG_SECURE` on review screens (design §9.3).

**Live updates and push**
- Open one socket per process carrying `me:inbox` and `me:agents`, with a fresh single-use socket token for each connect; never let a library reconnect by itself, and read a revoke from the next token request failing (iOS W2792; on Android core:network's `LiveChannel`, W2835, `docs/android-live-channel.md`).
- Listen through the `LiveUpdates` interface, which the app binds to `LiveChannel`, from a repository in core:data, as `DecisionRepository` does; leave starting and stopping it to the shell's `LiveLifecycle` calls. `LiveUpdates`, `LiveTopic`, `LiveUpdate` and `LiveState` are `public` since Now first listened (W2835, W2836).
- Give a screen that loads and listens a `NowSession`-style pair the shell calls (`start` when it shows signed in and on a return to the front, `forget` at Sign in), and take its source through `dagger.Lazy`, so a launch that never signs in builds no cache or channel for it (W2836, `docs/android-now.md`).
- Keep one JavaPhoenixClient `Socket` for the process, in `PhoenixSocket` alone: each `Socket` starts a thread pool it never stops. Turn its reconnect off by calling `disconnect()` when it reports a close, with `reconnectAfterMs` and `rejoinAfterMs` at `NEVER_MILLIS` behind it, give it the token through `paramsClosure`, remove every channel when a connection ends, and call it only on the one `stride-live` thread, since it guards none of its state (W2835).
- Read a refused refresh as `SessionException.SignedOut`: on Android the client's authenticator refreshes a 401 first, so a plain 401 from the socket-token request is "ask again", unlike iOS (W2835, `SocketTokenAnswer`).
- Replace what a screen shows with each channel's full state; never merge.
- A push carries no version: `me:inbox` can push a list built before an action committed after the action's answer. Keep what the action took away off pushed lists until a list without it comes or a load answers, and mark nothing offline when the reload after an action's answer fails (W2837, `NowViewModel.movedAway`).
- Send the FCM token only to `PUT /api/me/devices/current`, only when its digest changed; keep only the digest, and forget it on sign-out (iOS W2811, W2814).
- Create one notification channel per event type at first launch; ask `POST_NOTIFICATIONS` (Android 13 and later) only from the Turn on notifications prompt (design §6.2).
- Show in a notification and the widget only what design §9.4 allows; never agent free text, review notes, hook output, code or comments. A push opens the app; never an approve or reply action.
- Open a route from a push or link only after checking it still applies, and compare the session after that check's suspension point (iOS W2813).

**Sign-out**
- Run the device sign-out's steps in order (unregister push, `DELETE /api/me/devices/current`, drop the FCM token, wipe the cache, clear the tokens), the local steps even when the server or the network fails (iOS W2814).

## References

- [references/from-ios.md](references/from-ios.md): the iOS types and docs each line above comes from, and the traps behind them; read before building the Android twin of an iOS piece.

## Keep this skill current

- Add a lesson as one checklist line above, with its task id (and `lesson:<id>` when `mix android.lessons` enforces it), and its story in the reference file, in the same task.
- Correct or delete a line that turned out wrong; mark an iOS lesson as confirmed on Android with the Android task id when a task builds it.
- After editing this skill, load it again with the Skill tool: the project skill gate (`docs/claude-skill-gate.md`) counts only loads made after a skill's SKILL.md last changed.
