# stride-ios-design: design system

The Stride Mobile 1.0 design artifact, its artboards, the token mapping, the component specs and the shared views.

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
