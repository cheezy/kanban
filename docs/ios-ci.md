# iOS CI

This document is for anyone who changes the iOS app's CI or reads a failed
run of it. Two workflows run it:
[ios.yml](../.github/workflows/ios.yml) builds and tests the app, and
[ios-rerun.yml](../.github/workflows/ios-rerun.yml) reruns an `ios.yml` run
whose jobs never got a runner. The design is section 15.1 of
[the phase 1 design](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md), and
[mobile/ios/CLAUDE.md](../mobile/ios/CLAUDE.md) lists the names the workflow
relies on.

## Where each test is a gate

On 2026-11-30 the full UI suite failed on CI's Xcode 26.6 and iOS 26.5 in
ways no run on this repository's Macs reproduced: accessibility audits that
judged Dynamic Type and contrast differently, and screens that took longer to
appear. The same tests passed here on iOS 26.5 and 27.2, even under full CPU
load. An audit's verdict depends on the Xcode that runs it, so a gate built on
it fails or passes with the runner image rather than with the change. The
tests are therefore split by what gives the same answer everywhere:

| Where | When | What runs | Blocks |
|---|---|---|---|
| `ios.yml`, the `gate` suite | every push to main or release, every pull request to main, and a manual run | the build for iPhone and iPad, Swift Testing, the drawing suites and `SmokeUITests` | the pull request |
| `mix ios.test` in `after_doing` | each Stride task, before its commit | the whole `Stride` scheme on this Mac, every UI suite with its audits | the task's completion |
| `ios.yml`, the `full` suite | nightly on main, and a manual run with suite `full` | every UI suite with its audits, in `UI_TEST_SHARDS` shards per device | nothing: a red run is a report to look into |

[SmokeUITests](../mobile/ios/StrideUITests/SmokeUITests.swift) signs in with
the stub sign-in, opens each tab and checks an element only that tab's content
shows, then opens a review. It runs no audit. Every other UI suite audits, so
an audit regression still stops a task here, and the nightly run shows how
CI's Xcode judges the same screens.

### The local gate's record

A passing `mix ios.test` ends with a line such as:

```text
iOS test record: commit 0123456789ab with uncommitted changes fedcba987654, Xcode 27.2 (17C52), iPhone 17 (iOS 27.2), the whole scheme, passed 997 in Swift Testing and 80 in XCTest, 2026-11-30T12:34:56Z
```

The commit is `HEAD` when the run began, and the fingerprint is the first 12
hex digits of the SHA-256 of `git diff HEAD` and the untracked files' names,
so it names the exact tree the tests ran on. The line is also appended to
`mobile/ios/build/ios.test.record`, which git ignores. In the iOS hook set the
`after_doing` result carries the line to the task's completion, so a reviewer
can see that the full suite passed on the change, on which Xcode and which
simulator. `Mix.Ios.Record` builds it.

## What a run does

`ios.yml` runs when the app (`mobile/ios/`), the shared files
(`mobile/shared/`), the API contract (`priv/openapi/`) or the workflow itself
changes, every night from the default branch (GitHub runs a schedule only
there), and by hand:

```bash
gh workflow run ios.yml --ref <branch> -f suite=gate
```

Its `env` block pins the runner image, Xcode 26.6, the iOS 26.5 simulator
runtime and XcodeGen.

The `project` job picks the suite: `full` for the schedule or a manual run
with suite `full`, `gate` otherwise. It hands the test job its shard list,
`[0]` for the gate and `[1, ..., UI_TEST_SHARDS]` for the full suite, built
from `UI_TEST_SHARDS` so the two cannot differ. The gate runs two macOS jobs,
an iPhone 17 and an iPad (A16); the full suite runs `UI_TEST_SHARDS` (3) jobs
per device. Each job:

1. Generates `Stride.xcodeproj` from `project.yml`.
2. Prepares its simulator with
   [prepare_simulator.sh](../mobile/ios/scripts/prepare_simulator.sh) and keeps
   its UDID in `SIM_UDID`.
