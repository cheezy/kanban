---
name: stride-ios-testing
description: Use with stride-ios when running, writing or debugging the Stride iOS app's tests: the approved simulators and their UDIDs, UI test gestures, the Drawing snapshot tests, test side effects on the simulators, and the break-it checks in a scratch copy.
---

# Stride iOS: testing

Part of the `stride-ios` skill, split out by topic. Load `stride-ios` first:
it says how a task goes here and names the other topic skills. Add a lesson
from this topic here, as one or two plain sentences with the task id, in the
same task that teaches it.

## Simulators

- Look at the app with the simulators installed in Xcode, through
  `xcrun simctl`, not the Claude app's simulator tool; the user asked for this
  on 2026-11-28. Set the state with launch arguments (`simctl launch <UDID>
  com.stridelikeaboss.app -StrideStubSignIn allow -StrideStubOpenTask bare`,
  `-AppleLanguages "(de)"`, `-UIPreferredContentSizeCategoryName
  UICTContentSizeCategoryAccessibilityXXXL`) and `simctl ui <UDID> appearance
  dark`, then `simctl io <UDID> screenshot <file>` and read the image. simctl
  cannot tap, so a step that needs a tap is a UI test or a stub argument.
  `-StrideStubSignIn allow` still waits for a tap on Sign in, so a simctl
  look stops there until a stub signs in on launch (W2802).
- Each device the Claude app's simulator tool uses for the first time shows the
  user a consent prompt, which blocks them when they are away. Use only these
  approved devices for screenshots and taps, and reuse them for test runs:
  - iPhone 17, iOS 27.2: `87188572-876A-4E60-8006-88D450B95063` (the user's
    live panel; leave it in English at the normal text size when done)
  - iPad (A16), iOS 27.2: `D3ADE155-857E-4F58-9421-084941FD2180`
  - iPhone 18 Pro, iOS 27.2: `6181ED90-41ED-4B18-B15F-2BDCE941B603`
  - iPhone Duo, iOS 27.2: `36216F0B-E373-43FB-AD2D-7B865897C011`
  - iPhone 17, iOS 26.4 (CI repro): `65FEB951-BC19-4DB3-B21F-694E01C50091`
  - iPad (A16), iOS 26.4: `DAA6D668-0204-4934-BA97-63084A1DD624`
  - iPhone 15, iOS 17.5 (the app's minimum; for test runs, and the simulator tool
    asks the user once before its first screenshot): `BCAC81DE-3D1B-4AF3-AE84-0A4EFE02192B`
  - iPhone 16, iOS 18.6 (the same): `D3A49076-FA01-4039-B8AB-7C67EA1B077C`
- Plain `xcodebuild` needs no consent, so `mix ios.test` runs on any simulator;
  only the simulator tool needs an approved one. Never work around the prompt.
- Boot a simulator with `xcrun simctl bootstatus <UDID> -b` before a run. A run
  that hangs with "Invalid connectionUUID" is a CoreSimulator boot hang, not a
  prompt.
- Keep the test simulators booted between suites (the user asked on
  2026-11-28): booting costs about half a minute per device per run, and
  `simctl bootstatus <UDID> -b` returns at once on a booted one. Run tests on
  one device at a time even with several booted. Leave them booted after a
  task too, and keep `simctl shutdown` out of every script, break-it and
  diagnostic scripts included: W2802's break-it script shut the iPad down
  after `fast.sh` had stopped doing so. Shut one down only when the Mac is
  short of memory.
- A task's verification step may name an iPhone 16; use the approved iPhone 17
  and iPad (A16) instead and say so in the completion notes.
- Test and look at every changed screen on the iPad as well as the iPhone:
  upright and on its side, light and dark, the largest text size, German, and a
  narrow split view where the screen allows. German at the largest size can fit
  an iPad without scrolling, so check scrolling on a phone.
- At the largest text in German, Sign in sits below the fold on an iPhone;
  scroll a little before tapping Anmelden. The first tap after a fresh launch
  can land before the screen takes touches, so check it took (W2802).
