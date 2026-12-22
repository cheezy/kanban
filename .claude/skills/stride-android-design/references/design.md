# Stride Android: strings, tokens and the design

## The string generator (W2828)

`mix mobile.strings` reads the `mobile` gettext domain and writes the shared
JSON, the iOS files and, through `Kanban.Mobile.AndroidStrings`, core:designsystem's
`src/main/res/values/strings.xml` (English) and `values-<qualifier>/strings.xml`
for the other six (`values-b+zh+Hans` for Chinese). It renders from
`Kanban.Mobile.Strings`, so both apps read one parse.

- Every module reads them as `com.stridelikeaboss.core.designsystem.R`
  (`nonTransitiveRClass`); in `:app`, import it `as DesignR` beside the app's
  own `R`, which keeps only the hand-written `app_name`.
- `{name}` becomes `%1$s` (`%1$d` for `count` and `done`), numbered by where it
  first appears in English, the same numbers in every locale; plurals become
  `<plurals>`; `&`, `<`, `>`, `\\`, `"`, `'`, newlines and a leading `@` or `?`
  are escaped; a `%` with no placeholder is `formatted="false"`.
- `render/1` raises, naming the locale and key, on a key missing in a locale,
  an extra key, an argument English lacks, whitespace aapt would collapse, or
  a carriage return or another control character (W2831).
- `test/kanban/mobile/android_strings_test.exs` regenerates in memory and fails
  while a committed file is stale.
- A string that names a store has an Android twin ending `_play`
  (`update_required_action_play`, "Open Google Play"); the plain one names the
  App Store and is iOS's.
- The strings only iOS shows are left out (W2831): `ios_only/0` lists them, the
  nine that name Face ID, Touch ID, the passcode, iOS or the App Store. The
  shared JSON and the iOS catalog keep them. A test in
  `android_strings_test.exs` fails when an English Android string names one of
  those, so a new iOS-only string is added to the list rather than shipped.
- The same run writes `app/src/main/res/xml/locales_config.xml`, the per-app
  language list (W2831), from `Kanban.Mobile.Strings.locales/0` through
  `language_tag/1`, the tag the resource folder is named from. Android 13 and
  later read it through the manifest's `android:localeConfig`; earlier versions
  ignore the attribute.
- `LocalizationTest` in core:designsystem reads `mobile/shared/strings/`, a
  declared input of the test task (`stride.stringsDir`), and holds what
  Android's resources return in each locale to it: every key, each argument in
  its English position, each plural form at 0, 1, 5 and a million, apostrophes
  and bold spans as written (W2831).

## The token generator (W2830)

`mix mobile.tokens` writes `mobile/shared/tokens/tokens.json` from the
`.stride-screen` tokens in `assets/css/app.css`, the iOS colour assets and
`DesignTokens.swift`, and, through `Kanban.Mobile.AndroidDesignSystem`,
core:designsystem's `DesignTokens.kt`:

- `StrideColors`, every colour token by name in camel case (`--ink-2` is
  `ink2`, `--st-done-soft` is `stDoneSoft`), with `Light` and `Dark`;
  `StrideTheme` provides the theme's through a `CompositionLocal`, read as
  `StrideTheme.colors`;
- `StrideLightColorScheme` and `StrideDarkColorScheme`, all 48 Material roles;
- `StrideTextStyles`, the nine text styles in sp and em, and
  `StrideTypography`, Material's 15 slots drawn from them;
- `StrideRadius`, the radii in dp.

`test/kanban/mobile/android_design_system_test.exs` regenerates in memory and
fails while the committed file is stale, and the generator raises, writing
nothing, on a colour without both themes, a role whose token is gone, a font,
radius or text style the dark theme changes (the file holds one of each), a
font the app does not bundle, or a weight its family does not declare in
`StrideFonts.kt` (Geist Mono has 400 and 500; add a weight there and in
`AndroidDesignSystem.font_weights/0` together, which a test holds equal). In the app, `DesignTokenTest` holds
the file to `tokens.json`, the contrast floors and the font scale.

`Kanban.Mobile.AndroidRoles` is the one place a Material role or type slot is
given its token. What it chose, from the artifact's Android layer in
`stride-mobile.css`:

