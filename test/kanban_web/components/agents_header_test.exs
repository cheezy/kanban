defmodule KanbanWeb.AgentsHeaderTest do
  @moduledoc """
  Contract tests for `KanbanWeb.AgentsHeader.header/1` — the header band
  above the two-column body of the Agents view.
  """
  use KanbanWeb.ConnCase, async: true

  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias KanbanWeb.AgentsHeader

  defp stats(overrides \\ %{}) do
    Map.merge(
      %{
        created_today: 0,
        claimed_today: 0,
        completed_today: 0,
        approved_today: 0
      },
      overrides
    )
  end

  defp fleet_health(overrides \\ %{}) do
    Map.merge(%{working: 0, waiting: 0, stuck: 0, idle: 0, silent: 0, failed_hook: 0}, overrides)
  end

  defp render(
         stats,
         event_count_24h,
         fleet_health \\ fleet_health(),
         filters \\ %{}
       ) do
    assigns = %{
      stats: stats,
      event_count_24h: event_count_24h,
      fleet_health: fleet_health,
      boards: Map.get(filters, :boards, []),
      board_id: Map.get(filters, :board_id, nil),
      between_tasks: Map.get(filters, :between_tasks, 0)
    }

    rendered_to_string(~H"""
    <AgentsHeader.header
      stats={@stats}
      fleet_health={@fleet_health}
      event_count_24h={@event_count_24h}
      boards={@boards}
      board_id={@board_id}
      between_tasks={@between_tasks}
    />
    """)
  end

  describe "header/1 — markers and title" do
    test "outermost element carries data-agents-header and the band classes" do
      html = render(stats(), 0)

      assert html =~ "data-agents-header"
      # The band's vertical padding lives on .agents-header-band so a
      # compression pass can target it from a media query.
      assert html =~ ~s(class="stride-screen agents-header-band")
    end

    test "renders the H1 with the gettext title" do
      html = render(stats(), 0)

      assert html =~ ~r/<h1[^>]*>\s*Agent activity\s*<\/h1>/
    end
  end

  describe "header/1 — scope filters (W1383)" do
    test "renders the board filter form inside the header" do
      html = render(stats(), 0)

      # The board filter lives in the header, preserving the form id and
      # field-name contract AgentsLive.handle_event(\"filter_change\", ...) depends on.
      assert html =~ ~s(id="agents-filter-form")
      assert html =~ ~s(phx-change="filter_change")
      assert html =~ ~s(name="board_id")
      assert html =~ "All boards"
    end

    # W3180: the time-range menu left the page; the board selector stays.
    test "AgentsHeader header renders no time-range select" do
      html = render(stats(), 0)

      assert html =~ ~s(id="agents-filter-board")
      refute html =~ ~s(name="time_range")
      refute html =~ "agents-filter-days"
      refute html =~ "All time"
      refute html =~ ~s(aria-label="Time range")
    end

    test "renders an option per board and marks the selected board" do
      filters = %{boards: [%{id: 1, name: "Alpha"}, %{id: 2, name: "Bravo"}], board_id: 2}
      html = render(stats(), 0, fleet_health(), filters)

      assert html =~ "Alpha"
      assert html =~ "Bravo"
      assert html =~ ~r/<option value="2"[^>]*selected[^>]*>\s*Bravo/
    end

    test "the board select carries an accessible label" do
      html = render(stats(), 0)

      assert html =~ ~s(aria-label="Board")
    end
  end

  describe "header/1 — subtitle pluralization" do
    test "renders the singular subtitle when there is exactly one event" do
      html = render(stats(), 1)

      assert html =~ "last 24h"
      assert html =~ "1 event"
      refute html =~ "events"
    end

    test "renders the plural subtitle when there are multiple events" do
      html = render(stats(), 42)

      assert html =~ "42 events"
    end

    test "renders the plural subtitle when there are zero events" do
      html = render(stats(), 0)

      assert html =~ "0 events"
    end
  end

  describe "header/1 — KV stat cards" do
    test "renders the four KV cards in the configured order" do
      html =
        render(
          stats(%{created_today: 8, claimed_today: 3, completed_today: 5, approved_today: 2}),
          0
        )

      assert html =~ ~s(data-agents-header-kv="created-today")
      assert html =~ ~s(data-agents-header-kv="claimed-today")
      assert html =~ ~s(data-agents-header-kv="completed-today")
      assert html =~ ~s(data-agents-header-kv="approved-today")

      # Order matters — created is leftmost, immediately before claimed.
      created_pos = :binary.match(html, "created-today") |> elem(0)
      claimed_pos = :binary.match(html, "claimed-today") |> elem(0)
      completed_pos = :binary.match(html, "completed-today") |> elem(0)
      approved_pos = :binary.match(html, "approved-today") |> elem(0)

      assert created_pos < claimed_pos
      assert claimed_pos < completed_pos
      assert completed_pos < approved_pos
    end

    # W3180: cycle time moved off /agents (it is on /metrics).
    test "AgentsHeader header renders no cycle-time card" do
      html = render(stats(%{completed_today: 3}), 0)

      refute html =~ ~s(data-agents-header-kv="cycle-time")
      refute html =~ "Cycle time"
    end

    test "AgentsHeader header renders the agent counts and today's four tiles" do
      html =
        render(
          stats(%{created_today: 8, claimed_today: 3, completed_today: 5, approved_today: 2}),
          0,
          fleet_health(%{working: 4, waiting: 1, stuck: 1, idle: 6})
        )

      for {marker, value} <- [
            {"created-today", "8"},
            {"claimed-today", "3"},
            {"completed-today", "5"},
            {"approved-today", "2"}
          ] do
        assert kv_value(html, marker) == value
      end

      for status <- ~w(working waiting stuck idle) do
        assert html =~ ~s(data-agents-fleet-health-stat="#{status}")
      end

      assert length(Regex.scan(~r/data-agents-header-kv="/, html)) == 4
    end

    test "AgentsHeader header renders zero tiles for a board with no activity today" do
      html = render(stats(), 0)

      for marker <- ~w(created-today claimed-today completed-today approved-today) do
        assert kv_value(html, marker) == "0"
      end
    end

    test "renders the stat values inside the value <dd> cells" do
      html = render(stats(%{claimed_today: 7, completed_today: 4, approved_today: 1}), 0)

      assert html =~ ~r{<dd[^>]*>\s*7\s*</dd>}
      assert html =~ ~r{<dd[^>]*>\s*4\s*</dd>}
      assert html =~ ~r{<dd[^>]*>\s*1\s*</dd>}
    end

    test "renders the stat values at 24px" do
      html = render(stats(%{claimed_today: 7}), 0)

      # The kv value <dd> uses the 24px size.
      assert html =~ ~r{<dd[^>]*font-size: 24px[^>]*>\s*7\s*</dd>}
      # The h1 and fleet-health values are untouched (still 18px).
      assert html =~ "font-size: 18px"
    end

    test "applies the doing/review/done tone CSS variables to the correct cards" do
      html = render(stats(%{claimed_today: 1, completed_today: 1, approved_today: 1}), 0)

      assert html =~ "var(--st-doing)"
      assert html =~ "var(--st-review)"
      assert html =~ "var(--st-done)"
    end

    test "value cells use tabular-nums for alignment" do
      html = render(stats(), 0)

      assert html =~ "font-variant-numeric: tabular-nums"
    end

    test "renders the gettext labels with UCASE styling" do
      html = render(stats(), 0)

      assert html =~ "Created today"
      assert html =~ "Claimed today"
      assert html =~ "Completed today"
      assert html =~ "Approved today"
      assert html =~ "text-transform: uppercase"
      assert html =~ "letter-spacing: 0.08em"
    end
  end

  describe "header/1 — visual styling" do
    test "uses var(--line) for the border-bottom" do
      html = render(stats(), 0)

      assert html =~ "border-bottom: 1px solid var(--line)"
    end
  end

  describe "header/1 — fleet-health rollup" do
    test "renders the four status counts in the rollup" do
      html =
        render(stats(), 0, fleet_health(%{working: 3, waiting: 2, stuck: 1, idle: 4}))

      assert html =~ "data-agents-fleet-health"
      assert html =~ ~s(data-agents-fleet-health-stat="working")
      assert html =~ ~s(data-agents-fleet-health-stat="waiting")
      assert html =~ ~s(data-agents-fleet-health-stat="stuck")
      assert html =~ ~s(data-agents-fleet-health-stat="idle")
    end

    test "renders gettext-wrapped labels for each status" do
      html = render(stats(), 0, fleet_health(%{stuck: 1}))

      assert html =~ "Working"
      assert html =~ "Waiting"
      assert html =~ "Silent"
      assert html =~ "Failed hook"
      assert html =~ "Stuck"
      assert html =~ "Idle"
    end

    test "emphasizes stuck and idle with soft-background design tokens" do
      html = render(stats(), 0, fleet_health(%{stuck: 2, idle: 5}))

      # stuck uses the blocked/danger palette; idle the brand-orange palette
      assert html =~ "var(--st-blocked-soft)"
      assert html =~ "var(--st-blocked)"
      assert html =~ "var(--stride-orange-soft)"
      assert html =~ "var(--stride-orange-ink)"
    end

    test "working and waiting stay as plain cards (no soft pill background)" do
      html = render(stats(), 0, fleet_health(%{working: 1, waiting: 1}))

      # working uses the doing tone; waiting the muted ink — neither gets a soft bg
      assert html =~ "var(--st-doing)"
      assert html =~ "var(--ink-3)"
    end
  end

  describe "header/1 — between tasks (W3259)" do
    test "AgentsHeader renders of which N between tasks beside Working" do
      html =
        render(stats(), 0, fleet_health(%{working: 3}), %{between_tasks: 2})

      [_, overlay] = String.split(html, "data-agents-fleet-health-overlay", parts: 2)

      assert overlay =~ "of which"
      assert overlay =~ ~s(data-agents-fleet-health-stat="between_tasks")
      assert overlay =~ "Between tasks"
      assert health_value(html, "between_tasks") == "2"
      assert health_value(html, "working") == "3"
    end

    test "AgentsHeader hides the between-tasks note when N is 0" do
      html = render(stats(), 0, fleet_health(%{working: 3}), %{between_tasks: 0})

      refute html =~ ~s(data-agents-fleet-health-stat="between_tasks")
      refute html =~ "Between tasks"
      # Silent and Failed hook always show; Stuck only above 0.
      assert html =~ ~s(data-agents-fleet-health-stat="silent")
      assert html =~ ~s(data-agents-fleet-health-stat="failed_hook")
      refute html =~ ~s(data-agents-fleet-health-stat="stuck")
    end

    test "defaults to no between-tasks note when the attr is omitted" do
      assigns = %{stats: stats(), fleet_health: fleet_health()}

      html =
        rendered_to_string(~H"""
        <AgentsHeader.header stats={@stats} fleet_health={@fleet_health} event_count_24h={0} />
        """)

      refute html =~ ~s(data-agents-fleet-health-stat="between_tasks")
    end
  end

  describe "header/1 — silent, failed hook and legacy stuck (W3296)" do
    test "Silent and Failed hook show their tiles at zero, Stuck does not" do
      html = render(stats(), 0, fleet_health())

      assert health_value(html, "silent") == "0"
      assert health_value(html, "failed_hook") == "0"
      refute html =~ ~s(data-agents-fleet-health-stat="stuck")
    end

    test "Silent shows its count" do
      html = render(stats(), 0, fleet_health(%{working: 3, silent: 2}))

      assert health_value(html, "silent") == "2"
      assert health_value(html, "failed_hook") == "0"
    end

    test "Failed hook shows its count" do
      html = render(stats(), 0, fleet_health(%{working: 3, failed_hook: 4}))

      assert health_value(html, "failed_hook") == "4"
      assert health_value(html, "silent") == "0"
    end

    test "Stuck shows only above 0, with its count" do
      assert render(stats(), 0, fleet_health(%{stuck: 0})) =~ "Silent"
      refute render(stats(), 0, fleet_health(%{stuck: 0})) =~ ~s(fleet-health-stat="stuck")

      html = render(stats(), 0, fleet_health(%{stuck: 3}))
      assert health_value(html, "stuck") == "3"
    end

    test "the overlay orders Silent, Failed hook, Stuck, then Between tasks" do
      html =
        render(stats(), 0, fleet_health(%{working: 5, silent: 1, failed_hook: 1, stuck: 1}), %{
          between_tasks: 1
        })

      [_, overlay] = String.split(html, "data-agents-fleet-health-overlay", parts: 2)

      positions =
        for marker <- ~w(silent failed_hook stuck between_tasks) do
          {pos, _} = :binary.match(overlay, ~s(data-agents-fleet-health-stat="#{marker}"))
          pos
        end

      assert positions == Enum.sort(positions)
    end

    test "Silent is grey ink, Failed hook and Stuck use the blocked tokens" do
      html = render(stats(), 0, fleet_health(%{silent: 1, failed_hook: 1, stuck: 1}))

      assert tile(html, "silent") =~ "var(--ink-2)"
      refute tile(html, "silent") =~ "var(--st-blocked)"
      assert tile(html, "failed_hook") =~ "var(--st-blocked)"
      assert tile(html, "stuck") =~ "var(--st-blocked)"
    end

    test "the three overlay tiles stay out of the partition" do
      html = render(stats(), 0, fleet_health(%{silent: 1, failed_hook: 1, stuck: 1}))

      [partition, _] = String.split(html, "data-agents-fleet-health-overlay", parts: 2)

      for marker <- ~w(silent failed_hook stuck) do
        refute partition =~ ~s(fleet-health-stat="#{marker}")
      end
    end
  end

  # One tile's markup, from its marker to the next tile.
  defp tile(html, marker) do
    [_, rest] = String.split(html, ~s(data-agents-fleet-health-stat="#{marker}"), parts: 2)
    rest |> String.split("data-agents-fleet-health-stat=", parts: 2) |> hd()
  end

  # The value <dd> of one fleet-health stat, trimmed.
  defp health_value(html, marker) do
    [_, value] =
      Regex.run(
        ~r/data-agents-fleet-health-stat="#{marker}".*?<dd[^>]*>\s*([^<]*?)\s*<\/dd>/s,
        html
      )

    value
  end

  # The value <dd> of one header KV card, trimmed.
  defp kv_value(html, marker) do
    [_, value] =
      Regex.run(
        ~r/data-agents-header-kv="#{marker}".*?<dd[^>]*>\s*([^<]*?)\s*<\/dd>/s,
        html
      )

    value
  end
end
