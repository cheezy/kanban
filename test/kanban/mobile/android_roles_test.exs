defmodule Kanban.Mobile.AndroidRolesTest do
  @moduledoc """
  The Stride token each Material 3 colour role and type slot is on Android
  (W2830).
  """
  use ExUnit.Case, async: true

  alias Kanban.Mobile.AndroidDesignSystem
  alias Kanban.Mobile.AndroidRoles
  alias Kanban.Mobile.Tokens
  alias Kanban.Mobile.TypeScale

  @root Path.expand("../../..", __DIR__)

  # The roles of `androidx.compose.material3.ColorScheme` in Material 3 1.5.
  @material_roles ~w(
    background error errorContainer inverseOnSurface inversePrimary inverseSurface onBackground
    onError onErrorContainer onPrimary onPrimaryContainer onPrimaryFixed onPrimaryFixedVariant
    onSecondary onSecondaryContainer onSecondaryFixed onSecondaryFixedVariant onSurface
    onSurfaceVariant onTertiary onTertiaryContainer onTertiaryFixed onTertiaryFixedVariant outline
    outlineVariant primary primaryContainer primaryFixed primaryFixedDim scrim secondary
    secondaryContainer secondaryFixed secondaryFixedDim surface surfaceBright surfaceContainer
    surfaceContainerHigh surfaceContainerHighest surfaceContainerLow surfaceContainerLowest
    surfaceDim surfaceTint surfaceVariant tertiary tertiaryContainer tertiaryFixed tertiaryFixedDim
  )

  @material_slots ~w(
    displayLarge displayMedium displaySmall headlineLarge headlineMedium headlineSmall titleLarge
    titleMedium titleSmall bodyLarge bodyMedium bodySmall labelLarge labelMedium labelSmall
  )

  defp app_colors(theme) do
    css = @root |> Path.join(Tokens.source_path()) |> File.read!()
    Tokens.build!(css)["themes"][theme]["color"]
  end

  test "color_roles/0 gives every Material 3 colour role a token, once" do
    roles = Enum.map(AndroidRoles.color_roles(), fn {role, _tokens} -> role end)

    assert Enum.sort(roles) == Enum.sort(@material_roles)
  end

  test "every colour role is a colour token of the stylesheet in the light theme" do
    colors = app_colors("light")

    missing =
      for {role, tokens} <- AndroidRoles.color_roles(),
          token = AndroidRoles.token(tokens, "light"),
          not is_map_key(colors, token),
          do: {role, token}

    assert missing == []
  end

  test "every colour role is a colour token of the stylesheet in the dark theme" do
    colors = app_colors("dark")

    missing =
      for {role, tokens} <- AndroidRoles.color_roles(),
          token = AndroidRoles.token(tokens, "dark"),
          not is_map_key(colors, token),
          do: {role, token}

    assert missing == []
  end

  test "a form control's outline is --line-input, the border the contrast contract holds to 3:1" do
    assert {"outline", "line-input"} in AndroidRoles.color_roles()
    assert {"outlineVariant", "line"} in AndroidRoles.color_roles()
  end

  test "type_slots/0 gives every Material 3 type slot a text style of the type scale, once" do
    slots = AndroidRoles.type_slots()

    styles =
      TypeScale.build(%{"letter_spacing_em" => -0.005, "line_height" => 1.45})

    assert Enum.map(slots, fn {slot, _style} -> slot end) == @material_slots
    assert Enum.reject(slots, fn {_slot, style} -> is_map_key(styles, style) end) == []
  end

  test "within a group a type slot is never larger than the slot before it" do
    styles =
      TypeScale.build(%{"letter_spacing_em" => -0.005, "line_height" => 1.45})

    sizes = fn prefix ->
      for {slot, style} <- AndroidRoles.type_slots(), String.starts_with?(slot, prefix) do
        styles[style]["size_pt"]
      end
    end

    out_of_order =
      for prefix <- ~w(display headline title body label),
          group = sizes.(prefix),
          length(group) != 3 or group != Enum.sort(group, :desc),
          do: {prefix, group}

    assert out_of_order == []
  end

  test "slot_weights/0 gives a button's text, a navigation label and a title the design's medium" do
    assert AndroidRoles.slot_weights() ==
             %{"titleLarge" => 500, "labelLarge" => 500, "labelMedium" => 500}
  end

  test "a slot weight is another weight than its text style's, on a slot of the type scale" do
    styles =
      TypeScale.build(%{"letter_spacing_em" => -0.005, "line_height" => 1.45})

    slots = Map.new(AndroidRoles.type_slots())

    needless =
      for {slot, weight} <- AndroidRoles.slot_weights(),
          not is_map_key(slots, slot) or styles[slots[slot]]["weight"] == weight,
          do: slot

    assert needless == []
  end

  test "a slot weight is one its text style's font family declares" do
    styles =
      TypeScale.build(%{"letter_spacing_em" => -0.005, "line_height" => 1.45})

    slots = Map.new(AndroidRoles.type_slots())
    families = %{"font-sans" => "StrideFonts.Geist", "font-mono" => "StrideFonts.GeistMono"}

    undrawn =
      for {slot, weight} <- AndroidRoles.slot_weights(),
          family = families[styles[slots[slot]]["family"]],
          weight not in Map.get(AndroidDesignSystem.font_weights(), family, []),
          do: slot

    assert undrawn == []
  end

  test "a sheet's scrim is --scrim, the shade the design draws behind it" do
    assert {"scrim", "scrim"} in AndroidRoles.color_roles()
  end

  test "slot_sizes/0 gives a navigation label the design's 12 sp" do
    assert AndroidRoles.slot_sizes() == %{"labelMedium" => 12}
  end

  test "a slot size is another size than its text style's, on a slot of the type scale" do
    styles =
      TypeScale.build(%{"letter_spacing_em" => -0.005, "line_height" => 1.45})

    slots = Map.new(AndroidRoles.type_slots())

    needless =
      for {slot, size} <- AndroidRoles.slot_sizes(),
          not is_map_key(slots, slot) or styles[slots[slot]]["size_pt"] == size,
          do: slot

    assert needless == []
  end

  test "slot_line_heights/0 gives a title the 1.45 line height it inherits from the design's .app" do
    assert AndroidRoles.slot_line_heights() == %{"titleLarge" => 1.45}
  end

  test "a slot line height is another line height than its text style's, on a slot of the type scale" do
    styles = TypeScale.build(%{"letter_spacing_em" => -0.005, "line_height" => 1.45})
    slots = Map.new(AndroidRoles.type_slots())

    needless =
      for {slot, height} <- AndroidRoles.slot_line_heights(),
          not is_map_key(slots, slot) or styles[slots[slot]]["line_height"] == height,
          do: slot

    assert needless == []
  end

  test "slot_letter_spacings/0 gives a title the design's -0.01 em" do
    assert AndroidRoles.slot_letter_spacings() == %{"titleLarge" => -0.01}
  end

  test "a slot letter spacing is another letter spacing than its text style's, on a slot of the type scale" do
    styles = TypeScale.build(%{"letter_spacing_em" => -0.005, "line_height" => 1.45})
    slots = Map.new(AndroidRoles.type_slots())

    needless =
      for {slot, spacing} <- AndroidRoles.slot_letter_spacings(),
          not is_map_key(slots, slot) or styles[slots[slot]]["letter_spacing_em"] == spacing,
          do: slot

    assert needless == []
  end

  test "component_styles/0 gives the Now and Review screens' components the design's sizes and weights" do
    assert AndroidRoles.component_styles() == [
             {"live", "footnote", %{"size" => 12, "weight" => 600}},
             {"segment", "footnote", %{"weight" => 500}},
             {"segmentCount", "code",
              %{"size" => 11, "weight" => 500, "line_height" => 1.45, "letter_spacing" => -0.005}},
             {"buttonSmall", "subheadline", %{"weight" => 500}},
             {"detail", "subheadline", %{"size" => 13.5}},
             {"detailMono", "code",
              %{"size" => 12.5, "line_height" => 1.45, "letter_spacing" => -0.005}},
             {"cardBody", "body", %{"size" => 14.5}},
             {"sheetTaskTitle", "body", %{"size" => 15.5}},
             {"fieldLabel", "footnote", %{"weight" => 500}},
             {"buttonText", "body", %{"weight" => 600}},
             {"valueMono", "code",
              %{"size" => 13, "line_height" => 1.45, "letter_spacing" => -0.005}},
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
  end

  test "a component style changes only values its text style draws otherwise" do
    styles = TypeScale.build(%{"letter_spacing_em" => -0.005, "line_height" => 1.45})

    keys = %{
      "size" => "size_pt",
      "weight" => "weight",
      "line_height" => "line_height",
      "letter_spacing" => "letter_spacing_em"
    }

    needless =
      for {name, style, changes} <- AndroidRoles.component_styles(),
          {change, value} <- changes,
          not is_map_key(styles, style) or styles[style][keys[change]] == value,
          do: {name, change}

    assert needless == []
  end

  test "a component style's weight is one its text style's font family declares" do
    styles = TypeScale.build(%{"letter_spacing_em" => -0.005, "line_height" => 1.45})
    families = %{"font-sans" => "StrideFonts.Geist", "font-mono" => "StrideFonts.GeistMono"}

    undrawn =
      for {name, style, %{"weight" => weight}} <- AndroidRoles.component_styles(),
          family = families[styles[style]["family"]],
          weight not in Map.get(AndroidDesignSystem.font_weights(), family, []),
          do: name

    assert undrawn == []
  end

  test "token/2 gives a role's one token in both themes" do
    assert AndroidRoles.token("ink", "light") == "ink"
    assert AndroidRoles.token("ink", "dark") == "ink"
  end

  test "token/2 gives the token a role names for the theme" do
    tokens = %{"light" => "ink", "dark" => "surface-sunken"}

    assert AndroidRoles.token(tokens, "light") == "ink"
    assert AndroidRoles.token(tokens, "dark") == "surface-sunken"
  end

  test "token/2 takes no theme but light and dark" do
    assert_raise FunctionClauseError, fn -> AndroidRoles.token("ink", "sepia") end
  end
end
