---
name: stride-ios-design
description: Use with stride-ios when a Stride iOS change adds visible text or builds or changes a screen: adding mobile gettext strings in all seven locales and the catalog accessors, and the Stride Mobile 1.0 design artifact, its artboards, the token mapping and the component specs.
---

# Stride iOS: strings and design

Part of the `stride-ios` skill, split out by topic. Load `stride-ios` first:
it says how a task goes here and names the other topic skills. Add a lesson
from this topic here, as one or two plain sentences with the task id, in the
same task that teaches it.

## Strings

- Xcode's generated symbol for a catalog string is internal, so the test targets
  reach it through `@testable import Stride`.
- Xcode names no positional argument (`.targetRiskSlip(_:_:)`), so call the
  labelled accessor in `L10n.swift` for any string with arguments.
- The shared locale `zh` is `zh-Hans` in the catalog and in `.lproj` names.
- Keep each locale's form of address: German uses the formal "Sie" ("Ihre"), French "vous", Spanish "tú" and Portuguese "você" forms. W2794 and W2796 let five German strings slip into "du"; the W2797 iPad pass in German caught a sixth and fixed all six. Grep a new `mobile.po` entry for `du|dein|dich` (German) or `tu|ton` (French) before you commit it.
- Status values arrive as API enums; map each to its `mobile` string in a view
  model.
- To add a string: add `dpgettext_noop("mobile", key, text)` (or
  `dpngettext_noop` for a count) to `Kanban.Mobile.Strings.Msgids.msgids/0` in
  `lib/kanban/mobile/strings/msgids.ex` (the review, diff and approval
  strings are in `Kanban.Mobile.Strings.ReviewMsgids`, split out in W2802 to
  keep `msgids.ex` under 400 lines; split again by screen when a file nears
  that), run `MIX_ENV=test mix gettext.extract --merge`,
  translate it in all seven `priv/gettext/<locale>/LC_MESSAGES/mobile.po` files
  with no fuzzy flag, run `MIX_ENV=test mix mobile.strings`, and commit all of it.
- `gettext.extract --merge` fuzzy-matches a new msgid to an unrelated old
  translation (W2796's "%{count} lines added" took another string's text).
  Replace each new block's msgstr and delete its `#, fuzzy` line in all seven
  files, then check no fuzzy flag is left.
- `test/kanban/mobile/strings_test.exs` pins the number of strings and plurals
  and the count of keys shared with the web domain. A key the web lacks goes in
  its `@app_only` list; bump the counts in the same change.
