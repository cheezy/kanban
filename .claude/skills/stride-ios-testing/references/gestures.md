# Stride iOS testing: Gestures

Gesture recognizers inside scroll views, and how UI tests drag, find menu rows, reach iPad columns and wait for values.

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
  needs the same: since W2974 the drag is `app.scrollSidebar(toward:)` in
  `StubSignIn.swift`, which `tabControl` and `sidebarSettingsRow` both call,
  and which drags first toward where the row must be.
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
- `isHittable` is true for an element under a bar pinned over the list. On
  the iPhone Duo's short outer display Promote scrolled to W2716 with
  `scroll(untilHittable:)`, which stopped at once because W2716 counted as
  hittable, and tapped it: the run's hierarchy put W2716's check at y 559,
  inside `board-promote-bar` (y 528.7 to 678), so the tap went to the bar
  and nothing was picked (W2972). A first guess, that the list still slid
  after a quick drag, made the helper's drags slow and held; that changed
  nothing, and the run after it showed the check under the bar, so the
  slow drag was taken out. Pass the bar as `clearOf:`, which drags on until
  the element ends above it, and assert each card `isSelected` after its
  tap, so a missed pick names the card.
- After Back on a phone, wait for the pushed screen to go
  (`task-name` `waitForNonExistence`) before tapping the screen below: the
  goal's identifier exists while Back still slides, and on the iPhone Duo a
  tap on the next goal task then opened nothing (`GoalUITests.closeTask`,
  W2972).
- Eight slow drags of 30% of the screen each did not bring German Settings'
  "Überprüfung erfasst" row into view at the largest text on the iPhone 18
  Pro: the row starts about 3,535 points down the sheet, each drag moved it
  252 points, and the loop ended with the row at y 1,517, so the tap at its
  foot hit nothing and the test failed on "did not turn". A per-drag frame
  log in a scratch copy showed it (the log first sat in a `defer`, which an
  XCTest failure with `continueAfterFailure` off skips, so write a probe's
  log before the assertion). Drag by `frame.maxY - window.maxY` plus a
  margin, at most 60% of the screen, until the window contains the frame,
  then assert it (`SettingsUITests.testASwitchRowIsTheSwitchAtTheLargestText`,
  W2972). That loop then failed on the iPad: it dragged from 80% down the
  window and measured against the window, but an iPad's Settings sheet is a
  form sheet shorter than the screen, so the drags began on the dimmed screen
  below it and nothing scrolled. Drag from inside the sheet's scroll view
  (`app.scrollViews.containing(.staticText, identifier: "sheet-title")`) and
  measure against its frame (W2972). That then failed on the iPhone 18 Pro
  ("switch did not turn"): a phone's sheet scroll view reaches below the
  window, so its frame held the row while the row's foot was off the screen
  and the tap hit nothing. Measure against the scroll view's frame
  intersected with the window's (`shown`), which is right on both (W2972).

## A point on the screen while an iPad lies on its side (W2817)

`DiffUITests.testAFastFlickOnTheCodeScrolls` opens the file screen on an iPad
lying down. Its check that the flick starts on the code compared
`start.screenPoint` with the code's frame and failed, though the run's video
showed the code under the start point. `screenPoint` stays in the upright
screen's coordinates; element frames are in the window's, which lies on its
side. The test now builds the point from the window's frame
(`window.minX + window.width * 0.5`, `window.minY + window.height * 0.75`),
which matches the normalized coordinate the flick uses.

## A drag of a few points never scrolls (W2817)

`DiffUITests.testAFastFlickOnTheCodeScrolls` brought the code up to the
window's middle on an iPad lying down with drags as long as what was left of
the code below the middle. On the iPhone 18 Pro the code stopped 10 points
short and every later 10-point drag moved nothing, since a drag that short
never passes the scroll view's touch slop. Each drag is now what is left plus
44 points, still capped at 60% of the scroll view, and the test asserts the
code reached the middle.


## Hardware-keyboard shortcuts (W2818)