| Material | Token | Why |
|---|---|---|
| `primary`, `onPrimaryContainer` | `stride-orange-ink` | the accent as text: text buttons, the focused field, the selected tab, a switch that is on; iOS tints with the same token |
| `primaryContainer`, `secondaryContainer` | `stride-orange-soft` | the selected tab's pill and a tonal button |
| `background`, `surface`, `surfaceTint` | `bg` | the page; a tint of `bg` leaves raised surfaces their own colour |
| `surfaceContainerLowest`, `surfaceContainerLow` | `surface` | a sheet, an `ElevatedCard`, and a card that is passed it |
| `surfaceContainer`, `surfaceContainerHigh`, `surfaceVariant` | `surface-2` | bars and menus |
| `surfaceContainerHighest`, `surfaceDim` | `surface-sunken` | a sunken area: the well of a switch that is off, and Material's own default for a filled `TextField` and a plain `Card` |
| `onSurface`, `onSurfaceVariant` | `ink`, `ink-2` | text; `ink-3` and `ink-4` are in `StrideTheme.colors` only, and `ink-4` is for incidental text, held to 3:1 |
| `outline`, `outlineVariant` | `line-input`, `line` | a form control's border (3:1) and a divider |
| `error`, `errorContainer` | `st-blocked`, `st-blocked-soft` | |
| `tertiary`, `tertiaryContainer` | `stride-violet-ink`, `stride-violet-soft` | |
| `inverseSurface`, `inverseOnSurface` | `ink`, `surface` | a snackbar |
| `scrim` | `scrim` | the shade behind a sheet or dialog, the design's `--scrim` (rgba(20,18,15,.36) light, rgba(0,0,0,.6) dark); a `ModalBottomSheet` passes `scrimColor = MaterialTheme.colorScheme.scrim`, since its default is Material's own black at 32% |

A plain `Card` is `surfaceContainerHighest`, the sunken colour, so a card of
the design, which is `surface`, passes
`CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLow)`;
the shared `DecisionCard` and `GoalSection` already do, through `StrideCard`.
Material draws a card's border over its content, while the design's boxes are
`border-box`, so `StrideCard`'s padding adds the 1 dp border to the design's
(W2832; `lesson:border-padding` checks every `.border(` the same way, W3039).
A filled `TextField` is the sunken colour too, and the design's field is an
`OutlinedTextField`.

The shared components live in core:designsystem's `component` package (W2832):
`VerdictPill`, `StatusPill`, `PriorityDot`, `AgentAvatar`, `StrideProgressBar`,
`DecisionCard`, `GoalSection`, `DiffLine` and `OfflineBanner`. Each takes plain
content (`DecisionCardContent`, `GoalContent`, `ProgressCounts`, `DiffLineContent`) that a
feature's view model builds. `VerdictState`, `DiffLineKind`, `HighlightClass`,
`Priority`, `TargetStatus` and `DecisionKind` map the API's value with
`fromApi`, and the last three give null for a value the app does not know,
which shows nothing. `VerdictSection` has no `fromApi` yet: the Review task
that first reads a verdict's `section` adds it, with a test of every value and
an unknown one. Their previews, in light, dark and German at
200%, are in the debug source set's `SharedComponentSamples.kt`.
Draw a pill, card, avatar or diff line with them, never again in a feature.
Where a component departs from the artboard, its KDoc says how and why (Geist
Mono has no 600, so the verdict pill's label is 500; a diff line's number is
`ink-3`, since `ink-4` is under 4.5:1); keep a departure there, not in a list
here. A decision card's kind takes the status colour its artboard gives it
(review `stReview`, released `stReady`, claim expired `stDoing`, hook failed
`stBlocked`, Ready empty `stBacklog`), its label is `ink3`, and its issue has
the warning icon. A screen passes its buttons in `actions`, a row that wraps
when two labels do not fit; give each button `weight(1f)`, a 48 dp minimum
height and a centred label, as the samples do. A decision the card or bar
makes (the holds-up pill, the avatar's shape, the bar's pieces) is a property
of its content class, tested there.

