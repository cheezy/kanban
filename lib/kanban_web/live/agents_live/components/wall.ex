defmodule KanbanWeb.AgentsLive.Components.Wall do
  @moduledoc """
  The wall of `/agents?view=wall` (Live Agent View design, section 23, Phase 12,
  item 34; section 8): a slim toolbar (the board and status selectors and the
  Roster | Wall toggle) over a responsive grid of `KanbanWeb.WallTile`, one per
  claimed task, in the order of `Kanban.Agents.Wall.tiles/3`. It shows no header
  cards, no feed and no panel.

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
  alias KanbanWeb.WallTile

  attr :tiles, :any, required: true, doc: "the `:wall_tiles` stream"
  attr :empty?, :boolean, required: true, doc: "whether the wall holds no tile"
  attr :boards, :list, required: true
  attr :board_id, :integer, default: nil
  attr :status, :atom, default: nil
  attr :connected_count, :integer, required: true

  def wall(assigns) do
    ~H"""
    <div data-agents-wall class="flex-1 min-h-0 flex flex-col">
      <div
        data-agents-wall-toolbar
        style={[
          "display: flex; align-items: center; justify-content: space-between;",
          "flex-wrap: wrap; gap: 8px 24px; padding: 8px 24px;",
          "border-bottom: 1px solid var(--line); background: var(--surface);"
        ]}
      >
        <AgentsHeader.scope_filters
          boards={@boards}
          board_id={@board_id}
          status={@status}
          view={:wall}
        />
      </div>

      <LiveIndicator.live_indicator connected_count={@connected_count} />

      <div class="flex-1 min-h-0 overflow-y-auto" style="padding: 16px 24px;">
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