`KeyboardShortcutUITests` presses keys with
`app.typeKey("r", modifierFlags: [])`. The stub answers every review with the
same body, so after J the review's title and files are unchanged. The test
waits for the next queue row's `isSelected` instead, which only the iPad shows
beside the review. It also types "j" and "r" into the Request changes note and
checks that the note holds "jr" and the sheet stays open.

## A helper's name clashed in Objective-C (W2818)

`StubSignIn.swift` already had `waitFor(_:label:timeout:)` taking a `String`.
A second one taking a `(String) -> Bool` closure compiles as Swift overloads,
but an `XCTestCase` extension method is exposed to Objective-C, where both are
`waitFor:label:timeout:`, and the build failed with "conflicts with previous
declaration with the same Objective-C selector". The changed-suite run spent
its build on it. The closure version is `waitFor(_:labelPasses:timeout:)`.

## A page proved by the wrong label (W2818 review)

Both F tests first waited for `diff-path` to read something else after F.
The stub answers every file of a review with the one `getMyReviewFile`
fixture, `-StrideStubReviewWorkspace large` included, so the path never
changes: the check passed only while the header was gone between files, and
would have passed with F doing nothing at all. The stride-ios-reviewer
caught it. Both tests now wait for `diff-position` to move ("1 of 3" to
"2 of 3" on the file screen, any other place in the workspace), as
`DiffUITests` and `FoldUITests` already did.

## Scrolling back up, and in a sheet's margin (W2969)

W2969's Request changes tests scrolled the sheet down to a chip, then back up
to Send, with eight fixed drags each way. The stride-ios-reviewer asked for
drags sized to the distance, as `scroll(_:intoAuditedPartOf:)` makes them.
That helper only scrolled down, so it now also drags an element that exists
and lies above the part back down, from 20% down the part, by what is left of
it above the part plus 60 points. Its new `across:` parameter starts the
drags at a fraction of the part's width: the sheet's text field covers its
middle and scrolls on its own, so the sheet's tests pass `across: 0.03`. An
element not made yet still counts as below, as before.

The next run failed `testFitsTheLargestTextInGerman` at the largest German
text: "changes-footnote was not scrolled into the sheet". The xcresult's
synthesized events, decoded with `plistlib` (the attachments are keyed
archives, `coordinate.y` per pointer event), showed every later drag moving
93 points: the footnote stayed 33 points below the part, so the sheet was at
its end. The part stopped above the tab bar's band, but on a phone the sheet
hides the tab bar, which still `exists`, and the sheet's filter excuses no
band, so its last 33 points could never enter the part. `auditedPart` now
takes `excusing:`: `.none` for such a sheet, `.navigationAndTab` on the
review screen, whose filter excuses text under the navigation bar, so the
plan test's title is asserted below that bar (round 5's finding).

## Enough drags for a very long screen (W3013)

W3013 moved `LargeChangeUITests`' German largest-text test from sixteen
plain drags, which flicked on past the finger, to `scroll(_:intoAuditedPartOf:)`.
Its drags are slow and held, so each moves at most 60% of the part, and its
twelve default attempts reached about 5,000 points on the iPhone 18 Pro. The
14-file review in German at the largest size is longer, so the web button at
its end was still below the part and the assert failed after 73 seconds.
The call now passes `attempts: 30`; the loop stops as soon as the element is
in, so a shorter screen pays nothing.

The same change first sent the large-change notice at the top of that review
through the helper too, and the second run failed "the notice was not
scrolled into the audited part". Its activity trail showed the drags swinging
291 points down, then 291 up, until the attempts ran out: with the large
German title expanded the part was about 171 points shorter than the notice,
so no scroll could put the notice wholly in it, and the first run had passed
only because the title happened to be collapsed. An element taller than the
part can never pass `part.contains(element.frame)`; when the helper's drags
alternate in direction, compare the element's height with the part before
adding attempts. The notice went back to main's `isHittable` check; the audit
at the top judges the whole notice anyway, scrolling to what is off screen.
