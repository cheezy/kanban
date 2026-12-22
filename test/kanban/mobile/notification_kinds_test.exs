defmodule Kanban.Mobile.NotificationKindsTest do
  @moduledoc """
  Both apps' notification kinds match the `kind` the server puts on each push:
  iOS names a notification category by it (W2812) and Android a channel, which
  the person mutes in the device's settings (W2855). A push whose kind an app
  does not know gets no category there and the "other" channel here.
  """
  use ExUnit.Case, async: true

  alias Kanban.Notifications.PushSettings
  alias Kanban.Push.PayloadBuilder

  @mobile Path.expand("../../../mobile", __DIR__)
  @swift "ios/StrideKit/Sources/StrideKit/Push/NotificationKind.swift"
  @kotlin "android/core/push/src/main/kotlin/com/stridelikeaboss/core/push/NotificationKind.kt"

  # The quiet-hours summary is the one push that is not an event type.
  @summary_kind "quiet_hours_summary"

  test "NotificationKind has one case for each kind the server sends" do
    assert @swift |> read() |> swift_kinds() |> Enum.sort() == server_kinds()
  end

  test "the Android kinds match the server's kinds" do
    assert @kotlin |> read() |> kotlin_kinds() |> Enum.sort() == server_kinds()
  end

  test "the summary push carries the summary kind" do
    assert %{data: %{kind: @summary_kind}} =
             PayloadBuilder.summary(3, "en")
  end

  defp read(path), do: @mobile |> Path.join(path) |> File.read!()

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
