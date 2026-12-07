# stride-ios-design: screens as built

How each built screen departs from its artboard, and the screen-level fixes earlier tasks found.

## Design

- Targets (W2807) departs from `Targets.dc.html` where the contract or the
  web decides: the progress bar shows done against the rest, since
  `/api/me/targets` has no doing or review counts; the heading is the
  existing "Targets · N at risk" plural, not one line per status; dates are
  the locale's abbreviated date with the year, as the web's short date is; a
  complete target shows its due date, since the contract has no completion
  date; a row opens by the server's `can_open`, with no owner-only line
  since W2976, when a read-only viewer can open a target too; and an
  unknown status reads "Unknown status" in the backlog colours. An archived
  target (`archived_at` set) shows an Archived pill in the backlog colours
  after its status pill, on its row and on the Target screen's header
  (W2968); the server still decides which targets are listed. Beside a
  long name, in German or Japanese, the Archived pill stays whole on one
  line: the name wraps and never squeezes the pills
  (`targetRowArchivedPillBesideLongName`). At the
  accessibility sizes the tiles go one to a row: two to a row broke German
  "Gefährdet" and "Abgeschlossen" mid-word on the iPhone 18 Pro and the
  iPad, and the audit did not catch it, as with W2800's buttons. The
  artboard's as-built note lists them.
