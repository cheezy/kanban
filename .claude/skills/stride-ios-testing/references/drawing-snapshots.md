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
- CI runs the drawing suites `SnapshotTests`, `SharedViewSnapshotTests`
  (W2789) and `ScreenSnapshotTests` (W2820) on both iPhone and iPad: `ios.yml`
  skips them in its unit step and
  runs them alone in its Snapshot step, in each device's first job (the
  gate's one job, or the full suite's first shard). A new
  drawing suite under another name
  runs on the iPhone only unless `ios.yml` gets matching skip and only-testing
  lines, so put drawing tests in one of those suites or update the workflow,
  the "Keep the names CI uses" bullet of `mobile/ios/CLAUDE.md` and the suite
  list in `app_workflows_test.exs`, which fails when a suite it lists is
  missing from either step.
- `ScreenSnapshotTests` draws every screen in every state from a table of
  `ScreenCase` values (`StrideTests/Snapshots/`), with no stored image: each
  drawing is held to its background token, its ink, no wide surface of the
  other appearance, the same extent in light and dark, a different drawing
  at the largest text (and more rows in a tall drawing, which shows a
  scrolled screen whole), a different drawing per state and in German, and on an iPad
  its readable column or its sidebar. A new screen or state gets a
  `ScreenCase` in the file of its feature, and its list a place in
  `ScreenCase.all` (W2820).
- A `Drawing` is made without a suspension, so a hosted screen's own `.task`
  runs only once the test next suspends, after that screen's drawings: it
  cannot change one, and a check of the model's state after the drawings
  (`ScreenSubject.holds`) catches only what drawing itself changes, as an
  `onAppear` can. W2820's first comments claimed it caught the task's reload,
  and the skill review found nothing suspends there. A `ScreenCase` still
  builds a fixture server that answers the same however often it is asked. A
  loading state uses `ScreenFixtures.held()`, whose requests wait on a
  `RequestGate` until the asking task is cancelled and are answered from the
  fixtures then; `ScreenFixtures.holding` holds only chosen operations, with
  the load started in a `Task` the subject keeps (`HeldLoad`), as the Boards
  tab's loading column does. An offline Settings or New task sheet waits on
  the model's own `observe()` before it draws (W2820).
- Check an iPad layout in both of its drawings, upright and lying down: a
  check on the lying-down one alone passes a screen that draws the compact
  layout upright. Compare the shell with a compact width of the same size
  for each (W2820 skill review).
- A window's width does not set its size class: a phone's simulator stays
  compact at 1180 points, so pass `Drawing(sizeClass: .regular)`, which sets
  the window's `traitOverrides.horizontalSizeClass`, to draw the sidebar, the
  split views and a readable column. Beside a sidebar the top left corner is
  the sidebar's glass, so read the screen's background at `trailingCorner`
  (W2820).
- A whole screen is a million pixels: read it in place (`drawnColumns(in:)`,
  `lightShare(in:)`), never through the per-pixel closures, and expect about
  2.4 seconds a screen for four drawings and their checks (W2820).
- `SmokeUITests` is the first of CI's gate UI checks, so keep it to what every
  Xcode answers the same: sign in, open each tab and see an element only its
  content shows, open a review, and no audit. `app_workflows_test.exs` fails
  when it calls an audit. Each new tab gets a row in its `tabs` list. The gate
  also names one test for each section 19.2 flow (W2821); those tests call
  audits, which the gate's run leaves off.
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

W2974 needed UI tests to prove a layout inside one accessibility element:
the review workspace's file row and a sidebar row each read as one element
with `children: .ignore`, so XCUI gives no frame for the flag, the path,
the icon or the title. `StrideUITests/ElementPixels.swift` reads the
element's screenshot as RGB rows instead. Its first version looked for
near-black ink, which a dark run never draws, so it now takes neutral ink as
any pixel with no hue far from the row's own top trailing corner, and red by
hue (`st-blocked` in either appearance). The drawing test beside it,
`narrowFileRowStacks`, first failed its own one-pill check: the pill's letters
left a few fill rows under its 20-pixel floor, splitting the pill into three
bands three rows apart. Joining gaps as for a line of text fixed it, and the
check against a pill drawn alone still catches a pill on two lines.