3. Builds once, then tests on `id=$SIM_UDID`.
4. Runs Swift Testing in the iPhone's first job only and the drawing suites
   (`SnapshotTests`, `SharedViewSnapshotTests`) in each device's first job.
   The gate then runs `SmokeUITests`; a full-suite shard runs its share of
   `StrideUITests`, which
   [ui_test_shard.sh](../mobile/ios/scripts/ui_test_shard.sh) deals out by
   suite.

Each job may run 120 minutes. In run 46522128038 (2026-11-30) an iPad job
spent 14 to 27 minutes preparing its simulator and building, and one shard's
UI tests ran 44 minutes without finishing, so the earlier 60-minute limit
cancelled two iPad shards. When a shard's tests near 60 minutes, raise
`UI_TEST_SHARDS` rather than the limit.

## The simulator

`prepare_simulator.sh "<device name>" <iOS version>` finds an available
simulator of that name on that iOS version, creates one when the runner has
none, boots it, and prints its UDID as the last line of standard output.

- A patch release counts: asked for 26.5, it takes a 26.5.1 runtime.
- It asks CoreSimulator for the runtime for up to a minute, since a runner can
  still be loading its runtimes when the job starts.
- It exits 64 on bad arguments and 69 when Xcode has no such runtime or device
  type, and then lists the runtimes the runner has.

Every `xcodebuild` call then names the simulator by its UDID, never by name and
OS. In run 46446890556 (2026-11-30) one job's `xcodebuild` listed only the
placeholder destinations and failed with "Unable to find a device matching the
provided destination specifier", though another job of the same run tested on
the same image. A job that makes its own simulator does not depend on the image
having one.

The script never shuts a simulator down, so a local run leaves it booted.

## Jobs that never got a runner

When GitHub has too few macOS arm64 runners, a job can end "cancelled" with
"The job was not acquired by Runner of type hosted even after multiple
attempts". Such a job has no runner (its `runner_id` is 0) and no steps, so
nothing in the repository ran or can fix it. In run 46446890556, four of the
six jobs ended that way.

`ios-rerun.yml` starts when an `iOS CI` run completes as failed or cancelled.
It reruns the run's failed jobs once (`gh run rerun --failed`) only when all of
these hold:

- It is the run's first attempt, so a second shortage leaves the run cancelled
  for a person to see.
- It is the newest `iOS CI` run on its branch, since a newer push supersedes
  it.
- Every job that did not pass or was not skipped has `runner_id` 0 and no
  steps.

It never reruns a job that started. A test that failed is a defect to find,
not a flake to retry. A run where a started job failed stays failed, with its
never-started jobs, until the next push.

`workflow_run` runs the copy of `ios-rerun.yml` on the default branch, with
this repository's token and `actions: write`, also for a pull request from a
fork. It checks out no code and only calls `gh` against the run that started
it.

## After a failed run

1. Find the job that failed with
   `gh run view <run id> --json jobs`. A job with no runner and no steps was a
   runner shortage: `ios-rerun.yml` reruns it, and nothing needs fixing.
2. For a started job, read its log
   (`gh run view <run id> --log-failed`). An audit failure prints an
   `AUDIT-ISSUE` line that names the element. A failed or timed-out job also
   keeps its result bundles for a week as the artifact
   `results-<device>-<suite>-<shard>`, such as `results-iPad (A16)-gate-0`: download it with
   `gh run download <run id> -n "<artifact name>"` and read the element
   screenshots with `xcrun xcresulttool export attachments`.
3. A failure in the gate is a build, unit, drawing or smoke failure, which
   reproduces here: fix it before merging. A failure only in the nightly full
   suite is a report. Reproduce it here, and when it does not reproduce on
   this Mac's simulators, it is a difference of CI's Xcode, not a defect of
   the change; record it in the `stride-ios-versions` skill.
4. Reproduce it on this Mac's iOS 26.4 simulators. The iPad (A16) and iPhone 17
   on 26.4 are the closest to CI's 26.5. Check which commit the run built
   (`headSha`) first: a later commit may already change the failing test.
5. A cancelled run hides the suites it never reached, so run those on the 26.4
   simulators too.

`repository_layout_test.exs` checks both workflows: the two suites and the
schedule, the shard matrix, that `SmokeUITests` audits nothing, the simulator
step and the UDID destinations, the script's argument checks, and the rerun
conditions.
