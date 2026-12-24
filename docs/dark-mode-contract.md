# Dark Mode Contract

This document is for contributors adding or changing any user-visible UI in
Stride. It is the single source of truth for theming rules across the app: read
it before you start and honor it on every PR.

This document is enforced by **two** mix tasks:

- `mix dark_mode.scan` catches theme-**blind** patterns (hardcoded greys/whites,
  numbered-palette utilities, raw hex/`oklch()` in `style`). It runs in
  `mix precommit`.
- `mix dark_mode.contrast` measures whether the resulting colors are actually
  **legible** — it parses the token palette and computes WCAG contrast for both
  themes. `mix precommit` runs it as `mix dark_mode.contrast --enforce`, which
  exits non-zero when any pair falls below its floor.

A green scanner alone does **not** mean dark mode is correct: the scanner only
checks that you used *tokens*, not that the tokens are *readable*. That gap is
exactly why earlier "dark-mode-fixed" goals shipped an illegible UI. See
**Definition of done** below. New violations fail CI; existing exceptions are
allow-listed inline — do not propagate them.

## Architecture in one paragraph

The app ships two daisyUI v5 themes (`light`, `dark`) defined in
`assets/css/app.css`. The active theme is selected by a `data-theme` attribute
on `<html>`, written by the theme switch script in
`lib/kanban_web/components/layouts/{root,marketing,app_chrome}.html.heex`. A
custom Tailwind variant —
`@custom-variant dark (&:where([data-theme=dark], [data-theme=dark] *))` in
`assets/css/app.css` — makes the standard `dark:` Tailwind prefix work
alongside the daisyUI tokens. On top of that, a set of **Stride custom tokens**
(`--ink`, `--ink-2`, `--ink-3`, `--surface`, `--surface-2`, `--surface-sunken`,
`--line`, `--line-2`, `--line-strong`, `--line-input`, `--stride-orange`, `--stride-violet`, `--st-ok`,
`--st-blocked`, …) is scoped to `.stride-screen` (authenticated app) and
`.stride-marketing` (public marketing surfaces). The light values live in the
`.stride-marketing, .stride-screen` block of `assets/css/app.css` and the dark
values in its `:where([data-theme="dark"])` override blocks.

Every theme-aware element must use one of these three vocabularies, never raw
greys, whites, hex literals, or `oklch()` literals inline.

## The unified dark palette (one ladder, two vocabularies)

The G202 work re-tuned dark mode into **one coherent palette**. The daisyUI base
tokens and the Stride surface tokens now resolve to the **same** dark values, so
`bg-base-100` and `var(--surface)` paint identically — there is no longer a
"daisyUI surface" and a separate, brighter "Stride surface" fighting each other.
Keep them aligned; if you re-tune one, re-tune its twin (and re-run
`mix dark_mode.contrast`).

**Dark surface ladder** (lightness encodes elevation — recessed is darkest,
raised is lightest; hue 270 / chroma 0.005 throughout):

| Role | Stride token | daisyUI twin | Dark L |
|---|---|---|---|
| Recessed wells / sunken | `var(--surface-sunken)` | `bg-base-300` | 12% |
| Page canvas | `var(--bg)` | `bg-base-200` | 16% |
| Raised cards / components | `var(--surface)` | `bg-base-100` | 20% |
| Nested / highest surface | `var(--surface-2)` | *(none)* | 24% |

**Dark ink**: `var(--ink)` 95% · `var(--ink-2)` 82% · `var(--ink-3)` 75% — these
clear WCAG AA (4.5:1) on every surface above. `var(--ink-4)` 66% is the
**quiet/incidental ink** (separators, idle dots, inactive icons, strikethrough,
small metadata) — it is held to the **3:1** graphical floor, *not* AA, because
WCAG exempts incidental text (and forcing it to 4.5:1 would collapse it onto
`--ink-3`). daisyUI `text-base-content` = `var(--ink)` (95%).

> **`--ink-4` is for incidental UI only** — separators, idle dots, inactive
> icons, decoration, small metadata. **Never style primary body copy with it.**
> The contrast gate validates `--ink-4` at 3:1, so using it for real body text
> would pass an illegible value through CI. If essential text ever needs this
> level, re-tune `--ink-4` to clear AA (4.5:1) first (and move it back to the
> `text-on-surface` category in `dark_mode.contrast`).

