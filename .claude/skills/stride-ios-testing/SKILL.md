---
name: stride-ios-testing
description: Use with stride-ios when running, writing or debugging the Stride iOS app's tests: the approved simulators and their UDIDs, UI test gestures, the Drawing snapshot tests, test side effects on the simulators, and the break-it checks in a scratch copy.
---

# Stride iOS: testing

Part of the `stride-ios` skill, split out by topic. Load `stride-ios` first:
it says how a task goes here and names the other topic skills. Read the
checklist every time. Open a reference file when its topic comes up; it holds
the stories and measurements behind each line.

## Before you write

**Simulators.** Use only these approved devices (iOS version, UDID):
- iPhone 17, 27.2 `87188572-876A-4E60-8006-88D450B95063` (the user's live panel) · iPad (A16), 27.2 `D3ADE155-857E-4F58-9421-084941FD2180`
- iPhone 18 Pro, 27.2 `6181ED90-41ED-4B18-B15F-2BDCE941B603` · iPhone Duo, 27.2 `36216F0B-E373-43FB-AD2D-7B865897C011`
- iPhone 17, 26.4 (CI repro) `65FEB951-BC19-4DB3-B21F-694E01C50091` · iPad (A16), 26.4 `DAA6D668-0204-4934-BA97-63084A1DD624`
- iPhone 15, 17.5 (minimum) `BCAC81DE-3D1B-4AF3-AE84-0A4EFE02192B` · iPhone 16, 18.6 `D3A49076-FA01-4039-B8AB-7C67EA1B077C`
- Look at the app with `xcrun simctl` (launch arguments, `simctl ui <UDID> appearance dark`, `simctl io <UDID> screenshot`), not the Claude simulator tool (user, 2026-11-28).
- Do a step that needs a tap in a UI test or a stub argument; simctl cannot tap, and `-StrideStubSignIn allow` still waits for a tap on Sign in (W2802).
- Never work around the simulator tool's consent prompt; plain `xcodebuild` and `mix ios.test` need none.
- Leave the iPhone 17 27.2 in English at the normal text size when done.
- Boot with `xcrun simctl bootstatus <UDID> -b` before a run; a hang on "Invalid connectionUUID" is a CoreSimulator boot hang.
- Keep test simulators booted between suites and after the task; keep `simctl shutdown` out of every script, break-its included (W2802).
- Run tests on one device at a time, and one run per device: start the next only after the last run's task notification. Swift Testing's "Test run with N tests" line ends only the unit half; the UI tests follow, and a second run's install kills their app ("Lost connection to the application") (W2972).
- Fix on the iPhone 18 Pro, even an iPad-only failure: reproduce it on the iPad once, fix it on the iPhone where it shows, and keep the iPad for one pass at the end. W2817 spent 14 runs of 4 to 7 minutes on the iPad (W2817).
- Fix every failure a run shows before the next run, then rerun only the failed tests (W2817, W3012).
- After two failed runs of one test, stop and read its xcresult screenshots and `AUDIT-ISSUE` lines before a third: W2817's flick test failed four runs and its web-button test five, one guess per run (W2817).
- Run no whole-scheme pass per task: the changed suites are the evidence, and the nightly CI suite and one run before a TestFlight build cover the rest (user, 2026-12-03, after W3012 ran the whole scheme four times).
- When a verification step names an iPhone 16, use the approved iPhone 17 and iPad (A16) and say so in the completion notes.
- Check every changed screen on iPad and iPhone: upright and on its side, light and dark, largest text, German, narrow split view; check scrolling on a phone.
- At the largest German text, scroll to Anmelden before tapping it, and check the first tap after a launch took (W2802).
- Prove clipping or overflow in pixels before changing a view: crop a full-size screenshot with `sips`, or stroke the frame red (W2811).
- Mark a debug frame `// DEBUG-GEOMETRY`; `grep -rn DEBUG-GEOMETRY mobile/ios` must find nothing before any test run or review (W2811).
- When a fix changes nothing on screen, question the diagnosis before a second fix, and remove the first unless the crop needs it (W2811).
- Never take an audit contrast issue near a sheet's edge as proof of overflow (W2811).
- Take the screenshot again when the tool says the screen "was still changing".
- On the iPhone Duo, screenshot one display with `xcrun simctl io <UDID> screenshot --display=1` (outer, lit while closed) or `--display=3` (inner); fold it only with the simulator tool's `set_posture`, which simctl and XCUI lack (W2972). A UI test's `XCUIScreen.main.screenshot()` captures only the outer display, black while it is folded open: to walk the inner one, have the test write a request file to the scratchpad and wait for it to go, while a loop on the Mac takes `--display=3` and removes it (W2974).
- Test a fold in a UI test by turning a phone with `-StrideStubWideLyingDown`, which lays it out in a regular width on its side, and an iPad, already regular upright, with `-StrideStubNarrowLyingDown` (`FoldUITests`, W2972). The Duo's outer display does not turn, so the test skips there when no sidebar shows and the window stays tall; a turned window with no sidebar still fails (W2972).
- Open an unlinked screen with a debug stub argument that sets `AppRouter.launchRoute`; never push it in `atLaunch` (W2802).
- Start a UI test on the screen it tests, not by tapping there: `launchIntoReview` (`-StrideStubOpenReview review|changes`, the sheet opened by the review's model on its first load that can take changes) and `launchIntoSettings` (`-StrideStubOpenSettings`, `AppRouter.launchSheet`) in `StubSignIn.swift`; keep one test per screen that gets there by taps (W3013).

**Gestures**
- Page sideways in a `ScrollView` with a `UIGestureRecognizerRepresentable` pan whose `gestureRecognizerShouldBegin` passes only sideways velocity, never a `DragGesture` (W2797).
- Measure a representable pan's swipe from touch-down (`touch.location(in: nil)`), never from `translation(in:)` (W2812).
- Never return true from `shouldRecognizeSimultaneouslyWith` for every recognizer; break-check each delegate method you add (W2797).
- Test a flick with `press(forDuration: 0, thenDragTo:, withVelocity: XCUIGestureVelocity(5000), thenHoldForDuration: 0)` and measure how far a header moved (W2797).
- Check that a gesture starts on an element with a point in the window's frame, never `XCUICoordinate.screenPoint`: it stays in the upright screen's coordinates while an iPad lies on its side, so the code under the flick failed `frame.contains` (W2817).
- Debug a recognizer with `NSLog` in a scratch copy, read through `xcrun simctl spawn <UDID> log show`; xcodebuild's log is the runner's (W2797).
- Find a `Menu` row by its label, leaving out the menu's own button and `sidebar-board` rows (`BoardsUITests.pickerRow`) (W2803, W2816).
- Press a hardware-keyboard shortcut in a UI test with `app.typeKey("j", modifierFlags: [])`. Prove J and K on the iPad by the queue row's `isSelected`, since the stub answers every task with the same review and its title never changes (`KeyboardShortcutUITests`, W2818).
- Prove a file page by `diff-position` ("2 of 3"), never `diff-path`: the stub answers every file with the same diff, so a path check passes only in the gap while the next file loads (`KeyboardShortcutUITests`, W2818 review).
- On an iPad, scroll down the element's own column (`scroll(untilHittable:)`), and call `app.revealSidebar()` before leaving the Agents tab (W2816).
- Pass a pinned bar to `scroll(untilHittable:clearOf:)`: an element under the bar still counts as hittable, and the tap goes to the bar (Promote on the Duo, W2972); assert each picked card `isSelected` right after its tap.
- After Back on a phone, wait for the pushed screen's element to go before tapping the screen below; a tap while Back slides opens nothing (`GoalUITests.closeTask`, W2972).
- Reach a sidebar row at the largest text by dragging the sidebar's column slowly until it can be hit, first toward where the row must be (`app.scrollSidebar(toward:)`, which `tabControl` and `sidebarSettingsRow` use) (W2816, W2974).
- Bring a far-down element into view by dragging, inside its own scroll view, what is left of it below the part of that scroll view the window shows (above any tab bar), plus 60 points, since a drag of a few points never scrolls (W2817), capped at 60% of that part, until the part of the scroll view the window shows holds it, and assert that; never a fixed count of fixed drags, never the window alone (an iPad form sheet is shorter than the screen) and never the scroll view alone (a phone's sheet reaches below the window) (`testASwitchRowIsTheSwitchAtTheLargestText`, W2972). Use `app.scroll(_:intoAuditedPartOf:)` in `StubSignIn.swift`, whose part also stops above a tab bar, the band over it that iOS 26's audit excuses and the Duo's home-indicator strip, so an audit after it really judges the element (W2976). It drags an element above the part back down the same way, such as a sheet's Send after a chip far down it, and `across:` moves the drags into a sheet's left margin, beside a field that scrolls on its own (W2969). Pass `excusing: .none` for a phone's sheet, which hides the tab bar and whose filter excuses no band: the sheet's end lies in the hidden tab bar's band, so its footnote stayed 33 points below the part through every drag; pass `.navigationAndTab` where the filter excuses text under a navigation bar, so a title under it fails the assert (W2969). Its twelve default `attempts` reach about seven times the part; pass more for an element at the end of a very long screen, as the German largest-text large-change review's web button needs thirty (W3013). An element taller than the part never fits: when the drags alternate up and down, compare its height with the part instead of adding attempts (the large-change notice under the expanded German title, W3013).
- Wait for a switch with `XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object:)`; tap a `Toggle` at `dx: 0.95` (W2804).
- After scrolling a `LazyVStack` to its end, take `element(boundBy: query.count - 1)` (W2804).

**Writing tests**
- Write unit tests in Swift Testing; only StrideUITests uses XCTest (swift-testing-pro) `lesson:xctest-unit-test`
- A "snapshot test" is a `Drawing` pixel test; extend `Drawing`, never add a snapshot package.
- Use `drawnRows` and `drawnWidth` only on a view that leaves the window's corner bare; find edges with `firstDrawnRow` and `lastDrawnRow` (W2797).
- Give a part a test samples at fixed points `.ignoresSafeArea()` (W2797).
- Test stacking with `inkBands(x:y:)` in a filled shape (W2796), else `rows`/`columns(where:atLeast:)` with `atLeast` above a stem's height (W2814).
- When a break passes a drawing test, dump the drawings to PNG before changing the test again (W2814).
- Before widening a drawing tolerance, dump whole rows of what it would excuse, every column, and check them for ink: a first probe sampled four columns at the window's edge and read iOS 26's glass tab bar shadow as a tint one step off the background, when across the bar it reaches 13 off; the shadow runs in light only to the window's last row, weakening and narrowing, so `expectSameExtent` ends a drawing above a shadow fading out at its end (`lastRowAboveFadingShadow`) when the two end over 12 rows apart, and still holds the ends within 12 rows, never a bigger row count (W3041).
- Stack a control under its text at accessibility sizes with `.labelsHidden()`; never hide the drawn text alone: make the row the control with `.accessibilityRepresentation` (a switch) or leave the text visible to VoiceOver (a picker) (W2814, W2972).
- Page through the whole screen in German at the largest text before completing; the audit misses mid-word breaks (W2814).
- Tell enabled ink from disabled with `darkest(in:)` on one band of rows (W2797).
- Judge a text's ink by how many pixels pass the halfway mark to the next ink (`count(where:in:columns:)`), allowing a few, never by one pixel's extreme: the iPad draws dark text with edge pixels up to about 11 lighter than its ink, and one sat on ink-2's and ink-3's midpoint (`quietHoursNoteWraps`, W2970).
- Find a pill by its fill colour as the longest run of rows with at least 20 matching pixels: glyph edges and the progress bar's empty segment (`surface-sunken`) come within 6 per channel of `st-backlog-soft` in light, in short runs; read its columns only on those rows (W2968). Join the gaps the pill's own letters leave (`bands`' default 12 rows): a flag pill's text cut its fill rows into three bands three rows apart, and compare its rows with a pill drawn alone to catch one broken onto two lines (`narrowFileRowStacks`, W2974).
- Read how a row XCUI sees as one element lays out its parts from its screenshot with `ElementPixels` (StrideUITests): neutral ink by its distance from the row's own top trailing corner and red by hue, so the check holds in both appearances; skip the leading 12 points where a selection bar draws, and on an iPad assert the row is the one you meant rather than return early (`assertPathUnderFlag`, `assertSidebarIconAboveTitle`, D490, D491, W2974). Bring the element wholly into the window first (`scroll(_:intoAuditedPartOf:)` on the scroll view that holds it, then assert the window contains its frame; the iPad workspace lying down keeps `review-title` in its header above the spec's own scroll view, so find that one by `review-workspace-spec`): a hittable flagged row ran past the iPad's bottom edge lying down, and a partial screenshot reads wrong. On an iPad lying down (`.landscapeLeft`) an element's screenshot came back in the screen's upright frame, sideways, so the flag's text read as rows 35..<127 and the path as starting at row 21: `ElementPixels` turns a screenshot whose shape is the element's turned a quarter back upright (W2974).
- Take a line's end for a hyphen only when its bar stands alone in its columns, with a column bare on the bar's rows before it: the r ending German "zur" is a short bar at the line's end too, joined to a stem with ink below it, and `notifySampleTitleHyphenates` passed with the title in plain `Text` until `endsInAHyphen` checked (W2974).
- Tell how text broke by splitting its ink rows into lines with gaps of up to 12 rows kept inside a line (an i's dot), then counting the ink rows at a line's last column with `rows(where:in:column:)`: a hyphen is one short bar, an E's end three. Never guess the break point; SwiftUI takes the last soft hyphen that fits. Read only the text's columns (`rows(where:inColumns:)`) when an icon beside it is centred across its lines, or the icon joins the lines into one (`verdictTileHyphenates`, W2972).
- Draw German with `.environment(\.locale, Locale(identifier: "de"))`; `Drawing` takes no locale.
- Give a new helper in an `XCTestCase` or `XCUIElement` extension a first argument label no other helper of that name uses: Objective-C names a method by its labels, not its types, so `waitFor(_:label:timeout:)` taking a closure clashed with the one taking a `String` and the run failed to build (`waitFor(_:labelPasses:)`, W2818).
- Put drawing tests in `SnapshotTests`, `SharedViewSnapshotTests` or `ScreenSnapshotTests`, or update `ios.yml`, `mobile/ios/CLAUDE.md` and the suite list in `app_workflows_test.exs` (W2789, W2820).
- Give a new screen or state a `ScreenCase` in `StrideTests/Snapshots/` and its list a place in `ScreenCase.all`: `ScreenSnapshotTests` then draws it in both themes, at the largest text, against its other states, and in German and on an iPad when the case says so (W2820).
- Load a `ScreenCase`'s model before building its view, and hold a loading state with `ScreenFixtures.held()` or one part's requests with `ScreenFixtures.holding`. A `Drawing` never suspends, so the view's own `.task` runs only after the drawings: the `holds` check after them catches what drawing itself changes, not a reload (W2820 skill review).
- Check an iPad layout in both drawings, upright and lying down, and give each state the app's state types name a `ScreenCase`, or name it in `docs/ios-screen-drawings.md` as left out (W2820 skill review).
- Draw a regular width with `Drawing(sizeClass: .regular)`: a window's width does not set the size class, and beside a sidebar read the background at `trailingCorner` (W2820).
- Keep `SmokeUITests` to sign in, each tab, a review and no audit; give a new tab a row in its `tabs` list.
- Give CI's gate a flow test that stops before another app opens: split the in-app assertions into a helper both tests call, as `LargeChangeUITests.assertShowsTheGuard(in:)` serves the gate's test and the nightly Safari test (W2821).
- Test what a model does when the connection returns with `ReviewServer` and `ConnectivitySwitch` (`StrideTests/Support`), counting the asks: `ReviewConnectivityTests` proves one reload on coming back, and a 404 then (W2821).
- Draw a component padded, with a width, top-aligned, and a tall `height:` under 2730; allow 5 points of card shadow; match German times loosely.
- Draw a tall part in a window tall enough to hold it, and dump it to PNG once to check: SwiftUI squeezes content taller than the window, its rows draw over each other and the lines read wrongly. The German prompt's choices at the largest text need about 2100 points, and in 1600 the quiet hours test counted 2 hyphenated lines against 2 on the iPad (`reviewPart(height:)`, D487's test, W2819).
- Look for an ellipsis with a temporary `UIGraphicsImageRenderer` PNG test, deleted before the commit (W2789).
- Give a `Text` beside an image `.fixedSize(horizontal: false, vertical: true)`; prove wrapping by drawing two widths.
- Draw widget faces at the smallest widget's size, inset 40, in German at `.xxLarge` and the largest size; put caps in a drawn view (W2815).
- Take a device offline mid-test with `FixtureAPI(isOffline:)` and an `OSAllocatedUnfairLock<Bool>`; `unreachable:` fails chosen operations (W2790).
- Set `XCUIDevice.shared.appearance = .dark` for a dark audit and restore it in `addTeardownBlock` (W2790).
- Edit a fixture for one test through `DecisionFixtures` and `FixtureAPI.fixture(named:)`, decoding through the client (W2793, W2795).
- Hold an answer with a `DispatchSemaphore` in the `isOffline:` closure (W2793).
- Vary one operation's answers with `answering:` (W2795) or per-call statuses with `status:` (W2797).
- Fail once with a one-shot flag, never by counting requests, when a race test holds a request (W2803).
- Answer a 404 with an `{"error": ...}` body through `answering:` or `answeringPath:`, never a status on a 200 body (W2803).
- Fail every request for a thing that went, by path, not only the first (W2803, W2809).
- Add a debug stub argument for a state the fixtures never reach, as `-StrideStubBoards`, `Target` and `Goal` do (W2803, W2808, W2809).
- Hold a decision on its way through a fold with `-StrideStubHoldDecision`, which releases the request for changes when the device has lain on its side and come back upright, never after a time, so the test waits on what it does. The changes land while the upright turn builds the shell again: with the sheet presented by the review screen, once in four runs it stayed open over the decided review, until the shell presented it; the test keeps the animations on, without which it caught nothing (`FoldUITests`, D492, W2974).
- Reach a state a decision leads to with a stub whose answer changes on that decision, never by changing the shared fixtures, which keep every review in the queue after an approval: `-StrideStubReviewWorkspace last` answers the queue from `StubLastReviewQueue`, one review until `onRequest` sees Approve or Request changes and empty after, built new for each launch so parallel clones never share it. The stub sign-in has no live channel, so the app asks for the queue again only when it comes back to the front, on a pull to refresh or on Next: bring it back with `sendToTheBackAndBack`, since Next or a pull would do what the state must show without them. A second test of the same stub state, such as the one lying down, gets no `stubAudits` entry, since `AuditCoverageTests` wants exactly one per state (`ReviewWorkspaceUITests`, W3035, W3036).
- Prove a sheet the shell holds outside the layout switch by the keyboard: a sheet each layout presented for itself came back after a fold with its model and its typed title, so only `app.keyboards` going showed it had closed and opened again (`testASheetStaysOpenThroughAFold`, and the Request changes draft's test after D492, W2974).
- Store arrays, never lazy views, in a `[String: Any]` fixture: `Array(x.reversed())` (W2809).
- Name the issues several suites ignore on one kind of screen once, in `AccessibilityAudit.swift` (`isKnownOnSheet`, `isKnownOnTaskScreen`, `isKnownOnGoalScreen`, `isKnownOnAgentsTab`, `isKnownOnReviewScreen`, `isKnownOnBoardsTab`, `isKnownOnTabs`, `isOnAttemptRowValueOnIPad`, `isKnownOnCardLists`, `isKnownOnNowTab`, `isKnownOnFormSheet`, `isKnownOnNotifyPrompt`, `isKnownOnAttemptSheet`, `isKnownOnGoalsList`, `isKnownOnFileScreen`, `isKnownOnSpecAndFile`, `isKnownOnTaskSheet`, `isOnSignInPoint`), and call that from each suite; a private copy of the same expression drifts (W2819 review, W3029).
- Give a new screen, sheet or tab its entry in `StrideUITests/AuditCoverage/`, naming its audited test in both appearances and its German largest-text test, and a new stub state the one test that launches with it and audits it, or a `NotAState` reason for a stub argument that opens no state: `AuditCoverageTests` fails the build on a new `AppRoute`, `AppTab`, `AgentsSide`, `ShellSheet`, `NowSheet` or `RootScreen` case with no screen, and fails a screen or stub state with no entry; add a new stub type to `AuditCoverageTests.stubStates` too, since that list is written by hand; `AccessibilityAuditUITests.testEveryAuditedTestExists` checks the named tests exist (W3029).
- Name a text size after `UICTContentSizeCategory` only as UIKit does: `XS`, `S`, `M`, `L`, `XL`, `XXL`, `XXXL`, and `AccessibilityM` to `AccessibilityXXXL`. Any other name, such as `ExtraExtraExtraLarge`, launches at the default text and the test passes without its size; in a test at a size no other test uses, also assert something only that size can pass, as the pinned file bar's test compares the file place's height with the default text's (W2819 skill review) `lesson:unknown-text-size`
- Put a wait every caller of a shared step needs inside the step: `openNewTask` waits until the sheet's Cancel can be hit, where two suites each had their own copy of that wait (W2819 review).
- Leave no `XCTContext.runActivity` with an empty body in a test: it only logs and can never fail; assert the value, with the measurement in the message (the pinned file bar's width, W2819 review).
- Prove a label style by pixels: XCUI reports a button's label for `.iconOnly` and `.titleAndIcon` alike, so the stacked file bar's "Previous file" in words is proved by `fileBarStacksWhenNarrow` counting its line's ink against the arrow alone (W2819 review).
- Before a run, measure whether a bar's words fit with CoreText on the Mac (the variable Geist at its weight, the style's size times the system body size over 17): W2819 checked every locale's widest word against the pinned file bar's label room at xxxLarge without a simulator run. Measure at the layout's own threshold too, with everything that shares the label's room (Next file's chevron and gap): at exactly 375 points "Siguiente" fits by under 2 points. Prove a word fits by measuring it in a unit test with the app's own `StrideTextStyle.measurer(at:weight:)` against the room (`DiffBarLayoutTests.wordsFitAtTheNarrowestSideBySide`), never by the drawing's height: a word broken a letter short leaves its last letter on the next line with the next word, and the bar is as tall (W2819 skill review).
- Add a new lazy card list to `lazyLists` in `AccessibilityAudit.swift` and reuse `card-identifier` and `card-age` (W2795).
- Prove a state was not delivered by counting deliveries (`LiveChannel.deliveries(of:)`), never by waiting (W2797).
- Set a UI test's zone with `launchSignedIn(environment: ["TZ": ...])` and its region with `-AppleLocale` (W2811).
- Close a `confirmationDialog` with `app.cancelDialog()` (W2814): hung on a control it is a popover with no Cancel, on an iPad and on an iOS 27 phone too, and the helper waits until Cancel or a button in the popover can be hit, then taps Cancel or the middle of the wider gap above or below the popover's frame. Never tap a `PopoverDismissRegion` element or a fixed point: over an iPad's form sheet three elements carry that identifier, the first three screens wide and tall, so its middle is the window's middle, which the popover covered, and its corner is off the screen; a tap in a phone's status-bar corner closes nothing (W2819).
- Make an offline stub fail the reads with `FixtureAPI(unreachable:)` as well as pass `Connectivity.offline` (W2814).
- With a stand-in server, answer `replacing[id] ?? server.answer(id)`; give `PlanRequired` its `error`, `feature` and `message` (W2814).
- Have a delegate-callback double hand over in a `Task` it keeps, and await that task (W2811).
- Prove a request waits by counting set-outs in `onRequest` across a hundred `Task.yield()`s (W2811).
- Read a widget's strings by opening its `.lproj` as a `Bundle` (W2815).
- Name each element's owner in full in a parameterized `arguments:` array (W2815).
- Label closure arguments when a call has two defaulted closure parameters (W2815).
- Prove the order of side effects in two objects with one shared `OSAllocatedUnfairLock<[String]>` log (W2815).

**Side effects**
- Expect `AuthStoreKeychainTests` to sign the simulator's app out.
- Terminate Safari in a teardown block in any test that opens it; if the panel still shows Safari, close it and relaunch the app (W2801, W2814).
- Break a test that reads back state the simulator keeps (notification categories) before trusting it (W2812).

**Break-it checks**
- Run breaks in a scratch copy of `mobile/` with its own build and simulator; restore Elixir breaks byte for byte.
- Clean the scratch copy's build after a break that renames a locale.
- Write the list before the review, one break per test, in one script: fresh copy per break, baseline first, restored run last (W2789).
- Print the `: error:` lines when the baseline fails; give a `[CGFloat]` sum a typed `let` (W2789).
- Give a test over an `AsyncStream` a time limit trait.
- Stop when the baseline does not pass (W2809).
- Give `-only-testing:` Swift Testing names with `()`; a 0-test run is a broken filter; grep XCTest for `Test Case .* failed` (W2799).
- Script each break with file, exact text, replacement and `@Test` name, checked to occur once; record every failed test (W2797).
- Read a failed name as the whole quoted string after `Test "` (W2792); count "Time limit was exceeded" as caught (W2791).
- Prefer breaks that fail fast over ones that wait for a time limit (W2792).
- A break that fails the build proves nothing; break a value inside a catalog instead (W2815).
- Draw a part alone in both appearances to catch one part in the wrong ink (W2815).
- Give a routing test a fixture where only the named condition differs (W2809).
- Hold only the first request in a race test, and print a time-limit line (W2811).
- Give every logic-heavy added or changed unit test its own break-it record, review fixes included; say when a break also fails a sibling (W2801, W3012).
- Write each record's failed tests out in full, every name with its `file:line`, never "(+N more)": D496's task review could not find the breaks that caught two changed tests, which were hidden in the cut-off part of two records (D496).
- Write a race test per guard where only it fails; list each guard's races for `load` and `loadMore` (W2803, W2810).
- Give a changed assertion a state that can fail it before its break-it (W2810).
- Break a guard reached only through more than one page with a fixture whose first page says more wait: the `keep(only:goals:)` and `allPicksShown` goal checks after a refused promote passed every break until a test paged the reload to a last page that still lacked the goal, since a one-page reload drops a gone goal in `showColumn` first (`archivedGoalDroppedAfterPaging`, W3034).
- When a task requires a UI test that fails without its fix, break it with the animations off and on (`TEST_RUNNER_STRIDE_AUDITS=1` keeps them), the one UI break-it the skip rule allows; a guard that fails only with them on launches with `launchSignedIn(keepingAnimations: true)`: D492's fold test passed 8 of 8 broken with them off, as every plain `mix ios.test` run has them, and failed 8 of 8 with them on (D492).
- A fixture can pass for a reason other than the one its test names: the gate's here-document fixture hid its claim line in a quoted string, so the test passed with `strip_heredocs` removed until a bare line was added (W2971).
- Assert what the model hands the view, never a call the test makes itself (W2810).
- When a guard's break passes its test because the code below it already gives the same answer, remove the guard rather than write a test for a shortcut: `Hyphenation`'s locale check was redundant, since Core Foundation finds no break point in Japanese (W2972).
- Before removing a guard whose break passed, tell a redundant guard from one a retry repairs: D496's filter that keeps a board a 404 took away out of a saved list passed its test broken, because the saved list chose that board again and a second 404 took it away; the test now counts the board's asks (one). A guard the code above already enforces goes: the prune of gone boards at a saved list only touched lists `request > shownListRequest` refuses. Also check a test's setup can reach the guard at all: a list beside the 404 pruned the entry before the sign-out the test was about, so it asks for the column alone (D496).
- Prove a row is its control by the element's frame: with `SettingsSwitchRow`'s `.accessibilityRepresentation` removed, the drawn switch kept the row's identifier and label and the test still passed, until it asserted the switch spans the row (W2972).
- Count asks in `answeringPath:` knowing it runs after `hold:` and the offline check (W2810).
- Use an eager `VStack` for a list in a tab's scroll view; only the Now, Review and Boards card lists stay lazy (W2810).

**Flaky UI tests**
- Prove an audit misjudgement from the xcresult's screenshots before filtering it (W2810).
- Filter an audit by element identifier and one audit type, with evidence in a comment; never ignore an issue with no element, apart from the screen behind an iPad's form sheet (`isBehindFormSheet`), behind a system dialog while it shows (`isBehindSystemDialog`, W2819) and a lazy list's card cut off at an iPad's top edge at the largest text (`isLazyRowPastTopEdgeOnIPad`, W2804).
- Audit only a settled screen.
- Find a flake by repeating one test (`-test-iterations 10 -run-tests-until-failure`); never call it fixed because a retry passed.
- When a probe will not reproduce a flake, stall the suspect step with a short sleep in a scratch copy (W2812).
- Wait on conditions (`waitForExistence`, predicate expectations), never on time (`GoalsUITests.waitForRows`).
- Expect a plain `mix ios.test` run to launch the app with its animations off (`-StrideStubNoAnimations`: UIKit's off and a root transaction with none) and its audits off, except a test that launches with `launchSignedIn(keepingAnimations: true)` (D492); `--audits` turns both back on. A test that needs a change to finish waits on a condition, never on the animation; try the window's `layer.speed` only if a test still fails on a system animation (W3012).
- After opening a sheet, wait until its button `isHittable` before a key or a tap: an iPad form sheet's title shows while it still slides in, and a Cancel tapped then was lost in the whole suite though the test passed alone (`testASheetOverTheAppTurnsTheKeysOff`, W2818).
- On the iPad, run only the changed UI suites whose screens differ on an iPad, with no `timeout` and let the run finish, however long: a long run is not a failure, and the runs W2818, W2970 and W2969 killed at 900 seconds left an unreadable xcresult and had to be run again (user, 2026-12-02). Leave the unit suites to the iPhone, where they already passed.
- On the iPad, run SettingsUITests alone or only its changed tests: with NotifyUITests beside it the run passed 900 seconds twice and printed nothing, since `mix ios.test` writes its log only at the end (W2970).
- Change an iPad's size class in a UI test with `-StrideStubNarrowLyingDown` and a turn (W2816).
- Turn the device with `layOnItsSide()` or, in a test that turns it itself or needs it upright from some point on, call `standUpright()` there (`StubSignIn.swift`): both turn back to `.portrait` in their teardown, never to the orientation read before the turn, and no test keeps its own copy: a clone of the iPad stayed on its side after `DiffUITests`, whose tests call the helper once or twice, and `TargetUITests` then failed seven audits lying down. When a whole suite fails its audits after a suite that turns the device, look at the app screenshot's shape first (W2819).

## References

- [references/simulators.md](references/simulators.md): read before looking at the app or chasing clipping.
- [references/gestures.md](references/gestures.md): read when adding a gesture or a UI test that drags or finds rows.
- [references/drawing-snapshots.md](references/drawing-snapshots.md): read when writing or debugging a `Drawing` test.
- [references/fixtures-and-stubs.md](references/fixtures-and-stubs.md): read when a test needs `FixtureAPI`, a stub argument or a double.
- [references/test-side-effects.md](references/test-side-effects.md): read when a simulator is left in an odd state.
- [references/break-it-checks.md](references/break-it-checks.md): read before writing the break-it list.
- [references/flaky-ui-tests.md](references/flaky-ui-tests.md): read when a UI test or audit fails once.

## Keep this skill current

- Add a lesson as one checklist line here, with its task id (and `lesson:<id>` when `mix ios.lessons` enforces it), and its story in the matching reference file, in the same task.
- Correct or delete a line that turned out wrong.
- After editing a skill, load it again with the Skill tool: the project skill gate (`docs/claude-skill-gate.md`) counts only loads made after a skill's SKILL.md last changed.