- A key whose msgid the web's `default` domain also has must read exactly as the
  web's translation in every locale, so copy those (grep `priv/gettext/<locale>/
  LC_MESSAGES/default.po`) instead of translating afresh. A new msgctxt whose
  msgid another mobile key already has comes out of `gettext.extract --merge`
  fuzzy with the old text; set its msgstr and drop the flag (W2790).
- The web's "Open" is the status (de "Offen"), so a verb "Open" in the app
  gets its own key in `strings_test.exs`'s `@app_only` and its own
  translations (de "Öffnen", ja "開く"): `notify_action_open` (W2812).
- The brand name "Stride" is the `sign_in_title` key; use `Text(.signInTitle)`
  rather than a verbatim string (W2790).
- The msgid lists moved out of `strings.ex` into `strings/msgids.ex` when
  `strings.ex` passed 600 lines; `Strings.msgids/0` delegates there, and the
  generated `L10n.swift` header names the new file (W2794).
- Editing `lib/kanban/mobile/strings/msgids.ex` runs credo on it in
  `after_doing` but not the whole suite (see Hook modes in `stride-ios`). Run
  `MIX_ENV=test mix credo --strict lib/kanban/mobile/strings/msgids.ex` as soon
  as you add strings: W2796's review, not the hook, found its new helpers over
  the ABC limit. Add a string to an existing `*_msgids` helper, or add a new helper to the
  list `msgids/0` passes to `Enum.concat/1`; a chain of `++` there went over
  credo's ABC size limit at eleven helpers (W2793).
- List server values, or a reading built of parts, with
  `.formatted(.list(type: .and, width: .narrow).locale(locale))`: "a, b, c" in
  English, 、 in Japanese and Chinese, "und" in German. `ListFormatStyle.ListType`
  has only `.and` and `.or` (there is no `.unit`), and `joined(separator: ", ")`
  reads wrongly in four of the seven locales (W2797). W2803 forgot this and
  hit the missing `.unit` at build time: read this section before joining text.
  With two items a region's English (the app's `en_US`) reads "a and b" where
  a bare `en` reads "a, b", so a test checks each part, not the separator.
  Where an artboard writes the names with "and" ("Claude and Codex", the Goal
  header's agents), use `width: .standard`, which keeps the word in every
  region (W2809).
- A column name as a placeholder reads wrongly inside a preposition in
  German: "Seit 2 Stunden in In Arbeit". Name the column as a column instead,
  "Spalte %{column}, seit %{time}" and "Dans la colonne %{column} depuis
  %{time}" (`goal_task_in_column`, W2809).
- `mix mobile.strings` types only the `count` placeholder as an `Int`; every
  other placeholder is a `String`, even one that holds a number, so
  `.agentsBusyCount(busy:count:)` takes `busy: String`. Build that string in
  the view model (`AgentsModel.busySummary`), not the view, and a file that
  names `LocalizedStringResource` needs `import Foundation`: `import StrideKit`
  does not bring it in (W2806).
- Format a count with its locale too: `n.formatted(.number.sign(strategy: .always()).locale(locale))`
  for "+3", and U+2212 before `n.formatted(.number.locale(locale))` for "−2",
  never `"+\(n)"` (W2797).

## Design

- The design is the Stride Mobile 1.0 artifact. A session's copy of its files may
  be cached under the scratchpad (`artifact-files/092b31aa-.../project/`);
  otherwise read it with the Artifact tool. `stride-mobile.css` holds the
  component specs, and the artboards (Main, Review, TabletReview, Targets,
  Agents and others) show each screen. The cached copy can lack artboards: list
  the live files with the Artifact tool (`action: "list"`, `scope: "files"`)
  before deciding one is missing. `project/Diff.dc.html` is published, though
  an older note here said it was not (W2797).
- To add an artboard: write `project/<Name>.dc.html` (copy a sibling's
  `<helmet>` fonts, its top bar and its `data-props` tweaks), add a `boards`
  entry with x, y, w 390, h 844 and a radius (48 iOS, 36 Android) plus its
  path in `order` in `canvas.json`, and an orange sticky note "... as built
  (Wnnnn)" beside it. The Android row's files are wrappers of a few lines
  (`<dc-import name="Board" platform="android" ...>`), so an Android board is
  a copy of one with the name changed. Publish with the artifact's `url`,
  `root` set to the folder that holds `project/`, `file_path` set to
  `canvas.json` and the new files in `files` (W2802: `Task` and `AndroidTask`).
- **Keep the design artifact current.** The artifact must always show the app
  as built plus what is still planned. When a task builds a screen or component
  differently from its artboard (layout, placement, a control, a state the
  design lacks), update the artifact's files in the same task and republish it
  to the same URL, reading the live version first; leave unbuilt parts as
  designed. Name the changed artboards in the completion notes (user request,
  W2790).
- `FlowLayout` aligns its items by their tops, so a small item beside a
  taller one (the priority dot beside the identifier) sits high. Wrap the pair
  in an `HStack` inside the flow so the dot centres on the identifier, as the
  task and review headers do (W2802).
- Map a CSS token to Swift through the generated catalog: `--ink-2` is
  `Color(.ink2)`, `--st-done-soft` is `Color(.stDoneSoft)`, and a CSS type
  style is `.textStyle(.body)`. Radii come from `DesignTokens.swift`.
- Component facts from `stride-mobile.css`, for the shared views:
  - `.verdict`: 18 high, mono 10.5, upper case, with a dot. Pass is
    `st-done-soft` on `st-done`, fail is `st-blocked-soft` on `st-blocked`.
  - `.pill`: 20 high, 11.5 at weight 600, soft background with the status ink.
  - `.bar`: 8 high, segments 3 apart with radius 2, done, review and doing
    colours, empty segments `surface-sunken` with a `line-2` border. Its label
    reads like "4 done, 1 in review, 2 in doing, 2 to do" or "6 of 6 done".
    A bar that is not inside a combined row or button is its own 8-point
    accessibility element, and the audit fails it as "Hit area is too
    small"; where a row beside it reads the same counts, hide the bar from
    VoiceOver, as the Target screen's progress card does (W2808).
  - `.av`: 36 square with radius 8, a circle for a person; agent colours claude
    oklch(72% .15 47), codex (70% .13 277), cursor (72% .12 240), aider
    (72% .12 155), person (76% .08 240); small 22, extra small 28.
  - `.code` and `.ln`: mono 12 on a 20 line, a 34-wide line-number column in
    `ink-4`, added lines `st-done-soft`, removed lines `st-blocked-soft`. Token
    colours: keyword `st-review`, function `st-ready`, string `st-done`,
    attribute `stride-orange-ink`.
  - `.notice` (the offline banner, the large-change notice) is `st-doing-soft`
    with 14-point text (`.subheadline`) in `ink` and only its icon in
    `st-doing`; a title in it is weight 600. W2801 first drew the whole
    notice in `st-doing`, which the review caught against the artboard.
  - `.dcard` (decision card): padding 14, radius 14, `line` border, small
    shadow; kind dot, "holds up N" pill, identifier, priority dot labelled like
    "Critical priority", title 16 at weight 500, small agent avatar, verdicts.
  - `.tcard` (board task card): padding 12, radius `lg`, the same border and
    shadow. `cardChrome(.task)` draws it and `cardChrome()` the `.dcard`;
    W2803 first gave the board cards the decision card's chrome.
  - The Boards header (`.bhead`): the board name at the `title` style (22),
    the initials badge mono 12 bold in `st-done` on `st-done-soft`.
- `CountSegmentBar` stacks each chip's count under its label from
  `stacksFrom`: the accessibility sizes for the Now filter's three chips,
  `.xLarge` for the Boards bar's five, which clipped "Backlog" on an iPhone 18
  Pro at the audit's larger sizes (W2803). Once stacked, a segment's label wraps instead of
  shrinking, so a longer label keeps its size (W2810). The Goals filter's
  German "Keine Zielvorgabe" still fails the audit's "Text clipped" on the
  iPhone 18 Pro though it shows whole, so `GoalsUITests` ignores that issue
  on `goals-filter-label` alone (`isGoalsFilterLabelClipped`).
- The design's `.toast` puts its Next action in `stride-orange` on `ink`,
  which falls to about 2.6:1 on the dark theme's light ink. The app and the
  artboard use `surface`, semibold and underlined, and
  `SharedViewAccessibilityTests` holds `surface` on `ink` to 4.5:1 (W2799).
- Give every text field `.inputChrome()` (`DesignSystem/Views/InputChrome.swift`):
  surface with a `line-input` border, which reaches the 3:1 a form control
  needs. W2814's Time zone search first drew its border in `line-2`, a
  decorative line, until the skill review caught it.
- A notice two screens show lives in `DesignSystem/Views/NoticeView.swift`;
  Now's `NowNoticeView` wraps it, and Review's approve problem uses it (W2799).
- The tokens have no diff or syntax colours: the web's `--stride-diff-*`
  colours are dark-only and left out of the generated set
  (`mobile/shared/tokens/README.md`). Map diff lines and highlighted spans onto
  status tokens as above, and check their contrast in both themes.
- The API's verdict status is `passed | failed | not_assessed | null`, so a
  verdict pill needs a not-assessed state even where the design shows two.
- The shared views (W2789) are in `Stride/DesignSystem/Views`, their content
  types in `Stride/DesignSystem/Models` and their samples in
  `Stride/Debug/SharedViewSamples.swift`. Reuse them on a screen rather than
  drawing a pill or a card again. Every colour they use is a `ColorToken`
  case; `SharedViewAccessibilityTests` checks each text ink on its background
  at 4.5:1, so a new ink or background goes in its `textPairs` too.
- Deliberate departures from the artboards, all for contrast in dark mode:
  avatar initials use each family's soft and ink pair instead of a solid fill
  (`stride-orange`, `stride-violet`, `label-blue`, `label-green`,
  `label-gray`), and diff line numbers use `ink-3` (or the status ink), not
  `ink-4`. The progress bar adds a `st-blocked` segment the design lacks.
- There is no caption text style; the pill's 11.5 points is `.footnote` made
  semibold.
- A `LocalizedStringResource` resolves in its own `locale`, the device's
  unless set. So that a German preview or test reads German, the views read
  `@Environment(\.locale)` and resolve each string in it with
  `resource.resolved(in: locale)` (`LocalizedStringResource+Locale.swift`), or
  set `resource.locale` as `SignInPoint` does.
- `IosLarge.dc.html` and `AndroidLarge.dc.html` only import `Review.dc.html` at
  its `large` step, so the large-change notice and button are drawn, and
  edited, in `Review.dc.html` for both platforms. Keep its file rows summing to
  the fixture's `changed_lines` (W2801: they summed to 700 against 652). The
  same goes for a fixture variant that changes `size`: give it file rows that
  agree, or the stub screen shows a 14-file notice over a 3-file list (W2801's
  `FixtureAPI.largeReview`).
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
