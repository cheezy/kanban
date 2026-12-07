# iOS CI

This document is for anyone who changes the iOS app's CI or reads a failed
run of it. Two workflows run it:
[ios.yml](../.github/workflows/ios.yml) builds and tests the app, and
[ios-rerun.yml](../.github/workflows/ios-rerun.yml) reruns an `ios.yml` run
whose jobs never got a runner. A third,
[ios-release.yml](../.github/workflows/ios-release.yml), signs the app and
uploads it to TestFlight when an `ios-v*` tag is pushed; it runs no test, and
[iOS Release](ios-release.md) describes it. The design is section 15.1 of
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
| `ios.yml`, the `gate` suite | every push to main or release, every pull request to main, and a manual run | the build for iPhone and iPad, Swift Testing, the drawing suites, `SmokeUITests` and one UI test for each flow of the design's section 19.2, with no audit | the pull request |
| `mix ios.test` | each Stride task, before its completion; the whole scheme once before a TestFlight build | the task's changed suites on an iPhone on this Mac, with the audits off unless `--audits` is given (W3012) | the task's completion, by the agent's own run |
| `ios.yml`, the `full` suite | nightly on main, and a manual run with suite `full` | every UI suite with every audit (`TEST_RUNNER_STRIDE_AUDITS=1`), in `UI_TEST_SHARDS` shards per device, plus Swift Testing, the drawing suites and `SmokeUITests` on an iOS 26.5 iPhone | nothing: a red run is a report to look into |

[SmokeUITests](../mobile/ios/StrideUITests/SmokeUITests.swift) signs in with
the stub sign-in, opens each tab and checks an element only that tab's content
shows, then opens a review. It runs no audit. Every other UI suite audits when
the run asks for it: a task's run leaves the audits off and the app's
animations off to save time (apart from a test that keeps the animations for
a race only they open, D492), `mix ios.test --audits` turns both back on, and
the nightly run audits everything and shows how CI's Xcode judges the same
screens. A full audit also runs before each TestFlight build.

