defmodule KanbanWeb.WallTileTest do
  @moduledoc """
  Contract tests for `KanbanWeb.WallTile.tile/1`, the tile of the live wall.
  """
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Kanban.AgentActivity.Steps.Step
  alias KanbanWeb.AgentKey
  alias KanbanWeb.WallTile

  @now ~U[2026-12-18 12:00:00.000000Z]
  @locales ~w(de en es fr ja pt zh)
  @page "a[data-wall-open-page]"

  @strip_names ~w(claim before_doing explore plan implement review after_doing complete)

  defp steps(statuses \\ %{}),
    do: Enum.map(@strip_names, &%{name: &1, status: Map.get(statuses, &1, :pending)})

  defp tile(attrs) do
    Map.merge(
      %{
        kind: :task,
        group: :working,
        need: nil,
        id: 7,
        task_id: 7,
        name: "Claude Opus",
        owner_key: "15",
        owner_name: "Dana",
        via: nil,
        identifier: "W3300",
        title: "Add the wall tile",
        column: :doing,
        parent_id: nil,
        goal_target: nil,
        claimed_at: DateTime.add(@now, -3_600),
        step: "implementation",
        step_started_at: DateTime.add(@now, -840),
        time_in_step: 840,
        waiting_since: nil,
        live_reporting: true,
        steps:
          steps(%{
            "claim" => :done,
            "before_doing" => :done,
            "explore" => :done,
            "plan" => :skipped,
            "implement" => :current
          }),
        last_hook_outcome: %{
          hook: "before_doing",
          state: "finished",
          attempt: 1,
          duration_ms: 4_000
        },
        failed: false,
        stuck: false,
        signal: :active,
        last_signal_at: DateTime.add(@now, -5),
        user_wait: nil
      },
      attrs
    )
  end

  defp render(attrs \\ %{}, opts \\ []) do
    assigns = Keyword.merge([tile: tile(attrs), now: @now], opts)
    (&WallTile.tile/1) |> render_component(assigns) |> LazyHTML.from_fragment()
  end

  defp text(html, selector) do
    html |> LazyHTML.query(selector) |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  end

  defp count(html, selector), do: html |> LazyHTML.query(selector) |> Enum.count()

  defp attribute(html, selector, name) do
    html |> LazyHTML.query(selector) |> LazyHTML.attribute(name)
  end

  describe "tile/1 — what a tile shows" do
    test "WallTile renders agent, owner, task identifier and title, step chip, step strip, last hook outcome and signal light" do
      html = render(%{via: "Claude Explorer"})

      assert text(html, "[data-wall-tile-name]") == "Claude Opus"
      assert text(html, "[data-agent-via]") == "via Claude Explorer"
      assert text(html, "[data-agent-owner]") =~ "Dana"
      assert text(html, "[data-agent-step-chip]") =~ "W3300"
      assert text(html, "[data-agent-step-chip]") =~ "Implementing"
      assert text(html, "[data-wall-tile-title]") == "Add the wall tile"
      assert count(html, "[data-step-tracker][data-variant=strip] li[data-step]") == 8
      assert text(html, "[data-agent-hook-outcome]") =~ "before_doing #1 passed"
      assert count(html, "[data-signal-light]") == 1
      assert count(html, "[data-wall-tile]") == 1
    end

    test "a tile without a via or an owner shows neither line" do
      html = render(%{via: nil, owner_name: nil})

      assert count(html, "[data-agent-via]") == 0
      assert count(html, "[data-agent-owner]") == 0
    end

    test "a tile with no signal renders no signal light" do
      html = render(%{signal: nil, last_signal_at: nil})

      assert count(html, "[data-signal-light]") == 0
      assert count(html, "[data-wall-tile]") == 1
    end

    test "a tile with no hook outcome renders no hook line" do
      assert count(render(%{last_hook_outcome: nil}), "[data-agent-hook-outcome]") == 0
    end

    test "a Review tile shows Waiting for review" do
      html = render(%{column: :review, step: nil, step_started_at: nil, waiting_since: @now})

      assert text(html, "[data-agent-step-chip]") =~ "Waiting for review"
      assert attribute(html, "[data-wall-tile]", "data-column") == ["review"]
    end

    test "a tile renders without a now" do
      html = render(%{}, now: nil)

      assert count(html, "[data-wall-tile]") == 1
    end

    test "the tile id names the task" do
      assert attribute(render(%{id: 42}), "[data-wall-tile]", "id") == ["wall-tile-42"]
    end
  end

  describe "tile/1 — the context line" do
    # An entry of `Kanban.Targets.goal_targets/2`.
    defp goal_target(name \\ "Q4 Launch") do
      %{
        goal: %{id: 3, identifier: "G490", title: "Attachments"},
        target: %{id: 9, name: name}
      }
    end

    # Each kind of the line's parts: its text, and whether only the eye reads it.
    defp pieces(html) do
      for piece <- LazyHTML.query(html, "[data-wall-tile-context] > span") do
        {piece |> LazyHTML.text() |> String.trim(),
         LazyHTML.attribute(piece, "aria-hidden") == ["true"]}
      end
    end

    test "a tile names its goal and target and the via in one line" do
      html = render(%{goal_target: goal_target(), via: "stride:task-runner"})

      assert text(html, "[data-wall-tile-context]") ==
               "Goal G490 · Target Q4 Launch · via stride:task-runner"

      assert count(html, "[data-wall-tile-context]") == 1
      # The line follows the title, and the via is no longer under the agent's name.
      assert count(html, "[data-wall-tile-title] + [data-wall-tile-context]") == 1
      assert count(html, "header [data-agent-via]") == 0
      assert count(html, "[data-agent-via]") == 1
    end

    test "a tile with no goal target shows only the via" do
      html = render(%{goal_target: nil, via: "stride:task-runner"})

      assert pieces(html) == [{"via stride:task-runner", false}]
      assert count(html, "header [data-agent-via]") == 0
    end

    test "a tile with neither has no context line" do
      html = render(%{goal_target: nil, via: nil})

      assert count(html, "[data-wall-tile-context]") == 0
      assert count(html, "[data-wall-tile-title] + *") == 0
    end

    test "every mix of the parts has one separator between two parts and none at an end" do
      goal = {"Goal G490", false}
      target = {"Target Q4 Launch", false}
      via = {"via Codex", false}
      dot = {"·", true}

      for {goal_target, name, expected} <- [
            {goal_target(), "Codex", [goal, dot, target, dot, via]},
            {goal_target(), nil, [goal, dot, target]},
            {nil, "Codex", [via]},
            {nil, nil, []}
          ] do
        assert pieces(render(%{goal_target: goal_target, via: name})) == expected
      end
    end

    test "a long target name is cut by CSS and kept in full in the text" do
      name = String.duplicate("A very long target ", 15) |> String.trim()
      html = render(%{goal_target: goal_target(name), via: "stride:task-runner"})

      assert text(html, "[data-wall-tile-target]") == "Target " <> name
      assert [style] = attribute(html, "[data-wall-tile-target]", "style")
      assert style =~ "min-width: 0"
      assert style =~ "overflow: hidden"
      assert style =~ "white-space: nowrap"
      assert style =~ "text-overflow: ellipsis"

      # Beside it the goal keeps its width and the via at most half the line.
      assert attribute(html, "[data-wall-tile-goal]", "style") == ["flex: none;"]
      assert [via] = attribute(html, "[data-agent-via]", "style")
      assert via =~ "flex: none; max-width: 50%"
      assert via =~ "text-overflow: ellipsis"
    end

    test "a via alone may take the whole line" do
      assert [style] = attribute(render(%{via: "Codex"}), "[data-agent-via]", "style")
      refute style =~ "max-width"
      assert style =~ "min-width: 0"
      assert style =~ "text-overflow: ellipsis"
    end

    test "a target name holding markup is escaped" do
      name = "<b>Launch</b> <img src=x onerror=alert(1)>"
      html = render(%{goal_target: goal_target(name)})

      assert text(html, "[data-wall-tile-target]") == "Target " <> name
      assert count(html, "[data-wall-tile-target] *") == 0
    end

    test "the quieter text uses a theme token" do
      html = render(%{goal_target: goal_target(), via: "Codex"})

      assert [style] = attribute(html, "[data-wall-tile-context]", "style")
      assert style =~ "color: var(--ink-3);"
      refute style =~ "opacity"
    end

    # Edge case: every locale. How wide the words are at 375 pixels needs a
    # browser; what keeps a long line inside the card is checked here and above.
    test "the context line renders in all seven locales" do
      expected = %{
        "de" => "Ziel G490 · Zielvorgabe Q4 Launch · über Codex",
        "en" => "Goal G490 · Target Q4 Launch · via Codex",
        "es" => "Objetivo G490 · Meta Q4 Launch · vía Codex",
        "fr" => "Objectif G490 · Cible Q4 Launch · via Codex",
        "ja" => "ゴール G490 · ターゲット Q4 Launch · Codex 経由",
        "pt" => "Meta G490 · Alvo Q4 Launch · via Codex",
        "zh" => "目标 G490 · 交付目标 Q4 Launch · 通过 Codex"
      }

      assert expected |> Map.keys() |> Enum.sort() == @locales

      for {locale, line} <- expected do
        html =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            render(%{goal_target: goal_target(), via: "Codex"})
          end)

        assert text(html, "[data-wall-tile-context]") == line

        for part <- ~w(data-wall-tile-target data-agent-via),
            [style] = attribute(html, "[#{part}]", "style") do
          assert style =~ "overflow: hidden"
          assert style =~ "text-overflow: ellipsis"
        end
      end
    end
  end

  describe "tile/1 — a Failed tile" do
    @failed_outcome %{
      hook: "after_doing",
      state: "failed",
      attempt: 2,
      failed_command: "mix test --failed"
    }

    test "WallTile renders a Failed tile with the failing command in monospace as escaped text" do
      html = render(%{failed: true, last_hook_outcome: @failed_outcome})

      assert text(html, "[data-agent-hook-outcome]") =~ "after_doing #2 failed:"
      assert text(html, "code[data-agent-hook-command]") == "mix test --failed"

      assert [style] = attribute(html, "code[data-agent-hook-command]", "style")
      assert style =~ "var(--font-mono)"
    end

    test "a failing command holding markup is escaped, never rendered" do
      command = ~s[echo "<script>alert(1)</script>" && <b>x</b>]
      outcome = %{@failed_outcome | failed_command: command}
      html = render(%{last_hook_outcome: outcome})

      raw =
        render_component(&WallTile.tile/1, tile: tile(%{last_hook_outcome: outcome}), now: @now)

      assert text(html, "code[data-agent-hook-command]") == command
      assert count(html, "script") == 0
      assert count(html, "code[data-agent-hook-command] b") == 0
      assert raw =~ "&lt;script&gt;"
      refute raw =~ "<script>"
    end

    test "a 200-character failing command wraps inside the tile" do
      command = String.duplicate("mix test --seed 0 ", 12)
      html = render(%{last_hook_outcome: %{@failed_outcome | failed_command: command}})

      assert [style] = attribute(html, "code[data-agent-hook-command]", "style")
      assert style =~ "overflow-wrap: anywhere"
      assert style =~ "max-width: 100%"
    end
  end

  describe "tile/1 — no step yet and legacy" do
    test "WallTile renders a tile with no step yet and a legacy tile with No live reporting" do
      no_step = render(%{step: nil, step_started_at: nil, steps: steps(), last_hook_outcome: nil})

      assert count(no_step, "[data-agent-step-chip]") == 1
      assert text(no_step, "[data-agent-step-chip]") =~ "Working"
      assert count(no_step, "[data-step-tracker] li[data-status=pending]") == 8

      legacy = render(%{live_reporting: false, step: nil, step_started_at: nil, steps: steps()})

      assert text(legacy, "[data-agent-no-live-reporting]") =~ "No live reporting"
      assert count(legacy, "[data-agent-step-chip]") == 0
    end

    test "a tile with no steps at all shows the empty line, not a strip" do
      html = render(%{steps: []})

      assert count(html, "[data-step-tracker]") == 0
      assert text(html, "[data-step-tracker-empty]") == "No steps recorded yet."
    end
  end

  describe "tile/1 — long text" do
    test "WallTile truncates a long task title and keeps the full title in its accessible name" do
      title = String.duplicate("A very long task title ", 12) |> String.trim()
      html = render(%{title: title})

      assert [style] = attribute(html, "[data-wall-tile-title]", "style")
      assert style =~ "text-overflow: ellipsis"
      assert style =~ "white-space: nowrap"
      assert text(html, "[data-wall-tile-title]") == title
      assert html |> attribute(@page, "title") |> hd() |> String.starts_with?(title)
      assert text(html, "#wall-tile-7-text") =~ title
    end

    test "a very long agent name is cut by CSS and kept in full in the text" do
      name = String.duplicate("Agent", 40)
      html = render(%{name: name})

      assert [style] = attribute(html, "[data-wall-tile-name]", "style")
      assert style =~ "text-overflow: ellipsis"
      assert text(html, "[data-wall-tile-name]") == name
      assert text(html, "[data-wall-tile] .sr-only") =~ name
    end

    test "a title holding markup is escaped" do
      html = render(%{title: "<b>bold</b> <img src=x onerror=alert(1)>"})

      assert text(html, "[data-wall-tile-title]") == "<b>bold</b> <img src=x onerror=alert(1)>"
      assert count(html, "[data-wall-tile-title] b") == 0
      assert count(html, "[data-wall-tile-title] img") == 0
    end
  end

  describe "tile/1 — the link" do
    test "WallTile links to /agents/live/:agent_key in the same tab" do
      html = render()
      key = AgentKey.encode({"Claude Opus", "15"})

      assert attribute(html, @page, "href") == ["/agents/live/#{key}"]
      assert attribute(html, @page, "data-phx-link") == ["redirect"]
      assert attribute(html, @page, "target") == []
    end

    test "the link carries the agent key only, never the task id or a token" do
      [href] = attribute(render(%{id: 987_654}), @page, "href")

      refute href =~ "987654"
      assert href == "/agents/live/" <> AgentKey.encode({"Claude Opus", "15"})
    end

    test "the link has a focus ring and a 44-pixel touch target" do
      html = render()

      assert [class] = attribute(html, @page, "class")
      assert class =~ "focus-visible:outline"
      assert class =~ "absolute inset-0"
      assert [style] = attribute(html, "[data-wall-tile]", "style")
      assert style =~ "position: relative"
      assert style =~ "min-height: 44px"
      assert style =~ "min-width: 44px"
    end

    test "the link names the agent for a screen reader, and the text of the tile describes it" do
      html = render()

      assert text(html, "#{@page} > .sr-only") == "Open details of Claude Opus, W3300"
      assert ["wall-tile-7-text"] = attribute(html, @page, "aria-describedby")
      assert text(html, "#wall-tile-7-text") =~ "Add the wall tile"
    end

    test "its text is once in the tile, and neither control holds it or the other one" do
      html = render()

      assert count(html, "[data-wall-tile-title]") == 1
      assert count(html, "a [data-wall-tile-title], button [data-wall-tile-title]") == 0
      assert count(html, "a button, button a") == 0
      assert count(html, "[data-wall-tile] > [data-wall-opener]") == 2
    end

    test "only the tile of the agent whose panel is open is marked, also as its state" do
      closed = render()
      assert attribute(closed, "[data-wall-tile]", "data-selected") == ["false"]
      assert attribute(closed, "[data-wall-open-panel]", "aria-expanded") == ["false"]
      refute closed |> attribute("[data-wall-tile]", "style") |> hd() =~ "--stride-violet"

      for tile <- [tile(%{}), session()] do
        open =
          (&WallTile.tile/1)
          |> render_component(tile: tile, now: @now, selected?: true)
          |> LazyHTML.from_fragment()

        assert attribute(open, "[data-wall-tile]", "data-selected") == ["true"]
        assert attribute(open, "[data-wall-open-panel]", "aria-expanded") == ["true"]
        assert open |> attribute("[data-wall-tile]", "style") |> hd() =~ "--stride-violet"
      end
    end

    test "the tooltip of both controls holds the title and the steps, and the title alone without steps" do
      with_steps = render(%{steps: steps(%{"claim" => :done})})
      [label] = attribute(with_steps, "[data-step-tracker]", "aria-label")

      for title <- attribute(with_steps, "[data-wall-opener]", "title") do
        assert ["Add the wall tile", strip] = String.split(title, "\n")
        assert strip =~ "Done"
        assert label =~ strip
      end

      assert attribute(render(%{steps: []}), "[data-wall-opener]", "title") ==
               List.duplicate("Add the wall tile", 2)
    end
  end

  describe "tile/1 — a session between tasks" do
    defp session(attrs \\ %{}) do
      Map.merge(
        %{
          kind: :session,
          id: {"Claude Opus", "15", 0},
          name: "Claude Opus",
          owner_key: "15",
          owner_name: "Dana",
          activity: "after_goal",
          last_signal_at: DateTime.add(@now, -20)
        },
        attrs
      )
    end

    defp render_session(attrs \\ %{}, locale \\ "en") do
      Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
        (&WallTile.tile/1)
        |> render_component(tile: session(attrs), now: @now)
        |> LazyHTML.from_fragment()
      end)
    end

    test "shows the agent, its owner, Between tasks, what it runs and its last signal" do
      html = render_session()

      assert text(html, "[data-wall-tile-name]") == "Claude Opus"
      assert text(html, "[data-agent-owner]") =~ "Dana"
      assert text(html, "[data-wall-session-label]") == "● Between tasks"
      assert text(html, "[data-wall-session-activity]") == "After goal"
      assert text(html, "[data-wall-session-signal]") == "last signal 20s ago"
      assert attribute(html, "[data-wall-session]", "data-activity") == ["after_goal"]
    end

    test "shows no part of a task" do
      html = render_session()

      for part <- ~w(data-agent-step-chip data-wall-tile-title data-step-tracker
                     data-step-tracker-empty data-agent-hook-outcome data-signal-light) do
        assert count(html, "[#{part}]") == 0, "shows #{part}"
      end

      assert attribute(html, "[data-wall-session], [data-wall-opener]", "title") == []
    end

    test "the between-tasks card renders without a reported activity" do
      html = render_session(%{activity: nil})

      assert count(html, "[data-wall-session-activity]") == 0
      assert text(html, "[data-wall-session-label]") == "● Between tasks"
      assert text(html, "[data-wall-session-signal]") == "last signal 20s ago"
      assert attribute(html, "[data-wall-session]", "data-activity") == ["none"]
    end

    test "links to the agent's live page in the same tab, with the agent key only" do
      html = render_session()

      assert attribute(html, @page, "href") ==
               ["/agents/live/" <> AgentKey.encode({"Claude Opus", "15"})]

      assert attribute(html, @page, "data-phx-link") == ["redirect"]
      assert attribute(html, @page, "target") == []
      assert text(html, "#{@page} > .sr-only") == "Open details of Claude Opus"
    end

    test "activity_label/1 names what a session is running in every locale" do
      expected = %{
        "de" => {"Nach dem Review", "Nach dem Ziel"},
        "en" => {"After review", "After goal"},
        "es" => {"Tras la revisión", "Tras el objetivo"},
        "fr" => {"Après la relecture", "Après l'objectif"},
        "ja" => {"レビュー後", "ゴール後"},
        "pt" => {"Após a revisão", "Após a meta"},
        "zh" => {"审核后", "目标后"}
      }

      for locale <- @locales do
        labels =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            {WallTile.activity_label("after_review"), WallTile.activity_label("after_goal")}
          end)

        assert {locale, labels} == {locale, expected[locale]}
      end

      assert WallTile.activity_label(nil) == nil
      assert WallTile.activity_label("anything else") == nil
    end

    # Edge case: every locale. How wide the words are at 375 pixels needs a
    # browser; what lets them wrap is checked here.
    test "the between-tasks card renders in all seven locales" do
      parts =
        for locale <- @locales, into: %{} do
          html = render_session(%{}, locale)
          refute text(html, "[data-wall-session]") =~ "%{"

          for part <- ~w(data-wall-session-label data-wall-session-signal) do
            [style] = attribute(html, "[#{part}]", "style")
            refute style =~ "nowrap"
          end

          assert [label] = attribute(html, "[data-wall-session-label]", "style")
          assert label =~ "flex-wrap: wrap"
          assert label =~ "max-width: 100%"

          {locale,
           Enum.map(
             ~w(data-wall-session-label data-wall-session-activity data-wall-session-signal),
             &text(html, "[#{&1}]")
           )}
        end

      assert parts["en"] == ["● Between tasks", "After goal", "last signal 20s ago"]

      for locale <- @locales -- ["en"],
          {words, english} <- Enum.zip(parts[locale], parts["en"]) do
        assert words != ""
        assert words != english, "#{locale} leaves #{english} in English"
      end
    end

    test "names and activities holding markup are escaped" do
      html = render_session(%{name: "<b>x</b>", activity: "<img src=x>"})

      assert text(html, "[data-wall-tile-name]") == "<b>x</b>"
      assert count(html, "[data-wall-tile] b") == 0
      assert count(html, "[data-wall-tile] img") == 0
      # An activity the plugin never sends is not named.
      assert count(html, "[data-wall-session-activity]") == 0
    end
  end

  describe "dom_id/1" do
    test "names the task of a tile" do
      assert %{id: 42} |> tile() |> WallTile.dom_id() == "wall-tile-42"
    end

    test "is made of the agent's key and the session's place, and is the card's id" do
      key = AgentKey.encode({"Claude Opus", "15"})

      assert WallTile.dom_id(session()) == "wall-session-#{key}-0"
      second = session(%{id: {"Claude Opus", "15", 1}})
      assert WallTile.dom_id(second) == "wall-session-#{key}-1"

      assert attribute(render_session(), "[data-wall-session]", "id") == [
               "wall-session-#{key}-0"
             ]
    end
  end

  describe "tile/1 — an agent that waits for its user" do
    defp waiting(attrs \\ %{}) do
      wait = %{kind: :permission, started_at: DateTime.add(@now, -240)}
      base = %{group: :needs_you, need: :answer, signal: :waiting_for_you, user_wait: wait}
      base |> Map.merge(attrs) |> render()
    end

    test "says for what and since when, with one light and one age" do
      html = waiting()

      assert text(html, "[data-user-wait-reason]") == "Needs permission"
      assert text(html, "[data-user-wait-age]") == "4m ago"
      assert text(html, "[data-user-wait-hint]") == "Answer where the agent runs."
      assert attribute(html, "[data-signal-light]", "aria-label") == ["Waiting for you"]
      assert count(html, "[data-signal-light-age]") == 0
    end

    test "a tile with no wait has no such line, and its light keeps its age" do
      html = render()

      assert count(html, "[data-user-wait]") == 0
      assert count(html, "[data-signal-light-age]") == 1
    end

    # Edge case: a failed hook and a wait on one task.
    test "a failed hook shows beside the wait" do
      outcome = %{hook: "after_doing", state: "failed", attempt: 1, failed_command: "mix test"}
      html = waiting(%{failed: true, last_hook_outcome: outcome})

      assert text(html, "[data-user-wait-reason]") == "Needs permission"
      assert text(html, "[data-wall-tile]") =~ "mix test"
      assert text(html, "[data-signal-light-label]") == "Waiting for you"
    end
  end

  describe "tile/1 — the button of a tile that needs the user" do
    @action "[data-wall-action]"

    defp needing(need, attrs \\ %{}, opts \\ []),
      do: render(Map.merge(%{group: :needs_you, need: need}, attrs), opts)

    defp actions(html), do: attribute(html, @action, "data-wall-action")

    test "a wait, a failure and a silence open the panel or the page, named with the task" do
      for {need, label} <- [
            answer: "Check on it",
            failure: "See the failure",
            silence: "Check on it"
          ] do
        html = needing(need)

        assert actions(html) == ["page", "panel"]
        assert text(html, "[data-wall-action=panel]") == "#{label} W3300"
        assert text(html, "[data-wall-action=page]") == "#{label} W3300"

        assert attribute(html, "[data-wall-action=page]", "href") ==
                 attribute(html, @page, "href")
      end
    end

    test "a task waiting for review links to it on the Review page, for a viewer who may decide it" do
      html = needing(:review, %{}, reviewable?: true)

      assert actions(html) == ["review"]
      assert text(html, @action) == "Review W3300"
      assert attribute(html, @action, "href") == ["/review?task=7"]
      assert actions(needing(:review)) == []
    end

    # Edge case: a failed hook on a task in Review.
    test "a failed task in Review has the button of the failure alone" do
      html = needing(:failure, %{column: :review, failed: true}, reviewable?: true)

      assert actions(html) == ["page", "panel"]
      assert text(html, "[data-wall-action=panel]") == "See the failure W3300"
    end

    test "a tile under Working and the card of a session have none" do
      assert actions(render(%{}, reviewable?: true)) == []
      assert actions(render_session()) == []
    end

    test "it comes after the controls that cover the tile, and inside neither" do
      for {need, opts} <- [failure: [], review: [reviewable?: true]] do
        html = needing(need, %{}, opts)

        assert count(html, "[data-wall-tile] > [data-wall-open-panel] + div #{@action}") > 0
        assert count(html, "a a, a button, button a, button button") == 0
        assert count(html, "[data-wall-tile] > [data-wall-opener]") == 2
      end
    end

    test "each is translated in every locale, and none speaks of a live view" do
      for {need, words} <- [
            failure: [
              "See the failure",
              "Fehler ansehen",
              "Ver el fallo",
              "Voir l’échec",
              "失敗を見る",
              "Ver a falha",
              "查看失败"
            ],
            silence: [
              "Check on it",
              "Nachsehen",
              "Echar un vistazo",
              "Vérifier",
              "様子を見る",
              "Verificar",
              "查看情况"
            ],
            review: ["Review", "Prüfen", "Revisar", "Relire", "レビューする", "Rever", "审查"]
          ],
          {locale, word} <- Enum.zip(~w(en de es fr ja pt zh), words) do
        html =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            needing(need, %{}, reviewable?: true)
          end)

        for label <- LazyHTML.query(html, @action) do
          assert {locale, label |> LazyHTML.text() |> String.split() |> Enum.join(" ")} ==
                   {locale, word <> " W3300"}
        end

        refute html |> LazyHTML.text() |> String.downcase() =~ "live view"
      end
    end
  end

  describe "tile/1 — the strip and the panel agree" do
    test "the strip shows the same state words as the panel's tracker for the same statuses" do
      statuses = [:done, :current, :skipped, :failed, :pending]

      for status <- statuses do
        step = struct!(Step, name: "explorer", status: status)

        panel =
          (&KanbanWeb.StepTracker.step_tracker/1)
          |> render_component(steps: [step], needs_review: false, now: @now)
          |> LazyHTML.from_fragment()

        strip = render(%{steps: [%{name: "explore", status: status}]})

        assert text(strip, "li[data-step=explore]") =~ text(panel, "[data-step-state]")
      end
    end

    test "a workflow that skips the review step shows that segment as Skipped" do
      html = render(%{steps: steps(%{"review" => :skipped, "implement" => :done})})

      assert attribute(html, "li[data-step=review]", "data-status") == ["skipped"]
      assert text(html, "li[data-step=review]") =~ "Skipped"
      assert count(html, "li[data-step=review] [data-state-icon=skipped]") == 1
    end
  end

  describe "tile/1 — locales" do
    test "WallTile strings render in all seven locales" do
      parts =
        for locale <- @locales, into: %{} do
          html =
            Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
              render(%{via: "Claude Explorer", steps: steps(%{"implement" => :failed})})
            end)

          # Nothing is left as an untranslated format string.
          refute text(html, "[data-wall-tile]") =~ "%{"

          [aria] = attribute(html, "[data-step-tracker]", "aria-label")

          {locale,
           %{
             open: text(html, "#{@page} > .sr-only"),
             via: text(html, "[data-agent-via]"),
             strip: aria
           }}
        end

      english = parts["en"]
      assert english.open == "Open details of Claude Opus, W3300"

      # The link name and the strip's label differ from English in every other
      # locale, so neither is left untranslated. The via line is not compared:
      # "via" is also French.
      for locale <- @locales -- ["en"], key <- [:open, :strip] do
        assert parts[locale][key] != english[key], "#{locale} leaves #{key} in English"
      end

      for locale <- @locales, key <- [:open, :via] do
        assert parts[locale][key] =~ "Claude", "#{locale} #{key} drops the agent"
      end
    end

    test "German and Japanese translate the via line, the link name and the strip" do
      for {locale, via, open} <- [
            {"de", "über Claude Explorer", "Details von Claude Opus öffnen, W3300"},
            {"ja", "Claude Explorer 経由", "Claude Opus の詳細を開く, W3300"}
          ] do
        html =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            render(%{via: "Claude Explorer"})
          end)

        assert text(html, "[data-agent-via]") == via
        assert text(html, "#{@page} > .sr-only") == open
        assert [label] = attribute(html, "[data-step-tracker]", "aria-label")
        refute label =~ "Workflow steps"
      end
    end
  end
end
