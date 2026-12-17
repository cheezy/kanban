defmodule Kanban.Mobile.AndroidTextStyles do
  @moduledoc """
  The type half of the Android app's `DesignTokens.kt`, which
  `Kanban.Mobile.AndroidDesignSystem` writes (W2830): `StrideTextStyles`, with
  every `text_style` token and each component style `Kanban.Mobile.AndroidRoles`
  derives from one, and `StrideTypography`, Material's type scale drawn from
  them. A style or a slot the app cannot draw raises `ArgumentError` (W2836
  split it out of the design-system module).
  """

  alias Kanban.Mobile.AndroidRoles
  alias Kanban.Mobile.IosDesignSystem

  @style_name_re ~r/^[a-z]+(-[a-z]+)*$/
  @kotlin_name_re ~r/^[a-z][A-Za-z0-9]*$/
  # ktlint's `max_line_length` in mobile/android/.editorconfig.
  @max_line_length 120

  # The families `StrideFonts` bundles, by the first family of a font stack.
  @families %{"Geist" => "StrideFonts.Geist", "Geist Mono" => "StrideFonts.GeistMono"}

  # The weights each family declares in StrideFonts.kt. Compose draws another
  # weight as the nearest one made bold by the renderer, not as the font's own.
  @font_weights %{
    "StrideFonts.Geist" => [400, 500, 600, 700],
    "StrideFonts.GeistMono" => [400, 500, 600, 700]
  }
  @weights %{
    400 => "FontWeight.Normal",
    500 => "FontWeight.Medium",
    600 => "FontWeight.SemiBold",
    700 => "FontWeight.Bold"
  }

  @doc """
  The CSS weights each font family of `StrideFonts` declares, by the family's
  Kotlin name. A text style, a type slot or a component style in another
  weight is refused.
  """
  @spec font_weights() :: %{String.t() => [400 | 500 | 600 | 700]}
  def font_weights, do: @font_weights

  @doc """
  The Kotlin of `StrideTextStyles` and of `StrideTypography`, from a theme's
  `text_style` and `font` tokens and the `component_styles` to derive. A name
  in `reserved` is no style's Kotlin name.
  """
  @spec kotlin!(map(), [String.t()], [{String.t(), String.t(), map()}]) ::
          {String.t(), String.t()}
  def kotlin!(theme, reserved, component_styles) do
    styles = text_styles!(theme, reserved)
    typography = typography(styles)
    components = component_styles!(styles, component_styles, reserved)

    {text_styles_object(styles, components), typography}
  end

  # Every text style, largest first, as `{token, Kotlin name, style, family}`.
  defp text_styles!(%{"text_style" => styles, "font" => fonts}, reserved) do
    styles
    |> Enum.sort_by(fn {name, style} -> {-style["size_pt"], name} end)
    |> Enum.map(&text_style!(&1, fonts, reserved))
  end

  defp text_style!({name, style}, fonts, reserved) do
    {name, style_name!(name, reserved), style, style_family!(name, style["family"], fonts)}
  end

  # The Kotlin name and family of each text style, by its token.
  defp properties(styles) do
    Map.new(styles, fn {name, property, _style, family} -> {name, {property, family}} end)
  end

  defp style_name!(name, reserved) do
    property = camel_case(name)

    if property in reserved or not Regex.match?(@style_name_re, name) do
      raise ArgumentError, "mobile.tokens: text style #{inspect(name)} has no Kotlin name"
    end

    property
  end

  defp camel_case(name) do
    [first | rest] = String.split(name, "-")
    Enum.join([first | Enum.map(rest, &String.capitalize/1)])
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

  # Each component style as `{Kotlin name, the Kotlin of its value}`.
  defp component_styles!(styles, component_styles, reserved) do
    properties = properties(styles)
    taken = Enum.map(styles, fn {_name, property, _style, _family} -> property end) ++ reserved

    component_styles
    |> Enum.map_reduce(taken, fn {name, _style, _changes} = component, taken ->
      component_name!(name, taken)
      {component_style!(component, properties), [name | taken]}
    end)
    |> elem(0)
  end

  defp component_style!({name, style, changes}, properties) do
    subject = "the component style #{name}"
    {property, family} = base_style!(subject, style, properties)
    {name, property <> copy(subject, changes, family)}
  end

  defp component_name!(name, taken) do
    if name in taken or not Regex.match?(@kotlin_name_re, name) do
      raise ArgumentError,
            "mobile.tokens: the component style #{inspect(name)} has no Kotlin name of its own"
    end
  end

  defp base_style!(subject, style, properties) do
    case Map.fetch(properties, style) do
      {:ok, property_and_family} ->
        property_and_family

      :error ->
        raise ArgumentError, "mobile.tokens: #{subject} is #{style}, which is not a text style"
    end
  end

  # `subject` says whose weight it is, and `family` is the Kotlin name of the
  # family it is drawn in.
  defp weight!(subject, weight, family) do
    declared = Map.fetch!(@font_weights, family)

    if weight not in declared do
      {last, others} = List.pop_at(declared, -1)

      raise ArgumentError,
            "mobile.tokens: #{subject} has weight #{inspect(weight)}, not #{Enum.join(others, ", ")} or #{last}"
    end

    Map.fetch!(@weights, weight)
  end

  defp text_styles_object(styles, components) do
    """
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

        // The components the design draws at a size or weight no type slot gives.
    #{component_values(components)}

        /** The styles shown in capitals: upper-case their text in the reader's locale. */
        public val capitals: Set<TextStyle> = #{capitals(styles)}

        /** Every style by its token's name, for the tests that hold this file to the tokens. */
        internal val byToken: Map<String, TextStyle> =
            mapOf(
    #{styles_by_token(styles)}
            )
    }\
    """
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

  defp component_values(components) do
    Enum.map_join(components, "\n", fn {name, value} ->
      component_line("    public val #{name}: TextStyle = ", value)
    end)
  end

  # A line ktlint would wrap is written wrapped, one argument a line, as
  # `ktlintFormat` leaves it, so formatting the app keeps the file fresh.
  defp component_line(head, value) when byte_size(head) + byte_size(value) <= @max_line_length,
    do: head <> value

  defp component_line(head, value) do
    [style, arguments] = String.split(value, ".copy(", parts: 2)
    arguments = arguments |> String.trim_trailing(")") |> String.split(", ")
    "#{head}#{style}.copy(\n#{Enum.map_join(arguments, ",\n", &("        " <> &1))}\n    )"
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
    properties = properties(styles)

    slots =
      Enum.map_join(AndroidRoles.type_slots(), ",\n", fn {slot, style} ->
        subject = "the type scale's #{slot}"
        {property, family} = base_style!(subject, style, properties)
        "            #{slot} = #{property}#{copy(subject, slot_changes(slot), family)}"
      end)

    """
    /**
     * Material's type scale: every slot is one of the text styles, drawn as the
     * design draws its component where the two differ: a button's text, a
     * navigation bar's label and a title in the design's weight, the label at
     * its size and a title at its line height and letter spacing.
     */
    internal val StrideTypography: Typography =
        with(StrideTextStyles) {
            Typography(
    #{slots}
            )
        }\
    """
  end

  defp slot_changes(slot) do
    %{
      "size" => AndroidRoles.slot_sizes()[slot],
      "weight" => AndroidRoles.slot_weights()[slot],
      "line_height" => AndroidRoles.slot_line_heights()[slot],
      "letter_spacing" => AndroidRoles.slot_letter_spacings()[slot]
    }
  end

  # What a slot or a component style changes in the text style it is drawn from.
  defp copy(subject, changes, family) do
    [
      copy_value("fontSize", changes["size"], "sp"),
      copy_weight(subject, changes["weight"], family),
      copy_value("lineHeight", changes["line_height"], "em"),
      copy_value("letterSpacing", changes["letter_spacing"], "em")
    ]
    |> Enum.reject(&is_nil/1)
    |> copy_call()
  end

  defp copy_call([]), do: ""
  defp copy_call(changes), do: ".copy(#{Enum.join(changes, ", ")})"

  defp copy_value(_name, nil, _unit), do: nil
  defp copy_value(name, value, unit), do: "#{name} = #{number(value)}.#{unit}"

  defp copy_weight(_subject, nil, _family), do: nil

  defp copy_weight(subject, weight, family),
    do: "fontWeight = #{weight!(subject, weight, family)}"

  # A negative number is in brackets, so `.sp` and `.em` apply to all of it.
  defp number(value) when is_number(value) and value >= 0, do: to_string(value)
  defp number(value) when is_number(value), do: "(#{value})"
end
