# Design tokens

Generated. `mix mobile.tokens` reads the `.stride-screen` tokens in
`assets/css/app.css`, the web's source of truth, and the apps' text styles in
`lib/kanban/mobile/type_scale.ex`, and writes [tokens.json](tokens.json): the
colour, gradient, shadow, font, radius, type and text style tokens both apps
use, with a light and a dark theme.

Never edit `tokens.json` by hand. Change `assets/css/app.css`, or
`lib/kanban/mobile/type_scale.ex` for a text style, then run

```bash
MIX_ENV=test mix mobile.tokens
```

and commit the result in the same task.
`test/kanban/mobile/tokens_test.exs` regenerates the file in memory and fails
while the committed copy is stale, and
`test/kanban/mobile/ios_design_system_test.exs`,
`test/kanban/mobile/android_design_system_test.exs` and
`test/kanban/mobile/android_color_resources_test.exs` do the same for the iOS
and Android files the task also writes. The Elixir CI workflow skips
a pull request confined to `mobile/`, so run those tests locally before
committing one. See section 14 of
[docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md](../../../docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md).

## What the file holds

`themes.light` and `themes.dark` have the same groups, keyed by the token name
without its leading `--`:

- `color`: each colour has a `hex` and, when `app.css` writes it as oklch, the
  `oklch` source. A colour with an alpha has an eight-digit `#rrggbbaa` hex,
  alpha last as in CSS. Colours outside sRGB are clipped per channel, the way
  `mix dark_mode.contrast` measures them, so many hex values are the nearest
  sRGB colour rather than the exact one. Use the `oklch` value where a
  platform can show a wider gamut.
- `composite`: gradients and shadows as CSS strings, with each `var()`
  reference replaced by the same theme's value.
- `font`: the font stacks as CSS strings.
- `radius`: the `--r-*` radii in px.
- `type`: `font_size_px`, `font_size_narrow_px` (below 768px wide),
  `letter_spacing_em` and `line_height`.
- `text_style`: the apps' named text styles, such as `large-title`, `body` and
  `label`, from the Stride Mobile 1.0 design, because `app.css` has none. Each
  has a `family` (the font token, `font-sans` or `font-mono`), `size_pt`, a CSS
  `weight` from 400 to 700, `letter_spacing_em`, `line_height` and `uppercase`.
  Where a style uses the body's letter spacing or line height, the value comes
  from `type`. The apps' running text is 15 pt, while the web's body is 13 px.

A token the dark block does not set keeps its light value, so fonts, radii and
the type scale appear in both themes. There is no spacing group, because
`app.css` defines no spacing tokens. The dark-only `--stride-diff-*` colours
are not included: they have no light token. Keys are sorted at every level so
the file diffs cleanly.

## The iOS files

The same task writes two things into the iOS app from these tokens:

- `mobile/ios/Stride/DesignSystem/Colors.xcassets`: one colour set per colour,
  named as the token is, with the light value for any appearance and the dark
  value for the dark appearance, in sRGB. An eight-digit hex gives the alpha.
  Xcode makes a Swift symbol of each, so `ink-2` is `Color(.ink2)` and
  `st-blocked-soft` is `Color(.stBlockedSoft)`. A colour set whose token is
  gone is removed.
- `mobile/ios/Stride/DesignSystem/DesignTokens.swift`: the first family of
  `font-sans` and `font-mono` (Geist and Geist Mono, which the app bundles), the
  text styles as `DesignTokens.TextStyles`, which `StrideTextStyle` reads, and
  the radii. `font-pixel` is
  left out, because the app does not bundle it.

In the app, `DesignTokenTests` checks every colour asset against this file in
both themes, holds the asset pairs to the contrast floors of
[docs/dark-mode-contract.md](../../../docs/dark-mode-contract.md), and checks
`DesignTokens.swift` and every `StrideTextStyle` against the fonts, text styles
and radii here.

## The Android file

The same task writes the Android app's Compose theme from these tokens, as
`mobile/android/core/designsystem/src/main/kotlin/com/stridelikeaboss/core/designsystem/DesignTokens.kt`.
`Kanban.Mobile.AndroidDesignSystem` builds it, and
`test/kanban/mobile/android_design_system_test.exs` fails while the committed
file is stale. It holds:

- `StrideColors`: every colour as a property named in camel case, so `ink-2`
  is `ink2` and `st-blocked-soft` is `stBlockedSoft`, with a `Light` and a
  `Dark` value. An eight-digit hex gives the alpha. A screen reads the theme's
  as `StrideTheme.colors`.
- `StrideLightColorScheme` and `StrideDarkColorScheme`: Material 3's colour
  scheme, every role drawn from a token. `Kanban.Mobile.AndroidRoles` says
  which token each role is. The accent, `primary`, is `stride-orange-ink`,
  which reaches 4.5:1 as text, and a form control's `outline` is `line-input`,
  which reaches 3:1.
- `StrideTextStyles`: the text styles in Geist and Geist Mono, with the size
  in sp, so the device's font scale grows it, and the line height and letter
  spacing in em. Each keeps its whole line height on a first and a last line,
  as CSS does. `capitals` names the styles shown in capitals.
- `StrideTypography`: Material 3's type scale, every slot drawn from one of
  those text styles, again as `Kanban.Mobile.AndroidRoles` says. A button's
  text, a navigation bar's label and the top bar's title are their style at
  medium weight, as the design draws them.
- `StrideRadius`: the radii in dp.

The task writes nothing when a colour lacks a light or a dark value, when a
role or a slot names a token that is gone, when a text style uses a font the
app does not bundle or a weight its family does not declare (Geist Mono has
400 and 500 only), or when the dark theme changes a font, a radius or a text
style, which the Android app draws the same in both themes. `StrideTheme` takes the schemes and the type
scale from this file and never the colours Android makes from the wallpaper.

In the app, `DesignTokenTest` checks the file against `tokens.json` in both
themes, holds the colours and the Material roles to the contrast floors of
[docs/dark-mode-contract.md](../../../docs/dark-mode-contract.md), and checks
that every text style grows with the font scale up to 200%.

## The Android colour resources

A layout the launcher draws while the app is not running, and a notification,
which Android draws, read resources and cannot reach the Compose theme. For the
widget's initial layout and the notifications the task writes the colours they
use as `mobile/android/core/designsystem/src/main/res/values/colors.xml`
and `values-night/colors.xml`, each named `stride_` and the token's name, so
`surface-2` is `@color/stride_surface_2`, and `stride-orange-ink`, which already
starts with it, is `@color/stride_orange_ink`. `Kanban.Mobile.AndroidColorResources`
builds them from the tokens in its `tokens/0`, and
`test/kanban/mobile/android_color_resources_test.exs` fails while a committed
file is stale or holds a colour neither uses. A screen takes its
colours from the Compose theme, never from these.
