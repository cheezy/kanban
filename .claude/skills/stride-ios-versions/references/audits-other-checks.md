# Stride iOS versions: Dynamic Type, clipping, hit areas and labels

The audit's checks other than contrast: Dynamic Type, clipped text, hit areas and human-readable labels.

## Versions

- The audit's Dynamic Type check flags text inside a `LazyVGrid` or a
  `ViewThatFits` as partly unsupported, because both drop or swap a view as the
  text grows. Use an eager `Grid` or `VStack`, or an `AnyLayout` chosen by
  `dynamicTypeSize.isAccessibilitySize` (W2796).
- The Dynamic Type pass reports "Text clipped" with the element's frame at the
  normal size, although its larger text pushed the rest of the section under a
  bottom bar. Check the containing section's frame against the bar, as
  `isUnderReviewBottomBar` does; padding the text changes nothing (W2796).
- A label that is a bare path ("mobile/ios/Stride/Assets.xcassets/Logo.png")
  fails "Label not human-readable". Build a reading in the view model, such as
  "Logo.png in mobile/ios/Stride/Assets.xcassets, 3 lines added", and give the
  row that label (W2796).
- The hit-area check holds every element on a screen with screen-wide
  `.accessibilityAction(named:)` actions (or under a gesture) to 44 points, so
  short plain texts fail: the diff header's "+3 −1" (35 by 16), "Elixir" and
  even the 163-wide path. `.isStaticText` and moving the swipe onto the code
  block did not help, and padding each text to a 44 by 20 frame only moved the
  failure to the next text. `.accessibilityRespondsToUserInteraction(false)` on
  each text that is not a control fixed them all (`DiffHeader`, `DiffNoteRow`,
  W2797).
- A navigation title that is a file name ("greeting.ex") fails "Label not
  human-readable" at the largest text. A title takes no accessibility label,
  and a principal toolbar `Text` would clip at the accessibility sizes, so
  `isFileNameTitle` ignores that one issue only on a navigation bar title that
  `diff-path`'s reading ("greeting.ex in lib/example") names (W2797).
- The audit's Dynamic Type check reports as "partially unsupported": text in a
  style that follows `caption2`, which stops shrinking at 11 points (the
  `label` style now follows `caption`); and every element of a `LazyVStack`
  row that its larger text pushes off the screen, because the lazy stack lets
  go of the row. Prove the second by swapping in a `VStack` in a scratch copy.
  "Hit area is too small" fires on any small element with its own label that is
  not text; the `.isStaticText` trait fixes a dot or pill that is not a
  control (W2793).
