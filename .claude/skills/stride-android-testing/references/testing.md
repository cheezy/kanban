# Stride Android: testing in full

The stories and commands behind the `stride-android-testing` checklist.

## The tests that exist (W2825)

| Test | Kind | What it checks |
|---|---|---|
| `app/src/test/.../SmokeTest.kt` | Robolectric | the core modules link into the app and Geist loads; the Hilt application starts with no files, databases or shared preferences and shows `app_name` |
| `app/src/test/.../AppShellScreenshotTest.kt` | Roborazzi | the shell on Now (light, dark, and German at 200%), Settings, the New task sheet, and the tablet's rail (light, dark, German at 200%) (W2833); the Boards destination's first screen, the Boards slot with no pushed board route (W2846) |
| `app/src/test/.../AppShellTest.kt` | Robolectric (Compose) | the shell's bar: four destinations with labels, the selected one in ink and the others in ink-3, the Now badge read as words, the avatar and back buttons at 48 dp, a dispatched navigation bar inset alone below the bar's 80 dp destinations, New task only on Now; the tablet's rail at the board's 88 dp with its icon-only New task, its destinations one selectable group, and the start inset padded once; the sheet (its 18 dp grabber gaps, its title, and Cancel below it at 48 dp directly on a navigation bar inset dispatched to the sheet's dialog window), Settings, and a state that changes after the first frame (NavDisplay keeps an entry's first content) (W2833); under a task, the bar hidden, the title Task and Back to Boards on a task opened from a board (W2845); the Boards destination's first screen is the Boards slot (W2846) |
| `app/src/test/.../AppRouterTest.kt` | JVM | the root's order (Update required, Sign in, blank while checking, the shell), a destination's stack kept across switches, back, the sheet and Settings, and sign-out clearing every destination and bumping the session (W2833); Next after an approval replacing the review with the next one, or going back from it when none is left (W2842); a task pushed over the screen it was opened from, on that destination, titled Task with Back to Boards only from Boards, hiding the bar until the way back, and its route carrying the ids and flags, never the task (W2845); opening Boards from elsewhere shows its first screen, with no board route (W2846) |
| `app/src/test/.../ShellViewModelTest.kt` | JVM (`StandardTestDispatcher` as Main) | the summary loads once when the shell starts showing, again when the app comes back to the front after a stop, not on a second start with no stop between, and not while another root screen shows; its fake counts the loads (W2833); the live channel resumes when the shell shows in front and back in front, stops in the background and at Update required, forgets at Sign in, and stays stopped across a new configuration or a shell shown while away (W2835); Now and the Review queue start with the shell and back in front, and are forgotten at Sign in (W2836, W2838); Next after an approval opens the review the queue names after it (W2842); a task opens over the destination that shows (W2845); the Boards session starts and is forgotten with the shell, and Open Backlog selects Boards and opens that board (W2846) |
| `app/src/test/.../ShellRefreshTest.kt` | Robolectric (Hilt, activity) | through the real activity and the debug stubs, a new configuration loads the summary no second time and a return to the front (`moveToState` CREATED, then RESUMED) loads it again; its own module wraps `DebugSignInModule.stubShell()` with a counting source, and it never names the stub sign-in class, which `android_project_test.exs` keeps to debug sources (W2833) |
| `app/src/test/.../ShellActivityTest.kt` | Robolectric (Hilt, activity) | the real graph through the stub sign-in: the shell after Sign in with the fixture's waiting count on Now's badge, and the selected destination and the New task sheet kept across a new configuration (W2833); a Review card on Now opening its review over Now and a Ready card opening Boards (W2836) |
| `app/src/androidTest/.../ShellTest.kt` | instrumented (ATF) | signs in through the stub and opens each destination, with its label read by TalkBack and its heading shown (W2833) |
| `core/network/src/test/.../live/LiveChannelTest.kt` | JVM (`StandardTestDispatcher`, virtual time) | `LiveChannel` against a fake `LiveConnector` (whose joins before `Opened` land in `early`, which no server sees): joins once the socket opens and delivery, one socket and one shared join, a channel kept while one listener stays and its state dropped when the last leaves, the newest state for a new listener, undecodable and unlistened pushes dropped, the reconnect with a new token after a drop, a refused join or a closed channel, sign-out on a refused refresh, unavailable on 403 and 426, the 1, 2, 5, 10, 30 s back-off and its start over only when every channel joined (a channel listened to again must join again) or on a resume, `stop`, `resume` and `forget`, and the state's order; a small collector stands in for Turbine's `testIn`, which needs a `TurbineContext` (W2835) |
| `core/network/src/test/.../live/PhoenixSocketTest.kt` | JVM (MockWebServer WebSocket) | JavaPhoenixClient against a server that answers as Phoenix does: the URL with the token and `vsn`, a refused connect and a closed socket end the connection, the library's own reconnect and rejoin never run, joins, refused and timed-out joins, pushes, closed channels, no rejoin of an old connection's channels, no join sent after a connection ends, and an old connection's second close or late open (a response delayed with `headersDelay`) leaving the new one alone (W2835), an open that arrives after the connection closed sending nothing (W2837) |
| `core/network/src/test/.../live/LiveChannelCreateTest.kt` | JVM (MockWebServer) | the channel `LiveChannel.create` builds: the socket's `/api/socket/websocket` path and token from an origin with a trailing slash, no `Authorization` header on the upgrade, no redirect followed, and a daemon `stride-live` thread (W2835) |
| `core/network/src/test/.../live/SocketTokenAnswerFailureTest.kt` | JVM (Parameterized) | each failure of the socket-token request as its answer, one row each, in a file named for its class so the break-it script finds its rows (W2835) |
| `core/network/src/test/.../live/SocketTokenAnswerTest.kt` | JVM | a token's answer, its redacted `toString`, and a cancellation passed through (W2835) |
| `core/network/src/test/.../live/SocketTokenAnswerApiTest.kt` | JVM (MockWebServer) | each answer the contract names for `POST /api/me/socket_token` through the real `ApiClient.create`: a 201 token, an empty 201 as a failure, a 403 `plan_required` and a 426 as unavailable (the 426 setting Update required), a refused refresh as signed out, and a 400, a 406, a 401 after a good refresh and a 429 (sent once) as failures (W2835) |
| `core/network/src/test/.../live/LiveUpdateTest.kt` | JVM | each channel's push decodes to the fixture's own values (the decisions' ids, the agents' names and the goal's identifier) with the client's JSON, and a push of the wrong shape, not JSON, or with a date with no offset is dropped (W2835) |
| `core/network/src/test/.../ApiShellSummaryTest.kt` | JVM | the shell summary, the person's name and the decisions waiting on them, read through `FixtureStrideApi`; either half the server cannot give left null while the other is kept (W2833) |
| `app/src/androidTest/.../LaunchTest.kt` | instrumented | the installed app launches signed out, on its real token store, and shows Sign in (W2829) |
| `app/src/test/.../ReleaseManifestTest.kt` | JVM | the merged release manifest registers no custom scheme, a library's included, and its one verified filter is the OAuth callback's HTTPS path (W2966); no AppAuth activity is left, and it asks for the network and biometric permissions only (W2829) |
| `app/src/test/.../auth/OAuthCallbackActivityTest.kt` | Robolectric | each route the callback activity takes, the browser pick, the no-browser fallback, and that it keeps the app in Recents (W2966) |
| `app/src/androidTest/.../auth/OAuthCallbackFilterTest.kt`, `OAuthCallbackOtherPagesTest.kt` | instrumented | the device resolves the HTTPS callback (and in a debug build the scheme) to the callback activity, and no other Stride page (W2966) |
| `core/auth/src/test/...` | JVM | the OAuth attempt, the callback check and its refusals (Parameterized), the redirect choice, the server URL rules and the waiting sign-in (W2966) |
| `core/auth/src/test/.../TokenStoreTest.kt` | JVM | the token store over a temporary file and a fake cipher: save, rotate (and two at once), clear, signed out, a store cleared when it can't be decrypted or parsed, a Keystore refusal and a disk error that keep the file and fail the call (a clear included), and `signedIn` (W2827) |
| `core/auth/src/test/.../KeystoreFailureTest.kt`, `KeystoreCallTest.kt`, `KeyReplacementTest.kt`, `KeystoreLoadTest.kt` | JVM (Parameterized) | how each Keystore failure is sorted into "not now" (keep the file) or "for good" (clear it), what leaves a Keystore call (a cancellation leaves as itself), when encrypting replaces the key, and that a failed `KeyStore` load is "not now"; `PassingRefusal` stands in for a transient `android.security.KeyStoreException` (W2827) |
| `core/auth/src/test/.../TransientKeystoreErrorTest.kt` | JVM (Robolectric, SDK 34) | `isTransientKeystoreError` on a real `android.security.KeyStoreException` made through its hidden constructor (KeyMint's `SECURE_HW_BUSY`, -48, is transient; Keystore's `KEY_NOT_FOUND`, 7, is not), and with `Build.VERSION.SDK_INT` set to 32 through `ReflectionHelpers` (W2827) |
| `core/auth/src/androidTest/.../KeystoreCipherTest.kt` | instrumented | the real Keystore cipher: the key's `KeyInfo` (AES-256, GCM, no padding, encrypt and decrypt, no user authentication), a round trip, a fresh IV, a changed byte, a truncated file cleared, a lost key not replaced, an unusable key replaced, a restored store without its key read as signed out, and `TokenStore.create` writing only ciphertext to `files/auth/` (W2827) |
| `app/src/test/.../BackupRulesTest.kt` | Robolectric | the data extraction rules (cloud backup, device transfer) and the backup rules exclude `files/auth/` (W2827) and the cache's database with its `-shm` file (W2834); `ReleaseManifestTest` checks the merged manifest names both and keeps `allowBackup` false (W2827) |
| `core/data/src/test/.../CacheTest.kt`, `CacheLimitTest.kt`, `CacheFakes.kt` | Robolectric | the cache on a real database file through `CacheRule` (four threads, a fixed clock): a response and its fetch time, the limit of 20 and eviction with children, a file only beside its review, files of an older version dropped, forgetting a review, stores refused after a wipe or a forget, entries that no longer decode (a bad date included), and a store queued behind a wipe refused (each call started `CoroutineStart.UNDISPATCHED`, so they queue on the cache's lock in a known order); each kind's limit, written out rather than read from `CacheKind` (Parameterized) (W2834) |
| `core/data/src/test/.../CacheRecoveryTest.kt`, `OpenFailureTest.kt`, `StoreScrubTest.kt` | Robolectric | a damaged, foreign or newer file reset (a newer file's own tables dropped, read from `sqlite_master`) and an unopenable one kept; an open cancelled passed on, never read as a damaged file; a wipe that cannot delete clearing and scrubbing, and one that can do neither owing a scrub; no byte of a forgotten, undecodable or older-version review left in the file or its log; a scrub owed across a relaunch and with no marker; which open failures reset; a rebuild that clears rows a connection without `secure_delete` deleted, and a scrub held short by another connection. A call expected to pass goes through `succeeds { }` in `CacheFakes.kt`, since a refusal thrown on the cache's thread carries no line of the test and the break-it script refuses it (W2834) |
| `core/data/src/test/.../CacheSessionTest.kt`, `ConnectivityTest.kt` | Robolectric | the refused-refresh cleanup, the sign-in wipe (a failed wipe saves nothing) and the wipe on reading signed out (a failed one still says signed out); online and offline from Robolectric's `ConnectivityManager` shadow, each change once, the callback unregistered when collection stops, and the state flow still listening just under `STOP_AFTER_MILLIS` after its last collector stops (virtual time on `backgroundScope`) (W2834), and `online` as a Boolean (W2836) |
| `test/kanban/mobile/android_project_test.exs` | ExUnit | modules, core-only dependencies, exact pins, the wrapper checksum, SDK levels, the tolerance, CI's emulator and retry, permissions, network security; the one verified callback filter, the debug-only scheme, the contract's redirect and client values, and the three local-host lists (W2966); AppAuth's two activities removed from the main manifest, no build file setting `appAuthRedirectScheme`, the stub sign-in named in debug sources only, and nothing outside debug and test sources providing or building a stub sign-in source (W2829) or the shell's stub summary source, one test each (W2833); only core:network names the generated APIs and infrastructure, and the fake and its fixtures are debug-only (W2826); only `PhoenixSocket` names `org.phoenixframework`, only core:network takes JavaPhoenixClient, as `implementation`, and in no `api` configuration, one test each (W2835) |
| `core/network/src/test/...` | JVM | every shared fixture decodes and encodes back, through `FixtureStrideApi` and through the generated APIs' own methods (Parameterized); unknown enum values and fields, nulls, a missing required field, dates, error bodies, the fake's misspelt keys, and `StrideApi` against core:network's `openapi.json` (W2826) |
| `core/network/src/test/.../ApiClientTest.kt` | JVM (MockWebServer) | the client end to end: the version header, one refresh and one retry on a 401, parallel 401s sharing one refresh, a refused refresh signing out (cleanups and store), a 426 on a request and on the refresh, a read repeated once while the server restarts and a write never, no redirect followed (W2828); a 200 with no body is a body that does not decode, which leaves the plan question unknown and fails a token exchange (W2829) |
| `core/network/src/test/.../RefreshCoordinatorTest.kt`, `RefreshOutcomeTest.kt`, `SessionFakes.kt` | JVM | the refresh under its lock: two callers share one refresh, a token already replaced is not refreshed again, a cancelled caller still stores the pair, a store failure fails without a sign-out, a sign-in or sign-out during the refresh wins, the bounded clear and the refused pair kept in memory; `FakeSessionTokens` suspends on read and rotate so a missing lock shows (W2828) |
| `core/network/src/test/.../UpdateRequiredInterceptorTest.kt`, `AppUpdateStateTest.kt`, `ReadRetryInterceptorTest.kt`, `AppVersionTest.kt` | JVM (Parameterized) | which answers set Update required and with which link, the first 426 kept, which requests are repeated, and the header's text (W2828) |
| `app/src/test/.../AppViewModelTest.kt` | JVM (Turbine) | the root's state follows `AppUpdateState`, a refusal before the root starts included (W2828) |
| `app/src/test/.../StrideAppTest.kt`, `update/UpdateRequiredTest.kt`, `update/UpdateRequiredWidthTest.kt`, `update/OpenStoreTest.kt` | Robolectric (Compose, ATF) | the root swaps to Update required, its heading, message and Google Play button (never the App Store text), the store link check (Parameterized), the width at large font scales, and the intent the button sends (W2828); `StrideAppTest` also has the root's sign-in states: the shell when signed in, nothing before the token store or the plan check answers (W2833), Sign in when signed out, the locked panel in the app's place, and Update required over Sign in too (W2829) |
| `app/src/test/.../update/UpdateRequiredScreenshotTest.kt` | Roborazzi | Update required on the phone and the tablet, light and dark, at 100% and 200% in German (W2828) |
| `app/src/test/.../AppGraphTest.kt` | Robolectric (Hilt) | the app's real graph with the server, the tokens and the sign-in store (signed out, W2829) replaced: a 426 the injected client receives shows Update required in the running activity, so both share one `AppUpdateState` (W2828); a refused refresh through the real client wipes the injected cache, and the cache runs while every client thread is busy (W2834); the `LiveLifecycle` the graph gives is its one `LiveChannel` (W2835) |
| `app/src/test/.../auth/AuthModuleTest.kt` | Robolectric | the sign-in store `AuthModule` gives the app empties the cache before it saves a pair, which `AppGraphTest` cannot show since it replaces that store (W2834) |
| `core/auth/src/test/.../OAuthFlowTest.kt`, `SignInCallbacksTest.kt`, `SignInFakes.kt` | JVM | one sign-in from the key to the stored pair: the key made before the page opens, one redirect at authorize and exchange, the verifier the challenge came from, a new verifier and state each attempt, no page without a screen lock, `access_denied` and a closed browser as a cancel, another state's callback left waiting, a refused code sent once, a network error, a store that cannot save, no browser, and a cancelled sign-in that stops waiting; the awaited attempt and an end with no callback in `SignInCallbacks` (W2829) |
| `core/auth/src/test/.../AppAuthBrowserTest.kt`, `AppAuthBrowserFinderTest.kt` | Robolectric | AppAuth's browser choice over packages installed in Robolectric's package manager, and the intent sent: a Custom Tab or the page itself, named by package, nothing with no browser or one that went (W2829) |
| `core/auth/src/test/.../ApprovalKeySpecTest.kt`, `ApprovalPublicKeyTest.kt`, `KeystoreApprovalKeyMakerTest.kt`, `SystemDeviceSecurityTest.kt` | JVM and Robolectric | the approval key's spec (P-256, sign only, the person at every use from API 30; on 28 and 29 the biometric at every use with no time window; invalidation asked for on a new biometric enrolment), the public key's encoding (the uncompressed point, 87 characters of unpadded base64url, a padded and a sign-byte coordinate), how each Keystore refusal is sorted with a fake generator, that a device on Android 9 or 10 with no biometric gets no key, the redacted `toString`, and what the device says of its screen lock and biometric on each side of Android 11 (W2829) |
| `core/auth/src/test/.../KeystoreKeyGeneratorTest.kt` | Robolectric | the specs the approval key's generator hands the Keystore, read through a recording `AndroidKeyStore` provider the test adds, since Robolectric has none: StrongBox first on a device with it, the same spec outside it after `StrongBoxUnavailableException`, and none asked on a device without it (W2841) |
| `core/auth/src/test/.../BiometricPromptUnlockerTest.kt` | Robolectric | the real `BiometricPromptUnlocker` on a `FragmentActivity`: a stopped or destroyed activity ends the unlock as a cancel, and a paused one that is still started shows the prompt (W2841) |
| `core/auth/src/test/.../DeviceNameTest.kt` | Robolectric | the device name sent: the person's name cut to 255 code points and never inside a character, without control or invisible format characters, the joiners emoji and Persian are written with kept; the model, then the product's name, when the name shows nothing (joiners or any range of variation selectors alone); and a heart that keeps its selector (W2829) |
| `core/auth/src/androidTest/.../KeystoreApprovalKeyTest.kt` | instrumented | the approval key in the device's Keystore, with a PIN set through `locksettings` and cleared after: its `KeyInfo`, the public key sent is the stored key's point, a new sign-in replaces the key, a device with no screen lock gets none, and what `SystemDeviceSecurity` reads (W2829) |
| `core/auth/src/test/.../ApprovalSignerTest.kt` | Robolectric | the approval signer with a software P-256 key and a fake prompt: the shared fixture's five-line signing string with no trailing line feed (the fixture's path reaches the test as the system property `stride.approvalChallengeFixture`), the unpadded base64url DER signature verified with the public half, one sign-in for a missing or invalidated key and none for a second, a cancelled prompt or sign-in as a cancel, each challenge refusal before the prompt, how each Keystore failure opens the key, each BiometricPrompt error code, a success with no signature (`unlockedWith`), a Keystore `IllegalStateException` or `IllegalArgumentException` while signing as a failure while a cancel stays a cancel, and while deleting as a key left for the new sign-in, the prompt on each side of Android 11 with its description, and the redacted `toString`s (W2841) |
| `core/auth/src/androidTest/.../ApprovalKeyTest.kt` | instrumented | the signer on the device's Keystore and the real BiometricPrompt: a sign-in makes the key and the PIN, pressed on the prompt's own pad through accessibility once its panel has slid into place, unlocks a signature the stored public key verifies, a cancel closes the prompt (both Android 11 and later), a signature the person did not unlock is refused, no key with a stopped sign-in is a cancel, and a rotation while the prompt shows still ends the signing (W2842); its test manifest declares `FragmentActivity` for the prompt, and the build adds `mobile/shared/fixtures/` to its assets for the challenge (W2841) |
| `core/network/src/test/.../ApiTokenExchangeTest.kt`, `ApiAppAccessTest.kt`, `ApiFailureTest.kt` | JVM | the token exchange's body and answer, a redirect the contract does not list never sent, a refused code sent once, each failure as a `SignInError`; the plan question as unlocked, locked or unknown; and one test for each thing a `StrideApi` call fails with and what `apiCall` makes of it (W2829); a refusal's body passed on only as text (W2837) |
| `app/src/test/.../signin/SignInViewModelTest.kt`, `SignInUiStateTest.kt`, `SignInFakes.kt` | JVM (Turbine) | the sign-in from the press to the app: one attempt at a time, a cancel with no error, each failure's message, the plan question after a sign-in, at launch and at each return to the front (locked, and unknown keeps the app), a sign-out anywhere, a token store that cannot be read, the browser left open beside the app, what the device approves with, the pages it asks the activity to open, and the debug stub's launch extra; and what each phase and error shows (W2829) |
| `app/src/test/.../signin/SignInScreenTest.kt`, `MarkedTextTest.kt`, `ThisDeviceTest.kt`, `MainActivityTest.kt` | Robolectric (Compose, ATF) | the screen in each state with the accessibility checks on: the brand, the three points with their bold words, the buttons' callbacks, a problem read out by TalkBack, Signing in heard once, the locked panel and the column's width by font scale; `**` marks turned into spans; the device class, name and details sent; and the activity opening a web page in a browser named by package, or nothing (Now's web link in a Custom Tab, W2837; a review's Approve on tablet or web in a Custom Tab, or nothing with no browser, W2844), and, with the stub's `waiting` mode, keeping a sign-in waiting through a new configuration (`scenario.recreate()`) and ending it when the app leaves the front and comes back (`moveToState`) (W2829); Open on the web from a task in a Custom Tab in the named browser, W2845 |
| `app/src/test/.../signin/SignInScreenshotTest.kt` | Roborazzi | Sign in signed out, with a problem, signing in and locked: each in light and dark, at 100% and at 200% in German, on the phone and the tablet, and the longest message of a failed attempt at 200% in German on the phone in light and dark, 34 images (W2829) |
| `app/src/androidTest/.../signin/SignInTest.kt` | instrumented | the installed debug app launched with a stub's name: allow signs in and shows the app, cancel returns to Sign in with no error, locked shows the panel, offline shows the retry message (W2829) |
| `core/designsystem/src/test/.../DesignTokenTest.kt` | Robolectric (Compose) | the generated `DesignTokens.kt` against `tokens.json`, a declared input of the test task: every colour in both themes, the contrast floors for text, borders and Material's roles, every role and type slot a token, the three medium slots, sp and em, one line's height, growth at 200%, the theme on a device with wallpaper colours and in each system theme, and the main button's colours (W2830) |
| `test/kanban/mobile/android_design_system_test.exs`, `android_roles_test.exs` | ExUnit | `mix mobile.tokens` renders `DesignTokens.kt` and the committed file is current; every refusal that writes nothing; each Material role and type slot names a token of the stylesheet, and the slot weights (W2830); the sheet's task title style (W2837) |
| `test/kanban/mobile/android_strings_test.exs` | ExUnit | `mix mobile.strings` writes each locale's `strings.xml` and they are current: placeholders, plurals, escaping, `values-b+zh+Hans`, and the Play button string in all seven (W2828); the strings only iOS shows are left out of every locale, and the per-app language list is current, names the seven locales by their resource tags and is the one the manifest names (W2831) |
| `core/designsystem/src/test/.../LocalizationTest.kt` | Robolectric | what Android's resources return in each of the seven locales against `mobile/shared/strings/`, a declared input of the test task: every key but the iOS-only ones, each argument in its English position, each plural at 0, 1, 5 and a million (zero in the one form in French and Portuguese, with its count), apostrophes, French's curly ones and bold spans as written (W2831) |
| `core/designsystem/src/test/.../SharedComponentScreenshotTest.kt` | Roborazzi | the shared components (`component/`) in two galleries, pills (verdict and status pills, priority dots, the three avatar sizes, the progress bars and the offline banner) and cards (decision cards, one with the Now board's two buttons, a goal section of two goals, diff lines): each in light and dark, at 100% and at 200% in German in a window tall enough for the gallery, which the test checks; and the longest German labels on a 320 dp phone at 200%, which must wrap unclipped, 10 images (W2832) |
| `core/designsystem/src/test/.../SharedComponentAccessibilityTest.kt` | Robolectric (Compose) | with the Accessibility Test Framework on, which under Robolectric flags nothing, so the labels, states in words, contrast and plain text are asserted by hand: what TalkBack reads for each pill, bar, diff line, avatar, age, the banner and the offline notice, in English, and for the diff lines and the progress bar in German too; a highlighted span's colour; a tapped card opens what it stands for and a tapped goal its goal, an empty tappable card is still 48 dp tall, and the galleries take no taps but the buttons a card is given; a card's and a goal section's content 15 dp in, its 1 dp border and its padding, since Material draws the border over the content; a decision card's buttons in one row 8 dp apart and 4 dp under the issue; a goal's identifier, title and Hook failed pill on one centred row 8 dp apart, and at 200% in German on a 411 dp phone, where a few dp are left beside the pill but less than the title's longest word, the pill on a line of its own under the title, unwrapped; a goal's row in a horizontal scroll as wide as its parts; a later goal 16 dp, a 1 dp line and 14 dp after the one before; a goal's counts, ink-3 footnotes 5 dp after their dots and 12 dp apart; a goal's fraction and in-progress count shown but not read, checked in the merged tree, since the unmerged tree keeps text under a parent's `clearAndSetSemantics`; a goal that opens nothing read as one item; Markdown and links in server text left as plain text; a wrapping diff line and a gutter a long number widens; the list joined before Android 13; the components' text pairs over 4.5:1 in both themes. The 48 dp check measures the card's laid-out size, since the touch bounds of every node with a click action are 48 dp. The galleries and their previews are in `src/debug/.../SharedComponentSamples.kt` (W2832) |
| `core/designsystem/src/test/.../SharedComponentContentTest.kt` | Robolectric | the components' content before drawing: clamped progress counts, segment order and widths, initials and avatar families, the API's verdicts, line kinds and span classes, and its priorities, target statuses and decision kinds with an unknown one mapped to none, a diff line's shown number, a goal's counts, their order and tones (none of zero, a failed hook not among them), the fraction's done count in the text's ink and the rest in ink-3 at the regular weight, and elapsed time; the bar's pieces with no tasks and its done fraction, the holds-up pill, each decision kind's colour and the avatar's shape (W2832); each verdict section's own short name, the testing pill's "Tests" beside the name "Testing", a large change's tablet note (none when it offers no action), the reading and the colour of a long wait, and the All 4 count only when two or more sections all passed (W2838) |
| `app/src/test/.../LocaleConfigTest.kt` | Robolectric | the per-app language list holds the seven locales and each has its own strings; `ReleaseManifestTest` checks the merged manifest names the list (W2831) |
| `app/src/androidTest/.../LanguageListTest.kt` | instrumented (API 33 and later) | the installed app's `LocaleConfig` reads the seven locales, which Robolectric on SDK 34 cannot (W2831) |
| `core/data/src/test/.../DecisionRepositoryTest.kt` | JVM | the decisions load, map and cache: an answer the screen dropped is not kept, a superseded store is dropped, each `me:inbox` push is mapped and kept, reconnects and the network, and every failure sorted as a `DecisionError` (W2836) |
| `feature/now/src/test/.../NowViewModelTest.kt` | JVM | Now's loads, live pushes, reconnects, the network's return, the offline and cached states, and the version and session counters that drop a late answer or one from before a sign-out (W2836) |
| `feature/now/src/test/.../NowActionsTest.kt` | JVM | the card actions (W2837): Move to Backlog clears the card and holds the move's own load, a push built before the move leaves the card out until a list without it or a load answers (and none carries over a sign-out), a moved card comes off the waiting count, never below zero, a reload that fails after an action's answer marks nothing offline, a reply posts its content and closes its sheet, offline and an empty, invisible-only or over-10,000-code-point reply send nothing, a 409, 404 or `not_movable` reloads Now and says the task moved and closes only the sheet of the moved task while nothing is on its way, a 403 says not allowed, a full or missing Backlog says so and keeps the card, a failure keeps the draft, a second tap waits, View attempt shows the exit code and duration or says unavailable, a late attempt never fills another sheet, Open on the web adds `web=1`, a review, a page or a board opens as one `NowEffect` and offline nothing opens, and nothing from before a sign-out lands after it |
| `feature/now/src/test/.../NowSheetsTest.kt`, `NowSheetRotationTest.kt`, `NowSheetScreenshotTest.kt`, `WebLinkTest.kt` | Robolectric (Compose), Roborazzi, JVM | the Reply and Attempt sheets (W2837): the field's draft and label, Send enabled only when it can send, the sheet waiting while a reply is on its way, Dismiss from the drag handle, the exit code as a plain number and the unreported and unavailable texts, the attempt's rows 15 dp inside their box, the field's label read once by TalkBack, the notice's close button and the Backlog-unavailable sentence, the draft surviving `scenario.recreate()`, the sheets (sending, failed, the attempt loading and not reported too) in light and dark at 100% and 200% in German on the phone and the tablet, and `web=1` added once, after the query and before a fragment; the tablet sheets re-recorded when `StrideSheet` stopped opening half way (W2843) |
| `feature/now/src/test/.../VisibleTextTest.kt`, `test/kanban/mobile/visible_text_parity_test.exs` | JVM (Parameterized), ExUnit | a reply shows something by the server's rule: each control space, blank letter and variation-selector range end it refuses, and letters, the braille blank, a combining accent, a flag and Japanese it keeps; the server's `@not_visible` holds only `\s`, `\p{Cf}` and its listed code points, which `VisibleText` and core:auth's `DeviceName` list exactly, one test each (W2837) |
| `core/data/src/test/.../TaskActionRepositoryTest.kt` | JVM (MockWebServer) | each answer of the move, reply and hook-attempt calls sorted as done, task moved (404, 409, 422 `not_movable`), not allowed (403), Backlog unavailable (422 `wip_limit_reached` or `no_backlog_column`) or failed (another 4xx, 5xx, an empty or unreadable body), and an attempt's duration read in milliseconds; a 426 sets Update required, and a refused refresh after a 401 fails once (W2837) |
| `app/src/test/.../auth/WebFallbackTest.kt` | Robolectric | a web page opens in a Custom Tab only in a browser that offers the Custom Tabs service, the default one first, else as a plain page in the default browser, or not at all when the device has none (W2837) |
| `feature/now/src/test/.../NowCardsTest.kt`, `HookDurationTest.kt` | JVM, Robolectric | what each card kind draws and its buttons from the server's actions alone, never approve or request changes, and the hook duration text (W2836); the web link carries `web=1` and the actions that stay on Now open nothing (W2837) |
| `feature/now/src/test/.../NowCardStateTest.kt`, `HookSentenceTest.kt`, `NowUiStateTest.kt` | JVM, Robolectric | what the model decides for the composables: button size, which buttons can be tapped, which card opens and when, the chevron, needing a connection, each sentence a card says, the filter that falls back to All and the chips that cannot be chosen, and the header's parts (W2836); the card actions that stay on Now, and a moving card's buttons (W2837) |
| `feature/now/src/test/.../NowScreenTest.kt` | Robolectric (Compose) | the server's order, each tap's action, a Ready card's board, the filters, the disabled offline buttons and their state description, a button with nothing behind it yet disabled, a chosen filter left empty, a chip with no card disabled, the header's 12 dp gap, the chips' 32 dp, the tablet's 640 dp column, each state, a null `holds_up`, a card with no agent, and card text never a link (W2836); a moving card's buttons waiting (W2837) |
| `feature/now/src/test/.../NowScreenshotTest.kt` | Roborazzi | Now with its cards and in each other state (loading, empty, nothing saved, offline) on the phone and the tablet, in light and dark, each at 100% and at 200% in German, in a window tall enough to hold the whole screen (W2836), and the moved and task-moved notices (W2837) |
| `core/data/src/test/.../ReviewQueueRepositoryTest.kt`, `CacheQueueTest.kt` | JVM, Robolectric | the review queue loads, maps in the server's order and caches only a shown answer, each failure sorted as a `DecisionError`, the `me:inbox` and reconnect signals; the cache prunes reviews the newest queue left out, prunes nothing for a full or older queue, keeps a review stored after the queue and refuses a late store of a review a newer queue left out (W2838) |
| `feature/review/src/test/.../ReviewQueueViewModelTest.kt` | JVM | the queue's order and count, a failed refresh keeping the rows marked offline, empty, loading, each row's content and size label (Large only with Approve offered, none of the two actions giving no note), the long wait from one hour (59 minutes and no since are not), a late answer dropped, `me:inbox` fetching again, offline from the cache; the late-answer case runs the real repository and cache (W2838) |
| `core/data/src/test/.../ReviewQueueStatusTest.kt` | Robolectric, MockWebServer | each status of `GET /api/me/reviews` through the real client: a 400, a 401 whose refresh is refused, a 403 `plan_required` and a forbidden one, a 406, a 429 asked once, a 426 setting Update required, an empty 200 and an empty queue (W2838) |
| `core/data/src/test/.../ReviewRepositoryTest.kt` | Robolectric, MockWebServer | `GET /api/me/reviews/{task_id}` through the real client and cache: a shown answer cached and an unshown one not, a 404 forgetting the review and its files, each other failure sorted as a `DecisionError`, the cached copy read back, the conflict bodies a 409 carries (W2839); the review's `review_requested_at` and size kept for Approve (W2842) |
| `feature/review/src/test/.../ReviewViewModelTest.kt` | JVM | the Review screen's order and counts, flagged files first, a null-index file that does not open, both 409 notices and Reload, the buttons disabled while a notice shows, a 404, offline from the cache and the reload on coming back, a late answer dropped (W2839); Approve's challenge for the version shown, the toast, each answer's notice, the reload after a 422, the load on its way dropped after Approved, and offline Approve disabled with `needsConnection` until the reload (W2842); Request changes opening the sheet on the review shown, and what a sent request, a 409 or a 404 from the sheet shows (W2843); a 422 keeping the refused review's `review_requested_at` (W2844) |
| `feature/review/src/test/.../LargeChangeTest.kt` | JVM | the large-change guard from `approvable_here`, never from the phone's count of files or lines, a 422 showing it on the review shown and reloading, a resubmission judged again, the lines alone when the files are uncounted, and Approve on tablet or web: what it opens, nothing while Approve stands, off under a conflict notice and once decided, on offline (W2844) |
| `app/src/test/.../signin/StrideWebTest.kt` | JVM | the web's Review page for a task, with `web=1`, on the server the build signs in to (W2844); a task's page on its board, with `web=1` (W2845) |
| `feature/review/src/test/.../ReviewScreenTest.kt`, `ReviewScreenshotTest.kt`, `SecureWindowTest.kt` | Robolectric (Compose), Roborazzi | opening a flagged file, the null-index file with no counts and no click, each file row at least 46 dp tall and 48 dp from the next, so their touch areas do not overlap, Reload, the disabled buttons, and offline both buttons saying they need a connection with the line under them read only on the buttons (W2842); the AndroidReview, Decided, Resubmitted and LargestText states on the phone and the tablet, light and dark, 100% and 200%; FLAG_SECURE held while shown, counted across two holders, kept on a window secure before (W2839); the Approved toast, the plan notice, the large-change guard and a problem notice in the same eight shots, and the review keeping to 640 dp, centred, on a tablet (W2842); the Changes requested toast in the same eight shots (W2843); Approve on tablet or web in Approve's place in the bar and after the files at the largest text, its TalkBack action, its off state under a notice and the lines alone when the files are uncounted (W2844) |
| `feature/review/src/androidTest/.../ReviewScreenTest.kt` | emulator | opening a flagged file and the null-index file under the Accessibility Test Framework checks, which found the 44 dp file rows' overlapping touch areas (W2839); approving, the Approved toast and Next under the same checks (W2842); requesting changes from a review, the field not focused on open, and Next from the Changes requested toast (W2843); a change too large for a phone opening its review on the web (W2844) |
| `core/data/src/test/.../ApprovalRepositoryTest.kt` | Robolectric, MockWebServer | the approval challenge and approve requests through the real client: the version asked for, the signed body under its `Idempotency-Key`, each status the contract names (a 401 whose refresh is refused, for the challenge and the approval, 409 decided and edited, 403 plan_required, another and one with no JSON, 404, 422 too large, each signature_rejected reason and any other, 429, 500, a 400 the contract names no refusal for, an empty 2xx, no server reached) and the forget that removes the cached copy (W2842) |
| `feature/review/src/test/.../ApproveFlowTest.kt` | JVM | the challenge before the prompt, a cancel as no change, one resend with the same key after a transport failure and a new challenge on the next tap, a refused challenge, each signer failure and each answer mapped to its result, an answer the app has no word for included (W2842) |
| `core/data/src/test/.../ChangesRepositoryTest.kt` | Robolectric, MockWebServer | `POST /api/me/reviews/{task_id}/request_changes` through the real client: the notes and `review_requested_at` under the `Idempotency-Key`, a 2xx with no body, a refused refresh and a 500 sent once, no server as the one case to resend, each status the contract names (403 `plan_required` and any other 403, 404, both 409s and one naming no conflict, 422, 429), and the cache's forget (W2843) |
| `feature/review/src/test/.../RequestChangesViewModelTest.kt` | JVM | the sheet's text rule (blank by the server's invisible set, past 10,000 codepoints, surrogate pairs, NUL), the chips adding a verdict's or pitfall's note once at the end, Send and Changes requested, the cache forgotten, a 409, a 404, one resend with the same key after a transport failure and a new key after, `plan_required` keeping the notes, the sheet staying open while sending and a close waiting for the answer, Cancel keeping the notes, the notes in `SavedStateHandle` and through a configuration change, and offline (W2843) |
| `feature/review/src/test/.../RequestChangesSheetTest.kt`, `RequestChangesScreenshotTest.kt` | Robolectric (Compose), Roborazzi | the sheet's title, task and field read once by TalkBack, Send waiting for text, the chips 32 dp drawn with a 48 dp touch, the footnote, the refused, offline, failed and plan lines, the handle's Dismiss refused while sending; the empty, written, plan-required, failed and sending sheets in light and dark, 100% and 200% in German, on the phone and the tablet (W2843) |
| `core/designsystem/src/test/.../StrideSheetTest.kt` | Robolectric (Compose) | a sheet taller than half the window opens whole, its last row on screen: `StrideSheet` offers no half-open anchor (W2843) |
| `feature/review/src/test/.../ApproveStateTest.kt` | Robolectric | the Approved toast's text with nothing waiting and with the tasks it lets start, and the large-change guard's size line with the files counted and uncounted (W2842) |
| `feature/review/src/test/.../ApprovalPromptsTest.kt` | Robolectric | the prompt's "Approve W2701", the task's title, the plural line and the line with nothing waiting, in German too (W2842) |
| `feature/review/src/test/.../ReviewQueueNextTest.kt` | JVM | the review after this one in the queue's order, wrapping round, and none when this is the only one (W2842) |
| `app/src/test/.../review/ActivityUnlockerTest.kt` | Robolectric | the prompt over the attached activity, a cancel with none, the old activity's detach after a rotation keeping the new one (W2842) |
| `core/designsystem/src/test/.../StrideNoticeTest.kt` | Robolectric (Compose) | a titled notice read as one with its text and detail, one with no title read as its text alone, a closable one read as one apart from its Close, and Close calling back (W2842) |
| `core/data/src/test/.../ReviewFileRepositoryTest.kt` | Robolectric, MockWebServer | `GET /api/me/reviews/{task_id}/files/{index}` through the real client and cache: a 409 reloading the review once and asking again by path, a second 409 or a missing path as gone, a forgotten review refusing the answer, the cached copy offline (W2840) |
| `feature/review/src/test/.../DiffViewModelTest.kt` | JVM | the file screen's load, paging both ways with loaded pages kept, the 409 states, offline from the cache, a rotation loading nothing again (W2840) |
| `feature/review/src/test/.../DiffScreenTest.kt`, `DiffScreenshotTest.kt` | Robolectric (Compose), Roborazzi | the bar's labels and what TalkBack reads, the buttons side by side at 390 dp and stacked at 375 dp and 200%; the AndroidDiff states on the phone and the tablet, light and dark, 100% and 200% (W2840) |
| `feature/review/src/androidTest/.../DiffFileTest.kt` | emulator | Previous, Next and Back under the Accessibility Test Framework checks (W2840) |
| `feature/review/src/test/.../ReviewQueueScreenTest.kt`, `ReviewQueueScreenshotTest.kt` | Robolectric (Compose), Roborazzi | each queue state (rows with file counts and size labels, empty, loading, offline, nothing saved), pull to refresh, and the tablet's title, meta, compact rows with the sections' short names read in full by TalkBack, one All 4 pill for a review whose every section passed, the Approve here note and an hour's wait read as a long wait, the phone cards keeping the full names and no long wait, and workspace; each state on the phone and the tablet, in light and dark, at 100% and at 200% in German, the tablet drawing the queue the server sends a tablet (W2838) |
| `feature/now/src/androidTest/.../NowTest.kt` | instrumented | a real view model over the shared fixtures opens a review from a Review card (W2836), replies from a released card, and opens the Reply sheet without focusing its field (W2837) |
| `test/kanban/mobile/kotlin_contract_test.exs` | ExUnit | core:network's `openapi.json` matches what `KotlinContract` derives, keeps the app's operations and what they reach, and has no schema the Kotlin generator cannot compile (W2826) |
| `test/kanban/mobile/font_parity_test.exs` | ExUnit | the Geist files match the iOS app's byte for byte |
| `test/kanban/android_hook_scripts_test.exs` | ExUnit | `android_dev.sh`, `.android_dev.md` and `test/android_checks.sh` |
| `feature/boards/src/test/.../TaskDetailViewModelTest.kt` | JVM (`StandardTestDispatcher` as Main) | the task screen's content (criteria, key files in position order, security notes, the empty-criteria line), a 404 as gone with Open on the web only when a board is known and the cached copy hidden, also after a failed reload, a task archived or deleted while open (the web still opening on the board it was on), a long description kept whole, opening at comments once the task shows, archived, the last 20 comments oldest first with the agent as author, the already-decided flag, offline from the cache with its fetch time, a failed reload keeping the task, the network coming back, offline at once when the network drops during a reload, the latest load winning, a closed screen's answer dropped, rotation and another task (W2845) |
| `feature/boards/src/test/.../TaskDetailScreenTest.kt`, `TaskDetailScreenshotTest.kt` | Robolectric (Compose), Roborazzi | the task screen's sections, a long description whole with its line breaks, Open on the web enabled only with a board, the ringed comments, the archived and decided notices, more comments on the web, the date and time in the locale's zone, offline and loading read out; screenshots of each state, a long description among them, on the phone and the tablet, light and dark, at 100% and 200% (W2845) |
| `feature/boards/src/test/.../TaskFixtures.kt` | helper | the tasks the task screen's tests draw and a `TaskSource` fake whose loads wait until a test answers, fails or reports gone (W2845) |
| `core/data/src/test/.../TaskRepositoryTest.kt` | Robolectric, MockWebServer | `GET /api/me/tasks/{id}` through the real client: the mapped task, a store only of a shown answer, 404 as gone forgetting the cached task, 400, 403, 406, 429, 426, a refused sign-in, an empty 200, a missing field and no server as failed keeping the copy, and a cache that cannot open still showing the answer and a 404 (W2845) |
| `core/data/src/test/.../CacheTaskTest.kt` | Robolectric | `forgetTask` removing the task, refusing a load that set out before it and keeping one after, and leaving other tasks' loads alone (W2845) |
| `feature/boards/src/test/.../BoardsViewModelTest.kt` | JVM (`StandardTestDispatcher` as Main) | the Boards screen's picker groups, the server's chip counts with the chosen chip's page total and no older answer replacing a newer count, Done with no count, Show more by the next page with none at exactly 100 and a changed total reading page 1 again, a gone board's notice and forgotten cache with no earlier list bringing it back, an empty column, offline from the cache, the Read-only pill, a Backlog card's check, parent_id and the goals list kept, a card opening its task, Now's Open Backlog, a sign-out dropping answers in flight, and the network coming back (W2846) |
| `feature/boards/src/test/.../BoardsModelTest.kt` | JVM | `BoardSections`' order in the reader's language, ties by id and no empty group, the picker's initials, `BoardColumnTotals` refusing an older page or list, and the picker, menu, card and chip content (W2846) |
| `feature/boards/src/test/.../BoardsScreenTest.kt`, `BoardsScreenshotTest.kt` | Robolectric (Compose), Roborazzi | what the Boards screen draws and sends: the picker and its menu, the chips as tabs, the cards and their check, Show more, the gone notice, empty and offline; each state in light and dark at 100% and 200% on the phone and the tablet (W2846) |
| `feature/boards/src/test/.../BoardFixtures.kt` | helper | the boards and pages the Boards tests draw and a `BoardSource` fake whose loads wait until a test answers, fails or reports gone (W2846) |
| `core/data/src/test/.../BoardRepositoryTest.kt` | Robolectric, MockWebServer | `GET /api/me/boards` and a column's pages through the real client: the mapping, groups and access, a store only of a shown list or first page, parent_id and the goals list kept, 404 as gone forgetting the board only when the boards list no longer has it, and as failed keeping the cache when the list still has it or cannot be read, 400, 403, 406, 429, 426, a sign-in whose refresh is refused (nothing shown or kept), an empty body, no server, and a cache that cannot open, for both calls (W2846) |
| `core/data/src/test/.../CacheBoardTest.kt` | Robolectric | `forgetBoard` removing the board's columns and its row in the saved list, leaving other boards alone, refusing a list or column that set out before it and keeping one after (W2846) |

The ExUnit tests read the Gradle files as text. When a task changes a pin, a
module or a CI step, run them: `MIX_ENV=test mix test
test/kanban/mobile/android_project_test.exs`.

## A screenshot test

```kotlin
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h914dp-xxhdpi")
class ReviewScreenScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun loadedDark() {
        compose.setContent { StrideTheme(darkTheme = true) { ReviewScreen(state = ReviewFixtures.loaded, actions = NoActions) } }
        compose.onRoot().captureRoboImage(roborazziOptions = StrideRoborazzi.options)
    }
}
```

For 200% font scale add `+` qualifiers or wrap the content in
`CompositionLocalProvider(LocalDensity provides Density(density, fontScale = 2f))`;
for the tablet use a tablet qualifier such as `w1280dp-h800dp-xhdpi`. A
screen's fixtures (`ReviewFixtures`) live in the feature's test sources, or in
`testFixtures` when two modules share them.

## The tolerance

Two values in build-logic's `StrideAndroid`, each checked there against its
ceiling, handed to every test JVM as a system property, and read by
`StrideRoborazzi.options` in `core:designsystem`'s test fixtures, which fails
if either property is missing or out of range:

- `ROBORAZZI_CHANGE_THRESHOLD` (0, at most 0.01, `stride.roborazzi.changeThreshold`):
  the share of pixels that may differ.
- `ROBORAZZI_COLOR_DISTANCE` (0.02, at most 0.02, `stride.roborazzi.colorDistance`):
  how far one pixel's colour may move before it counts as differing, in
  differ's RGBA distance (`SimpleImageComparator(maxDistance)`; Roborazzi's
  default is 0.007, under one level in 255 on two channels).

A test that builds its own options, comparator or threshold would bypass all of
that; `mix android.lessons` refuses it.

W2825 found images recorded on this Mac matched CI's Linux runner exactly, but
those screens drew no curves. W2829's Sign in screen drew the logo tile and 7 dp
dots, and Skia on CI's Linux x86_64 runner anti-aliased their edges up to 2
levels in 255 from this Mac's arm64 (run 48808918036: 700 to 1,650 pixels an
image, distance at most 0.0136), so every Sign in screenshot failed on CI while
passing here. The colour distance of 0.02 lets that through, and the changed
pixel threshold stays 0, so a colour token, a shift of one pixel or a string
still fails. If CI reports a difference again, read the `_compare.png` and the
largest per-pixel distance before touching either value: a distance over 0.02
is a real change.