The gate also runs one test for each UI flow that section 19.2 of the
[phase 1 design](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md#192-ios) names, on
the iPhone and on the iPad (W2821):

| Flow | The gate's test |
|---|---|
| Sign-in against the stub page | `SignInUITests/testSignsInThroughAStubAuthorizationPage` |
| Approve with a Face ID match | `ReviewUITests/testApprovingShowsTheToastAndNextOpensTheNextReview` |
| Approve with no Face ID match | `ReviewUITests/testAFaceThatDoesNotMatchLeavesTheReviewOpen` |
| Request changes | `RequestChangesUITests/testRequestsChangesFromAReview` |
| The large-change guard | `LargeChangeUITests/testOffersTheWebInsteadOfApprove` |
| Promote to Ready | `PromoteUITests/testMovesTwoTasksToReady` |

The workflow names each test, so the gate stays short: the gate runs with no
`TEST_RUNNER_STRIDE_AUDITS`, so the audits these tests call return at once, and
none of them opens another app. The large-change guard's test that follows the
web button into Safari stays in the nightly suite, where CI took more than 10
seconds to show Safari (W2814). The nightly suite still runs every test of
these suites with the audits on. The iOS 26 job runs `SmokeUITests` without
the flow tests. To rename a gate test, change `ios.yml` and `@gate_flows` in
`test/kanban/repository_layout_test.exs` together.

Two checks keep a flow from leaving the gate without a failure. The step
itself looks for each named test's declaration in its suite's file before it
asks `xcodebuild` for it, and stops the job when none has that name, so a
renamed or removed test fails a pull request that changes only `mobile/`,
which the Elixir workflow skips. `repository_layout_test.exs` holds the rest:
each test is declared in a class named after its file and not in a comment,
its body has no `XCTSkip` and no `return`, the scheme skips no test, the step
has no condition, no `continue-on-error` and no `-skip-testing`, nothing
changes the list after it is built, and the suite name and the pull request
trigger are what the gate reads. An exploratory session made each of those
edits and every guard passed before these checks (W2821).

Later sessions in the same task found more, and the guards now refuse these
too. A gate suite's file holds no `XCTSkip`, no block comment and no `#if`
anywhere, so a skip in set-up or a test compiled out cannot hide behind an
unchanged declaration. A gate test also calls no helper that can skip for it:
the guard collects the UI test target's helpers that name `XCTSkip`, and the
helpers that call one, such as `launchOnIPadLyingDown`, and refuses a gate
test that calls any. `test/kanban/app_workflows_test.exs` reads the whole
test selection of the Swift Testing and Snapshot tests steps with their
comments left out: the Swift Testing step runs `StrideTests` and
`StrideKitTests` and skips the three drawing suites and nothing else, and the
Snapshot tests step names those three and skips nothing. The suites named
`...SnapshotTests` on disk must be those three, and every UI test class must
be named after its file, one class per file, since the nightly shards are
dealt by file name.

These guards are ExUnit tests, and the Elixir workflow skips a pull request
that changes only `mobile/`. On such a pull request only the step's own name
check runs; the guards run on the next change outside `mobile/` and on main.

### The local gate's record

A passing `mix ios.test` ends with a line such as:

```text
iOS test record: commit 0123456789ab with uncommitted changes fedcba987654, Xcode 27.2 (17C52), iPhone 17 (iOS 27.2), the whole scheme, audits off, passed 997 in Swift Testing and 80 in XCTest, 2026-11-30T12:34:56Z
```

The commit is `HEAD` when the run began, and the fingerprint is the first 12
hex digits of the SHA-256 of `git diff HEAD` and the untracked files' names
and contents, so it names the exact tree the tests ran on. Arguments passed on
to `xcodebuild` after `--` are named too (`the whole scheme with xcodebuild
arguments ...`), so a narrowed run never reads as the whole scheme. `audits on`
or `audits off` says whether the run audited (`--audits`). The line is
also appended to `mobile/ios/build/ios.test.record`, which git ignores.
`Mix.Ios.Record` builds it.

The whole suite takes longer than Claude Code's 900-second hook limit, and a
killed hook does not block the completion it guards: on W2797 and W2817 a task
went to Done untested and uncommitted. So the iOS `after_doing` no longer runs
the suite. Until W3012 it ran `mix ios.recorded`, which passed only when the
record held a passing run of the whole scheme for the code as it was, and
`mix ios.test` refused a run that repeated one already made. Together they
forced a 40-minute whole-scheme run after every small change: W3012 ran it
four times. Now `after_doing` runs only the Elixir checks and the commit. A
task runs its changed suites, and after a failure only the tests that failed;
the whole scheme runs nightly in CI and once before a TestFlight build.
`mix ios.recorded` still checks the record by hand. The skill gate refuses an
agent's edit or removal of the record and the old run log; only the user
clears them.

## What a run does

`ios.yml` runs when the app (`mobile/ios/`), the shared files
(`mobile/shared/`), the API contract (`priv/openapi/`) or the workflow itself
changes, every night from the default branch (GitHub runs a schedule only
there), and by hand:

```bash
gh workflow run ios.yml --ref <branch> -f suite=gate
```

Its `env` block pins Xcode 27.2, the iOS 27.2 simulator runtime, the Xcode
26.6 and iOS 26.5 of the nightly iOS 26 job, XcodeGen and the shard and worker
counts. The runner images are named in the test job's `runs-on`, which cannot
read the `env` block: GitHub's `xcode-27` image, and `macos-26` for the iOS 26
job. Since W3015 (2026-12-02) CI runs the Xcode this Mac runs, so the nightly
audits judge as a task's `--audits` run does and serve as the audit sweep
before a TestFlight build; until then CI ran Xcode 26.6 and iOS 26.5 alone.

The `project` job picks the suite: `full` for the schedule or a manual run
with suite `full`, `gate` otherwise. It hands the test job its shard list,
`[0]` for the gate and `[1, ..., UI_TEST_SHARDS]` for the full suite, built
from `UI_TEST_SHARDS` so the two cannot differ. The gate runs two macOS jobs,
an iPhone 17 and an iPad (A16); the full suite runs `UI_TEST_SHARDS` (3) jobs
per device, plus one iPhone 17 job on iOS 26.5 (the `ios26` include the
project job hands the matrix), which runs Swift Testing, the drawing suites and
`SmokeUITests` so iOS 26 is still tested. Each job:

1. Generates `Stride.xcodeproj` from `project.yml`.
2. Prepares its simulator with
   [prepare_simulator.sh](../mobile/ios/scripts/prepare_simulator.sh) and keeps
   its UDID in `SIM_UDID`.
3. Builds once, then tests on `id=$SIM_UDID`.
4. Runs Swift Testing in the iPhone's first job only and the drawing suites
   (`SnapshotTests`, `SharedViewSnapshotTests` and `ScreenSnapshotTests`, which
   draws every screen in every state) in each device's first job.
   The gate then runs `SmokeUITests` and the section 19.2 flow tests; a
   full-suite shard runs its share of `StrideUITests`, which
   [ui_test_shard.sh](../mobile/ios/scripts/ui_test_shard.sh) deals out by
   suite. The UI tests run on `UI_TEST_WORKERS` (2) clones of the simulator
   at once (`-parallel-testing-worker-count`), as `mix ios.test` does on a
   Mac: the scheme marks `StrideUITests` parallelizable, so each test class
   goes to the next free clone rather than one class after another. Shard 0,
   the gate's tests and `SmokeUITests` alone in the iOS 26 job, runs on one
   simulator: a pull request waits on the gate, and the load of two clones is
   the first suspect when a nightly shard fails.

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
- It takes only a runtime that lists the device type. Xcode 27.2 also
  installs a 27.2 runtime for the iPhone Duo alone
  (`iOS-27-2-iPhone19-4`), whose build sorts after the main one; before W3015
  the script picked it for an iPhone 17 and could not create the simulator.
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
3. A failure in the gate is a build, unit, drawing, smoke or flow test
   failure, which reproduces here: fix it before merging. A failure only in the nightly full
   suite is a report. Reproduce it here, and when it does not reproduce on
   this Mac's simulators, look first at the runner (its load, or the two
   simulator clones running at once), then at the image; it is not a defect
   of the change. Record it in the `stride-ios-versions` skill.
