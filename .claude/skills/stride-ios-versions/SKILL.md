---
name: stride-ios-versions
description: Use with stride-ios when a Stride iOS change touches UI tests, accessibility audits or anything that differs between Xcode and iOS versions: CI's Xcode 27.2 and its nightly iOS 26.5 job against this Mac's Xcode 27.2, and the iOS 26 and 27 quirks earlier tasks hit and how each was handled.
---

# Stride iOS: versions

Part of the `stride-ios` skill, split out by topic. Load `stride-ios` first:
it says how a task goes here and names the other topic skills. This page is
the checklist; the stories behind each line are in the reference files below.

## Before you write

**CI and Xcode**
- Say in the completion notes that CI was not run (no push) and that iOS 26 was left to its nightly iOS 26.5 job (W3015).
- Put nothing that reads a secret in `ios.yml`: releases run from `ios-release.yml` on an `ios-v*` tag, pinned by `test/kanban/ios_release_test.exs`, and a step there gets a secret only through its own `env`, never a command line or an expression in its script (W2822).
- After any change to the code of `ios-release.yml` or the Fastfile, read it against "The secrets" in `docs/ios-release.md` and record the new digest in `@reviewed` (`ios_release_test.exs`): a guard that looks for a line passes when a line is added, such as a step that prints its environment, so the code's digest is pinned (W2822).
- Give each new message a release stops with (an `::error::` line, a `UI.user_error!`) its row in the failure table of `docs/ios-release.md`; the release test fails without one (W2822).
- No Mac here runs fastlane (no Ruby 3): keep the Fastfile to Ruby 2.6 syntax, check it with `/usr/bin/ruby -c`, read every option name from fastlane's source at the tag `Gemfile` pins rather than from memory, and say in the notes that the lanes have not run (W2822).
- Before writing that a tool never logs a secret, read what the tool itself prints in its source at the pinned version: match prints the repository's address in its summary and on a failed clone, so `MATCH_GIT_URL` must be a plain https address, which the Fastfile checks, and the claim holds only for the pin (W2822 reviews).
- Tell a manual run from a tag's push by `github.event_name`, never by whether the ref is a tag: a manual run can start on a release tag. Test a step's shell check by extracting it from the workflow and running it under bash (W2822 review).
- Sign a release with fastlane match, never Xcode's cloud-managed signing: on a fresh runner that asks Apple for a new development certificate each run and later runs fail (W2822).
- When an extension links StrideKit, check what its binary refers to with `nm -u` on its `.debug.dylib` before writing its privacy manifest: both extensions refer to `NSUserDefaults` through StrideKit and declare it (W2822).
- Expect CI to run Xcode 27.2 on the `xcode-27` image, the UI tests on `UI_TEST_WORKERS` simulator clones (shard 0, the gate's tests, on one), and one nightly iPhone job on Xcode 26.6 and iOS 26.5 (W3015).
- Expect the gate to run `SmokeUITests` and one named test for each section 19.2 flow, with no audit; rename a gate test in `ios.yml` and `@gate_flows` (`repository_layout_test.exs`) together, and give the gate only a test that opens no other app (W2821).
- Call no helper that can skip from a gate test (`launchOnIPadLyingDown`, `turnIPadOnItsSide`, any helper that names `XCTSkip` or calls one that does): the pin test collects them from `StrideUITests/*.swift` and refuses the call (W2821 review).
- Write a gate test with no `XCTSkip` and no `return` in its body, in a class named after its file: the pin test refuses both, and `ios.yml` stops when a named test has no declaration. Pin a workflow by the lines that could drop a test (the step's header, each `only=`, the trigger), not only by the names it lists (W2821).
- Keep `XCTSkip`, block comments and `#if` out of a gate suite's file altogether, name every UI test class after its file with one class per file (the nightly shards are dealt by file name), and name a drawing suite `...SnapshotTests`, adding it to both `ios.yml` steps and `@drawing_suites` (`app_workflows_test.exs`): the guards read a step's whole test selection with its comments left out, and refuse each of these (W2821 goal-scope charters).
- After any edit of a gate suite's file (`SignInUITests`, `PromoteUITests`, `ReviewUITests`, `RequestChangesUITests`, `LargeChangeUITests`), run `MIX_ENV=test mix test test/kanban/repository_layout_test.exs` at once: the pin reads the whole file, comments included, so an audit-only test's `XCTSkipUnless(XCUIApplication.runsAudits, ...)` there, a doc comment naming a skip, or a `return` replacing a loop's `continue` inside `forEachAppearance` fails it, and W3029 carried both through fourteen review rounds until the reviewer read the pin.
- After adding or removing a `func test` in a UI suite, print the nightly deal (`bash mobile/ios/scripts/ui_test_shard.sh <n> 3`) and say in the notes which suites changed shard: one added test moved three suites (W2821).
- Leave iOS 26 to CI; run the 26.4 simulators only to reproduce a failure in the nightly iOS 26 job (leaner plan, 2026-11-28, W3015).
- Run the iOS 17.5 and 18.6 iPhones when a change adds an `#available` branch or an API newer than iOS 17 (W2797).
- When a nightly audit failure does not reproduce here, suspect the runner's load or the parallel clones first, then the image, since CI runs this Mac's Xcode 27.2: record it in this skill and never add a test retry (2026-11-30, W3015).
- When a full-suite shard's tests near 60 minutes, raise `UI_TEST_SHARDS` in `ios.yml`'s `env` block, not the 120-minute job limit (2026-11-30).
- After a cancelled run, run the suites it never reached on the 27.2 simulators, and on 26.4 only for the iOS 26 job (2026-11-30, W3015).
- Treat a job "cancelled" with no runner and no steps as a runner shortage: `ios-rerun.yml` reruns it once; never rerun a job that started (2026-11-30).
- Read the run's `headSha` (`gh run view <id> --json headSha`) before you debug a CI failure (W2816).
- Locally, pass the approved simulator's UDID, not `prepare_simulator.sh`, which takes the first simulator of that name (2026-11-30).
- Do not read an audit handler's trace with no queries as an unexpected `auditType`; read the filters the test passed at that commit (2026-11-30).
- After a CI audit failure, run every suite that reaches the same screens on the 27.2 iPad in one run before pushing; CI no longer audits on iOS 26 (2026-11-29, W3015).
- Never name a test's local after a function the same test calls inside `#require` or `#expect`: Xcode 26.6 refuses it (W2802).
- Mark a `static let` in a `@MainActor` suite `nonisolated` when a `@Sendable` closure reads it (W2802).
- Install iOS 17 and 18 runtimes from Settings › Components, not `xcodebuild -downloadPlatform`; the iPhone 15 is the newest for iOS 17.5 (W2797).

**UI tests across versions**
- After the app opens another app, wait for that app (`safari.wait(for: .runningForeground, timeout: 30)`) and terminate it in a teardown block; never wait on the app's own state (W2813, W2814) `lesson:wait-for-app-to-leave`
- On the iPad, wait until the sidebar toggle `isHittable` before a second tap on it (`ShellUITests`, 2026-11-29).
- Find a pushed screen's back button with `app.backButton(previous:)`: from iOS 26 the identifier `BackButton` anywhere in the app, since the iPhone Duo's outer display draws it in the right-edge column above the tabs, outside the navigation bar; on iOS 17 and 18 the label in `navigationBars`, where an iPad's first button can be the sidebar toggle. There the label is the previous screen's bar title, not "Back", so always pass `previous:` (the goal's "G88"): GoalUITests' Back failed on the iOS 17.5 iPhone with the default (W2796, W2797, W2972).
- Find a tab with `app.tabControl(_:)`, by the start of its label: a phone's tab bar item, an iPad's `sidebar-tab` row, or on the iPhone Duo's outer display, which has no `tabBars` element, the button in the right-edge column whose identifier is the tab's SF Symbol (W2790, W2972); an iPad in a compact window (`-StrideStubNarrowLyingDown`) shows a tab bar, so `tabControl` takes it before the sidebar row (W2817).
- Expect `userInterfaceIdiom == .phone` on both of the Duo's displays, so `isPad` takes the phone branch beside its sidebar (W2972).
- Find a SwiftUI `Link` as a link or a button: iOS 26 reports some as buttons (commit 7975ed01).
- On "Lost connection to the application", read the newest `Stride-*.ips` in `~/Library/Logs/DiagnosticReports` first (W2797).
- Trust only a full `mix ios.test` run, not `xcodebuild build-for-testing` (W2793).
- Rerun `SignInUITests` alone before blaming the change for its iPad flake (W2792).
- Open the app and take a screenshot to check which way up the simulator is before a UI test run (W2793).
- After three -56 timeouts or a `mix ios.test` killed mid-test, `simctl shutdown` and `boot` the simulator; never put a run under a `timeout`, since a killed run is the cause (W2814, user 2026-12-02); on an iPad run SettingsUITests and ShellUITests apart (W2972).
- Run a task's UI tests on the iPhone 18 Pro too; when one fails there, run main's copy before blaming the change (W2801).

**Scrolling and auditing**
- Read every audit line in this skill as applying to a run with the audits on (`mix ios.test --audits`, the nightly full suite, the pre-TestFlight audit); a plain run skips the audits, and a test that only audits reports skipped (W3012).
- Before auditing an element you scrolled to, or tapping a point inside a tall one, scroll until the window's frame contains its frame, not just until it is hittable: a 450-point German Settings row was hittable with its switch below the screen (W2801, W2972).
- Audit a long screen once at the top, scroll to the end, then audit again skipping `.dynamicType` and `.textClipped` (W2796, W2801).
- Audit the end of a long largest-text screen with its last row in view, not scrolled to the bottom, and check a footer by its label (W2807): the German largest-text Backlog with a promote bar ran out of time at its very end on both tries in two iPad runs, and passed with its last card dragged to the bottom of `auditedPart` and the bar, checked first by its label and frames, just below it (`testTheBarSitsAfterTheCardsAtTheLargestText`, W3034).
- Drag from 75% to 10% of the height with `withVelocity: .slow, thenHoldForDuration: 0.6`, never a drag with no velocity or `swipeUp()` before an audit (W2796, W2814) `lesson:flick-before-audit`
- Before auditing a screen that scrolled itself, such as the Boards promote notice's `scrollTo` to the top, bring the list back to its top with `app.scroll(toTopOf:showing:)` (`StubSignIn.swift`): with the navigation bar hidden the column chips sat under the status bar, where no excuse applies, `auditedPart` reached under the status bar too, and the dark audit failed a chip on the iPhone 18 Pro (W3034).
- Use `XCUIApplication.auditScrolling` for any stepped audit; when a stop runs out of time, move off it, never audit it again (W2814).
- Re-read the scroll position after each audit in a step loop: an audit that reports cut text scrolls back to show it (W2814).

**Contrast**
- Launch the app fresh in each appearance before auditing it; never switch `XCUIDevice.shared.appearance` and audit straight away (W2796).
- Run a new UI audit with `--audits` on the 27.2 simulators in both appearances, and on the iPad, before completing; iOS 26 is left to CI, as the line under "CI and Xcode" says (W2790, W2793, W2796, W3015).
- Read the failed element's screenshot or `AUDIT-ISSUE` line, then ignore only that element by an identifier on its container; a darker ink does not fix a misjudged thin glyph (W2793, W2794, W2797).
- After adding an audit filter, rerun the whole suite on every simulator: it can uncover the next misjudged element (W2797).
- Run a test at a text size no other test of that screen uses on the iPad as well as the iPhone, with `--audits`: the file screen at xxxLarge passed on the iPhone 18 Pro and the iPhone Duo, and the iPad's audit failed the header's "−1" count from a crop there (`isOnDiffCountsOnIPad`, W2819).
- Excuse a short count inside a row that is one element by its place in the row, on the device whose run failed it: the iPad failed the review file row's lone "−4" at the default text in light, and `isOnReviewFileCountOnIPad` takes only an element in the row's trailing half no wider than a count (W2819).
- Read the issue's frame against the screen by hand before filtering anything (W2801).
- Give an element with no identifier (`id=-`) one first, on the `Text` itself (2026-11-29).
- Draw a decorative marker as a shape, never a lone `Text("•")` (W2802).
- Merge a decorative glyph into a neighbouring text; `.accessibilityHidden` does not take it out of the audit (W2793, W2797).
- Put `.shadow` on the background shape only, never on a whole card (W2793).
- Give a toast drawn inline, not floating, no shadow: in dark mode its ink-coloured shadow glows light behind the text above it, and the audit failed that text's contrast against the glow (`DecisionToast(floats: false)`, W2817).
- Put a sheet's Close button in the sheet's content, not in a text bar button on the glass (W2790).
- Wrap a notice pinned above a bar in its own `.contain` element with an identifier, add it to `pinnedBars`, and excuse only text behind it (W2799).
- Name each notice on its own view; a `.contain` container around one `.contain` child takes over the child's identifier (W2799).
- Test whether an element belongs to a pinned bar by its label among the bar's descendants, not by its midpoint (W2797).
- Count an element wholly above a navigation bar as under the bars (W2809).
- Excuse contrast on text the window's top or bottom edge cuts, or that ends in the home indicator's 34-point strip, with `isCutByScreenEdge`: the iPhone Duo's outer display has no tab bar to cover a screen's end, and a shorter screen shows the screen behind a sheet above it (W2972). Excuse the strip only in a window the outer display's size (`duoOuterDisplay`): scope an audit excuse to the device whose run proved it, never to every phone (W2972 review).
- Before auditing a screen whose end lies below the Duo's outer display, bring the element the test checks wholly into the audited part with `app.scroll(_:intoAuditedPartOf:)`, rather than widening an excuse: Sign in's locked panel left "See the plans" half cut by the window's bottom edge, and the audit failed its contrast (`testAPersonWithoutTheOrganizationPlanSeesTheLockedPanel`, W2974).
- Match a count inside a tile by frame containment in the tile (W2796).
- Pair a filter that skips text under a pinned bar with a largest-text test that audits while scrolling; at accessibility sizes stack the bar's buttons at the end of the content (W2796).
- For a new sheet: run its UI tests on the iPad, name its title in `sheetTitles`, give its pinned bar an identifier and a filter of its own, and audit with `auditScrolling` (W2811).
- Crop a screenshot at full size before calling something an overflow, and add no `.clipShape` for it (W2811).
- Ignore the dimmed screen behind an iPad form sheet (`.elementDetection`, nil element) only on an iPad (W2790).
- Read a contrast issue's element by its label (the activity's `Find the "<label>" StaticText` query in the xcresult), not by its element screenshot: on an iPad form sheet the screenshot of text cut by the sheet's bottom edge shows the dimmed screen behind, and W3029 first filtered the goal's "FERTIG" heading there when the issue was the task's second acceptance criterion. A sheet whose title stands above its scroll view (the task sheet) is missed by `isPastSheetEdge`, which finds the scroll view by its title: excuse `isPartlyOutside(scrollViewTitled:)` on a text inside it and step down with `auditScrolling` (`isKnownOnTaskSheet`, W3029).

**Dynamic Type, clipping, hit areas and labels**
- Use an eager `Grid` or `VStack`, or an `AnyLayout`, for audited text, never `LazyVGrid` or `ViewThatFits` (W2796).
- For "Text clipped", check the containing section's frame against the bottom bar; padding the text changes nothing (W2796).
- Never use a style that follows `caption2`; prove a `LazyVStack` row issue by swapping in a `VStack` in a scratch copy (W2793).
- Add `.isStaticText` to a small dot or pill with its own label that is not a control (W2793).
- Add `.accessibilityRespondsToUserInteraction(false)` to each text that is not a control on a screen with screen-wide actions (W2797).
- Give a row whose label is a bare path a reading built in the view model (W2796).
- Keep text controls out of a navigation-bar toolbar item: it does not grow with Dynamic Type (W2790).
- Do not add `.lineLimit(1)` to audited text; try a filter after two layout attempts, not five (W2803).
- Give a linked card no `.contain` container of its own; the link reads its parts as one button (W2797).
- Keep a label-style heading out of a lazy list's `.contain` container; bisect a "no element" issue by removing one new view per run (W2804).
- Write `XCUIScreen.main.screenshot()` and the issues to the scratchpad before an audit to see what it saw (W2804).
- Audit a sheet before tapping its field, and never focus a sheet's field when it opens (W2800, W2803).
- Never hide from VoiceOver a control's label drawn beside or above it: the audit reports "potentially inaccessible text" with no element at some scroll stops. Make the whole row a switch with `.accessibilityRepresentation` (`SettingsSwitchRow`); for a `DatePicker` leave the drawn label visible (`SettingsTimeRow`), since its representation keeps a frame of its own, and give the picker under it an `EmptyView` label, as the system's picker beside its name already has, or VoiceOver reads the name twice (W2974); for a text field leave the drawn label visible and keep the field's own label too, since `.accessibilityLabeledPair` names nothing on iOS and XCUI showed the field unnamed without it (`CaptureView`, W2974); prove either with a stop-by-stop sweep (W2972).
- Audit a system `confirmationDialog` or `alert` with `skipping: .dynamicType`: the system draws it, and the audit fails its title as a `UILabel` whose font size cannot change (the sign-out question, in its action sheet and in its alert on the iPhone 18 Pro, W2819).
- Keep a `TextField`'s placeholder to a word or two and name the field in full with `.accessibilityLabel`: a placeholder never wraps, and the audit failed "Search time zones" as text that may clip at larger sizes, at the default size in English (`TimeZonePicker`, W2819).
- Match a text drawn in the upper-case `label` style without case (`label ==[c] %@`): XCUI reads the drawn capitals, so `staticTexts["Ihre Antwort"]` did not exist while "IHRE ANTWORT" did (W2819).
- While a system `confirmationDialog` shows, also ignore the "potentially inaccessible text" issue with no element (`isBehindSystemDialog`): its glass shows the screen behind it blurred, and in dark on a phone the audit took that blur for text (W2819).
- Expect an iPad to show a `confirmationDialog` as a popover 256 points wide beside its button: at the largest German text the sign-out question's message ran under its answer and the window's bottom edge cut the answer, so assert the window contains the answer's frame, and ask in an `alert` at the accessibility sizes (W2819).
- After an alert's Cancel, wait for the sheet under it (`waitForExistence`) before asserting on it: its elements come back into reach a moment after the alert's buttons go (W2819).
- After an action that closes a sheet, wait for the sheet's element to go (`waitForNonExistence`), never assert `exists` is false at once: with the animations on, as an audited run has them, an iPad shows Sign in behind the form sheet while the sheet still slides away, and `testSignOutAsksFirst` failed "Settings stayed after Sign out" twice (W2819).
- On a phone, scroll to a sheet's button again after an alert over the sheet closes: the sheet came back at its top, and Sign out was below the window (W2819).
- Pass `isOnSidebarSettingsPushedOut` in a default-text audit beside the iPad sidebar only where an iPad run fails without it: `TaskUITests` and `GoalUITests` lacked it and failed seven tests on the iPad's Settings row, while `TargetUITests`, `AgentsUITests` and `GoalsUITests` passed all their audits there without it. The judgement comes and goes: `StatusColumnsUITests` passed without it in one iPad run and failed `testAGoalOpensBesideTheList` on the Settings row in the next, so it passes the excuse too; when a suite beside the sidebar fails on that row once, add the excuse to its default-text audits rather than rerun (iOS 27.2 iPad (A16), 2026-12-04, W2819).
- Type a short value in a test that audits a one-line field after typing: once the keyboard is away the field shows only the start of a longer value, with an ellipsis, and the clipped-text check fails it, as it would any one-line field (New task's title at the largest text, W2819).
- Expect a Boards column chip's and a Goals filter's medium-weight Geist label to be failed as clipped on any device, and their filters apply on every iOS; the Now filter's label is failed only before iOS 26 and on the iPhone Duo's outer display, and its filter applies only there (W2797, W2803, W2810, W2972).

**Finding what failed**
- Grep the log for `AUDIT-ISSUE` before running again; read its `id` and `type` (9 is a button) before writing a filter (W2800, W2816).
- Dump every issue the handler sees in one run rather than fixing one per run (W2797).
- When a UI test logs "App event loop idle notification not received" and its queries time out, `sample` the app (`sample $(pgrep -x Stride) 3 -file <scratch>`) while it hangs and read the app frames on the main thread: it found a layout loop (W2817).
- Export a failure's element screenshot with `xcrun xcresulttool export attachments`, and export a run you keep before the next run removes it (W2790, W2797).
- Write a scratch test's dumped issues to a scratchpad file; `print` does not reach the log (W2790, W2793).
- Dump the issues' identifiers in a scratch copy before writing an ignore, rather than guessing from the screenshot (W2793).
- Search this skill before trying a fix it may already rule out (W2797).
- After a run whose UI tests ran on simulator clones, read each failure from the xcresult, not `mobile/ios/build/ios.test.log`, which holds no failure text for them: `xcrun xcresulttool get test-results summary --path <bundle>`, then `tests`, `activities --test-id <id>` and `export attachments --only-failures`, on the newest bundle under DerivedData's `Logs/Test` (W2819).

**Tabs, sidebar and split view**
- Draw the sidebar's selection yourself: plain button rows, `stride-orange-ink` on `stride-orange-soft`, and the `.isSelected` trait (W2790).
- Draw a sidebar count as an ink-on-surface pill (`sidebar-count`) and give the row the count as its `accessibilityValue` (W2790).
- Start `columnVisibility` at `.all` and show the detail bar only while it is `.detailOnly` (W2790).
- Give a tab's first screen `.frame(maxWidth: .infinity, alignment: .leading)` (W2790).
- Use `.signedIn(.checking)` for a drawing that needs the blank screen (W2790).
- Give state that a key path subscripts a type with a plain subscript, as `TabPaths` does (W2790).
- Set a three-column split view's visibility from the window's shape (`onGeometryChange`), and never test `.automatic` and `.detailOnly` as two cases (W2816).
- Check a width threshold against the real detail column, not the screen: an iPad (A16) lying down with the sidebar and the review queue beside it leaves the detail 599 points, so a 600-point side-by-side threshold stacked there (W2817). A threshold cannot tell the iPad lying down (599) from the iPhone Duo's inner display (about 666), where the spec column is wider: fix what breaks in a narrow column inside it, from the measured `tilesInOneColumn`, as the spec's file rows stack their paths with the flag and counts `fixedSize` (D490, W2974).
- At the accessibility sizes put a sidebar row's icon or avatar above its title (`SidebarLabelStyle`), keeping the drawn selection, the count pill and the title's VoiceOver reading: beside the icon in the Duo's 235-point sidebar German "Jetzt" broke mid-word (D491, W2974).
- Run every UI suite that reaches a screen on the iPad when the iPad shows that screen differently: the review workspace put the old review tests' Approve bar and toast in new places (W2817).
- Expect an iPad's Review tab upright to fold its sidebar behind the queue's button, as Agents does: a test that waits for `sidebar-tab` after a turn there waits forever; `FoldUITests` counts the workspace's spec as the regular shell (W2817).
- Lying down, expect the audit's larger text to push the last rows of a lazy list (the review queue, the sidebar's Settings row) out of it, as a Dynamic Type issue; `isOnLazyCard` and `isOnSidebarSettingsPushedOut` cover them (W2817). On the iPad the Settings row is pushed out upright too since its rows stack at the accessibility sizes (D491), and the sidebar's lazy list has not made Agenten at the largest German text, so `tabControl` drags the iPad sidebar's column until the row can be hit (W2974).
- Expect a queue row tapped on a phone laid out regular by `-StrideStubWideLyingDown` to pick nothing on the iPhone 18 Pro, even after the workspace's `review-workspace-pick` shows; `ReviewWorkspaceUITests` runs its large-change case on the iPad until that is fixed (W2817).
- Expect a `Button` whose label is only text to report under the button's identifier, not the text's (W2816).

## References

- [references/ci.md](references/ci.md): read when CI fails, when you change `ios.yml`, or when the nightly iOS 26 job and 27.2 disagree.
- [references/ios-17-and-18.md](references/ios-17-and-18.md): read when you run or fix the iOS 17.5 and 18.6 simulators, or the iPad audits W2803 and W2804 filtered.
- [references/audits-scrolling.md](references/audits-scrolling.md): read when an audit runs on a scrolled or long screen, or times out (-56).
- [references/audits-contrast.md](references/audits-contrast.md): read when a contrast audit fails, or when you add a pinned bar or a sheet.
- [references/audits-other-checks.md](references/audits-other-checks.md): read when Dynamic Type, clipped-text, hit-area or label checks fail.
- [references/audits-debugging.md](references/audits-debugging.md): read when you need to see which element an audit failed.
- [references/shell-and-sidebar.md](references/shell-and-sidebar.md): read when you work on the tab bar, the iPad sidebar or a split view.
- [docs/ios-ci.md](../../../docs/ios-ci.md): the CI workflows, the steps after a failed run, and the CI run history.

## Keep this skill current

- Add a lesson as one checklist line here, with its task id (and `lesson:<id>` when `mix ios.lessons` enforces it), plus its story in the matching reference file, in the same task.
- Correct or delete a line that turned out wrong, here and in its reference file.
- Put a dated CI run's story under "CI run history" in docs/ios-ci.md, and its rule here.
- After editing a skill, load it again with the Skill tool: the project skill gate (docs/claude-skill-gate.md) counts only loads made after a skill's SKILL.md last changed.
