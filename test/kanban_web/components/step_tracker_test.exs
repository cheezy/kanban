defmodule KanbanWeb.StepTrackerTest do
  use ExUnit.Case, async: true
  use Gettext, backend: KanbanWeb.Gettext

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.Steps
  alias Kanban.AgentActivity.Steps.Step
  alias KanbanWeb.StepTracker

  @now ~U[2026-12-18 12:00:00.000000Z]
  @locales ~w(de en es fr ja pt zh)

  defp render(steps, opts \\ []) do
    assigns = Keyword.merge([steps: steps, needs_review: true, now: @now], opts)
    (&StepTracker.step_tracker/1) |> render_component(assigns) |> LazyHTML.from_fragment()
  end

  defp step(name, attrs \\ []), do: struct!(%Step{name: name, status: :done}, attrs)

  defp text(html, selector) do
    html |> LazyHTML.query(selector) |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  end

  defp names(html) do
    html |> LazyHTML.query("li[data-step]") |> LazyHTML.attribute("data-step")
  end

  defp count(html, selector), do: html |> LazyHTML.query(selector) |> Enum.count()

  defp styles(html, selector), do: html |> LazyHTML.query(selector) |> LazyHTML.attribute("style")

  defp style(html, selector) do
    assert [style] = styles(html, selector)
    style
  end

  # The names of the steps drawn on the running step's tinted background.
  defp highlighted(html) do
    html
    |> LazyHTML.query(~s|li[style*="background: var(--st-doing-soft)"]|)
    |> LazyHTML.attribute("data-step")
  end

  # A step without any part of the running step's look.
  defp assert_plain(html, item) do
    assert style(html, item) =~ "border: 1px solid transparent;"
    refute style(html, item) =~ "background"
    assert style(html, "#{item} [data-step-name]") =~ "font-size: 12px; font-weight: 600;"
    refute style(html, "#{item} [data-step-state]") =~ "background"
  end

  describe "step states" do
    test "StepTracker renders done, running, skipped, failed and not-reached steps with labels" do
      html =
        render([
          step("claim", duration_ms: 4_000),
          step("explorer", status: :skipped, reason: "Small task"),
          step("implementation", status: :current, started_at: DateTime.add(@now, -980)),
          step("after_doing", status: :failed, duration_ms: 61_000),
          step("complete", status: :pending)
        ])

      for {name, state} <- [
            {"claim", "Done"},
            {"explorer", "Skipped"},
            {"implementation", "Running"},
            {"after_doing", "Failed"},
            {"complete", "Not reached"}
          ] do
        assert text(html, ~s([data-step="#{name}"] [data-step-state])) == state
        assert count(html, ~s([data-step="#{name}"] [data-state-icon] > span)) == 1
      end

      assert text(html, ~s([data-step="claim"] [data-step-duration])) == "4s"
      assert text(html, ~s([data-step="after_doing"] [data-step-duration])) == "1m 1s"
      assert text(html, ~s([data-step="implementation"] [data-elapsed])) == "16m 20s"
    end

    test "every state has its own icon" do
      icons =
        for status <- [:done, :current, :skipped, :failed, :pending] do
          [step("claim", status: status, started_at: @now)]
          |> render()
          |> LazyHTML.query("[data-state-icon] > span")
          |> LazyHTML.attribute("class")
        end

      assert length(Enum.uniq(icons)) == 5
    end

    test "the icons are hidden from assistive technology and the list is named" do
      html = render([step("claim")])
      assert count(html, ~s([data-state-icon][aria-hidden="true"])) == 1
      assert count(html, ~s(ol[aria-label="Workflow steps"])) == 1
    end

    test "only the running step is marked as the current one" do
      html = render([step("claim"), step("explorer", status: :current, started_at: @now)])
      assert count(html, ~s([data-step="explorer"][aria-current="step"])) == 1
      assert count(html, "[aria-current]") == 1
    end

    test "the running step has the highlight, the large name and the Running badge" do
      html = render([step("claim"), step("explorer", status: :current, started_at: @now)])

      item = style(html, "li[data-step=explorer]")
      assert item =~ "background: var(--st-doing-soft)"
      assert item =~ "border: 1px solid var(--st-doing)"

      name = style(html, "li[data-step=explorer] [data-step-name]")
      assert name =~ "font-size: 14px"
      assert name =~ "font-weight: 700"

      badge = style(html, "li[data-step=explorer] [data-step-state]")
      assert badge =~ "background: var(--st-doing)"
      assert badge =~ "color: var(--st-doing-soft)"
      assert badge =~ "border-radius: 999px"

      assert text(html, "li[data-step=explorer] [data-step-name]") == "Explore"
      assert text(html, "li[data-step=explorer] [data-step-state]") == "Running"
      assert count(html, "li[data-step=explorer] [data-state-icon=current]") == 1
      assert count(html, "li[data-step=explorer] [data-running-time] time") == 1
      assert count(html, "li[data-step=explorer] [data-elapsed]") == 1
    end

    test "no done, skipped, failed or pending step has the highlight" do
      others = [:done, :skipped, :failed, :pending]
      steps = for status <- others, do: step(to_string(status), status: status)
      html = render([step("planner", status: :current) | steps])

      assert highlighted(html) == ["planner"]
      for status <- others, do: assert_plain(html, "li[data-status=#{status}]")
    end

    test "a failed step stays red and has no highlight" do
      html = render([step("after_doing", status: :failed, reason: "Credo failed")])

      assert_plain(html, "li[data-step=after_doing]")
      assert style(html, "[data-step-state]") =~ "color: var(--st-blocked)"
      assert style(html, "[data-state-icon]") =~ "color: var(--st-blocked)"
      assert text(html, "[data-step-reason]") == "Credo failed"
    end

    test "a list with no running step has no highlight" do
      replay = [step("claim"), step("explorer", status: :skipped), step("complete")]
      between_steps = [step("claim"), step("explorer"), step("planner", status: :pending)]

      for steps <- [replay, between_steps] do
        html = render(steps)
        assert highlighted(html) == []
        assert count(html, "[aria-current]") == 0
        for name <- names(html), do: assert_plain(html, "li[data-step=#{name}]")
      end
    end

    test "a running step whose start is not known is still highlighted" do
      html = render([step("claim"), step("planner", status: :current, started_at: nil)])

      assert highlighted(html) == ["planner"]
      assert style(html, "li[data-step=planner] [data-step-name]") =~ "font-size: 14px"
      assert text(html, "li[data-step=planner] [data-step-state]") == "Running"
      assert count(html, "[data-running-time]") == 0
    end

    test "every step has the same box, so the highlight moves none of them" do
      statuses = [:done, :current, :skipped, :failed, :pending]
      html = render(for status <- statuses, do: step(to_string(status), status: status))

      boxes =
        for style <- styles(html, "li[data-step]") do
          assert style =~ "border: 1px solid "
          String.replace(style, ~r/ (border|background): [^;]*;/, "")
        end

      assert [box] = Enum.uniq(boxes)
      assert box =~ "box-sizing: border-box"
      assert box =~ "flex: 0 1 136px"

      assert [_one] =
               html
               |> styles("[data-step-name]")
               |> Enum.map(&Regex.run(~r/line-height: [^;]*;/, &1))
               |> Enum.uniq()
    end

    test "two steps, or one with a reason, fit across the narrowest side panel" do
      html = render([step("claim"), step("explorer", status: :skipped, reason: "Small task")])

      # A 300px panel less the part's 18px padding and 1px border on each side,
      # and with the list's negative margins.
      width = 300 - 2 * 19 + 2 * 9
      assert style(html, "ol") =~ "margin: 0 -9px"
      assert style(html, "ol") =~ "gap: 2px 6px"

      [one, with_reason] =
        for style <- styles(html, "li[data-step]") do
          [_, basis] = Regex.run(~r/flex: 0 1 (\d+)px/, style)
          String.to_integer(basis)
        end

      assert 2 * one + 6 == with_reason
      assert with_reason <= width
    end

    test "a running step shows its local start time" do
      started_at = DateTime.add(@now, -90)
      html = render([step("planner", status: :current, started_at: started_at)])

      assert html
             |> LazyHTML.query("[data-running-time] time")
             |> LazyHTML.attribute("datetime") == [KanbanWeb.LocalTime.utc_iso8601(started_at)]

      assert text(html, "[data-elapsed]") == "1m 30s"
    end

    test "a running step whose start is not known shows no time" do
      html = render([step("planner", status: :current, started_at: nil)])
      assert text(html, "[data-step-state]") == "Running"
      assert count(html, "[data-running-time]") == 0
    end

    test "measures a running step to the present when no time is given" do
      started_at = DateTime.add(DateTime.utc_now(), -7_260)
      html = render([step("planner", status: :current, started_at: started_at)], now: nil)
      assert text(html, "[data-elapsed]") == "2h 1m"
    end

    test "a step whose duration is not known shows a dash, and one not reached shows nothing" do
      html = render([step("claim"), step("complete", status: :pending)])
      assert text(html, ~s([data-step="claim"] [data-step-duration])) == "—"
      assert count(html, ~s([data-step="complete"] [data-step-duration])) == 0
    end

    test "a step with two times and no duration shows the time between them" do
      gate = [started_at: @now, ended_at: DateTime.add(@now, 5_400)]
      html = render([step("review_gate", gate)])
      assert text(html, "[data-step-duration]") == "1h 30m"
    end

    test "a reported duration wins over the two times" do
      times = [started_at: @now, ended_at: DateTime.add(@now, 60)]

      assert text(render([step("claim", [duration_ms: 4_000] ++ times)]), "[data-step-duration]") ==
               "4s"

      assert text(render([step("claim", [duration_ms: 0] ++ times)]), "[data-step-duration]") ==
               "—"
    end

    test "shows a dash when a time is missing, the two are equal or the end is first" do
      for times <- [
            [started_at: @now],
            [ended_at: @now],
            [started_at: @now, ended_at: @now],
            [started_at: @now, ended_at: DateTime.add(@now, -5)]
          ] do
        assert text(render([step("review_gate", times)]), "[data-step-duration]") == "—"
      end
    end

    test "no steps render the empty line and no list" do
      html = render([])
      assert text(html, "[data-step-tracker-empty]") == "No steps recorded yet."
      assert count(html, "ol") == 0
    end
  end

  describe "review gate" do
    test "StepTracker omits the review gate when needs_review is false" do
      steps = [step("before_review"), step("review_gate", status: :pending)]
      assert names(render(steps, needs_review: false)) == ["before_review"]
      assert names(render(steps, needs_review: true)) == ["before_review", "review_gate"]
    end

    test "keeps every other step when needs_review is false" do
      steps = for name <- ActivityEvent.steps(), do: step(name)

      assert names(render(steps, needs_review: false)) ==
               ActivityEvent.steps() -- ["review_gate"]
    end

    test "a tracker left with no steps shows the empty line" do
      html = render([step("review_gate")], needs_review: false)
      assert count(html, "[data-step-tracker-empty]") == 1
    end
  end

  describe "reasons" do
    test "shows why a step was skipped or failed" do
      html =
        render([
          step("explorer", status: :skipped, reason: "One file"),
          step("planner", status: :failed, reason: "Agent crashed")
        ])

      assert text(html, ~s([data-step="explorer"] [data-step-reason])) == "One file"
      assert text(html, ~s([data-step="planner"] [data-step-reason])) == "Agent crashed"
    end

    test "falls back to the reason code when there is no text" do
      for reason <- [nil, "", "  "] do
        html =
          render([step("explorer", status: :skipped, reason: reason, reason_code: "ran_inline")])

        assert text(html, "[data-step-reason]") == "ran_inline"
      end
    end

    test "shows no reason for a skipped step without one, or for a finished step" do
      html = render([step("explorer", status: :skipped), step("planner", reason: "ignored")])
      assert count(html, "[data-step-reason]") == 0
    end

    test "a reason holding markup renders as escaped text" do
      for reason <- [
            "<script>alert(1)</script>",
            ~s(<a href="https://evil.test">x</a>),
            "**bold** [x](y)"
          ] do
        html = render([step("explorer", status: :skipped, reason: reason)])
        assert text(html, "[data-step-reason]") == reason
        assert count(html, "[data-step-reason] *") == 0
      end
    end

    test "reason_text/1 never shows the timed_out code" do
      assert StepTracker.reason_text(%{reason: nil, reason_code: "timed_out"}) == nil
      assert StepTracker.reason_text(%{reason: "Slow", reason_code: "timed_out"}) == "Slow"
      assert StepTracker.reason_text(%{reason: nil, reason_code: nil}) == nil
    end
  end

  describe "a step under one second and one over ten hours" do
    test "shows a duration under one second as under a second" do
      for ms <- [1, 400, 999] do
        html = render([step("claim", duration_ms: ms)])
        assert text(html, "[data-step-duration]") == "<1s"
      end
    end

    test "shows exactly one second as one second" do
      assert StepTracker.duration(1_000) == "1s"
      assert StepTracker.duration(1_999) == "1s"
    end

    test "shows a duration over ten hours in hours and minutes" do
      html = render([step("implementation", duration_ms: (10 * 3_600 + 5 * 60 + 59) * 1_000)])
      assert text(html, "[data-step-duration]") == "10h 5m"
    end

    test "changes unit exactly at a minute, an hour and a day" do
      assert StepTracker.duration(59_999) == "59s"
      assert StepTracker.duration(60_000) == "1m 0s"
      assert StepTracker.duration(3_599_999) == "59m 59s"
      assert StepTracker.duration(3_600_000) == "1h 0m"
      assert StepTracker.duration(86_399_999) == "23h 59m"
      assert StepTracker.duration(86_400_000) == "1d 0h"
      assert StepTracker.duration(183_600_000) == "2d 3h"
    end

    test "treats 0, a negative number and nil as not known" do
      for ms <- [0, -1, nil], do: assert(StepTracker.duration(ms) == nil)
    end

    test "a step running for over ten hours, or just started, shows its elapsed time" do
      assert @now |> DateTime.add(-36_900) |> StepTracker.elapsed(@now) == "10h 15m"
      assert @now |> DateTime.add(-300, :millisecond) |> StepTracker.elapsed(@now) == "<1s"
      assert StepTracker.elapsed(@now, @now) == "<1s"
    end

    test "a start ahead of now never shows a negative time" do
      assert @now |> DateTime.add(30) |> StepTracker.elapsed(@now) == "<1s"
    end
  end

  describe "translated step names" do
    test "Components render the step names in ja" do
      html =
        Gettext.with_locale(KanbanWeb.Gettext, "ja", fn ->
          render(for name <- ActivityEvent.steps(), do: step(name))
        end)

      for {name, label} <- [
            {"claim", "取得"},
            {"explorer", "調査"},
            {"planner", "計画"},
            {"implementation", "実装"},
            {"reviewer", "レビュー"},
            {"complete", "完了"},
            {"review_gate", "レビューゲート"},
            {"before_doing", "before_doing"}
          ] do
        assert text(html, ~s([data-step="#{name}"] [data-step-name])) == label
      end
    end

    test "every locale names every step, and only English keeps the English names" do
      own = ~w(claim explorer planner implementation reviewer complete review_gate)
      english = Enum.map(own, &StepTracker.step_label/1)

      for locale <- @locales -- ["en"] do
        labels =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            Enum.map(own, &StepTracker.step_label/1)
          end)

        assert Enum.all?(labels, &(String.trim(&1) != ""))
        assert length(Enum.uniq(labels)) == length(own), "#{locale} repeats a step name"
        assert labels != english
      end
    end

    test "a long name can wrap and shrink inside its step in German and Japanese" do
      for locale <- ~w(de ja) do
        html =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            render([step("review_gate"), step("implementation")])
          end)

        for style <- html |> LazyHTML.query("li[data-step]") |> LazyHTML.attribute("style") do
          assert style =~ "overflow-wrap: anywhere"
          assert style =~ "min-width: 0"
          assert style =~ "max-width: 100%"
          refute style =~ "nowrap"
        end
      end
    end

    test "a long highlighted name can wrap and shrink inside its step in German and Japanese" do
      for {locale, name} <- [{"de", "Implementierung"}, {"ja", "レビューゲート"}] do
        html =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            render([
              step("implementation", status: :current, started_at: @now),
              step("review_gate", status: :current, started_at: @now)
            ])
          end)

        assert text(html, "[data-step-name]") =~ name

        for style <- styles(html, "li[aria-current]") do
          assert style =~ "background: var(--st-doing-soft)"
          assert style =~ "overflow-wrap: anywhere"
          assert style =~ "min-width: 0"
          assert style =~ "max-width: 100%"
        end

        inner = styles(html, "li [data-step-name]") ++ styles(html, "li [data-step-state]")
        assert length(inner) == 4
        for style <- inner, do: refute(style =~ ~r/nowrap|overflow|width/)
      end
    end

    test "durations use one style of unit in German, Spanish and French" do
      for {locale, labels} <- [
            {"de", ["41 Sek.", "3 Min. 12 Sek.", "10 Std. 5 Min."]},
            {"es", ["41 s", "3 min 12 s", "10 h 5 min"]},
            {"fr", ["41 s", "3 min 12 s", "10 h 5 min"]}
          ] do
        assert labels ==
                 Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
                   Enum.map([41_000, 192_000, 36_300_000], &StepTracker.duration/1)
                 end)
      end
    end

    test "every state word is translated in every locale" do
      statuses = [:done, :current, :skipped, :failed, :pending]
      steps = for status <- statuses, do: step("claim", status: status)
      words = &for(node <- LazyHTML.query(&1, "[data-step-state]"), do: LazyHTML.text(node))
      english = steps |> render() |> words.()

      for locale <- @locales -- ["en"] do
        html = Gettext.with_locale(KanbanWeb.Gettext, locale, fn -> render(steps) end)

        for {translated, source} <- html |> words.() |> Enum.zip(english),
            do: refute(translated == source, "#{locale} does not translate #{source}")
      end
    end

    test "a hook and an unknown step keep their own name" do
      for name <- ~w(before_doing after_doing before_review after_review after_goal other),
          do: assert(StepTracker.step_label(name) == name)
    end
  end

  test "hook_step?/1 is true for the hooks alone" do
    for name <- ActivityEvent.hook_steps() ++ ActivityEvent.result_steps(),
        do: assert(StepTracker.hook_step?(name))

    for name <- ~w(claim explorer implementation complete review_gate other),
        do: refute(StepTracker.hook_step?(name))
  end

  test "renders the steps Steps.build/3 returns" do
    claimed_at = DateTime.add(@now, -600)

    events = [
      %ActivityEvent{id: 1, step: "before_doing", state: "started", occurred_at: claimed_at},
      %ActivityEvent{
        id: 2,
        step: "before_doing",
        state: "finished",
        duration_ms: 41_000,
        occurred_at: DateTime.add(claimed_at, 41)
      }
    ]

    html = events |> Steps.build(claimed_at, needs_review: false) |> render(needs_review: false)
    assert text(html, ~s([data-step="before_doing"] [data-step-state])) == "Done"
    assert text(html, ~s([data-step="before_doing"] [data-step-duration])) == "41s"
    assert text(html, ~s([data-step="complete"] [data-step-state])) == "Not reached"
  end

  describe "strip variant" do
    @strip_names ~w(claim before_doing explore plan implement review after_doing complete)

    defp strip(statuses, opts \\ []) do
      steps = Enum.map(@strip_names, &%{name: &1, status: Map.get(statuses, &1, :pending)})
      assigns = Keyword.merge([steps: steps, variant: :strip, now: @now], opts)
      (&StepTracker.step_tracker/1) |> render_component(assigns) |> LazyHTML.from_fragment()
    end

    test "StepTracker strip variant renders eight segments with done, current, skipped, failed and not reached" do
      html =
        strip(%{
          "claim" => :done,
          "before_doing" => :done,
          "explore" => :skipped,
          "plan" => :skipped,
          "implement" => :current,
          "review" => :failed
        })

      assert names(html) == @strip_names

      assert html |> LazyHTML.query("li[data-step]") |> LazyHTML.attribute("data-status") ==
               ~w(done done skipped skipped current failed pending pending)

      for state <- ~w(done current skipped failed pending) do
        assert count(html, "li[data-status=#{state}] [data-state-icon=#{state}]") >= 1
        assert count(html, "li[data-status=#{state}] [data-step-bar]") >= 1
      end

      assert count(html, ~s(li[aria-current="step"])) == 1
      assert count(html, "[data-variant=strip]") == 1
    end

    test "the strip variant renders the same markup as before" do
      assigns = [steps: [%{name: "implement", status: :current}], variant: :strip]

      # The whole markup, so nothing of the full list's highlight can reach a tile.
      assert (&StepTracker.step_tracker/1) |> render_component(assigns) |> String.split() ==
               String.split("""
               <ol data-step-tracker data-variant="strip"
                 aria-label="Workflow steps: Implement: Running"
                 style="list-style: none; margin: 0; padding: 0; display: flex; gap: 4px; min-width: 0;">
                 <li data-step="implement" data-status="current" aria-current="step"
                   style="flex: 1 1 0; min-width: 0; display: flex; flex-direction: column; align-items: center; gap: 2px;">
                   <span aria-hidden="true" data-step-bar
                     style="display: block; width: 100%; height: 4px; border-radius: 2px; box-sizing: border-box; background: var(--st-doing);"></span>
                   <span data-state-icon="current" aria-hidden="true"
                     style="display: inline-flex; flex-shrink: 0; color: var(--st-doing);">
                     <span class="hero-play-circle size-4 motion-safe:animate-pulse"></span>
                   </span>
                   <span data-step-name class=""
                     style="max-width: 100%; font-size: 11px; font-weight: 600; color: var(--ink); white-space: nowrap; overflow: hidden; text-overflow: ellipsis;">
                     Implement
                   </span>
                   <span data-step-state style="font-size: 11px; font-weight: 500; color: var(--ink-2);">
                     Running
                   </span>
                 </li>
               </ol>
               """)
    end

    test "every segment carries text, so no state reads by colour alone" do
      html = strip(%{"claim" => :done, "implement" => :current, "review" => :failed})

      assert text(html, "li[data-step=claim]") == "Claim: Done"
      assert text(html, "li[data-step=implement]") == "Implement Running"
      assert text(html, "li[data-step=review]") == "Review Failed"
      assert text(html, "li[data-step=complete]") == "Complete: Not reached"
      assert text(html, "li[data-step=before_doing]") == "before_doing: Not reached"
    end

    test "the list's accessible name lists the eight steps with their states" do
      html = strip(%{"claim" => :done, "explore" => :skipped})

      assert [label] = html |> LazyHTML.query("ol") |> LazyHTML.attribute("aria-label")

      assert label ==
               "Workflow steps: Claim: Done, before_doing: Not reached, Explore: Skipped, " <>
                 "Plan: Not reached, Implement: Not reached, Review: Not reached, " <>
                 "after_doing: Not reached, Complete: Not reached"
    end

    test "a skipped review step reads as Skipped" do
      html = strip(%{"review" => :skipped})

      assert text(html, "li[data-step=review]") == "Review: Skipped"
    end

    test "the strip reads plain name and status maps and ignores needs_review" do
      assert count(strip(%{}, needs_review: false), "li[data-step]") == 8
      assert count(strip(%{}, needs_review: true), "li[data-step]") == 8
    end

    test "an empty strip shows the empty line" do
      html = strip(%{}, steps: [])

      assert text(html, "[data-step-tracker-empty]") == "No steps recorded yet."
      assert count(html, "ol") == 0
    end

    test "the strip names are translated through strip_label/1, never left raw" do
      assert StepTracker.strip_label("explore") == StepTracker.step_label("explorer")
      assert StepTracker.strip_label("plan") == StepTracker.step_label("planner")
      assert StepTracker.strip_label("implement") == StepTracker.step_label("implementation")
      assert StepTracker.strip_label("review") == StepTracker.step_label("reviewer")
      assert StepTracker.strip_label("claim") == StepTracker.step_label("claim")
      assert StepTracker.strip_label("before_doing") == "before_doing"
      assert StepTracker.strip_label("unknown") == "unknown"

      for locale <- @locales -- ["en"] do
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          for name <- ~w(explore plan implement review) do
            refute StepTracker.strip_label(name) == name, "#{locale} leaves #{name} raw"
          end
        end)
      end
    end

    test "the strip's labels render in German and Japanese" do
      for locale <- ~w(de ja) do
        {html, running} =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            {strip(%{"claim" => :done, "implement" => :current}),
             StepTracker.status_label(:current)}
          end)

        assert [label] = html |> LazyHTML.query("ol") |> LazyHTML.attribute("aria-label")
        refute label =~ "Workflow steps"
        refute label =~ "Done"
        assert running != "Running"
        assert text(html, "li[data-step=implement]") =~ running
      end
    end

    test "status_label/1 words every status" do
      assert Enum.map(~w(done current skipped failed pending)a, &StepTracker.status_label/1) ==
               ["Done", "Running", "Skipped", "Failed", "Not reached"]
    end

    test "the full variant is unchanged and needs_review is optional" do
      html = render([step("claim")], needs_review: false)

      assert count(html, "[data-variant=strip]") == 0
      assert text(html, "[data-step=claim] [data-step-state]") == "Done"

      html =
        (&StepTracker.step_tracker/1)
        |> render_component(steps: [step("claim")], now: @now)
        |> LazyHTML.from_fragment()

      assert count(html, "[data-step=claim]") == 1
    end
  end
end
