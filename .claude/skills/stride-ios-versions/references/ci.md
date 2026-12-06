# Stride iOS versions: CI and Xcode

CI's Xcode 27.2, and its nightly Xcode 26.6 and iOS 26.5 job, against this Mac's Xcode 27.2: the gate and nightly suites, shards, failed runs and the Swift differences between the two Xcodes.

## Versions

- Since W3015 (2026-12-02) CI (`.github/workflows/ios.yml`) runs Xcode 27.2
  and iOS 27.2 on the `xcode-27` image, as this Mac does, and the nightly
  suite adds one iPhone 17 job on Xcode 26.6 and iOS 26.5 (`macos-26`) that
  runs the gate's tests without its flow tests; until then CI ran Xcode 26.6 and iOS 26.5 alone,
  which the lessons below come from. This Mac has Xcode 27.2 and runtimes
  27.2, 26.5, 26.4, 18.6 and 17.5; the approved iOS 26 simulators are the
  26.4 ones (`stride-ios-testing`). Each full-suite shard from 1 up runs the UI
  tests on `UI_TEST_WORKERS` (2) simulator clones at once; shard 0
  (the gate's tests, and `SmokeUITests` alone in the iOS 26 job) runs on one. Xcode 27.2 also installs a
  27.2 runtime for the iPhone Duo alone (`iOS-27-2-iPhone19-4`), so
  `prepare_simulator.sh` takes only a runtime that lists the device type.
  Say in the completion notes that CI was not run. Under the leaner test
  plan (the user's choice, 2026-11-28) iOS 26 is left to CI; run the 26.4
  simulators only to reproduce a CI failure. Run the iOS 17.5 and 18.6
  iPhones when a change adds an `#available` branch or an API newer than iOS 17.
- Since 2026-11-30 CI's pull request gate runs no audit: the `gate` suite
  builds and runs Swift Testing, the drawing suites and `SmokeUITests` on
  both devices, and since W2821 (2026-12-05) one named test for each UI flow
  of the design's section 19.2 (the table is in docs/ios-ci.md), with the
  audits off, so the audits those tests call return at once. A gate test
  opens no other app: the large-change guard got
  `testOffersTheWebInsteadOfApprove`, which stops at the guard, because the
  test that follows the web button waits for Safari, which took more than 10
  seconds to show in CI (W2814). Rename a gate test in `ios.yml` and in
  `@gate_flows` (`test/kanban/repository_layout_test.exs`) together. The
  first pin matched a declaration by substring, so an exploratory session
  commented a gate test out, renamed its class, skipped it on the iPad
  (`XCTSkipIf`, an early `return`), skipped it in the scheme, and made eight
  workflow edits (a step condition, `continue-on-error`, a suite name nothing
  compares, `-skip-testing`, names reset after the loop, a misspelt output,
  another base branch, a path filter) with every guard passing. The pins now anchor the
  declaration to its line and class, refuse `XCTSkip` and `return` in a gate
  test's body and `skippedTests` in `project.yml`, and pin the step's header,
  its three `only=` assignments, the suite output and the trigger; `ios.yml`
  itself greps for each named test before it runs, since the Elixir workflow
  skips a pull request confined to `mobile/`. So a gate test has no early
  `return`: branch with `if`/`else` instead (W2821). The goal's last task then
  ran charters across its three tasks, and they slipped more past the guards:
  a drawing suite's line in `ios.yml` left only as a comment, a further
  `-skip-testing` in the Swift Testing step, a gate test inside a block
  comment or `#if false`, an `XCTSkipIf` in a gate suite's `setUpWithError`,
  a UI test class not named after its file (dealt to no nightly shard) and a
  renamed drawing suite. The guards now read each step's whole test selection
  with its comments left out, refuse `XCTSkip`, `/*` and `#if` anywhere in a
  gate suite's file, and compare the UI test classes and the
  `...SnapshotTests` suites on disk with the lists they pin. One thing stays
  as it is: these guards are ExUnit tests, and `elixir.yml` skips a pull
  request that changes only `mobile/`, so they run on the next change outside
  it and on main (W2821). Adding a
  `func test` to a suite changes its weight, so the nightly shards are dealt
  again: with LargeChangeUITests at three tests, UpdateRequiredUITests moved
  from shard 3 to 1, LaunchUITests from 1 to 2 and SmokeUITests from 2 to 3;
  compare a nightly failure's shard with the deal of that run's commit. The
  audited UI suites run nightly in the `full` suite,
  which blocks nothing, and in a `mix ios.test --audits` run made by hand,
  whose record line names the commit, Xcode and simulator (docs/ios-ci.md);
  `after_doing` runs no iOS test since W3012. CI's Xcode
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

## Releases (W2822)

- The TestFlight upload has its own workflow, `ios-release.yml`, started by
  an `ios-v*` tag. It is not a job of `ios.yml` because that workflow reads
  no secret (a fork's pull request runs it), `ios-rerun.yml` reruns it by
  name, and it starts on branch pushes only. `docs/ios-release.md` has the
  steps, the secrets and what a person sets up.
- Nothing about the release could be run on this Mac: rvm's Ruby 2.6.0 is an
  Intel binary, the system Ruby is 2.6.10 with Bundler 1.17, and fastlane
  2.242.0 needs a newer Bundler, so there is no fastlane. Since 2026-12-05
  Homebrew's keg-only `ruby@3.4` is installed (`/opt/homebrew/opt/ruby@3.4/bin`,
  not on the PATH), and `Gemfile.lock` was made with it. The shell profile
  sets rvm's `GEM_HOME` and `GEM_PATH`, and Bundler then reads rvm's gems as
  installed locally, so run it under `env -u GEM_HOME -u GEM_PATH`. The
  Fastfile was checked with `/usr/bin/ruby -c`, which is
  why it keeps to Ruby 2.6 syntax, and every action's option names were read
  from fastlane's source at the pinned tag
  (`raw.githubusercontent.com/fastlane/fastlane/<version>/...`). Three things
  the source showed that memory had wrong or lacked: a lane's Ruby runs
  inside `fastlane/` while each action runs in its parent; fastlane prints
  the lane context when a lane fails, so the lanes take no key as a value and
  each action finds the key file through `APP_STORE_CONNECT_API_KEY_PATH`;
  and `latest_testflight_build_number` counts a build still processing, so
  the upload need not wait for processing to keep build numbers apart.
  W2822's exploratory session corrected two things the docs first claimed:
  an upload Apple has not listed yet can still give the next run its number
  (Apple refuses that upload; a rerun fixes it), and the decoded key does
  reach the disk, since fastlane's upload writes it owner-only into a
  temporary directory for Apple's tool and removes it
  (`fastlane_core/itunes_transporter.rb`, `prepare` and `cleanup`).
- GitHub keeps one pending run in a concurrency group: a third run queued
  while a second waits cancels the second. `ios-release.yml` uses one group
  for tags and manual runs, so the docs say to push one tag at a time.
- Xcode's cloud-managed signing was the first plan and was dropped: with
  `-allowProvisioningUpdates` and an API key, a fresh runner asks Apple for a
  new development certificate on each run, and later runs fail because the
  account's certificate has no private key on the new machine (Apple
  developer forums, threads 695759 and 764554). fastlane match reads one
  stored distribution certificate instead.
- match does not fail when its push to the certificates repository fails:
  `git_push` rescues the error and prints "Couldn't commit or push changes
  back to git..." (fastlane 2.242.0). Run 47572616721 of 2026-12-05 went
  green with an empty repository and a certificate whose key went with the
  runner. The cause was a line break at the end of
  `MATCH_GIT_BASIC_AUTHORIZATION` (macOS `base64` ends its output with one):
  git puts the value into an `http.extraheader` as is, curl sends the line
  break inside the header, the GET of a clone survives and the POST of a
  push loses its later headers and gets HTTP 400. A local listener showed
  the raw header. The Fastfile now refuses a value that is not one line of
  base64, and the `signing` lane reads back, read-only, what it stored.
  Never take a green `signing` run as proof: check the repository.
- The two checks before the build are scripts (`release_check.sh`,
  `release_preflight.sh`) so that ExUnit runs them. The preflight is given
  `${{ secrets.NAME != '' }}`, "true" or "false", so it has no value to
  print.
- XcodeGen puts a `PrivacyInfo.xcprivacy` found in a target's source
  directory into the bundle's resources with no `project.yml` change;
  `ReleaseConfigTests` reads it from the built app and both extensions.

The second exploratory session ran the guards against edits of the workflow
and found the class the first set could not see: a test that looks for a
line passes when a line is added. Appending `; env | base64` to the lane's
command, a second trigger after a blank line, a job-level `permissions`
block and `&& false` on the merge-base check each left every test green.
More presence checks would only have chased the examples, so the code of
`ios-release.yml` and of the Fastfile, comment lines left out, is pinned by
its SHA-256 in `@reviewed` (`test/kanban/ios_release_test.exs`). A change to
either fails with the new digest and the rules to read the change against.
The same session showed `release_check.sh` reading the version with a `sed`
that a second `MARKETING_VERSION` in another spelling, or one set only in a
target, got past; it now counts every line that sets it and takes only the
quoted one in the top-level `settings`' `base`. When the release test passed
500 lines, the scripts' tests moved to
`test/kanban/ios_release_scripts_test.exs` and the manifests' to
`test/kanban/ios_privacy_manifests_test.exs`; both are in the guard list of
`test/ios_elixir_checks.sh`. The third session found the manifests' name
lists missing spellings (`stat(`, `fstatat`, `NSUserDefaults`, `AppStorage`
without its `@`, `addSuite(named:)`); since the Swift names none of them, a
sample test shows each list catches each spelling.

The security review and the task review both doubted the doc's claim that no
secret is ever written to a log, from what they remembered of fastlane. The
source at the pinned 2.242.0 settled it (`match/lib/match/runner.rb`,
`match/lib/match/storage/git_storage.rb`,
`fastlane_core/lib/fastlane_core/print_table.rb` and `command_executor.rb`):
match prints the repository's address in its summary table, git names it
when a clone fails and fastlane's own message quotes it, all without
`--verbose`, while the authorization goes to git through git's environment
and is never printed. Older versions put it on git's command line and
printed the command, so the claim holds only for the pin. GitHub's masking
was the one thing hiding the address, so the Fastfile now stops unless
`MATCH_GIT_URL` is a plain https address, and the doc says what is printed
instead of "none". Its test compiles the Fastfile's own Ruby pattern as an
Elixir one and tries addresses against it. The task review also found that a
manual run started on a release tag passed the "from main only" check, which
looked at the tag's name; the step now takes the event's name, and its test
extracts the `if` from the workflow and runs it under bash with each event
and ref. With those two tests the release test passed 500 lines again, and
the Fastfile's and the Gemfile's tests moved to
`test/kanban/ios_release_fastfile_test.exs`.

## The gate pin reads the whole gate suite (W3029)

W3029 gave Sign in an audit in both appearances in `SignInUITests`, written
like every other audit-only test with `XCTSkipUnless(XCUIApplication.runsAudits, ...)`,
and turned `PromoteUITests.testMovesTwoTasksToReady`'s appearance loop into
`forEachAppearance`, where the loop's `continue` became a `return`. Both
files hold a gate test, and `repository_layout_test.exs` refuses a skip
anywhere in a gate suite's file and a `return` in a gate test's body, so the
pin failed for fourteen `stride-ios-reviewer` rounds before one read it. The
audit test moved to `AccessibilityAuditUITests` with its skip, Sign in's
launch into `StubSignIn.swift` as `launchAtSignIn(stub:)`, the points'
largest-text filter into `AccessibilityAudit.swift` as `isOnSignInPoint`,
and the gate test picks its branch with `if`/`else`. Run the pin after any edit of a gate suite's file; a doc
comment that names a skip fails it too.
