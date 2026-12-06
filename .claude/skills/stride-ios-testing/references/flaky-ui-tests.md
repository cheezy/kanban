# Stride iOS testing: flaky UI tests and audit misjudgements

What others do about flaky UI tests and accessibility audit misjudgements, and how it applies here.

## Flaky UI tests and audit misjudgements: what others do

The user asked on 2026-11-29 (W2810) for a web search on the UI-test reruns
that keep costing time. What held up, and how it applies here:

- **Prove a misjudgement from the screenshot before filtering it.** Apple's
  forums have reports like ours with no answer from Apple: a `Text` that
  wraps on an iPhone still fails "Dynamic Type font sizes are unsupported"
  on an iPad, with the recording showing no clipping
  (developer.apple.com/forums/thread/758261). Every failed audit in an
  xcresult keeps an app screenshot and an element screenshot:
  `xcrun xcresulttool export attachments --path <run>.xcresult --output-path
  <dir>`, then read `manifest.json` for the test's `App Screenshot` and
  `Element Screenshot` files and look at them. W2810 settled the Goals
  filter's "Text clipped" in one look this way, instead of another layout
  attempt.
- **Filter by element and issue type, never by type alone.** WWDC23's
  "Perform accessibility audits for your app" (session 10035) filters on the
  element and the audit type together, and others warn that a broad filter
  hides the next real regression. Ours already do this; keep each one to an
  identifier and one audit type, with the measured evidence in its comment.
  Never ignore an issue that has no element, apart from the three documented
  ones: the dimmed screen behind an iPad's form sheet (`isBehindFormSheet`),
  the screen blurred behind a system dialog's glass, only in an audit
  made while the dialog shows (`isBehindSystemDialog`, W2819), and, on an
  iPad at the largest text, the card of a lazy list cut off at the screen's
  top edge (`isLazyRowPastTopEdgeOnIPad`, `PromoteUITests`, W2804).
- **Audit only a settled screen.** The audit reads only what is on screen
  when it is called, so call it after the screen's last change, as the
  relaunch-per-appearance rule does. A lazy list is not settled under the
  audit: its larger text lets go of rows (see the W2810 note in break-it-checks.md).
- **Find a flake in one run, not across sweeps.** To learn whether a
  failure is a flake, run that one test repeatedly on one simulator:
  `xcodebuild test-without-building ... -only-testing:<test>
  -test-iterations 10 -run-tests-until-failure
  -test-repetition-relaunch-enabled YES`. A report on Apple's forums says
  Xcode 26.2 did not retry UI tests with `test-without-building`, so check
  the iteration count in the log rather than trusting the flag. Never call a
  test fixed because `-retry-tests-on-failure` passes it on a second try:
  root-cause it, as the user asks.
- **A flake can be the app's bug: stall the suspect to prove it.**
  `DiffUITests` "testNextFileAndASwipePageThroughTheFiles" failed once in
  W2812's full iPhone run (`DiffUITests.swift:59`) and passed 20 of 20 in the
  iteration probe, idle and with every core busy. Logs from a scratch copy
  showed the pan's recognizer made on the touch itself; a `usleep(150_000)`
  where it is made then failed 3 of 3 runs, with the full swipe measured at 31
  points. So a busy main thread at touch-down drops a person's swipe too. The
  fix measures from touch-down (Gestures, in gestures.md); the same stall then passed.
  When a probe will not reproduce a flake, add a short sleep at the step you
  suspect in a scratch copy rather than iterating longer.
- **Wait on conditions, never on time.** Wait for an element, a value or a
  count with `waitForExistence` or an `XCTNSPredicateExpectation`, and wait
  for an element to go away the same way (`exists == false`); never assert
  right after a tap that starts an animation. `GoalsUITests.waitForRows` is
  the pattern.
- **Animations off per task (W3012).** Simulator runs took most of an iOS
  task's time, and waits for animations and the audits a large share of it.
  A plain `mix ios.test` run now starts the app with `-StrideStubNoAnimations`
  (`Stride/Debug/StubNoAnimations.swift`, debug builds only), which calls
  `UIView.setAnimationsEnabled(false)` for UIKit's sheets and pushes and
  puts a transaction on the root view that sets both `disablesAnimations`
  and `animation = nil`: `disablesAnimations` alone does not stop a
  `withAnimation`, which BoardsView uses. The window's `layer.speed` is not
  raised: it would also change the time the flick and slow-drag tests rely
  on, so try it only if a test still fails on a system animation (Liquid
  Glass morphs). Turning animations off changes callback timing and can
  hide bugs (jessesquires.com, 2021), so `mix ios.test --audits`, CI's
  nightly full suite and the pre-TestFlight audit keep them on, as people
  see the app. A race an instant transition shows is fixed with a
  condition wait, never by turning the animations back on. The other way
  round is allowed: a guard that catches its race only with the animations
  on keeps them in every run (`launchSignedIn(keepingAnimations: true)`,
  D492; see break-it-checks.md).
- XCUI cannot open Slide Over or resize a Stage Manager window, so a UI
  test cannot change an iPad's size class by itself. Start the app with
  `-StrideStubNarrowLyingDown`, which makes the width compact while the
  window is wider than tall, and turn the iPad to move between the sidebar
  and the tab bar (`StatusColumnsUITests.testATaskSheetSurvivesTheTabBar`,
  W2816). A unit test over `AppRouter` cannot show what SwiftUI writes back
  to a binding when the view that presents a sheet goes away.

