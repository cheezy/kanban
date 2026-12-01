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
