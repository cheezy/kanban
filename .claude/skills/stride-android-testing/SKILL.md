---
name: stride-android-testing
description: Use with stride-android when running, writing or debugging the Stride Android app's tests - JVM tests on Robolectric, Roborazzi screenshot tests and their one tolerance, Compose UI tests, the two emulators, the instrumented tests, the break-it checks, and android.yml's jobs and emulator retry.
---

# Stride Android: testing

Part of the `stride-android` skill, split out by topic. Load `stride-android`
first: it says how a task goes here and names the other topic skills. Read the
checklist every time; `references/testing.md` holds the stories and the
commands in full. `android-skills:android-testing` has the general patterns.

## Before you write

**Which kind of test**
- Test a view model, repository or mapper with a JVM unit test (JUnit 4, `kotlinx-coroutines-test`, Turbine for flows) and fakes, not mocks of our own classes (`android-skills:android-testing`). The application and library convention plugins give every module's JVM tests JUnit, `kotlinx-coroutines-test` and Turbine (`addUnitTestLibraries` in `StrideAndroid.kt`, W2828), so a module build file names none of them; the Hilt plugin adds `hilt-android-testing` and the KSP processor for tests that build the real graph (`AppGraphTest`, W2828).
- Test a screen's look with a Roborazzi screenshot under Robolectric: light and dark, each at 100% and 200% font scale, on the phone and the tablet qualifiers, for every state the task names (design §19.3); `mix android.lessons` reads each `capture(…)` call's `darkTheme`, `fontScale` and `@Config` qualifiers and names a state missing any of the eight (W2829, W2836) `lesson:screenshot-coverage`
- Test a screen's behaviour (taps, keys, what shows after an event) with a Compose UI test on Robolectric where it can run there; keep instrumented tests (`src/androidTest`) for what needs a real device: the launch, the Keystore, BiometricPrompt, App Links, notifications.
- Fake BiometricPrompt and the Keystore behind an interface the app owns, as iOS fakes the Secure Enclave (`stride-android-data`).
- Give a fake a default that differs from the state's own default: with both the same, a test of a read at launch or on a return to the front passes with the read removed (W2829).
- Run the Accessibility Test Framework checks in Compose UI tests of every new screen (design §13); fix a failure in the app, never by suppressing the check. Add `libs.androidx.compose.ui.test.junit4.accessibility` (BOM-managed, no ATF pin) as `testImplementation` for a JVM test and as `androidTestImplementation` for an emulator test, since neither configuration sees the other's (W2833's `ShellTest` did not compile until it had both), and call `compose.enableAccessibilityChecks()` in a `@Before`, importing `androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks`, an extension on `ComposeTestRule` (W2828, `StrideAppTest`). Under Robolectric those checks flag nothing (a 10 dp button with no label passed them), so a JVM test asserts the labels, states in words and text contrast itself; leave the checks to the emulator tests for a real verdict (W2832).
- Assert that TalkBack does not read a text on the merged tree (`onAllNodes(hasText(…))`, no `useUnmergedTree`): the unmerged tree keeps text under a parent's `clearAndSetSemantics`, so a test there passes while TalkBack reads it. To find a cleared node, set its tag inside the block, `clearAndSetSemantics { testTag = … }` (W2832).
- Test a 48 dp target on its laid-out size, never its touch bounds: Compose gives every node with a click action a 48 dp touch area, so a card squeezed to 24 dp passed `touchBoundsInRoot` through `clickable` or semantics alone. An empty `Card(onClick)` in a wrapping `Box` is 48 dp tall, and one made tappable with `clickable` is only its padding (W2832).
- Shoot the 200% screenshot with `RuntimeEnvironment.setFontScale(2f)` before `setContent`, in German through a `de-` prefix on the `@Config` qualifiers (W2828).
- Shoot a 200% screenshot in a window tall enough to hold the whole screen (a taller `h…dp` in the qualifiers, as `SignInScreenshotTest`'s `de-w411dp-h2000dp-xxhdpi`): what does not fit the device's own height is left out of the image, and the test passes on a cut-off screen (W2829).
- Assert a suspend call's failure with a `failure<E> { … }` helper that catches the exact type and fails otherwise, as `core:network`'s `SessionFakes.kt` does, rather than `assertThrows`, which cannot run a suspend block (W2828).

**JVM tests**
- Robolectric runs SDK 34: SDK 35 and later need JDK 21, and the build pins JDK 17 (`app/src/test/resources/robolectric.properties`). A module with Robolectric tests gets its own `robolectric.properties` with `sdk=34` (W2825).
- Count a debug stub's calls in a Hilt activity test with a nested `@Module` that replaces the debug module (`@UninstallModules`) and wraps its provider in a counting fake, as `ShellRefreshTest` does; name no stub class itself, which `android_project_test.exs` keeps to debug sources, tests included (W2833).
- Give a library module whose JVM tests merge AppAuth (through `:core:data`'s or `:core:auth`'s graph) a `src/test/AndroidManifest.xml` that removes AppAuth's two activities with `tools:node="remove"`: its unit-test manifest merge fails on the missing `appAuthRedirectScheme`, as `:feature:now`'s did (W2836).
- Give a Robolectric Compose test that calls `enableAccessibilityChecks()` `@GraphicsMode(GraphicsMode.Mode.NATIVE)`: without it the checks' screenshot is a null bitmap and every interaction throws `NullPointerException` in `setHasAlpha` (W2836).
- Clear the sheet window's focus before a Robolectric screenshot of a sheet with a text field (`NowSheetScreenshotTest`'s `clearSheetFocus`): Robolectric focuses the field, which a phone does not, so prove "no focus on open" on the emulator (`NowTest`, W2837).
- Close a sheet in a Compose test through its drag handle's Dismiss action, as TalkBack does, and assert a sheet that must stay open while sending keeps it (`NowSheetsTest`, W2837).
- Annotate a Robolectric test `@RunWith(AndroidJUnit4::class)`; a screenshot test adds `@GraphicsMode(GraphicsMode.Mode.NATIVE)` and a `@Config(qualifiers = …)` for its device (`w411dp-h914dp-xxhdpi` is the phone in `AppShellScreenshotTest`).
- Use the `v2` Compose test rules (`androidx.compose.ui.test.junit4.v2.createComposeRule`, `createEmptyComposeRule`), as the existing tests do.
- Test coroutines with `runTest` and a `StandardTestDispatcher` injected through the dispatcher qualifier; never `Thread.sleep` or a real `delay` to wait for state `lesson:sleep-in-test`
- Test a `StateFlow` with Turbine (`test { awaitItem() }`) and assert every emission, the loading one too.
- Collect several flows at once in one `runTest` with a small collector launched in `backgroundScope`, as `LiveChannelTest`'s `listenIn` does: Turbine's `testIn(backgroundScope)` fails with "Turbine can only collect flows within a TurbineContext", in a `turbineScope` too (W2835).
- Close a MockWebServer WebSocket from the server's side with `close(1000, null)` and echo the client's close in `onClosing`, never `cancel()`, which threw a `NullPointerException` inside mockwebserver3; close every client connection and shut its executor down before `server.close()` (W2835, `PhoenixSocketTest`).
- When two connections reach a MockWebServer in one test, answer each by its request (a `Dispatcher` that reads the path, a header or a query parameter), never by `enqueue` order: the queue answers in the order requests arrive, which two connections do not keep. `PhoenixSocketTest`'s late-opening socket failed 3 runs in 8 that way on this Mac until its answers went by the token.
- Give each case its own test, or a `Parameterized` runner as `ServerConfigRefusalTest` uses; never loop an assertion over cases with `.forEach {`, which hides which case failed (W2966) `lesson:loop-over-cases`
- In an Elixir test of the generators (`test/kanban/mobile`, `test/mix/tasks/mobile`, `test/mix/tasks/android`), never put an `assert` or `refute` inside a `for … do` or an `Enum.each` in a `test`: collect the failing cases into a list and assert it is empty, or put a module-level `for` around `test`. A changed line between an older loop and its first assert counts as adding it (W2966, W2830) `lesson:exunit-loop-over-cases`
- Keep `SmokeTest`'s "nothing stored" check true: a library that writes files, a database or preferences at startup fails it on purpose; decide, do not loosen it.
- Check many cases of one rule (every token, every contrast pair) by collecting the failing ones into a list and asserting it is empty, so the failure names each; a `Parameterized` row per case is for cases with their own names (W2830, `DesignTokenTest`).
- Assert a 200% font scale as "taller than at 100%", never "twice as tall": Android scales large text less (34 sp grows about 1.2 times, 13 sp about 1.9), and put the measured texts in a scrolling `Column`, since Robolectric's window squeezes the last ones to a height of 0 (W2830).
- Write a test name without `.`, `:`, `;`, `[`, `]`, `/`, `<`, `>` or `\`, which the JVM refuses in backticks: "4.5:1" is `4_5 to 1` (W2830).
- Read a shared JSON file in a Robolectric test with `org.json.JSONObject`, which Robolectric's Android provides, so no dependency is needed. Pass the file as a declared input of the module's `Test` tasks (an `@InputFile` `CommandLineArgumentProvider` that sets a system property, as core:designsystem's `stride.tokensFile` and core:network's `stride.fixturesDir` are), never a bare relative path: Gradle would call the test up to date, or take it from the build cache, after the file alone changed (W2830).
- Read a string in another locale in a Robolectric test from `context.createConfigurationContext(configuration)` after `configuration.setLocale(Locale.forLanguageTag(tag))` (`zh-Hans` for Chinese), never by changing the default locale; get every id of a module by reflection over `R.string::class.java.fields`, as `LocalizationTest` does (W2831).
- Test `android.app.LocaleConfig` on an emulator: under Robolectric on SDK 34 its status is `STATUS_NOT_SPECIFIED` whatever the manifest says. Parse `R.xml.locales_config` in the JVM test, and sort the device's list, which Android keeps in no promised order (W2831).
- Give every generated `TextStyle` `LineHeightStyle(Alignment.Center, Trim.None)`, and test that one line is no shorter than its line height; a style whose line height is under its font's own (the titles here) draws one line taller (W2830).
- Prove "no Material default is left" by reflection over the class's getters (`ColorScheme`'s `Long` ones, `Typography`'s `TextStyle` ones), so a role a later Material adds fails the test (W2830).
- In an Elixir test that reads `mobile/android/`, glob only the folders that hold the files (`*/src/**/*.kt`, `*/*/*.gradle.kts`), never `**` from the project's root: it walks every module's `build/` folder, hundreds of megabytes after the emulator tests, and timed out at 60 seconds under the full suite while passing alone (W2831, again in W2833's follow-up).
- When a generator in `lib/kanban/mobile/` gains an output that needs more tokens, give the small stylesheets in `test/mix/tasks/mobile/tokens_test.exs` those tokens: the mix task's tests run every renderer (W2830).

**Screenshots**
- Pass `roborazziOptions = StrideRoborazzi.options` to every `captureRoboImage`; never build `RoborazziOptions(…)`, an `imageComparator` or a `SimpleImageComparator`, or set a `changeThreshold`, in a test. The tolerances are `StrideAndroid.ROBORAZZI_CHANGE_THRESHOLD` (0, at most 1%) and `ROBORAZZI_COLOR_DISTANCE` (0.02, at most 0.02) in build-logic `lesson:roborazzi-options`
- Record with `./gradlew recordRoborazziDebug` on this Mac and commit the images, which land in the module's `src/test/screenshots/`. CI's Linux runner anti-aliases curved edges (a rounded tile, a dot) up to 2 levels in 255 from this Mac, which the colour distance of 0.02 lets through; the changed-pixel threshold stays 0 (run 48808918036, W2829's Sign in screen). If CI still reports a difference, read the `_compare.png` and the largest per-pixel distance before raising either value, and raise one only in `StrideAndroid.kt`, never past its ceiling.
- Name images by class and method (`roborazzi.record.namingStrategy=testClassAndMethod`); a renamed test leaves its old image behind, so delete it.
- Look at every recorded image before committing it, in both themes: a screenshot test passes on whatever it first recorded.
- Draw screenshot content with fixed data: no clock, no random, no network, no locale default. Pass a fixed `Clock` or time in the `UiState`.

**Emulators**
- Use `Pixel_7_API_37` (phone) and `Pixel_Tablet_API_37` (tablet); the API 35 images are from before W2825. The SDK names the image `android-37.0`; a bare `37` names no package (W2825).
- Start an emulator in the background, wait for `sys.boot_completed`, and leave it running between runs; run one device at a time when reading a failure (`stride-android/references/commands.md`).
- Run `./gradlew :app:connectedDebugAndroidTest :core:auth:connectedDebugAndroidTest` (every module with `src/androidTest`, W2827) on both emulators whenever a `src/main` file or a dependency changes in `:app` or a module it links (every `core:*` module); skip it only for a change to tests, docs or debug-only fixtures, and say in the completion notes which applies. No hook runs them, and CI runs only the phone (W2826).
- Expect CI's root `connectedDebugAndroidTest` to build a test APK for every module, not only the two above: the hook's `assembleDebugAndroidTest` builds them all, so a library whose test APK merges AppAuth without a `src/androidTest/AndroidManifest.xml` removing its two activities fails there (core:network and core:data after W2829, run 48552556484).
- While you iterate, run the instrumented tests on the phone and leave it running; run both emulators once, after the last reviewer round's fixes, not after every round (W2966 booted emulators five times).
- Put the emulator back as you found it: English, light theme, font scale 1.0, animations on.

**Break-its**
- Record a break-it for every test the task adds or changes, instrumented and ExUnit tests included, before the first review, and once more, for the tests the rounds added or changed, after the last reviewer round and before the task review; the skill gate refuses the first `stride-android-reviewer` dispatch and the task review until each has a proven entry, matched by the digest of the test's own lines (W2825, W2826, W2836).
- Then break each branch, constant and exception mapping in the changed `src/main` lines once, apart from the per-test breaks, and add a test for every break no test fails (a promised key size, an SDK check, an error mapping); W2827's reviewer found four such changes passing every test, across three rounds (W2827).
- Count each test an ExUnit module-level `for` generates as its own test, and break each value it checks (W2966).
- Give each half of a guard test's rule its own test and its own break: one break of a two-part pattern proves one part (W2829).
- Break the product code, never the test or a test helper; a break that fails the build proves nothing, so break a value, a branch or a string the test reads.
- Run every break-it through `python3 -I .claude/skills/stride-android-testing/scripts/break_it.py <breaks.json>`, `--dry-run` first; never write a break-it script of your own (each task from W2825 to W2829 did, about an hour each). One data file lists each break (file, exact text that occurs once, replacement, command) and the tests it must fail. The script runs them in a scratch copy outside the repository with KSP's incremental build off, checks each restore byte for byte, refuses a failure outside the test's own lines or an exception that is not an assertion, and writes one entry per test to `.stride/.break-it-<task>.json`, the file to name in the task reviewer's dispatch (`references/testing.md`). It copies the tree once at the start and stops when a file it breaks changed in the working tree meanwhile, so edit nothing under `mobile/` while it runs; run the rest with `--only <id> …`, which merges its entries into the record (W2833). Give every break of one Gradle task the same task and its own `--tests` filter: those share one baseline run, and each Test task gets a 3 GB heap, so put all of a batch in one data file rather than one file per test (W2836).
- Name a test `file:line`, any line of the test; a `[row]` suffix with the row's name as JUnit or ExUnit prints it (`File.kt:42[1.0 (1)]`) names a Parameterized row or a value of an ExUnit `for`, one break per row. Each entry carries a digest of the test's lines, so an edit above a test keeps its entry and an edit to the test asks for a new break (W2834).
- Break a screenshot test by changing a colour, padding or string the screen draws and run `verifyRoborazziDebug`; it must fail with a diff image under `build/outputs/roborazzi/`.
- Break an instrumented test on an emulator (W2825 broke `MainActivity` to fail `LaunchTest`).
- Raise a failure of a call the test expects to pass in the test itself, through an inline helper that turns the exception into an `AssertionError` (core:data's `succeeds { }`): an exception thrown on another dispatcher's thread, with no `(message, cause)` constructor for coroutines to rebuild it, carries no line of the test, and the script refuses it (W2834).
- Break each layer of a guard that has two (a framework default and the app's own setting, a framework handler and the app's own reset) alone: a break of one layer passes while the other holds, so give each layer a test of its own, and drop a layer no break can reach. W2834 dropped a `secure_delete` PRAGMA that Android's SQLite build already turns on, and kept the `VACUUM` a test proves.
- Break a concurrency test by removing the atomicity it guards (read, then write outside one `updateData`), so it fails with two winners; a flipped comparison only proves what another test already does (W2827).

**CI**
- android.yml runs ktlint, the unit and screenshot tests, and `connectedDebugAndroidTest` on an API 37.0 `google_apis` x86_64 `pixel_7` emulator.
- The emulator step runs twice at most: the runner presses the menu key before Android's input service starts ("Can't find service: input") and does not retry, so a second identical step runs when the first failed. Keep the two steps the same; `android_project_test.exs` checks it. Drop the second once the runner waits for the input service (upstream pull request #495).
- When a run fails, dispatch `stride-android-ci-triage` with the run id rather than reading its logs here.

## References

- [references/testing.md](references/testing.md): the test kinds with examples, the emulator commands, the break-it record's shape, and what CI runs; read before writing a new kind of test or a break-it.

## Keep this skill current

- Before the first review, add a row to `references/testing.md`'s table for each new test file, update the rows and the example entry of tests the task changed, and check each credited task id with `git log -S` (W2829).
- Add a lesson as one checklist line above, with its task id (and `lesson:<id>` when `mix android.lessons` enforces it), and its story in the reference file, in the same task.
- Correct or delete a line that turned out wrong.
- After editing this skill, load it again with the Skill tool: the project skill gate (`docs/claude-skill-gate.md`) counts only loads made after a skill's SKILL.md last changed.
