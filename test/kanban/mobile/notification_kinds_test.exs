defmodule Kanban.Mobile.NotificationKindsTest do
  @moduledoc """
  The iOS app's notification kinds match the `kind` the server puts on each
  push (W2812). Each kind names a notification category, so a push whose kind
  the app does not know gets no category and its Open action.
  """
  use ExUnit.Case, async: true

  alias Kanban.Notifications.PushSettings
  alias Kanban.Push.PayloadBuilder

  @swift Path.expand(
           "../../../mobile/ios/StrideKit/Sources/StrideKit/Push/NotificationKind.swift",
           __DIR__
         )

  # The quiet-hours summary is the one push that is not an event type.
  @summary_kind "quiet_hours_summary"

  test "NotificationKind has one case for each kind the server sends" do
    server_kinds =
      PushSettings.push_events()
      |> Enum.map(&Atom.to_string/1)
      |> then(&[@summary_kind | &1])
      |> Enum.sort()

    assert @swift |> File.read!() |> swift_kinds() |> Enum.sort() == server_kinds
  end

  test "the summary push carries the summary kind" do
    assert %{data: %{kind: @summary_kind}} =
             PayloadBuilder.summary(3, "en")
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
end
