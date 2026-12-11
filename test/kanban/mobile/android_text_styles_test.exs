defmodule Kanban.Mobile.AndroidTextStylesTest do
  @moduledoc """
  The type half of the Android app's theme (W2836); the whole file's tests are
  in `Kanban.Mobile.AndroidDesignSystemTest`.
  """
  use ExUnit.Case, async: true

  alias Kanban.Mobile.AndroidTextStyles
  alias Kanban.Mobile.TypeScale

  @theme %{
    "font" => %{
      "font-sans" => "'Geist', ui-sans-serif, sans-serif",
      "font-mono" => "'Geist Mono', ui-monospace, monospace"
    },
    "text_style" => TypeScale.build(%{"letter_spacing_em" => -0.005, "line_height" => 1.45})
  }

  describe "kotlin!/3" do
    test "gives StrideTextStyles with the component styles, and the type scale apart" do
      {text_styles, typography} =
        AndroidTextStyles.kotlin!(@theme, [], [{"cardBody", "body", %{"size" => 14.5}}])

      assert text_styles =~ "public object StrideTextStyles {"
      assert text_styles =~ "    public val cardBody: TextStyle = body.copy(fontSize = 14.5.sp)\n"
      refute text_styles =~ "StrideTypography"

      assert typography =~ "internal val StrideTypography: Typography ="
      refute typography =~ "cardBody"
    end

    test "refuses a text style whose Kotlin name the caller reserves" do
      assert_raise ArgumentError, ~s(mobile.tokens: text style "body" has no Kotlin name), fn ->
        AndroidTextStyles.kotlin!(@theme, ["body"], [])
      end
    end
  end
end
