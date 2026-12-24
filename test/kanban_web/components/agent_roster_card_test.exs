defmodule KanbanWeb.AgentRosterCardTest do
  @moduledoc """
  Contract tests for `KanbanWeb.AgentRosterCard.card/1` — the left-roster
  presentational card on the Agents view.
  """
  use KanbanWeb.ConnCase, async: true

  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias Kanban.Agents.Agent
  alias KanbanWeb.AgentRosterCard

  defp agent(overrides \\ %{}) do
    base = %Agent{
      name: "Claude",
      status: :idle,
      current_task: nil,
      capabilities: [],
      today: 0,
      last_7d: 0,
      success_rate: 0.0,
      claim_count: 0
    }

    struct(base, overrides)
  end

  describe "card/1 — markers and scope" do
    test "outermost element carries data-agent-roster-card and class stride-screen" do
      assigns = %{agent: agent()}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      assert html =~ "data-agent-roster-card"
      assert html =~ ~s(class="stride-screen")
    end

    test "renders the agent name" do
      assigns = %{agent: agent(%{name: "Codex"})}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      assert html =~ "Codex"
    end
  end

  describe "card/1 — between tasks (W3259)" do
    defp between_cards(html) do
      Regex.scan(~r/<div[^>]*data-agent-between-tasks[^>]*>.*?<\/div>/s, html)
      |> Enum.map(&hd/1)
    end

    test "AgentRosterCard renders a between-tasks card naming after_goal" do
      at = ~U[2026-12-16 10:15:00Z]

      html =
        render_card(agent(%{between_tasks: [%{activity: "after_goal", last_signal_at: at}]}))

      assert [card] = between_cards(html)
      assert card =~ ~s(data-activity="after_goal")
      assert card =~ "Between tasks"
      assert card =~ "After goal"
      assert card =~ "Last signal"
      assert card =~ ~s(<time datetime="2026-12-16T10:15:00Z")
      assert card =~ "var(--st-doing-soft)"
      refute card =~ "opacity"
    end

    test "names after_review" do
      html =
        render_card(
          agent(%{
            between_tasks: [%{activity: "after_review", last_signal_at: ~U[2026-12-16 10:15:00Z]}]
          })
        )

      assert [card] = between_cards(html)
      assert card =~ "After review"
      refute card =~ "After goal"
    end

    test "AgentRosterCard renders a between-tasks card with no activity as Between tasks" do
      html =
        render_card(
          agent(%{between_tasks: [%{activity: nil, last_signal_at: ~U[2026-12-16 10:15:00Z]}]})
        )

      assert [card] = between_cards(html)
      assert card =~ ~s(data-activity="none")
      assert card =~ "Between tasks"
      refute card =~ "data-agent-between-tasks-activity"
    end

    test "renders one card per session, in the order given" do
      sessions = [
        %{activity: "after_goal", last_signal_at: ~U[2026-12-16 10:20:00Z]},
        %{activity: "after_review", last_signal_at: ~U[2026-12-16 10:15:00Z]}
      ]

      assert [first, second] = render_card(agent(%{between_tasks: sessions})) |> between_cards()
      assert first =~ "after_goal"
      assert second =~ "after_review"
    end

    test "shows a claim pill and a between-tasks card on one row" do
      html =
        render_card(
          agent(%{
            status: :working,
            current_task: %{identifier: "W1", title: "Build it"},
            between_tasks: [%{activity: "after_goal", last_signal_at: ~U[2026-12-16 10:15:00Z]}]
          })
        )

      assert html =~ "data-agent-current-task"
      assert [_card] = between_cards(html)
    end

    test "renders no card when there are no sessions, or for a map without between_tasks" do
      refute render_card(agent()) =~ "data-agent-between-tasks"

      map = agent() |> Map.from_struct() |> Map.delete(:between_tasks)
      refute render_card(map) =~ "data-agent-between-tasks"
    end
  end

  describe "card/1 — via (W3171)" do
    defp render_card(agent) do
      assigns = %{agent: agent}

      rendered_to_string(~H"""
      <AgentRosterCard.card agent={@agent} />
      """)
    end

    test "Roster card renders via" do
      html = render_card(agent(%{via: ["a", "stride:task-runner"]}))

      assert [via_line] = Regex.run(~r/<div[^>]*data-agent-via[^>]*>.*?<\/div>/s, html)
      assert via_line =~ "via a, stride:task-runner"
      assert via_line =~ "color: var(--ink-3)"
      refute via_line =~ "opacity"
    end

    test "renders no via line when there are no subagents, or for a map without via" do
      refute render_card(agent()) =~ "data-agent-via"

      map = agent() |> Map.from_struct() |> Map.delete(:via)
      refute render_card(map) =~ "data-agent-via"
    end

    test "escapes a subagent name" do
      html = render_card(agent(%{via: ["<script>x</script>"]}))

      refute html =~ "<script>x</script>"
      assert html =~ "&lt;script&gt;x&lt;/script&gt;"
    end

    test "translates the via label in every locale" do
      expected = %{
        "en" => "via runner",
        "de" => "über runner",
        "es" => "vía runner",
        "fr" => "via runner",
        "pt" => "via runner",
        "ja" => "runner 経由",
        "zh" => "通过 runner"
      }

      for {locale, text} <- expected do
        html =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            render_card(agent(%{via: ["runner"]}))
          end)

        assert html =~ text, "#{locale}: expected #{inspect(text)}"
      end
    end
  end

  describe "card/1 — owner line" do
    test "renders the owner name alongside the agent name when present" do
      assigns = %{
        agent: agent(%{name: "Claude", owner: %{id: 1, name: "Jeffrey", email: "j@x.io"}})
      }

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      assert html =~ "data-agent-owner"
      assert html =~ "Claude"
      assert html =~ "Jeffrey"
    end

    test "falls back to the owner email when the owner has no name" do
      assigns = %{agent: agent(%{owner: %{id: 1, name: nil, email: "owner@example.com"}})}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      assert html =~ "data-agent-owner"
      assert html =~ "owner@example.com"
    end

    test "renders the agent name only when owner is nil (no broken layout)" do
      assigns = %{agent: agent(%{name: "Codex", owner: nil})}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      assert html =~ "Codex"
      refute html =~ "data-agent-owner"
    end

    test "owner_label/1 is the name, else the email, else nil" do
      for {owner, label} <- [
            {%{name: "Ana", email: "ana@example.com"}, "Ana"},
            {%{name: "", email: "ana@example.com"}, "ana@example.com"},
            {%{name: nil, email: "ana@example.com"}, "ana@example.com"},
            {%{name: nil, email: nil}, nil},
            {nil, nil}
          ] do
        assert {owner, AgentRosterCard.owner_label(owner)} == {owner, label}
      end
    end

    test "owner line uses the muted ink token, not a hardcoded color" do
      assigns = %{agent: agent(%{owner: %{id: 1, name: "Jeffrey", email: "j@x.io"}})}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      assert html =~ "color: var(--ink-3)"
    end
  end

  describe "card/1 — status dot animation and token color" do
    test "renders the sp-pulse animation on the status dot" do
      assigns = %{agent: agent()}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      assert html =~ "data-agent-status-dot"
      assert html =~ "animation: sp-pulse 1.2s ease-in-out infinite"
    end

    test "renders var(--st-doing) for :working" do
      assigns = %{
        agent: agent(%{status: :working, current_task: %{identifier: "W1", title: "x"}})
      }

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      assert html =~ "background: var(--st-doing)"
      assert html =~ ~s(data-agent-status="working")
    end

    test "renders var(--ink-3) for :waiting" do
      assigns = %{agent: agent(%{status: :waiting})}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      assert html =~ "background: var(--ink-3)"
      assert html =~ ~s(data-agent-status="waiting")
    end

    test "renders var(--ink-4) for :idle" do
      assigns = %{agent: agent(%{status: :idle})}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      assert html =~ "background: var(--ink-4)"
      assert html =~ ~s(data-agent-status="idle")
    end
  end

  describe "card/1 — current-task pill" do
    test "renders the pill only when status is :working with a task" do
      assigns = %{
        agent: agent(%{status: :working, current_task: %{identifier: "W42", title: "Wire up x"}})
      }

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      assert html =~ "data-agent-current-task"
      assert html =~ "W42"
      assert html =~ "Wire up x"
    end

    test "hides the pill when status is :idle even if current_task is present" do
      assigns = %{
        agent: agent(%{status: :idle, current_task: %{identifier: "W42", title: "Stale"}})
      }

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      refute html =~ "data-agent-current-task"
    end

    test "hides the pill when current_task is nil" do
      assigns = %{agent: agent(%{status: :working, current_task: nil})}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      refute html =~ "data-agent-current-task"
    end
  end

  describe "card/1 — capability pills" do
    test "hides the capabilities section when the list is empty" do
      assigns = %{agent: agent(%{capabilities: []})}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      refute html =~ "data-agent-capabilities"
    end

    test "renders each capability with the violet token palette" do
      assigns = %{agent: agent(%{capabilities: ["elixir", "phoenix"]})}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      assert html =~ "data-agent-capabilities"
      assert html =~ "elixir"
      assert html =~ "phoenix"
      assert html =~ "var(--stride-violet)"
    end
  end

  describe "card/1 — selection and interactivity" do
    test "wires phx-click to on_select and phx-value-agent to the agent name" do
      assigns = %{agent: agent(%{name: "Codex"})}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} on_select="select_agent" />
        """)

      assert html =~ ~s(phx-click="select_agent")
      assert html =~ ~s(phx-value-agent="Codex")
    end

    test "is a keyboard-operable button when on_select is set" do
      assigns = %{agent: agent()}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} on_select="select_agent" />
        """)

      assert html =~ ~s(role="button")
      assert html =~ ~s(tabindex="0")
      assert html =~ "focus-visible:outline"
    end

    test "renders aria-pressed=\"true\" and the violet highlight when selected?" do
      assigns = %{agent: agent()}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} on_select="select_agent" selected?={true} />
        """)

      assert html =~ ~s(aria-pressed="true")
      assert html =~ ~s(data-agent-selected="true")
      assert html =~ "border: 1px solid var(--stride-violet)"
      assert html =~ "background: var(--stride-violet-soft)"
    end

    test "renders aria-pressed=\"false\" and no highlight when not selected" do
      assigns = %{agent: agent()}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} on_select="select_agent" />
        """)

      assert html =~ ~s(aria-pressed="false")
      assert html =~ ~s(data-agent-selected="false")
      assert html =~ "border: 1px solid var(--line)"
      assert html =~ "background: var(--surface)"
    end

    test "omits button semantics when on_select is nil (presentational default)" do
      assigns = %{agent: agent()}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      refute html =~ ~s(role="button")
      refute html =~ "aria-pressed"
      refute html =~ "tabindex"
      refute html =~ "phx-click"
    end
  end

  describe "card/1 — stats grid" do
    test "an agent with no reviewed task still shows 0% on its card" do
      assigns = %{agent: agent(%{success_rate: nil})}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      assert html =~ ~r{<dd[^>]*>\s*0%\s*</dd>}
    end

    test "renders the four-cell grid with tabular-nums" do
      assigns = %{
        agent: agent(%{today: 5, last_7d: 21, success_rate: 0.875, claim_count: 30})
      }

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      assert html =~ "data-agent-stats-grid"
      assert html =~ "font-variant-numeric: tabular-nums"

      assert html =~ ~r{<dd[^>]*>\s*5\s*</dd>}
      assert html =~ ~r{<dd[^>]*>\s*21\s*</dd>}
      assert html =~ ~r{<dd[^>]*>\s*88%\s*</dd>}
      assert html =~ ~r{<dd[^>]*>\s*30\s*</dd>}
    end

    test "labels each of the four stats in its own cell" do
      assigns = %{agent: agent()}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      assert html =~ ~r{<dt[^>]*>\s*Today\s*</dt>}
      assert html =~ ~r{<dt[^>]*>\s*7d\s*</dt>}
      assert html =~ ~r{<dt[^>]*>\s*Success\s*</dt>}
      assert html =~ ~r{<dt[^>]*>\s*Claims\s*</dt>}
    end

    test "uses a stable two-column layout that does not collapse to four columns" do
      assigns = %{agent: agent()}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      # A 2x2 grid keeps each stat in a wide cell at the fixed roster width so
      # Success and Claims never overlap. The old narrow four-up layout
      # (sm:grid-cols-4) is what caused the overlap and must not return.
      assert html =~ "grid-cols-2"
      refute html =~ "sm:grid-cols-4"
    end

    test "keeps wide values readable without overlap" do
      assigns = %{
        agent: agent(%{today: 644, last_7d: 644, success_rate: 1.0, claim_count: 644})
      }

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      # A three-digit claim count and a 100% success rate must each render in
      # their own cell rather than spilling over a neighbour.
      assert html =~ ~r{<dd[^>]*>\s*100%\s*</dd>}
      assert html =~ ~r{<dd[^>]*>\s*644\s*</dd>}
    end

    test "renders zeros for an idle agent with no activity" do
      assigns = %{agent: agent()}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      assert html =~ ~r{<dd[^>]*>\s*0\s*</dd>}
      assert html =~ ~r{<dd[^>]*>\s*0%\s*</dd>}
    end
  end

  describe "card/1 — target annotation" do
    defp annotation(target_name \\ "Launch", goal_title \\ "Ship the API") do
      %{target: %{id: 1, name: target_name}, goal: %{id: 7, title: goal_title}}
    end

    defp annotation_element(html) do
      html
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-agent-target-annotation]")
    end

    test "AgentRosterCard renders the target and goal names without a status accent" do
      assigns = %{agent: agent(), annotation: annotation()}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} annotation={@annotation} />
        """)

      element = annotation_element(html)

      assert LazyHTML.text(element) =~ "Launch"
      assert LazyHTML.text(element) =~ "Ship the API"
      refute html =~ "data-agent-target-status"

      [style] = LazyHTML.attribute(element, "style")
      assert style =~ "var(--line)"
      refute style =~ "var(--st-doing)"
      refute style =~ "var(--st-blocked)"
    end

    test "AgentRosterCard renders no target line without an annotation" do
      assigns = %{agent: agent()}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} />
        """)

      refute html =~ "data-agent-target-annotation"
    end

    test "escapes HTML in the target name and goal title" do
      assigns = %{agent: agent(), annotation: annotation("<b>Launch</b>", "<i>Goal</i>")}

      html =
        rendered_to_string(~H"""
        <AgentRosterCard.card agent={@agent} annotation={@annotation} />
        """)

      assert html =~ "&lt;b&gt;Launch&lt;/b&gt;"
      assert html =~ "&lt;i&gt;Goal&lt;/i&gt;"
      refute html =~ "<b>Launch</b>"
    end
  end

  describe "card/1 — step chips (W3271)" do
    @now ~U[2026-12-17 12:00:00Z]

    defp held(identifier, column, overrides) do
      Map.merge(
        %{
          identifier: identifier,
          title: "Task #{identifier}",
          column: column,
          parent_id: nil,
          claimed_at: DateTime.add(@now, -3_600),
          step: nil,
          step_started_at: nil,
          live_reporting: true,
          waiting_since: nil
        },
        overrides
      )
    end

    defp working(entries) do
      doing = Enum.find(entries, &(&1.column == :doing))

      agent(%{
        status: if(doing, do: :working, else: :waiting),
        current_task: doing && Map.take(doing, [:identifier, :title]),
        current_tasks: entries
      })
    end

    defp render_at(agent) do
      assigns = %{agent: agent, now: @now}

      rendered_to_string(~H"""
      <AgentRosterCard.card agent={@agent} now={@now} />
      """)
    end

    defp chips(html), do: Regex.scan(~r/data-agent-step-chip/, html)

    defp implementing(identifier) do
      held(identifier, :doing, %{
        step: "implementation",
        step_started_at: DateTime.add(@now, -14 * 60)
      })
    end

    test "AgentRosterCard shows the step name and time for a Doing task" do
      html = render_at(working([implementing("W12")]))

      assert [_] = chips(html)
      assert html =~ "Implementing"
      assert html =~ "14m"
      assert html =~ ~s(aria-label="W12: Implementing, 14 minutes")
      # The pill shows the identifier once; the nested chip does not repeat it.
      assert [_] = Regex.scan(~r/>\s*W12\s*</, html)
    end

    test "AgentRosterCard shows one chip per held task" do
      review = held("W13", :review, %{waiting_since: DateTime.add(@now, -7_200)})
      html = render_at(working([implementing("W12"), review]))

      assert [_, _] = chips(html)
      assert html =~ ~s(aria-label="W13: Waiting for review, 2 hours")
      assert html =~ ">\n    W13\n"
      assert html =~ "2h"
    end

    test "shows a chip for a Review task when the agent is waiting" do
      review = held("W13", :review, %{waiting_since: DateTime.add(@now, -2 * 86_400)})
      html = render_at(working([review]))

      refute html =~ "data-agent-current-task"
      assert [_] = chips(html)
      assert html =~ "2d"
    end

    test "AgentRosterCard shows No live reporting for a legacy claim" do
      html = render_at(working([held("W12", :doing, %{live_reporting: false})]))

      assert html =~ "No live reporting - update the Stride plugin"
      assert [] = chips(html)
    end

    test "AgentRosterCard shows no chip for an idle agent" do
      html = render_at(agent())

      assert [] = chips(html)
      refute html =~ "data-agent-no-live-reporting"
    end

    test "shows no chip for entries without step fields, or a map without current_tasks" do
      plain = %{identifier: "W12", title: "T", column: :doing, parent_id: nil, claimed_at: nil}
      assert [] = chips(render_at(working([plain])))

      map = working([implementing("W12")]) |> Map.from_struct() |> Map.delete(:current_tasks)
      html = render_at(map)
      assert html =~ "data-agent-current-task"
      assert [] = chips(html)
    end

    test "AgentRosterCard renders the chip in German" do
      html =
        Gettext.with_locale(KanbanWeb.Gettext, "de", fn ->
          render_at(working([implementing("W12")]))
        end)

      assert html =~ "Implementiert"
      assert html =~ "14 Min."
      assert html =~ ~s(aria-label="W12: Implementiert, 14 Minuten")
    end

    test "translates the chip and the legacy label in every locale" do
      expected = %{
        "en" => {"Implementing", "No live reporting - update the Stride plugin"},
        "de" => {"Implementiert", "Keine Live-Meldungen - Stride-Plugin aktualisieren"},
        "es" => {"Implementando", "Sin informes en vivo - actualiza el plugin de Stride"},
        "fr" => {"Implémentation", "Aucun suivi en direct - mettez à jour le plugin Stride"},
        "pt" => {"A implementar", "Sem relatórios em direto - atualize o plugin do Stride"},
        "ja" => {"実装中", "ライブ報告なし - Stride プラグインを更新してください"},
        "zh" => {"正在实现", "无实时报告 - 请更新 Stride 插件"}
      }

      for {locale, {step, legacy}} <- expected do
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          assert render_at(working([implementing("W12")])) =~ step, locale

          assert render_at(working([held("W12", :doing, %{live_reporting: false})])) =~
                   Phoenix.HTML.html_escape(legacy) |> Phoenix.HTML.safe_to_string(),
                 locale
        end)
      end
    end
  end

  describe "card/1 — hook outcomes and the Failed state (W3279)" do
    defp outcome(attrs) do
      Map.merge(
        %{
          hook: "after_doing",
          attempt: 1,
          state: "failed",
          duration_ms: nil,
          failed_command: nil,
          timed_out: false
        },
        attrs
      )
    end

    defp with_outcome(entry, outcome), do: Map.put(entry, :last_hook_outcome, outcome)

    defp doing_with(outcome) do
      held("W12", :doing, %{step: "after_doing", step_started_at: DateTime.add(@now, -60)})
      |> with_outcome(outcome)
    end

    defp failed_agent(entries), do: entries |> working() |> Map.put(:failed, true)

    test "AgentRosterCard renders after_doing #1 failed with the command in monospace" do
      html =
        render_at(failed_agent([doing_with(outcome(%{failed_command: "mix credo --strict"}))]))

      assert html =~ "data-agent-hook-outcome"
      assert html =~ ~s(data-state="failed")
      assert html =~ ~s(data-hook="after_doing")
      assert html =~ "after_doing #1 failed:"

      assert [_, command] =
               Regex.run(~r/<code[^>]*data-agent-hook-command[^>]*>([^<]*)<\/code>/, html)

      assert command == "mix credo --strict"
      assert html =~ "font-family: var(--font-mono)"
      assert html =~ "overflow-wrap: anywhere"
      assert html =~ ~s(aria-label="Last hook outcome of W12")
    end

    test "AgentRosterCard renders after_doing #2 running for a started outcome" do
      html = render_at(working([doing_with(outcome(%{attempt: 2, state: "started"}))]))

      assert html =~ "after_doing #2 running"
      assert html =~ ~s(data-state="running")
      refute html =~ "data-agent-hook-command"
      refute html =~ "data-agent-failed"
    end

    test "AgentRosterCard renders a passed outcome with its duration" do
      html =
        render_at(
          working([doing_with(outcome(%{attempt: 2, state: "finished", duration_ms: 48_000}))])
        )

      assert html =~ "after_doing #2 passed · 48s"
      refute html =~ "data-agent-hook-command"
    end

    test "AgentRosterCard renders a timed-out outcome with its own label" do
      html =
        render_at(
          failed_agent([
            doing_with(outcome(%{timed_out: true, failed_command: "mix test"}))
          ])
        )

      assert html =~ "after_doing #1 timed out:"
      assert html =~ ~s(data-state="timed_out")
      refute html =~ "failed:"
      assert html =~ ">mix test</code>"
    end

    test "AgentRosterCard renders the Failed state with an icon and text" do
      html = render_at(failed_agent([doing_with(outcome(%{failed_command: "mix test"}))]))

      assert html =~ "data-agent-failed"
      assert html =~ "hero-exclamation-triangle"
      assert html =~ ">Failed</span>"
      assert html =~ ~s(aria-label="Failed: a hook failed on a task this agent holds")
      assert html =~ "var(--st-blocked)"
    end

    test "AgentRosterCard renders no hook line for a task with no outcome" do
      html = render_at(working([doing_with(nil)]))

      refute html =~ "data-agent-hook-outcome"
      refute html =~ "data-agent-failed"

      plain = %{identifier: "W12", title: "T", column: :doing, parent_id: nil, claimed_at: nil}
      refute render_at(working([plain])) =~ "data-agent-hook-outcome"

      map = working([doing_with(nil)]) |> Map.from_struct() |> Map.delete(:failed)
      html = render_at(map)
      refute html =~ "data-agent-failed"
      refute html =~ "data-agent-hook-outcome"
    end

    test "AgentRosterCard escapes markup in a failed command" do
      html =
        render_at(
          failed_agent([
            doing_with(outcome(%{failed_command: "<script>alert(1)</script> \e[31m"}))
          ])
        )

      assert html =~ "&lt;script&gt;alert(1)&lt;/script&gt;"
      refute html =~ "<script>"
    end

    test "shows the outcome of a Review task under its own chip" do
      review =
        held("W13", :review, %{waiting_since: DateTime.add(@now, -60)})
        |> with_outcome(outcome(%{hook: "before_review", state: "finished", duration_ms: 2_000}))

      html = render_at(working([review]))

      assert [_, held_task] = String.split(html, "data-agent-held-task", parts: 2)
      assert held_task =~ "data-agent-step-chip"
      assert held_task =~ "before_review #1 passed · 2s"
    end

    test "shows an outcome on a held task that has no step fields" do
      entry =
        %{identifier: "W13", title: "T", column: :review, parent_id: nil, claimed_at: nil}
        |> with_outcome(outcome(%{state: "skipped", attempt: nil}))

      html = render_at(working([entry]))

      assert html =~ "data-agent-held-task"
      assert html =~ "after_doing skipped"
    end

    test "keeps a 200-character command whole inside the card" do
      command = String.duplicate("mix credo --strict ", 11) |> binary_part(0, 200)
      html = render_at(failed_agent([doing_with(outcome(%{failed_command: command}))]))

      assert html =~ ">#{command}</code>"
      assert html =~ "white-space: normal"
    end

    test "translates the outcome labels in every locale" do
      expected = %{
        "en" => {"after_doing #1 failed:", "Failed"},
        "de" => {"after_doing #1 fehlgeschlagen:", "Fehlgeschlagen"},
        "es" => {"after_doing #1 falló:", "Fallido"},
        "fr" => {"after_doing #1 a échoué :", "En échec"},
        "pt" => {"after_doing #1 falhou:", "Falhou"},
        "ja" => {"after_doing #1 失敗：", "失敗"},
        "zh" => {"after_doing #1 失败：", "失败"}
      }

      for {locale, {label, failed}} <- expected do
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          html =
            render_at(
              failed_agent([doing_with(outcome(%{failed_command: "mix credo --strict"}))])
            )

          assert html =~ Phoenix.HTML.html_escape(label) |> Phoenix.HTML.safe_to_string(), locale
          assert html =~ ">#{failed}</span>", locale
          assert html =~ "mix credo --strict", locale
          assert html =~ ~s(data-hook="after_doing"), locale
        end)
      end
    end
  end

  describe "card/1 — signal lights, Failed and Stuck (W3296)" do
    defp lit(identifier, column, signal, seconds_ago \\ 8) do
      held(identifier, column, %{
        signal: signal,
        last_signal_at: signal && DateTime.add(@now, -seconds_ago)
      })
    end

    defp signals_row(html) do
      case Regex.run(~r/<div[^>]*data-agent-signals[^>]*>.*?<\/div>/s, html) do
        [row] -> row
        nil -> nil
      end
    end

    defp light_count(html), do: length(Regex.scan(~r/data-signal-light(?![-\w])/, html))
    defp failed_words(html), do: length(Regex.scan(~r/>Failed</, html))

    test "a card with no held task shows no signals row, no marker and no Stuck" do
      html = render_at(agent(%{current_tasks: []}))

      refute html =~ "data-agent-signals"
      refute html =~ "data-agent-stuck"
      refute html =~ "data-agent-failed"
    end

    test "a plain map with no current_tasks, signal or stuck keys renders" do
      map = agent() |> Map.from_struct() |> Map.drop([:current_tasks, :signal, :stuck, :failed])

      html = render_at(map)

      refute html =~ "data-agent-signals"
      refute html =~ "data-agent-stuck"
      assert html =~ "data-agent-roster-card"
    end

    test "held tasks with no signal key or a nil signal show no row" do
      legacy = held("W1", :doing, %{live_reporting: false})
      html = render_at(working([legacy, lit("W2", :review, nil)]))

      refute html =~ "data-agent-signals"
      assert light_count(html) == 0
    end

    test "one signalling task shows one light without its identifier, under the header" do
      html = render_at(working([lit("W12", :doing, :quiet, 8)]))

      row = signals_row(html)
      assert row =~ ~s(data-signal="quiet")
      assert row =~ "last signal 8s ago"
      refute row =~ "data-signal-light-task"
      assert light_count(html) == 1

      {header_end, _} = :binary.match(html, "</header>")
      {row_at, _} = :binary.match(html, "data-agent-signals")
      {pill_at, _} = :binary.match(html, "data-agent-current-task")
      assert header_end < row_at
      assert row_at < pill_at
    end

    test "two signalling tasks show two lights, each with its identifier" do
      html =
        render_at(working([lit("W12", :doing, :active, 5), lit("W13", :review, :quiet, 600)]))

      row = signals_row(html)
      assert light_count(row) == 2
      assert row =~ ~s(data-signal="active")
      assert row =~ ~s(data-signal="quiet")
      assert row =~ ~s(aria-label="W12: Active, last signal 5s ago")
      assert row =~ ~s(aria-label="W13: Quiet, last signal 10m ago")
    end

    test "a held legacy task counts toward naming the identifier of the one light" do
      html = render_at(working([lit("W12", :doing, :silent, 2700), held("W13", :review, %{})]))

      assert light_count(html) == 1
      assert signals_row(html) =~ ~s(aria-label="W12: Silent, last signal 45m ago")
    end

    test "a mix of live and legacy tasks lights only the live ones" do
      entries = [
        lit("W1", :doing, :active),
        held("W2", :doing, %{live_reporting: false}),
        lit("W3", :review, :quiet)
      ]

      html = render_at(working(entries))

      assert light_count(html) == 2
      assert signals_row(html) =~ "W1: Active"
      assert signals_row(html) =~ "W3: Quiet"
      refute signals_row(html) =~ "W2"
    end

    test "a Review task with a signal shows its light" do
      html = render_at(working([lit("W9", :review, :quiet, 300)]))

      assert signals_row(html) =~ ~s(data-signal="quiet")
      assert signals_row(html) =~ "last signal 5m ago"
    end

    test "an entry without last_signal_at shows the light with no age" do
      html = render_at(working([held("W5", :doing, %{signal: :active})]))

      assert signals_row(html) =~ ~s(data-signal="active")
      refute html =~ "last signal"
    end

    test "a hostile identifier is escaped" do
      hostile = "<img src=x onerror=alert(1)>"

      html =
        render_at(working([lit(hostile, :doing, :active), lit("W2", :review, :quiet)]))

      refute html =~ "<img src=x"
      assert html =~ "&lt;img src=x"
    end

    test "a legacy stuck agent shows Stuck beside the dot and No live reporting" do
      entry = held("W7", :doing, %{live_reporting: false, signal: nil})
      html = render_at(working([entry]) |> Map.merge(%{stuck: true, signal: nil}))

      assert html =~ "data-agent-stuck"
      assert html =~ ~s(aria-label="Stuck")
      assert html =~ ~r/data-agent-stuck.*?>\s*Stuck\s*<\/span>/s
      assert html =~ "No live reporting - update the Stride plugin"
      refute html =~ "data-agent-signals"

      {stuck_at, _} = :binary.match(html, "data-agent-stuck")
      {dot_at, _} = :binary.match(html, "data-agent-status-dot")
      assert stuck_at < dot_at
    end

    test "a live silent agent is never Stuck although stuck is true" do
      html =
        render_at(
          working([lit("W7", :doing, :silent, 2700)])
          |> Map.merge(%{stuck: true, signal: :silent})
        )

      refute html =~ "data-agent-stuck"
      refute html =~ "Stuck"
      assert html =~ ~s(data-signal="silent")
    end

    test "stuck agents with any signal never show Stuck" do
      for signal <- [:active, :quiet, :silent, :failed] do
        html =
          render_at(
            working([lit("W7", :doing, signal)])
            |> Map.merge(%{stuck: true, signal: signal})
          )

        refute html =~ "data-agent-stuck", "signal #{signal}"
      end
    end

    test "an agent that is not stuck never shows Stuck, with or without a signal" do
      for signal <- [nil, :active] do
        html =
          render_at(
            working([lit("W7", :doing, signal)])
            |> Map.merge(%{stuck: false, signal: signal})
          )

        refute html =~ "data-agent-stuck"
      end
    end

    test "Failed with a Failed signal shows the word once, in the light, with no marker" do
      html =
        render_at(
          working([lit("W7", :doing, :failed)])
          |> Map.merge(%{failed: true, signal: :failed})
        )

      assert failed_words(html) == 1
      refute html =~ "data-agent-failed"
      assert signals_row(html) =~ ~s(data-signal="failed")
    end

    test "Failed with no signal shows the word once, in the marker, and no light" do
      entry = held("W7", :doing, %{signal: nil, live_reporting: false})
      html = render_at(working([entry]) |> Map.merge(%{failed: true, signal: nil}))

      assert failed_words(html) == 1
      assert html =~ "data-agent-failed"
      refute html =~ "data-agent-signals"
    end

    test "Failed on one task while the agent's signal is another shows the marker" do
      html =
        render_at(
          working([lit("W7", :doing, :silent)])
          |> Map.merge(%{failed: true, signal: :silent})
        )

      assert html =~ "data-agent-failed"
      assert failed_words(html) == 1
    end

    test "not failed shows no marker even with a Failed signal on an entry" do
      html = render_at(working([lit("W7", :doing, :failed)]))

      refute html =~ "data-agent-failed"
    end

    for locale <- ~w(de en es fr ja pt zh) do
      test "renders lights, Stuck and Failed in #{locale}" do
        Gettext.with_locale(KanbanWeb.Gettext, unquote(locale), fn ->
          lit = working([lit("W1", :doing, :quiet), lit("W2", :review, :active)])
          legacy = working([held("W3", :doing, %{live_reporting: false})])

          assert render_at(Map.merge(lit, %{failed: true, signal: :quiet})) =~ "data-signal"
          assert render_at(Map.merge(legacy, %{stuck: true, signal: nil})) =~ "data-agent-stuck"
        end)
      end
    end
  end
end
