defmodule KanbanWeb.AgentsLive.Components.Wall do
  @moduledoc """
  The wall of `/agents?view=wall` (Live Agent View design, section 23, Phase 12,
  item 34; section 8): a title row, the stat cards
  (`KanbanWeb.AgentsLive.Components.WallStats`), the status pills
  (`KanbanWeb.AgentsLive.Components.StatusPills`), then a responsive grid of
  `KanbanWeb.WallTile`, one per claimed task and one per session between tasks,
  in the order of `Kanban.Agents.Wall.tiles/4`, with the idle agents below it
  (`KanbanWeb.AgentsLive.Components.IdleStrip`) and the Latest activity panel
  (`KanbanWeb.AgentsLive.Components.LatestActivity`) at its right. It has neither
  the roster's feed nor a live agent panel.

  The title row holds the heading and the live indicator at the left, and the
  board selector and the Roster | Wall toggle at the right, where the roster has
  them. It wraps when it runs out of width.

  The grid is the `:wall_tiles` stream: a tile is rendered when it is inserted,
  and `KanbanWeb.AgentsLive.WallState` inserts only the tiles a broadcast
  changes, and every tile on the 15-second tick, so its times move on.

  The grid and the panel are laid out by the room they have, not by the window's
  width, which the app's side menu takes a part of. The panel moves below the
  grid when there is no room for both, and the grid has as many columns of at
  least 270 pixels as fit, so a phone shows one tile per row and the panel last.
  The idle strip belongs to the grid's side of that row, so it stays between the
  grid and the panel when the panel moves below.

  Only All and Idle show the strip. With Idle there is no tile to show, so the
  line that no agent matches is left out while the strip names one or folds the
  older ones into its last line.
  Pure, no DB access.
  """
  use KanbanWeb, :html

  alias KanbanWeb.AgentsHeader
  alias KanbanWeb.AgentsLive.Components.IdleStrip
  alias KanbanWeb.AgentsLive.Components.LatestActivity
  alias KanbanWeb.AgentsLive.Components.LiveIndicator
  alias KanbanWeb.AgentsLive.Components.StatusFilter
  alias KanbanWeb.AgentsLive.Components.StatusPills
  alias KanbanWeb.AgentsLive.Components.WallStats
  alias KanbanWeb.WallTile

  attr :tiles, :any, required: true, doc: "the `:wall_tiles` stream"
  attr :empty?, :boolean, required: true, doc: "whether the wall holds no tile"
  attr :idle_agents, :list, required: true, doc: "the page's idle agents, in any status"
  attr :older_idle_agents, :list, default: [], doc: "the idle agents past the page's limit"
  attr :older_idle_open?, :boolean, default: false, doc: "whether their list is open"
  attr :boards, :list, required: true
  attr :board_id, :integer, default: nil
  attr :status, :atom, default: nil
  attr :connected_count, :integer, required: true
  attr :fleet_health, :map, required: true
  attr :between_tasks_count, :integer, required: true
  attr :stats, :map, required: true
  attr :latest_activity, :list, required: true, doc: "`Kanban.Agents.latest_activity/3`"

  def wall(assigns) do
    assigns =
      assign(assigns, :idle?, assigns.idle_agents != [] or assigns.older_idle_agents != [])

    ~H"""
    <div data-agents-wall class="flex-1 min-h-0 flex flex-col">
      <%!-- The same band class, side padding and type as the roster's header, so
            the controls keep their place when the view changes. --%>
      <div
        data-agents-wall-toolbar
        class="stride-screen agents-header-band"
        style={[
          "display: flex; align-items: center; flex-wrap: wrap; gap: 8px 14px;",
          "padding-left: 24px; padding-right: 24px;",
          "border-bottom: 1px solid var(--line); background: var(--surface);"
        ]}
      >
        <h1 style={[
          "margin: 0; font-size: 18px; font-weight: 600;",
          "letter-spacing: -0.01em; color: var(--ink);"
        ]}>
          {gettext("Agents")}
        </h1>
        <LiveIndicator.live_indicator connected_count={@connected_count} variant={:inline} />
        <div style="margin-left: auto; min-width: 0;">
          <AgentsHeader.scope_filters
            boards={@boards}
            board_id={@board_id}
            status={@status}
            view={:wall}
          />
        </div>
      </div>

      <div class="flex-1 min-h-0 overflow-y-auto" style="padding: 16px 24px;">
        <WallStats.wall_stats
          fleet_health={@fleet_health}
          between_tasks_count={@between_tasks_count}
          stats={@stats}
        />
        <div style="margin: 16px 0;">
          <StatusPills.status_pills board_id={@board_id} status={@status} />
        </div>
        <div
          data-wall-main
          style="display: flex; flex-wrap: wrap; align-items: flex-start; gap: 20px;"
        >
          <div data-wall-cards style="flex: 999 1 720px; min-width: 0;">
            <p
              :if={@empty? and not (@status == :idle and @idle?)}
              id="wall-empty"
              data-wall-empty
              style={[
                "margin: 0; padding: 16px; text-align: center;",
                "font-size: 12px; font-style: italic; color: var(--ink-3);"
              ]}
            >
              {empty_text(@status)}
            </p>
            <div
              id="wall-grid"
              phx-update="stream"
              aria-label={gettext("Live wall")}
              class="grid grid-cols-[repeat(auto-fill,minmax(min(100%,270px),1fr))] gap-3"
            >
              <WallTile.tile :for={{_dom_id, tile} <- @tiles} tile={tile} />
            </div>
            <%!-- The grid's own gap, or none below a grid with no tile. --%>
            <div
              :if={@status in [nil, :idle] and @idle?}
              style={["margin-top:", if(@empty?, do: "0", else: "12px")]}
            >
              <IdleStrip.idle_strip
                agents={@idle_agents}
                older={@older_idle_agents}
                open?={@older_idle_open?}
              />
            </div>
          </div>
          <div style="flex: 1 1 300px; min-width: 0;">
            <LatestActivity.latest_activity entries={@latest_activity} />
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp empty_text(nil), do: gettext("No task is claimed right now.")

  defp empty_text(status),
    do: gettext("No agent matches the status “%{status}”.", status: StatusFilter.label(status))
end
