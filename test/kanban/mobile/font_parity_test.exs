defmodule Kanban.Mobile.FontParityTest do
  @moduledoc """
  The Android app bundles the same Geist fonts and licence as the iOS app
  (W2825). Android resource names must be lowercase, so the copies are renamed,
  but their bytes must match the iOS files exactly. Updating a font on one
  platform only fails this test.
  """
  use ExUnit.Case, async: true

  @root Path.expand("../../..", __DIR__)
  @ios "mobile/ios/Stride/Resources/Fonts"
  @design "mobile/android/core/designsystem/src/main"

  @pairs [
    {"#{@ios}/Geist-Variable.ttf", "#{@design}/res/font/geist_variable.ttf"},
    {"#{@ios}/GeistMono-Variable.ttf", "#{@design}/res/font/geist_mono_variable.ttf"},
    {"#{@ios}/Geist-OFL.txt", "#{@design}/assets/licenses/Geist-OFL.txt"}
  ]

  @hint "Copy the iOS file over the Android one (or the other way round) so both apps ship the same bytes."

  defp mismatches(root, pairs) do
    Enum.reject(pairs, fn {ios, android} ->
      File.read!(Path.join(root, ios)) == File.read!(Path.join(root, android))
    end)
  end

  test "the Android Geist fonts and licence match the iOS copies byte for byte" do
    for {ios, android} <- @pairs do
      assert @root |> Path.join(ios) |> File.regular?(), "missing #{ios}"
      assert @root |> Path.join(android) |> File.regular?(), "missing #{android}"
    end

    assert mismatches(@root, @pairs) == [], @hint
  end

  test "the Android copies use lowercase resource names" do
    fonts = @root |> Path.join("#{@design}/res/font") |> File.ls!() |> Enum.sort()

    assert fonts == ["geist_mono_variable.ttf", "geist_variable.ttf"]

    for name <- fonts do
      assert name =~ ~r/\A[a-z0-9_]+\.ttf\z/, "#{name} is not a valid Android font resource name"
    end
  end

  @tag :tmp_dir
  test "a font changed on one platform only is reported", %{tmp_dir: dir} do
    dir |> Path.join("ios.ttf") |> File.write!(<<0, 1, 2, 3>>)
    dir |> Path.join("android.ttf") |> File.write!(<<0, 1, 2, 4>>)
    dir |> Path.join("same_a.txt") |> File.write!("OFL")
    dir |> Path.join("same_b.txt") |> File.write!("OFL")

    pairs = [{"ios.ttf", "android.ttf"}, {"same_a.txt", "same_b.txt"}]

    assert mismatches(dir, pairs) == [{"ios.ttf", "android.ttf"}]
  end
end
