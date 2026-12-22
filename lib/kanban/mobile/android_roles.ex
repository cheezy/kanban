defmodule Kanban.Mobile.AndroidRoles do
  @moduledoc """
  Which Stride token each Material 3 colour role and type slot is on Android
  (W2830). `Kanban.Mobile.AndroidDesignSystem` writes the app's colour schemes
  and type scale from these two tables, so a Material component is drawn in
  Stride's colours and type without a screen naming either.

  The colour roles follow the Android layer of the Stride Mobile 1.0 design
  (`[data-platform="android"]` in its `stride-mobile.css`):

    * `primary` is `--stride-orange-ink`, the colour of a text button, a focused
      field, a selected tab and a switch that is on, as the iOS app's tint is.
      The design's main button is ink with surface text, which no role gives:
      a screen passes it `StrideButtonDefaults.mainColors()`.
    * `primaryContainer` and `secondaryContainer` are `--stride-orange-soft`
      with `--stride-orange-ink` on them: the action button and the selected
      destination of the navigation bar.
    * `surface` and `background` are `--bg`, the page. The `--surface` token is
      the lower containers (a sheet, a card), `--surface-2` the middle ones (the
      navigation bar) and `--surface-sunken` the highest, the well of a switch
      that is off. In the dark theme that well is darker than the page, as it is
      on the web, where Material's own dark scheme would make it lighter.
    * `surfaceTint` is the page's own colour, so tonal elevation mixes in no
      colour that is not a token.
    * `outline` is `--line-input`, which reaches 3:1 on every surface as a
      form-control border must, and `outlineVariant` is `--line`, a divider.
    * `inverseSurface` is ink with surface text and action, the design's toast.
    * `scrim` is `--scrim`, the shade behind a sheet, which carries its own
      alpha (36% in light, 60% in dark). Material draws its scrim role at 32%,
      so a sheet passes it as its `scrimColor`.
    * The `…Fixed` roles are their containers: Stride has no colour that stays
      the same in both themes.

  The type slots hold only `text_style` tokens. Material has fifteen slots and
  Stride nine styles, so several slots share a style; `code` and `label`, the
  two in Geist Mono, are read from `StrideTextStyles` and fill no slot.

  Three slots are their text style at the weight the design draws that
  component in, as the iOS app's button style draws `body` at medium:
  `labelLarge`, a button's text (`.btn`, 15 px at 500), `labelMedium`, a
  navigation bar's label (`.m3-dest`, 12 px at 500) and `titleLarge`, the top
  bar's and a sheet's title (`.m3-topbar .ttl`, 22 px at 500). A slot whose
  component the design draws at another size, line height or letter spacing
  than its text style takes the design's value too: the navigation label is
  `footnote` at 12 sp, where `footnote` is 13, and the title is `title` at
  the 1.45 line height it inherits from `.app` and -0.01 em, where `title` is
  1.2 and -0.02 em. Every other value stays the token's.

  A component the design draws in a size or weight that no slot gives gets a
  style of its own in `StrideTextStyles`, a text style changed the way a slot
  is, so a screen never writes a size or a weight (W2836).

  ## What the theme does not give

  A theme gives a component its role's colour and its slot's style, not every
  value the design draws. The screen, or the `core:designsystem` composable,
  that first builds a component reads its rule in the design's
  `stride-mobile.css` and passes the design's value.
  """

  @typedoc "A token's name, or one name for each theme."
  @type tokens :: String.t() | %{String.t() => String.t()}

  @color_roles [
    {"primary", "stride-orange-ink"},
    {"onPrimary", "surface"},
    {"primaryContainer", "stride-orange-soft"},
    {"onPrimaryContainer", "stride-orange-ink"},
    {"inversePrimary", "surface"},
    {"secondary", "ink-2"},
    {"onSecondary", "surface"},
    {"secondaryContainer", "stride-orange-soft"},
    {"onSecondaryContainer", "stride-orange-ink"},
    {"tertiary", "stride-violet-ink"},
    {"onTertiary", "surface"},
    {"tertiaryContainer", "stride-violet-soft"},
    {"onTertiaryContainer", "stride-violet-ink"},
    {"background", "bg"},
    {"onBackground", "ink"},
    {"surface", "bg"},
    {"onSurface", "ink"},
    {"surfaceVariant", "surface-2"},
    {"onSurfaceVariant", "ink-2"},
    {"surfaceTint", "bg"},
    {"inverseSurface", "ink"},
    {"inverseOnSurface", "surface"},
    {"error", "st-blocked"},
    {"onError", "surface"},
    {"errorContainer", "st-blocked-soft"},
    {"onErrorContainer", "st-blocked"},
    {"outline", "line-input"},
    {"outlineVariant", "line"},
    {"scrim", "scrim"},
    {"surfaceBright", %{"light" => "surface", "dark" => "surface-2"}},
    {"surfaceDim", "surface-sunken"},
    {"surfaceContainer", "surface-2"},
    {"surfaceContainerHigh", "surface-2"},
    {"surfaceContainerHighest", "surface-sunken"},
    {"surfaceContainerLow", "surface"},
    {"surfaceContainerLowest", "surface"},
    {"primaryFixed", "stride-orange-soft"},
    {"primaryFixedDim", "stride-orange-soft"},
    {"onPrimaryFixed", "stride-orange-ink"},
    {"onPrimaryFixedVariant", "stride-orange-ink"},
    {"secondaryFixed", "stride-orange-soft"},
    {"secondaryFixedDim", "stride-orange-soft"},
    {"onSecondaryFixed", "stride-orange-ink"},
    {"onSecondaryFixedVariant", "stride-orange-ink"},
    {"tertiaryFixed", "stride-violet-soft"},
    {"tertiaryFixedDim", "stride-violet-soft"},
    {"onTertiaryFixed", "stride-violet-ink"},
    {"onTertiaryFixedVariant", "stride-violet-ink"}
  ]

  @type_slots [
    {"displayLarge", "large-title"},
    {"displayMedium", "large-title"},
    {"displaySmall", "large-title"},
    {"headlineLarge", "large-title"},
    {"headlineMedium", "title"},
    {"headlineSmall", "title"},
    {"titleLarge", "title"},
    {"titleMedium", "headline"},
    {"titleSmall", "callout"},
    {"bodyLarge", "body"},
    {"bodyMedium", "subheadline"},
    {"bodySmall", "footnote"},
    {"labelLarge", "body"},
    {"labelMedium", "footnote"},
    {"labelSmall", "footnote"}
  ]

  @slot_weights %{"titleLarge" => 500, "labelLarge" => 500, "labelMedium" => 500}

  @slot_sizes %{"labelMedium" => 12}

  @slot_line_heights %{"titleLarge" => 1.45}

  @slot_letter_spacings %{"titleLarge" => -0.01}

  # The Now screen's (W2836): `.live`, a `.seg` chip, `.btn-small`, a card's
  # 13.5 px `.quote` and `.meta`, the hook's mono quote, which inherits the
  # line height and letter spacing of `.app`, and the Ready card's 14.5 px line.
  # Its Reply and attempt sheets' (W2837): the task's 15.5 px title, a `.field`
  # label, the `.btn-text` label and the attempt's 13 px mono values.
  # The tablet Review queue's (W2838): the 24 px bold title above its column,
  # which inherits `.tab-app`'s 1.45 line height, a `.rq` row's 14 px title at
  # 500, its `.chip` file count at 500 and its 12 px `.meta` size note.
  # The Review screen's (W2839): a `.notice` title at 600, the files list's
  # 11 px `.flagchip` at 600 and the header's `.pill` at 600, which the
  # shared TonePill now draws for a feature too.
  # A `.verdict` pill's 10.5 px mono capitals at 600 (W2838).
  # The diff screen's (W2840): its top bar's 18 px mono `.ttl` at 500, which
  # inherits `.app`'s 1.45 line height, and a `.ln.note`'s 13 px sans at line
  # height 1.4, as its notes, empty text and capped notice draw it.
  # The Boards screen's (W2846): the picker's 12 px mono initials at 700,
  # which StrideFonts.GeistMono now declares, a card's 15 px
  # `.ttitle` at 500 and line height 1.3, and the board menu's 12.5 px
  # `.mhead` and 16 px `.mrow`.
  # The Boards goal card's (W3039): its 12 px mono `.code` at 600 and its
  # 13 px `.gt` title at 600.
  # The Targets list's (W2850): a row's 15 px name at 600, its 12.5 px meta
  # line, and a status tile's 20 px count at line height 1.1 and its 11.5 px
  # label.
  # The Goal screen's (W2852): a task's 14.5 px `.ttitle` at 500 and line
  # height 1.3.
  # The review workspace's (W2861): a `.kbd` key cap's 11 px mono at line
  # height 1.2, which inherits the letter spacing of `.tab-app`.
  @component_styles [
    {"live", "footnote", %{"size" => 12, "weight" => 600}},
    {"segment", "footnote", %{"weight" => 500}},
    {"segmentCount", "code",
     %{"size" => 11, "weight" => 500, "line_height" => 1.45, "letter_spacing" => -0.005}},
    {"buttonSmall", "subheadline", %{"weight" => 500}},
    {"detail", "subheadline", %{"size" => 13.5}},
    {"detailMono", "code", %{"size" => 12.5, "line_height" => 1.45, "letter_spacing" => -0.005}},
    {"cardBody", "body", %{"size" => 14.5}},
    {"sheetTaskTitle", "body", %{"size" => 15.5}},
    {"fieldLabel", "footnote", %{"weight" => 500}},
    {"buttonText", "body", %{"weight" => 600}},
    {"valueMono", "code", %{"size" => 13, "line_height" => 1.45, "letter_spacing" => -0.005}},
    {"paneTitle", "title",
     %{"size" => 24, "weight" => 700, "line_height" => 1.45, "letter_spacing" => -0.025}},
    {"queueRowTitle", "subheadline", %{"weight" => 500}},
    {"chip", "footnote", %{"size" => 11.5, "weight" => 500}},
    {"rowNote", "footnote", %{"size" => 12}},
    {"noticeTitle", "subheadline", %{"weight" => 600}},
    {"flagChip", "footnote", %{"size" => 11, "weight" => 600}},
    {"pill", "footnote", %{"size" => 11.5, "weight" => 600}},
    {"verdict", "label", %{"size" => 10.5, "weight" => 600}},
    {"fileTitle", "code", %{"size" => 18, "weight" => 500, "line_height" => 1.45}},
    {"diffNote", "footnote", %{"line_height" => 1.4}},
    {"boardBadge", "code", %{"weight" => 700}},
    {"cardTitle", "body", %{"weight" => 500, "line_height" => 1.3}},
    {"menuHeading", "footnote", %{"size" => 12.5}},
    {"menuRow", "body", %{"size" => 16}},
    {"goalCode", "code", %{"weight" => 600}},
    {"goalTitle", "footnote", %{"weight" => 600}},
    {"targetName", "body", %{"weight" => 600}},
    {"targetMeta", "footnote", %{"size" => 12.5}},
    {"tileCount", "title", %{"size" => 20, "line_height" => 1.1}},
    {"tileLabel", "footnote", %{"size" => 11.5}},
    {"goalTaskTitle", "body", %{"size" => 14.5, "weight" => 500, "line_height" => 1.3}},
    {"keyCap", "code", %{"size" => 11, "line_height" => 1.2, "letter_spacing" => -0.005}}
  ]

  @doc "Every Material 3 colour role with the colour token it is, in Material's own order."
  @spec color_roles() :: [{String.t(), tokens()}]
  def color_roles, do: @color_roles

  @doc "Every Material 3 type slot with the `text_style` token it is, in Material's own order."
  @spec type_slots() :: [{String.t(), String.t()}]
  def type_slots, do: @type_slots

  @doc """
  The CSS weight of each type slot the design draws at another weight than its
  text style; every other slot keeps its style's own.
  """
  @spec slot_weights() :: %{String.t() => 400 | 500 | 600 | 700}
  def slot_weights, do: @slot_weights

  @doc """
  The size in sp of each type slot the design draws at another size than its
  text style; every other slot keeps its style's own.
  """
  @spec slot_sizes() :: %{String.t() => pos_integer()}
  def slot_sizes, do: @slot_sizes

  @doc """
  The line height, as a share of the size, of each type slot the design draws
  at another line height than its text style; every other slot keeps its
  style's own.
  """
  @spec slot_line_heights() :: %{String.t() => float()}
  def slot_line_heights, do: @slot_line_heights

  @doc """
  The letter spacing in em of each type slot the design draws at another
  letter spacing than its text style; every other slot keeps its style's own.
  """
  @spec slot_letter_spacings() :: %{String.t() => float()}
  def slot_letter_spacings, do: @slot_letter_spacings

  @doc """
  The styles of the components the design draws at a size or weight no type
  slot gives, as `{Kotlin name, text style, changes}`, where the changes are
  the `"size"` in sp, the CSS `"weight"`, the `"line_height"` as a share of the
  size and the `"letter_spacing"` in em that differ from the text style.
  """
  @spec component_styles() :: [{String.t(), String.t(), %{String.t() => number()}}]
  def component_styles, do: @component_styles

  @doc """
  The token a role is in a theme, `"light"` or `"dark"`: the role's one token,
  or the one it names for that theme.
  """
  @spec token(tokens(), String.t()) :: String.t()
  def token(token, theme) when is_binary(token) and theme in ["light", "dark"], do: token
  def token(%{} = tokens, theme) when theme in ["light", "dark"], do: Map.fetch!(tokens, theme)
end
