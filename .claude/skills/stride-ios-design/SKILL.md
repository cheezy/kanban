---
name: stride-ios-design
description: Use with stride-ios when a Stride iOS change adds visible text or builds or changes a screen: adding mobile gettext strings in all seven locales and the catalog accessors, and the Stride Mobile 1.0 design artifact, its artboards, the token mapping and the component specs.
---

# Stride iOS: strings and design

Part of the `stride-ios` skill, split out by topic. Load `stride-ios` first:
it says how a task goes here and names the other topic skills. The checklist
below is read every time; the reference files hold the full notes and the
stories behind each line.

## Before you write

**Text**

- Take every visible text from the mobile catalog, through `Text(.key)` or an `L10n` accessor; show a server value with `Text(verbatim:)` `lesson:literal-text`
- Use `Text(.signInTitle)` for the brand name "Stride", never a verbatim string (W2790)
- Call the labelled accessor in `L10n.swift` for any string with arguments; Xcode's generated symbol has no labels
- Reach a generated catalog symbol from a test target through `@testable import Stride`
- Map each API status enum to its `mobile` string in a view model, not the view
- Build every placeholder other than `count` as a `String` in the view model; add `import Foundation` to a file that names `LocalizedStringResource` (W2806)
- Resolve each string in `@Environment(\.locale)` with `resource.resolved(in: locale)`, or set `resource.locale`, so a German preview or test reads German
- Name a column as a column in a placeholder string ("Spalte %{column}, seit %{time}"), never inside a preposition (W2809)

**Lists, counts and numbers**

- List a reading's parts with `.formatted(.list(type: .and, width: .narrow).locale(locale))`, or join sentences through one catalog string with placeholders; never a fixed separator such as `joined(separator: ", ")` (W2797) `lesson:fixed-separator`
- Use only `.and` or `.or` with `ListFormatStyle.ListType`; there is no `.unit` (W2803) `lesson:list-unit`
- Use `width: .standard` where the artboard writes the names with "and" (W2809)
- Test a formatted list part by part, not its separator: `en_US` and `en` differ with two items (W2809)
- Format a signed count with `.number.sign(strategy: .always()).locale(locale)` for "+3" and U+2212 before `.number.locale(locale)` for "−2"; never `"+\(n)"` (W2797) `lesson:plus-count`
- Write a German or French percent in a test with U+00A0 before the sign, `"30\u{A0}%"` (W2808)

**Adding a string**

- Add `dpgettext_noop("mobile", key, text)` (or `dpngettext_noop` for a count) to `lib/kanban/mobile/strings/msgids.ex`, or to `ReviewMsgids` for review, diff and approval strings; split by screen when a file nears 400 lines (W2794, W2802)
- Add it to an existing `*_msgids` helper, or add a new helper to the `Enum.concat/1` list; never chain `++` (W2793)
- Run `MIX_ENV=test mix credo --strict lib/kanban/mobile/strings/msgids.ex` as soon as you add strings; the hook does not run it on the whole suite (W2796)
- Run `MIX_ENV=test mix gettext.extract --merge`, translate in all seven `priv/gettext/<locale>/LC_MESSAGES/mobile.po` files, run `MIX_ENV=test mix mobile.strings`, and commit all of it
- Replace each new block's msgstr and delete its `#, fuzzy` line in all seven files; then check no fuzzy flag is left (W2790, W2796)
- Copy the web's `default.po` translation word for word for a msgid the web also has (W2790)
- Write French with the typographic apostrophe (U+2019), never the straight one: `strings_test.exs` fails on a straight one in any French app string, and a msgid the web shares gets the same character in fr `default.po` (W2821 charter r9)
- Keep `%{count}` in a French or Portuguese `one` form: the apps choose `one` for zero there too, and `Strings.parse!/2` refuses a count-less one outside de, en and es (W2821 charter r9)
- Never edit a `msgid` in a `mobile.po` by hand: `Strings.parse!/2` refuses a message whose msgid or kind differs from `mobile.pot`'s; rerun `MIX_ENV=test mix gettext.extract --merge` (W2821 charter r9)
- Give a verb the web uses as a status ("Open") its own app-only key and translations (W2812)
- Add a key the web lacks to `@app_only` in `test/kanban/mobile/strings_test.exs` and bump its counts in the same change
- Write `zh` as `zh-Hans` in the catalog and in `.lproj` names
- Keep each locale's form of address (German "Sie", French "vous", Spanish "tú", Portuguese "você"); grep a new entry for `du|dein|dich` and `tu|ton` before you commit (W2794, W2796, W2797)

**The design artifact**

- Build from the Stride Mobile 1.0 artifact; list its live files (`action: "list"`, `scope: "files"`) before deciding an artboard is missing (W2797)
- Keep the artifact current: when a screen is built differently from its artboard, update and republish it in the same task, reading the live version first, and name the changed artboards in the completion notes (W2790)
- Add an artboard as `project/<Name>.dc.html` plus its `canvas.json` entry and an orange "as built (Wnnnn)" sticky note, then publish with `url`, `root`, `file_path` and `files` (W2802)
- List each departure from an artboard in that artboard's as-built note (W2807, W2808, W2809, W2810, W2811, W2814, W2815)
- Edit the large-change notice in `Review.dc.html` for both platforms; keep its file rows, and any fixture variant's, summing to the fixture's `changed_lines` (W2801)

**Colours, type and components**

