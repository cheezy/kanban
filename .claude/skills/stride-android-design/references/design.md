# Stride Android: strings, tokens and the design

## The string generator to build

`mix mobile.strings` reads the `mobile` gettext domain in
`priv/gettext/<locale>/LC_MESSAGES/mobile.po` and writes the shared JSON
(`mobile/shared/strings/<locale>.json`) and the iOS files. The design (§14)
says it writes Android's `strings.xml` too; no task has built that yet.

The first Android task that shows a string builds it:

- a module beside `Kanban.Mobile.StringCatalog` (say
  `Kanban.Mobile.AndroidStrings`) that renders from `Kanban.Mobile.Strings`, so
  both apps read one parse;
- `mobile/android/core/designsystem/src/main/res/values/strings.xml` for
  English and `values-<qualifier>/strings.xml` for the other six, so every
  module reaches them through `core:designsystem`'s `R` (with
  `nonTransitiveRClass`, a feature names
  `com.stridelikeaboss.core.designsystem.R`);
- keys in snake case, as the gettext keys already are;
- `%{name}` becomes `%1$s` (or `%1$d` for `count`), numbered in the order of
  the English text, and the same numbers in every locale;
- gettext plurals become `<plurals>` with Android's quantities (`one`,
  `other`, and `zero`/`few`/`many` where the locale has them);
- escape `\`, `'`, `"`, `@` and `?` at the start, and newlines as `\n`; mark
  `formatted="false"` on a string with a literal `%`;
- a staleness test like `test/kanban/mobile/string_catalog_test.exs` that
  regenerates in memory and compares, and one that fails when a key is missing
  in any locale;
- `app_name` stays hand-written in the app module, non-translatable, until
  the generator writes it; then it moves.

Add the generated files to `mix mobile.strings`' moduledoc and to
`mobile/android/CLAUDE.md`.

## The token generator to build

`mix mobile.tokens` writes `mobile/shared/tokens/tokens.json` from the
`.stride-screen` tokens in `assets/css/app.css`, and the iOS colour assets and
`DesignTokens.swift`. For Android it should also write, in
`core:designsystem`:

- a Kotlin file with a light and a dark `ColorScheme` mapped from the tokens,
  and a `StrideColors` holder (exposed through a `CompositionLocal`) for the
  tokens Material has no slot for (`ink2`, `ink3`, the status colours and
  their soft backgrounds, `line-input`);
- the type scale in Geist as a `Typography`, and the radii as `Dp` constants;
- a staleness test like `ios_design_system_test.exs`.

`StrideTheme` then takes the generated schemes instead of Material's
defaults. CSS tokens map by name: `--ink-2` is `StrideColors.ink2`,
`--st-done-soft` is `StrideColors.stDoneSoft`.

## What the iOS screens learned that applies here

From `stride-ios-design`, in Android terms:

- A notice (offline, large change) is the `st-doing-soft` background with
  `ink` text and only its icon in `st-doing` (W2801).
- A verdict pill has a not-assessed state: the API sends
  `passed | failed | not_assessed | null`.
- Diff lines and highlighted spans map onto status tokens; the tokens have no
  diff colours. Check their contrast in both themes.
- Keep the deliberate contrast departures: avatar soft and ink pairs, diff
  line numbers in `ink-3`, the `st-blocked` bar segment.
- A progress bar beside a row that reads the same counts is hidden from
  TalkBack (`Modifier.clearAndSetSemantics {}`) (W2808).
- A text field's placeholder is a word or two; the field's full name is its
  label (W2819).
- Measure a pinned bar's words at the narrowest width the app can have, in
  German and Spanish at 200%: a third button pushed "Siguiente" out on iOS
  (W2819).
- A question whose answer must stay whole is a dialog at large font scales
  (W2819).
- A disabled row button keeps its shape and draws its text in the disabled
  colour (W2814).
- Draw a target's risk box only from the structured `risk` data, never from
  text (W2808).
- The widget stops growing its text at a set scale and drops content when it
  does not fit, since no accessibility check reads a widget (W2815).

## The artifact

The design is the Stride Mobile 1.0 artifact, slug
`092b31aa-ce81-4c06-b13b-50b421ad1bbf`, the same one the iOS app is built
from. Read it with the artifact tools: `list_files` with the slug lists the
live files, and `read_file` reads one, or saves several to the scratchpad when
given `paths`. Never build a screen from memory of the design or from the iOS
code: open its artboard first.

Each Android artboard is `project/Android<Name>.dc.html`, a wrapper of a few
lines (`<dc-import name="<Name>" platform="android" ...>`) around the shared
board `project/<Name>.dc.html`, which holds the layout for both platforms and
branches on `platform` where they differ. Read the wrapper for its props, then
the shared board. The boards, by the module that builds them:

| Module | Android artboards |
|---|---|
| `feature:now` | `AndroidMain`, `AndroidNowReply`, `AndroidNowAttempt`, `AndroidDecided` |
| `feature:review` | `AndroidReviewQueue`, `AndroidReview`, `AndroidTabletReview`, `AndroidDiff`, `AndroidApprove`, `AndroidChanges`, `AndroidResubmitted`, `AndroidPlanRequired` |
| `feature:boards` | `AndroidBoard`, `AndroidBoardPromote`, `AndroidTask`, `AndroidGoals`, `AndroidGoal` |
| `feature:agents` | `AndroidAgents`, `AndroidTargets`, `AndroidTarget` |
| `feature:capture` | `AndroidCapture` |
| `feature:settings` | `AndroidSettings` |
| `app` (sign-in, onboarding) | `AndroidOnboarding` |
| `core:push`, `widget` | `AndroidNotify`, `AndroidSurfaces` |
| every screen | `AndroidDark`, `AndroidLarge`, `AndroidLargestText` (dark theme, large and largest text) |
| foldables | `DuoBoard`, `DuoCapture`, `DuoDiff`, `DuoNotify`, `DuoReview`, `DuoReviewLargest`, `DuoSignIn` |

The board names above were the live list on 2026-12-09; list the files again
before deciding one is missing. `project/stride-mobile.css` holds the
component specs (`.verdict`, `.pill`, `.bar`, `.av`, `.code`, `.notice`,
`.dcard`), the same on Android in dp and sp, and `project/ds/stride/tokens.json`
holds the tokens `mix mobile.tokens` generates the Compose theme from.
`canvas.json` places the boards, with radius 48 for iOS and 36 for Android.

When a screen is built differently from its artboard, change the artifact in
the same task: an Android-only departure is a `platform` branch in the shared
board, or an "as built (Wnnnn)" note on the Android wrapper. The artifact is
public, so read the type's own `SKILL.md` with `read_file` before changing
anything, and send every change with `shared_live` set to `public` and
`artifact_title` set to `Stride Mobile 1.0`. Read the live version first, and
name the changed artboards in the completion notes.
`stride-ios-design/references/design-system.md` has the steps for adding an
artboard.