- **Prove clipping or overflow in pixels before you fix it.** A screenshot
  the tool scales down hides where an edge really is, and the screen behind a
  sheet can line up with it. On W2811 the Now screen's card title, just under
  an iPad form sheet's edge, looked like the prompt's title spilling past it.
  That cost a `.clipShape` that changed nothing and two rebuilds. Before you
  change a view:
  - Take the screenshot at full size and crop the edge:
    `sips --cropOffset <y> <x> -c <height> <width> in.png --out crop.png`, in
    pixels: points × the device's scale, 2 on the iPads and 3 on the
    iPhones.
  - If the crop still leaves doubt, draw the view's frame for one build with
    `.overlay { Rectangle().stroke(Color.red, lineWidth: 6) } // DEBUG-GEOMETRY`
    and compare it with the edge. Remove it, and check that
    `grep -rn DEBUG-GEOMETRY mobile/ios` finds nothing, before any test run or
    review.
  - If a fix changes nothing on screen, question the diagnosis before you try
    a second fix. Remove the first fix unless the crop shows it is needed.
  - An audit's contrast issue on text near a sheet's edge is not proof of
    overflow either: the audit crops the element's whole frame, dimmed screen
    included, even where the sheet hides it (stride-ios-versions, W2811).
  - Right after a launch the screen stays blank for several seconds. When the
    tool says the screen "was still changing", take the screenshot again
    before you read it.
- To open a screen no other screen links to yet in a UI test, add a debug-only
  stub argument (`-StrideStubOpenTask top|comments|archived|bare|gone`) that sets
  `AppRouter.launchRoute`, which the router pushes once the shell first shows.
  Never push it in `atLaunch`: `follow(.signIn)` clears every path, so a route
  pushed at launch is gone before the user signs in (W2802).

## Gestures

- A SwiftUI `DragGesture` inside a `ScrollView`, even as `.simultaneousGesture`,
  stops a fast vertical flick that starts on it from scrolling on iOS 18 and
  later, while a slow drag still scrolls, so slow manual checks and XCUI's
  `.fast` drag both miss it. Page sideways with a `UIGestureRecognizerRepresentable`
  `UIPanGestureRecognizer` instead, whose delegate's `gestureRecognizerShouldBegin`
  passes only a mostly sideways velocity, as `DiffPagingSwipe` does (W2797).
- Measure a representable pan's swipe from touch-down, never from its
  `translation(in:)`, which starts where the pan begins recognizing. SwiftUI
  makes the recognizer on the first touch after the content changes, so a busy
  main thread then begins the pan late and shrinks the swipe below its
  threshold. `SidewaysPan`'s delegate keeps `touch.location(in: nil)` from
  `gestureRecognizer(_:shouldReceive:)`, and `DiffSwipe.turn(from:to:)` judges
  the movement to the lift (the DiffUITests flake after W2812).
- Never return true from `shouldRecognizeSimultaneouslyWith` for every
  recognizer: iOS 26 and 27's swipe back from anywhere on a pushed screen then
  takes the right swipe too and leaves the screen. A `UISwipeGestureRecognizer`
  representable never paged under XCUI's `swipeLeft()` at all. Break-check each
  delegate method you add: W2797's two extra ones turned out to do nothing.
- To test a flick, drag with `press(forDuration: 0, thenDragTo:, withVelocity:
  XCUIGestureVelocity(5000), thenHoldForDuration: 0)` and check how far a
  header moved: the broken gesture moved it 0 points, the fix about 2,000
  (`DiffUITests.testAFastFlickOnTheCodeScrolls`, W2797).
- SwiftUI makes a representable's recognizer lazily, on the first touch and
  again after the content changes. To see what one does, `NSLog` from it in a
  scratch copy and read `xcrun simctl spawn <UDID> log show --last 2m --style
  compact --predicate 'process == "Stride" AND eventMessage CONTAINS "TAG"'`;
  the xcodebuild log holds the test runner's output, not the app's (W2797).
- A SwiftUI `Menu`'s rows drop the `accessibilityIdentifier` given to their
  buttons, though a `Section` heading shows as static text. Find a row by its
  label, excluding the menu's own button when the two share a name, as
  `BoardsUITests.pickerRow` does; the 0-of-5 count was the only sign (W2803).
  The iPad sidebar's board rows (`sidebar-board`) share the boards' names,
  so `pickerRow` leaves out that identifier too; any new control named after
  a board needs the same exclusion (W2816).
