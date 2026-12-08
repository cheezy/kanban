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
      assert File.regular?(Path.join(@root, ios)), "missing #{ios}"
      assert File.regular?(Path.join(@root, android)), "missing #{android}"
    end

    assert mismatches(@root, @pairs) == [], @hint
  end

  test "the Android copies use lowercase resource names" do
    for {_ios, android} <- @pairs, String.contains?(android, "/res/font/") do
      name = Path.basename(android)
      assert name =~ ~r/\A[a-z0-9_]+\.ttf\z/, "#{name} is not a valid Android font resource name"
    end
  end

  @tag :tmp_dir
  test "a font changed on one platform only is reported", %{tmp_dir: dir} do
    File.write!(Path.join(dir, "ios.ttf"), <<0, 1, 2, 3>>)
    File.write!(Path.join(dir, "android.ttf"), <<0, 1, 2, 4>>)
    File.write!(Path.join(dir, "same_a.txt"), "OFL")
    File.write!(Path.join(dir, "same_b.txt"), "OFL")

    pairs = [{"ios.ttf", "android.ttf"}, {"same_a.txt", "same_b.txt"}]

    assert mismatches(dir, pairs) == [{"ios.ttf", "android.ttf"}]
  end
end
