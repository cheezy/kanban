defmodule Kanban.Push.ProgressPayloadTest do
  use ExUnit.Case, async: true

  alias Kanban.Devices.Device
  alias Kanban.Push.APNs
  alias Kanban.Push.GoalProgress
  alias Kanban.Push.GoalProgressFollower
  alias Kanban.Push.ProgressPayload
  alias Kanban.Tasks.GoalCounts
  alias Kanban.Tasks.Task

  @at ~U[2026-12-31 10:00:00Z]
  @at_unix 1_798_711_200
  @counts %{total: 9, completed: 4, doing: 3, review: 2, blocked: 1}
  @none %{total: 0, completed: 0, doing: 0, review: 0, blocked: 0}

  # What APNs refuses a body beyond.
  @apns_limit 4096

  defp goal(attrs \\ []) do
    struct!(
      %Task{id: 4812, identifier: "G679", title: "Ship the 1.1 server", status: :open},
      attrs
    )
  end

  defp opts(extra), do: Keyword.merge([hide_titles: false, at: @at], extra)

  defp update(goal_attrs \\ [], counts \\ @counts, extra \\ []),
    do: goal_attrs |> goal() |> ProgressPayload.update(counts, opts(extra))

  defp finish(goal_attrs, counts \\ @counts, extra \\ []),
    do: goal_attrs |> goal() |> ProgressPayload.finish(counts, opts(extra))

  defp state(goal_attrs, counts \\ @counts),
    do: goal_attrs |> update(counts) |> ProgressPayload.state()

  defp shown_title(title), do: state(title: title)["title"]
  defp title_sent?(title), do: [title: title] |> state() |> Map.has_key?("title")

  # The bytes APNs is sent for a goal with this title: an end message, which has
  # every field.
  defp apple_body(title) do
    follower = %GoalProgressFollower{
      activity_token: "activity-token",
      device: %Device{platform: :ios}
    }

    payload = finish(title: title, identifier: String.duplicate("\"", 64))
    message = APNs.build_progress_notification(follower, payload, "com.example.app")

    Pigeon.json_library().encode!(message.payload)
  end

  describe "the state" do
    test "carries the goal's id, identifier, title, counts and time" do
      assert state([]) == %{
               "goal_id" => 4812,
               "identifier" => "G679",
               "title" => "Ship the 1.1 server",
               "total" => 9,
               "completed" => 4,
               "doing" => 3,
               "review" => 2,
               "blocked" => 1,
               "finished" => false,
               "at" => @at_unix
             }
    end

    test "carries nothing else a goal holds" do
      private = [description: "private-text", review_notes: "private-text", what: "private-text"]

      data = private |> update() |> ProgressPayload.string_data()

      refute private |> state() |> JSON.encode!() =~ "private-text"
      refute JSON.encode!(data) =~ "private-text"
    end

    test "a time with microseconds is still a whole number of seconds" do
      payload = update([], @counts, at: ~U[2026-12-31 10:00:00.987654Z])

      assert ProgressPayload.state(payload)["at"] == @at_unix
    end

    test "a payload with no time given is of now" do
      before = DateTime.utc_now()
      payload = ProgressPayload.update(goal(), @counts, hide_titles: false)

      assert DateTime.compare(payload.at, before) in [:eq, :gt]
      assert DateTime.diff(payload.at, before) < 5
    end

    test "a goal without an identifier is named by its id" do
      assert state(identifier: nil)["identifier"] == "#4812"
    end

    test "a goal whose identifier shows nothing is named by its id" do
      assert state(identifier: " \u200B ")["identifier"] == "#4812"
    end

    test "an identifier is capped as every push's is" do
      assert state(identifier: String.duplicate("G", 300))["identifier"] ==
               String.duplicate("G", 64)
    end
  end

  describe "hidden titles" do
    test "hidden titles leave the title out" do
      hidden = update([], @counts, hide_titles: true)
      state = ProgressPayload.state(hidden)

      refute Map.has_key?(state, "title")
      assert hidden.title == nil
      assert state["identifier"] == "G679"
    end

    test "hidden titles leave the title out of the Android data" do
      data = [] |> update(@counts, hide_titles: true) |> ProgressPayload.string_data()

      refute Map.has_key?(data, "title")
      refute JSON.encode!(data) =~ "Ship the"
    end

    test "hidden titles leave the title out of the last message" do
      hidden = finish([status: :completed], @counts, hide_titles: true)

      refute hidden |> ProgressPayload.state() |> Map.has_key?("title")
    end

    test "leaving hide_titles out raises" do
      assert_raise KeyError, fn -> ProgressPayload.update(goal(), @counts, at: @at) end
      assert_raise KeyError, fn -> ProgressPayload.finish(goal(), @counts, at: @at) end
    end

    test "a hide_titles that is not a boolean raises" do
      assert_raise FunctionClauseError, fn -> update([], @counts, hide_titles: nil) end
    end

    test "a goal with no title has none" do
      refute title_sent?(nil)
    end
  end

  describe "a title of 255 characters in a wide script" do
    test "the longest Japanese title keeps the body under 4 KB" do
      body = apple_body(String.duplicate("進", 255))

      assert byte_size(body) < @apns_limit

      assert JSON.decode!(body)["aps"]["content-state"]["title"] ==
               String.duplicate("進", 159) <> "…"
    end

    test "the longest title of four-byte characters keeps the body under 4 KB" do
      body = apple_body(String.duplicate("𠮷", 255))

      assert byte_size(body) < @apns_limit

      assert JSON.decode!(body)["aps"]["content-state"]["title"] ==
               String.duplicate("𠮷", 127) <> "…"
    end

    test "a title of long emoji sequences keeps the body under 4 KB" do
      assert byte_size(apple_body(String.duplicate("👨‍👩‍👧‍👦", 255))) < @apns_limit
    end

    test "a title whose one letter carries thousands of marks keeps the body under 4 KB" do
      assert byte_size(apple_body("ok a" <> String.duplicate("\u0301", 5000))) < @apns_limit
    end

    test "a title JSON has to escape keeps the body under 4 KB" do
      body = apple_body(String.duplicate("\"\\", 128))

      assert byte_size(body) < @apns_limit

      assert JSON.decode!(body)["aps"]["content-state"]["title"] ==
               String.duplicate("\"\\", 79) <> "\"…"
    end
  end

  describe "a cut title" do
    test "a cut title ends with an ellipsis and is valid text" do
      title = shown_title(String.duplicate("進", 255))

      assert String.ends_with?(title, "進…")
      assert String.valid?(title)
      assert String.length(title) == 160
    end

    test "a title of exactly 160 characters is not cut" do
      title = String.duplicate("a", 160)

      assert shown_title(title) == title
    end

    test "a title of 161 characters keeps 159 and an ellipsis" do
      assert shown_title(String.duplicate("a", 161)) == String.duplicate("a", 159) <> "…"
    end

    test "a title over 512 bytes is cut between whole characters, with the ellipsis inside the cap" do
      # Each family is one character of 25 bytes: 20 of them and the ellipsis
      # are 503 bytes, and 21 would be 528.
      family = "👨‍👩‍👧‍👦"
      title = shown_title(String.duplicate(family, 30))

      assert title == String.duplicate(family, 20) <> "…"
      assert byte_size(title) == 503
      assert String.valid?(title)
    end

    test "a title of exactly 512 bytes is not cut, and one byte more makes room for the ellipsis" do
      whole = String.duplicate("𠮷", 128)

      assert shown_title(whole) == whole
      assert shown_title(whole <> "a") == String.duplicate("𠮷", 127) <> "…"
    end

    test "no space is left before the ellipsis" do
      title = String.duplicate("a", 158) <> " " <> String.duplicate("b", 20)

      assert shown_title(title) == String.duplicate("a", 158) <> "…"
    end

    test "a title with nothing visible is left out, not sent as an ellipsis" do
      refute "\u200B" |> String.duplicate(200) |> title_sent?()
      refute " " |> String.duplicate(200) |> title_sent?()
    end

    test "a title of one character over the cap is left out, not sent as an ellipsis" do
      refute title_sent?("a" <> String.duplicate("\u0301", 5000))
    end

    test "a direction override and a line break in a title are taken out" do
      assert shown_title("Pay\u202E now\nplease") == "Pay now please"
    end

    test "invalid UTF-8 in a title is replaced" do
      assert shown_title("caf" <> <<0xE9>>) == "caf\uFFFD"
    end
  end

  describe "a goal with no tasks" do
    test "zero of zero is sent as zero" do
      zero = state([], @none)

      assert Map.take(zero, ["total", "completed", "doing", "review", "blocked"]) == %{
               "total" => 0,
               "completed" => 0,
               "doing" => 0,
               "review" => 0,
               "blocked" => 0
             }
    end

    test "zero of zero is sent as zero to Android too" do
      data = [] |> update(@none) |> ProgressPayload.string_data()

      assert Map.take(data, ["total", "completed", "doing", "review", "blocked"]) == %{
               "total" => "0",
               "completed" => "0",
               "doing" => "0",
               "review" => "0",
               "blocked" => "0"
             }
    end

    test "a goal with no tasks is never sent as complete" do
      assert state([status: :completed], @none)["finished"] == false

      last = finish([status: :completed], @none)
      assert last.finished == false
      assert ProgressPayload.string_data(last)["finished"] == "false"
    end

    test "an open goal with no tasks is not complete" do
      assert state([], @none)["finished"] == false
    end

    test "the counts of a goal with no children are accepted as they are" do
      assert state([], GoalCounts.counts([]))["total"] == 0
    end
  end

  describe "a finished goal" do
    test "a completed goal with tasks is finished" do
      done = %{@counts | completed: 9, doing: 0, review: 0, blocked: 0}

      assert state([status: :completed], done)["finished"] == true
    end

    test "an open goal whose tasks are all done is not finished" do
      done = %{@counts | completed: 9, doing: 0, review: 0, blocked: 0}

      assert state([], done)["finished"] == false
    end

    test "the last message of an open goal, such as an archived one, is not finished" do
      last = finish([])

      assert last.event == :end
      assert last.finished == false
    end
  end

  describe "the dismissal time" do
    test "the last message is dismissed four hours after its time unless told otherwise" do
      assert finish([]).dismiss_at == ~U[2026-12-31 14:00:00Z]
    end

    test "the last message takes the dismissal time it is given, a past one too" do
      past = ~U[2026-12-31 09:00:00Z]

      assert finish([], @counts, dismiss_at: past).dismiss_at == past
    end

    test "an update has none" do
      assert update().dismiss_at == nil
      assert update([], @counts, dismiss_at: @at).dismiss_at == nil
    end
  end

  describe "the Android data" do
    test "is the state as strings with the kind, the event and the collapse id" do
      payload = update()

      assert ProgressPayload.string_data(payload) == %{
               "kind" => "goal_progress",
               "event" => "update",
               "collapse_id" => "goal_progress:4812",
               "goal_id" => "4812",
               "identifier" => "G679",
               "title" => "Ship the 1.1 server",
               "total" => "9",
               "completed" => "4",
               "doing" => "3",
               "review" => "2",
               "blocked" => "1",
               "finished" => "false",
               "at" => "1798711200"
             }
    end

    test "the last message has the event end" do
      last = finish([])

      assert ProgressPayload.string_data(last)["event"] == "end"
    end
  end

  test "two goals never share a collapse id, and one goal's messages do" do
    assert [id: 1] |> update() |> ProgressPayload.collapse_id() == "goal_progress:1"
    assert [id: 2] |> update() |> ProgressPayload.collapse_id() == "goal_progress:2"
    assert [id: 1] |> finish() |> ProgressPayload.collapse_id() == "goal_progress:1"
  end

  test "a message is worth delivering for the 12 hours a follow lasts" do
    over = GoalProgress.ends_at(%GoalProgressFollower{started_at: @at})

    assert ProgressPayload.ttl_seconds() == DateTime.diff(over, @at)
  end

  test "inspecting a payload shows no title, identifier or count" do
    assert inspect(update()) == "#Kanban.Push.ProgressPayload<event: :update, goal_id: 4812, ...>"
  end
end