## Emulator commands

```bash
"$ANDROID_HOME/emulator/emulator" -avd Pixel_Tablet_API_37 -no-snapshot-save -no-boot-anim
```

```bash
"$ANDROID_HOME/platform-tools/adb" devices
```

```bash
ANDROID_SERIAL=emulator-5556 ./gradlew :app:connectedDebugAndroidTest :core:auth:connectedDebugAndroidTest
```

Instrumented test reports land in each module's `build/reports/androidTests/connected/`
(`app/` and `core/auth/`).
A run on two emulators reports each device. `adb logcat -d` after a failure
shows the crash; save it to the scratchpad rather than reading it all here.

`ApprovalKeyTest` (W2841) shows the real BiometricPrompt. Typing the PIN with
`adb shell input text` dropped digits or closed the prompt: on API 37 the
prompt draws a Compose PIN pad that takes no typed keys, so the test finds
each digit and the Enter key in `uiAutomation.rootInActiveWindow` and sends
`ACTION_CLICK`. Presses still came back as a cancel until the test waited for
the prompt's `panel` node to lie inside the display: the panel slides up over
about 400 ms, and SystemUI dismisses a prompt pressed before it is in place.
Neither logcat nor the window's input flags show when the slide ends; the
panel's bounds do. The per-test logcat is in
`core/auth/build/outputs/androidTest-results/connected/debug/<device>/`.

