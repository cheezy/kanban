# stride-ios-design: screens as built

How each built screen departs from its artboard, and the screen-level fixes earlier tasks found.

## Design

- Targets (W2807) departs from `Targets.dc.html` where the contract or the
  web decides: the progress bar shows done against the rest, since
  `/api/me/targets` has no doing or review counts; the heading is the
  existing "Targets · N at risk" plural, not one line per status; dates are
  the locale's abbreviated date with the year, as the web's short date is; a
  complete target shows its due date, since the contract has no completion
  date; the owner-only line is the design doc's §6.16 wording; and an
  unknown status reads "Unknown status" in the backlog colours. At the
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
  as-built note lists them.
- Settings (W2814) departs from `Settings.dc.html` on iOS: a sheet with Close
  and a centred title, not a pushed screen with a back to Now, on `bg` with
  `surface` groups; the account line names the Organization only, since
  `GET /api/me` has no plan name; the presets are checkmark rows with the
  prompt's lines, plus a Custom line when the switches follow neither; the
  four update events get switches of their own (Decisions and Updates,
  eight in all; the Updates dot colours are the app's choice); quiet hours
  is its own group with no moon, its line naming the zone with the locale's
  times, and Starts, Ends and a searchable Time zone row while it is on; the
  system settings link is always enabled; the device's date is the locale's
  abbreviated date with the year, with "your admin can sign it out" only for
  a member who is not the Organization's admin; and a link to the web's
  device list follows Sign out, which asks in a confirmation dialog. The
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