- On an iPad the Agents tab is a list column beside a detail column, so a drag
  down the middle of the screen scrolls the detail. `scroll(untilHittable:)`
  drags down the element's own column, and down the middle only while the
  element does not exist yet (W2816).
- Upright, the Agents tab's columns fold the iPad's sidebar away, so a test
  that goes on to another tab calls `app.revealSidebar()` first, which taps
  the list's sidebar button once it can be hit and waits for a row (W2816).
- On an iPad, Settings opens from the sidebar's last row (`sidebar-settings`),
  not an avatar button. At the largest text in German the rows above it run
  past the screen's end, so the list has not made the row yet and a wait for
  it fails; `SettingsUITests.sidebarSettingsRow` drags up the sidebar's own
  column, slowly, until the row can be hit. W2816 moved Settings into the
  sidebar and left this to CI; the full suite on the iOS 26.4 iPad found it
  (2026-11-30). A test that reaches any sidebar row at the largest text
  needs the same.
- `element.wait(for: \.value, toEqual: "1")` does not compile, because
  `value` is `Any?`; wait for a switch to turn on with an
  `XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"),
  object: toggle)` and `XCTWaiter.wait(for:timeout:)`. A SwiftUI `Toggle` row
  takes a tap on its thumb, so tap it at `dx: 0.95`
  (`PromoteUITests.testMovesTwoTasksToReady`, W2804).
- After a UI test scrolls a `LazyVStack` to its end, the top rows are gone
  from XCUI, so `element(boundBy: 4)` of five cards fails "No matches found
  for Element at index 4". Take the last element the query still holds,
  `element(boundBy: query.count - 1)` (W2804).

## Snapshot tests

- There is no snapshot library and no stored reference image. "Snapshot test"
  here means `Drawing` (`StrideTests/Support/Drawing.swift`): it hosts a view in
  a `UIWindow` at a given appearance, text size and size, draws it to a bitmap,
  and the test asserts on the pixels (`corner`, `darkest`, `lightest`,
  `drawnRows`, `drawnWidth`). Do not add a snapshot package for a task that says
  "snapshot"; extend `Drawing`.
- `drawnRows` and `drawnWidth` compare against the top-left pixel, so they only
  measure a view that does not paint the whole window. `firstDrawnRow` and
  `lastDrawnRow` find a view's top and bottom; before W2797's flip (below)
  `lastDrawnRow` found its top, which is why it once seemed to land near the
  bottom of a 1600-high window for any view.
- A `CGContext` bitmap has its origin at the bottom left, so `Drawing` flips it
  before `drawHierarchy`; until W2797 it did not, and row 0 was the bottom of
  the window. The window keeps its safe area, so a view starts under the
  status bar's inset, which differs between models: give a part that a test
  samples at fixed points `.ignoresSafeArea()`, as `SnapshotTests.reviewPart`
  does. `inkBands` counts none when its point matches the corner, so a point
  that misses the shape fails instead of counting the whole column.
- `inkBands(x:y:)` counts the bands of ink inside a filled shape, such as a
  verdict tile, from a point on its fill: one band when the mark and the name
  sit side by side, two when they stack. Use it to test a layout that must
  stack at the accessibility sizes; the accessibility audit does not report
  a word broken mid-line (W2796).
- A row with no filled shape (a `Toggle`, a `DatePicker`, a check beside
  text) is tested with `rows(where:atLeast:)`, which finds the rows holding a
  colour: the switch's orange track starts above the title's ink side by
  side and below it once stacked (`SnapshotTests.settingsSwitchStacks`,
  W2814). Compare rows only where the control stays shorter than the text
  beside it: a time picker centred beside a name that wraps to two lines
  also starts below the name's first ink, so the first time-row test passed
  with the stacking removed. `columns(where:atLeast:)` tests where the pill
  starts across the row instead, past the middle beside the name and in the
  leading quarter under it (`settingsTimeStacks`). `Drawing` is one pixel to
  a point, and the anti-aliased edge of a large letter's stem is a column of
  light grey as tall as the stem, so set `atLeast` above the stem's height
  at that size: at 20 the "B" of "Beginn" passed for the pill at the largest
  text. When a break passes, dump the drawings to PNG before changing the
  test again. Stack such a control under
  its text at the accessibility sizes with `.labelsHidden()` on the control
  and `.accessibilityHidden(true)` on the visible copy of its label, so
  VoiceOver still reads the label on the control. W2814's audit passed
  Settings in German at the largest text while a switch broke
  "zurückgegeben", the check "Benutzerdefiniert" and a time picker
  "Beginn" mid-word: page through the whole screen in screenshots at that
  size before completing.
