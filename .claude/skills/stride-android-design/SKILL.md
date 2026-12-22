---
name: stride-android-design
description: Use with stride-android when a Stride Android change adds visible text or builds or changes a screen - strings in all seven locales generated from the mobile gettext domain into strings.xml, the Compose colour scheme and type generated from the tokens, the Geist fonts, accessibility (TalkBack, 200% font scale, 48 dp targets), adaptive layouts, and the Stride Mobile 1.0 design artifact.
---

# Stride Android: strings and design

Part of the `stride-android` skill, split out by topic. Load `stride-android`
first: it says how a task goes here and names the other topic skills. The
checklist is read every time; `references/design.md` holds the plan for the
generators and what the iOS app learned that applies here.
`android-skills:compose` and `android-skills:android-ux` have the general
patterns.

## Before you write

**Text**
- Take every visible string from `strings.xml` through `stringResource(R.string.…)` (or `pluralStringResource` for a count); never a Kotlin string literal in `Text`, a `contentDescription`, a snackbar or a notification `lesson:literal-text`
- Show a server value (a task title, a board name) as it comes, never through a resource and never as Markdown or HTML.
- Build a sentence with arguments from one resource with placeholders, never by joining strings: Japanese and Chinese put no space between sentences, and word order differs (iOS W2797) `lesson:joined-text`
- Map an API status to its string in the view model or a mapper, not in the composable.
- Format a list with `ListFormatter` (API 33 and later, with a fallback for 28 to 32), a count with `pluralStringResource`, numbers and dates with the locale's formatter, never a fixed separator or `"+$n"`.
- Name "Stride" through `R.string.app_name`, the one hand-written string, non-translatable (W2825).

**Adding a string**
- App strings live in gettext's `mobile` domain, in all seven locales (de, en, es, fr, ja, pt, zh). Add the msgid to `lib/kanban/mobile/strings/msgids.ex` (or its review helper), run `MIX_ENV=test mix gettext.extract --merge`, translate in all seven `priv/gettext/<locale>/LC_MESSAGES/mobile.po`, delete every new `#, fuzzy` line, and run `MIX_ENV=test mix mobile.strings`.
- `mix mobile.strings` writes core:designsystem's `res/values*/strings.xml` through `Kanban.Mobile.AndroidStrings` (W2828): `{name}` becomes a positional `%1$s` (`%1$d` for `count` and `done`), plurals become `<plurals>`, and `zh` is `values-b+zh+Hans`. Read them as `com.stridelikeaboss.core.designsystem.R` (import it `as DesignR` beside the app's own `R`); `android_strings_test.exs` fails while a file is stale.
- A string only the iOS app shows (it names Face ID, Touch ID, the passcode, iOS or the App Store) goes in `@ios_only` in `Kanban.Mobile.AndroidStrings`, which leaves it out of every `strings.xml`, so no `R.string` id exists for it; give Android its own string when it needs to say the same thing (W2831).
- A new locale is added to `Kanban.Mobile.Strings.locales/0`, with its Android tag in `@language_tags` when the two differ (`zh` is `zh-Hans`): `mix mobile.strings` then writes its `values-*` folder and adds it to the per-app language list, `app/src/main/res/xml/locales_config.xml`, which the manifest's `localeConfig` names. Never write either by hand (W2831).
- On Android name Google Play, never the App Store: a string that names a store gets a `_play` twin (`update_required_action_play`, W2828), and a test asserts the App Store text is absent.
- Keep each locale's form of address: German "Sie", French "vous", Spanish "tú", Portuguese "você"; French uses the typographic apostrophe (U+2019) (iOS W2794, W2821).

