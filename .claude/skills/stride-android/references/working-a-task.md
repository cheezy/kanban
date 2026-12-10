# Stride Android: how the first tasks went

The stories behind the `stride-android` checklist. Read when planning a task.

## W3049: the Android hook mode

W3049 added `./android_dev.sh`, `.android_dev.md` and `test/android_checks.sh`,
before the Gradle project existed. The script skips the Gradle step while
`mobile/android/settings.gradle.kts` is missing, the same guard android.yml
uses, and refuses to run once the project exists if:

- `mobile/android/gradlew` is missing or not executable (it never falls back to
  a `gradle` on the PATH);
- `gradle-wrapper.properties` has no `distributionSha256Sum`, so the wrapper
  would run whatever distribution it downloads unchecked.

Then it runs the Phoenix half through `test/ios_elixir_checks.sh`, which takes
the fast path (the tests that read `mobile/`) when the change stays in
`mobile/`, the app workflows, the mobile strings and the app skills.

What W3049 missed: the hook's shell. Every check passed by hand, because the
agent's shell is a login shell and `~/.bash_profile` exports `ANDROID_HOME`.
The Stride hook runs a non-login shell, so the first real run, in W2825, failed
with "SDK location not found". W2825 fixed it in the script and added three
tests to `test/kanban/android_hook_scripts_test.exs`. The lesson: when a task
changes a hook script, run the script in an environment as bare as the hook's,
not only in your own shell.

## W2825: the Gradle project

Estimated medium, came out large: 150 minutes. What it built:

- the Gradle 9.9.3 wrapper, pinned by `distributionSha256Sum`;
- `settings.gradle.kts` with 13 modules, `FAIL_ON_PROJECT_REPOS` and
  `includeBuild("build-logic")`;
- the version catalog, every version exact (AGP 9.5.3, Kotlin 2.5.0, KSP
  2.3.15, Compose BOM 2026.12.00, Hilt 2.61, Roborazzi 1.81.0, Robolectric
  4.18.1, ktlint-gradle 15.0.0 with ktlint 1.8.0);
- six convention plugins in `build-logic`;
- a Hilt placeholder app in Geist with only the INTERNET and
  ACCESS_NETWORK_STATE permissions and an HTTPS-only network security config
  (cleartext to a local server in debug only);
- `SmokeTest`, `PlaceholderScreenshotTest` (light and dark, images committed;
  W2833 replaced the placeholder with the shell and `AppShellScreenshotTest`)
  and the instrumented `LaunchTest`;
- `test/kanban/mobile/android_project_test.exs` and `font_parity_test.exs`.

What it hit, in order:

1. `checkDebugAarMetadata` failed: Compose 1.13.1 needs compile SDK 37.1 or
   later. Fixed with `compileSdkMinor = 2`; the target stays 37.
2. Hilt's processors could not read Kotlin 2.5 metadata: Dagger 2.61 bundles a
   `kotlin-metadata-jvm` that reads up to 2.4. Fixed by putting
   `kotlin-metadata-jvm` at the Kotlin version on the KSP classpath.
3. Robolectric needs JDK 21 for SDK 35 and later, and the build pins JDK 17, so
   the JVM tests run SDK 34 (`robolectric.properties`). The emulator tests run
   API 37.
4. aapt rejected the font licence in `res/font`; it moved to
   `src/main/assets/licenses/`. Font resource names are lower case.
5. The emulator image is `android-37.0`; a bare `37` in android.yml named no
   package, so `EMULATOR_API_LEVEL` is `"37.0"`.
6. The `after_doing` hook failed on `ANDROID_HOME` (W3049's miss above).
7. Roborazzi images recorded on this Mac matched CI's Linux runner at a
   tolerance of 0, so the one tolerance is 0.

How it was verified: `assembleDebug`, ktlint, lint, unit and Roborazzi
locally; a clean clone with only `HOME`, `PATH`, `JAVA_HOME` and `ANDROID_HOME`
built; `connectedDebugAndroidTest`, install and a cold launch on both
emulators; and android.yml run 48065503180 on the branch, pushed early with the
user's permission, passed every job.

The review (one round, changes requested, five findings, all fixed):

1. The instrumented `LaunchTest` had no break-it. Fixed by breaking
   `MainActivity` and watching `LaunchTest` fail on the emulator.
2. `repository_layout_test.exs` gained seven committable paths with no
   break-it. Fixed by ignoring the wrapper folder and watching it fail.
3. A comment credited android.yml's AGP check to W2780, a docs task;
   `git log -S` showed W2775 added it.
4. README still said the emulator was API 35 and that the build jobs were
   skipped, after the task changed both.
5. The ktlint exclude matched `/build/` in `File.path`, which on Windows holds
   backslashes; fixed with `invariantSeparatorsPath`.

Each was the kind of thing a fixed step catches: a break-it for every new
test, `git log -S` for every credited task id, a grep for every value the task
changes, and a look at path separators in build logic.

## After W2825: the emulator runner

android.yml run 48161097853 failed with no test run: the emulator runner
pressed the menu key (`adb shell input keyevent 82`) the moment
`sys.boot_completed` read 1, and Android's input service had not started
("cmd: Can't find service: input"). The runner tries once. The fix (commit
5156e433f) is a second, identical step that runs only when the first failed;
a real test failure fails both. `android_project_test.exs` checks that the two
steps match. Drop the second once the runner's release waits for the input
service (upstream pull request #495).

## The goal ahead

Phase 1c's first goal (G545) is built: W2826 (the generated client), W2966
(the App Links callback), W2827 (`TokenStore` in `core:auth`), W2828
(`ApiClient` with the version header, refresh on 401, the read retry and the
426 Update required screen) and W2829 (the Sign in screen with AppAuth, a
Custom Tab and PKCE, and the approval key). So are W2830 (the Compose colour
scheme, type and radii generated from the tokens, and `StrideButtonDefaults`)
and W2831 (`strings.xml` for all seven locales and the per-app language list).
The board names the task that follows; read the design's section for the
screen it builds before planning it.
`stride-android-data` holds what the iOS app learned about each.
