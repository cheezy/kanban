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
