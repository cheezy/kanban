# Stride Android: commands

The commands an Android task runs, in full. Gradle commands run in
`mobile/android`; mix commands run at the repository root with `MIX_ENV=test`.

## The environment

- `JAVA_HOME` is Temurin 17 here
  (`/Library/Java/JavaVirtualMachines/temurin-17.jdk/Contents/Home`); JDK 26 is
  installed too, and the build fails on it in ways that look unrelated.
  `/usr/libexec/java_home -v 17` prints the path.
- `ANDROID_HOME` is `~/Library/Android/sdk`. The hook's shell may not have it;
  `test/android_checks.sh` falls back to that folder.
- The emulators: `Pixel_7_API_37` (phone) and `Pixel_Tablet_API_37` (tablet).
  `Pixel_7_API_35` and `Pixel_Tablet_API_35` are from before W2825 and are not
  used. List them with `$ANDROID_HOME/emulator/emulator -list-avds`.

## Gradle

| What | Command |
|---|---|
| The hook's Gradle step | `./gradlew ktlintCheck lintDebug testDebugUnitTest verifyRoborazziDebug assembleDebugAndroidTest --console=plain` |
| Build every module's test APK | `./gradlew assembleDebugAndroidTest` |
| Build the app | `./gradlew assembleDebug` |
| Fix formatting | `./gradlew ktlintFormat`, then read what it changed |
| One module's tests | `./gradlew :feature:review:testDebugUnitTest` |
| One class or test | `./gradlew :app:testDebugUnitTest --tests 'com.stridelikeaboss.app.SmokeTest'` |
| Record screenshots | `./gradlew recordRoborazziDebug` (or one module's `:app:recordRoborazziDebug`) |
| Compare screenshots | `./gradlew verifyRoborazziDebug` |
| Lint | `./gradlew lintDebug` |
| Emulator tests | `./gradlew :app:connectedDebugAndroidTest :core:auth:connectedDebugAndroidTest` (every connected device; `app` and `core:auth` have instrumented tests, W2827) |
| Install | `./gradlew installDebug` |
| Dependencies of a module | `./gradlew :app:dependencies --configuration debugRuntimeClasspath` |

Test reports land in each module's `build/reports/tests/`, screenshot
comparisons in `build/outputs/roborazzi/`. Search a Gradle log for
`FAILED`, `e: file://` (a Kotlin compile error) and `What went wrong:`.

The configuration cache and the build cache are on. After changing
`build-logic` the first run reconfigures and takes longer; that is not a hang.

## Emulators

Start one, wait for it to boot, run, and leave it running for the next run:

```bash
"$ANDROID_HOME/emulator/emulator" -avd Pixel_7_API_37 -no-snapshot-save -no-boot-anim
```

```bash
"$ANDROID_HOME/platform-tools/adb" wait-for-device shell 'while [ "$(getprop sys.boot_completed)" != 1 ]; do sleep 1; done'
```

Run the emulator in the background. With two emulators up,
`connectedDebugAndroidTest` runs on both; to run on one, set
`ANDROID_SERIAL=emulator-5554` (the serial `adb devices` shows). Run one device
at a time when a failure needs reading.

Look at the app with `adb shell am start -n com.stridelikeaboss.app/.MainActivity`
and `adb exec-out screencap -p > <scratchpad>/screen.png`. Dark mode:
`adb shell cmd uimode night yes` (and `no`). Font scale: `adb shell settings put
system font_scale 2.0` (and `1.0`). Locale: change it in the emulator's settings,
or test it through Robolectric qualifiers. Put every setting back when done.

## The hook

- `./android_dev.sh` copies `.android_dev.md` over `.stride.md`; `./stride_dev.sh`
  copies the Phoenix set back. Never commit `.stride.md`.
- `after_doing` runs `bash test/android_checks.sh`, then commits with
  `git add -A` (everything but `.stride.md`).
- `test/android_checks.sh` runs, in order: `mix android.lessons` on the lines
  the branch adds; `mobile/android/audit.sh --check`; the ExUnit tests of the
  mobile generators; the Gradle step (skipped while `settings.gradle.kts` is
  missing; refused without an executable `gradlew` or a
  `distributionSha256Sum`); then `test/ios_elixir_checks.sh`, which runs the
  ExUnit tests that read `mobile/` when the change stays in `mobile/`, the app
  workflows, the app skills and the mobile strings, and the whole Phoenix suite
  otherwise.
- To run it as the hook does: `env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin bash test/android_checks.sh`.
  With `env -i` there is no `JAVA_HOME`, as in the hook's own shell, and
  `/usr/bin/java` would pick the newest JDK, whose times fail the screenshots
  (W2845): the script then takes the JDK 17 its `release` file names in the
  usual JDK folders.
- When `after_doing` fails, read `.stride/.hook-result-after_doing.json` for
  the failing step before changing anything.

## mix

| What | Command |
|---|---|
| The lessons on the lines the branch adds | `MIX_ENV=test mix android.lessons` |
| The lessons on every file | `MIX_ENV=test mix android.lessons --all` |
| The project's guard tests | `MIX_ENV=test mix test test/kanban/mobile/android_project_test.exs test/kanban/android_hook_scripts_test.exs` |
| The generators | `MIX_ENV=test mix mobile.strings`, `mobile.tokens`, `mobile.api` |
| Their staleness tests | `MIX_ENV=test mix test test/kanban/mobile/ test/mix/tasks/mobile/` |

## CI

`.github/workflows/android.yml` runs on a push to main or release and on pull
requests that touch `mobile/android/`, `mobile/shared/`, `priv/openapi/` or the
workflow, apart from Markdown alone. Jobs: `project` (is there a Gradle
project), `build` (AGP pin check, `assembleDebug`, `ktlintCheck`,
`lintDebug`, `testDebugUnitTest`, `verifyRoborazziDebug`, test results kept for a week on
failure), and `instrumented` (`connectedDebugAndroidTest` on an API 37.0
google_apis x86_64 pixel_7 emulator, with one retry step). Read a run with
`gh run view <id>`; for a failure, dispatch `stride-android-ci-triage`.
