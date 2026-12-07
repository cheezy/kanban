# Stride iOS testing: fixtures, stubs and test doubles

How `FixtureAPI`, the fixtures, the debug stub launch arguments and the test doubles are used, plus Swift Testing traps (this text was part of the Snapshot tests section).

## Snapshot tests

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
- `-StrideStubTarget open|viewer|notFound|noGoals|slipOnly` opens the Target
  screen on Agents through `launchRoute`; `notFound` answers every
  `getMyTarget` 404 by path, and the other states edit the fixture through
  `FixtureAPI.targetForViewer` (`owner` false, `can_open` true),
  `targetWithNoGoals` and `targetSlippedOnly` (W2808, W2976).
- `-StrideStubTargets closed` answers the Targets list with its second target
  closed to the person (`FixtureAPI.targetsWithOneClosed`, `can_open` false),
  so a UI test taps a row that does not open; the fixture's list has none
  (`AgentsUITests.testATargetThatDoesNotOpenStaysOnTargets`, W2976).
  `-StrideStubTargets archived` answers it with that target archived
  (`FixtureAPI.targetsWithOneArchived`), so its row shows the Archived pill
  (`AgentsUITests.testAnArchivedTargetsRowReadsArchived`, W2968).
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
  with `app.cancelDialog()` (`SettingsUITests`, W2814). A dialog hung on a
  control is a popover with no Cancel on an iOS 27 phone too, so the helper
  taps Cancel where there is one and otherwise the middle of the wider gap
  above or below the popover's frame. Never tap an
  `app.otherElements["PopoverDismissRegion"]` element or a fixed point: over
  an iPad's form sheet three elements carry that identifier, and the first
  match is three screens wide and tall, so its middle is the window's
  middle, which a popover hung on a button in the middle of the sheet
  covers, and its corner is off the screen; a tap in the screen's top
  corner, a phone's status bar, closes nothing (W2819). The helper waits
  first, up to ten seconds, until Cancel or a button in the popover can be
  hit, so no caller taps a question that is still coming up or reads the
  popover's frame too early (W2819 skill review, round 6).
- The text size a UI test launches at is the value after
  `-UIPreferredContentSizeCategoryName`, and UIKit knows only
  `UICTContentSizeCategoryXS`, `S`, `M`, `L` (the default), `XL`, `XXL`,
  `XXXL`, and `UICTContentSizeCategoryAccessibilityM` to `AccessibilityXXXL`.
  W2819's pinned file bar test passed
  `UICTContentSizeCategoryExtraExtraExtraLarge`, the Swift constant's name
  rather than its value: the app launched at the default text, every
  assertion passed, and its runs on the iPhone, the iPad and the iPhone Duo
  proved nothing about xxxLarge until the ninth skill review read the name
  against UIKit's.
  `mix ios.lessons` now refuses an unknown name (`unknown-text-size`), and
  the test asserts the file place draws taller than at the default text.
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

## Launching into the screen under test

- Most UI tests spent a large share of their time tapping their way to the
  screen they test: the Review tab, the queue's row, then Request changes,
  or the avatar (or the iPad sidebar's last row, dragged into reach at the
  largest text) to open Settings. W3013 added two launch arguments so a test
  starts there: `-StrideStubOpenReview review|changes` sets
  `AppRouter.launchRoute` to the queue's first review (task 4812) on the
  Review tab, and with `changes` sets the review model's
  `opensRequestChangesOnLoad`, which opens the sheet on the first load that
  can take changes (a failed or offline load keeps the ask, a review gone
  drops it). `-StrideStubOpenSettings` sets `AppRouter.launchSheet`, which
  `showLaunchRoute()` shows only when no sheet is up, so the notifications
  prompt still wins. `launchIntoReview` and `launchIntoSettings` in
  `StubSignIn.swift` wrap them.