- `darkest(in:)` reads one band of rows, such as a button's line, to tell
  enabled ink from disabled; a view's top line starts at `firstDrawnRow`
  (`replyCancelWaitsWhileSending`, W2797).
- `Drawing` takes no locale; wrap the view in
  `.environment(\.locale, Locale(identifier: "de"))`, as the previews do.
- CI runs the drawing suites `SnapshotTests` and `SharedViewSnapshotTests`
  (W2789) on both iPhone and iPad: `ios.yml` skips them in its unit step and
  runs them alone in its Snapshot step, in each device's first job (the
  gate's one job, or the full suite's first shard). A new
  drawing suite under another name
  runs on the iPhone only unless `ios.yml` gets matching skip and only-testing
  lines, so put drawing tests in one of those suites or update the workflow and
  the "Keep the names CI uses" bullet of `mobile/ios/CLAUDE.md`.
- `SmokeUITests` is CI's only UI gate, so keep it to what every Xcode answers
  the same: sign in, open each tab and see an element only its content shows,
  open a review, and no audit. `repository_layout_test.exs` fails when it
  calls an audit. Each new tab gets a row in its `tabs` list.
- A view smaller than the window is centred in it, and a view taller than the
  window is cut off. To draw a component, pad it, give it a width, top-align it
  with `.frame(maxHeight: .infinity, alignment: .top)` and pass a tall
  `height:` (`SharedViewSnapshotTests` uses 2700; `drawHierarchy` draws nothing past about 8192 pixels, 2730 points at 3x);
  `lastDrawnRow` tells whether it reached the bottom. A card's shadow reaches
  5 points past its edge, so allow for it in a `drawnWidth` check. German's
  short time is "0:00", not "00:00": match times loosely.
- The drawing tests cannot see an ellipsis. To look at views, a temporary
  test (deleted before the task commit) can draw them with
  `UIGraphicsImageRenderer` into a PNG in the session scratchpad, which the
  simulator writes to directly; W2789 found a truncated agent name that way. A
  `Text` beside an image in an `HStack` truncates at the largest sizes unless it
  has `.fixedSize(horizontal: false, vertical: true)`.
- To prove text wraps rather than truncating, draw it at two widths and expect
  more drawn rows in the narrow one.
- `FixtureAPI(isOffline:)` takes a `@Sendable` closure read on every request,
  so a test can take the device offline part way through, with an
  `OSAllocatedUnfairLock<Bool>` as the switch; `unreachable:` fails chosen
  operations from the start (W2790).
- A UI test audits dark mode by setting `XCUIDevice.shared.appearance = .dark`
  and putting the old value back in `addTeardownBlock`, since the simulator
  keeps it after the test (W2790).
- The test bundle carries `mobile/shared/strings` and `mobile/shared/tokens`
  but not the fixtures; `FixtureAPI` reads `mobile/shared/fixtures` through
  `#filePath` and exists only in debug builds.
- To edit a fixture for one test, `StrideTests/Support/DecisionFixtures.swift`
  reads it through `FixtureAPI.fixture(named:)` (internal, so `@testable import
  StrideKit`), changes the JSON object and decodes it through the client, so the
  test reads exactly what the app would (W2793).
- To hold an answer while something else lands, block `FixtureAPI(isOffline:)`'s
  closure on a `DispatchSemaphore` and signal it once the other event has shown;
  the closure runs off the main actor, so the test's main-actor waits still run
  (`NowModelTests.liveDuringReloadKept`, W2793).
- `FixtureAPI(answering:)` picks a body at send time from the operation id;
  nil falls through to `replacing:` and then the fixture. Use it when one test
  needs different answers from the same operation, such as a queue before and
  after a review is decided elsewhere (`ReviewQueueModelTests`, W2795).
