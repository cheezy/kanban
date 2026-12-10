defmodule Kanban.Mobile.AndroidDesignSystem do
  @moduledoc """
  Builds the Android app's Compose theme from the token map that
  `Kanban.Mobile.Tokens.build!/1` makes (W2830). `mix mobile.tokens` writes it
  beside `mobile/shared/tokens/tokens.json`, so the app's colours and type come
  from the same tokens as the web's `.stride-screen` palette and the iOS app.

  ## Output

  One Kotlin file, `DesignTokens.kt` in `core:designsystem`, which holds:

    * `StrideColors`: every colour token as a property, named as the token is
      in camel case, so `ink-2` is `ink2` and `st-done-soft` is `stDoneSoft`.
      `StrideColors.Light` and `StrideColors.Dark` hold the two themes' values,
      for `StrideTheme` alone: only core:designsystem can make a `StrideColors`
      or read a theme's.
      Compose reads a colour as `0xAARRGGBB`, so an eight-digit hex's alpha,
      which CSS writes last, comes first.
    * `StrideLightColorScheme` and `StrideDarkColorScheme`: Material's colour
      scheme with every role drawn from a token, as `Kanban.Mobile.AndroidRoles`
      maps them. No role keeps a Material default and none is a dynamic colour.
    * `StrideTextStyles`: every `text_style` token as a `TextStyle` in Geist or
      Geist Mono, its size in `sp`, so it follows the reader's font scale, and
      its line height and letter spacing in `em`, as the tokens give them. Each
      keeps its whole line height on a first and a last line, as CSS does. A
      `TextStyle` cannot say that its text is in capitals, so `capitals` names
      the styles that are.
    * `StrideTypography`: Material's type scale, each slot drawn from one of
      those text styles, with the size, weight, line height and letter spacing
      `Kanban.Mobile.AndroidRoles` gives a slot the design draws at another
      value than its style.
    * `StrideRadius`: the `--r-*` radii in dp, so `--r-lg` is `StrideRadius.lg`.

  `render!/1` returns the file as a map from its path, relative to the project
  root, to its content. `test/kanban/mobile/android_design_system_test.exs`
  fails while the committed file is stale. Refresh it with
  `MIX_ENV=test mix mobile.tokens`, and never edit it by hand.
  """

  alias Kanban.Mobile.AndroidRoles
  alias Kanban.Mobile.IosDesignSystem

  @kotlin_path "mobile/android/core/designsystem/src/main/kotlin/com/stridelikeaboss/core/designsystem/DesignTokens.kt"

  # A token name: lower-case letters and digits joined by single hyphens.
  @token_name_re ~r/^[a-z0-9]+(-[a-z0-9]+)*$/
  @kotlin_name_re ~r/^[a-z][A-Za-z0-9]*$/
  @style_name_re ~r/^[a-z]+(-[a-z]+)*$/
  @radius_name_re ~r/^[a-z][a-z0-9]*$/
  @hex_re ~r/^#([0-9a-f]{6})([0-9a-f]{2})?$/

  # Kotlin's hard keywords, and the members the generated types add of their own.
  @reserved ~w(as break class continue do else false for fun if in interface is null object
               package return super this throw true try typealias typeof val var when while
               byToken capitals lineBox)

  # The families `StrideFonts` bundles, by the first family of a font stack.
  @families %{"Geist" => "StrideFonts.Geist", "Geist Mono" => "StrideFonts.GeistMono"}

  # The weights each family declares in StrideFonts.kt. Compose draws another
  # weight as the nearest one made bold by the renderer, not as the font's own.
  @font_weights %{
    "StrideFonts.Geist" => [400, 500, 600, 700],
    "StrideFonts.GeistMono" => [400, 500]
  }
  @weights %{
    400 => "FontWeight.Normal",
    500 => "FontWeight.Medium",
    600 => "FontWeight.SemiBold",
    700 => "FontWeight.Bold"
  }

  @doc "The generated Kotlin file, relative to the project root."
  @spec kotlin_path() :: String.t()
  def kotlin_path, do: @kotlin_path

  @doc """
  The CSS weights each font family of `StrideFonts` declares, by the family's
  Kotlin name. A text style or a type slot in another weight is refused.
  """
  @spec font_weights() :: %{String.t() => [400 | 500 | 600 | 700]}
  def font_weights, do: @font_weights

  @doc """
  Renders the file from the token map. Raises `ArgumentError` when the themes
  do not hold the same colours, a colour's name is not a token name or has no
  Kotlin name of its own, a colour is not a hex value, a Material role or type
  slot names a token the map lacks, a text style has a name, family or weight
  the app cannot use, a radius has no Kotlin name, or the dark theme changes a
  font, a radius or a text style, which the app draws the same in both themes.
  """
  @spec render!(map()) :: %{String.t() => String.t()}
  def render!(%{"themes" => %{"light" => light, "dark" => dark}}) do
    names = color_names!(light["color"], dark["color"])
    same_in_both_themes!(light, dark)
    styles = text_styles!(light)
    radii = radii!(light["radius"])

    %{@kotlin_path => kotlin(names, styles, radii, light, dark)}
  end

  # Every colour token with its Kotlin name, sorted by token.
  defp color_names!(light_colors, dark_colors) do
    same_colors!(light_colors, dark_colors)

    names =
      light_colors
      |> Map.keys()
      |> Enum.sort()
      |> Enum.map(&{&1, color_property!(&1)})

    unique_properties!(names)
    names
  end

  defp same_colors!(light_colors, dark_colors) do
    light_only = Map.keys(light_colors) -- Map.keys(dark_colors)
    dark_only = Map.keys(dark_colors) -- Map.keys(light_colors)

    case {Enum.sort(light_only), Enum.sort(dark_only)} do
      {[], []} -> :ok
      {[name | _], _} -> raise ArgumentError, "mobile.tokens: --#{name} has no dark value"
      {[], [name | _]} -> raise ArgumentError, "mobile.tokens: --#{name} has no light value"
    end
  end

  # The file holds one type scale and one set of radii, read from the light
  # theme: a value the dark theme changed would be dropped without a word.
  defp same_in_both_themes!(light, dark) do
    groups = ["font", "radius", "text_style"]

    case Enum.flat_map(groups, &changed_tokens(&1, light[&1], dark[&1])) do
      [] ->
        :ok

      [token | _] ->
        raise ArgumentError,
              "mobile.tokens: #{token} differs in the dark theme, and Android draws one value in both"
    end
  end

  defp changed_tokens(group, light, dark) do
    label = String.replace(group, "_", " ")

    (Map.keys(light) ++ Map.keys(dark))
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.reject(&(light[&1] == dark[&1]))
    |> Enum.map(&"#{label} #{&1}")
  end

  defp color_property!(name) do
    if !Regex.match?(@token_name_re, name) do
      raise ArgumentError, "mobile.tokens: --#{inspect(name)} is not a token name"
    end

    property = camel_case(name)

    if property in @reserved or not Regex.match?(@kotlin_name_re, property) do
      raise ArgumentError, "mobile.tokens: --#{name} has no Kotlin name"
    end

    property
  end

  defp unique_properties!(names) do
    names
    |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
    |> Enum.sort()
    |> Enum.each(&unique_property!/1)
  end

  defp unique_property!({_property, [_token]}), do: :ok

  defp unique_property!({property, [first, second | _]}) do
    raise ArgumentError,
          "mobile.tokens: --#{first} and --#{second} are both #{property} in Kotlin"
  end

  defp camel_case(name) do
    [first | rest] = String.split(name, "-")
    Enum.join([first | Enum.map(rest, &String.capitalize/1)])
  end

  defp color_literal!(name, %{"hex" => hex}) do
    case Regex.run(@hex_re, hex, capture: :all_but_first) do
      [rgb] -> "Color(0xFF#{String.upcase(rgb)})"
      [rgb, alpha] -> "Color(0x#{String.upcase(alpha <> rgb)})"
      nil -> raise ArgumentError, "mobile.tokens: --#{name} #{inspect(hex)} is not a hex colour"
    end
  end

  defp theme_colors(names, colors) do
    Enum.map_join(names, ",\n", fn {token, property} ->
      "                #{property} = #{color_literal!(token, colors[token])}"
    end)
  end

  defp color_scheme(names, theme) do
    properties = Map.new(names)

    Enum.map_join(AndroidRoles.color_roles(), ",\n", fn {role, tokens} ->
      "            #{role} = #{role_property!(role, AndroidRoles.token(tokens, theme), properties)}"
    end)
  end

  defp role_property!(role, token, properties) do
    case Map.fetch(properties, token) do
      {:ok, property} ->
        property

      :error ->
        raise ArgumentError,
              "mobile.tokens: the colour scheme's #{role} is --#{token}, which is not a colour token"
    end
  end

  # Every text style, largest first, as `{token, Kotlin name, style, family}`.
  defp text_styles!(%{"text_style" => styles, "font" => fonts}) do
    styles
    |> Enum.sort_by(fn {name, style} -> {-style["size_pt"], name} end)
    |> Enum.map(&text_style!(&1, fonts))
  end

  defp text_style!({name, style}, fonts) do
    {name, style_name!(name), style, style_family!(name, style["family"], fonts)}
  end

  defp style_name!(name) do
    property = camel_case(name)

    if property in @reserved or not Regex.match?(@style_name_re, name) do
      raise ArgumentError, "mobile.tokens: text style #{inspect(name)} has no Kotlin name"
    end

    property
  end

  defp style_family!(name, token, fonts) when token in ["font-sans", "font-mono"] do
    family = IosDesignSystem.first_family!(token, fonts[token])

    case Map.fetch(@families, family) do
      {:ok, kotlin} ->
        kotlin

      :error ->
        raise ArgumentError,
              "mobile.tokens: text style #{name} is in #{inspect(family)}, which the Android app does not bundle"
    end
  end

  defp style_family!(name, token, _fonts) do
    raise ArgumentError,
          "mobile.tokens: text style #{name} is in #{inspect(token)}, not font-sans or font-mono"
  end

  # `subject` says whose weight it is, a text style or a type slot, and `family`
  # is the Kotlin name of the family it is drawn in.
  defp weight!(subject, weight, family) do
    declared = Map.fetch!(@font_weights, family)

    if weight not in declared do
      {last, others} = List.pop_at(declared, -1)

      raise ArgumentError,
            "mobile.tokens: #{subject} has weight #{inspect(weight)}, not #{Enum.join(others, ", ")} or #{last}"
    end

    Map.fetch!(@weights, weight)
  end

  defp text_style_values(styles) do
    Enum.map_join(styles, "\n\n", fn {name, property, style, family} ->
      """
          public val #{property}: TextStyle =
              TextStyle(
                  fontFamily = #{family},
                  fontWeight = #{weight!("text style #{name}", style["weight"], family)},
                  fontSize = #{number(style["size_pt"])}.sp,
                  lineHeight = #{number(style["line_height"])}.em,
                  letterSpacing = #{number(style["letter_spacing_em"])}.em,
                  lineHeightStyle = lineBox
              )\
      """
    end)
  end

  # The styles the tokens mark `uppercase`, as a Kotlin set.
  defp capitals(styles) do
    case for {_name, property, %{"uppercase" => true}, _family} <- styles, do: property do
      [] -> "emptySet()"
      properties -> "setOf(#{Enum.join(properties, ", ")})"
    end
  end

  defp styles_by_token(styles) do
    Enum.map_join(styles, ",\n", fn {name, property, _style, _family} ->
      "            \"#{name}\" to #{property}"
    end)
  end

  defp typography(styles) do
    properties =
      Map.new(styles, fn {name, property, _style, family} -> {name, {property, family}} end)

    Enum.map_join(AndroidRoles.type_slots(), ",\n", fn {slot, style} ->
      {property, family} = slot_property!(slot, style, properties)
      "            #{slot} = #{property}#{slot_copy(slot, family)}"
    end)
  end

  # What a slot the design draws at another value than its text style changes.
  defp slot_copy(slot, family) do
    [
      slot_value("fontSize", AndroidRoles.slot_sizes()[slot], "sp"),
      slot_weight(slot, AndroidRoles.slot_weights()[slot], family),
      slot_value("lineHeight", AndroidRoles.slot_line_heights()[slot], "em"),
      slot_value("letterSpacing", AndroidRoles.slot_letter_spacings()[slot], "em")
    ]
    |> Enum.reject(&is_nil/1)
    |> slot_copy()
  end

  defp slot_copy([]), do: ""
  defp slot_copy(changes), do: ".copy(#{Enum.join(changes, ", ")})"

  defp slot_value(_name, nil, _unit), do: nil
  defp slot_value(name, value, unit), do: "#{name} = #{number(value)}.#{unit}"

  defp slot_weight(_slot, nil, _family), do: nil

  defp slot_weight(slot, weight, family),
    do: "fontWeight = #{weight!("the type scale's #{slot}", weight, family)}"

  defp slot_property!(slot, style, properties) do
    case Map.fetch(properties, style) do
      {:ok, property_and_family} ->
        property_and_family

      :error ->
        raise ArgumentError,
              "mobile.tokens: the type scale's #{slot} is #{style}, which is not a text style"
    end
  end

  # Every radius, smallest first, as `{token, Kotlin name, dp}`.
  defp radii!(radius) do
    radius
    |> Enum.sort_by(fn {token, value} -> {value, token} end)
    |> Enum.map(fn {token, value} -> {token, radius_name!(token), value} end)
  end

  defp radius_name!("r-" <> name = token) do
    if name in @reserved or not Regex.match?(@radius_name_re, name) do
      raise ArgumentError, "mobile.tokens: --#{token} has no Kotlin name"
    end

    name
  end

  defp radius_name!(token) do
    raise ArgumentError, "mobile.tokens: --#{token} is not an --r-* radius"
  end

  defp radius_values(radii) do
    Enum.map_join(radii, "\n", fn {_token, name, value} ->
      "    public val #{name}: Dp = #{number(value)}.dp"
    end)
  end

  defp radii_by_token(radii) do
    Enum.map_join(radii, ",\n", fn {token, name, _value} ->
      "            \"#{token}\" to #{name}"
    end)
  end

  # A negative number is in brackets, so `.sp` and `.em` apply to all of it.
  defp number(value) when is_number(value) and value >= 0, do: to_string(value)
  defp number(value) when is_number(value), do: "(#{value})"

  defp kotlin(names, styles, radii, light, dark) do
    """
    // Generated by `mix mobile.tokens` from mobile/shared/tokens/tokens.json.
    // Never edit this file by hand: change assets/css/app.css for a colour or a
    // radius, lib/kanban/mobile/type_scale.ex for a text style or
    // lib/kanban/mobile/android_roles.ex for a Material role or a type slot's
    // size, weight, line height or letter spacing, and run the task.

    package com.stridelikeaboss.core.designsystem

    import androidx.compose.material3.ColorScheme
    import androidx.compose.material3.Typography
    import androidx.compose.runtime.Immutable
    import androidx.compose.ui.graphics.Color
    import androidx.compose.ui.text.TextStyle
    import androidx.compose.ui.text.font.FontWeight
    import androidx.compose.ui.text.style.LineHeightStyle
    import androidx.compose.ui.unit.Dp
    import androidx.compose.ui.unit.dp
    import androidx.compose.ui.unit.em
    import androidx.compose.ui.unit.sp

    /**
     * The Stride colour tokens in one theme, named as the tokens are: `--ink-2`
     * is [ink2] and `--st-done-soft` is [stDoneSoft].
     */
    @Immutable
    public class StrideColors internal constructor(
    #{Enum.map_join(names, ",\n", fn {_token, property} -> "    public val #{property}: Color" end)}
    ) {
        /** Every colour by its token's name, for the tests that hold this file to the tokens. */
        internal val byToken: Map<String, Color>
            get() =
                mapOf(
    #{Enum.map_join(names, ",\n", fn {token, property} -> "                \"#{token}\" to #{property}" end)}
                )

        // A screen reads the showing theme's colours as `StrideTheme.colors`.
        internal companion object {
            val Light: StrideColors =
                StrideColors(
    #{theme_colors(names, light["color"])}
                )

            val Dark: StrideColors =
                StrideColors(
    #{theme_colors(names, dark["color"])}
                )
        }
    }

    /** Material's colour scheme in the light theme: every role is a Stride token. */
    internal val StrideLightColorScheme: ColorScheme =
        with(StrideColors.Light) {
            ColorScheme(
    #{color_scheme(names, "light")}
            )
        }

    /** Material's colour scheme in the dark theme: every role is a Stride token. */
    internal val StrideDarkColorScheme: ColorScheme =
        with(StrideColors.Dark) {
            ColorScheme(
    #{color_scheme(names, "dark")}
            )
        }

    /**
     * The `text_style` tokens. A size is in sp, so it follows the reader's font
     * scale, and a line height and a letter spacing are shares of the size.
     */
    public object StrideTextStyles {
        // A line is as high as its line height, as in CSS and in Material's own
        // styles: Compose's default trims the first and the last line.
        private val lineBox: LineHeightStyle =
            LineHeightStyle(alignment = LineHeightStyle.Alignment.Center, trim = LineHeightStyle.Trim.None)

    #{text_style_values(styles)}

        /** The styles shown in capitals: upper-case their text in the reader's locale. */
        public val capitals: Set<TextStyle> = #{capitals(styles)}

        /** Every style by its token's name, for the tests that hold this file to the tokens. */
        internal val byToken: Map<String, TextStyle> =
            mapOf(
    #{styles_by_token(styles)}
            )
    }

    /**
     * Material's type scale: every slot is one of the text styles, drawn as the
     * design draws its component where the two differ: a button's text, a
     * navigation bar's label and a title in the design's weight, the label at
     * its size and a title at its line height and letter spacing.
     */
    internal val StrideTypography: Typography =
        with(StrideTextStyles) {
            Typography(
    #{typography(styles)}
            )
        }

    /** The `--r-*` corner radii, in dp. */
    public object StrideRadius {
    #{radius_values(radii)}

        /** Every radius by its token's name, for the tests that hold this file to the tokens. */
        internal val byToken: Map<String, Dp> =
            mapOf(
    #{radii_by_token(radii)}
            )
    }
    """
  end
end
