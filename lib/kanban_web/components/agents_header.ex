defmodule KanbanWeb.AgentsHeader do
  @moduledoc """
  Header band that sits above the two-column body of the Agents view.

  Renders an H1 title, a subtitle with a pluralized 24-hour event count,
  the board and status selectors, and four right-aligned KV cards (Created today, Claimed
  today, Completed today, Approved today). Stat tones reuse the task-status
  palette: a neutral ink for created, doing for claims, review for
  completed-today, and done for approved.

  This component is purely presentational. The caller assembles `:stats`
  (the map shape returned by `Kanban.Agents.header_stats/1`),
  `:fleet_health` (the map shape returned by `Kanban.Agents.fleet_health/1`),
  and `:event_count_24h` and passes them in via attrs.

  Below the title and daily stat cards, a fleet-health rollup shows the
  working / waiting / idle agent counts, and an "of which" overlay of the
  working agents that need a look: Silent (grey ink), Failed hook and Stuck
  (blocked/danger palette), and Between tasks, in that order. Silent and
  Failed hook always show, even at 0; Stuck, the legacy count of an agent
  stuck on an older plugin with no signal, shows only above 0, as Between
  tasks does. Idle is rendered as an emphasized soft-background pill in the
  brand-orange attention palette so ops can spot spare capacity at a glance;
  working and waiting stay as plain stat cards.
  """
  use KanbanWeb, :html

  alias KanbanWeb.AgentsLive.Components.StatusFilter
  alias KanbanWeb.AgentsLive.Components.ViewToggle
  alias KanbanWeb.SignalLight

  @doc """
  Renders the header band.

  ## Attrs

    * `stats` — map with `:created_today`, `:claimed_today`,
      `:completed_today`, and `:approved_today` keys. Required.
    * `fleet_health` — map with `:working`, `:waiting`, `:stuck`, `:idle`,
      `:silent` and `:failed_hook` counts (the shape returned by
      `Kanban.Agents.fleet_health/1`). Required.
    * `event_count_24h` — non-negative integer used in the pluralized
      subtitle copy. Required.
    * `between_tasks` — the number of live sessions between tasks, the part
      of Working that holds no claim (`Kanban.Agents.Metrics.between_tasks_count_from/1`).
      Shown as "of which N between tasks" after the other overlay counts when
      above 0, and not at all when 0. Defaults to 0.
  """
  attr :stats, :map, required: true
  attr :fleet_health, :map, required: true
  attr :event_count_24h, :integer, required: true
  attr :between_tasks, :integer, default: 0
  # The board filter sits in the header (W1383) so /agents and /metrics share
  # the same top-right placement. Defaulted so component tests that only exercise
  # the stat cards can omit them.
  attr :boards, :list, default: []
  attr :board_id, :integer, default: nil
  attr :status, :atom, default: nil
  attr :view, :atom, default: :roster

  def header(assigns) do
    ~H"""
    <header
      data-agents-header
      class="stride-screen agents-header-band"
      style={[
        "display: flex; flex-direction: column; gap: 14px;",
        "padding-left: 24px; padding-right: 24px;",
        "border-bottom: 1px solid var(--line);",
        "background: var(--surface);"
      ]}
    >
      <div style={[
        "display: flex; align-items: flex-end; justify-content: space-between;",
        "gap: 24px; flex-wrap: wrap;"
      ]}>
        <div style="display: flex; flex-direction: column; gap: 4px; min-width: 0;">
          <h1 style={[
            "margin: 0;",
            "font-size: 18px; font-weight: 600;",
            "letter-spacing: -0.01em;",
            "color: var(--ink);"
          ]}>
            {gettext("Agent activity")}
          </h1>
          <p style={[
            "margin: 0;",
            "font-size: 12px;",
            "color: var(--ink-3);",
            "font-variant-numeric: tabular-nums;"
          ]}>
            {subtitle(@event_count_24h)}
          </p>
        </div>

        <div style={[
          "display: flex; flex-direction: column; align-items: flex-end;",
          "gap: 12px; min-width: 0;"
        ]}>
          <.scope_filters boards={@boards} board_id={@board_id} status={@status} view={@view} />

          <dl
            data-agents-header-stats
            style={[
              "display: flex; align-items: stretch; flex-wrap: wrap; gap: 12px 18px;",
              "margin: 0; padding: 0;"
            ]}
          >
            <.kv
              marker="created-today"
              label={gettext("Created today")}
              value={@stats.created_today}
              tone="var(--ink)"
            />
            <.kv
              marker="claimed-today"
              label={gettext("Claimed today")}
              value={@stats.claimed_today}
              tone="var(--st-doing)"
            />
            <.kv
              marker="completed-today"
              label={gettext("Completed today")}
              value={@stats.completed_today}
              tone="var(--st-review)"
            />
            <.kv
              marker="approved-today"
              label={gettext("Approved today")}
              value={@stats.approved_today}
              tone="var(--st-done)"
            />
          </dl>
        </div>
      </div>

      <%!-- The partition and the overlay are separate <dl>s: a <dl> may
            hold only dt/dd groups, not the divider or the "of which" label. --%>
      <div
        data-agents-fleet-health
        style={[
          "display: flex; align-items: center; flex-wrap: wrap; gap: 10px;",
          "margin: 0; padding: 0;"
        ]}
      >
        <%!-- Working / Waiting / Idle partition the live agent set and sum to it. --%>
        <dl
          data-agents-fleet-health-partition
          style="display: flex; align-items: stretch; flex-wrap: wrap; gap: 10px; margin: 0;"
        >
          <.health_stat
            marker="working"
            label={gettext("Working")}
            value={@fleet_health.working}
            tone="var(--st-doing)"
          />
          <.health_stat
            marker="waiting"
            label={gettext("Waiting")}
            value={@fleet_health.waiting}
            tone="var(--ink-3)"
          />
          <.health_stat
            marker="idle"
            label={gettext("Idle")}
            value={@fleet_health.idle}
            tone="var(--stride-orange-ink)"
            soft="var(--stride-orange-soft)"
          />
        </dl>

        <span
          data-agents-fleet-health-divider
          aria-hidden="true"
          style={[
            "align-self: center;",
            "width: 1px; height: 28px;",
            "background: var(--line);"
          ]}
        />

        <%!-- Silent, Failed hook and Stuck are a cross-cutting overlay, not part
             of the partition above: such an agent is already counted in working
             or waiting. Stuck (no signal, an older plugin) and Between tasks are
             shown only when above 0; Silent and Failed hook always. --%>
        <div
          data-agents-fleet-health-overlay
          style="display: flex; align-items: center; gap: 8px;"
        >
          <span style={[
            "font-size: 10px; font-weight: 600;",
            "text-transform: uppercase; letter-spacing: 0.08em;",
            "color: var(--ink-3);"
          ]}>
            {gettext("of which")}
          </span>
          <dl style="display: flex; align-items: stretch; flex-wrap: wrap; gap: 8px; margin: 0;">
            <.health_stat
              marker="silent"
              label={SignalLight.state_label(:silent)}
              value={@fleet_health.silent}
              tone="var(--ink-2)"
              soft="var(--surface-2)"
            />
            <.health_stat
              marker="failed_hook"
              label={gettext("Failed hook")}
              value={@fleet_health.failed_hook}
              tone="var(--st-blocked)"
              soft="var(--st-blocked-soft)"
            />
            <.health_stat
              :if={@fleet_health.stuck > 0}
              marker="stuck"
              label={gettext("Stuck")}
              value={@fleet_health.stuck}
              tone="var(--st-blocked)"
              soft="var(--st-blocked-soft)"
            />
            <.health_stat
              :if={@between_tasks > 0}
              marker="between_tasks"
              label={gettext("Between tasks")}
              value={@between_tasks}
              tone="var(--st-doing)"
              soft="var(--st-doing-soft)"
            />
          </dl>
        </div>
      </div>
    </header>
    """
  end

  attr :boards, :list, required: true
  attr :board_id, :integer, default: nil
  attr :status, :atom, default: nil
  attr :view, :atom, default: :roster, values: [:roster, :wall]

  # The relocated Board scope filter (W1383), sized and styled to match the
  # /metrics workspace header selectors (compact, theme-aware, custom arrow,
  # aria-labelled) so both workspace dashboards present these controls
  # consistently, with the Roster | Wall toggle beside them. Shared with the
  # wall's toolbar (KanbanWeb.AgentsLive.Components.Wall). Keeps the form id,
  # phx-change event, and field name that
  # KanbanWeb.AgentsLive.handle_event("filter_change", ...) depends on; its
  # hidden `view` field keeps a change of board or status in the view. The wall
  # chooses a status with its pills (KanbanWeb.AgentsLive.Components.StatusPills),
  # so there a hidden `status` field takes the menu's place and keeps the status
  # when the board changes.
  @doc false
  def scope_filters(assigns) do
    ~H"""
    <div style="display: flex; flex-wrap: wrap; align-items: center; gap: 8px; max-width: 100%;">
      <form
        id="agents-filter-form"
        phx-change="filter_change"
        style={[
          "display: flex; flex-wrap: wrap; align-items: center; gap: 8px;",
          "margin: 0; max-width: 100%;"
        ]}
      >
        <input type="hidden" name="view" value={@view} />
        <select
          id="agents-filter-board"
          name="board_id"
          aria-label={gettext("Board")}
          style={filter_select_style()}
        >
          <option value="" selected={is_nil(@board_id)}>{gettext("All boards")}</option>
          <option :for={board <- @boards} value={board.id} selected={@board_id == board.id}>
            {board.name}
          </option>
        </select>
        <StatusFilter.status_filter
          :if={@view == :roster}
          status={@status}
          style={filter_select_style()}
        />
        <input :if={@view == :wall} type="hidden" name="status" value={@status || ""} />
      </form>
      <ViewToggle.view_toggle view={@view} board_id={@board_id} status={@status} />
    </div>
    """
  end

  # Compact select styling mirroring the /metrics workspace `window_selector`
  # (lib/kanban_web/live/metrics_live/workspace.ex) so the Agents and Metrics
  # scope filters look identical. Theme-aware tokens only — no hardcoded colors.
  # A select is as wide as its longest option, so the max-width here, on the form
  # and on the block around it keeps a long board name inside a phone's width.
  defp filter_select_style do
    [
      "appearance: none; -webkit-appearance: none; max-width: 100%;",
      "padding: 4px 26px 4px 10px; border-radius: 5px;",
      "font: inherit; font-size: 12px; font-weight: 500;",
      "color: var(--ink-2);",
      "background: var(--surface); border: 1px solid var(--line-input);",
      "background-image: linear-gradient(45deg, transparent 50%, var(--ink-3) 50%), linear-gradient(135deg, var(--ink-3) 50%, transparent 50%);",
      "background-position: calc(100% - 14px) center, calc(100% - 9px) center;",
      "background-size: 5px 5px, 5px 5px; background-repeat: no-repeat;",
      "cursor: pointer;"
    ]
  end

  attr :marker, :string, required: true
  attr :label, :string, required: true
  attr :value, :any, required: true
  attr :tone, :string, required: true

  defp kv(assigns) do
    ~H"""
    <div
      data-agents-header-kv={@marker}
      style="display: flex; flex-direction: column; gap: 2px; min-width: 88px;"
    >
      <dt style={[
        "margin: 0;",
        "font-size: 10px; font-weight: 600;",
        "text-transform: uppercase; letter-spacing: 0.08em;",
        "color: var(--ink-3);"
      ]}>
        {@label}
      </dt>
      <dd style={[
        "margin: 0;",
        "font-size: 24px; font-weight: 600;",
        "color: #{@tone};",
        "font-variant-numeric: tabular-nums;"
      ]}>
        {@value}
      </dd>
    </div>
    """
  end

  attr :marker, :string, required: true
  attr :label, :string, required: true
  attr :value, :any, required: true
  attr :tone, :string, required: true
  attr :soft, :string, default: nil

  # One fleet-health count. When `soft` is given the card renders as an
  # emphasized pill (soft background + matching ink) to draw attention to the
  # silent, failed hook, stuck and idle counts; otherwise it is a plain stat card like `kv/1`.
  defp health_stat(assigns) do
    ~H"""
    <div
      data-agents-fleet-health-stat={@marker}
      style={[
        "display: flex; flex-direction: column; gap: 2px; min-width: 76px;",
        if(@soft,
          do: "padding: 6px 10px; border-radius: 8px; background: #{@soft};",
          else: ""
        )
      ]}
    >
      <dt style={[
        "margin: 0;",
        "font-size: 10px; font-weight: 600;",
        "text-transform: uppercase; letter-spacing: 0.08em;",
        "color: #{if @soft, do: @tone, else: "var(--ink-3)"};"
      ]}>
        {@label}
      </dt>
      <dd style={[
        "margin: 0;",
        "font-size: 18px; font-weight: 600;",
        "color: #{@tone};",
        "font-variant-numeric: tabular-nums;"
      ]}>
        {@value}
      </dd>
    </div>
    """
  end

  defp subtitle(count) when is_integer(count) and count >= 0 do
    ngettext(
      "last 24h · %{count} event",
      "last 24h · %{count} events",
      count,
      count: count
    )
  end
end
