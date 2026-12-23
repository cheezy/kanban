defmodule KanbanWeb.AgentsLive.Components.LatestActivityTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Kanban.AgentActivity.ActivityEvent
  alias KanbanWeb.ActivityLog
  alias KanbanWeb.AgentsLive.Components.LatestActivity
  alias KanbanWeb.LocalTime

  @at ~U[2026-12-22 16:02:27.000000Z]
  @locales ~w(de en es fr ja pt zh)

  # An event of every state the list holds, as `{step, state, attrs}`.
  @events [
    {"after_doing", "started", [attempt: 2]},
    {"after_doing", "finished", [attempt: 2, duration_ms: 62_000]},
    {"after_doing", "failed", [attempt: 1, failed_command: "mix credo --strict"]},
    {"after_doing", "failed", [attempt: 3, reason_code: "timed_out"]},
    {"reviewer", "started", []},
    {"reviewer", "finished", [duration_ms: 220_000]},
    {"planner", "failed", []}
  ]

  # An entry as `Kanban.Agents.LatestActivity` makes it.
  defp entry(kind, attrs \\ []) do
    Map.merge(
      %{
        id: {kind, System.unique_integer([:positive])},
        kind: kind,
        at: @at,
        name: "claude-opus-5-5",
        owner_key: "7",
        task_id: 1,
        identifier: "W2522",
        title: "Download attachments on claim",
        step: nil,
        state: nil,
        attempt: nil,
        duration_ms: nil,
        reason_code: nil,
        failed_command: nil,
        source: nil
      },
      Map.new(attrs)
    )
  end

  defp event(step, state, attrs),
    do: entry(:event, [step: step, state: state, source: "live"] ++ attrs)

  defp render(entries) do
    (&LatestActivity.latest_activity/1)
    |> render_component(entries: entries)
    |> LazyHTML.from_fragment()
  end

  defp in_locale(locale, fun), do: Gettext.with_locale(KanbanWeb.Gettext, locale, fun)

  defp all(html, selector) do
    for node <- LazyHTML.query(html, selector),
        do: node |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  end

  defp count(html, selector), do: html |> LazyHTML.query(selector) |> Enum.count()

  defp style(html, selector),
    do: html |> LazyHTML.query(selector) |> LazyHTML.attribute("style") |> Enum.join()

  describe "latest_activity/1" do
    test "latest_activity/1 renders a started, a finished and a failed entry in words" do
      html = render(for {step, state, attrs} <- @events, do: event(step, state, attrs))

      assert all(html, "[data-entry-text]") == [
               "after_doing #2 started on W2522",
               "after_doing #2 passed on W2522",
               "after_doing #1 failed on W2522",
               "after_doing #3 timed out on W2522",
               "Review started on W2522",
               "Review finished on W2522",
               "Plan failed on W2522"
             ]

      assert all(html, "[data-entry-duration]") == ["1m 2s", "3m 40s"]
      assert all(html, "code[data-failing-command]") == ["mix credo --strict"]
      assert style(html, "code[data-failing-command]") =~ "var(--font-mono)"
      assert all(html, "h2") == ["Latest activity"]
      assert all(html, "[data-entry-agent]") == List.duplicate("claude-opus-5-5", 7)
    end

    test "names the task of a claim, a move to Review and a completion" do
      html = render([entry(:complete), entry(:review), entry(:claim)])

      assert all(html, "[data-entry-text]") ==
               ["Completed W2522", "Moved W2522 to Review", "Claimed W2522"]

      assert count(html, "[data-entry-duration], [data-failing-command]") == 0
    end

    test "names the goal of an after_goal outcome, whose task the goal is" do
      html = render([event("after_goal", "started", identifier: "G623", attempt: 1)])

      assert all(html, "[data-entry-text]") == ["after_goal #1 started on G623"]
    end

    test "shows how long a step or a hook took only when that is known" do
      html = render(for ms <- [nil, 0, 400], do: event("reviewer", "finished", duration_ms: ms))
      assert all(html, "[data-entry-duration]") == ["<1s"]

      failed = render([event("after_doing", "failed", attempt: 1, duration_ms: 12_000)])
      assert all(failed, "[data-entry-duration]") == ["12s"]
    end

    test "shows a command only for a hook that failed or timed out" do
      command = [attempt: 1, failed_command: "mix test"]

      shown =
        for {state, attrs} <- [
              {"failed", command},
              {"failed", [{:reason_code, "timed_out"} | command]},
              {"finished", command},
              {"failed", [attempt: 1, failed_command: ""]}
            ],
            do: [event("after_doing", state, attrs)] |> render() |> count("code")

      assert shown == [1, 1, 0, 0]
    end

    test "keeps the order it is given" do
      entries = for id <- ~w(W3 W1 W2), do: entry(:claim, identifier: id)

      assert entries |> render() |> all("[data-entry-text]") ==
               ["Claimed W3", "Claimed W1", "Claimed W2"]
    end

    test "shows the time in the viewer's own zone, through local_time" do
      LocalTime.put_timezone("America/Toronto")
      html = render([entry(:claim)])

      assert all(html, "[data-entry-time] time") ==
               [LocalTime.format(@at, :short_datetime, "America/Toronto")]

      assert html |> LazyHTML.query("time") |> LazyHTML.attribute("datetime") ==
               [LocalTime.utc_iso8601(@at)]
    end

    test "latest_activity/1 says there is no activity for an empty list" do
      html = render([])

      assert all(html, "[data-latest-activity-empty]") == ["No activity yet."]
      assert all(html, "h2") == ["Latest activity"]
      assert count(html, "ol, li") == 0
      assert count(render([entry(:claim)]), "[data-latest-activity-empty]") == 0
    end

    test "is a labelled section and no live region" do
      html = render([entry(:claim)])

      assert html |> LazyHTML.query("section") |> LazyHTML.attribute("aria-labelledby") ==
               html |> LazyHTML.query("h2") |> LazyHTML.attribute("id")

      assert count(html, "[aria-live], [role=log], [role=status], [role=alert]") == 0
    end
  end

  describe "text an agent sent" do
    test "latest_activity/1 renders a failing command holding markup as text" do
      command = ~s|<img src=x onerror="alert(1)"> [a](https://evil.test) **b**|
      html = render([event("after_doing", "failed", attempt: 1, failed_command: command)])

      assert all(html, "code[data-failing-command]") == [command]
      assert count(html, "code *") == 0
      assert count(html, "img, a, strong") == 0
    end

    test "renders an agent name holding markup as text" do
      name = "<script>alert('x')</script>"
      html = render([entry(:claim, name: name)])

      assert all(html, "[data-entry-agent]") == [name]
      assert count(html, "script") == 0
    end

    test "never shows a hook's output, a session key or a token" do
      extra = %{output: "SECRET-1", session_key: "SECRET-2", token: "SECRET-3"}
      entry = "after_doing" |> event("failed", attempt: 1) |> Map.merge(extra)

      refute render_component(&LatestActivity.latest_activity/1, entries: [entry]) =~ "SECRET"
    end

    # The width in pixels is the browser's; what a component can promise is that
    # nothing in an entry refuses to wrap or to shrink.
    test "lets a long name and a 200-character command wrap" do
      long = [
        name: String.duplicate("a", 120),
        attempt: 1,
        failed_command: String.duplicate("x", 200)
      ]

      html = render([event("after_doing", "failed", long)])

      assert style(html, "li") =~ "flex-wrap: wrap"
      assert style(html, "li") =~ "overflow-wrap: anywhere"

      for part <- ["li", "[data-entry-agent]", "[data-entry-text]", "code"] do
        assert {part, true} == {part, style(html, part) =~ "min-width: 0"}
        assert {part, false} == {part, style(html, part) =~ "nowrap"}
      end

      assert style(html, "code") =~ "max-width: 100%"
      assert style(html, "code") =~ "overflow-wrap: anywhere"
      assert all(html, "code") == [String.duplicate("x", 200)]
    end
  end

  describe "the languages" do
    @moments %{
      "de" => ["W2522 übernommen", "W2522 zur Überprüfung verschoben", "W2522 abgeschlossen"],
      "en" => ["Claimed W2522", "Moved W2522 to Review", "Completed W2522"],
      "es" => ["W2522 reclamada", "W2522 movida a Revisión", "W2522 completada"],
      "fr" => ["W2522 réservée", "W2522 déplacée en Révision", "W2522 terminée"],
      "ja" => ["W2522 をクレーム", "W2522 をレビューに移動", "W2522 を完了"],
      "pt" => ["W2522 reservada", "W2522 movida para Revisão", "W2522 concluída"],
      "zh" => ["已认领 W2522", "已将 W2522 移至审查", "已完成 W2522"]
    }

    @titles %{
      "de" => "Letzte Aktivitäten",
      "en" => "Latest activity",
      "es" => "Última actividad",
      "fr" => "Activité récente",
      "ja" => "最新のアクティビティ",
      "pt" => "Atividade mais recente",
      "zh" => "最新活动"
    }

    test "latest_activity/1 renders in all seven locales" do
      events = for {step, state, attrs} <- @events, do: event(step, state, attrs)
      english = in_locale("en", fn -> events |> render() |> all("[data-entry-text]") end)

      for locale <- @locales do
        {moments, texts, empty} =
          in_locale(locale, fn ->
            {render([entry(:claim), entry(:review), entry(:complete)]),
             events |> render() |> all("[data-entry-text]"), render([])}
          end)

        assert {locale, all(moments, "[data-entry-text]")} == {locale, @moments[locale]}
        assert {locale, all(empty, "h2")} == {locale, [@titles[locale]]}

        # Every sentence names the task, and none is left in English.
        assert Enum.all?(texts, &(&1 =~ "W2522"))
        refute Enum.any?(texts, &(&1 =~ "%{"))
        if locale != "en", do: refute(Enum.any?(texts, &(&1 in english)))
      end
    end

    # The longest German sentence, on a phone: it wraps, as nothing pins it to a line.
    test "a long German sentence is not kept on one line" do
      html =
        in_locale("de", fn ->
          render([event("before_review", "failed", attempt: 12, reason_code: "timed_out")])
        end)

      assert all(html, "[data-entry-text]") ==
               ["before_review #12 bei W2522: Zeitlimit überschritten"]

      refute style(html, "[data-entry-text]") =~ "nowrap"
      assert style(html, "[data-entry-text]") =~ "min-width: 0"
    end

    test "the wording is the activity log's for the same event" do
      for locale <- @locales, {step, state, attrs} <- @events do
        {name, log, panel} =
          in_locale(locale, fn ->
            entry = event(step, state, attrs)
            stored = struct!(ActivityEvent, [id: 1, step: step, state: state] ++ attrs)

            {ActivityLog.event_name(entry), log_text(%{stored | occurred_at: @at}),
             [entry] |> render() |> all("[data-entry-text]") |> hd()}
          end)

        # What the log says besides the name, such as "failed" or ": terminado".
        verb = log |> String.replace(name, "") |> String.trim()

        assert verb != ""
        assert {locale, step, panel =~ name} == {locale, step, true}

        assert {locale, step, state, panel, String.contains?(panel, verb)} ==
                 {locale, step, state, panel, true}
      end
    end

    defp log_text(event) do
      (&ActivityLog.activity_log/1)
      |> render_component(events: [event])
      |> LazyHTML.from_fragment()
      |> all("[data-event-text]")
      |> hd()
    end
  end
end