**Dark borders** (raised so edges are visible, subtle not harsh):
`var(--line)` 38% · `var(--line-2)` 44% · `var(--line-strong)` 50%. Form
controls use `var(--line-input)` 55% instead. See
[Form-control borders](#form-control-borders) below.

**Dark brand accents** (brightened for vibrancy on dark; also feed
`--loading-bar-gradient`): `var(--stride-orange)` 72% · `var(--stride-violet)`
68%.

**Dark priority dots** (four *distinct* lightnesses so they are differentiable
by brightness as well as hue): critical 64% · high 72% · medium 80% · low 74%.

The light palette is largely unchanged; W940 made small light tweaks so it also
clears the contrast gate — `--line`/`--line-2` darkened so light hairlines clear
the 1.5:1 floor, and `--ink-4` (→64%) and `--stride-orange` (→66%) nudged to
clear the 3:1 floor. W1922 darkened the light border ladder a further 3 points
(84/82/80 → 81/79/77): W940 only measured hairlines against `--bg`,
`--surface` and `--surface-2`, so the two lightest backgrounds a hairline
actually sits on — `--surface-sunken` and the `--st-*-soft` chip fills — went
unchecked and were all fractionally *below* the floor W940 meant to clear
(1.42–1.50:1). Both are gated now; see **Chip delineation** below. The dark
overrides live in the
`:where([data-theme="dark"]) .stride-marketing, .stride-screen` block and the
daisyUI `@plugin "…" { name: "dark"; … }` block in `assets/css/app.css`.

### Chip delineation: a soft fill needs a border

**New chips, pills and badges filled with an `--st-*-soft` token must also carry
a `1px solid var(--line)` border.** The fill alone does not delineate it: a soft
status fill measures only ~1.05:1 against the `--surface`/`--surface-2` card it
sits on, in *both* themes. Without the border the chip reads as bare coloured
uppercase text rather than a capsule.

This is a going-forward rule, and it is **not yet true of the whole codebase** —
several existing chips fill with a soft token and carry no border, and a few use
`border: 1px solid var(--st-blocked-soft)`, a border the same colour as its own
fill. Those predate the rule and are tracked separately.

Note what the gate can and cannot see: `chip-border` proves the *token pair*
(`--line` against each soft fill) is perceivable. It cannot prove a given
component actually uses that pair — a chip that omits the border, or borders
itself in its own fill colour, references no `--line` and so is invisible to
`dark_mode.contrast`. Catching those is not a contrast-pair job, and
`mix dark_mode.scan` has no rule for it either: today only a component's own
tests can prove its chip carries the border (the label chip's test asserts it,
see below).

`mix dark_mode.contrast` therefore gates the pair that is actually load-bearing
— `--line` against every `--st-*-soft` fill, at the 1.5:1 border floor (the
`chip-border` category). It deliberately does **not** gate `--st-*-soft` against
a surface: those pairs measure ~1.05:1 by design and always will, so gating them
would fail the build app-wide and force a retint of every status token for no
readability gain.

This rule exists because the gap was exploitable in practice — a status pill
shipped to review with `border: 1px solid transparent` over a soft fill, passing
every automated gate while being effectively shapeless, because no spec measured
element-vs-element delineation. Green gates on a chip are not evidence the chip
was checked unless a `chip-border` pair covers it.

### Label colour tokens

Board labels (W2233) have their own palette: one `--label-<color>` ink and one
`--label-<color>-soft` fill for each colour in `Kanban.Labels.Label.colors/0`
(gray, red, orange, yellow, green, teal, blue, purple, pink). They follow the
status scheme: in light mode the ink is 45% L on a 96% L soft, and in dark mode
it is about 78% L on a 22% L soft. Both themes define both halves, so no dark
chip inherits a light ink. Like every other Stride token, they resolve only
inside `.stride-screen` / `.stride-marketing`.

- **Renderer.** `KanbanWeb.LabelChip.label_chip/1` is the one sanctioned way to
  draw a label. It always pairs the soft fill with `1px solid var(--line)`, and
  `test/kanban_web/components/label_chip_test.exs` asserts that border for every
  colour. It interpolates only whitelisted colour names into `style`; anything
  else falls back to gray.
- **Gates.** `mix dark_mode.contrast` checks each colour twice:
  - ink on soft at 4.5:1, in the `label-text` category
  - `--line` on soft at 1.5:1, in the `chip-border` category

  As with the status softs, a label soft is never gated against a surface.
- **Headroom.** The light softs sit only ~1.55:1 from `--line`, so raising
  their chroma or lowering their lightness will push red and orange below the
  border floor.
- **Adding a colour.** Change these three together:
  - the `Label` schema's `@colors`
  - both theme blocks of `assets/css/app.css`
  - `@label_colors` in `lib/mix/tasks/dark_mode/contrast.ex`

  The contrast test fails if the task's list drifts from the schema.

### Form-control borders

**Every `<input>`, `<select>` and `<textarea>` draws its resting border with
`var(--line-input)`, never `--line`, `--line-2` or `--line-strong`.** That
includes compact toolbar and filter controls, such as the board filter bar, the
bulk-action bar and the metrics filters. There are three routes:

- **Inline-styled controls** write `border: 1px solid var(--line-input)`.
- **The core `<.input>` component** renders daisyUI `.input`, `.select` and
  `.textarea`, which take their border from `--input-color`. daisyUI defaults
  that to `base-content` at 20% alpha (about 1.5:1). A rule in
  `assets/css/app.css` sets `--input-color: var(--line-input)` inside
  `.stride-screen` / `.stride-marketing`, and leaves the focus and `-error`
  states to daisyUI. The same rule also covers daisyUI's `.file-input`.
- **Checkboxes** use daisyUI's `.checkbox`, from the core
  `<.input type="checkbox">` and from raw `<input type="checkbox">` tags. Its
  border also comes from `--input-color`, but daisyUI uses that variable as the
  checked fill and the focus outline as well, so re-pointing it would fill every
  checked box grey. A second rule in `assets/css/app.css` sets only
  `border-color: var(--line-input)` on a checkbox inside `.stride-screen` /
  `.stride-marketing`, checked or not, so a ticked box keeps its outline. The
  fill, the check mark and the focus outline stay daisyUI's, and disabled boxes
  and daisyUI's colour variants such as `.checkbox-primary` keep daisyUI's own
  look.

`test/kanban_web/form_control_border_test.exs` checks all three routes. A Stride form control is
filled with the panel colour it sits on (1.00:1), so its border is the only
thing that shows where the field is. That makes it a graphical object under WCAG 2.1
SC 1.4.11, which asks for **3:1** against the adjacent colour.

| Theme | `--line-input` | Lowest pair |
|---|---|---|
| Light | 63% L | 3.21:1 on `--surface-sunken` |
| Dark | 55% L | 3.39:1 on `--surface-2` |

- **Why a separate token.** `--line-strong` is a decorative border, held to the
  project's 1.5:1 floor. It measured 2.07:1 on the light `--surface` and 2.74:1
  on the dark `--surface-2` (D375), and the `--line` toolbar selects measured
  1.70:1. Darkening the decorative tokens to 3:1 would make every card, column
  empty state and marketing section that uses them look heavy, so they stay
  decorative and form controls get their own token.
- **Gate.** `mix dark_mode.contrast` checks `--line-input` against `--bg`,
  `--surface`, `--surface-2` and `--surface-sunken` at 3.0:1 in both themes, in
  the `input-border` category. Both theme blocks define the token: the gate
  layers dark over light, so a token missing from the dark block would inherit
  the light value and pass unmeasured.
- **Buttons, links and `<code>` blocks are not form controls.** They keep the
  decorative tokens, because their text or fill identifies them.

## Theme activation mechanism

There is **one** activation mechanism, and both token systems key off it: the
inline bootstrap script in
`lib/kanban_web/components/layouts/{root,marketing,app_chrome}.html.heex` (kept
byte-identical across all three) **always resolves a concrete theme and writes
an explicit `data-theme` to `<html>`**.

Why "always concrete": daisyUI's `dark` theme has `prefersdark: true`, so it
honors `@media (prefers-color-scheme: dark)` on its own — but the Stride token
override (`:where([data-theme="dark"]) .stride-screen`) has **no
`prefers-color-scheme` fallback**; it only fires on an explicit
`[data-theme="dark"]`. If the bootstrap left `data-theme` unset for "system"
users (the old behavior), an OS-dark user got daisyUI-dark surfaces with
Stride-*light* tokens — an incoherent half-dark page. Resolving system → an
explicit `data-theme` makes both systems engage together.

Two attributes, two jobs:

| Attribute | Set to | Drives |
|---|---|---|
| `data-theme` | the **resolved** theme (`light` \| `dark`) | all CSS — daisyUI tokens and the Stride `:where([data-theme=dark])` override |
| `data-theme-choice` | the **user's choice** (`system` \| `light` \| `dark`) | the 3-way `theme_toggle` pill indicator (so "system" still reads as system even though `data-theme` is concrete) |

Resolution rules:

- `localStorage["phx:theme"]` stores an explicit `light`/`dark`; **absence means
  "system"**. An explicit choice always wins over and persists across reloads.
- "system" (or unset) resolves via `matchMedia("(prefers-color-scheme: dark)")`.
- A `matchMedia` `change` listener re-resolves live, so a system-mode page flips
  when the OS theme changes while it is open.
- The script must stay **inline in `<head>`** (it runs before paint to avoid a
  flash of the wrong theme) and must stay identical across the three layouts.

Error pages (`lib/kanban_web/controllers/error_html.ex`) are standalone
documents and use the same resolve-to-explicit core, minus the toggle machinery
(no pill, so no `data-theme-choice`, no `phx:set-theme` listener). Every error
page, including the `render/2` fallback for statuses without a template (400,
406, 413, 415 and others, D353), is drawn by the shared `error_page/1`
component, so this bootstrap lives in one place; see
[`docs/error-pages.md`](error-pages.md).

## The three token vocabularies

| Vocabulary | When to use | Examples |
|---|---|---|
| **daisyUI tokens** | Inside daisyUI components and form controls; works everywhere `data-theme` is set | `bg-base-100`, `text-base-content`, `border-base-300`, `btn-primary` |
| **Stride custom tokens** | Inside `.stride-screen` or `.stride-marketing` for app chrome, panels, typography | `var(--ink)`, `var(--surface)`, `var(--line)`, `var(--stride-orange)` |
| **Tailwind `dark:` variant** | When you need a one-off override that the daisyUI/Stride tokens don't cover | `dark:shadow-none`, `dark:border-0` (rare — prefer the tokens). Never an opacity on text — see [opacity on text](#known-contrast-limitation-opacity-on-text-d213) |

### Choosing daisyUI base-\* vs Stride `--surface`/`--ink`

Because the two ladders now **coincide** (see the table above), the choice is
about scope and consistency, not color:

- Inside `.stride-screen` / `.stride-marketing`, prefer the **Stride tokens**
  (`var(--surface)`, `var(--ink)`, `var(--line)`) — they carry the full design
  ladder (including `--surface-2` and `--ink-2..4`, which have no daisyUI twin)
  and match the surrounding app chrome.
- For **daisyUI components/form controls**, or anything rendered **outside** a
  Stride scope, use the **daisyUI tokens** (`bg-base-100`, `text-base-content`,
  `border-base-300`) — the `var(--*)` tokens are undefined out there.
- **Match elevation, not just "a surface."** Page canvas = `--bg` / `bg-base-200`;
  raised card = `--surface` / `bg-base-100`; recessed well or column = sunken /
  `bg-base-300`; a nested surface that must sit *above* a card = `--surface-2`.
  A surface that is one tier too light reads as a "bright box" in dark — the
  exact regression D48 fixed.
- When an element needs a **different dark elevation without changing light**,
  use a `dark:` variant of the daisyUI tier (e.g. `bg-base-100 dark:bg-base-200`)
  — the base classes are theme-coupled, so a bare swap would move light too.

### Token mapping (the substitutions that come up most)

| Hardcoded class | Replace with |
|---|---|
| `text-gray-900` | `text-base-content` (daisyUI) or `var(--ink)` (Stride) |
| `text-gray-600` | `var(--ink-2)` — **not** `text-base-content opacity-70`, see [opacity on text](#known-contrast-limitation-opacity-on-text-d213) |
| `text-gray-500` | `var(--ink-3)` |
| `text-gray-400` | `var(--ink-4)` |
| `bg-white` | `bg-base-100` or `var(--surface)` |
| `bg-gray-50` | `bg-base-200` or `var(--surface-2)` |
| `bg-gray-100` | `bg-base-300` or `var(--surface-sunken)` |
| `border-gray-200` | `border-base-300` or `var(--line)` |
| `border-gray-300` | `var(--line-strong)`, or `var(--line-input)` on an `<input>`, `<select>` or `<textarea>` |
| `text-error` on **text** (validation messages) | `text-[var(--color-error-ink)]`. `--color-error` is a fill colour and reads at only about 4.2–4.5:1 as text |

Placeholder text uses `--color-placeholder-ink`, applied globally to
`input::placeholder` and `textarea::placeholder` in `assets/css/app.css`. It
replaces Tailwind's preflight default of 50% of `currentColor`, which is an
opacity on text in all but name. Both inks are defined in the daisyUI theme
blocks and gated by `mix dark_mode.contrast` against `--color-base-100/200/300`.

Destructive buttons (`btn-error`, such as the Delete buttons in the site-admin
screens) fill with `--color-error-fill`, not daisyUI's `--color-error`. The
daisyUI pair puts `--color-error-content` on `--color-error` at only about
4.1:1, under AA for a 12px label. The darker fill measures about 5.1:1 in both
themes, and `mix dark_mode.contrast` gates that pair. The `.btn-error` rule in
`assets/css/app.css` also points the button's focus ring at
`--color-error-ink`, which stays visible on the dark surfaces.

Success badges (`badge-success`, such as the confirmed badge on `/admin/users`
and the "On for everyone" state on `/admin/feature-flags`) draw their label in
`--color-success-content` on `--color-success`. daisyUI's near-white label
measured only 2.3:1 in the light theme and 3.5:1 in the dark one, so both
themes use a deep teal ink instead, about 7.5:1 and 5.1:1.
`mix dark_mode.contrast` gates that pair.

### Composite gradient tokens

For the two surfaces that previously hardcoded a multi-stop gradient inline
(theme-blind), use these paired tokens instead. Each is defined in both the
light scope block and the `:where([data-theme="dark"])` override block, so a
single `var()` reference flips with the theme.

| Token | Used by | Notes |
|---|---|---|
| `var(--banner-gradient)` | Board announcement / "Important Message" banner background | Warm beige/cream sweep in light; low-lightness (~24-26% L) orange/amber/violet sweep in dark |
| `var(--banner-border)` | Same banner's outer border | `oklch(85% …)` light, `oklch(40% …)` dark — keep the orange left-accent (`var(--stride-orange)`) separate |
| `var(--loading-bar-gradient)` | Top page-loading progress bar | Brand orange→violet→orange; brand accents are identical across themes |

### The scrim token

`var(--scrim)` is the translucent shade the mobile design draws behind a sheet
or dialog: `oklch(18.34% 0.0068 78.14 / 0.36)` in light (the design's
`rgba(20,18,15,.36)`) and `oklch(0% 0 0 / 0.6)` in dark (`rgba(0,0,0,.6)`).
It is written in oklch so `mix mobile.tokens` carries it, with its alpha, to
the iOS colour catalog and the Android `scrim` role. It shades what is behind
a surface and never holds text, so `mix dark_mode.contrast` has no pair for
it.

## Scope rules

- **`.stride-screen`** wraps every authenticated LiveView via
  `lib/kanban_web/components/layouts.ex`. Children should prefer Stride
  custom tokens (`var(--ink)`, `var(--surface)`).
- **`.stride-marketing`** wraps marketing pages via
  `lib/kanban_web/components/layouts/marketing.html.heex`. Same token
  vocabulary as `.stride-screen`.
- **Auth pages** render inside `auth_frame/1`
  (`lib/kanban_web/components/auth_frame.ex`), which uses the Stride tokens and
  follows the active theme like any other app page. There is no light-locked
  auth sub-scope: the `[data-auth-frame]` rule in `assets/css/app.css` only
  raises form controls to a 44px touch target below 768px.
- Components rendered outside any of these scopes (rare, but it happens for
  some isolated form components) should use daisyUI tokens (`bg-base-100`,
  `text-base-content`), not Stride custom tokens — the Stride tokens are
  undefined outside the scoped selectors and will fall back to inherited
  values.

## Prohibited patterns

`mix dark_mode.scan` fails on any of the following found in `lib/kanban_web/`:

1. **Hardcoded Tailwind grey/white classes** — `text-gray-*`, `bg-gray-*`,
   `border-gray-*`, `bg-white`, `text-white`, `text-black`, `bg-black`. These
   resolve to fixed RGB values that do not flip with `data-theme`.
2. **Colored Tailwind numbered-palette utilities** — any of
   `text-/bg-/border-/from-/via-/to-/ring-/fill-/stroke-/divide-/outline-`
   paired with a numbered palette colour: `bg-yellow-100`, `text-red-600`,
   `border-indigo-200`, `ring-zinc-700`, and gradient utilities like
   `from-blue-500 via-purple-500 to-pink-500`. The palette families are
   `red orange amber yellow lime green emerald teal cyan sky blue indigo
   violet purple fuchsia pink rose slate gray zinc neutral stone`. All are
   theme-blind. Replace with daisyUI semantic tokens (`bg-base-200`,
   `text-primary`, `bg-success/30`) or the Stride `--st-*` / `--stride-*`
   tokens via arbitrary-value classes (`bg-[var(--st-done-soft)]`,
   `text-[var(--st-blocked)]`). daisyUI semantic names (`base`, `primary`,
   `secondary`, `accent`, `neutral`, `info`, `success`, `warning`, `error`)
   are NOT flagged — they are theme-aware.
3. **Arbitrary-value colour brackets** — `bg-[#fff]`, `text-[#000]`,
   `from-[#abc123]`. Hardcoded hex smuggled through Tailwind's arbitrary-value
   syntax. (Token references like `bg-[var(--st-done-soft)]` are fine.)
4. **Inline hex color literals** in `style` attributes — `style="color: #fff"`,
   `style={"background: #1a1a1a"}` (both the `style="..."` string-literal and
   the single-line `style={"..."}` expression form). Hex values are theme-blind.
5. **Inline `oklch()` literals** in `style` attributes — `style="background:
   oklch(98% 0 0)"`, `style={"background: oklch(97% 0.05 60)"}`. These are
   theme-blind unless wrapped in a variable that switches.

The scanner intentionally **does not** scan:

- `assets/css/*` — CSS files legitimately use `oklch()` and hex to *define*
  tokens.
- `docs/*` — docs reference forbidden patterns as examples.
- Test files (`*_test.exs`, files under `test/`).

### Known scanner limitations

W938 closed the multi-line blind spot: raw `oklch()` / hex literals on the
continuation lines of a multi-line **`style={[ ... ]}` list** are now flagged,
in addition to the `style="..."` and single-line `style={"..."}` forms. A
`var(--token, oklch(...))` fallback is exempt (the `var(...)` is stripped before
the raw-color check), so legitimate fallbacks do not false-positive.

These limitations remain:

- Bare `oklch()` / hex literals **outside** any `style=` attribute are not
  flagged. Flagging them broadly would false-positive on legitimate
  `var(--token, oklch(...))` fallbacks and on intentional fixed-palette
  components (e.g. generated avatar palettes, HTML emails, the metrics PDF
  export).
- `assets/css/app.css` is **not** scanned. It legitimately *defines* the oklch
  tokens, so a literal scan there is meaningless — the objective legibility of
  those values is measured by `mix dark_mode.contrast` instead.
- Two narrow line-based edge cases remain (both allow-listable and effectively
  absent in practice): a `var()` fallback whose colour argument itself wraps a
  nested function (e.g. `var(--ink, oklch(calc(…) …))`) is only partially
  stripped and can false-positive, and a CSS value literally containing `]}`
  ends the style-list scan one line early.
- The `style="..."` and `style={"..."}` checks look at one line at a time and
  only at double-quoted values. A hex or `oklch()` literal on the continuation
  line of a multi-line `style="..."` string or `style={"..."}` expression, or in
  a single-quoted `style='...'` attribute, is not flagged. Keep those values on
  one line in double quotes so the scan can see them.
- Rule 2 matches a palette name only directly after the prefix, so side and
  axis utilities such as `border-l-red-500`, `border-t-gray-200` and
  `border-x-blue-500` are not flagged. They are just as theme-blind; use a token
  instead.

When adding a multi-line inline gradient, prefer a composite gradient token (see
the **Composite gradient tokens** table); if a fixed-palette literal is genuinely
intentional (like the generated avatar palette), allow-list it with a real
reason.

### Known contrast limitation: opacity on text (D213)

`mix dark_mode.contrast` reads **only** `assets/css/app.css`. It measures token
*pairs* as declared and never looks at markup, so it cannot see an `opacity`
applied at the point of use. Layering one onto a text token therefore produces a
**green scanner and a green contrast run while the rendered pixels fail** — a
third way to be theme-correct in vocabulary and wrong in values, alongside the
two the **Definition of done** already names.

D213 was exactly this: the targets-strip estimate used `var(--ink-3)` (5.51:1 on
`--surface` in light, comfortably passing) and then `opacity: 0.75`, compositing
to **3.26:1** for 10.5px text — under the 4.5:1 floor `--ink-3` carries. Dark
mode passed throughout, because a light foreground composited toward a dark
surface loses far less.

**The rule: do not use `opacity` to de-emphasize text.** Reach for a quieter
token instead — that is what the ink ladder is for, and only a token can be
measured. `--ink-4` is the quiet/incidental ink and is gated at 3.0:1, so it is
the right choice for genuinely incidental text; anything a user actually reads
belongs on `--ink-3` or above at full opacity. Carry emphasis differences with
italic, weight, size, or a label, all of which cost no contrast.

This applies equally to the daisyUI vocabulary. `text-base-content opacity-70`
was previously offered in the token-mapping table above as an equivalent of
`var(--ink-2)`; it is not equivalent, because only the token is measured, so
that row now names the token alone.

Opacity on non-text (backdrops, dividers, hover and focus states, disabled
affordances, progress fills, icons, SVG chart fills) is unaffected by this rule.

#### What D214 measured, and where the line was drawn

D214 measured the custom-token opacity-on-text sites named in its own scope and
removed the opacity from all five components that had one: `agent_roster_card.ex` (removed since),
`task_card.ex`, `integration_points_section.ex`, `explorer_result_section.ex`,
and `technical_details_section.ex`. Three were
genuinely under floor in **light** mode — `task_card` at 3.99:1, the four
`integration_points` labels at 4.16:1, and the `explorer_result` duration at
4.00:1 — while every one of them passed in dark. `technical_details_section`
measures the same 4.16:1 as `integration_points` (identical token, alpha and
panel); the `explorer_result` reason and summary were the two that already
cleared, at 4.93:1 light / 6.05:1 dark, and lost their opacity anyway so the
component reads consistently. That asymmetry is the rule of
thumb worth remembering: a dark foreground composited toward a white surface
loses far more contrast than a light foreground toward a dark one, so **light
mode is where opacity-on-text fails first.**

`agent_roster_card` was fixed even though it measured 4.82:1 and cleared its
floor, because the pair it dimmed (`--st-doing` on `--st-doing-soft`) is one the
contrast gate actively reports as passing at 6.70:1. A usage that makes a green
gate reading wrong is worse than one the gate never claimed to cover.

The daisyUI `text-base-content opacity-NN` family was measured and **left as
is** — the in-app sites range 4.55–8.10:1 and the seven in `nav_components.ex`
measure 8.72:1 light / 10.81:1 dark, so all clear their floor in both themes.
That is because `--color-base-content` starts from a much higher raw ratio
(16.74:1 light) than the custom ink tokens. It is not sanctioned, just not
broken; prefer a token in new code.

**This sweep was scoped, not exhaustive.** D214 covered the sites its own
description named. Roughly 140 further `text-base-content opacity-NN` usages
remain across the marketing and legal pages, and more across in-app sections
(`workflow_steps_section`, `actual_vs_estimated_section`, `checklist_section`,
`child_tasks_section`, `history_section`, `dependencies_section`, and several
form and admin templates). They are the same daisyUI shape measured above and so
are very likely to clear their floor for the same reason, but **they were not
individually measured** — do not read this section as a clean bill of health for
them.

One custom-token site is also outside this sweep and unmeasured:
`lib/kanban_web/live/board_live/show.html.heex` puts `opacity: 0.55` on a whole
revoked-API-token row, whose descendants carry `var(--ink)` and `var(--ink-3)` at 11.5px. It is
arguably an inactive-state affordance rather than de-emphasized text, which is
why D214 left it, but at that alpha the `--ink-3` child would land well below the
sites this task fixed. It is a genuine open question, not a considered pass.

**No automated guard was added, deliberately.** `contrast` owns the ratio math
but reads only `app.css` and never markup; `scan` reads markup but has no notion
of what colour the text is — and in the parent/child cases (`agent_roster_card`,
`task_card`) the colour is not even on the element carrying the opacity, so a
line-based rule cannot resolve it. A regex could catch only the same-element and
same-class shapes, and could never assert a ratio, so it would report green on
exactly the cases that motivated this rule. Teaching `contrast` to parse HEEx
would give it a second responsibility and a template-resolution problem for one
class of bug. The rule above plus review is the stopping point until something
cheaper appears.

## Allow-listing

Some violations are legitimate (brand markers, fixed-contrast overlays). To
allow-list a specific line, place a `dark-mode-ignore: <reason>` comment on
the violating line or as close above it as you can. The scanner accepts a
marker on the violating line or on any of the 10 lines above it, because HEEx
often spreads one tag, its attributes and its class or style value across many
lines. A marker therefore also covers every other violation in the 10 lines
below it, so keep it next to the line it excuses.

The scanner only looks for the text `dark-mode-ignore` on those lines, so any
comment shape works. These are the usual ones:

```elixir
# dark-mode-ignore: <reason>             ← Elixir (.ex files)
<%# dark-mode-ignore: <reason> %>        ← EEx (.eex files)
<!-- dark-mode-ignore: <reason> -->      ← HTML comment (.heex files)
<%!-- dark-mode-ignore: <reason> --%>    ← HEEx comment (.heex files)
```

The scanner does not check the reason; reviewers do. `<reason>` must be a
short explanation (one short sentence). Avoid "TODO" or "FIXME" without a
tracking task — if a violation needs follow-up, link the task identifier:

```heex
<!-- dark-mode-ignore: TODO W903 — translucent overlay needs dark-mode variant -->
```

## Definition of done

Dark mode for a change is **done** only when ALL THREE hold — not just the first:

1. **`mix dark_mode.scan` passes** — no theme-blind patterns (you used tokens).
2. **`mix dark_mode.contrast` passes** — the tokens you used are objectively
   legible: every canonical text-on-surface, border, status, brand, and daisyUI
   pair clears its threshold in BOTH light and dark (run `--enforce` for a
   non-zero exit on any failure). Scanner-green with contrast-red means you used
   the right *vocabulary* but the wrong *values* — that is still broken.
3. **A human verified both themes visually** — toggle light AND dark (and try
   OS-dark with the in-app theme on "system") and confirm the changed surfaces
   read coherently: correct elevation, visible borders, legible text, on-palette
   accents. The contrast task cannot catch layout/elevation mistakes — a
   correctly-*colored* surface placed at the wrong elevation tier still looks
   wrong (the "bright box" class of bug).

"The scanner passed" is **necessary but not sufficient**. Treating it as
sufficient is what shipped the illegible dark mode this contract now guards
against.

## Verification process

When adding or changing user-visible UI:

1. Run `mix dark_mode.scan` **and** `mix dark_mode.contrast` locally before
   committing (both run in `mix precommit`, the contrast validator with
   `--enforce`).
2. Toggle `data-theme="dark"` in DevTools and inspect the changed surface; also
   confirm light is unchanged.
3. Read the `mix dark_mode.contrast` report for the pairs your change touches;
   for any new token pair, confirm it clears AA (text, ≥ 4.5:1) / the graphical
   floor (≥ 3:1) / the border floor (≥ 1.5:1) in both themes.
4. For form controls, confirm inputs, labels, placeholders, and focus rings
   are all visible in dark mode.

The longer "Dark Mode Verification Guidelines" runbook in the repository's
`AGENTS.md` (under that exact heading, and included by `CLAUDE.md`) covers the
manual flow including browser-eval snippets.

## See also

- `assets/css/app.css` — token definitions and the dark variant
- `lib/kanban_web/components/layouts.ex` — `.stride-screen` wrapper
- `lib/kanban_web/components/layouts/marketing.html.heex` — `.stride-marketing` wrapper
- `lib/mix/tasks/dark_mode/scan.ex` — the pattern scanner implementation
- `test/mix/tasks/dark_mode/scan_test.exs` — scanner unit tests
- `lib/mix/tasks/dark_mode/contrast.ex` — the WCAG contrast validator
- `test/mix/tasks/dark_mode/contrast_test.exs` — contrast validator tests