The iPad pass with `--audits` then failed `assertPathUnderFlag` with "the
path starts at row 21, beside the flag's rows 35..<127", though the run's
screen recording showed the path under the flag. 92 rows is the flag text's
width, not a pill's height: the iPad lay on its side (`.landscapeLeft`) and
the row's screenshot came back in the screen's upright frame, so its rows were
the row's columns and the path's first ink, just left of the flag's text, read
as row 21. `ElementPixels` now turns a screenshot whose shape is the
element's turned a quarter back upright, by the device's orientation, and
leaves one already upright alone.

The next iPad run failed earlier, at the window check: `scroll(untilHittable:)`
stops once the row can be hit, and lying down the flagged row was hittable
with its lower part past the window's bottom edge. `assertPathUnderFlag` now
brings it in with `scroll(_:intoAuditedPartOf:)` over the spec's scroll view
and asserts the part holds it, as `assertSidebarIconAboveTitle` does for its
row with `scrollSidebar(toward:)`. A row read through `ElementPixels` must be
wholly on the screen, never only hittable.

W2974's break-it put the notifications prompt's sample title back in plain
`Text`, and `notifySampleTitleHyphenates` still passed. An ASCII dump of each
line's last 60 columns showed why: the German title broke after "zur", and the
r's arm, at its last column, is a short bar a third of the way down the line,
which the hyphen check took for a hyphen. A hyphen stands alone in its
columns, with a bare column on its rows before it; the r's arm runs into its
stem, whose ink reaches below the bar. `endsInAHyphen` now walks back from the
end to that bare column and takes the end for a hyphen only when every ink row
in the walked columns lies on the bar.

**A part taller than its window (W2819).** `quietHoursZoneHyphenatesInThePrompt`
(D487) draws the prompt's whole group of choices in German at the largest text
and counts the lines that end in a hyphen, with a long zone and with "UTC". It
passed on the iPhone 18 Pro and failed on every run of the iOS 27.2 iPad (A16)
with 2 lines against 2. A PNG dump of both drawings showed why: the group is
about 2100 points tall there and `reviewPart` drew it in a window of 1600, so
SwiftUI squeezed the rows, the second option's note drew over "Ruhezeiten" and
the zone's line, and the line bands joined differently in the two drawings.
`reviewPart` now takes a `height:` and the test draws 2700 points; the dump
then showed every row apart and the test passed on the iPad. Dump a tall
drawing once before trusting what a test reads from it.

**The glass tab bar's shadow on iOS 26 (W3041).** `ScreenSnapshotTests`'
`expectSameExtent` held a screen's light and dark drawings to end within 12
rows of each other, sized on iOS 27, where the tab bar's glass edge ends 9 rows
lower in light. The 2026-12-05 and 2026-12-06 nightlies' iOS 26.5 job failed
it for the shell's review, boards and agents tabs, 17 to 20 rows apart, and
this Mac's iOS 26.4 iPhone 17 failed the same three with the same numbers. A
first probe in a scratch copy dumped the rows only the light drawing reached,
but only their first four columns: there they held a tint one step off the
background ([251, 250, 248] on [252, 251, 249]), so the first fix let those
rows hold a tint within 2 of the background and nothing else. The skill review
then saw that the fix no longer compared where the longer drawing's own content
ended, and the break-it run on iOS 26.4 failed the first fix itself, with 6,630
to 7,734 pixels more than 2 off in those rows. Whole rows, read from the
drawings dumped as PNG, showed the glass bar's shadow: 13 off the background
right under the bar in light, weakening a step every two rows or so to 4 off
at the window's last row and narrowing by a column or two on each side per
row, while the dark drawing stopped at the bar; on Boards it kept its full
width and ended 7 off below 14. The test now walks up from the longer
drawing's last row while each row above reaches at least as far from the
background, reaches no more than 16 off and spans at least the same columns,
and counts the walk only when its last row is at most half as far off as its
top row, which a fading shadow does and a faint bar, a line of text or a strip
that strengthens or widens going down does not
(`Drawing.lastRowAboveFadingShadow`, pinned on hand-made bitmaps in
`DrawingShadowTests`). It holds the row above that walk within 12 rows of the
other drawing's end. A first version of the walk had no ceiling and no fade
check, and the skill review saw it would excuse any uniform strip of content. Before widening a
drawing tolerance, dump whole rows of what the tolerance would excuse, every
column, and check what they hold.
