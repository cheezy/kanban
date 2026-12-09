# Stride Android: testing in full

The stories and commands behind the `stride-android-testing` checklist.

## The tests that exist (W2825)

| Test | Kind | What it checks |
|---|---|---|
| `app/src/test/.../SmokeTest.kt` | Robolectric | the core modules link into the app and Geist loads; the Hilt application starts with no files, databases or shared preferences and shows `app_name` |
| `app/src/test/.../PlaceholderScreenshotTest.kt` | Roborazzi | the placeholder screen in light and dark on the phone qualifier |
| `app/src/androidTest/.../LaunchTest.kt` | instrumented | the installed app launches and shows `app_name` |
| `app/src/test/.../ReleaseManifestTest.kt` | JVM | the merged release manifest registers no custom scheme, a library's included (W2966) |
| `app/src/test/.../auth/OAuthCallbackActivityTest.kt` | Robolectric | each route the callback activity takes, the browser pick, the no-browser fallback, and that it keeps the app in Recents (W2966) |
| `app/src/androidTest/.../auth/OAuthCallbackFilterTest.kt`, `OAuthCallbackOtherPagesTest.kt` | instrumented | the device resolves the HTTPS callback (and in a debug build the scheme) to the callback activity, and no other Stride page (W2966) |
| `core/auth/src/test/...` | JVM | the OAuth attempt, the callback check and its refusals (Parameterized), the redirect choice, the server URL rules and the waiting sign-in (W2966) |
| `core/auth/src/test/.../TokenStoreTest.kt` | JVM | the token store over a temporary file and a fake cipher: save, rotate (and two at once), clear, signed out, a store cleared when it can't be decrypted or parsed, a Keystore refusal and a disk error that keep the file and fail the call (a clear included), and `signedIn` (W2827) |
| `core/auth/src/test/.../KeystoreFailureTest.kt`, `KeystoreCallTest.kt`, `KeyReplacementTest.kt`, `KeystoreLoadTest.kt` | JVM (Parameterized) | how each Keystore failure is sorted into "not now" (keep the file) or "for good" (clear it), what leaves a Keystore call (a cancellation leaves as itself), when encrypting replaces the key, and that a failed `KeyStore` load is "not now"; `PassingRefusal` stands in for a transient `android.security.KeyStoreException` (W2827) |
| `core/auth/src/test/.../TransientKeystoreErrorTest.kt` | JVM (Robolectric, SDK 34) | `isTransientKeystoreError` on a real `android.security.KeyStoreException` made through its hidden constructor (KeyMint's `SECURE_HW_BUSY`, -48, is transient; Keystore's `KEY_NOT_FOUND`, 7, is not), and with `Build.VERSION.SDK_INT` set to 32 through `ReflectionHelpers` (W2827) |
| `core/auth/src/androidTest/.../KeystoreCipherTest.kt` | instrumented | the real Keystore cipher: the key's `KeyInfo` (AES-256, GCM, no padding, encrypt and decrypt, no user authentication), a round trip, a fresh IV, a changed byte, a truncated file cleared, a lost key not replaced, an unusable key replaced, a restored store without its key read as signed out, and `TokenStore.create` writing only ciphertext to `files/auth/` (W2827) |
| `app/src/test/.../BackupRulesTest.kt` | Robolectric | the data extraction rules (cloud backup, device transfer) and the backup rules exclude `files/auth/`; `ReleaseManifestTest` checks the merged manifest names both and keeps `allowBackup` false (W2827) |
| `test/kanban/mobile/android_project_test.exs` | ExUnit | modules, core-only dependencies, exact pins, the wrapper checksum, SDK levels, the tolerance, CI's emulator and retry, permissions, network security; the one verified callback filter, the debug-only scheme, the contract's redirect and client values, and the three local-host lists (W2966); only core:network names the generated APIs and infrastructure, and the fake and its fixtures are debug-only (W2826) |
| `core/network/src/test/...` | JVM | every shared fixture decodes and encodes back, through `FixtureStrideApi` and through the generated APIs' own methods (Parameterized); unknown enum values and fields, nulls, a missing required field, dates, error bodies, the fake's misspelt keys, and `StrideApi` against core:network's `openapi.json` (W2826) |
| `test/kanban/mobile/kotlin_contract_test.exs` | ExUnit | core:network's `openapi.json` matches what `KotlinContract` derives, keeps the app's operations and what they reach, and has no schema the Kotlin generator cannot compile (W2826) |
| `test/kanban/mobile/font_parity_test.exs` | ExUnit | the Geist files match the iOS app's byte for byte |
| `test/kanban/android_hook_scripts_test.exs` | ExUnit | `android_dev.sh`, `.android_dev.md` and `test/android_checks.sh` |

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

One value, `StrideAndroid.ROBORAZZI_CHANGE_THRESHOLD` (0), set in
build-logic, checked there to be at most 0.01, handed to every test JVM as the
system property `stride.roborazzi.changeThreshold`, and read by
`StrideRoborazzi.options` in `core:designsystem`'s test fixtures, which fails
if the property is missing or out of range. A test that builds its own options
would bypass all of that; `mix android.lessons` refuses it.

W2825 found images recorded on this Mac matched CI's Linux runner exactly. If
that stops holding (a Compose or Robolectric upgrade can change anti-aliasing),
look at the diff images CI keeps, find what moved, and only then raise the one
value.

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

## A break-it record

`.stride/.break-it-<task>.json`, one entry per test, in the task reviewer's
shape:

```json
[
  {
    "test": "mobile/android/app/src/androidTest/kotlin/com/stridelikeaboss/app/LaunchTest.kt:21",
    "break": "mobile/android/app/src/main/kotlin/com/stridelikeaboss/app/MainActivity.kt: PlaceholderScreen() -> Box {} (occurs once)",
    "command": "ANDROID_SERIAL=emulator-5554 ./gradlew :app:connectedDebugAndroidTest",
    "failing_line": "LaunchTest > theAppLaunchesAndShowsThePlaceholder: AssertionError: Failed: assertExists. Reason: Expected exactly '1' node but could not find any node",
    "failed_when_broken": true,
    "passes_when_restored": true
  }
]
```

Key it by test, not by break: one break that fails three tests is three
entries, each with its own `test` and failing line. A test an ExUnit
module-level `for` generates gets one entry per value, all pointing at the
`test` line. A Parameterized row is the same: `test` stays a plain
`file:line` of its `@Test` and the row's name goes in a `case` field; the
skill gate reads only `file:line`, so a `file:line[row]` key matches no test
(W2827). Restore each break byte for byte and check it with
`git diff --exit-code <file>` before writing `passes_when_restored`. A test
that cannot be broken gets `"not_broken_reason"` and nulls for the two
booleans. Write the record before the first review and give the same path to
`stride-android-reviewer` and the task reviewer; the skill gate refuses the
task review until every changed test has a proven entry
(`docs/claude-skill-gate.md`).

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