- Measured on the iPhone 18 Pro with the audits off (W3013): ReviewUITests
  435 to 279 seconds, RequestChangesUITests 235 to 189, SettingsUITests 493
  to 407, 25% less in all. The German largest-text tests gained most (81 to
  39 seconds for the review's lapsed plan), since every tap there needs a
  scroll first.
- Each screen keeps one test that gets there by taps, so the real path stays
  covered: `ReviewUITests`' Next test, `RequestChangesUITests`' first test
  and its German lapsed-plan test, `SettingsUITests`' reopen in its save
  test and its largest-text switch test, and `ReviewWorkspaceUITests`' iPad approval.
  `DiffUITests` and `LargeChangeUITests` launch in as well.
  `FoldUITests` and `KeyboardShortcutUITests` keep their taps for reasons
  their doc comments give; `SmokeUITests` taps on purpose.
- The helpers wait for the sheet's button to be hittable, not just its title:
  the title shows while the sheet still slides in, and a tap then is lost.

## Holding a decision through a fold (W2974)

- `FoldUITests.testChangesSentThroughAFoldLandOnce` needs a request for
  changes still sending while the shell changes from the tab bar to the
  sidebar. `-StrideStubHoldDecision` (`Stride/Debug/StubHoldDecision.swift`)
  passes the fixtures a `hold` that keeps `RequestMyReviewChanges` waiting
  until `UIDevice` reports a landscape orientation and then a portrait one.
  The turns release it, not a timer, so the test turns, sees the sheet still
  sending in the sidebar layout, turns back and waits for "Changes
  requested", which lands while the upright turn builds the shell again. In
  the break-it's restored run the toast showed while the Request changes
  sheet stayed open, idle, over the decided review: the review screen
  presented the sheet, so each fold closed it and opened it again, and the
  nil that should have closed it was lost while it opened. For a while the
  stub waited for a face-up turn after, so the changes landed on a settled
  shell; that only hid the race, and the user asked for it fixed in the task
  rather than filed (D492). The shell now presents the sheet through the
  router's `RequestChangesPresenter`, and the stub releases on the upright
  turn again, so the test lands the changes mid-rebuild.
- A real fold of the Duo turns nothing, so the stub would hold forever
  there; it is for the turned iPhone and iPad of the UI tests only, and the
  test skips on the Duo's outer display as the other fold tests do.
- The unit test `ScreenModelsTests.sendingKept` covers the model half: the
  router hands the held model to the rebuilt screen, and the changes land once.

## A queue that empties on its decision (W3035, W3036)

- No UI test could reach "the queue's last review decided": the fixtures
  answer the queue with several reviews, or none under
  `-StrideStubReviewWorkspace empty`, and an approval takes nothing out of
  them. Changing the shared queue would make every test that approves lose
  its reviews, so the state is opt-in through a stub.
- `-StrideStubReviewWorkspace last` builds a `StubLastReviewQueue`
  (`Stride/Debug/`, `#if DEBUG`) for each launch, so the parallel UI test
  clones never share it. It answers `ListMyReviews` through `answering:`,
  after `SettingsFixtureServer`'s answer, with the one review
  (`FixtureAPI.reviewQueueOfOne`) until `onRequest` hears `ApproveMyReview`
  or `RequestMyReviewChanges`, and with `FixtureAPI.emptyReviewQueue` from
  then on. An `OSAllocatedUnfairLock<Bool>` holds the flag.
- The stub sign-in opens no live channel, so nothing tells the queue it
  changed: the app asks again when it comes back to the front
  (`AppRouter.refresh()`), on a pull to refresh of the queue or the
  workspace, and on Next (`openNextReview`). The tests come back to the front,
  since pressing Next or pulling would do what the state must show without
  them. `sendToTheBackAndBack` (`StubSignIn.swift`) presses Home, waits for
  the Home Screen to come to the front, never for the app to leave, and
  activates the app again.
- `ReviewWorkspaceUITests` runs it on an iPad upright
  (`testDecidingTheLastReviewEmptiesTheWorkspace`) and lying down
  (`testDecidingTheLastReviewLyingDownEmptiesTheWorkspace`, W3036): a
  full-screen iPad is regular width either way up, so both show the
  workspace beside the queue, and the detail shows `review-workspace-empty`
  with no review, no Next and no toast without the test tapping Next. The
  lying-down test asserts the window is still wider than tall after the Home
  trip, or a turn back upright would make it a copy of the upright one. Only
  `-StrideStubNarrowLyingDown` gives the compact layout, the phone's, which
  keeps the toast and Next (`testTheCompactReviewKeepsItsToastAndNext`).
- `AuditCoverageTests.stubStateIsCovered` wants exactly one `stubAudits`
  entry per stub state, so the entry names the upright test and the
  lying-down one has none: a second entry for the same state fails the
  build. `StubReviewWorkspace` is `CaseIterable`, so `stubStates` picked up
  `last` with no edit.
- The parse of `last`, and that any other value opens nothing, is
  `ReviewWorkspaceTests.stub(arguments:expected:)`, not `LaunchStubTests`,
  which holds `StubOpenReview`'s; `ReviewWorkspaceTests.lastStub(decision:)`
  covers the queue emptying on either decision and on nothing else.