## A break-it record

`scripts/break_it.py` writes it from one data file; its docstring has the
format in full. A data file for one break:

```json
{
  "task": "W2832",
  "breaks": [
    {
      "id": "pill-passed",
      "file": "mobile/android/core/designsystem/src/main/kotlin/com/stridelikeaboss/core/designsystem/component/VerdictPill.kt",
      "old": "R.string.verdict_passed",
      "new": "R.string.verdict_failed",
      "command": "./gradlew :core:designsystem:testDebugUnitTest --tests 'com.stridelikeaboss.core.designsystem.SharedComponentAccessibilityTest'",
      "tests": ["mobile/android/core/designsystem/src/test/kotlin/com/stridelikeaboss/core/designsystem/SharedComponentAccessibilityTest.kt:40"]
    }
  ],
  "not_broken": []
}
```

A screenshot test's command is `verifyRoborazziDebug`; an instrumented test's
is `ANDROID_SERIAL=emulator-5554 ./gradlew :app:connectedDebugAndroidTest`; an
ExUnit test's is `MIX_ENV=test mix test <file>`. The copy defaults to a folder
per task in the temp folder and keeps its build folders between runs, so pass
the same `--copy` each time; `--only <id>` reruns some breaks and merges them
into the record. A test the break survives, or one that fails in a helper, the
setup or with a raw exception, gets no entry: pick another break.

