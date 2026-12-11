defmodule Kanban.Mobile.VisibleTextParityTest do
  @moduledoc """
  The Android app copies the server's rule for text that shows nothing
  (`@not_visible` in `Kanban.ChangesetText`) into Kotlin, so a reply or a
  device name the server would refuse is refused on the phone first. These
  tests check that the server's rule holds nothing beyond `\\s`, `\\p{Cf}` and
  its listed code points, and that each Kotlin copy lists exactly those code
  points; the Kotlin tests check the spaces and format characters.
  """
  use ExUnit.Case, async: true

  @server "lib/kanban/changeset_text.ex"
  @visible_text "mobile/android/feature/now/src/main/kotlin/com/stridelikeaboss/feature/now/VisibleText.kt"
  @device_name "mobile/android/core/auth/src/main/kotlin/com/stridelikeaboss/core/auth/DeviceName.kt"
  @code_point ~r/\\x\{([0-9A-Fa-f]+)\}(?:-\\x\{([0-9A-Fa-f]+)\})?/

  test "the server's rule holds only the spaces, the format characters and its listed code points" do
    rest = Regex.replace(@code_point, server_class(), "")

    assert rest == "\\s\\p{Cf}"
  end

  test "VisibleText lists the server's code points" do
    assert kotlin_code_points(@visible_text) == server_code_points()
  end

  test "DeviceName lists the server's code points" do
    assert kotlin_code_points(@device_name) == server_code_points()
  end

  defp server_class do
    [_, class] = Regex.run(~r/@not_visible ~r\/\[(.*)\]\/u/, File.read!(@server))
    class
  end

  defp server_code_points do
    @code_point
    |> Regex.scan(server_class(), capture: :all_but_first)
    |> Enum.flat_map(fn
      [first] -> [hex(first)]
      [first, last] -> Enum.to_list(hex(first)..hex(last))
    end)
    |> MapSet.new()
  end

  defp kotlin_code_points(path) do
    source = File.read!(path)
    [_, letters] = Regex.run(~r/BLANK_LETTERS = setOf\(([^)]*)\)/, source)
    [_, selectors] = Regex.run(~r/VARIATION_SELECTORS = listOf\(([^)]*)\)/, source)

    MapSet.new(singles(letters) ++ ranges(selectors))
  end

  defp singles(list) do
    ~r/0x([0-9A-Fa-f]+)/
    |> Regex.scan(list, capture: :all_but_first)
    |> Enum.map(fn [digits] -> hex(digits) end)
  end

  defp ranges(list) do
    ~r/0x([0-9A-Fa-f]+)\.\.0x([0-9A-Fa-f]+)/
    |> Regex.scan(list, capture: :all_but_first)
    |> Enum.flat_map(fn [first, last] -> Enum.to_list(hex(first)..hex(last)) end)
  end

  defp hex(digits), do: String.to_integer(digits, 16)
end
