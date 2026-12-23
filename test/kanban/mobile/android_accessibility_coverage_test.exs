defmodule Kanban.Mobile.AndroidAccessibilityCoverageTest do
  @moduledoc """
  Holds the Android accessibility audit to the app: a screen, sheet, dialog or
  menu that `AuditedScreen` does not name, or that no walk opens, fails here,
  and so does a swipe with no other way to do it.
  `docs/android-accessibility.md` describes the audit.
  """

  use ExUnit.Case, async: true

  @android Path.expand("../../../mobile/android", __DIR__)
  @audit Path.join(@android, "app/src/androidTest/kotlin/com/stridelikeaboss/app")

  # Each file that may draw a swipe, and the file that gives TalkBack its action.
  @swipes %{
    "RefreshBox.kt" => "RefreshBox.kt",
    "DiffScreen.kt" => "DiffScreen.kt",
    "ReviewWorkspaceDiffPane.kt" => "ReviewWorkspaceScreen.kt"
  }

  # The shared sheet every audited sheet is drawn in.
  @shared ["StrideSheet"]

  setup_all do
    %{
      sources: sources(),
      registry: @audit |> Path.join("AuditedScreen.kt") |> File.read!(),
      walks: @audit |> Path.join("AuditWalk.kt") |> File.read!()
    }
  end

  test "every screen has an accessibility check", %{sources: sources, registry: registry} do
    assert unchecked(sources, registry) == []
  end

  test "every audited composable is in the app", %{sources: sources, registry: registry} do
    drawn = for {_path, source} <- sources, {name, _body} <- functions(source), do: name

    assert registry |> audited() |> Enum.reject(&(&1 in drawn)) == []
  end

  test "every audited screen is opened by a walk", %{registry: registry, walks: walks} do
    assert unopened(registry, walks) == []
  end

  test "every swipe has a button or a TalkBack action beside it", %{sources: sources} do
    assert lone_swipes(sources) == []
  end

  test "a new screen with no check is named" do
    assert unchecked(
             [{"Inbox.kt", "@Composable\ninternal fun InboxScreen(state: State) {\n}"}],
             ""
           ) ==
             ["InboxScreen"]
  end

  test "a new sheet with no check is named whatever it is called" do
    source = "@Composable\ninternal fun Filters() {\n    StrideSheet(title) {\n    }\n}"

    assert unchecked([{"Filters.kt", source}], "") == ["Filters"]
  end

  test "a new dialog with no check is named" do
    source = "@Composable\ninternal fun Ask() {\n    AlertDialog(onDismissRequest = close)\n}"

    assert unchecked([{"Ask.kt", source}], "") == ["Ask"]
  end

  test "a new menu with no check is named" do
    source = "@Composable\ninternal fun Sort() {\n    DropdownMenu(expanded = true) {\n    }\n}"

    assert unchecked([{"Sort.kt", source}], "") == ["Sort"]
  end

  test "a new route that draws no checked screen is named" do
    source = "@Composable\npublic fun InboxRoute(model: Model) {\n    Inbox(model.state)\n}"

    assert unchecked([{"Inbox.kt", source}], "") == ["InboxRoute"]
  end

  test "a route that draws a checked screen passes" do
    source = "@Composable\npublic fun NowRoute(model: Model) {\n    NowScreen(model.state)\n}"

    assert unchecked([{"Now.kt", source}], ~s|NOW("NowScreen"),|) == []
  end

  test "a function that is no composable is no screen" do
    assert unchecked([{"Shell.kt", "internal fun openScreen(id: Int) {\n}"}], "") == []
  end

  test "an audited screen no walk opens is named" do
    registry = ~s|    NOW("NowScreen"),\n    GOAL("GoalScreen")|

    assert unopened(registry, "audit(AuditedScreen.NOW)") == ["GOAL"]
  end

  test "a screen a walk only expects is not opened" do
    assert unopened(~s|    GOAL("GoalScreen")|, "setOf(AuditedScreen.GOAL)") == ["GOAL"]
  end

  test "a screen a walk opens by the window is opened" do
    registry = ~s|    DIFF("DiffScreen", AuditWindow.PHONE)|

    assert unopened(registry, "audit(if (hasRail) AuditedScreen.PANE else AuditedScreen.DIFF)") ==
             []
  end

  test "a swipe in a new file is named" do
    assert lone_swipes([{"Card.kt", "SwipeToDismissBox(state)"}]) == ["Card.kt"]
  end

  test "a pull in a new file is named" do
    assert lone_swipes([{"Inbox.kt", "PullToRefreshBox(isRefreshing, onRefresh)"}]) == [
             "Inbox.kt"
           ]
  end

  test "a swipe that lost its TalkBack action is named" do
    assert lone_swipes([{"RefreshBox.kt", "PullToRefreshBox(isRefreshing, onRefresh)"}]) ==
             ["RefreshBox.kt"]
  end

  test "a swipe whose TalkBack action is in another file passes" do
    sources = [
      {"ReviewWorkspaceDiffPane.kt", "HorizontalPager(state)"},
      {"ReviewWorkspaceScreen.kt", "customActions = fileActions"}
    ]

    assert lone_swipes(sources) == []
  end

  defp sources do
    for pattern <- ["*/src/main/**/*.kt", "*/*/src/main/**/*.kt"],
        path <- @android |> Path.join(pattern) |> Path.wildcard(),
        do: {Path.basename(path), File.read!(path)}
  end

  defp unchecked(sources, registry) do
    audited = audited(registry)

    sources
    |> Enum.flat_map(fn {_path, source} -> functions(source) end)
    |> Enum.filter(&screen?/1)
    |> Enum.reject(&audited?(&1, audited))
    |> Enum.map(&elem(&1, 0))
  end

  defp screen?({name, _body}) when name in @shared, do: false
  defp screen?({name, body}), do: body =~ "@Composable" and screen?(name, body)

  defp audited?({name, body}, audited),
    do: name in audited or draws_audited?(name, body, audited)

  defp screen?(name, body) do
    name =~ ~r/(Screen|Sheet|Dialog|Panel|Picker|Menu|Route)$/ or
      body =~
        ~r/\b(ModalBottomSheet|StrideSheet|DropdownMenu|AlertDialog|TimePickerDialog|Dialog|Popup)\(/
  end

  # A route only joins a view model to the screen it draws.
  defp draws_audited?(name, body, audited),
    do: String.ends_with?(name, "Route") and Enum.any?(audited, &String.contains?(body, "#{&1}("))

  defp audited(registry),
    do: ~r/[A-Z_]+\("(\w+)"/ |> Regex.scan(registry, capture: :all_but_first) |> List.flatten()

  defp unopened(registry, walks) do
    opened =
      for [call] <- Regex.scan(~r/audit\((?:[^()]|\([^()]*\))*\)/, walks),
          [name] <- Regex.scan(~r/AuditedScreen\.([A-Z_]+)/, call, capture: :all_but_first),
          do: name

    names =
      ~r/^ *([A-Z_]+)\("/m |> Regex.scan(registry, capture: :all_but_first) |> List.flatten()

    names -- opened
  end

  defp lone_swipes(sources) do
    for {file, source} <- sources,
        source =~
          ~r/\b(PullToRefreshBox|HorizontalPager|VerticalPager|SwipeToDismissBox|draggable|anchoredDraggable|detect\w*Drag\w*)\(/,
        not other_way?(sources, @swipes[file]),
        do: file
  end

  defp other_way?(sources, file) do
    Enum.any?(sources, fn {name, source} -> name == file and source =~ "customActions =" end)
  end

  # Each top-level function's name, with its annotations and body.
  defp functions(source) do
    for part <- Regex.split(~r/\n\n(?=\S)/, source),
        [name] <-
          Regex.scan(~r/^(?:\w+ )*fun (?:[\w.<>?]+\.)?(\w+)\(/m, part, capture: :all_but_first),
        do: {name, part}
  end
end