The emulator's result XML gives a failure no `type` attribute, only the trace,
so the script reads the exception from the trace's first line. Before W2833 it
read none there and refused every emulator failure as "an error", an
`AssertionError` or a `ComposeTimeoutException` alike (`ShellTest` and
`SignInTest`); `android_break_it_test.exs` now holds the untyped case. It
copies the tree once when it starts and stops when a file a break edits has
changed in the working tree since, so edit nothing it breaks while it runs.

The record holds one entry per test, in the task reviewer's shape:

```json
[
  {
    "test": "mobile/android/app/src/androidTest/kotlin/com/stridelikeaboss/app/LaunchTest.kt:26",
    "name": "theAppLaunchesSignedOutAndShowsSignIn",
    "digest": "3f1c9a0b7d2e4f68",
    "break": "mobile/android/app/src/main/kotlin/com/stridelikeaboss/app/MainActivity.kt: signIn.onForeground() -> (removed) (occurs once)",
    "command": "ANDROID_SERIAL=emulator-5554 ./gradlew :app:connectedDebugAndroidTest",
    "failing_line": "LaunchTest > theAppLaunchesSignedOutAndShowsSignIn at line 30: androidx.compose.ui.test.ComposeTimeoutException: Condition (exactly 1 nodes match (Text + InputText + EditableText contains 'Sign in' (ignoreCase: false))) still not satisfied after 10000 ms",
    "failed_when_broken": true,
    "passes_when_restored": true
  }
]
```

