defmodule Kanban.Push.AndroidMessageDocsTest do
  @moduledoc """
  Keeps the data keys listed under "The Android message" and "A goal's progress"
  in `docs/push-notifications.md` in step with what `Kanban.Push.FCM` sends,
  since that page is the contract the Android app is built from.
  """
  use ExUnit.Case, async: true

  alias Kanban.Devices.Device
  alias Kanban.Notifications.Notification
  alias Kanban.Push.FCM
  alias Kanban.Push.GoalProgressFollower
  alias Kanban.Push.PayloadBuilder
  alias Kanban.Push.ProgressPayload

  @update_events [
    :task_reviewed,
    :goal_completed,
    :target_status_changed,
    :mentioned,
    :agent_waiting,
    :agent_hook_failed,
    :agent_silent
  ]

  setup_all do
    %{
      keys: documented_keys("The Android message"),
      progress_keys: documented_keys("A goal's progress")
    }
  end

  defp documented_keys(heading) do
    [_before, rest] =
      "docs/push-notifications.md" |> File.read!() |> String.split("\n### #{heading}\n")

    [section | _after] = String.split(rest, "\n### ", parts: 2)

    for "| `" <> _cells = row <- String.split(section, "\n"),
        [_line, key] <- Regex.scan(~r/`([a-z_]+)`/, row |> String.split("|") |> Enum.at(1)),
        do: key
  end

  defp sent_keys(payload) do
    message = FCM.build_notification(%Device{platform: :android, push_token: "t"}, payload)
    Map.keys(message.data)
  end

  defp event_payload(type) do
    notification = %Notification{
      id: 501,
      event_type: type,
      board_id: 3,
      task_id: 4812,
      url_path: "/targets/977",
      metadata: %{
        "status" => "at_risk",
        "target_date" => "2026-12-01",
        "comment_id" => 9,
        "review_requested_at" => "2026-11-18T09:30:00Z"
      }
    }

    PayloadBuilder.build(notification, %{
      locale: "en",
      hide_titles: false,
      badge: 4,
      subject: %{identifier: "W2701", title: "Add seat count", name: "Q4 launch"},
      decision: nil
    })
  end

  test "the documented data keys are the ones the pushes carry", %{keys: keys} do
    events = PayloadBuilder.decision_events() ++ @update_events
    payloads = [PayloadBuilder.summary(3, "en") | Enum.map(events, &event_payload/1)]
    sent = payloads |> Enum.flat_map(&sent_keys/1) |> Enum.uniq()

    assert sent -- keys == [], "sent but not documented"
    assert keys -- sent == [], "documented but never sent"
  end

  test "each data key is documented once", %{keys: keys} do
    assert keys != []
    assert keys == Enum.uniq(keys)
  end

  test "the documented keys of a goal's progress are the ones it carries, each once", ctx do
    goal = %{id: 4812, identifier: "G679", title: "Ship it", status: :open}
    counts = %{total: 9, completed: 4, doing: 3, review: 2, blocked: 1}
    device = %Device{platform: :android, push_token: "t"}

    message =
      FCM.build_progress_notification(
        %GoalProgressFollower{device: device},
        ProgressPayload.update(goal, counts, hide_titles: false)
      )

    assert Enum.sort(ctx.progress_keys) == message.data |> Map.keys() |> Enum.sort()
  end
end
