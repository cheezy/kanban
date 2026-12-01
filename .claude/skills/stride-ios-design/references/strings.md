# stride-ios-design: strings

How to add mobile gettext strings in all seven locales, call the catalog accessors and format lists, counts and placeholders.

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
