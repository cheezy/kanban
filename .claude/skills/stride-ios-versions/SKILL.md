---
name: stride-ios-versions
description: Use with stride-ios when a Stride iOS change touches UI tests, accessibility audits or anything that differs between Xcode and iOS versions: CI's pinned Xcode 26.6 and iOS 26.5 against this Mac's Xcode 27.2, and the iOS 26 and 27 quirks earlier tasks hit and how each was handled.
---

# Stride iOS: versions

Part of the `stride-ios` skill, split out by topic. Load `stride-ios` first:
it says how a task goes here and names the other topic skills. Add a lesson
from this topic here, as one or two plain sentences with the task id, in the
same task that teaches it.

## Versions

- CI (`.github/workflows/ios.yml`) pins Xcode 26.6 and iOS 26.5; this Mac has
  Xcode 27.2 and runtimes 27.2, 26.4, 18.6 and 17.5. Say in the completion
  notes that CI's Xcode and iOS 26 were not run locally. Under the leaner test
  plan (the user's choice, 2026-11-28) iOS 26 is left to CI; run the 26.4
  simulators only to reproduce a CI failure. Run the iOS 17.5 and 18.6
  iPhones when a change adds an `#available` branch or an API newer than iOS 17.
- Since 2026-11-30 CI's pull request gate runs no audit: the `gate` suite
  builds and runs Swift Testing, the drawing suites and `SmokeUITests` on
  both devices, and the audited UI suites run nightly in the `full` suite,
  which blocks nothing, and in `after_doing`'s `mix ios.test`, whose record
  line names the commit, Xcode and simulator (docs/ios-ci.md). Run 46543489767
  and its predecessors failed Dynamic Type audits on the Diff header and the
  Now filter and timed out waiting for the Agents list on CI's Xcode 26.6,
  while this Mac's iOS 26.5 iPad passed them even under full CPU load. So a
  nightly audit failure that does not reproduce here is a difference of CI's
  Xcode: record it here, never add a test retry for it.
- In the `full` suite CI splits the XCUITests into `UI_TEST_SHARDS` (3) jobs
  per device, six macOS jobs in all: by 2026-11-29 the 80 UI tests took 20 to 220 seconds
  each on CI's runners, about an hour per device, and the job's 60-minute
  limit cancelled both devices mid-suite. `mobile/ios/scripts/ui_test_shard.sh`
  deals the `*UITests.swift` suites out by their number of tests; a CI log
  sums each suite's seconds with `Test Case '-[StrideUITests.<Suite> ...]'
  passed (n seconds)`. In run 46522128038 (2026-11-30) the iPad's runners
  spent 14 to 27 minutes preparing the simulator and building, and its
  second shard's UI tests ran 44 minutes without finishing, so the limit is
  now 120 minutes. When a shard's tests near 60 minutes, raise the count in the
  `env` block; the project job builds the matrix's shard list from it, and
  `repository_layout_test.exs` fails when a suite runs in no shard. A cancelled run hides the
  suites it never reached, so after one, run those on the 26.4 simulators too.
- CI run 46446890556 (2026-11-30, commit 06d77a11) failed three ways, none
  of them a defect in the app:
  - Four of the six jobs ended "cancelled" with no runner and no steps
    ("The job was not acquired by Runner of type hosted"): GitHub had too
    few macOS arm64 runners. `ios-rerun.yml` reruns such a run once, and
    never a job that started.
  - One job's `xcodebuild` listed only the placeholder destinations ("Unable
    to find a device matching the provided destination specifier"). Each job
    now prepares its own simulator with `mobile/ios/scripts/prepare_simulator.sh`
    and every call names it `id=$SIM_UDID`. Locally, pass the approved UDID
    rather than the script: the script takes the first simulator of that name,
    which may not be an approved one.
  - The iPad's `ShellUITests` corner test failed contrast on the Settings
    sheet's "Updates" heading, which straddles the iPad form sheet's lower
    edge. W2816 had already added `isPastSheetEdge` to that test, but CI built
    the commit before it. Read the run's `headSha` (`gh run view <id> --json
    headSha`) before you debug a CI failure.
  An audit handler's trace in a CI log shows only the queries its filters
  made: `isBehindFormSheet` checks the audit type first and makes none on a
  contrast issue, so a trace with no queries does not mean the issue's
  `auditType` was unexpected. Read the filters the test passed at that commit.
  [docs/ios-ci.md](../../../docs/ios-ci.md) has the workflows and the steps
  after a failed run.
- CI's iOS 26.5 failed what the local 27.2 runs passed, on 2026-11-29:
  - After the app opened Safari, XCUI went on reporting the app's own state
    as `runningForeground` with Safari already in front: 2 to 3 seconds on
    this Mac's iOS 26.4 iPhone 17, and more than 10 in CI's iOS 26.5, from
    run to run, on the iPhone and the iPad. So `wait(for: .runningBackground)`
    failed, and so did W2813's `waitToLeaveTheForeground()`, which waited for
    `state != .runningForeground` (CI run 46321400492). Nothing in the app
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
    failure, run every suite that reaches the same screens on the 26.4 iPad
    in one run before pushing: the 26.4 iPad failed elements that CI had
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
- Xcode 27.2's `xcodebuild -downloadPlatform iOS -buildVersion 17.5` answers
  "not available for download", but Settings › Components lists iOS 17 and 18
  runtimes and installs them. The newest iPhone an iOS 17.5 runtime takes is
  the iPhone 15.
- The first runs on iOS 17.5 and 18.6 (W2797) failed four tests from earlier
  tasks, each a real difference from iOS 26 and 27, now fixed:
  - A pushed screen's back button is `BackButton` only from iOS 26; on 17 and
    18 it has no identifier and the label "Back". Match either.
  - iOS 18's audit fails a `NavigationLink` row whose content is its own
    `.accessibilityElement(children: .contain)` with an identifier and no
    label ("Element has no description"). Give a linked card no container of
    its own; the link reads its parts as one button.
  - The iOS 17 and 18 audit reports medium-weight Geist text as clipped when
    it is whole ("Prüfungen" in the Now filter, German, largest text). Regular
    weight passes; stacking, lifting the line limit and the scale factor, and
    passing the weight in the font did not. The variable font is the likely
    cause. It is filtered before iOS 26 only (`isNowFilterLabelClippedBeforeIOS26`).
  - The iOS 27.2 iPad's audit also failed the Boards chip "Überprüfung"
    (German, largest text) as "may be clipped at larger Dynamic Type sizes"
    with the whole word on screen. Letting it wrap, stacking the count under
    it, more padding and the regular weight all still failed, so it is
    filtered on every iOS, only on `board-column-label` (`isBoardColumnLabelClipped`,
    W2803). Try a filter after two layout attempts, not five: each costs a run.
    `mix ios.lessons` now flags a new `.lineLimit(1)`, which was the cause.
  - The iOS 27.2 iPad's audit failed the Boards screen with "Potentially
    inaccessible text | no element" once a label-style heading sat inside the
    cards' `LazyVStack` (a `.contain` container with an identifier); the
    iPhones passed. Variants of the pick circle still failed, a copy without
    the heading passed, and moving the heading above the lazy list fixed it
    (W2804). Bisect such an issue by removing one new view per run in the
    scratch copy: with no element there is nothing to read off the log.
    The same issue came back in German at the largest text once the test had
    scrolled to the end of the Backlog. The cause was the card cut off at the top
    edge, which the lazy list had already let go of: a dumped screenshot
    showed it, and the same audit passed from another scroll position.
    `isLazyRowPastTopEdgeOnIPad` ignores that issue only on an iPad. Write
    `XCUIScreen.main.screenshot()` and the issues to the scratchpad before
    the audit to see what it saw (W2804).
  - The iOS 26.4 iPad's contrast audit failed the Boards header's 12-point
    bold mono initials ("MO", a 14-by-16-point crop) and, in German at the
    largest text, a card's "billing" label chip, while the iOS 27.2 iPad and
    both iPhones passed them and the token pairs reach 6:1. Both are ignored on
    an iPad only, by identifier (`isOnBoardsSmallTextOnIPad`, W2803), and
    `SharedViewAccessibilityTests` now holds every label pair and the badge's.
  - A UI test that types into a sheet's field and then audits fails on the
    iOS 26.4 iPad on the keyboard's empty suggestion slots ("Element has no
    description", a 172-by-49 button), as W2800's focused field did. Audit the
    sheet before tapping the field (`NowUITests.testRepliesToAReleasedTask`,
    W2803). That only works while the sheet leaves its field unfocused: the
    Reply sheet focused it on opening, so an audit before the tap caught the
    keyboard sliding up on both iPhones ("Element has no description", a
    134-by-44 element at the left edge). The sheet now waits for a tap, as
    mobile/ios/CLAUDE.md asks.
  - The iOS 26.4 iPhone 17's contrast audit failed a Boards card's
    black-on-white title whose bottom was 28 points above the glass tab bar,
    on every run, while the iOS 27.2 devices passed it. On iOS 26 only,
    `isUnderBarsContrast` counts text ending within 44 points above the tab
    bar (`tabBarEdgeReach`, W2803). The audit's issue line prints the tab
    bar's frame, so the gap can be read off a failing run.
  - `Drawing` drew upside down (see Snapshot tests in `stride-ios-testing`), so a point the verdict
    tile test meant to sample on the tile was blank background, and a 4-pixel
    corner that iOS 17.5 antialiased differently added a band.
- A UI test that ends in "Lost connection to the application" may be a crash
  inside XCTest, not the app: read the newest `Stride-*.ips` in
  `~/Library/Logs/DiagnosticReports`. On iOS 17.5 one was a segfault in
  `XCTAutomationSupport` after the system quarantined the app's logging for
  volume (W2797).
- Before auditing an element a UI test scrolled to, scroll until the window's
  frame contains the element's frame, not just until it is hittable: a
  half-visible button is hittable, and the iPad audit failed its contrast
  (W2801, after the fixture's file list grew).
- The clipped-text check reaches sections off the screen by scrolling to
  them, so the audit at the top of a long screen already covers its end. In
  the second audit at the end, skip `.textClipped` as well as `.dynamicType`:
  on the iPad on iOS 27.2 it scrolled back up a 14-file review and failed the
  summary's heading as clipped on every run, though the heading shows whole
  there (W2801). Read the issue's frame against the screen by hand before
  filtering anything. W2807 skipped only `.dynamicType` there, and once
  the Targets tiles went one to a row the second audit ran out of time
  twice on the iPhone 18 Pro (code -56). Skipping both did not fix it: the
  contrast check itself timed out whenever the screen was scrolled to its
  very end, even after a 3-second settle, and passed with the last row in
  view. So audit the end of a long largest-text screen with its last row in
  view, not scrolled to the bottom, and check a footer below it by its label.
- **Some scroll stops stop the contrast audit.** At some stops of a
  scrolled sheet the contrast audit runs out of time (-56, 15 seconds a
  try) on every try, while stops a few points either way pass in half a
  second. On the iPhone 18 Pro (iOS 27.2) the Settings sheet hung with one
  line's top at y = -2.8e-14, so W2814 first moved on while a text touched
  the screen's edge. The iPad (A16, iOS 27.2) then hung at about one stop
  in thirty with no text within two points of the screen's or the sheet's
  edges, and with the same elements cut by the edges as at stops that
  passed, so no frame predicts it. A drag with no velocity
  (`press(forDuration: 0.05, thenDragTo:)`) coasts on to a different stop
  each run, and even a slow held drag (`withVelocity: .slow,
  thenHoldForDuration: 0.6`) stops up to 10 points apart between runs on
  the iPad, so such a hang comes and goes. A second audit at the same stop
  never helps; move off it. `XCUIApplication.auditScrolling` in
  `AccessibilityAudit.swift` audits each step through `auditMovingOn`,
  which drags on a tenth of the scroll view and audits there when a step
  runs out of time (W2814); use it for any stepped audit. To study such a
  hang, log at each of many stops the frames near the edges and each
  audit's time and result, as W2814's scratch `EdgeProbeUITests` did over
  280 stops, and audit three times at a stop that fails.
  `CaptureUITests`' German test flicked to the end once and stopped with a
  label half under the sheet's top edge, which nothing ignores on an iPhone,
  so it steps through with it too. An earlier note here blamed the flick
  itself; the stop was the cause. `mix ios.lessons` flags a new drag
  without a velocity. `scroll(untilHittable:)` in `StubSignIn.swift` drags
  with none, so it moves further than its drag.
- **An audit that reports cut text scrolls back to show it.** When the
  contrast audit reports an issue on text the scroll view's edge cuts, it
  scrolls the view to show that text once it is done, even when the issue
  handler ignores it. On Capture's sheet in German at the largest text
  (iPhone 18 Pro, iOS 27.2) every audit put the sheet back at its top for
  the Board label, so each step started from the top and the dictation hint
  was never reached in 20 steps. `auditScrolling` drags back to where the
  step stopped after each audit (`scroll(_:returning:to:)`), and it ends on
  the end element wholly inside the scroll view, not on `isHittable`, which
  was true with the hint half below the screen. A step loop that audits
  must re-read the position after the audit, never assume it (W2814).
- Three -56 timeouts in a row left the iPhone 18 Pro unable to start a UI
  test runner ("Timed out waiting for AX loaded notification", twice); a
  `simctl shutdown` and `boot` of that simulator cleared it (W2814). So
  did a `mix ios.test` run that its `timeout 900` killed in the middle of a
  UI test: the next run failed the same way until the restart. Keep a run
  to suites that finish well inside 900 seconds; the Settings UI suite
  alone takes about 330 on the iPhone 18 Pro.
- The iPhone 18 Pro (iOS 27.2) audits differently from the iPhone 17 on
  the same 402-by-874 screen: it failed `ReviewUITests` on main (a section
  heading just above the review's bar reported clipped, and text just above
  the Approved toast's shadow reported low contrast) while the iPhone 17
  passed. Run a task's UI tests on the 18 Pro too, and when one fails there,
  run main's copy on it before blaming the change (W2801).
- The iPad 26.4's contrast audit judges a lone `Text("•")` list bullet from a
  tight crop and fails it in `ink-3` and in `ink-2` alike, though it is hidden
  from VoiceOver inside a combined element and the 27.2 runs pass it. Draw a
  decorative marker as a shape: `TaskTextList` lays a `@ScaledMetric` `Circle`
  over a hidden "•", which keeps the first line's baseline (W2802).
- iOS 26 and 27 report a contrast failure on plain text when a
  `performAccessibilityAudit` call also resizes text, because the screen is
  still scrolling; `app.auditAccessibility()` runs the contrast check alone
  first. On an iPad the contrast audit fails a lone mono digit from a tight
  crop although its pair passes: the attempt sheet's exit code "1" is `ink` on
  `surface`, and a Now filter count is `ink-3` (`ink-2` when selected) on
  `surface-sunken`. Read the failed test's "Element Screenshot" with `xcrun
  xcresulttool export attachments` to see which text it judged, then ignore
  only that element by an identifier on its container, as `isOnSegmentCount`
  and `isOnAttemptRowValue` do (W2794). The same goes for a semibold
  footnote status pill: the diff header's "flagged" pill (`st-blocked` on
  `st-blocked-soft`, about 7:1 in dark) failed in dark on the iOS 27.2 iPad
  and both iOS 26.4 simulators while the iOS 27.2 iPhone passed it, so a run
  on the iPhone alone, as `after_doing` does, misses it; `isOnFlaggedPill`
  ignores it by its identifier (W2797). The issue text says only "Contrast
  failed for SwiftUI.AccessibilityNode"; the element screenshot names it.
  Each failing audit here reported a single issue, so a new filter can
  uncover the next misjudged element: after adding one,
  rerun the whole suite on every simulator. In W2797 the pill's filter
  uncovered a diff line judged from its lone line number "1" on both iPads
  (`isOnDiffLineOnIPad`), and on iOS 26 the file screen's "Back to verdicts"
  and a review section's heading just above the tab bar at the largest
  text (`diff-bottom-bar` and `card-section-heading` in
  `isOnReviewContrastMisjudgedOnIOS26`). Export the attachments of a run
  you keep: `mix ios.test` reuses its derived data, and a later run removes
  the earlier result bundle. iOS 26 reports some SwiftUI `Link`s as buttons, so a UI test finds a
  link as a link or a button (commit 7975ed01).
- `performAccessibilityAudit` reaches every element of a scrolled screen by
  itself, scrolling as it goes, and leaves the screen near the top, so an audit
  after each scroll step undoes the step. At the largest text, repeating the
  full audit also ran out of time ("Audit failed to complete in time", code
  -56, even after a retry). Audit once at the top, scroll to the end, then
  audit again with `auditAccessibility(skipping: .dynamicType, ...)`.
  `app.swipeUp()` moves a largest-text screen only a few lines; drag from 75%
  to 10% of the height with `press(forDuration:thenDragTo:)` (W2796).
- To audit a screen in both appearances, set `XCUIDevice.shared.appearance`
  and launch the app fresh for each, so the audit never reads a screen still
  changing colour. iOS 26.4's contrast audit failed the review's bar buttons
  (once from a crop of the Approve button's lower edge), its header avatar and
  its `ink-2` "Flagged first" on every run, from a fresh launch too, while iOS
  27.2 passed them and their pairs reach 4.5:1; `ReviewUITests` ignores those
  three containers on iOS 26 only (a `guard #available(iOS 26, *)` and a `guard #unavailable(iOS 27)`; Swift rejects both in one statement. Until W2797 it had only the second, which also let iOS 17 and 18 skip them). CI runs the
  XCUITests on iOS 26.5, so run the 26.4 simulators before completing (W2796).
- On the iOS 26.4 iPad, `ShellUITests.testEachTabOpensWithVoiceOverLabels`
  failed contrast on the Review queue's "3 waiting" on main as well, and
  `NowUITests.testRepliesToAReleasedTask` fails now
  and then on the keyboard's prediction bar ("TUIPredictionViewCell is missing
  useful accessibility information"), a system view (W2796).
- The audit's Dynamic Type check flags text inside a `LazyVGrid` or a
  `ViewThatFits` as partly unsupported, because both drop or swap a view as the
  text grows. Use an eager `Grid` or `VStack`, or an `AnyLayout` chosen by
  `dynamicTypeSize.isAccessibilitySize` (W2796).
- The Dynamic Type pass reports "Text clipped" with the element's frame at the
  normal size, although its larger text pushed the rest of the section under a
  bottom bar. Check the containing section's frame against the bar, as
  `isUnderReviewBottomBar` does; padding the text changes nothing (W2796).
- Switching `XCUIDevice.shared.appearance` and auditing straight away gave
  "Contrast nearly passed" on the navigation title, read mid-change. Launch
  the app fresh in each appearance instead, as the bullet on auditing both
  appearances says (W2796).
- On an iPad `app.navigationBars.buttons.firstMatch` can be the sidebar
  toggle, not Back. Match the back button by `identifier == 'BackButton'` or
  its label (W2796).
- A label that is a bare path ("mobile/ios/Stride/Assets.xcassets/Logo.png")
  fails "Label not human-readable". Build a reading in the view model, such as
  "Logo.png in mobile/ios/Stride/Assets.xcassets, 3 lines added", and give the
  row that label (W2796).
- `.accessibilityElement(children: .ignore)` gives VoiceOver one element, but
  XCUI and the audit still see the children: the audit failed a diff line's
  thin "−" marker (7.3:1 in dark) from a 7-by-16-point crop.
  `.accessibilityHidden(true)` on that child did not take it out of XCUI or the
  audit, as W2793 found for a sidebar count: search this skill before trying a
  fix it may already rule out. Merge such a glyph into a neighbouring text
  instead, as `DiffLineContent.gutter(in:)` puts the marker after the line
  number, so there is no element of its own to fail (W2797).
- Each audit call stops at the first issue it fails on, so one fix can
  uncover the next: W2797's diff screen failed a marker's contrast, then a
  blank hunk gutter as clipped text, then a header count's hit area, then a
  heading half under the pinned bottom bar. Dump every issue the handler sees
  in one run (below) rather than fixing them one run at a time.
- The hit-area check holds every element on a screen with screen-wide
  `.accessibilityAction(named:)` actions (or under a gesture) to 44 points, so
  short plain texts fail: the diff header's "+3 −1" (35 by 16), "Elixir" and
  even the 163-wide path. `.isStaticText` and moving the swipe onto the code
  block did not help, and padding each text to a 44 by 20 frame only moved the
  failure to the next text. `.accessibilityRespondsToUserInteraction(false)` on
  each text that is not a control fixed them all (`DiffHeader`, `DiffNoteRow`,
  W2797).
- Anything pinned above a bar covers the text scrolled behind it too: on a
  phone the review's problem notice failed contrast on the row behind it,
  while the iPad, with the content short of the notice, passed. Wrap such a
  notice in an `.accessibilityElement(children: .contain)` with an
  identifier and add it to `pinnedBars` (`review-problem-notice`,
  `review-approved-toast`, W2799), and excuse only text behind it
  (`frame.minY < bar.frame.maxY`), or the buttons below it go unaudited.
- A `.contain` container with an identifier around a single child that is
  itself a `.contain` element with an identifier takes over the child's
  identifier: wrapping the review's notice-or-toast stack hid
  `review-approved-toast` from XCUI whenever the toast showed alone. Name
  each notice on its own view instead (W2799).
- An audit filter that tells a pinned bar's own buttons apart by whether an
  element's middle lies inside the bar also lets through a heading half under
  the bar. Test membership instead: look for the element's label among the
  bar's descendants, as `isUnderBarsContrast` does (W2797).
- A row scrolled up past the navigation bar sits under the status bar, above
  the bar's frame rather than inside it, so a filter that only asks whether
  the bar's frame meets the element misses it: the Goal screen's first
  identifier, at y 36 over a bar from y 62, failed contrast on the iOS 27.2
  iPhone 18 Pro after a scroll to the end. `isUnderBarsContrast` now counts
  an element wholly above a navigation bar too (W2809).
- An audit failure names only the kind of issue. `XCUIApplication.audit` in
  `AccessibilityAudit.swift` prints an `AUDIT-ISSUE:` line for every issue it
  does not ignore, with the element's identifier, type, frame and label, so a
  failing run says what failed; grep the log for `AUDIT-ISSUE` rather than
  running again to find it (W2800). For more, print
  `issue.element?.debugDescription`, or `app.debugDescription` before the audit,
  in a one-off run in the scratch copy (W2797).
- A navigation title that is a file name ("greeting.ex") fails "Label not
  human-readable" at the largest text. A title takes no accessibility label,
  and a principal toolbar `Text` would clip at the accessibility sizes, so
  `isFileNameTitle` ignores that one issue only on a navigation bar title that
  `diff-path`'s reading ("greeting.ex in lib/example") names (W2797).
- An iPad audit failure on a count inside a tile can name the count as its own
  node without the tile's identifier; match it by frame containment in the
  tile, as `isOnCriteriaTile` does (W2796).
- A filter that skips issues under a pinned bar also hides the bar's own
  faults. Pair it with a largest-text test that launches with
  `-UIPreferredContentSizeCategoryName UICTContentSizeCategoryAccessibilityXXXL`
  and audits while scrolling; it found the review bar taking half the screen
  and splitting "Approve" mid-word. At accessibility sizes put such a bar's
  buttons, stacked, at the end of the scrolled content (W2796).
- A failed audit says only "Contrast failed for SwiftUI.AccessibilityNode". To
  see which element, export the run's attachments with `xcrun xcresulttool
  export attachments --path <xcresult> --output-path <dir> --test-id
  '<Suite>/<test>()'`; the "Element Screenshot" image shows the element. Give it
  an identifier and ignore only that issue, with its measured contrast. When
  many elements fail at once, list them all in a scratch copy of the test with
  `performAccessibilityAudit(for: .contrast) { print(...); return true }`; the
  audit stops at the first failure otherwise. In W2793 every text in the cards
  failed because `.shadow` sat on the whole card; shadowing only the
  background shape fixed it (W2793).
- A scratch test's `print` does not reach the `xcodebuild` log; write the
  dumped issues to a file in the scratchpad instead, which the simulator can
  reach (W2793).
- The audit's Dynamic Type check reports as "partially unsupported": text in a
  style that follows `caption2`, which stops shrinking at 11 points (the
  `label` style now follows `caption`); and every element of a `LazyVStack`
  row that its larger text pushes off the screen, because the lazy stack lets
  go of the row. Prove the second by swapping in a `VStack` in a scratch copy.
  "Hit area is too small" fires on any small element with its own label that is
  not text; the `.isStaticText` trait fixes a dot or pill that is not a
  control (W2793).
- The contrast check measures pixels, so thin small text can fail on an iPad
  (2x) and pass on an iPhone (3x): the Now filter's 11-point mono count in
  `ink-3` on `surface-sunken` failed there though the tokens reach 5:1, and
  still failed in `ink-2` (about 9:1), because the audit judges it from a
  7-by-16-point crop. A darker ink does not fix that: ignore such an issue
  narrowly, by its frame and text, as `isOnSegmentCount` does, or by an
  accessibility identifier, as `isOnCardMonoText` does for the cards' "D21"
  identifiers, and run the UI tests on the iPad before calling an audit fix
  done (W2793).
- The iPad (A16) shows the split view's sidebar upright and on its side, and
  iOS 27's audit fails the contrast of one sidebar row title or another from
  run to run (the Now row with its count on its side, the Review row upright),
  as iOS 26 did in dark; `isOnSidebarRow` ignores only the titles and the
  count, whose token pairs a unit test holds. An `.accessibilityHidden` text
  still shows in XCUI's tree and in audit issues. Dump the issues'
  identifiers in a scratch copy before writing an ignore, rather than
  guessing from the element screenshot (W2793).
- The simulator keeps the rotation a screenshot session left, and the home
  screen looks the same upright and upside down: open the app and take a
  screenshot to see which way up it is before a UI test run. An upside-down
  iPad fails the audits like an upright one (W2793).
- `xcodebuild build-for-testing` alone did not report the strict-concurrency
  errors in the test files that `mix ios.test` then failed on (W2793); trust
  only a full `mix ios.test` run.
- `SignInUITests.testFitsTheLargestTextInGerman` can still flake on the iPad in
  a full run with "Potentially inaccessible text"; rerun
  `StrideUITests/SignInUITests` alone before suspecting the change (W2792).
- An iPadOS sidebar `List(selection:)` sometimes fills the selected row with
  the tint and draws white text on it, and other times greys it, so the audit
  passes one run and fails the next. In dark the tint `stride-orange-ink` is
  light, and white on it is about 1.6:1. Draw the selection yourself, as the
  design's `.side a.on` does: rows as plain buttons, `stride-orange-ink` on a
  `stride-orange-soft` row background, and the `.isSelected` trait (W2790).
- To see which element an audit flagged, export the failure's attachments:
  `xcrun xcresulttool export attachments --path <xcresult> --output-path <dir>
  --test-id "ShellUITests/<test>()" --only-failures`. The xcresult path is in the
  `mix ios.test` output; the export holds the issue text and screenshots of the
  app and the element (W2790).
- Text inside a navigation-bar toolbar item does not grow with Dynamic Type, so
  the audit reports "Dynamic Type font sizes are partially unsupported" for it
  (the avatar's initials, W2790). Put such controls in the screen, as the
  design's corner row does, and hide the bar on the tab's first screen.
- A text bar button on iOS 26 and 27's glass fails the contrast audit even in
  `ink`, black on white to the eye ("Contrast failed for
  SwiftUI.AccessibilityNode"), so a sheet's Close button sits in the sheet's
  content with its title, as `ShellSheetView` does (W2790). The audit's element
  screenshot is in the xcresult: `xcrun xcresulttool export attachments
  --path <xcresult> --output-path <dir> --test-id "<Suite>/<test>()"`.
- On iOS 26 and 27 a tab bar item reports its SF Symbol name ("tray") as its
  identifier, so find a tab by its label, matching the start because Now's label
  may carry the badge (W2790).
- A `NavigationSplitView` sidebar row is a `Cell` with no label; its text is a
  child `StaticText` (with the badge as its value). Find it with
  `app.cells.staticTexts`, and a phone's tab with `app.tabBars.buttons`
  (W2790).
- In a sidebar, a list `.badge` fails the contrast audit on the selected row
  (faint as standard, white on red with `.badgeProminence(.increased)`). On a
  row that is not selected the audit also fails any count drawn in it (black on
  grey, and an ink-on-surface pill alike), and the row's own `StaticText`, whose
  frame is the whole cell; a longer settle changed nothing, and
  `.accessibilityHidden` does not keep the count out of the audit. `AppShell`
  draws an ink-on-surface pill (`sidebar-count`), gives the tab's label the
  count as its `accessibilityValue`, and `ShellUITests.ignoringSidebarIssue`
  ignores contrast only on that pill and on the `sidebar-tab` row with a
  value, selected or not: on iOS 27.2 the selected Now row fails too. On iOS
  26.4 in dark the audit also fails a plain unselected row (white on near
  black) below the selected one, though 27.2 passes it and a 2-second settle
  changed nothing, so that ignore checks `UIDevice.current.systemVersion` and
  `XCUIDevice.shared.appearance`. CI runs iOS 26, so run a new UI audit on the
  26.4 simulators in both appearances (W2790).
- While a split view's detail column shows its navigation bar, the contrast
  audit fails the sidebar's selected row even without a count. But hiding the
  detail bar always leaves no way back once the sidebar toggle hides the
  sidebar, since the toggle then lives in that bar. `AppShell` binds
  `columnVisibility` (start it at `.all`: `.automatic` starts an upright iPad
  with the sidebar hidden) and shows the detail bar (`showsDetailBar`) only
  while it is `.detailOnly` (W2790). Combining the row with `.accessibilityElement(children:
  .combine)` moved the "text clipped" report to an element without the
  identifier (W2790).
- To see what an audit issue is about, print `issue.auditType.rawValue`,
  `issue.detailedDescription` and `issue.element?.debugDescription` in the
  handler; `mix ios.test` filters prints, so read them in
  `mobile/ios/build/ios.test.log` (W2790).
- On an iPad a form sheet leaves the screen behind it dimmed and out of
  VoiceOver's reach, and the audit reports that text as "Potentially
  inaccessible text" (`.elementDetection`) with a nil element. `ShellUITests`
  ignores only that issue, only on an iPad (W2790).
- A screen the iPhone shows as a sheet is a form sheet on an iPad, shorter
  than the screen: the notifications prompt passed every iPhone audit, then on
  the iOS 27.2 iPad failed contrast on "Quiet hours" half behind its pinned
  answers (taller with the failed-save notice) and on the German title past
  the sheet's bottom edge at the largest text. Run a new sheet's UI tests on
  the iPad before review, name its scroll view's title in `sheetTitles` for
  `isPastSheetEdge`, give its pinned bar an identifier and a filter of its own
  rather than `isUnderBarsContrast`, whose tab-bar reach would skip the sheet's
  own buttons over an iPhone's tab bar, and audit contrast a third of the
  sheet at a time on the way down (`XCUIApplication.auditScrolling`, which
  Settings, Capture and Notify share since W2814), ignoring at
  each step text partly past the scroll view's edges
  (`isPartlyOutside(scrollViewTitled:)`): the iPhone's audit failed a sample
  card half past the prompt's top edge (W2811). The sheet itself clips that
  text at its edge: only the audit's crop of the element takes in the dimmed
  screen beyond. In a screenshot the Now screen's card title, lined up just
  under the sheet's edge, can look like the prompt's title spilling over.
  Crop the screenshot at full size before you call it an overflow, and add no
  `.clipShape` for it. The method is in stride-ios-testing, under "Prove
  clipping or overflow in pixels" (W2811).
- The audit's Dynamic Type pass reports a sidebar row as "Text clipped" on
  every run, though the same rows at the largest size pass. `ShellUITests`
  ignores `.textClipped` on the `sidebar-tab` identifier only (W2790).
- A tab's first screen in a split view's detail column takes only the width of
  its content, so its background is a narrow strip and its title centred: give
  the content `.frame(maxWidth: .infinity, alignment: .leading)`, as `TabRoot`
  does (W2790).
- A `SignInModel` built with `phase: .starting` and no services moves itself to
  signed out as soon as the root view's task runs; a drawing that needs the
  blank screen uses `.signedIn(.checking)` (W2790).
- A key path cannot use `Dictionary`'s `subscript(_:default:)`, so
  `$model.paths[tab, default: []]` does not compile; give the state a type with
  a plain subscript, as `TabPaths` does (W2790).
- A three-column `NavigationSplitView` started at `.automatic` showed the
  detail column alone on an upright iPad (A16, iOS 27.2), with the sidebar
  and the list hidden; `.doubleColumn` with `.navigationSplitViewStyle(.balanced)`
  shows the list beside the detail upright. A visibility set once at
  `.doubleColumn` showed all three lying down on one iPad run and kept the
  sidebar hidden on the next, so `StatusSplitView` sets it from the window's
  shape with `onGeometryChange` (`ShellLayout.statusColumns(for:)`). A UI
  test that turns the iPad and launches at once gets an upright window
  first: the split view is built at `.doubleColumn`, the shape turns to
  `.all`, and 12 ms later the split view reports the `.doubleColumn` it
  started with and shows it. Ignoring that report left the binding at `.all`
  while the screen showed two columns, since an unchanged value is never
  pushed again; `StatusColumnVisibility` takes the report and applies the
  shape in the next update, only when the first write is the columns it
  started with, so a first tap on an iOS that sends no report stands. A timestamped log the app wrote to the
  scratchpad (the simulator writes host paths) found the order (W2816). `NavigationSplitViewVisibility.automatic == .detailOnly`
  is true, since its equality compares the kind, so never test a rule on
  `.automatic` against `.detailOnly` as two cases (W2816).
- A `Button` whose label is only text merges the text into the button, so
  the text's `accessibilityIdentifier` is lost and the audit reports the
  whole button under the button's identifier; wrapping the text in an
  `HStack` with a `Spacer` did not change that. The tab and Settings rows,
  whose labels hold a `Label` or an avatar beside the text, kept their
  title's identifier. So the iPad's board rows failed contrast as
  `sidebar-board`, which `isOnSidebarRow` now names. Read the `AUDIT-ISSUE`
  line's `id` and `type` (9 is a button) before writing a filter (W2816).