- `FixtureAPI(status:)` picks a status per call from the operation id and is
  read before `statuses:`, so a test can answer 409 once and the fixture
  after it (`DiffModelTests.filesChanged`, W2797). It runs after `hold:`, so
  a race test that holds one request and fails the next must fail once
  through a one-shot flag, not by counting requests: the held request is
  let through after the count has moved on (`olderListAfterFailure`, W2803).
- To test a screen state the fixtures never reach, add a debug stub argument
  read in `AppRouter.atLaunch`, as `-StrideStubBoards empty|gone` does for the
  empty column and a board whose access goes (`StubBoards`, W2803). At launch
  the shell's refresh and the tab's own `.task` load race, so a stub that fails
  only the first request loses it to the newer answer: fail every request for
  the thing that went, by path, with `FixtureAPI(answeringPath:)`, which returns
  the status and body; a 404 needs the API's `{"error": ...}` body, or the
  client fails to decode it and the app reads a failure, not a 404.
- `-StrideStubTarget open|notOwner|noGoals|slipOnly` opens the Target screen
  on Agents through `launchRoute`; `notOwner` answers every `getMyTarget`
  404 by path, and the other states edit the fixture through
  `FixtureAPI.targetWithNoGoals` and `targetSlippedOnly` (W2808).
- `-StrideStubGoal open|empty|gone|rug` opens the Goal screen on Agents the
  same way: `open` edits the fixture to a task in every column
  (`FixtureAPI.goalWithEveryColumn`), `empty` to none (`goalWithNoTasks`),
  and `gone` and `rug` answer `getMyGoal` 404 by path (W2809).
