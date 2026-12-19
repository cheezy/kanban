defmodule KanbanWeb.HooksListTest do
  use ExUnit.Case, async: true
  use Gettext, backend: KanbanWeb.Gettext

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.Steps
  alias KanbanWeb.HooksList

  @now ~U[2026-12-18 12:00:00.000000Z]
  @claimed_at ~U[2026-12-18 11:00:00.000000Z]
  @locales ~w(de en es fr ja pt zh)

  defp render(runs, opts \\ []) do
    assigns = Keyword.merge([runs: runs, now: @now], opts)
    (&HooksList.hooks_list/1) |> render_component(assigns) |> LazyHTML.from_fragment()
  end

  defp run(attrs) do
    Map.merge(
      %{
        hook: "after_doing",
        attempt: 1,
        state: "finished",
        running: false,
        started_at: DateTime.add(@now, -60),
        ended_at: @now,
        duration_ms: 48_000,
        failed_command: nil,
        timed_out: false
      },
      Map.new(attrs)
    )
  end

  defp running(attrs \\ []),
    do: run([state: "started", running: true, ended_at: nil, duration_ms: nil] ++ attrs)

  defp failed(attrs), do: run([state: "failed"] ++ attrs)

  defp text(html, selector) do
    html |> LazyHTML.query(selector) |> texts() |> Enum.join(" ")
  end

  defp texts(nodes),
    do: for(node <- nodes, do: node |> LazyHTML.text() |> String.split() |> Enum.join(" "))

  defp all(html, selector), do: html |> LazyHTML.query(selector) |> texts()
  defp count(html, selector), do: html |> LazyHTML.query(selector) |> Enum.count()

  defp event(id, attempt, state, seconds, attrs \\ []) do
    struct!(
      %ActivityEvent{
        id: id,
        step: "after_doing",
        state: state,
        attempt: attempt,
        occurred_at: DateTime.add(@claimed_at, seconds)
      },
      attrs
    )
  end

  describe "rows" do
    test "HooksList renders attempts #1 and #2 oldest first with their states" do
      html =
        render([failed(failed_command: "mix test", duration_ms: 72_000), run(attempt: 2)])

      assert all(html, "[data-hook-ref]") == ["after_doing #1", "after_doing #2"]
      assert all(html, "[data-hook-state]") == ["Failed", "Passed"]
      assert all(html, "[data-hook-duration]") == ["1m 12s", "48s"]
    end

    test "HooksList renders a timed-out run with its failing command" do
      html = render([failed(timed_out: true, failed_command: "mix test --cover")])
      assert text(html, "[data-hook-state]") == "Timed out"
      assert text(html, "code[data-failing-command]") == "mix test --cover"
      assert html |> LazyHTML.query("code") |> LazyHTML.attribute("style") |> hd() =~ "font-mono"
    end

    test "HooksList with no runs renders its empty line" do
      html = render([])
      assert text(html, "[data-hooks-empty]") == "No hooks have run yet."
      assert count(html, "ol") == 0
      assert count(html, "[data-hooks-output-note]") == 0
    end

    test "every state has its own icon and word" do
      runs = [
        running(),
        run([]),
        failed([]),
        failed(timed_out: true),
        run(state: "skipped"),
        run(state: "started")
      ]

      html = render(runs)

      assert all(html, "[data-hook-state]") ==
               ["Running", "Passed", "Failed", "Timed out", "Skipped", "No result reported"]

      icons =
        html |> LazyHTML.query("[data-state-icon] > span") |> LazyHTML.attribute("class")

      assert length(Enum.uniq(icons)) == 6
      assert count(html, ~s([data-state-icon][aria-hidden="true"])) == 6
    end

    test "a running row shows its start and the time elapsed at render" do
      started_at = DateTime.add(@now, -125)
      html = render([running(started_at: started_at)])

      assert html |> LazyHTML.query("time") |> LazyHTML.attribute("datetime") ==
               [KanbanWeb.LocalTime.utc_iso8601(started_at)]

      assert text(html, "[data-elapsed]") == "2m 5s"
      assert count(html, "[data-hook-duration]") == 0
    end

    test "measures a running row to the present when no time is given" do
      html = render([running(started_at: DateTime.add(DateTime.utc_now(), -3_660))], now: nil)
      assert text(html, "[data-elapsed]") == "1h 1m"
    end

    test "a run from a result payload has no attempt, and an unmeasured 0 shows a dash" do
      html = render([run(attempt: nil, started_at: nil, duration_ms: 0)])
      assert text(html, "[data-hook-ref]") == "after_doing"
      assert text(html, "[data-hook-duration]") == "—"
    end

    test "each row and the list say where the output stays" do
      html = render([run(hook: "before_review")])

      assert html |> LazyHTML.query("li") |> LazyHTML.attribute("title") == [
               "The hook's output stays on the agent's machine, in .stride/.hook-result-before_review.json."
             ]

      assert text(html, "[data-hooks-output-note]") =~ ".stride/.hook-result-<hook>.json"
      assert count(html, ~s(ol[aria-label="Hook runs"])) == 1
    end
  end

  describe "a failing command" do
    test "a command of exactly 200 characters with no spaces renders whole" do
      command = String.duplicate("x", 200)

      for timed_out <- [false, true] do
        html = render([failed(timed_out: timed_out, failed_command: command)])
        assert text(html, "[data-failing-command]") == command
      end
    end

    test "a command with no spaces can wrap anywhere and never widens its row" do
      html = render([failed(failed_command: String.duplicate("/a", 100))])
      [style] = html |> LazyHTML.query("[data-failing-command]") |> LazyHTML.attribute("style")

      for rule <- ["overflow-wrap: anywhere", "max-width: 100%", "min-width: 0"],
          do: assert(style =~ rule)

      refute style =~ "nowrap"
      refute style =~ "ellipsis"
    end

    test "200 characters that are wider than a byte render whole" do
      command = String.duplicate("試", 200)
      html = render([failed(failed_command: command)])
      assert text(html, "[data-failing-command]") == command
    end

    test "is shown only for a failed or timed-out run" do
      for run <- [running(), run([]), run(state: "skipped"), run(state: "started")] do
        html = render([%{run | failed_command: "mix test"}])
        assert count(html, "[data-failing-command]") == 0
      end
    end

    test "a failure that reported no command shows none" do
      for command <- [nil, ""] do
        html = render([failed(failed_command: command)])
        assert text(html, "[data-hook-state]") == "Failed"
        assert count(html, "[data-failing-command]") == 0
      end
    end

    test "a command holding markup renders as escaped text" do
      for command <- ["<script>alert(1)</script>", ~s(echo "<b>x</b>" && <img src=x>)] do
        html = render([failed(failed_command: command)])
        assert text(html, "[data-failing-command]") == command
        assert count(html, "[data-failing-command] *") == 0
        assert count(html, "script") == 0
      end
    end

    test "shows nothing a run carries besides its command" do
      html =
        render([failed(failed_command: "mix test") |> Map.put(:output, "SECRET-OUTPUT")])

      refute LazyHTML.to_html(html) =~ "SECRET-OUTPUT"
    end
  end

  describe "a hook still running when its next attempt starts" do
    test "the earlier attempt shows that no result was reported, not Running" do
      html =
        [event(1, 1, "started", 10), event(2, 2, "started", 90)]
        |> Steps.hooks(@claimed_at)
        |> render()

      assert all(html, "[data-hook-ref]") == ["after_doing #1", "after_doing #2"]
      assert all(html, "[data-hook-state]") == ["No result reported", "Running"]
      assert count(html, "[data-running-time]") == 1
    end

    test "the earlier attempt shows a dash for its duration and no command" do
      html = render([run(state: "started", duration_ms: nil, ended_at: nil), running(attempt: 2)])
      assert all(html, "[data-hook-duration]") == ["—"]
      assert count(html, "[data-failing-command]") == 0
    end

    test "the live region announces the next attempt's start" do
      runs = [run(state: "started", duration_ms: nil), running(attempt: 2)]
      assert text(render(runs), "[data-hooks-announcement]") == "after_doing #2 running"
    end

    test "the next attempt's result is shown while the first stays without one" do
      html =
        [
          event(1, 1, "started", 10),
          event(2, 2, "started", 90),
          event(3, 2, "finished", 130, duration_ms: 40_000)
        ]
        |> Steps.hooks(@claimed_at)
        |> render()

      assert all(html, "[data-hook-state]") == ["No result reported", "Passed"]
      assert all(html, "[data-hook-duration]") == ["—", "40s"]
    end

    test "a claim that ended with its hook unreported shows no run as running" do
      html =
        [event(1, 1, "started", 10)] |> Steps.hooks(@claimed_at, ended: true) |> render()

      assert all(html, "[data-hook-state]") == ["No result reported"]
      assert text(html, "[data-hooks-announcement]") == ""
    end
  end

  describe "the live region" do
    test "is polite, and is there before any hook has run" do
      html = render([])
      assert count(html, ~s([role="status"][aria-live="polite"])) == 1
      assert text(html, "[data-hooks-announcement]") == ""
    end

    test "announces the newest run's start, pass, failure and time-out" do
      for {newest, announced} <- [
            {running(attempt: 2), "after_doing #2 running"},
            {run(attempt: 2), "after_doing #2 passed"},
            {failed(attempt: 2, failed_command: "mix test"), "after_doing #2 failed"},
            {failed(attempt: 2, timed_out: true), "after_doing #2 timed out"}
          ] do
        assert HooksList.announcement([failed([]), newest]) == announced
      end
    end

    test "says nothing for a skipped run" do
      assert HooksList.announcement([run([]), run(state: "skipped")]) == ""
    end

    test "keeps the same text as a running hook's elapsed time grows" do
      runs = [running()]
      later = render(runs, now: DateTime.add(@now, 600))

      assert text(render(runs), "[data-hooks-announcement]") ==
               text(later, "[data-hooks-announcement]")

      refute text(render(runs), "[data-elapsed]") == text(later, "[data-elapsed]")
    end
  end

  test "every string of the list is translated in every locale" do
    runs = [
      running(),
      run([]),
      failed([]),
      failed(timed_out: true),
      run(state: "skipped"),
      run(state: "started")
    ]

    english = render(runs)

    for locale <- @locales -- ["en"] do
      {html, empty} =
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn -> {render(runs), render([])} end)

      for selector <- ["[data-hook-state]", "[data-hooks-output-note]"],
          {translated, source} <- html |> all(selector) |> Enum.zip(all(english, selector)),
          do: refute(translated == source, "#{locale} does not translate #{source}")

      refute text(empty, "[data-hooks-empty]") == "No hooks have run yet."
      refute html |> LazyHTML.query("ol") |> LazyHTML.attribute("aria-label") == ["Hook runs"]
    end
  end
end
