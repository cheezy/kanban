defmodule KanbanWeb.ActivityLogTest do
  use ExUnit.Case, async: true
  use Gettext, backend: KanbanWeb.Gettext

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Kanban.AgentActivity.ActivityEvent
  alias KanbanWeb.ActivityLog
  alias KanbanWeb.LocalTime

  @at ~U[2026-12-18 15:42:11.000000Z]
  @locales ~w(de en es fr ja pt zh)

  defp render(events) do
    (&ActivityLog.activity_log/1)
    |> render_component(events: events)
    |> LazyHTML.from_fragment()
  end

  # Each row is keyed by its event id, so every hand-built event needs its own.
  defp event(step, state, attrs \\ []) do
    base = %ActivityEvent{
      id: System.unique_integer([:positive]),
      step: step,
      state: state,
      occurred_at: @at
    }

    struct!(base, attrs)
  end

  defp all(html, selector) do
    for node <- LazyHTML.query(html, selector),
        do: node |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  end

  defp count(html, selector), do: html |> LazyHTML.query(selector) |> Enum.count()

  describe "rows" do
    test "lists every step and hook event, oldest first" do
      html =
        render([
          event("claim", "finished"),
          event("before_doing", "started", attempt: 1),
          event("before_doing", "finished", attempt: 1, duration_ms: 41_000),
          event("explorer", "started"),
          event("explorer", "finished", duration_ms: 192_000),
          event("planner", "skipped", reason: "Small task"),
          event("reviewer", "failed"),
          event("after_doing", "failed", attempt: 2, failed_command: "mix test"),
          event("after_doing", "failed", attempt: 3, reason_code: "timed_out"),
          event("before_review", "skipped")
        ])

      assert all(html, "[data-event-text]") == [
               "Claim finished",
               "before_doing #1 started",
               "before_doing #1 passed",
               "Explore started",
               "Explore finished",
               "Plan skipped",
               "Review failed",
               "after_doing #2 failed",
               "after_doing #3 timed out",
               "before_review skipped"
             ]

      assert all(html, "[data-event-duration]") == ["41s", "3m 12s"]
      assert all(html, "[data-event-reason]") == ["Small task"]
      assert all(html, "code[data-failing-command]") == ["mix test"]
      assert count(html, ~s(li [data-state-icon][aria-hidden="true"])) == 10
      assert count(html, ~s(ol[aria-label="Activity log"])) == 1
    end

    test "ActivityLog renders times through local_time" do
      html = render([event("claim", "finished")])
      time = LazyHTML.query(html, "[data-event-time] time")

      assert LazyHTML.attribute(time, "datetime") == [LocalTime.utc_iso8601(@at)]
      assert LazyHTML.attribute(time, "title") == [LocalTime.format_full(@at)]
      assert all(html, "[data-event-time] time") == [LocalTime.format(@at, :short_datetime)]
    end

    test "shows the time in the viewer's own zone" do
      utc = all(render([event("claim", "finished")]), "time")
      LocalTime.put_timezone("America/Toronto")
      local = all(render([event("claim", "finished")]), "time")

      assert local == [LocalTime.format(@at, :short_datetime, "America/Toronto")]
      refute local == utc
    end

    test "no events render the empty line and no list" do
      html = render([])
      assert all(html, "[data-activity-log-empty]") == ["No activity yet."]
      assert count(html, "ol") == 0
    end
  end

  describe "event_state/1" do
    test "tells a hook that passed from a step that finished" do
      for step <- ~w(before_doing after_doing before_review after_review after_goal),
          do: assert(step |> event("finished") |> ActivityLog.event_state() == :passed)

      for step <- ~w(claim explorer planner implementation reviewer complete review_gate),
          do: assert(step |> event("finished") |> ActivityLog.event_state() == :done)
    end

    test "gives every other state" do
      assert "claim" |> event("started") |> ActivityLog.event_state() == :running
      assert "claim" |> event("skipped") |> ActivityLog.event_state() == :skipped
      assert "claim" |> event("failed") |> ActivityLog.event_state() == :failed

      assert "after_doing"
             |> event("failed", reason_code: "timed_out")
             |> ActivityLog.event_state() ==
               :timed_out
    end
  end

  describe "event_name/1" do
    test "is a hook with its attempt, and a step's own word" do
      assert "after_doing" |> event("failed", attempt: 2) |> ActivityLog.event_name() ==
               "after_doing #2"

      assert "explorer" |> event("started") |> ActivityLog.event_name() == "Explore"
      assert "reviewer" |> event("finished", attempt: 2) |> ActivityLog.event_name() == "Review"
    end
  end

  describe "text an agent sent" do
    test "ActivityLog escapes a reason containing a script tag" do
      reason = "<script>alert('x')</script>"
      html = render([event("planner", "skipped", reason: reason)])

      assert all(html, "[data-event-reason]") == [reason]
      assert count(html, "script") == 0
      assert count(html, "[data-event-reason] *") == 0
    end

    test "escapes a failing command containing markup" do
      command = ~s|<img src=x onerror="alert(1)">|
      html = render([event("after_doing", "failed", attempt: 1, failed_command: command)])

      assert all(html, "[data-failing-command]") == [command]
      assert count(html, "img") == 0
    end

    test "never turns a URL or Markdown in a reason into markup" do
      for reason <- ["https://evil.test/x", "[click](https://evil.test) **now**"] do
        html = render([event("planner", "skipped", reason: reason)])
        assert all(html, "[data-event-reason]") == [reason]
        assert count(html, "a, strong") == 0
      end
    end

    test "a failing command of exactly 200 characters with no spaces renders whole" do
      command = String.duplicate("x", 200)
      html = render([event("after_doing", "failed", attempt: 1, failed_command: command)])

      assert all(html, "[data-failing-command]") == [command]
      [row] = html |> LazyHTML.query("li") |> LazyHTML.attribute("style")
      assert row =~ "overflow-wrap: anywhere"
      assert row =~ "min-width: 0"
    end

    test "shows a failed hook's reason beside its command" do
      html =
        render([
          event("after_doing", "failed", attempt: 1, reason: "Two", failed_command: "mix test")
        ])

      assert all(html, "[data-event-reason]") == ["Two"]
      assert all(html, "[data-failing-command]") == ["mix test"]
    end
  end

  test "an event under one second and one over ten hours show their durations" do
    html =
      render([
        event("claim", "finished", duration_ms: 250),
        event("implementation", "finished", duration_ms: 37_800_000),
        event("before_review", "finished", duration_ms: 0)
      ])

    assert all(html, "[data-event-duration]") == ["<1s", "10h 30m"]
  end

  test "every sentence is translated in every locale" do
    events = [
      event("explorer", "started"),
      event("explorer", "finished"),
      event("explorer", "skipped"),
      event("explorer", "failed"),
      event("after_doing", "finished", attempt: 1),
      event("after_doing", "failed", attempt: 2, reason_code: "timed_out")
    ]

    endings = ["started", "finished", "skipped", "failed", "passed", "timed out"]

    for {text, ending} <- events |> render() |> all("[data-event-text]") |> Enum.zip(endings),
        do: assert(String.ends_with?(text, " " <> ending))

    for locale <- @locales -- ["en"] do
      {html, empty} =
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn -> {render(events), render([])} end)

      # The step's name is translated too, so each ending is checked by itself.
      for {text, ending} <- html |> all("[data-event-text]") |> Enum.zip(endings),
          do: refute(String.ends_with?(text, " " <> ending), "#{locale} keeps #{ending}")

      refute all(empty, "[data-activity-log-empty]") == ["No activity yet."]

      refute html |> LazyHTML.query("ol") |> LazyHTML.attribute("aria-label") == ["Activity log"]
    end
  end
end
