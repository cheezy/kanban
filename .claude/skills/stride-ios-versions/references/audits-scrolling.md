# Stride iOS versions: scrolled audits

Auditing long and scrolled screens: where to stop, how to drag, and the -56 timeouts.

## Versions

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
  W3034 hit it again on the Boards tab: on the iPad (A16, iOS 27.2) the German
  largest-text Backlog, scrolled to its end so the inline promote bar could
  be hit, timed out (-56) on both tries in two runs once the stub board grew
  goal cards. After checking the bar by its label and frames, a slow, held
  drag brought the last card to 20 points above the bottom of
  `auditedPart(of:)`, with the bar just below the window, and the audit
  passed there.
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
  alone takes about 330 on the iPhone 18 Pro. On the iOS 27.2 iPad it
  takes about 545, and ShellUITests' each-tab test alone about 270, so
  the two suites in one run reached the limit with three Shell tests
  still to go: run them on an iPad in separate runs (W2972).
- `performAccessibilityAudit` reaches every element of a scrolled screen by
  itself, scrolling as it goes, and leaves the screen near the top, so an audit
  after each scroll step undoes the step. At the largest text, repeating the
  full audit also ran out of time ("Audit failed to complete in time", code
  -56, even after a retry). Audit once at the top, scroll to the end, then
  audit again with `auditAccessibility(skipping: .dynamicType, ...)`.
  `app.swipeUp()` moves a largest-text screen only a few lines; drag from 75%
  to 10% of the height with `press(forDuration:thenDragTo:)` (W2796).

- **A list the app scrolled itself, audited at its top (W3034).** The Boards
  promote notice scrolls the column back to its top (`scrollTo`) when a
  promote answers. With the navigation bar hidden at that point, the column
  chips sat under the status bar, where no audit excuse applies, and
  `auditedPart` reached up under the status bar too; the dark audit on the
  iPhone 18 Pro failed a chip's contrast there. Bring the list back to its
  top with `app.scroll(toTopOf:showing:)` (`StubSignIn.swift`) before the
  audit: it drags the list down in short slow steps until its topmost element
  stops moving, each step too short to pull to refresh.
