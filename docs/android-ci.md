# Android CI

This document is for anyone who changes the Android app's CI or reads a failed
run of it. Two workflows run it:
[android.yml](../.github/workflows/android.yml) builds and tests the app, and
[android-rerun.yml](../.github/workflows/android-rerun.yml) reruns an
`android.yml` run whose jobs never got a runner. The design is section 15.1 of
[the phase 1 design](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md), and
[mobile/android/CLAUDE.md](../mobile/android/CLAUDE.md) lists the names the
workflow relies on. [iOS CI](ios-ci.md) is the iOS app's twin of this page.
[android-release.yml](../.github/workflows/android-release.yml) tests nothing: it
signs and uploads a build, and [Android Release](android-release.md) describes it.

## Where each test is a gate

| Where | When | What runs | Blocks |
|---|---|---|---|
| `android.yml`, the `gate` suite | every push to main or release, every pull request to main, and a manual run | the build, ktlint, Android lint, the unit and screenshot tests, and one emulator test for each flow of the design's section 19.3 | the pull request |
| The `after_doing` hook | each Stride task, before its completion | the same checks without an emulator, and a check that `mobile/android/audit.sh` passed on both emulators for each screen the task changed ([Android Accessibility](android-accessibility.md)) | the task's completion |
| `android.yml`, the `full` suite | a manual run with suite `full` | the build job again, and every module's emulator tests but the accessibility audit | nothing: a red run is a report to look into |

Until W2864 every change ran every module's emulator tests, on a phone alone.
Those tests now run when someone starts the `full` suite by hand, on a phone and
a tablet, and a change runs only the flows. A task still runs the emulator tests of the modules it changes
on both of this Mac's emulators before it completes.

### The gate's flows

| Flow | The gate's test |
|---|---|
| Sign-in against the stub page | `SignInTest#allowSignsInAndShowsTheApp` |
| Approve with a match | `ApproveFlowTest#aMatchApprovesTheReviewAndNextOpensTheNextOne` |
| Approve with no match | `ApproveFlowTest#aFingerThatDoesNotMatchLeavesTheReviewOpen` |
| Request changes | `RequestChangesFlowTest#requestsChangesFromAReview` |
| The large-change guard | `LargeChangeFlowTest#aLargeChangeIsGuardedOnAPhoneAndApprovedOnATablet` |
| Promote to Ready | `PromoteFlowTest#movesTwoTasksToReady` |

[FlowSuite](../mobile/android/app/src/androidTest/kotlin/com/stridelikeaboss/app/FlowSuite.kt)
names their classes, and the gate runs that one suite. The flows start the
debug build with its stub sign-in, whose fingerprint prompt matches at once, or
closes with no match first and matches on the next press, as the launch asks
([the stub modes](android-sign-in.md)). The stub stands behind the same
interface as the real prompt and lives only in `app/src/debug`, so a release
build has neither it nor a way round the prompt.

`connectedDebugAndroidTest` passes a run that left a test out or skipped one,
and even one whose app never installed. So CI runs both suites through
[emulator_tests.sh](../mobile/android/emulator_tests.sh). After the gate's
tests it runs [check_flows.sh](../mobile/android/check_flows.sh), which reads
the results and fails unless each flow above ran and nothing was skipped.
After the full suite it fails unless at least one test ran in each module that
has emulator tests. The emulator jobs that passed before 23 December 2026 had
no such check: their logs show failed installs, so do not read them as tested.
The full suite leaves
`FlowSuite` out by name and still runs the same tests, once, under their own
classes.

To rename a flow's test or add one, change the test, `FlowSuite` when the
class is new, the list in `check_flows.sh`, `@android_gate_flows` in
`test/kanban/app_workflows_test.exs` and the table above together.

## What a run does

`android.yml` runs when the app (`mobile/android/`), the shared files
(`mobile/shared/`), the API contract (`priv/openapi/`) or the workflow itself
changes, and by hand. It has no schedule:

```bash
gh workflow run android.yml --ref <branch> -f suite=gate
```

Its `env` block pins the JDK and the emulator image. The `project` job picks
the suite, `full` for a manual run with suite `full` and
`gate` otherwise, and hands the emulator jobs the Gradle arguments that run
it. The full suite goes on to the other modules after one module's tests fail.
Then two kinds of job run side by side:

