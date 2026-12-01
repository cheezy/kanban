# Stride iOS testing: drawing snapshot tests

How the `Drawing` snapshot tests work, their pixel helpers, the suites CI runs, and drawing widget faces.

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

- The widget's faces are drawn by `SharedViewSnapshotTests` at the smallest
  widget's content size (116 square, 289 by 116), inset 40 points from the
  window's corner so a face that spills past its box draws where
  `firstDrawnRow`, `lastDrawnRow` and the drawn columns see it; check each
  state in German at `.xxLarge` and at the largest accessibility size. A
  modifier applied where the test cannot draw it (the widget view's
  `.dynamicTypeSize` cap, beside `widgetURL` and `containerBackground`) goes
  untested: put it in a plain view the test draws (`DecisionsWidgetFace`), so
  removing the cap fails the accessibility-size drawing (W2815).
