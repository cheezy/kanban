defmodule Kanban.Mobile.NotificationKindsTest do
  @moduledoc """
  Both apps' notification kinds match the `kind` the server puts on each push:
  iOS names a notification category by it (W2812) and Android a channel, which
  the person mutes in the device's settings (W2855). A push whose kind an app
  does not know gets no category there and the "other" channel here.

  The pushes Android's own tests make up are held to the server too, since a
  test of a push it never sends proves nothing (W2855).
  """
  use ExUnit.Case, async: true

  alias Kanban.Notifications.PushSettings
  alias Kanban.Push.PayloadBuilder

  @mobile Path.expand("../../../mobile", __DIR__)
  @swift "ios/StrideKit/Sources/StrideKit/Push/NotificationKind.swift"
  @kotlin "android/core/push/src/main/kotlin/com/stridelikeaboss/core/push/NotificationKind.kt"

  # The quiet-hours summary is the one push that is not an event type.
  @summary_kind "quiet_hours_summary"

  # Turned on from the web only, until version 1.1 of each app knows them (W3417).
  # An app that adds one takes it off its own list.
  @not_on_ios ~w(agent_hook_failed agent_silent)
  @not_on_android ~w(agent_hook_failed agent_silent)

  # A Kotlin call's arguments, with the calls inside them.
  @arguments ~S/(\((?:[^()"]|"(?:\\.|[^"\\])*"|(?1))*\))/

  test "NotificationKind has one case for each kind the server sends" do
    assert @swift |> read() |> swift_kinds() |> differences(@not_on_ios) == []
  end

  test "the Android kinds match the server's kinds" do
    assert @kotlin |> read() |> kotlin_kinds() |> differences(@not_on_android) == []
  end

  test "the server sends the kinds each app does not know yet" do
    assert @not_on_ios -- server_kinds() == []
    assert @not_on_android -- server_kinds() == []
  end

  test "a kind missing from one app only is reported for that app" do
    # The iPhone has added both kinds, Android neither of them.
    ios = server_kinds()
    android = server_kinds() -- ~w(agent_hook_failed agent_silent)

    assert differences(ios, []) == []
    assert differences(android, ~w(agent_hook_failed agent_silent)) == []

    assert differences(android, []) == [missing: "agent_hook_failed", missing: "agent_silent"]
  end

  test "a kind left out for an app that has it is reported, so its list is kept short" do
    assert differences(server_kinds(), ["agent_silent"]) == [unexpected: "agent_silent"]
  end

  test "a kind no list names, one the server never sends and one listed twice are reported" do
    kinds = server_kinds()

    assert differences(kinds -- ["mentioned"], []) == [missing: "mentioned"]
    assert differences(["task_archived" | kinds], []) == [unexpected: "task_archived"]
    assert differences(["mentioned" | kinds], []) == [unexpected: "mentioned"]
  end

  test "the summary push carries the summary kind" do
    assert %{data: %{kind: @summary_kind}} =
             PayloadBuilder.summary(3, "en")
  end

  test "a push an Android test makes up opens and collapses as the server's does" do
    assert Enum.flat_map(kotlin_tests(), &unlike_the_server/1) == []
  end

  test "a made-up push with another route is found" do
    assert [_push] = unlike(~S|message("kind" to "mentioned", "route" to "task/4812/comment/77")|)
    assert [_push] = unlike(~S|RouteKeys("mentioned", 5, null, route = "now")|)
    assert [_push] = unlike(~S|message("kind" to "quiet_hours_summary", "route" to "review")|)
  end

  test "a made-up push that collapses on another id is found, in a nested call too" do
    assert [_push] = unlike(~S|RouteKeys("mentioned", taskId = 5, collapseId = "mentioned:9")|)
    assert [_push] = unlike(~S|RouteKeys("mentioned", 5, 7, collapseId = "mentioned:9")|)

    assert [_push] =
             unlike(~S"""
             assertNull(
                 show(mapOf("kind" to "mentioned", "task_id" to "5", "collapse_id" to "mentioned:9"))
             )
             """)

    assert [_push] =
             unlike(
               ~S|RouteKeys("target_status_changed", 31, null, targetId = 32, collapseId = "target_status_changed:31")|
             )
  end

  test "a made-up push as the server sends it passes" do
    pushes = ~S"""
    message("kind" to "mentioned", "route" to "comments", "task_id" to "5", "collapse_id" to "mentioned:5")
    message("kind" to "quiet_hours_summary", "route" to "now")
    RouteKeys("target_status_changed", null, null, targetId = 31, collapseId = "target_status_changed:31")
    RouteKeys("mentioned", taskId = null, boardId = null, collapseId = "a")
    message("kind" to "task_archived", "route" to "example")
    message("kind" to "mentioned", "route" to "")
    """

    assert unlike(pushes) == []
  end

  # Never `**` from the project's root: it walks every module's build folder.
  defp kotlin_tests do
    for module <- ["core/push", "app"],
        set <- ["test", "androidTest"],
        path <- Path.wildcard("#{@mobile}/android/#{module}/src/#{set}/**/*.kt"),
        do: path
  end

  defp unlike_the_server(path) do
    for push <- path |> File.read!() |> unlike(), do: {Path.basename(path), push}
  end

  defp unlike(source) do
    source
    |> pushes()
    |> Enum.filter(&(&1["kind"] in server_kinds()))
    |> Enum.reject(&(route?(&1) and collapse_id?(&1)))
  end

  defp route?(%{"kind" => kind, "route" => route}) when route != "", do: route == route(kind)
  defp route?(_push), do: true

  defp route(@summary_kind), do: PayloadBuilder.summary(3, "en").data.route
  defp route(kind), do: kind |> String.to_existing_atom() |> PayloadBuilder.route()

  # An event collapses on its subject; a decision's id has a form of its own.
  defp collapse_id?(%{"kind" => kind, "collapse_id" => collapse_id} = push) do
    subject = if kind == "target_status_changed", do: push["target_id"], else: push["task_id"]

    case String.split(collapse_id, ":") do
      [^kind, id] when is_binary(subject) -> id == subject
      _other -> true
    end
  end

  defp collapse_id?(_push), do: true

  # The keys of each push, from a `RouteKeys(…)` or a call of `"key" to "value"` pairs.
  defp pushes(source) do
    # A lookahead, so a call inside another is found as well.
    ~r/\b(?=(\w+))\w+(?=#{String.replace(@arguments, "?1", "?2")})/
    |> Regex.scan(source, capture: :all_but_first)
    |> Enum.map(fn [name, arguments] -> keys(name, own(arguments)) end)
    |> Enum.filter(&is_map_key(&1, "kind"))
  end

  # The arguments themselves, without what the calls among them take.
  defp own(arguments) do
    @arguments |> Regex.compile!() |> Regex.replace(String.slice(arguments, 1..-2//1), "")
  end

  defp keys("RouteKeys", arguments) do
    arguments
    |> String.split(",")
    |> Enum.zip(["kind", "taskId"] ++ List.duplicate(nil, 10))
    |> Enum.flat_map(&route_key/1)
    |> Map.new()
  end

  defp keys(_name, arguments) do
    ~r/"(\w+)" to "([^"]*)"/
    |> Regex.scan(arguments, capture: :all_but_first)
    |> Map.new(&List.to_tuple/1)
  end

  # An argument's own name, or the one its position has.
  defp route_key({argument, position}) do
    case Regex.run(~r/\A\s*(?:(\w+) = )?(?:"([^"]*)"|(\d+))\s*\z/, argument) do
      [_, "" | value] -> named(position, value)
      [_, name | value] -> named(name, value)
      nil -> []
    end
  end

  defp named(nil, _value), do: []
  defp named(name, value), do: [{Macro.underscore(name), Enum.join(value)}]

  defp read(path), do: @mobile |> Path.join(path) |> File.read!()

  # How one app's kinds differ from the server's, without those that app lacks.
  defp differences(app_kinds, not_in_the_app) do
    expected = server_kinds() -- not_in_the_app

    Enum.map(expected -- app_kinds, &{:missing, &1}) ++
      Enum.map(app_kinds -- expected, &{:unexpected, &1})
  end

  defp server_kinds do
    PushSettings.push_events()
    |> Enum.map(&Atom.to_string/1)
    |> then(&[@summary_kind | &1])
    |> Enum.sort()
  end

  # A case's raw value is its string, or its name when it has none.
  defp swift_kinds(source) do
    ~r/^\s*case (\w+)(?: = "([^"]+)")?\s*$/m
    |> Regex.scan(source)
    |> Enum.map(fn
      [_, name] -> name
      [_, _name, raw] -> raw
    end)
  end

  # An entry's first argument, after the enum of the channel groups in the same file.
  defp kotlin_kinds(source) do
    [_groups, kinds] = String.split(source, "enum class NotificationKind(", parts: 2)

    ~r/^\s+[A-Z][A-Z_]*\(\s*"([^"]+)"/m
    |> Regex.scan(kinds, capture: :all_but_first)
    |> List.flatten()
  end
end
