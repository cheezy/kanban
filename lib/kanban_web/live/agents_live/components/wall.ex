defmodule KanbanWeb.AgentsLive.Components.Wall do
  @moduledoc """
  The wall of `/agents?view=wall` (Live Agent View design, section 23, Phase 12,
  item 34; section 8): a title row, the stat cards
  (`KanbanWeb.AgentsLive.Components.WallStats`), the status pills
  (`KanbanWeb.AgentsLive.Components.StatusPills`) and a responsive grid of
  `KanbanWeb.WallTile`, one per claimed task, in the order of
  `Kanban.Agents.Wall.tiles/3`. It shows no feed and no panel.

  The title row holds the heading and the live indicator at the left, and the
  board selector and the Roster | Wall toggle at the right, where the roster has
  them. It wraps when it runs out of width.

  The grid is the `:wall_tiles` stream: a tile is rendered when it is inserted,
  and `KanbanWeb.AgentsLive.WallState` inserts only the tiles a broadcast
  changes, and every tile on the 15-second tick, so its times move on. The grid is
  one column below the `sm` breakpoint, so a phone shows one tile per row. Pure,
  no DB access.
  """
  use KanbanWeb, :html

  alias KanbanWeb.AgentsHeader
  alias KanbanWeb.AgentsLive.Components.LiveIndicator
  alias KanbanWeb.AgentsLive.Components.StatusFilter
  alias KanbanWeb.AgentsLive.Components.StatusPills
  alias KanbanWeb.AgentsLive.Components.WallStats
  alias KanbanWeb.WallTile

  attr :tiles, :any, required: true, doc: "the `:wall_tiles` stream"
  attr :empty?, :boolean, required: true, doc: "whether the wall holds no tile"
  attr :boards, :list, required: true
  attr :board_id, :integer, default: nil
  attr :status, :atom, default: nil
  attr :connected_count, :integer, required: true
  attr :fleet_health, :map, required: true
  attr :between_tasks_count, :integer, required: true
  attr :stats, :map, required: true

  def wall(assigns) do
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
        <p
          :if={@empty?}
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
          class="grid grid-cols-1 sm:grid-cols-2 xl:grid-cols-3 gap-3"
        >
          <WallTile.tile :for={{_dom_id, tile} <- @tiles} tile={tile} />
        </div>
      </div>
    </div>
    """
  end

  defp empty_text(nil), do: gettext("No task is claimed right now.")

  defp empty_text(status),
    do: gettext("No agent matches the status “%{status}”.", status: StatusFilter.label(status))
end
