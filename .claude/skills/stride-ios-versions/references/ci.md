# Stride iOS versions: CI and Xcode

CI's Xcode 27.2, and its nightly Xcode 26.6 and iOS 26.5 job, against this Mac's Xcode 27.2: the gate and nightly suites, shards, failed runs and the Swift differences between the two Xcodes.

## Versions

- Since W3015 (2026-12-02) CI (`.github/workflows/ios.yml`) runs Xcode 27.2
  and iOS 27.2 on the `xcode-27` image, as this Mac does, and the nightly
  suite adds one iPhone 17 job on Xcode 26.6 and iOS 26.5 (`macos-26`) that
  runs the gate's tests; until then CI ran Xcode 26.6 and iOS 26.5 alone,
  which the lessons below come from. This Mac has Xcode 27.2 and runtimes
  27.2, 26.4, 18.6 and 17.5. Each full-suite shard from 1 up runs the UI
  tests on `UI_TEST_WORKERS` (2) simulator clones at once; shard 0
  (`SmokeUITests` alone, in the gate and the iOS 26 job) runs on one. Xcode 27.2 also installs a
  27.2 runtime for the iPhone Duo alone (`iOS-27-2-iPhone19-4`), so
  `prepare_simulator.sh` takes only a runtime that lists the device type.
  Say in the completion notes that CI was not run. Under the leaner test
  plan (the user's choice, 2026-11-28) iOS 26 is left to CI; run the 26.4
  simulators only to reproduce a CI failure. Run the iOS 17.5 and 18.6
  iPhones when a change adds an `#available` branch or an API newer than iOS 17.
- Since 2026-11-30 CI's pull request gate runs no audit: the `gate` suite
  builds and runs Swift Testing, the drawing suites and `SmokeUITests` on
  both devices, and the audited UI suites run nightly in the `full` suite,
  which blocks nothing, and in `after_doing`'s `mix ios.test`, whose record
  line names the commit, Xcode and simulator (docs/ios-ci.md). CI's Xcode
  26.6 failed Dynamic Type audits and timed out on screens that this Mac's
  iOS 26.5 iPad passed even under full CPU load (the runs are under "CI run
  history" in docs/ios-ci.md). Since W3015 the audited suites run on CI's
  Xcode 27.2, the Xcode this Mac runs, so a nightly audit failure that does
  not reproduce here points first at the runner: its load, or the two
  simulator clones running at once; only then at a difference of the image.
  Record it here, and never add a test retry for it.
- In the `full` suite CI splits the XCUITests into `UI_TEST_SHARDS` (3) jobs
  per device, plus the iPhone 17 iOS 26 job, seven macOS jobs in all, and
  each job may run 120 minutes.
  `mobile/ios/scripts/ui_test_shard.sh`
  deals the `*UITests.swift` suites out by their number of tests; a CI log
  sums each suite's seconds with `Test Case '-[StrideUITests.<Suite> ...]'
  passed (n seconds)`. When a shard's tests near 60 minutes, raise the count in the
  `env` block; the project job builds the matrix's shard list from it, and
  `app_workflows_test.exs` fails when a suite runs in no shard. A cancelled run hides the
  suites it never reached, so after one, run those on the 27.2 simulators too
  (the 26.4 ones only for the iOS 26 job's suites).
- A failed CI run need not be a defect in the app (docs/ios-ci.md has the
  run that failed three ways at once):
  - A job that ended "cancelled" with no runner and no steps ("The job was
    not acquired by Runner of type hosted") means GitHub had too
    few macOS arm64 runners. `ios-rerun.yml` reruns such a run once, and
    never a job that started.
  - Each job
    prepares its own simulator with `mobile/ios/scripts/prepare_simulator.sh`
    and every call names it `id=$SIM_UDID`. Locally, pass the approved UDID
    rather than the script: the script takes the first simulator of that name,
    which may not be an approved one.
  - CI may have built a commit before the fix you are looking at (W2816's
    `isPastSheetEdge`, once). Read the run's `headSha` (`gh run view <id> --json
    headSha`) before you debug a CI failure.
  An audit handler's trace in a CI log shows only the queries its filters
  made: `isBehindFormSheet` checks the audit type first and makes none on a
  contrast issue, so a trace with no queries does not mean the issue's
  `auditType` was unexpected. Read the filters the test passed at that commit.
  [docs/ios-ci.md](../../../../docs/ios-ci.md) has the workflows, the steps
  after a failed run and the CI run history.
- CI's iOS 26.5 failed what the local 27.2 runs passed (docs/ios-ci.md has
  the run):
  - After the app opened Safari, XCUI went on reporting the app's own state
    as `runningForeground` with Safari already in front: 2 to 3 seconds on
    this Mac's iOS 26.4 iPhone 17, and more than 10 in CI's iOS 26.5, from
    run to run, on the iPhone and the iPad. So `wait(for: .runningBackground)`
    failed, and so did W2813's `waitToLeaveTheForeground()`, which waited for
    `state != .runningForeground`. Nothing in the app
    runs as it goes to the background. Wait for the app that opens instead,
    `safari.wait(for: .runningForeground, timeout: 30)`, and terminate it in
    a teardown block, as `LargeChangeUITests`, `TaskUITests` and
    `UpdateRequiredUITests` do (W2814); `mix ios.lessons` catches a wait on
    the app's own state.
  - On the iPad, a tap on the sidebar toggle right after the sidebar hid went
    to the toggle that was going away, and the sidebar stayed hidden. Wait
    until the toggle `isHittable` before the second tap (`ShellUITests`).
  - The contrast audit failed the Goal screen's 12-point mono identifier line
    in `ink-3` on `bg` on both devices, and on the iPad an Agents section's
    upper-case heading and a Targets tile's count, though their pairs reach
    4.5:1. This Mac's 26.4 iPad then failed six more on the same screens:
    the Goal screen's "Part of" line, its "2 archived" and its avatars'
    initials, a goal card's mono identifier on the Agents tab, which
    `ShellUITests` audits too, and the Target screen's "GOALS" heading and
    status pill. `isOnStatusTextMisjudgedOnIOS26` ignores those nine, by
    identifier (or inside `targets-tile`), on iOS 26 only, in `GoalUITests`,
    `AgentsUITests`, `TargetUITests` and `ShellUITests`. So after a CI audit
    failure, run every suite that reaches the same screens on the iPad of
    the failed job's iOS (27.2 since W3015; CI's audits no longer run on
    iOS 26) in one run before pushing. Back then: the 26.4 iPad failed elements that CI had
    passed or not reached. Every failure's
    `AUDIT-ISSUE` line named the element, so no xcresult was needed; an
    element with no identifier (`id=-`) gets one first, on the `Text`
    itself, which XCUI reaches even inside an ignored or hidden element.
- Xcode 26.6 (CI) and Xcode 27.2 (here) disagree on name lookup inside the
  `#require` and `#expect` macros: a local that shares its name with a
  function the expression calls resolves to the local, which Xcode 26.6
  refuses and Xcode 27.2 accepts, so CI failed to build `ApprovalSignerTests`
  twice though every local run passed. Never name a test's local after a
  function or helper the same test calls (W2802).
- In a `@MainActor` test suite a `static let` is main-actor isolated, so a
  `@Sendable` closure such as `FixtureAPI(answering:status:)` cannot read it;
  mark the constant `nonisolated` (W2802).
