defmodule KanbanWeb.AgentsLive.Components.Wall do
  @moduledoc """
  The wall, which `/agents` shows (Live Agent View design, section 23, Phase 12,
  item 34; section 8): a title row, the stat cards
  (`KanbanWeb.AgentsLive.Components.WallStats`), the status pills
  (`KanbanWeb.AgentsLive.Components.StatusPills`), then the tiles,
  `KanbanWeb.WallTile`, one per claimed task, one per session between tasks and one
  per goal whose after-goal step failed, in the groups and the order of
  `Kanban.Agents.Wall.tiles/5`: Needs you, then Working. Each group is a responsive
  grid under its heading, and one with no tile shows no heading. The idle agents are
  below them (`KanbanWeb.AgentsLive.Components.IdleStrip`), then the tasks finished today
  (`KanbanWeb.AgentsLive.Components.FinishedToday`) and the tasks waiting in Ready
  (`KanbanWeb.AgentsLive.Components.UpNext`), both whatever the status, and the
  Latest activity panel (`KanbanWeb.AgentsLive.Components.LatestActivity`) is at
  their right. A viewer with no board has no Up next card. While an agent is selected, its live panel
  (`KanbanWeb.LiveAgentPanel`, without the apps' view) takes the place of the latest
  activity.

  A task's tile, a card and an idle agent open that panel while the right column fits
  beside the tiles, and the agent's own page where it does not
  (`KanbanWeb.WallOpener`). A panel that is open when the wall becomes narrower
  stays, below the tiles. Opening one does not scroll the page: the panel beside the
  tiles stays in view and scrolls by itself (`.wall-panel-in-view` in app.css).

  The title row holds the heading and the live indicator at the left, and the
  board menu (`KanbanWeb.AgentsLive.Components.BoardMenu`) at the right. It wraps
  when it runs out of width.

  Each grid is a stream: a tile is rendered when it is inserted,
  and `KanbanWeb.AgentsLive.WallState` inserts only the tiles a broadcast
  changes, and every tile on the 15-second tick, so its times move on. Both grids are
  always in the page, so a tile can move to an empty one.

  The tiles and the panel are laid out by the room they have, not by the window's
  width, which the app's side menu takes a part of. The panel moves below the
  tiles when there is no room for both, and a grid has as many columns of at
  least 270 pixels as fit, so a phone shows one tile per row and the panel last.
  The idle strip, Finished today and Up next belong to the tiles' side of that row, so they
  stay between the tiles and the panel when the panel moves below.

  Only All and Idle show the strip. With Idle there is no tile to show, so the
  line that no agent matches is left out while the strip names one or folds the
  older ones into its last line.
  Pure, no DB access.
  """
  use KanbanWeb, :html

  alias KanbanWeb.AgentKey
  alias KanbanWeb.AgentsLive.Components.BoardMenu
  alias KanbanWeb.AgentsLive.Components.FinishedToday
  alias KanbanWeb.AgentsLive.Components.IdleStrip
  alias KanbanWeb.AgentsLive.Components.LatestActivity
  alias KanbanWeb.AgentsLive.Components.LiveIndicator
  alias KanbanWeb.AgentsLive.Components.StatusPills
  alias KanbanWeb.AgentsLive.Components.UpNext
  alias KanbanWeb.AgentsLive.Components.WallStats
  alias KanbanWeb.AgentsLive.Filters
  alias KanbanWeb.LiveAgentPanel
  alias KanbanWeb.LiveAgentPanel.Actions
  alias KanbanWeb.WallOpener
  alias KanbanWeb.WallTile

  attr :needs_you_tiles, :any, required: true, doc: "the `:needs_you_tiles` stream"
  attr :working_tiles, :any, required: true, doc: "the `:working_tiles` stream"
  attr :groups, :list, required: true, doc: "the groups that show a tile"
  attr :reviewable_task_ids, :any, required: true, doc: "the reviews the viewer may decide"
  attr :idle_agents, :list, required: true, doc: "the page's idle agents, in any status"
  attr :older_idle_agents, :list, default: [], doc: "the idle agents past the page's limit"
  attr :older_idle_open?, :boolean, default: false, doc: "whether their list is open"
  attr :finished_today, :list, default: [], doc: "`Kanban.Agents.finished_today/3`"
  attr :finished_today_open?, :boolean, default: false, doc: "whether all of them show"
  attr :up_next, :map, default: nil, doc: "`Kanban.Agents.UpNext.read/2`, nil until it is read"
  attr :boards, :list, required: true
  attr :board_id, :integer, default: nil
  attr :status, :atom, default: nil
  attr :connected_count, :integer, required: true
  attr :fleet_health, :map, required: true
  attr :needs_you_count, :integer, required: true, doc: "over all statuses"
  attr :between_tasks_count, :integer, required: true
  attr :stats, :map, required: true
  attr :latest_activity, :list, required: true, doc: "`Kanban.Agents.latest_activity/3`"
  attr :panel, :map, default: nil, doc: "the open panel, of `Kanban.Agents.LivePanel.build/3`"
  attr :tick, :any, default: nil, doc: "changes on every tick, so the panel's ages move on"
  attr :selected_agent, :any, default: nil, doc: "the `{name, owner_key}` of the open panel"
  attr :marked_tile, :string, default: nil, doc: "`WallState.marked_tile/1`"
  attr :owner_board_ids, :any, default: nil, doc: "the boards the viewer owns, as a MapSet"
  attr :writable_board_ids, :any, default: [], doc: "the boards the viewer may change"

  def wall(assigns) do
    assigns =
      assign(assigns,
        idle?: assigns.idle_agents != [] or assigns.older_idle_agents != [],
        empty?: assigns.groups == []
      )

    ~H"""
    <div data-agents-wall class="flex-1 min-h-0 flex flex-col">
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
        <LiveIndicator.live_indicator connected_count={@connected_count} />
        <div style="margin-left: auto; min-width: 0;">
          <BoardMenu.board_menu boards={@boards} board_id={@board_id} status={@status} />
        </div>
      </div>

      <div class="flex-1 min-h-0 overflow-y-auto" style="padding: 16px 24px;">
        <WallStats.wall_stats
          fleet_health={@fleet_health}
          needs_you_count={@needs_you_count}
          between_tasks_count={@between_tasks_count}
          stats={@stats}
        />
        <div style="margin: 16px 0;">
          <StatusPills.status_pills board_id={@board_id} status={@status} />
        </div>
        <%!-- The container whose width chooses the control of a tile (WallOpener):
              from 1040px, the 720 and 300 pixels and the gap of the row, there is
              room for the right column beside the tiles. --%>
        <div class="@container/wall">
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
                style={[
                  "display: flex; flex-direction: column;",
                  if(match?([_, _], @groups), do: " gap: 20px;", else: "")
                ]}
              >
                <.tile_group
                  id="wall-needs-you"
                  title={gettext("Needs you")}
                  shown?={:needs_you in @groups}
                  tiles={@needs_you_tiles}
                  marked_tile={@marked_tile}
                  reviewable_task_ids={@reviewable_task_ids}
                  writable_board_ids={@writable_board_ids}
                />
                <.tile_group
                  id="wall-working"
                  title={gettext("Working")}
                  shown?={:working in @groups}
                  tiles={@working_tiles}
                  marked_tile={@marked_tile}
                  reviewable_task_ids={@reviewable_task_ids}
                />
              </div>
              <%!-- The grid's own gap, or none below grids with no tile. --%>
              <div
                :if={@status in [nil, :idle] and @idle?}
                style={["margin-top:", if(@empty?, do: "0", else: "12px")]}
              >
                <IdleStrip.idle_strip
                  agents={@idle_agents}
                  older={@older_idle_agents}
                  open?={@older_idle_open?}
                  selected_agent={@selected_agent}
                />
              </div>
              <div style="margin-top: 12px;">
                <FinishedToday.finished_today rows={@finished_today} open?={@finished_today_open?} />
              </div>
              <div :if={@up_next && @boards != []} style="margin-top: 12px;">
                <UpNext.up_next up_next={@up_next} working={@fleet_health.working} boards={@boards} />
              </div>
            </div>
            <%!-- Takes the focus when the panel closes and what opened it is gone. --%>
            <div
              id="wall-side"
              tabindex="-1"
              class={["min-w-0 outline-none", side_width(), @panel && "wall-panel-in-view"]}
              style="flex: 1 1 300px;"
            >
              <.side_panel
                :if={@panel}
                panel={@panel}
                tick={@tick}
                owner_board_ids={@owner_board_ids}
              />
              <LatestActivity.latest_activity :if={!@panel} entries={@latest_activity} />
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :shown?, :boolean, required: true, doc: "whether the group has a tile"
  attr :tiles, :any, required: true, doc: "the group's stream"
  attr :marked_tile, :string, required: true
  attr :reviewable_task_ids, :any, required: true
  attr :writable_board_ids, :any, default: [], doc: "for the goals, which only Needs you has"

  defp tile_group(assigns) do
    ~H"""
    <section id={@id} aria-labelledby={@shown? && "#{@id}-title"} style="min-width: 0;">
      <h2
        :if={@shown?}
        id={"#{@id}-title"}
        data-wall-group-title
        style="margin: 0 0 10px; font-size: 14px; font-weight: 600; color: var(--ink);"
      >
        {@title}
      </h2>
      <div
        id={"#{@id}-tiles"}
        phx-update="stream"
        class="grid grid-cols-[repeat(auto-fill,minmax(min(100%,270px),1fr))] gap-3"
      >
        <WallTile.tile
          :for={{_dom_id, tile} <- @tiles}
          tile={tile}
          selected?={WallTile.dom_id(tile) == @marked_tile}
          reviewable?={tile.id in @reviewable_task_ids}
          finishable?={tile.kind == :goal and tile.board_id in @writable_board_ids}
        />
      </div>
    </section>
    """
  end

  # Wide enough for a panel, once the tiles still keep the width they wrap at. The
  # latest activity has the same width, so opening a panel moves no tile.
  defp side_width, do: "@min-[1160px]/wall:min-w-[420px] @min-[1400px]/wall:min-w-[520px]"

  attr :panel, :map, required: true
  attr :tick, :any, required: true
  attr :owner_board_ids, :any, required: true

  # The id names the agent, so opening another agent's panel puts a new element
  # here, which takes the focus, and a tick or a reload does not.
  defp side_panel(assigns) do
    assigns = assign(assigns, :identity, Filters.identity(assigns.panel.header))

    ~H"""
    <div
      id={WallOpener.panel_id(@identity)}
      data-wall-panel
      role="group"
      aria-label={gettext("Live panel of %{agent}", agent: @panel.header.name)}
      tabindex="-1"
      phx-mounted={WallOpener.focus_in_place()}
      class="outline-none"
      style="display: flex; flex-direction: column; gap: 10px; min-width: 0;"
    >
      <button
        type="button"
        id="wall-panel-close"
        data-wall-panel-close
        phx-click={close(@identity)}
        class={["cursor-pointer", Actions.focus_class()]}
        style={[Actions.button_style(), "align-self: flex-end; gap: 6px;"]}
      >
        <.icon name="hero-x-mark" class="w-4 h-4" />
        {gettext("Close")}
      </button>
      <LiveAgentPanel.live_agent_panel
        panel={@panel}
        tick={@tick}
        show_live_link
        show_apps={false}
        owner_board_ids={@owner_board_ids}
      />
    </div>
    """
  end

  # Focus goes back to the control that opened the panel. Where that one is gone,
  # or hidden since the wall became narrower, it goes to another control of the
  # same agent, and without one it stays on the column. None of them scrolls the
  # page, but the opener, which does only when it is out of sight.
  defp close(identity) do
    %JS{}
    |> WallOpener.focus_in_place("#wall-side")
    |> WallOpener.focus_in_place(~s([data-wall-opener="#{AgentKey.encode(identity)}"]))
    |> JS.pop_focus()
    |> JS.push("clear_agent_filter")
  end

  defp empty_text(nil), do: gettext("No task is claimed right now.")

  defp empty_text(status),
    do: gettext("No agent matches the status “%{status}”.", status: StatusPills.label(status))
end