- Use the generated token colours such as `Color(.ink2)`, never a hard-coded or system colour, and check the screen in light and dark `lesson:hard-coded-colour`
- Use a type style such as `.textStyle(.body)` and radii from `DesignTokens.swift`; no Swift size literals (W2811)
- Make the pill's 11.5 points `.footnote` semibold; there is no caption style
- Use `footnote` (13) where an artboard has 12 points; the type scale has no 12-point sans style (W2811, W2815)
- Read a component's spec in `stride-mobile.css` before drawing it; `references/design-system.md` lists the shared ones
- Reuse the shared views in `Stride/DesignSystem/Views` before drawing a pill, card or notice again; add a new ink or background to `textPairs` in `SharedViewAccessibilityTests` (W2789, W2799)
- Put a new shared view's content type in `Stride/DesignSystem/Models` and its samples in `Stride/Debug/SharedViewSamples.swift` (W2789)
- Draw a notice in `st-doing-soft` with `ink` text and only its icon in `st-doing` (W2801)
- Draw a board task card with `cardChrome(.task)` and a decision card with `cardChrome()` (W2803)
- Hide a progress bar from VoiceOver where a row beside it reads the same counts (W2808)
- Wrap a small item and its taller neighbour in an `HStack` inside a `FlowLayout` so they centre (W2802)
- Map diff lines and highlighted spans onto status tokens and check their contrast in both themes; the tokens have no diff colours
- Give a verdict pill a not-assessed state; the API sends `passed | failed | not_assessed | null`
- Keep the deliberate contrast departures: avatar soft and ink pairs, diff line numbers in `ink-3`, the `st-blocked` bar segment
- Draw the toast's Next action in `surface`, semibold and underlined, on `ink` (W2799)
- Give every text field `.inputChrome()`, with its `line-input` border (W2814)
- Keep a text field's placeholder to a word or two, and name the field in full with `.accessibilityLabel`: a placeholder never wraps, and "Search time zones" was cut short at the accessibility sizes (`TimeZonePicker`, W2819)
- Measure a pinned bar's words against the narrowest window the app can have, an iPad's 320 points, not only a phone: a third button took 52 points from the file bar's two worded ones, and "veredictos" and "Siguiente" no longer fit there above the default text, so the bar stacks below 375 points (`DiffBarLayout`, W2819 review); at exactly 375 points "Siguiente" fits beside Next file's chevron by under 2 points at xxxLarge, so measure any longer word or added button at that width before it ships
- Ask a question whose answer must stay whole in an `alert` at the accessibility sizes, from a second model flag, and keep the `confirmationDialog` for the other sizes, hung on the button that asks (`SettingsDeviceSection`): an iPad shows the dialog as a popover 256 points wide, and at the largest German text the sign-out answer's second line ran past the window's bottom edge (`SettingsModel.isConfirmingSignOutInAlert`, W2819)
- Give an action a swipe does a button as well: the file screen pages with Previous file and Next file as well as a swipe (`DiffBottomBar`, W2819)
- Set `CountSegmentBar`'s `stacksFrom` so no chip label clips at large sizes; a stacked label wraps instead of shrinking (W2803, W2810)

**Screens and states**

- Leave a sheet's field unfocused until it is tapped; focused on opening, the keyboard comes up uninvited (W2800, W2803) `lesson:focus-on-open`
- Never give a row button that can be disabled `.buttonStyle(.plain)`; use a style that never fades and draw the disabled text in `ink-3` through `@Environment(\.isEnabled)` (W2814)
- Audit a screen's disabled state through a stub that reaches it, in both appearances (W2814)
- Put tiles one to a row at the accessibility sizes, and read German by eye: the audit misses words broken mid-word (W2800, W2807)
- Show any text that can hold a word wider than its line, a title or a footnote under a switch (W2970), through `HyphenatingText`: SwiftUI hyphenates only the system font, never Geist, so such a word breaks mid-word with no hyphen, even alone on its line, as card section headings and the verdict tile's name do. Give it `fillsWidth: false` where something follows the text, such as the tile's count, and measure an upper-case style in capitals, which run wider (`StrideTextStyle.width(of:at:)`) (W2972). Pass `weight:` for text drawn heavier than its style, such as a notification sample's semibold title, so it is measured at the weight it is drawn; the notifications prompt's title, promise, option notes and samples and the review's check names go through it (D489, W2974). A system value such as a zone name goes through it too: the prompt's quiet hours line, and every Settings row's line, since `SettingsRowText.detail` is a `String` (D487). Pass `alignment: .center` for centred text: `EmptyStateView`'s message and the Review queue's title go through it, since German's "Überprüfungen" and "Überprüfung" broke mid-word in an iPad's queue at the largest text (`emptyStateHyphenatesInGerman`, `reviewQueueTitleHyphenatesInGerman`, before 1.0.0 beta 2).
- At the accessibility sizes stack a row's dot or icon above its text, not only its control: German broke mid-word beside a Settings dot on the iPhone Duo's narrower outer display (W2972)
- Draw a target's risk box only from the structured `risk` data, never from text (W2808)
- Stop a widget's Dynamic Type at `.xxLarge` and let it drop content through `ViewThatFits` at large sizes, since the audit never reads a widget (W2815)
- Move the Sign in and Update required screens to the tokens when a task next changes them

## References

- [references/strings.md](references/strings.md): read before you add a string, translate, or format a list, count or number.
- [references/design-system.md](references/design-system.md): read before you build or change a screen; it holds the artifact, the token mapping, the component specs and the shared views.
- [references/screens.md](references/screens.md): read before you change Targets, Target, Goal, Goals, the notifications prompt, Settings or the widget; it lists how each departs from its artboard.

## Keep this skill current

- Add a lesson as one checklist line above, with its task id (and `lesson:<id>` when `mix ios.lessons` enforces it), and its story in the matching reference file, in the same task.
- Correct or delete a line that turned out wrong.
- After editing this skill, load it again with the Skill tool: the project skill gate (`docs/claude-skill-gate.md`) counts only loads made after a skill's SKILL.md last changed.