- To show a thing going while its screen is open (Pull the Rug), a stub
  answers the first request from the fixture and every later one 404 by path,
  counting in an `OSAllocatedUnfairLock`, so a pull to refresh shows the gone
  state (`StubGoal`'s `rug`, W2809). Its `gone` answers every request 404,
  for the reason given above.
- The fixtures hold one file diff, `lib/example/greeting.ex`, and answer it
  for every index, so a diff test reads the position from the target and the
  content from the fixture (W2797).
- When a test edits a fixture as `[String: Any]` and writes it back with
  `JSONSerialization`, store arrays, never a lazy view: `x.reversed()` put in
  an `Any` is a `ReversedCollection`, and the write throws an Objective-C
  "Invalid type in JSON write (__SwiftValue)" that Swift Testing records and
  that takes the test host down. Wrap it, `Array(x.reversed())` (W2809).
- `DecisionFixtures.reviewsData(editingItems:)` edits `listMyReviews`, whose
  `data` is a bare array, as `data(editingItems:)` edits `listMyDecisions`'
  `data.items` (W2795).
- A new lazy list of cards joins `lazyLists` in `AccessibilityAudit.swift`, and
  its rows reuse the `card-identifier` and `card-age` identifiers, so the
  existing audit filters (`isUnderBarsContrast`, `isOnLazyCard`,
  `isOnCardMonoText`) cover it with no new filter (the Review queue, W2795).

- To prove a repeated state was not delivered, count deliveries in the type
  under test (`LiveChannel.deliveries(of:)`) rather than waiting a while and
  checking nothing arrived, which only passes slowly (W2797).

- The stub sign-in counts the notifications prompt as answered unless the
  app starts with `-StrideStubNotify grant|deny|fail`, so no other UI test
  meets the sheet. Its settings hold no zone, so a UI test sets the device's
  with `launchSignedIn(environment: ["TZ": "Asia/Kolkata"])` and the region
  with `-AppleLocale en_GB` (W2811).
- `-StrideStubSettings fail|offline|cached|plan` shows the Settings sheet's
  failed, offline-with-nothing-saved, offline-with-its-settings and plan
  states (`cached` starts offline with the read answered, which shows as a
  cached copy does), and the stub sign-in
  answers the settings from `SettingsFixtureServer`, which keeps each saved
  change, so a UI test can close the sheet and find the change again. On an
  iPad a `confirmationDialog` is a popover with no Cancel button; close it
  with `app.otherElements["PopoverDismissRegion"]` (`SettingsUITests`,
  W2814).
- An offline stub must make the reads fail as well as pass
  `Connectivity.offline` to the router: the fixtures still answer, so the
  screen loads and its nothing-saved state never shows. `offline` fails the
  settings and the person with `FixtureAPI(unreachable:)`
  (`StubSettings.unreachable(arguments:)`, W2814).
- `FixtureAPI(answering:)` wins over `replacing:`, so a test that answers
  from a stand-in server and replaces one body for a 422 or a 403 still gets
  the server's 200 body under that status, which fails to decode and reads
  as a plain failure. Answer `replacing[id] ?? server.answer(id)`, and keep a
  refused save from reaching the stand-in server (`SettingsModelTests.model`,
  W2814). A `PlanRequired` body needs `error`, `feature` and `message`, or it
  fails to decode the same way.
- A test double for an iOS callback that the app gets through its delegate,
  such as the push token, records each step and hands the token over in a
  `Task` it keeps (`RecordingPushAuthorizing.registrations`), so the test
  awaits that task instead of waiting a while (W2811).
- `FixtureAPI` runs `onRequest`, then `hold`, then answers, then `onSend`,
  so `onSend` records requests in the order they land and `onRequest`
  counts those that set out. To prove a request waits for a held one, count
  set-outs in `onRequest`, give the code under test a hundred
  `Task.yield()`s and expect the count unchanged before opening the gate; a
  break that stops waiting sets out within those yields
  (`PushRegistrationTests.unregisterAfterSend`, W2811).

- The widget's faces are drawn by `SharedViewSnapshotTests` at the smallest
  widget's content size (116 square, 289 by 116), inset 40 points from the
  window's corner so a face that spills past its box draws where
  `firstDrawnRow`, `lastDrawnRow` and the drawn columns see it; check each
  state in German at `.xxLarge` and at the largest accessibility size. A
  modifier applied where the test cannot draw it (the widget view's
  `.dynamicTypeSize` cap, beside `widgetURL` and `containerBackground`) goes
  untested: put it in a plain view the test draws (`DecisionsWidgetFace`), so
  removing the cap fails the accessibility-size drawing (W2815).
- `LocalizedStringResource.bundle` is get-only, so a test cannot point a
  resource at the extension's bundle. Open the locale's `.lproj` inside it as
  a `Bundle` and call `localizedString(forKey:value:table:)`
  (`WidgetProviderTests.bundleResources`, W2815).
- A parameterized test's `arguments:` array takes its type from its first
  element, so `[Samples.waiting, .stale]` looks `.stale` up on the first
  element's type, not on the enum holding the sample. Name each element's
  owner in full when the samples live in another type (W2815).
- An unlabelled trailing closure goes to the first closure parameter that can
  take it, not the last: `NowModel(api:) { ... }` matched `now:` rather than
  `reloadWidgets:`, and Xcode 27.2 said only "failed to produce diagnostic
  for expression". Label a closure argument when the call has two closure
  parameters with defaults (W2815).
- To prove the order of two side effects in different objects (the widget
  reload after the cache wipe), have both doubles append to one
  `OSAllocatedUnfairLock<[String]>` log and expect the whole sequence
  (`LoggingCacheWiper`, `SignInModelTests.signInChangesReloadWidget`);
  counting each separately cannot show the order (W2815).

## Test side effects

- A `FixtureAPI` status override (`statuses:` or `status:`) serves the
  operation's replaced body under that status, and a 200 body under a 404
  fails to decode, so the model sees a failure rather than the 404. Answer a
  404 with an error body through `answering:` (`{"error": "Not Found"}`), as
  `BoardsModelTests` and `TaskDetailModelTests` do (W2803).
- `AuthStoreKeychainTests` removes the app's install marker, which signs the
  simulator's app out.
- `UpdateRequiredUITests` taps the App Store link; a simulator has no App Store,
  so Safari opens with "address is invalid". The test waits for Safari and
  terminates it in a teardown block since W2814; before that it stayed open,
  so close it and relaunch the app if the user's panel still shows it.
- `LargeChangeUITests` opens the web review in Safari. It waits for
  `XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")` to run in the
  foreground and terminates it in a teardown block, so no Safari is left over
  the app (W2801).
- The simulator keeps what an earlier launch registered with
  `UNUserNotificationCenter` (its notification categories), so a test that
  reads it back still passes after the registration is removed. W2812's first
  launch test did; the delegate now registers through a closure the test
  swaps for a recorder (`StrideAppDelegate.registerCategories`). Break such a
  test before trusting it.

## Break-it checks

- Run deliberate breaks in a scratch copy of `mobile/` in the session scratchpad,
  with its own `xcodegen` and `xcodebuild test` and its own simulator, so the
  real tree stays readable for reviewers. Restore Elixir breaks byte for byte.
- A scratch copy keeps its derived data, and an incremental build never removes
  a deleted `.lproj`: after a break that renames a locale, `LocalizationTests`
  fails on every later break. Clean that copy's build or ignore that test there.
- Write the break-it list before the review, one break per test, and run them in
  one script (W2789's `bi89.py` pattern: a fresh copy per break, `-only-testing`
  on the changed suites, a baseline run first and a restored run last). In W2789
  it found a test whose sample never reached the clamp it claimed to check, and a
  parameterized test that only round-tripped its own raw values.
- Have the break script print the `: error:` lines when its baseline fails: in
  W2789 an `#expect(widths.reduce(0, +) + 3 * 4 == 312)` on `[CGFloat]` did not
  compile, and the last 4000 characters of the log hid why. Give such a sum a
  typed `let` first.
- A broken `AsyncStream` that never ends makes a run take minutes; use a time
  limit trait on such tests.
- Stop when the baseline does not pass: a test that fails or crashes on the
  real code also fails under its break, so the break reads as caught. W2809's
  baseline exited 65 on a test that crashed the host, and its web-order break
  looked caught until the test was fixed and the break run again.
- To run one Swift Testing test, `-only-testing:` (and `mix ios.test`) needs
  the function name with its parentheses, `StrideTests/ApproveFlowTests/requestBodies()`
  (quoted in bash). Without them xcodebuild runs "0 tests in 1 suite" and
  reports TEST SUCCEEDED, so a break looks missed; treat a 0-test run as a
  broken filter, never as a pass. XCTest names take no parentheses, and their
  failures print as `File.swift:69: error: -[...]` with no column, so grep for
  `Test Case .* failed` too (W2799).
- Script the breaks: one entry per test with the file, the exact text, its
  replacement and the test's name copied from its `@Test("...")`, checked to
  occur once before any build. Record every test that failed, not only a match:
  in W2797 two breaks read as missed because the expected name was a guess,
  while the right tests had failed. Run each break with `-only-testing:` on its
  own suite, so a build costs seconds, and end with a run of every touched suite
  restored (W2797).
- Read a failed test's name from the log as the whole quoted string after
  `Test "`; cutting it at a word such as " with" also cuts "without" and turns a
  caught break into a false miss (W2792). Pick breaks that fail fast, such as
  yielding the wrong event, over ones that make a test wait for its time limit. A test stopped by its time limit logs `recorded an
  issue ... Time limit was exceeded` and may never print a `failed` line before
  the run ends, so a break-it parser must count that line as caught (W2791).
- A break that fails the build proves nothing about the test. A catalog the
  code reaches through generated symbols (`.widgetWaitingTitle`,
  `Color(.ink)`, `Image(.strideLogoTile)`) cannot leave a target without a
  compile error, so break a value inside it instead, such as one locale's
  text, and keep the build's guard for the rest (W2815).
- A drawing check on a whole face misses one part in the wrong ink: with the
  widget's count black in dark mode, its light title still passed "lightest
  above 200". Draw the part alone in both appearances, as `widgetAppearance`
  draws `DecisionsWidgetCount` (W2815).
- A routing test needs a fixture where only the condition it names differs:
  W2809's "needs_review false opens the read-only task" used a task that was
  also not reviewable, so dropping the `needsReview` check survived until the
  test marked the task reviewable.
- A race test that holds every request deadlocks under a break that sends
  twice: the second send waits on the same gate the test opens only after
  it, so the run ends at the time limit, and a break-it filter that drops
  "recorded an issue" lines shows no failed test at all. Hold only the first
  request (a one-shot flag), so a second send fails fast, and have the
  script print a time-limit line of its own (W2811's `sameTokenInFlight`).
- Every test a task adds or changes needs its own break-it record, including a
  test changed by a review fix and a new pair in `SharedViewAccessibilityTests`;
  W2801's round-2 review sent back seven tests that had none. A status ink is
  tighter on its soft fill than on `surface` in both themes, so a token break
  that fails a new ink-on-surface pair also fails the ink-on-soft pair: say so
  in the record rather than claim the new pair alone caught it (W2801).
- A model with several guards on one answer (a session, a request counter,
  the board and column shown) needs a race test per guard, each one where the
  others still pass: W2803's older-answer test raced two columns, so the
  column guard caught it and removing the request counter survived; so did
  removing forget's session bump, since forget also moves the counters and
  only an in-flight Show more depends on the session. A same-column race and
  a Show more held across a sign-out now cover them.
- Fewer guards need fewer race tests. W2810's `GoalsModel` has no session
  counter: `forget()` takes a fresh request number and marks every filter as
  showing it, so that one guard drops an answer or a Show more page from
  before a sign-out, and each guard left has a race test where only it fails.
  The review still found no test holding a Show more across a sign-out
  (`pageAfterSignOutDropped`, added in W2810): list each guard's races
  (reload, other filter, sign-out) for `load` and `loadMore` both.
- A changed assertion needs a break-it like a new one. When no plausible
  break can fail it, because the state it checks is already the default (an
  empty roster on a fresh model), give the test a state that can fail it
  first: W2810's `AgentsModelTests.empty()` now loads a full roster before the
  empty one, so keeping stale goals fails it.
- A test that calls the code it claims to test (`router.push(row.route)`,
  then checks `router.paths`) only restates itself. Assert what the model
  hands the view (`row.route`) and leave the tap to a UI test (W2810).
- `FixtureAPI(answeringPath:)` runs after `hold:` and the offline check, so a
  test that records the asks there counts only the answered ones, keyed by the
  path's query items (`GoalsModelTests.key(of:)`, W2810).
- A screen's list inside the tab's scroll view, such as the Goals list, is an
  eager `VStack`, as the other status lists are: in a `LazyVStack` the audit's
  larger text pushed the third row off the screen, the list let go of it, and
  the audit failed its mono identifier and fraction as "Dynamic Type font
  sizes are partially unsupported" (W2810). Only the Now, Review and Boards
  card lists stay lazy, with the `isOnLazyCard` filter.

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
  Never ignore an issue that has no element, apart from the documented form
  sheet one.
- **Audit only a settled screen.** The audit reads only what is on screen
  when it is called, so call it after the screen's last change, as the
  relaunch-per-appearance rule does. A lazy list is not settled under the
  audit: its larger text lets go of rows (see the W2810 note above).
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
  fix measures from touch-down (Gestures below); the same stall then passed.
  When a probe will not reproduce a flake, add a short sleep at the step you
  suspect in a scratch copy rather than iterating longer.
- **Wait on conditions, never on time.** Wait for an element, a value or a
  count with `waitForExistence` or an `XCTNSPredicateExpectation`, and wait
  for an element to go away the same way (`exists == false`); never assert
  right after a tap that starts an animation. `GoalsUITests.waitForRows` is
  the pattern.
- **Animations (not adopted).** Some teams turn UIKit animations off with a
  launch argument (`UIView.setAnimationsEnabled(false)`), which may not reach
  SwiftUI; others speed them up with the window's `layer.speed`, warning
  that turning them off changes callback timing and hides bugs
  (jessesquires.com, 2021). Neither is tried here; try `layer.speed` behind a
  debug launch argument only if a test keeps failing on an animation.
- XCUI cannot open Slide Over or resize a Stage Manager window, so a UI
  test cannot change an iPad's size class by itself. Start the app with
  `-StrideStubNarrowLyingDown`, which makes the width compact while the
  window is wider than tall, and turn the iPad to move between the sidebar
  and the tab bar (`StatusColumnsUITests.testATaskSheetSurvivesTheTabBar`,
  W2816). A unit test over `AppRouter` cannot show what SwiftUI writes back
  to a binding when the view that presents a sheet goes away.
