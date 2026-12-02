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
- To tell where a line of text broke, split the title's ink rows into lines
  (`SnapshotTests.bands`, which keeps a gap of up to 12 rows inside a line,
  since an i's dot otherwise counts as a line of its own), find a line's
  last ink column with `columns(where:in:)`, and count the ink rows two
  columns in from it with `rows(where:in:column:)`: a hyphen is a bar a few
  rows tall, a letter's stem is not (`settingsTitleHyphenates`, W2972).
  Do not guess where the break falls from a line's width: the first version
  expected "Benutzer-" and "definiert" and asserted a wide second line, but
  the system marks every syllable ("Be-nut-zer-de-fi-niert") and SwiftUI
  takes the last one that fits, so the second line was "niert", 80 points.
  Read the marks the code produces before writing the expectation.
- A verdict tile's check mark sits centred across the name's two lines, so
  its ink joined them into one band and `verdictTileHyphenates` saw one
  line. Find the name's first column after the first gap wider than a
  letter's (more than 5 columns: `reviewPart` draws at one pixel a point,
  the mark is 8 points from the name, letters 1 or 2 apart), and split only
  those columns into lines (`rows(where:inColumns:)`, W2972).
- The first hyphen check took an upper-case E for a hyphen: two columns in
  from its end an E holds three short bars, about as many rows as a hyphen,
  centred on the line, so `cardHeadingHyphenates` passed with the heading
  back to plain `Text`. Require the mark to be one unbroken bar
  (`bottom - top + 1 == mark.count`) (W2972).
- The 12-row gap `bands` keeps inside a line suits the largest text. At the
  normal size a "p"'s tail ends about 4 rows above the next line's "t", so
  the tile's two lines joined into one band until `verdictTileHyphenates`
  passed `joiningGapsUpTo: 2`. When a drawing test miscounts lines, draw the
  view to a PNG (`ImageRenderer` at scale 4 in a scratch test) before
  changing the view: the tile was already right (W2972).
- At the normal size the "1 to 10 rows" check let an "n" through: its stem
  is about 8 rows at one pixel a point, so `verdictTileHyphenates` passed
  with the name back to plain `Text` ("Acceptan"). Hold the mark to a
  quarter of its line's height (`mark.count * 4 <= line.count`) (W2972).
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
  its text at the accessibility sizes with `.labelsHidden()` on the control,
  so VoiceOver still reads the label on the control. Never hide the drawn
  copy of the label alone: the audit then finds it with no element at some
  scroll stops (W2972, stride-ios-versions' `audits-other-checks.md`). Make
  the row the control with `.accessibilityRepresentation`, as
  `SettingsSwitchRow` does, or leave the drawn label visible to VoiceOver,
  as `SettingsTimeRow` does. W2814's audit passed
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

A colour match can take in more than the part it names. W2968's
`targetRowArchivedPillBesideLongName` counted the rows holding at least 12
pixels of the Archived pill's `st-backlog-soft` fill and found 37 where a
one-line pill is about 20. A `.layoutPriority(1)` on the pills, tried first as
if the pill wrapped, changed nothing, and neither did counting only the first
run of rows. The drawing dumped to PNG showed the pill whole on one line: the
extra rows were the anti-aliased edges of the name's letters (up to 25 pixels
of a row in Japanese) and the progress bar's empty segment, `surface-sunken`,
both within 6 per channel of the fill in light. The test now takes the longest
run of rows with at least 20 matching pixels, the pill's, and reads the
pill's columns only on those rows, keeping a column the fill covers at least
half of: read over the whole drawing, the bar's segment met the column checks
with the pill pushed past the row's edge (W2968 review).

`quietHoursNoteWraps` first required no pixel of the note in dark mode to be
lighter than halfway between ink-2's green (196) and ink-3's (174). It passed
on the iPhone 18 Pro and failed on the iPad (A16), where a scratch probe found
one anti-aliased glyph-edge pixel at green 185, exactly the midpoint: the
iPad's dark text puts some edge pixels up to about 11 lighter than the ink.
The test now counts the pixels past the midpoint in the note's rows and
columns (`Drawing.count(where:in:columns:)`) and allows 20, in both
appearances; a note in ink-2 puts 63 past it in dark and 226 in light, and
one in ink about 900 (W2970).