The type slots: `display*` and `headlineLarge` are `large-title`;
`headlineMedium`, `headlineSmall` and `titleLarge` are `title`; `titleMedium`
is `headline`; `titleSmall` is `callout`; `bodyLarge` and `labelLarge` (a
button's text) are `body`; `bodyMedium` is `subheadline`; `bodySmall`,
`labelMedium` and `labelSmall` are `footnote`, the smallest proportional
style, since the design has no caption. `code` and `label` have no slot: read
them from `StrideTextStyles`.

Three slots are their style at the weight the design draws the component in,
which `AndroidRoles.slot_weights/0` holds: `labelLarge` (`.btn`, 15 px at
500), `labelMedium` (a navigation bar's label, `.m3-dest`, at 500) and
`titleLarge` (the top bar's and a sheet's title, `.m3-topbar .ttl`, 22 px at 500) are
medium, as the iOS button style draws `body` at medium. A slot the design
draws at another size than any text style takes its size from
`AndroidRoles.slot_sizes/0`, and the generator writes it in the slot's
`.copy(...)`: the navigation label is `footnote` at 12 sp, the size
`.m3-dest` draws, since the type scale's smallest proportional style is 13
(W2833 drew 13 sp and called it a departure; the size was one entry away).
The title (`titleLarge`, the top bar's and a sheet's) takes the line height
and letter spacing the design gives it, which differ from `title`'s 1.2 and
-0.02 em: it inherits `.app`'s 1.45 at -0.01 em, from
`AndroidRoles.slot_line_heights/0` and `slot_letter_spacings/0`, so a screen
reads `MaterialTheme.typography.titleLarge` as it is, with no `copy`.

Every text style keeps its whole line height on a first and a last line
(`LineHeightStyle` with `Trim.None`, centred), as CSS and Material's own
styles do; Compose's default trims both, which makes a one-line text
shorter than the design's.

The design's main button is ink with `surface` text in both themes, which no
Material role gives: pass `colors = StrideButtonDefaults.mainColors()` to a
`Button`; disabled, it is `surface-sunken` with `ink-3` text, the colours of
`.btn[disabled]`, never an opacity.

A theme gives a component its role's colour and its slot's style, not every
value the design draws (a height, a padding, a border, one component's
weight). Before building a component, read its rule in `stride-mobile.css`,
the `[data-platform="android"]` one too, and pass the design's value where
Material's default differs; W2830 catalogued none of them.

Material's shapes are left at their defaults, which are the radii the design's
Android layer draws: a decision card and a section 16 (`shapes.large`), a task
card 12 (`medium`), a filter chip 8 (`small`), a sheet 28 (`extraLarge`), a
field and a toast 4 (`extraSmall`), and a button a pill. Take those from
`MaterialTheme.shapes`. `StrideRadius` is for the shared components the layer
leaves at an `--r-*` token: a notice and a code block (`lg`), a quote and a
verdict tile (`md`).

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
  On Android the text grows with the font size and `DecisionsWidgetFit` drops
  what does not fit (W2858).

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
| `feature:boards` | `AndroidBoard`, `AndroidBoardPromote`, `AndroidTask`, `AndroidGoals` |
| `feature:agents` | `AndroidAgents`, `AndroidTargets`, `AndroidTarget`, `AndroidGoal` |
| `feature:capture` | `AndroidCapture` |
| `feature:settings` | `AndroidSettings`, `AndroidNotify` |
| `app` (sign-in, onboarding) | `AndroidOnboarding` |
| `core:push`, `widget` | `AndroidSurfaces` |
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

Changing the artifact publishes to the public, which needs the user's own
word in chat: a task runner, which cannot ask, leaves the change for the
user, builds the screen, and names the missing or differing artboard in a
follow-up. The Update required screen has no Android artboard yet: W2828
built it from the iOS `UpdateRequiredView` (download icon, title, message,
Google Play button, 400 dp wide and 640 dp from 1.5 times the font scale). It
departs from iOS in one way the note must say: the Android button always fills
the content's width, where iOS widens it only at the accessibility sizes. The
`AndroidUpdateRequired` board and its "as built (W2828)" note wait for the
user.

Sign in (W2829) is built from `AndroidOnboarding`. Four of its states have no
board: the problem message above the button, the button while signing in, the
locked panel and the tablet layout. It departs from the board in two ways the
note must say: the create-account link is underlined in the text colour, as
the task asked, and the 36 px title is drawn in `headlineLarge`, 34 sp, the
type scale's largest style. The four boards and the "as built (W2829)" note
wait for the user.
