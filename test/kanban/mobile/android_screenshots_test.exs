defmodule Kanban.Mobile.AndroidScreenshotsTest do
  @moduledoc """
  Holds the Android screenshot tests to the app: a screen, sheet, dialog or
  menu of `AuditedScreen` that no screenshot test draws fails here, and so does
  a stored image whose test is gone, which `verifyRoborazziDebug` passes over.
  It reads that a state is drawn, not that it has all its forms, which
  `mix android.lessons` checks on the lines a branch adds. Android compares each
  drawing with a stored image, where the iOS app checks pixel rules
  (`docs/ios-screen-drawings.md`): the build pins what draws them.
  """

  use ExUnit.Case, async: true

  @android Path.expand("../../../mobile/android", __DIR__)
  @registry Path.join(
              @android,
              "app/src/androidTest/kotlin/com/stridelikeaboss/app/AuditedScreen.kt"
            )

  # A composable its parent draws: the module whose screenshot tests draw it, and
  # the state there that opens it, since the parent alone draws without it.
  @drawn_by_state %{
    "LockedPanel" => {"app", "SignInPhase.Locked"},
    "ReplySheet" => {"feature/now", "NowSheet.Reply("},
    "AttemptSheet" => {"feature/now", "NowSheet.Attempt("},
    "BoardMenu" => {"feature/capture", "menuOpen = true"},
    "BoardPicker" => {"feature/boards", "menuOpen = true"},
    "PromoteBar" => {"feature/boards", "picked = setOf("},
    "ZoneSheet" => {"feature/settings", "dialog = SettingsDialog.ZONE"},
    "TimeDialog" => {"feature/settings", "dialog = SettingsDialog.STARTS"},
    "SignOutDialog" => {"feature/settings", "dialog = SettingsDialog.SIGN_OUT"},
    # The shell draws the status columns only beside the rail, for a pushed target.
    "StatusPanesScreen" => {"app", "ShellRoute.Target("}
  }

  test "every audited screen is drawn by a screenshot test" do
    assert undrawn(File.read!(@registry), screenshot_tests()) == []
  end

  test "every stored image has a test" do
    assert orphans(images(), screenshot_tests()) == []
  end

  test "no screen takes its colours from the wallpaper" do
    dynamic =
      for path <- kotlin("src/main"),
          File.read!(path) =~ ~r/dynamic(Light|Dark)ColorScheme/,
          do: Path.relative_to(path, @android)

    assert dynamic == []
  end

  test "a screen no screenshot test draws is named" do
    tests = [{"feature/now", "NowScreenshotTest", "NowScreen(state)"}]

    assert undrawn(~s|NOW("NowScreen"),\n    INBOX("InboxScreen")|, tests) == ["InboxScreen"]
  end

  test "a dialog is drawn by the state that opens it, never by its screen alone" do
    registry = ~s|ZONES("ZoneSheet"),|
    screen = {"feature/settings", "SettingsScreenshotTest", "SettingsScreen(state)"}

    zones =
      {"feature/settings", "SettingsDialogsScreenshotTest", "dialog = SettingsDialog.ZONE,"}

    assert {undrawn(registry, [screen]), undrawn(registry, [screen, zones])} ==
             {["ZoneSheet"], []}
  end

  test "another module's menu does not draw a screen's own" do
    capture = [{"feature/capture", "CaptureScreenshotTest", "FILLED.copy(menuOpen = true)"}]

    assert undrawn(~s|BOARDS("BoardPicker"),|, capture) == ["BoardPicker"]
  end

  test "an image whose test is gone is named" do
    tests = [{"app", "ShellScreenshotTest", "    fun nowLight() = capture(NOW)"}]
    images = [{"app", "ShellScreenshotTest.nowLight"}, {"app", "ShellScreenshotTest.nowDark"}]

    assert orphans(images, tests) == [{"app", "ShellScreenshotTest.nowDark"}]
  end

  test "an image whose test is in another module is named" do
    tests = [{"feature/now", "NowScreenshotTest", "    fun cards() = capture(CARDS)"}]

    assert orphans([{"app", "NowScreenshotTest.cards"}], tests) ==
             [{"app", "NowScreenshotTest.cards"}]
  end

  defp undrawn(registry, tests) do
    ~r/[A-Z_]+\("(\w+)"/
    |> Regex.scan(registry, capture: :all_but_first)
    |> List.flatten()
    |> Enum.uniq()
    |> Enum.reject(&drawn?(&1, tests))
  end

  defp drawn?(name, tests) do
    {module, text} = Map.get(@drawn_by_state, name, {:any, "#{name}("})

    Enum.any?(tests, fn {in_module, _class, source} ->
      module in [:any, in_module] and String.contains?(source, text)
    end)
  end

  defp orphans(images, tests) do
    drawn =
      for {module, class, source} <- tests,
          [method] <- Regex.scan(~r/^    fun (\w+)\(/m, source, capture: :all_but_first),
          into: MapSet.new(),
          do: {module, "#{class}.#{method}"}

    Enum.reject(images, &(&1 in drawn))
  end

  defp screenshot_tests do
    for path <- kotlin("src/test"), String.ends_with?(path, "ScreenshotTest.kt") do
      {module(path), Path.basename(path, ".kt"), File.read!(path)}
    end
  end

  defp images do
    for pattern <- ["*/src/test/screenshots/*.png", "*/*/src/test/screenshots/*.png"],
        path <- @android |> Path.join(pattern) |> Path.wildcard(),
        do: {module(path), Path.basename(path, ".png")}
  end

  # The Kotlin files of one source folder of every module, without their build folders.
  defp kotlin(folder) do
    for depth <- ["*", "*/*"],
        path <- @android |> Path.join("#{depth}/#{folder}/**/*.kt") |> Path.wildcard(),
        do: path
  end

  defp module(path) do
    path |> Path.relative_to(@android) |> String.split("/src/", parts: 2) |> hd()
  end
end