**Colours and type**
- Use the theme's colours (`MaterialTheme.colorScheme`, and the Stride colours the token generator adds), never `Color(0x…)`, `Color.Red` or another named colour in a feature `lesson:hard-coded-colour`
- No dynamic colour: never `dynamicLightColorScheme` or `dynamicDarkColorScheme` (design §13) `lesson:dynamic-colour`
- `StrideTheme` takes its colour scheme and type from `DesignTokens.kt`, which `mix mobile.tokens` generates (W2830). Read a token Material has no role for (a status, a label, a priority, `ink3`) as `StrideTheme.colors.stDone`, a design text style Material's slots lack (`code`, `label`) as `StrideTextStyles.label`, and an `--r-*` corner radius as `StrideRadius` (a notice and a code block `lg`, a quote `md`); a card, sheet, chip or field takes `MaterialTheme.shapes`, whose defaults are the Android design's radii. Show a style in `StrideTextStyles.capitals` in capitals.
- Material's roles are mapped in `Kanban.Mobile.AndroidRoles`: `primary` is `stride-orange-ink` (text buttons, the focused field, the selected tab), `outline` is `line-input`, `surface` is `bg`, and `surfaceContainerLow` is `surface`, a card's colour. Change a role, or a type slot's weight (a button's text, a navigation label and a title are medium), there and run the generator, never in Kotlin; `references/design.md` has the table and why.
- A plain `Card` and a filled `TextField` are Material's `surfaceContainerHighest`, the sunken colour here: give a card `CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLow)`, and use `OutlinedTextField` for a field (W2830).
- Give the design's main button `colors = StrideButtonDefaults.mainColors()` (ink with `surface` text; disabled, `surface-sunken` with `ink-3` text, never an opacity), as `UpdateRequiredScreen` does, never its own `ButtonDefaults.buttonColors`. A plain `Button` is the orange accent, which the design keeps for small things (W2830).
- Add no colour the tokens lack: a diff line or a highlighted span maps onto a status token, and a new token is added in `assets/css/app.css` in both themes, where `DesignTokenTest` holds it to the contrast floors.
- Use the theme's text styles (`MaterialTheme.typography.bodyMedium`), never a `fontSize = 14.sp` literal in a feature `lesson:font-size-literal`
- Take a style as the slot or `StrideTextStyles` gives it: a size, weight, line height or letter spacing the board draws that no style has goes into `AndroidRoles` or `StrideTextStyles` through `mix mobile.tokens`, never the nearest slot and never a `.copy(` in a screen (W2833, W2836) `lesson:text-style-copy`
- Check every screen in light and dark, in a screenshot test of each.

**Fonts**
- Geist and Geist Mono are the iOS app's files byte for byte (`font_parity_test.exs`), named in lower case in `core/designsystem/src/main/res/font/`, with the OFL licence in `src/main/assets/licenses/` because aapt refuses a `.txt` in `res/font` (W2825).

