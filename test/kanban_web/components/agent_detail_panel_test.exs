defmodule KanbanWeb.AgentDetailPanelTest do
  @moduledoc """
  Unit tests for the view-only `KanbanWeb.AgentDetailPanel` component, which
  renders the `Kanban.Agents.agent_detail/2` data shape.
  """
  use KanbanWeb.ConnCase, async: true

  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias Kanban.Agents.Event
  alias KanbanWeb.AgentDetailPanel

  defp detail(overrides \\ %{}) do
    base = %{
      name: "Claude",
      current_task: %{identifier: "W42", title: "Do the thing"},
      claims: [%{identifier: "W42", title: "Do the thing", at: ~U[2026-06-19 14:30:00Z]}],
      failures: [%{identifier: "W7", title: "Broke it", at: ~U[2026-06-18 09:00:00Z]}],
      recent_activity: [
        %Event{
          kind: :complete,
          actor: "Claude",
          identifier: "W42",
          title: "Do the thing",
          at: ~U[2026-06-19 14:30:00Z]
        }
      ],
      activity_series:
        Enum.map(0..13, fn i ->
          %{date: Date.add(~D[2026-06-07], i), count: if(i in [11, 13], do: 2, else: 0)}
        end),
      outcome: %{approved: 2, rejected: 1, in_progress: 0, success_rate: 2 / 3}
    }

    Map.merge(base, overrides)
  end

  # Renders the panel. With no `:expanded_sections` opt every section defaults
  # to expanded (nil set); pass a MapSet to collapse the sections it omits.
  defp render_panel(detail, opts \\ []) do
    assigns = %{
      detail: detail,
      expanded: Keyword.get(opts, :expanded_sections),
      apps_view: Keyword.get(opts, :apps_view),
      current_outcome: Keyword.get(opts, :current_outcome)
    }

    rendered_to_string(~H"""
    <AgentDetailPanel.panel
      detail={@detail}
      expanded_sections={@expanded}
      on_toggle="toggle_detail_section"
      apps_view={@apps_view}
      current_outcome={@current_outcome}
    />
    """)
  end

  test "renders all detail sections for a populated agent" do
    html = render_panel(detail())

    assert html =~ "data-agent-detail-panel"
    assert html =~ "Claude"
    assert html =~ "Current work"
    assert html =~ "W42"
    assert html =~ "Do the thing"
    assert html =~ ~s(data-agent-detail-section="claims")
    assert html =~ ~s(data-agent-detail-section="failures")
    assert html =~ "W7"
    assert html =~ "Recent activity"
    assert html =~ ~s(data-agent-detail-event="complete")
  end

  test "each section title row is a collapse toggle reflecting expanded state" do
    html = render_panel(detail())

    # Every category exposes a stable toggle marker, wired to the LiveView event.
    for section <- ~w(current claims failures activity) do
      assert html =~ ~s(data-agent-detail-section-toggle="#{section}")
    end

    assert html =~ ~s(phx-click="toggle_detail_section")
    assert html =~ ~s(phx-value-section="claims")
    # Expanded by default: aria-expanded true and the down chevron.
    assert html =~ ~s(aria-expanded="true")
    assert html =~ "hero-chevron-down"
  end

  test "a collapsed section hides its body and flips the chevron, others stay open" do
    # Everything expanded except failures.
    html = render_panel(detail(), expanded_sections: MapSet.new(~w(current claims activity)))

    # Failures body is hidden, but its toggle row (and count) remain visible.
    refute html =~ "W7"
    refute html =~ "Broke it"
    assert html =~ ~s(data-agent-detail-section-toggle="failures")
    assert html =~ ~s(aria-expanded="false")
    assert html =~ "hero-chevron-right"

    # A still-expanded section keeps rendering its body.
    assert html =~ "W42"
    assert html =~ "hero-chevron-down"
  end

  test "title rows carry the activity-list highlight tokens, not invented colors" do
    html = render_panel(detail())

    # Claims + Current work use the claim/doing soft tint; failures the blocked
    # soft tint; recent activity the neutral sunken surface. All theme-aware
    # tokens reused from TaskTokens / the status palette.
    assert html =~ "var(--st-doing-soft)"
    assert html =~ "var(--st-blocked-soft)"
    assert html =~ "var(--surface-sunken)"
    # Left-accent tones mirror the activity feed rows.
    assert html =~ "var(--st-doing)"
    assert html =~ "var(--st-blocked)"
  end

  test "count badges and labels stay on the title rows, even when collapsed" do
    # Collapse claims and activity; their labels + count badges must still show.
    html = render_panel(detail(), expanded_sections: MapSet.new(~w(current failures)))

    assert html =~ ~s(data-agent-detail-section-toggle="claims")
    assert html =~ "Claims"
    assert html =~ ~s(data-agent-detail-section-toggle="activity")
    assert html =~ "Recent activity"
    # The count badge markup (tabular-nums span) is still emitted on the row.
    assert html =~ "font-variant-numeric: tabular-nums"
  end

  test "handles a missing current task" do
    html = render_panel(detail(%{current_task: nil}))

    assert html =~ "data-agent-detail-no-current"
    assert html =~ "No active task"
  end

  test "shows the empty caption when there are no failures" do
    html = render_panel(detail(%{failures: []}))

    assert html =~ ~s(data-agent-detail-section="failures")
    assert html =~ "None"
  end

  test "shows the empty caption when there is no recent activity" do
    html = render_panel(detail(%{recent_activity: []}))

    assert html =~ "No recent activity."
    refute html =~ "data-agent-detail-event="
  end

  test "a collapsed section omits its empty-state caption too" do
    html =
      render_panel(detail(%{failures: []}),
        expanded_sections: MapSet.new(~w(current claims activity))
      )

    # The failures section is collapsed, so even its "None" caption is hidden.
    assert html =~ ~s(data-agent-detail-section-toggle="failures")
    refute html =~ "None"
  end

  describe "the current task's last hook outcome (W3279)" do
    defp current_entry(outcome) do
      %{
        identifier: "W42",
        title: "Do the thing",
        failed: outcome[:state] == "failed",
        last_hook_outcome:
          Map.merge(
            %{
              hook: "after_doing",
              attempt: 1,
              state: "failed",
              duration_ms: nil,
              failed_command: nil,
              timed_out: false
            },
            outcome
          )
      }
    end

    test "shows the failed outcome and its command under the current task" do
      html =
        render_panel(detail(),
          current_outcome: current_entry(%{state: "failed", failed_command: "mix credo --strict"})
        )

      assert html =~ ~s(data-agent-hook-outcome data-hook="after_doing" data-state="failed")
      assert html =~ "after_doing #1 failed:"
      assert html =~ ~r/<code data-agent-hook-command[^>]*>mix credo --strict<\/code>/
    end

    test "escapes markup in the failed command" do
      html =
        render_panel(detail(),
          current_outcome: current_entry(%{state: "failed", failed_command: "<script>x</script>"})
        )

      refute html =~ "<script>x</script>"
      assert html =~ "&lt;script&gt;x&lt;/script&gt;"
    end

    test "shows no hook line without an outcome" do
      refute render_panel(detail()) =~ "data-agent-hook-outcome"

      entry = %{} |> current_entry() |> Map.put(:last_hook_outcome, nil)
      html = render_panel(detail(), current_outcome: entry)
      refute html =~ "data-agent-hook-outcome"
    end

    test "shows no hook line when the current section is collapsed" do
      html =
        render_panel(detail(),
          current_outcome: current_entry(%{state: "started"}),
          expanded_sections: MapSet.new(["claims"])
        )

      refute html =~ "data-agent-hook-outcome"
    end
  end

  describe "activity charts under the agent name" do
    test "renders the daily-completion sparkline bars for an active agent" do
      html = render_panel(detail())

      assert html =~ "data-agent-detail-sparkline"
      # One bar per day in the series (14-day window).
      bars = Regex.scan(~r/data-agent-detail-spark-bar=/, html)
      assert length(bars) == 14
      # Bars reuse the done token, not a hardcoded color.
      assert html =~ "background: var(--st-done)"
    end

    test "renders the success donut with a readable percentage" do
      html = render_panel(detail())

      assert html =~ "data-agent-detail-success"
      # 2 approved of 3 reviewed → 67%.
      assert html =~ "67%"
      assert html =~ "stroke=\"var(--st-done)\""
    end

    test "shows a single empty-state when the agent has no activity" do
      html =
        render_panel(
          detail(%{
            activity_series: Enum.map(0..13, &%{date: Date.add(~D[2026-06-07], &1), count: 0}),
            outcome: %{approved: 0, rejected: 0, in_progress: 0, success_rate: 0.0}
          })
        )

      assert html =~ "data-agent-detail-charts-empty"
      assert html =~ "No activity yet."
      refute html =~ "data-agent-detail-sparkline"
      refute html =~ "data-agent-detail-success"
    end

    test "shows the donut with an em-dash when nothing has been reviewed yet" do
      html =
        render_panel(
          detail(%{
            activity_series: Enum.map(0..13, &%{date: Date.add(~D[2026-06-07], &1), count: 0}),
            outcome: %{approved: 0, rejected: 0, in_progress: 2, success_rate: 0.0}
          })
        )

      # In-progress work but no reviews: the donut renders with a placeholder,
      # never a 0%/divide-by-zero artifact.
      assert html =~ "data-agent-detail-success"
      assert html =~ "—"
      refute html =~ "data-agent-detail-charts-empty"
    end
  end

  describe "timestamps" do
    test "render the compact local date and time in the viewer's zone and language" do
      KanbanWeb.LocalTime.put_timezone("America/Toronto")
      at = ~U[2026-11-11 04:56:00Z]

      detail =
        detail(%{
          claims: [%{identifier: "W42", title: "Do the thing", at: at}],
          failures: [],
          recent_activity: [%Event{kind: :complete, actor: "Claude", identifier: "W42", at: at}]
        })

      en = render_panel(detail)
      assert length(Regex.scan(~r/>Nov 10, 11:56 PM<\/time>/, en)) == 2
      assert en =~ ~s(title="November 10, 2026 at 11:56 PM EST")
      assert en =~ ~s(datetime="2026-11-11T04:56:00Z")
      refute en =~ "UTC"

      de = Gettext.with_locale(KanbanWeb.Gettext, "de", fn -> render_panel(detail) end)
      assert de =~ ">10. Nov., 23:56</time>"
      assert de =~ ~s(datetime="2026-11-11T04:56:00Z")
    end
  end

  describe "As the apps see it (W3176)" do
    @apps_open MapSet.new(~w(current claims failures activity apps))

    defp apps_entry(overrides \\ %{}) do
      Map.merge(
        %{
          name: "Claude",
          owner: %{id: 7, name: "Ada Lovelace"},
          status: :working,
          stuck: false,
          dormant: false,
          last_active_at: ~U[2026-11-11 04:56:00Z],
          current_task: %{identifier: "W42", title: "Do the thing"},
          current_tasks: [
            %{
              identifier: "W42",
              title: "Do the thing",
              column: :doing,
              claimed_at: ~U[2026-11-11 04:56:00Z]
            },
            %{identifier: "W43", title: "Check the thing", column: :review, claimed_at: nil}
          ],
          today: 3,
          last_7d: 11,
          via: ["stride:task-runner", "subagent"]
        },
        overrides
      )
    end

    defp apps_ok(entry, working \\ 2), do: {:ok, %{entry: entry, agents_working: working}}

    defp field(html, marker) do
      html
      |> LazyHTML.from_fragment()
      |> LazyHTML.query(~s([data-apps-view-field="#{marker}"]))
      |> LazyHTML.text()
      |> String.split()
      |> Enum.join(" ")
    end

    test "Panel renders the apps section collapsed by default" do
      html =
        render_panel(detail(),
          expanded_sections: MapSet.new(~w(current claims failures activity)),
          apps_view: apps_ok(apps_entry())
        )

      assert html =~ "data-agent-detail-apps"
      assert html =~ "As the apps see it"

      assert html =~
               ~r/data-agent-detail-section-toggle="apps"[^>]*aria-expanded="false"/s

      refute html =~ "data-apps-view-entry"
    end

    test "Panel renders labelled values for an entry" do
      html =
        render_panel(detail(), expanded_sections: @apps_open, apps_view: apps_ok(apps_entry()))

      for label <-
            ~w(Name Owner Status Stuck Dormant Via Today) ++
              ["Current task", "Current tasks", "Last 7 days", "Last active", "Agents working"] do
        assert html =~ ~s(>#{label}</dt>)
      end

      assert field(html, "name") == "Claude"
      assert field(html, "owner") == "Ada Lovelace"
      assert field(html, "status") == "Working"
      assert field(html, "stuck") == "No"
      assert field(html, "dormant") == "No"
      assert field(html, "current_task") == "W42 Do the thing"
      assert field(html, "current_tasks") =~ "W42 Do the thing · Doing ·"
      assert field(html, "current_tasks") =~ "W43 Check the thing · Review · Never"
      assert field(html, "via") == "stride:task-runner, subagent"
      assert field(html, "today") == "3"
      assert field(html, "last_7d") == "11"
      assert field(html, "agents_working") == "2"
      assert html =~ "overflow-wrap: anywhere"

      refute html =~ "%{"
      refute html =~ ":working"
      refute html =~ ~s("name":)
    end

    test "Panel renders an entry with empty current_tasks and via" do
      entry =
        apps_entry(%{
          owner: nil,
          status: :idle,
          stuck: true,
          dormant: true,
          current_task: nil,
          current_tasks: [],
          via: [],
          last_active_at: nil
        })

      html = render_panel(detail(), expanded_sections: @apps_open, apps_view: apps_ok(entry, 0))

      assert field(html, "owner") == "None"
      assert field(html, "status") == "Idle"
      assert field(html, "stuck") == "Yes"
      assert field(html, "current_task") == "None"
      assert field(html, "current_tasks") == "None"
      assert field(html, "via") == "None"
      assert field(html, "last_active") == "Never"
      assert field(html, "agents_working") == "0"
      refute html =~ "data-apps-view-task"
      refute html =~ "data-apps-view-utc"
    end

    test "Panel renders local time with UTC beside it" do
      KanbanWeb.LocalTime.put_timezone("America/Toronto")
      entry = apps_entry(%{current_tasks: [hd(apps_entry().current_tasks)]})
      view = apps_ok(entry)

      en = render_panel(detail(), expanded_sections: @apps_open, apps_view: view)
      assert field(en, "last_active") == "Nov 10, 11:56 PM (2026-11-11T04:56:00Z)"
      assert field(en, "current_tasks") =~ "Nov 10, 11:56 PM (2026-11-11T04:56:00Z)"
      assert length(Regex.scan(~r/data-apps-view-utc/, en)) == 2

      de =
        Gettext.with_locale(KanbanWeb.Gettext, "de", fn ->
          render_panel(detail(), expanded_sections: @apps_open, apps_view: view)
        end)

      assert field(de, "last_active") == "10. Nov., 23:56 (2026-11-11T04:56:00Z)"
      assert de =~ "Zuletzt aktiv"
    end

    test "Panel renders the plan_locked message" do
      html = render_panel(detail(), expanded_sections: @apps_open, apps_view: :plan_locked)

      assert html =~ "data-apps-view-plan-locked"
      assert html =~ "include the Stride apps, so they show nothing for this agent."
      refute html =~ "data-apps-view-entry"
      refute html =~ "data-apps-view-no-entry"
    end

    test "Panel renders the no_entry message" do
      html = render_panel(detail(), expanded_sections: @apps_open, apps_view: :no_entry)

      assert html =~ "data-apps-view-no-entry"
      assert html =~ "list this agent."
      refute html =~ "data-apps-view-entry"
      refute html =~ "data-apps-view-plan-locked"
    end

    test "Panel renders nothing in the section body before the view is loaded" do
      html = render_panel(detail(), expanded_sections: @apps_open, apps_view: nil)

      assert html =~ "As the apps see it"
      refute html =~ "data-apps-view-"
    end

    test "Panel escapes agent names and task titles" do
      entry =
        apps_entry(%{
          name: "<script>x</script>",
          current_task: %{identifier: "W42", title: "<b>bold</b>"}
        })

      html = render_panel(detail(), expanded_sections: @apps_open, apps_view: apps_ok(entry))

      refute html =~ "<script>x</script>"
      refute html =~ "<b>bold</b>"
      assert html =~ "&lt;script&gt;"
    end
  end
end
