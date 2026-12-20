defmodule KanbanWeb.TargetRiskExplainerTest do
  @moduledoc """
  Unit tests for the `KanbanWeb.TargetRiskExplainer` function component. The
  explainer is fed hand-built rollup maps (the `:targets` shape returned by
  `Kanban.Targets.DeliveryRollup.build/2`, including the `:stalled_details`
  breakdown) so it exercises no database.
  """
  use KanbanWeb.ConnCase, async: true

  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias KanbanWeb.TargetRiskExplainer

  defp render_explainer(targets) do
    assigns = %{targets: targets}

    rendered_to_string(~H"""
    <TargetRiskExplainer.target_risk_explainer targets={@targets} />
    """)
  end

  defp entry(status, target, details) do
    %{
      status: status,
      target: target,
      goals: [],
      agents: [],
      stalled_goals: [],
      stalled_agents: [],
      stalled_details: details
    }
  end

  defp target(id, name), do: %{id: id, name: name}

  # A target carrying its own due date, plus the projected completion date the
  # rollup entry has carried since W1952 — the pair the slip reason names.
  defp dated_entry(status, id, name, opts) do
    status
    |> entry(
      %{id: id, name: name, target_date: Keyword.fetch!(opts, :target_date)},
      Keyword.get(opts, :details, [])
    )
    |> Map.put(:estimated_completion_date, Keyword.get(opts, :estimate))
  end

  defp goal(id, title), do: %{id: id, title: title}

  defp agent(name, opts) do
    %{
      name: name,
      stuck: Keyword.get(opts, :stuck, false),
      dormant: Keyword.get(opts, :dormant, false)
    }
  end

  describe "target_risk_explainer/1 with at-risk targets" do
    test "lists each at-risk target's stalled goals and the agents on them" do
      html =
        render_explainer([
          entry(:at_risk, target(1, "Launch"), [
            %{goal: goal(10, "Ship API"), agents: [agent("Ada", stuck: true)]}
          ])
        ])

      assert html =~ "data-target-risk-explainer"
      # The band's vertical padding lives on .agents-risk-band so a
      # compression pass can target it from a media query.
      assert html =~ ~s(class="stride-screen agents-risk-band")
      assert html =~ "Why targets are at risk"
      assert html =~ ~s(data-target-risk-card="1")
      assert html =~ "Launch"
      assert html =~ "At-risk"
      assert html =~ ~s(data-target-risk-goal="10")
      assert html =~ "Ship API"
      assert html =~ ~s(data-target-risk-agent="Ada")
      assert html =~ "Stuck"
    end

    test "pairs each stalled goal with only its own agents" do
      html =
        render_explainer([
          entry(:at_risk, target(1, "Launch"), [
            %{goal: goal(10, "Goal A"), agents: [agent("Ada", stuck: true)]},
            %{goal: goal(11, "Goal B"), agents: [agent("Zoe", dormant: true)]}
          ])
        ])

      # Ada appears in Goal A's block; Zoe in Goal B's — extract each block.
      block_a = between(html, ~s(data-target-risk-goal="10"), ~s(data-target-risk-goal="11"))
      assert block_a =~ "Ada"
      refute block_a =~ "Zoe"

      assert html =~ "Dormant"
    end

    test "uses dark-mode-safe tokens, not hardcoded colors" do
      html =
        render_explainer([
          entry(:at_risk, target(1, "Launch"), [
            %{goal: goal(10, "Ship API"), agents: [agent("Ada", stuck: true)]}
          ])
        ])

      assert html =~ "var(--st-doing)"
      assert html =~ "var(--st-blocked-soft)"
      refute html =~ "text-gray-"
      refute html =~ "bg-white"
      refute html =~ "#fff"
    end
  end

  describe "target_risk_explainer/1 with an estimate slip (W1952)" do
    test "explains an at-risk target whose only problem is a slipping estimate" do
      html =
        render_explainer([
          dated_entry(:at_risk, 1, "Launch",
            target_date: ~D[2026-07-26],
            estimate: ~D[2026-08-10]
          )
        ])

      # Before W1952 this entry was filtered out entirely: no stalled details
      # meant the badge changed with no explanation anywhere in the UI.
      assert html =~ "data-target-risk-explainer"
      assert html =~ ~s(data-target-risk-slip="1")
      # The reason names BOTH dates, so the user can see the relationship.
      assert html =~ "Aug 10, 2026"
      assert html =~ "Jul 26, 2026"
      assert html =~ "Reduce remaining work or move the target date"
    end

    test "shows the slip reason alongside stalled goals when a target has both" do
      html =
        render_explainer([
          dated_entry(:at_risk, 1, "Launch",
            target_date: ~D[2026-07-26],
            estimate: ~D[2026-08-10],
            details: [%{goal: goal(10, "Ship API"), agents: [agent("Ada", stuck: true)]}]
          )
        ])

      assert html =~ ~s(data-target-risk-slip="1")
      assert html =~ ~s(data-target-risk-goal="10")
      assert html =~ "Ship API"
    end

    # W2983: the rollup entry's estimate is the summary's, which is the stored
    # forecast's p50 date since W2982. The explainer names that date and
    # decides the slip from it, the same comparison the at-risk badge makes.
    test "explains a slip by the summary's estimate" do
      slipping =
        render_explainer([
          dated_entry(:at_risk, 1, "Launch",
            target_date: ~D[2026-12-31],
            estimate: ~D[2027-01-01]
          )
        ])

      on_the_day =
        render_explainer([
          dated_entry(:at_risk, 2, "Beta",
            target_date: ~D[2026-12-31],
            estimate: ~D[2026-12-31]
          )
        ])

      assert slipping =~ ~s(data-target-risk-slip="1")
      assert slipping =~ "Jan 1, 2027"
      assert slipping =~ "Dec 31, 2026"
      refute on_the_day =~ "data-target-risk-explainer"
    end

    test "an estimate on or before the target date is not a slip" do
      html =
        render_explainer([
          dated_entry(:at_risk, 1, "Launch",
            target_date: ~D[2026-07-26],
            estimate: ~D[2026-07-26]
          )
        ])

      # Nothing stalled and nothing slipped — no reason to give, so nothing is
      # rendered, exactly as before W1952.
      refute html =~ "data-target-risk-explainer"
    end

    test "an on-track target with a slipping estimate is not explained" do
      html =
        render_explainer([
          dated_entry(:on_track, 1, "Launch",
            target_date: ~D[2026-07-26],
            estimate: ~D[2026-08-10]
          )
        ])

      refute html =~ "data-target-risk-explainer"
    end
  end

  describe "target_risk_explainer/1 — no-estimate lag fallback (D495)" do
    test "renders a reason for an at-risk target with no estimate (lag fallback)" do
      html =
        render_explainer([
          dated_entry(:at_risk, 1, "Launch", target_date: ~D[2026-07-26], estimate: nil)
        ])

      assert html =~ "data-target-risk-explainer"
      assert html =~ ~s(data-target-risk-lag="1")
      assert html =~ "There is no forecast for this target yet"
      refute html =~ "data-target-risk-slip"
    end

    test "explains an at-risk entry that carries no estimate key at all" do
      html = render_explainer([entry(:at_risk, target(1, "Launch"), [])])

      assert html =~ ~s(data-target-risk-lag="1")
    end

    test "a slipped at-risk target shows the slip reason, not the lag reason" do
      html =
        render_explainer([
          dated_entry(:at_risk, 1, "Launch",
            target_date: ~D[2026-07-26],
            estimate: ~D[2026-08-10]
          )
        ])

      assert html =~ ~s(data-target-risk-slip="1")
      refute html =~ "data-target-risk-lag"
    end

    test "an on-track target with no estimate gets no lag reason" do
      html =
        render_explainer([
          dated_entry(:on_track, 1, "Launch", target_date: ~D[2026-07-26], estimate: nil)
        ])

      refute html =~ "data-target-risk-explainer"
    end
  end

  describe "target_risk_explainer/1 with nothing at risk" do
    test "renders nothing when there are no targets" do
      refute render_explainer([]) =~ "data-target-risk-explainer"
    end

    test "renders nothing for an on-track target that would have lagged before D495" do
      # Status now reads On-track for a lagging target whose estimate lands in
      # time, so the rollup hands the explainer an on-track entry with an early
      # estimate: no card.
      html =
        render_explainer([
          dated_entry(:on_track, 1, "Launch",
            target_date: ~D[2026-07-26],
            estimate: ~D[2026-07-20]
          )
        ])

      refute html =~ "data-target-risk-explainer"
    end

    test "ignores non-at-risk targets even when they carry stalled details" do
      html =
        render_explainer([
          entry(:on_track, target(1, "Launch"), [
            %{goal: goal(10, "Ship API"), agents: [agent("Ada", stuck: true)]}
          ])
        ])

      refute html =~ "data-target-risk-explainer"
    end
  end

  # The substring of `html` between the first occurrence of `from` and the
  # next occurrence of `to` (or end of string when `to` is absent).
  defp between(html, from, to) do
    [_, rest] = String.split(html, from, parts: 2)

    case String.split(rest, to, parts: 2) do
      [head, _] -> head
      [head] -> head
    end
  end

  describe "target_risk_explainer/1 — predecessor late (W3164)" do
    defp render_waiting(targets, waiting_on, dependencies?) do
      assigns = %{targets: targets, waiting_on: waiting_on, deps?: dependencies?}

      rendered_to_string(~H"""
      <TargetRiskExplainer.target_risk_explainer
        targets={@targets}
        waiting_on={@waiting_on}
        dependencies?={@deps?}
      />
      """)
    end

    defp slipped_launch do
      dated_entry(:at_risk, 1, "Launch", target_date: ~D[2026-12-31], estimate: ~D[2027-04-15])
    end

    test "the risk explainer lists the predecessor-late reason" do
      waiting_on = %{1 => %{target_id: 9, name: "Platform", estimate: ~D[2027-03-01]}}
      html = render_waiting([slipped_launch()], waiting_on, true)

      assert html =~ ~s(data-target-risk-predecessor="1")
      assert html =~ "It waits on Platform, estimated to finish Mar 1, 2027"
      assert html =~ ~s(data-target-risk-slip="1")
    end

    test "a predecessor the viewer cannot see is never named" do
      waiting_on = %{1 => %{target_id: nil, name: nil, estimate: ~D[2027-03-01]}}
      html = render_waiting([slipped_launch()], waiting_on, true)

      assert html =~ "It waits on another target, estimated to finish Mar 1, 2027"
    end

    test "no reason with the flag off, nothing waiting, or no slip" do
      waiting_on = %{1 => %{target_id: 9, name: "Platform", estimate: ~D[2027-03-01]}}

      not_slipped =
        dated_entry(:at_risk, 1, "Launch",
          target_date: ~D[2026-12-31],
          estimate: ~D[2026-12-01],
          details: [%{goal: goal(10, "Ship API"), agents: [agent("a", stuck: true)]}]
        )

      refute render_waiting([slipped_launch()], waiting_on, false) =~
               "data-target-risk-predecessor"

      refute render_waiting([slipped_launch()], %{}, true) =~ "data-target-risk-predecessor"
      refute render_waiting([not_slipped], waiting_on, true) =~ "data-target-risk-predecessor"
      refute render_explainer([slipped_launch()]) =~ "data-target-risk-predecessor"
    end

    test "names the predecessor's date in the current language" do
      waiting_on = %{1 => %{target_id: 9, name: "Platform", estimate: ~D[2027-03-01]}}

      html =
        Gettext.with_locale(KanbanWeb.Gettext, "ja", fn ->
          render_waiting([slipped_launch()], waiting_on, true)
        end)

      assert html =~ "Platform を待機しています。その完了予定は 2027/03/01"
    end
  end

  describe "target_risk_explainer/1 — local dates" do
    test "names both slip dates in the current language without a zone shift" do
      KanbanWeb.LocalTime.put_timezone("Pacific/Kiritimati")

      html =
        Gettext.with_locale(KanbanWeb.Gettext, "ja", fn ->
          render_explainer([
            dated_entry(:at_risk, 1, "Launch",
              target_date: ~D[2026-07-26],
              estimate: ~D[2026-08-10]
            )
          ])
        end)

      assert html =~ "2026/08/10"
      assert html =~ "2026/07/26"
      refute html =~ "Aug 10, 2026"
    end
  end

  describe "target_risk_explainer/1 — heading" do
    defp render_heading(targets, heading) do
      assigns = %{targets: targets, heading: heading}

      rendered_to_string(~H"""
      <TargetRiskExplainer.target_risk_explainer targets={@targets} heading={@heading} />
      """)
    end

    defp stalled_launch do
      entry(:at_risk, target(1, "Launch"), [
        %{goal: goal(10, "Ship API"), agents: [agent("Ada", stuck: true)]}
      ])
    end

    test "Explainer renders the single-target heading for one entry" do
      html = render_heading([stalled_launch()], :target)

      assert html =~ "Why this target is at risk"
      refute html =~ "Why targets are at risk"
      assert html =~ ~s(data-target-risk-card="1")
    end

    test "defaults to the plural heading the Agents view uses" do
      html = render_explainer([stalled_launch()])

      assert html =~ "Why targets are at risk"
      refute html =~ "Why this target is at risk"
    end

    test "Explainer renders nothing for an entry that is not at risk" do
      on_track =
        entry(:on_track, target(1, "Launch"), [
          %{goal: goal(10, "Ship API"), agents: [agent("Ada", stuck: true)]}
        ])

      html = render_heading([on_track], :target)

      refute html =~ "data-target-risk-explainer"
      refute html =~ "Why this target is at risk"
    end
  end

  describe "target_risk_explainer/1 reads Silent, Stuck and Dormant apart (W3296)" do
    defp stalled_html(agent) do
      render_explainer([
        entry(:at_risk, target(1, "Launch"), [%{goal: goal(10, "Ship API"), agents: [agent]}])
      ])
    end

    defp reasons(html),
      do: Regex.scan(~r/data-target-risk-reason="(\w+)"/, html) |> Enum.map(&Enum.at(&1, 1))

    test "names a stuck agent Silent when it has a signal, never Stuck" do
      for signal <- [:active, :quiet, :silent, :failed] do
        html = stalled_html(%Kanban.Agents.Agent{name: "Ada", stuck: true, signal: signal})

        assert html =~ ~s(data-target-risk-agent="Ada")
        assert reasons(html) == ["silent"]
        assert html =~ "Silent"
        refute html =~ "Stuck"
      end
    end

    test "names a stuck agent with no signal Stuck, the legacy case, never Silent" do
      html = stalled_html(%Kanban.Agents.Agent{name: "Ada", stuck: true, signal: nil})

      assert reasons(html) == ["stuck"]
      assert html =~ "Stuck"
      refute html =~ "Silent"
    end

    test "a plain map with no signal key reads Stuck" do
      html = stalled_html(agent("Ada", stuck: true))

      assert reasons(html) == ["stuck"]
      refute html =~ "Silent"
    end

    test "a plain map with a signal key reads Silent" do
      html = "Ada" |> agent(stuck: true) |> Map.put(:signal, :silent) |> stalled_html()

      assert reasons(html) == ["silent"]
      refute html =~ "Stuck"
    end

    test "names neither Silent nor Stuck for an agent that is only dormant" do
      for signal <- [nil, :active, :silent, :failed] do
        html =
          stalled_html(%Kanban.Agents.Agent{
            name: "Ada",
            stuck: false,
            dormant: true,
            signal: signal
          })

        assert reasons(html) == ["dormant"]
        assert html =~ "Dormant"
        refute html =~ "Stuck"
        refute html =~ "Silent"
      end
    end

    test "a Silent agent that is also dormant shows both reasons, Silent first" do
      html =
        stalled_html(%Kanban.Agents.Agent{
          name: "Ada",
          stuck: true,
          dormant: true,
          signal: :silent
        })

      assert reasons(html) == ["silent", "dormant"]
    end

    test "a legacy stuck agent that is also dormant shows Stuck and Dormant" do
      html =
        stalled_html(%Kanban.Agents.Agent{name: "Ada", stuck: true, dormant: true, signal: nil})

      assert reasons(html) == ["stuck", "dormant"]
    end

    test "the Silent chip is grey ink, not the blocked red, and carries its word" do
      html = stalled_html(%Kanban.Agents.Agent{name: "Ada", stuck: true, signal: :silent})

      [_, chip] = String.split(html, ~s(data-target-risk-reason="silent"), parts: 2)
      chip = chip |> String.split("</span>", parts: 2) |> hd()

      assert chip =~ "var(--ink-2)"
      assert chip =~ "var(--surface-2)"
      refute chip =~ "var(--st-blocked"
      assert chip =~ "Silent"
    end

    test "the Stuck chip keeps the blocked tokens" do
      html = stalled_html(%Kanban.Agents.Agent{name: "Ada", stuck: true, signal: nil})

      [_, chip] = String.split(html, ~s(data-target-risk-reason="stuck"), parts: 2)
      chip = chip |> String.split("</span>", parts: 2) |> hd()

      assert chip =~ "var(--st-blocked)"
    end
  end
end