1. The build job: `assembleDebug`, `ktlintCheck`, `lintDebug`,
   `testDebugUnitTest` and `verifyRoborazziDebug`.
2. One emulator job for each device profile, `pixel_7` and `pixel_tablet`.
   Neither stops the other when it fails, so a run always answers for both.

An emulator job first checks that `avdmanager` knows its profile. A runner
image can carry command-line tools older than a profile, so the step installs
a newer release when the name is unknown, and fails by name when that does not
help, rather than leave an emulator that never boots. A download that failed,
or a list `avdmanager` could not give, fails with a message of its own.

It then builds the app and its tests before any emulator starts, so the two do
not compete for the runner's cores. The emulator gets the storage and memory the `env` block names: with neither set,
the tablet had no room to install the app.

The tests run in two identical steps, the second only when the first failed:
the emulator runner can fail before any test when Android's input service
starts late. A failure that repeats is real, unless the run says that Android
itself restarted.

CI's emulators run API 36, one below the app's target. A runner has no graphics
card, and there the API 37 image's graphics process aborts within a minute and
takes Android's package service with it, so no app installs. The same crash is
described in [another project's report](https://github.com/rock3r/clockblock/issues/122).
The API 37 emulators on a Mac do not have it, so a task still tests API 37
there. Try `EMULATOR_API_LEVEL: "37.0"` again when a new emulator release or
system image fixes the crash.

## Jobs that never got a runner

GitHub can end a job "cancelled" without ever giving it a runner. Such a job
has a `runner_id` of 0 and no steps, so nothing in the repository can fix it.
`android-rerun.yml` reruns the failed jobs of an `Android CI` run once, only
when it was the run's first attempt, no newer run exists on its branch, and
every job that did not pass never got a runner. It never reruns a job that
started. It is `ios-rerun.yml` with the other workflow's name;
[iOS CI](ios-ci.md#jobs-that-never-got-a-runner) has the reasons for each
condition.

## After a failed run

1. Find the job that failed with `gh run view <run id> --json jobs`, or
   dispatch the `stride-android-ci-triage` agent with the run id. A job with no
   runner and no steps needs nothing: `android-rerun.yml` reruns it.
2. Read the failed step's log with `gh run view <run id> --log-failed`. A step
   that says `no device profile named` names its own cause. `the gate flow …
   did not run` and `no emulator test ran in …` mean a test was left out or the
   app never installed: look above it for `Failed to install APK`. `Android
   itself restarted` means the emulator's system crashed under the tests: read
   the emulator's log, in the results of step 3, for `Abort message`.
   `sdkmanager could not install` and `avdmanager could not list` are the SDK
   tools or the network, so rerun the job once.
3. Download the results, which a failed or cancelled job keeps for a week:
   `gh run download <run id> -n "<artifact name>"`.

   | Artifact | Holds |
   |---|---|
   | `android-test-results` | the build job's screenshot differences, test results and reports |
   | `android-emulator-<profile>-<suite>-results` | an emulator job's results and reports, and the emulator's log, `logcat-<device>.txt` |
   | `android-emulator-<profile>-<suite>-attempt-1` | the first attempt's, kept even when the second passed |

4. Reproduce it here on `Pixel_7_API_37` or `Pixel_Tablet_API_37`. This runs
   the gate as CI does:

   ```bash
   cd mobile/android
   ./emulator_tests.sh gate :app:connectedDebugAndroidTest -Pandroid.testInstrumentationRunnerArguments.class=com.stridelikeaboss.app.FlowSuite
   ```

A failure in the gate is fixed before merging. A failure only in the full
suite is a report: reproduce it, then fix it as a defect of its own.

## The guards

- `test/kanban/app_workflows_test.exs` pins the gate's flows, checks that no
  flow can leave itself out, and holds `android-rerun.yml` to
  `ios-rerun.yml`.
- `test/kanban/mobile/android_workflow_test.exs` runs the workflow's own shell
  steps, `emulator_tests.sh` and `check_flows.sh` against made-up devices and
  results.
- `test/kanban/mobile/android_project_test.exs` checks that the two emulator
  steps are the same and that a release build has no stub.

These are ExUnit tests, and the Elixir workflow skips a pull request that
changes only `mobile/`. On such a pull request `check_flows.sh` alone guards
the list; the rest run on the next change outside `mobile/`, on main, and in
the Android hook before each task's commit.