4. Reproduce it on this Mac's iOS 27.2 iPhone 17 and iPad (A16), which run the
   same Xcode and iOS as CI's jobs since W3015. Only a failure in the job named
   "..., iOS 26" goes to an iOS 26 simulator: the approved ones run 26.4, and
   this Mac also has the 26.5 runtime that job uses. Check
   which commit the run built (`headSha`) first: a later commit may already
   change the failing test.
5. A cancelled run hides the suites it never reached, so run those on the 27.2
   simulators too.

`test/kanban/app_workflows_test.exs` checks both workflows: the two suites and the
schedule, the shard matrix, that `SmokeUITests` audits nothing and shard 0
sets no audit, the simulator step and the UDID destinations, the script's
argument checks, and the rerun conditions.
`test/kanban/repository_layout_test.exs` checks that the gate names one
existing test for each section 19.2 flow, on both devices, and that its
large-change test opens nothing outside the app.

## CI run history

Runs of `ios.yml` that taught the iOS app something, newest first. The rules
they led to are in the [stride-ios-versions skill](../.claude/skills/stride-ios-versions/SKILL.md),
and their lessons in its [CI reference](../.claude/skills/stride-ios-versions/references/ci.md).

### Run 47673077105: the nightly before 1.0.0 beta 2 (2026-12-06)

The nightly of 2026-12-06 tested commit aa3c2d80b, before the second beta's
changes. Its iOS 26.5 job failed `ScreenSnapshotTests` for the shell's
review, boards and agents tabs, whose light and dark drawings ended 17 to 20
rows apart where 12 were allowed; this Mac's iOS 26.4 iPhone 17 failed the
same three. The rows only the light drawing reached held the glass tab
bar's shadow, which iOS 26 runs on to the window's last row in light,
weakening from 13 or 14 off the background to 4 or 7 and narrowing as it
goes, or keeping its full width on the boards tab, so the test now ends a
drawing above such a fading shadow, one whose rows stay within 16 off and fade
to half their strength, and still holds the two ends within 12 rows (W3041,
and the
[stride-ios-testing skill](../.claude/skills/stride-ios-testing/SKILL.md)).
Its other 22 UI failures, on two iPad shards and one iPhone shard, and the
three shards cancelled at the 120-minute limit, looked like the runners' load:
single tests ran up to 1467 seconds and one runner crashed on a stalled wait,
while the gate passed on the same commit.

### W2822: releases get a workflow of their own (2026-12-05)

Signing and the TestFlight upload went into a new workflow,
`ios-release.yml`, not into `ios.yml`, for three reasons. `ios.yml` reads no
secret, so a pull request from a fork runs it, and a release job would end
that. `ios-rerun.yml` reruns a failed `ios.yml` run by the workflow's name,
and a release must never be sent again by a rerun nobody asked for. And
`ios.yml` starts on branch pushes only, so a tag never starts it. `ios.yml`
changed in its header comment alone, and every pin on it holds.
[iOS Release](ios-release.md) has the rest. No release has run yet, and CI
was not run for this change.