**Accessibility**
- Give every icon that acts a `contentDescription` from a string resource; a decorative icon gets `null`.
- Make every touch target at least 48 dp (`Modifier.minimumInteractiveComponentSize()`, which Material components already apply).
- Let text grow to 200% font scale without clipping: no fixed heights on text containers, no `maxLines = 1` on text that can grow, stack a row's parts at large scales; test at 200% in a screenshot `lesson:max-lines-one`
- Merge a row's parts for TalkBack with `Modifier.semantics(mergeDescendants = true)` and give state a `stateDescription`; never read a progress bar twice.
- Draw a disabled control in a disabled colour from the scheme, never with `Modifier.alpha`.
- Never focus a text field when its screen or sheet opens; the keyboard comes up uninvited (iOS W2800).
- Label an editable field with a label drawn inside its `BasicTextField` `decorationBox`, which merges into the field's node, so TalkBack reads it once as the field's label; never a `contentDescription` on an editable field (ATF's EditableContentDescCheck). Put the decoration box in a `Box(Modifier.fillMaxWidth(), propagateMinConstraints = true)` under the label: a `Column` lets it shrink to its text (W2837).
- Read German at 200% by eye on the phone and the tablet: long compounds break mid-word. Give a short label that can outgrow its slot (a navigation item's) `hyphens = Hyphens.Auto` and `lineBreak = LineBreak.Paragraph`, so it breaks with a hyphen (W2833).
- Material 3's `IconButton` lays itself out at 40 dp and keeps 48 dp only as its touch area; where the artboard draws a 48 dp icon button, or a test measures its bounds, give it `Modifier.size(48.dp)` (W2833).

**Layout**
- Lay a list beside its detail with core:designsystem's `ListDetailPane`, never Material's `ListDetailPaneScaffold` in a screen: it gives a 300 dp list and the rest, or two halves in a narrow window, and keeps each pane to its side of a hinge (W2859, W2860) `lesson:list-detail-scaffold`
- Use `NavigationSuiteScaffold` for the top level (design §13); pick a layout from the window size class, the compact one when it is unknown. The shell (`AppShell`, W2833) holds the bar, the top bar and the New task slot, which `:feature:capture`'s sheet fills (W2848); build a destination's screens inside it.
- Navigation3's `NavDisplay` keeps an entry's content from the frame the entry first showed, so a lambda that captured the state draws it stale: read the state through `rememberUpdatedState` inside the entry, as `AppShell` does (W2833).
- The design's boxes are border-box (`.app *`): a box with a border pads by the board's padding plus the border width (`.padding(horizontal = 7.dp + ROW_LINE)`), never the board's padding alone (W2832, W3039) `lesson:border-padding`
- Give every action a swipe does a button as well.
- Handle J, K, F, A and R with `onKeyEvent` on tablets and with a hardware keyboard; the keys act only when the action could be tapped.
- Draw edge to edge (`enableEdgeToEdge()` is on in `MainActivity`) and pad content with the window insets.

**The design artifact**
- Build every screen from its artboard in the Stride Mobile 1.0 artifact (slug `092b31aa-ce81-4c06-b13b-50b421ad1bbf`), the same one the iOS app uses: read `project/Android<Name>.dc.html` and the shared `project/<Name>.dc.html` it wraps before you write the composable, and check it against `AndroidDark` and `AndroidLargestText`. List the live files before deciding an artboard is missing; `references/design.md` maps each module to its artboards.
- When a screen the task builds has no artboard (neither `Android<Name>` nor `<Name>`), decide at planning: add `Android<Name>.dc.html` to the artifact from the iOS screen it mirrors before the first review (with the user's word, since the artifact is public), or record that the user waived it; name the decision in the task-review dispatch. W2828's update screen had none, and the reviewer raised it in five rounds (W2828).
- Right after reading the boards and their `stride-mobile.css` rules, and before the first composable edit, write `.stride/.design-<task>.md`: a heading per board naming `project/Android<Name>.dc.html` and, under it, a table row per rule the board draws (rule, value, Compose parameter or departure), and a row naming `.<class>` for each class in the markup of the board and of the board its `dc-import` names (read that one too) that `stride-mobile.css` restyles under `[data-platform="android"]`; the gate names each missing class (W2839). Build and check the Kotlin against that file, not memory: the skill gate refuses the task-review dispatch until each named board has a section with a row. W2837 read its boards 12 s after one compaction and 2 min before the next, built its sheets from memory, and round 1 found five or more medium sheet mismatches (W2837).
- Show a notice through core:designsystem's `StrideNotice` with a `StatusTone`, never a screen's own `…Notice` composable (W2836, W2837) `lesson:feature-notice`
- Name each board the branch builds as `project/Android<Name>.dc.html` in the task-review dispatch: the skill gate refuses the dispatch until each named board was read since the claim, and a shared board's read does not count for its Android board (W2833 styled its sheet from Main, never AndroidCapture, and rounds 2 to 5 each found one more AndroidCapture value).
- Build each component and screen as its artboard draws it; a runner ships no departure. When the tokens, type slots or strings lack a value the board draws (a scrim, a 12 sp label, an abbreviation or a count), add it in the task: a token in `assets/css/app.css` in both themes through `mix mobile.tokens`, a slot's size, weight, line height or letter spacing in `AndroidRoles.slot_sizes/0`, `slot_weights/0`, `slot_line_heights/0` or `slot_letter_spacings/0`, a style in `StrideTextStyles`, and a board's abbreviation or count text (W2838's "All 4" and "Acc/Tst/Pat/Sec") as mobile gettext msgids in all seven locales (Adding a string, above). Add a system inset to the board's padding, never in its place, apart from the 24 px Android's `.safe-bottom` stands for: the `.m3-navbar`'s and the `.sheet`'s bottom padding is the gesture area, so the system's navigation bar inset draws it and the component adds none (the user, 2026-12-10). W2833 shipped four departures its KDocs justified with "no token draws it", and the tokens could have drawn all four. A runner cannot get the user's word for an "as built" note on the public artifact, and the task reviewer counts any departure without one as "matches its artboard" not met: the goal's title on its own line stayed an important finding through both task-review rounds, and the user's answer was to match the board, down to the Agents board's one `.section` of goals and its dotted counts (W2832). Where the board shows no largest-text form, stack the row's parts only when the text needs it, as `GoalSection` moves a goal's fraction or pill under the row when the title would get less than its longest word.
- A row of `.stride/.design-<task>.md` marked as a departure, not built or a follow-up cites a task criterion (`criterion N`) that names no board, or the user's dated waiver (`user, YYYY-MM-DD`): a criterion asking for the board cannot excuse leaving it, as W2839's criterion 1 was cited for two departures from AndroidReview (W2839); otherwise the skill gate refuses the task-review dispatch, naming the row, until the string, token or slot is built in the task (W2838).
- When the user agrees to a departure, update the artifact in the same task, reading the live version first, and add an "as built (Wnnnn)" note on that artboard that says which platform departs. The artifact is public: send every change with `shared_live` set to `public`.
- Read a component's spec in the artifact's `stride-mobile.css` before drawing it; reuse a composable in `core:designsystem` before drawing a pill, card or notice again.

## References

- [references/design.md](references/design.md): the string and token generators, the token each Material role and type slot is, the iOS lessons that apply to Android screens, and the artifact; read before adding a string or a colour, and before building a screen.

## Keep this skill current

- Add a lesson as one checklist line above, with its task id (and `lesson:<id>` when `mix android.lessons` enforces it), and its story in the reference file, in the same task.
- Correct or delete a line that turned out wrong.
- After editing this skill, load it again with the Skill tool: the project skill gate (`docs/claude-skill-gate.md`) counts only loads made after a skill's SKILL.md last changed.
