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