## A sheet's Cancel lost while it slid in (W2818)

`KeyboardShortcutUITests.testASheetOverTheAppTurnsTheKeysOff` opens New task
over the iPad's review workspace, presses J and taps Cancel. Run alone on the
iPad (A16) it passed in 25 seconds; in the whole suite, straight after
`testAApprovesAsTheButtonDoes`, it failed with "Cancel did not close New
task". `openNewTask` waits only for the sheet's title, which a form sheet
shows while it is still sliding in, and the test pressed J and tapped Cancel
at once. The test now waits for Cancel to be hittable before pressing
anything, and checks that J did not reach the title field (an empty field
reports its placeholder as its value, so it checks only that the value is not
"j").

The same iPad pass ran ReviewCommandsTests with the Capture, Diff,
KeyboardShortcut and ReviewWorkspace UI suites under `timeout 900` and was
killed inside ReviewWorkspaceUITests; the killed run's xcresult had no
`Info.plist`, so `xcresulttool` could not read its screenshots. Keep an iPad
run to three UI suites or fewer.

W2970's iPad (A16) pass ran NotifyUITests and SettingsUITests together under
`timeout 900` twice, and both runs were killed at 900 seconds. `mix ios.test`
writes its log only when it ends, so the killed runs printed nothing past
"Resolve Package Graph" and left no word of which tests had passed.
NotifyUITests alone passed, and SettingsUITests's one changed test alone
passed; on the iPad give SettingsUITests a run of its own, or name only its
changed tests (W2970).

## The whole-scheme run records the tree it started on (W2970)

`mix ios.test` fingerprints the uncommitted changes (`git diff HEAD` and the
untracked names) when the run starts, and writes that fingerprint to its
record line when it passes. W2970's whole-scheme pass on the iPhone 17 took
about 40 minutes; six minutes in, two lessons went into this skill. The pass
was recorded for the tree before them, `mix ios.recorded` found no pass for
the tree after them, and the completion was refused until a second run. Any
tracked file counts, Swift or not: write the skill lessons and the docs before
the last run starts, and keep completion notes in the scratchpad.

## A device left on its side fails the next suite (W2819)

W2819's iPad pass with `--audits` failed seven of `TargetUITests`' ten tests
on Dynamic Type issues (the sidebar's "AE" avatar, the German risk box's
heading), a suite that had passed on the iPad earlier the same day. The
failures' app screenshots were wider than tall: the simulator clone lay on
its side. On that clone `TargetUITests` ran after `DiffUITests`, whose
`openFile` lays an iPad down with `layOnItsSide`, and two of its tests call
it twice. The helper read `XCUIDevice.shared.orientation` before the turn and
put that value back in a teardown block; a second call in one test reads the
turned device. Whether the blocks ran out of order or the clone's first
reading was not a real orientation was not proved; the clone stayed turned
either way. `layOnItsSide` now always turns back to `.portrait`. The
skill review then found the same read-and-put-back in `FoldUITests`,
`StatusColumnsUITests` and `ShellUITests`, which stood the device upright
first and so would have put back a turn an earlier suite left, and a private
copy of the old `layOnItsSide` in
`StatusColumnsUITests.testLyingDownShowsAllThreeColumnsFromTheStart`. They
now call `standUpright()`, which sets `.portrait` at once and again in its
teardown, or `layOnItsSide()`; no test reads the orientation any more.
`LocalisationUITests` ran on the same turned clone and passed, so a
passing suite does not show the device was upright: read the screenshot's
shape.

## Every screen names its audits (W3029)

The W2819 sweep found screens and states no suite audited, and nothing would
have caught the next one. `StrideUITests/AuditCoverage/` now lists each
screen (`AuditedScreen`) with the test that audits it in both appearances and
the one that audits it in German at the largest text, and each stub state
with the one test that launches with it and audits it (`stubAudits`, or
`notStates` for an argument that opens no state). Both test
targets build it. `AuditCoverageTests` maps every `AppRoute`, `AppTab`,
`AgentsSide`, `ShellSheet`, `NowSheet` and `RootScreen` case to a screen in a
switch with no `default`, so a new case stops the build until it is mapped;
a `default` would have let it through. It also fails a screen with no entry,
a largest-text test that is not German, and a stub state neither audited nor
excused. The stub types are listed by hand in `stubStates`, since Swift
cannot find every `CaseIterable` stub enum by itself: a new stub type left
out of that list is never checked, which is why the rules name it. The tests
are named as strings, which a unit test cannot check, so
`AccessibilityAuditUITests.testEveryAuditedTestExists` looks each one up with
`NSClassFromString` and its suite's `defaultTestSuite.tests` names in the UI
test bundle. The
review found the iPad's task sheet missing, a task target rather than a case,
and it is now `taskSheet` with its parent `statusColumns`. The audit filters
several suites shared as private copies moved into `AccessibilityAudit.swift`
under one name each (`isKnownOnAttemptSheet`, `isKnownOnFormSheet`,
`isKnownOnTaskSheet` and the rest), keeping each one's evidence comment.
