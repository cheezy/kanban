# iOS CI

This document is for anyone who changes the iOS app's CI or reads a failed
run of it. Two workflows run it:
[ios.yml](../.github/workflows/ios.yml) builds and tests the app, and
[ios-rerun.yml](../.github/workflows/ios-rerun.yml) reruns an `ios.yml` run
whose jobs never got a runner. The design is section 15.1 of
[the phase 1 design](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md), and
[mobile/ios/CLAUDE.md](../mobile/ios/CLAUDE.md) lists the names the workflow
relies on.

## What a run does

`ios.yml` runs when the app (`mobile/ios/`), the shared files
(`mobile/shared/`), the API contract (`priv/openapi/`) or the workflow itself
changes. Its `env` block pins the runner image, Xcode 26.6, the iOS 26.5
simulator runtime and XcodeGen.

It runs six macOS jobs: an iPhone 17 and an iPad (A16), each in
`UI_TEST_SHARDS` (3) shards. Each job:

1. Generates `Stride.xcodeproj` from `project.yml`.
2. Prepares its simulator with
   [prepare_simulator.sh](../mobile/ios/scripts/prepare_simulator.sh) and keeps
   its UDID in `SIM_UDID`.
3. Builds once, then tests on `id=$SIM_UDID`.
4. Runs Swift Testing in the iPhone's first shard only, the drawing suites
   (`SnapshotTests`, `SharedViewSnapshotTests`) in each device's first shard,
   and its share of `StrideUITests`, which
   [ui_test_shard.sh](../mobile/ios/scripts/ui_test_shard.sh) deals out by
   suite.

Each job may run 120 minutes. In run 46522128038 (2026-11-30) an iPad job
spent 14 to 27 minutes preparing its simulator and building, and one shard's
UI tests ran 44 minutes without finishing, so the earlier 60-minute limit
cancelled two iPad shards. When a shard's tests near 60 minutes, raise
`UI_TEST_SHARDS` and the matrix's `shard` list together rather than the limit.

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
   `results-<device>-shard-<n>`: download it with
   `gh run download <run id> -n "<artifact name>"` and read the element
   screenshots with `xcrun xcresulttool export attachments`.
3. Reproduce it on this Mac's iOS 26.4 simulators. The iPad (A16) and iPhone 17
   on 26.4 are the closest to CI's 26.5. Check which commit the run built
   (`headSha`) first: a later commit may already change the failing test.
4. A cancelled run hides the suites it never reached, so run those on the 26.4
   simulators too.

`repository_layout_test.exs` checks both workflows: the shard matrix, the
simulator step and the UDID destinations, the script's argument checks, and
the rerun conditions.