- Target (W2808) departs from `Target.dc.html` where the contract has no
  data: no "Time gone" row, since `GET /api/me/targets/:id` has no start
  date; a goal row's note is only its waiting and in-progress counts joined
  with " · " ("1 waiting on you · 2 in progress"), not the artboard's
  server-like sentences ("All tasks done. The after_goal push was
  rejected."); and Hook failed and Done are pills in place of the fraction.
  The risk box draws only for an at-risk target with a reason, from the
  structured `risk` data, never from text. The artboard's as-built note lists
  them.
- A percent formatted for German or French puts a no-break space (U+00A0)
  before the sign, so a test writes `"30\u{A0}%"`; a guess of U+202F or a
  plain space failed (W2808).
- Goal (W2809) departs from `Goal.dc.html`: every row shows how long it has
  been in its column ("9m", "1d"), Done rows too, in place of a date, since
  `/api/me/goals/{id}` sends `in_column_since` and no done date; an agent
  line is the agent's name alone, since the contract has no activity per
  task; the fraction is one localized "4/9" in mono ink-2, as the Target
  screen's goal row draws it, not a count in ink and "/9" in ink-3; and at
  the accessibility sizes a row's time stacks under its
  identifier and the agents' names under the avatars. The artboard's
  as-built note lists them, with what the artboard lacks: the board after
  the identifier, "Part of" the target, an empty column's own line, Done's
  "N archived" and the gone state.
- Goals (W2810) departs from `Goals.dc.html` where the contract decides: the
  note under the bar says only what waits on the person and what is in
  progress, as the Target screen's goal row does; the board and target share
  the note's line ("Mobile · No target"); a done goal has no "Done 12 Nov"
  date, since `/api/me/goals` has none; and Show more appears when a filter
  has another page. The artboard's as-built note lists them.
- The notifications prompt (W2811) departs from `IosNotify.dc.html`: the
  samples use the server's real push texts, the quiet-hours line adds the
  zone's name with the locale's times ("22:00 to 7:00, India Standard Time"),
  the Every event line is the server's preset, a save-failed notice was
  added, the title is the `title` style (22) since no Swift size literals are
  allowed, the third sample keeps full opacity for contrast, the check is SF
  Symbols' `checkmark`, and the bottom bar is on `bg` with no line, inline at
  the accessibility sizes. The newest sample's "now" is the `footnote` style
  (13), since the type scale has no 12-point sans style, and each older sample
  sits 8 points further in (`NotifySample.inset`). The Onboarding artboard's
  as-built note lists them. Under the quiet-hours switch, a line the artboard
  lacks says what quiet hours hold (W2970, `QuietHoursNote`): updates arrive
  when quiet hours end and decisions wait for one summary then. The note is a
  footnote, and on a phone's 326-point line every German word fits at the
  largest text (a PNG of the drawing showed "Aktualisierungen" about 287
  points wide), but a narrower window's line, such as an iPad's 320-point
  Slide Over (about 256), cannot hold it, so it draws through
  `HyphenatingText` like a title: the rule
  covers any text with long words, not only headings. The review reckoned
  the word's width from the footnote's 44-point Dynamic Type size and found it
  too wide for a phone, but the drawn word measured about 287 points, as if
  set at about 33, so draw before trusting a width
  (`quietHoursNoteHyphenates` draws it 270 wide, W2970 review).
- Settings (W2814) departs from `Settings.dc.html` on iOS: a sheet with Close
  and a centred title, not a pushed screen with a back to Now, on `bg` with
  `surface` groups; the account line names the Organization only, since
  `GET /api/me` has no plan name; the presets are checkmark rows with the
  prompt's lines, plus a Custom line when the switches follow neither; the
  four update events get switches of their own (Decisions and Updates,
  eight in all; the Updates dot colours are the app's choice); quiet hours
  is its own group with no moon, its line naming the zone with the locale's
  times, the prompt's line on what quiet hours hold under its switch (W2970),
  and Starts, Ends and a searchable Time zone row while it is on; the
  system settings link is always enabled; the device's date is the locale's
  abbreviated date with the year, with "your admin can sign it out" only for
  a member who is not the Organization's admin; and a link to the web's
  device list follows Sign out, which asks in a confirmation dialog, or in an
  alert at the accessibility text sizes, where an iPad's 256-point dialog
  popover cut its answer at the largest German text (W2819). The
  Settings artboard's iOS branch draws this and its as-built note lists the
  undrawn states; the Android branch stays as designed.
- `.buttonStyle(.plain)` fades a disabled button's label, which took a
  Settings row's `ink-3` line below 4.5:1 offline ("Contrast nearly
  passed"). Give a row button a style that never fades
  (`SettingsRowButtonStyle`) and draw a disabled row's text in `ink-3`
  through `@Environment(\.isEnabled)`, as `SignOutButtonStyle` does. Audit a
  screen's disabled state through a stub that reaches it
  (`-StrideStubSettings cached`) in both appearances (W2814's review).
- The widget (W2815) departs from the Surfaces artboard: the small count is
  the `largeTitle` style (34) at semibold with monospaced digits, since there
  is no 40-point style, and the medium count is `title`; rows show no title;
  the signed-out, not-loaded, unavailable, nothing-waiting and stale ("Updated
  1d ago" in place of the small counts and the medium third row) states are
  added; a medium row's kind and holds-up phrase is the `footnote` style (13)
  in ink-2 after the identifier, where the artboard has 13.5 in ink, and the
  small note is `footnote` too, where the artboard has 12, since the type
  scale has no 12-point sans style; Dynamic Type stops at `.xxLarge`; and at
  the larger sizes the small face drops the logo and then the note, and the
  medium face drops rows,
  through `ViewThatFits`, which the audit never reads on a widget. The
  artboard's as-built note lists them.
- The Sign in and Update required screens still use system colours and fonts;
  move a screen to the tokens when a task next changes it.
- On the iPhone Duo's outer display the Settings sheet is narrower than on an
  iPhone, since the tab column takes the right edge, and at the largest German
  text "Aufgabe zurückgegeben" broke mid-word as "zurückgegebe n" beside the
  event's status dot, though the switch already went under the text (W2814).
  `SettingsSwitchRow` now puts the dot above the text too at the accessibility
  sizes (an `AnyLayout` of a `VStackLayout`), so the text has the row's whole
  width; `SnapshotTests.settingsSwitchDotStacks` draws it. The audit reported
  only "Potentially inaccessible text" with no element, so read the
  screenshot (W2972).
- Paging all of German Settings there at the largest text found two more
  breaks with no hyphen: "Benutzerdefinie" and "rt" in the Custom row, whose
  check already went above the text, and "Einstellunge" and "n" beside a link
  row's arrow. A word wider than the whole line cannot be fixed by stacking.
  A scratch `ImageRenderer` probe drew the word in six ways: SwiftUI
  hyphenated it ("Benutzer-definiert") in the system font, with or without
  `tracking`, and never in Geist, through `Font.custom`, a `UIFont` or
  `typesettingLanguage`, nor in the system's monospaced design; a soft hyphen
  (U+00AD) broke Geist with a hyphen. `HyphenatingText` (shared view) puts
  soft hyphens, at the points `CFStringGetHyphenationLocationBeforeIndex`
  gives for the locale, only into words wider than its measured width, so a
  word that fits still moves whole to the next line, and keeps the plain text
  as its VoiceOver label. `SettingsRowText` and `SettingsLinkRow` show their
  titles through it; `SnapshotTests.settingsTitleHyphenates` and
  `HyphenationTests` test it (W2972).
- The same check found "AKZEPTANZKRITE" and "RIEN" in the upper-case card
  section headings on the Duo's outer display, and "Acceptan" and "ce" in a
  half-open Duo's verdict tile at the normal text size (fixed in
  W2972). `CardSection` shows its heading and `ReviewVerdictTile` its name
  through `HyphenatingText`. The label style draws capitals, so
  `width(of:at:)` measures the upper-cased word ("Straße" is measured as
  "STRASSE"). The tile's name uses `fillsWidth: false`, so the "4/4" count
  sits right after it rather than at the tile's end; a word too wide still
  fills the line it overruns, so the width it reports is that line's and the
  marks settle. `cardHeadingHyphenates`, `verdictTileHyphenates`,
  `verdictTileCountFollowsName` and `upperCaseStyleMeasuresCapitals` test
  it. The tile layout on the artboard is unchanged.
- The W2974 walk of the Duo's outer display (466 points) at the largest
  German text found the same break in the notifications prompt ("Über" and
  "prüfung" in a sample's title, the body and the option notes) and in the
  review's check names ("Sicherheits" and "prüfung"); D489, fixed in W2974.
  The prompt's title, promise, option titles and notes, the samples' titles
  and bodies, and `ReviewResultRow`'s name now go through `HyphenatingText`,
  each resolved with `resource.resolved(in: locale)`. A sample's title is
  semibold `subheadline`, wider than the style's regular weight, so
  `HyphenatingText(weight:)` and `StrideTextStyle.measurer(at:weight:)`
  measure it at the weight it is drawn; measured at the regular weight, a
  word that only just fits would overrun. `checkRowNameHyphenates` and
  `notifySampleTitleHyphenates` draw both.
- Before 1.0.0 beta 2 the iPad's empty Review queue broke German at the
  largest text with no hyphen: the title "Überprüfung" (largeTitle) and
  the empty message's "Überprüfungen". `ReviewQueueHeader`'s title and
  `EmptyStateView`'s message now go through `HyphenatingText`, which took
  an `alignment` so the empty message stays centred under its check, and
  so does every screen's empty state. `reviewQueueTitleHyphenatesInGerman`
  and `emptyStateHyphenatesInGerman` draw both, the second also holding
  each line's centre within 4 points of the check's.
- At the largest German text the quiet hours line broke its zone
  ("Nordamerikanische Ostküstenzeit") mid-word with no hyphen, beside the
  prompt's switch and under the Settings one (D487). The prompt's
  `notify-quiet-detail` line goes through `HyphenatingText`, and
  `SettingsRowText.detail` is now a `String` drawn through it, so every
  Settings row's line breaks the same way: the quiet hours and zone rows,
  the presets, the switches, the device and the time zone picker. Callers
  resolve a resource with `resource.resolved(in: locale)`. VoiceOver reads
  the plain text (`NotifyUITests.testAGermanZoneReadsWithoutItsHyphens`,
  `SettingsUITests.testReadsInGermanAtTheLargestText`), and
  `quietHoursZoneHyphenatesInThePrompt` and
  `quietHoursZoneHyphenatesInSettings` draw it. The prompt's quiet hours
  switch still sits beside its text at the accessibility sizes, unlike
  Settings' `SettingsSwitchRow`; the line now breaks there with a hyphen.
- The Time zone list's search field shows the one word "Search", not the
  artboard's "Search time zones": a field's placeholder stays on one line,
  and the longer one was cut short at the accessibility sizes. VoiceOver
  still reads "Search time zones" (W2819).
- The file screen's pinned bar has three buttons, not the artboard's two:
  Back to verdicts, Previous file as an arrow alone, a tap target wide, and
  Next file, so a file is never reached by a swipe alone. At the
  accessibility sizes the three stack at the end of the diff and Previous
  file reads in words. A pinned bar narrower than 375 points, an iPad's
  narrowest window, stacks them too (`DiffBarLayout`): at 320 points the
  worded buttons have 86 points for their words, and Spanish "veredictos"
  measures 99 at the largest text below the accessibility sizes (W2819).