- Text inside a navigation-bar toolbar item does not grow with Dynamic Type, so
  the audit reports "Dynamic Type font sizes are partially unsupported" for it
  (the avatar's initials, W2790). Put such controls in the screen, as the
  design's corner row does, and hide the bar on the tab's first screen.
- A hidden label drawn apart from its control leaves text with no element.
  At the accessibility sizes `SettingsSwitchRow` and `SettingsTimeRow` drew
  their text above a `.labelsHidden()` control and hid the text from
  VoiceOver. On the iPhone Duo's outer display the stepped audit of German
  Settings reported "potentially inaccessible text" with no element; the
  iPhone 18 Pro's stops never hit it (W2972). How it was found and fixed:
  - The xcresult's failure screenshot has no highlight for an issue with no
    element, and Vision OCR of it found nothing outside an element, so
    neither names the text.
  - Placing one element at chosen heights and auditing `.elementDetection`
    at each showed the failure follows the scroll position, not the edges:
    it failed with the whole start row on the screen.
  - Hiding one view at a time with `.opacity(0)` behind a launch
    environment variable, at a failing stop, found the row: the audit passed
    with the time row hidden, and failed with the switch or the link hidden.
  - A sweep through the whole sheet in 70-point steps, auditing
    `.elementDetection` at each stop, compared the fixes: hidden labels
    failed at 34 stops of 117; the switch row as an
    `.accessibilityRepresentation { Toggle(isOn:) { label } }` with the
    identifier after it passed every switch stop; the picker's
    representation failed at 3 (first its own label laid out in a 51-point
    column, which the contrast audit then judged as a text of its own, then
    with that label hidden the drawn name lay outside the representation's
    frame); the picker's drawn name left visible to VoiceOver failed at none.
  So the switch row is the switch to VoiceOver and XCUI, its drawn text
  inside it, and the time row shows its name as a text VoiceOver reads
  before the picker, which keeps the same name as its label. No test taps
  that switch at the largest size, where a tap on the row's middle would land
  on the text.
- The Now filter's "Prüfungen" was failed as clipped on the iOS 27.2 iPhone
  Duo's outer display too, though the run's screenshot shows "Prüfungen 1"
  whole on its line of the stacked bar. Its filter, which applied before
  iOS 26 only, now applies on every iOS (`isNowFilterLabelClipped`), as the
  Boards and Goals labels in the same medium-weight Geist already did
  (W2972).

## Labels drawn above a control, W2974

- The Settings time row at the largest text drew "Starts" above a picker that
  also took "Starts" as its label, so XCUI found a text and a date picker both
  named "Starts" and VoiceOver read the name twice. At the normal size the
  system's picker draws its label beside it as a separate text and gives the
  picker itself an empty label. Giving the stacked picker an `EmptyView`
  label does the same, and `SettingsUITests.testATimeRowReadsItsNameOnce`
  counts one "Starts" at both sizes. `.accessibilityElement(children:
  .combine)` read "Starts, Starts" as an element of type other, and a
  labelled pair still showed two elements.
- Capture's "Titel" and "Ein Satz dazu" were hidden from VoiceOver, and the
  German largest-text audit on the iPhone Duo once failed with "potentially
  inaccessible text" and no element, then passed unchanged in a probe. That
  is the hidden-label lesson above, so the labels are left visible to
  VoiceOver rather than hidden. They are also paired with their fields
  (`.accessibilityLabeledPair`), but the pair names nothing on iOS: with
  the field's own label removed, XCUI showed the field with no name, and
  VoiceOver would read only what was typed once the placeholder goes. So
  each field keeps its own label, and the name is read on the label and on
  the field, the lesser cost (W2974 review).

## A system dialog, a placeholder and an upper-case label, W2819

- The sign-out question is a `confirmationDialog`, which the system draws.
  At the largest German text the audit failed its title, "Von diesem Gerät
  abmelden?", with "Dynamic Type font sizes are partially unsupported: User
  will not be able to change the font size of this UILabel". No app code
  draws that label, so `AccessibilityAuditUITests` audits the open dialog
  with `skipping: .dynamicType` and still checks its contrast, labels and
  hit areas, that its answer can be tapped and that it stays in the window.
- The time zone list's search field had the placeholder "Search time zones".
  At the default size in English the audit failed it as "Text of this
  SwiftUI.UIKitTextField may be clipped at larger Dynamic Type sizes": a
  placeholder stays on one line and is cut with an ellipsis once it is wider
  than the field. No suite had audited the zone list before. The field now
  shows the one word "Search" (`settings_time_zone_search_prompt`, the web's
  own msgid and translations) and keeps "Search time zones" as its
  `.accessibilityLabel`, so VoiceOver reads the full name. New task's title
  field passes with its one-word placeholder "Title" the same way.
- The reply sheet's drawn label uses the `label` text style, which draws in
  capitals (`textCase(.uppercase)`), and XCUI reports the drawn text: the
  static text's label was "IHRE ANTWORT", so `staticTexts["Ihre Antwort"]`
  did not exist and the test read as if the label were hidden from
  VoiceOver. Match such a text with `label ==[c] %@`.
- The sign-out question's glass shows the Settings sheet behind it blurred.
  In dark, in English at the default size, on the iPhone 18 Pro, the audit
  reported "Potentially inaccessible text: This element appears to display
  text that should be represented using the accessibility API", with no
  element; in German at the largest text, in light, the same audit passed.
  The screenshot shows only the blurred rows behind the dialog. The rows are
  out of VoiceOver's reach while the dialog shows, as the screen behind an
  iPad's form sheet is, so the two dialog audits also ignore that issue with
  no element (`isBehindSystemDialog`), and nothing else uses it.
- On the iOS 27.2 iPad (A16) the sign-out question's `confirmationDialog`
  is a popover beside the button, 256 points wide: at the largest German
  text its answer's frame was (538, 1023.5, 256, 170.5) in a window 820 by
  1180, so the answer ran past the bottom edge, and the screenshot showed
  the message running under "Abmelden" and the answer's second line cut. A
  phone's action sheet scrolls and passed. At the accessibility sizes the
  question is now an `alert`, from a second model flag
  (`SettingsModel.isConfirmingSignOutInAlert`), and the dialog stays for
  the other sizes. Right after the alert's Cancel the sheet's title did not
  exist yet: the sheet's elements come back a moment after the alert's
  buttons go, so the test waits for the title. On the iPhone 18 Pro the
  sheet then stood at its top again, with Sign out at y 980 in a window 874
  tall, so the test scrolls to it again before the second tap.
  `SettingsUITests.testSignOutAsksFirst` failed "Settings stayed after Sign
  out" on the iPad in two audited runs, with the alert in place and with a
  first draft that moved both presentations into a `ViewModifier`: it
  asserted the sheet's title gone at once, 0.7 seconds after Sign in showed
  behind the form sheet, while the sheet still slid away. An audited run
  keeps the animations on. The test now waits for the title to go, and
  passed.
- The alert is the system's too. On the iPhone 18 Pro, in German at the
  largest text, an audit of it with no check skipped failed "Dynamic Type
  font sizes are partially unsupported: User will not be able to change the
  font size of this UILabel", as the action sheet's title had; on the iPad
  the same audit passed. The alert is audited with `skipping: .dynamicType`.
  It raised no issue without an element on either device, so
  `isBehindSystemDialog` is not passed for it.
- The dialog and the alert now hang on the Sign out button
  (`SettingsDeviceSection`), not on the sheet's scroll view, so the iPad's
  popover comes from the button: its frame was (266, 565, 288, 192) in the
  window 820 by 1180, and `testSignOutAsksFirst` failed "Cancel kept the
  question" twice. Over the form sheet three elements carry the identifier
  `PopoverDismissRegion`: the first two have the frame (-820, -1180, 2460,
  3540), three screens wide and tall around the window, and only the third,
  the popover's own, is the window's (0, 0, 820, 1180). The helper tapped
  the first match: its middle is the window's middle (410, 590), which the
  popover covered, and its corner, tried next, is off the screen. A tap at
  the screen's own top leading corner (5% in from each edge) passed on the
  iPad and failed on the iPhone 18 Pro: there the dialog hung on the button
  is a popover too, (81, 442.7, 240, 247.3) in a window 402 by 874, with no
  Cancel and one dismiss region the window's size, and the corner (20, 44)
  lies in the status bar, where a tap closes nothing. The earlier middle
  tap had passed there only because the popover began 5 points below the
  window's middle. `cancelDialog` now reads the popover's frame and taps
  the middle of the wider gap above or below it, and the test passed on
  both devices.
- With the clipped-text check on, the refused-title test failed on New
  task's title field: the typed "Den Namen des Boards im Widget zeigen"
  showed as "Den Namen de…" once Return had put the keyboard away. A
  one-line field shows the start of a value wider than itself and scrolls
  while it is edited; that is the field, not the German. The test types a
  title that fits, "Widget", and keeps the clipped-text check for the
  server's reason under the field.