`digest` is the first 16 hex characters of the SHA-256 of the test's own
lines, indentation stripped (`skill_gate.test_digest`). The gate counts an
entry whose line is in the test or whose digest matches it, so an edit above
the test that moves it keeps the entry, and an edit to the test's own lines
asks for a new break (W2834).

Key it by test, not by break: one break that fails three tests is three
entries, each with its own `test` and failing line. A test an ExUnit
module-level `for` generates gets one entry per value, all pointing at the
`test` line. A Parameterized row is the same: key it `file:line[row]`, the
test's own line (its `@Test` or `fun` line; W2828 keys the `fun` line) with the row's name as JUnit prints it (`AppVersionTest.kt:17[1.0 (1)]`, the `fun` line); the
skill gate drops the suffix and counts the entry for that line, so each row
gets its own entry and its own break (W2827, W2828). A test that cannot be
broken without a side effect outside the repository goes in `not_broken` with
its reason, and the script writes `"not_broken_reason"` and nulls for the two
booleans. A test that something is dropped is broken by keeping it under a
value that decodes (a fixture read in the break), never left unbroken because
keeping the bad value throws: the task reviewer counted that reason as wrong
(W2835). Write the record before the first review and give its path to the
task reviewer, which reads the entries; the skill gate refuses the task
review until every changed test has a proven entry (`docs/claude-skill-gate.md`).

## CI

`android.yml`:

- `project`: is there a Gradle project yet;
- `build`: checks that the catalog's `agp` line is whole, then `assembleDebug`,
  `ktlintCheck`, `testDebugUnitTest`, `verifyRoborazziDebug`; keeps the test
  results and screenshot diffs for a week when it fails;
- `instrumented`: `connectedDebugAndroidTest` on API 37.0 `google_apis`
  x86_64 with the `pixel_7` profile and KVM, and the one retry step.

Run 48161097853 failed before any test ran: the runner's menu key press came
before the input service ("cmd: Can't find service: input"), and the runner
tried once. Commit 5156e433f added the identical second step.