### W2821: the gate runs the section 19.2 flows (2026-12-05)

Not a run but a change: the gate's shard 0 names one UI test for each flow
of the design's section 19.2 beside `SmokeUITests`, on the iPhone and on the
iPad, with no audit and on one simulator. Until then only the nightly suite,
which blocks nothing, ran those flows. The large-change flow got a test of
its own for the gate, `testOffersTheWebInsteadOfApprove`, which stops at the
guard and opens no Safari. The six tests passed on this Mac's iOS 27.2
iPhone 18 Pro and iPad (A16); no CI run has shown the gate's time with them
yet. The added `func test` re-dealt the nightly shards: `UpdateRequiredUITests`
moved from shard 3 to 1, `LaunchUITests` from 1 to 2 and `SmokeUITests` from
2 to 3.

The last nightly run before the change, 47371383823 (2026-12-04, head
9ac33f32), is no evidence either way for these flows: five of its seven
macOS jobs never got a runner, its iOS 26 job passed, and its one shard that
ran (iPad, shard 3) failed 4 of 44 tests, none of them one of the six.

### W3015: CI moves to Xcode 27.2 and runs the UI tests in parallel (2026-12-02)

Not a run but a change made after the runs below: both suites moved to the
`xcode-27` image with Xcode 27.2 and iOS 27.2, the full suite kept one iPhone
job on Xcode 26.6 and iOS 26.5, each job runs its UI tests on
`UI_TEST_WORKERS` simulator clones, and `prepare_simulator.sh` skips the
iPhone Duo's own runtime. The first run on the new image has still to show
that it has `/Applications/Xcode_27.2.app` and room for two clones.

### Run 46543489767: audits on CI's Xcode (2026-11-30)

Run 46543489767 and its predecessors failed Dynamic Type audits on the Diff
header and the Now filter and timed out waiting for the Agents list on CI's
Xcode 26.6, while this Mac's iOS 26.5 iPad passed them even under full CPU
load. Since then CI's pull request gate runs no audit; see [Where each test is a gate](#where-each-test-is-a-gate).

### Run 46522128038: the 120-minute limit (2026-11-30)

By 2026-11-29 the 80 UI tests took 20 to 220 seconds each on CI's runners,
about an hour per device, and the job's 60-minute limit cancelled both
devices mid-suite, so the full suite was split into shards. In run
46522128038 (2026-11-30) the iPad's runners spent 14 to 27 minutes preparing
the simulator and building, and its second shard's UI tests ran 44 minutes
without finishing, so the limit is now 120 minutes.

### Run 46446890556: three failures, none in the app (2026-11-30)

CI run 46446890556 (2026-11-30, commit 06d77a11) failed three ways, none of
them a defect in the app:

- Four of the six jobs ended "cancelled" with no runner and no steps ("The
  job was not acquired by Runner of type hosted"): GitHub had too few macOS
  arm64 runners. `ios-rerun.yml` reruns such a run once, and never a job that
  started.
- One job's `xcodebuild` listed only the placeholder destinations ("Unable to
  find a device matching the provided destination specifier"). Each job now
  prepares its own simulator with `mobile/ios/scripts/prepare_simulator.sh`
  and every call names it `id=$SIM_UDID`.
- The iPad's `ShellUITests` corner test failed contrast on the Settings
  sheet's "Updates" heading, which straddles the iPad form sheet's lower
  edge. W2816 had already added `isPastSheetEdge` to that test, but CI built
  the commit before it.

### Run 46321400492: iOS 26.5 against local 27.2 (2026-11-29)

CI's iOS 26.5 failed what the local 27.2 runs passed:

- After the app opened Safari, XCUI went on reporting the app's own state as
  `runningForeground` with Safari already in front for more than 10 seconds,
  so `wait(for: .runningBackground)` failed, and so did W2813's
  `waitToLeaveTheForeground()`, which waited for `state != .runningForeground`.
  W2814 waits for Safari instead.
- On the iPad, a tap on the sidebar toggle right after the sidebar hid went to
  the toggle that was going away, and the sidebar stayed hidden.
- The contrast audit failed the Goal screen's 12-point mono identifier line in
  `ink-3` on `bg` on both devices, and on the iPad an Agents section's
  upper-case heading and a Targets tile's count, though their pairs reach
  4.5:1. This Mac's 26.4 iPad then failed six more on the same screens.
