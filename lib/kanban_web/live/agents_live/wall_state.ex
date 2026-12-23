defmodule KanbanWeb.AgentsLive.WallState do
  @moduledoc """
  The wall mode of `KanbanWeb.AgentsLive` (`/agents?view=wall`), kept out of the
  LiveView to stay under the module-size guideline.

  `load/2` reads the wall from the one task fetch of a load: the agents and the
  sets they came from, the counts of the stat cards, and the tiles of
  `Kanban.Agents.wall_tiles/3`, in a `:wall_tiles` stream. The counts are the
  roster's own (`KanbanWeb.AgentsLive.DataLoader.count_assigns/2`), over every
  agent of the page. It derives no event feed or goal target and builds no panel,
  since the wall shows none of them.

  `apply_payload/2` and `refresh/1` move the wall on with no query: one
  `{:agent_activity, _}` broadcast, or the passing of time on the 15-second tick.
  Both work the counts out again, compare the tiles with the ones shown and send
  only the tiles that changed; a tile whose sort position changed is deleted and
  inserted again at its new place. The tick sends the unchanged tiles again too,
  each where it is: a tile renders its ages from the clock, so one that is not
  sent keeps the times it showed. A broadcast moves only the agent that reported,
  as on the roster, and the tick moves every agent. The status filter applies to the tiles and never
  to the counts: a tile is shown while its agent is in the chosen status.
  """

  import Phoenix.Component, only: [assign: 2, assign: 3]

  import Phoenix.LiveView,
    only: [stream: 4, stream_configure: 3, stream_delete: 3, stream_insert: 3, stream_insert: 4]

  alias Kanban.Agents
  alias Kanban.Agents.LiveRoster
  alias KanbanWeb.AgentsLive.DataLoader
  alias KanbanWeb.AgentsLive.Filters

  @doc "Declares the wall's stream: a tile's DOM id is the one `KanbanWeb.WallTile` renders."
  def configure(socket), do: stream_configure(socket, :wall_tiles, dom_id: &tile_dom_id/1)

  @doc """
  The socket with the wall of `task_sets`: the agents, the sets, the counts and
  the tiles. The wall has no selected agent, panel or apps' view.
  """
  def load(%{assigns: %{timezone: timezone}} = socket, task_sets) do
    socket
    |> assign(task_sets: task_sets, selected_agent: nil, agent_panel: nil, apps_view: nil)
    |> assign_agents(Filters.recompute_signals(task_sets, timezone))
    |> stream_tiles()
  end

  @doc "Renders the wall again: the tiles of the page's agents in the chosen status."
  def stream_tiles(socket) do
    tiles = tiles(socket.assigns)
    socket |> assign(:wall_tiles, tiles) |> stream(:wall_tiles, tiles, reset: true)
  end

  @doc "The socket with one broadcast applied, unchanged when it names no task the wall holds."
  def apply_payload(%{assigns: %{task_sets: sets} = assigns} = socket, payload) do
    case LiveRoster.apply_event(sets, payload) do
      ^sets ->
        socket

      updated ->
        reporting = {payload.name, payload.owner_key}
        agents = Filters.recompute_agent(assigns.agents, updated, reporting, assigns.timezone)

        socket
        |> assign(:task_sets, updated)
        |> assign_agents(agents)
        |> show(tiles(%{assigns | agents: agents, task_sets: updated}))
    end
  end

  @doc "The socket with the signals and the times worked out again from the sets it holds."
  def refresh(%{assigns: %{task_sets: sets, timezone: timezone} = assigns} = socket) do
    agents = Filters.recompute_signals(sets, timezone)
    new = tiles(%{assigns | agents: agents})
    unchanged = Enum.filter(new, &(&1 in assigns.wall_tiles))

    socket |> assign_agents(agents) |> show(new, unchanged)
  end

  # The agents and the counts of them, from the sets already on the socket.
  defp assign_agents(socket, agents) do
    socket
    |> assign(:agents, agents)
    |> assign(DataLoader.count_assigns(agents, socket.assigns))
  end

  defp tiles(%{agents: agents, status: status, task_sets: sets}),
    do:
      agents
      |> Filters.filter_agents(status)
      |> Agents.wall_tiles(DateTime.utc_now(), sets.claims)

  # Shows `new` in place of the tiles shown now, sending only what differs and the
  # `unchanged` tiles whose times have to move on.
  defp show(%{assigns: %{wall_tiles: old}} = socket, new, unchanged \\ []) do
    socket = assign(socket, :wall_tiles, new)

    case diff(old, new) do
      :reset -> stream(socket, :wall_tiles, new, reset: true)
      ops -> Enum.reduce(ops ++ Enum.map(unchanged, &{:insert, &1}), socket, &send_op/2)
    end
  end

  defp send_op({:insert, tile}, socket), do: stream_insert(socket, :wall_tiles, tile)
  defp send_op({:insert, tile, at}, socket), do: stream_insert(socket, :wall_tiles, tile, at: at)
  defp send_op({:delete, tile}, socket), do: stream_delete(socket, :wall_tiles, tile)

  @typedoc "What to send of a tile: insert it (where it is, or at a place) or delete it."
  @type op :: {:insert, map()} | {:insert, map(), non_neg_integer()} | {:delete, map()}

  @doc """
  What to send to show the tiles `new` where `old` are shown, or `:reset` to send
  them all again.

  Tiles in the same places send only the ones that changed, each where it is. When
  the places differ, the ones that changed or went are deleted and the ones that
  changed inserted at their new place; if the tiles that did not change are not in
  the same order either, the whole wall is sent again.
  """
  @spec diff([map()], [map()]) :: [op()] | :reset
  def diff(old, old), do: []

  def diff(old, new) do
    changed = Enum.reject(new, &(&1 in old))

    cond do
      ids(old) == ids(new) ->
        Enum.map(changed, &{:insert, &1})

      same_order?(old, new, changed) ->
        Enum.map(old -- new, &{:delete, &1}) ++ placed(new, changed)

      true ->
        :reset
    end
  end

  # Whether the tiles that stay and did not change keep their order.
  defp same_order?(old, new, changed) do
    unchanged = ids(new) -- ids(changed)
    old |> ids() |> Enum.filter(&(&1 in unchanged)) == unchanged
  end

  defp placed(new, changed) do
    for {tile, at} <- Enum.with_index(new), tile in changed, do: {:insert, tile, at}
  end

  defp ids(tiles), do: Enum.map(tiles, & &1.id)

  defp tile_dom_id(tile), do: "wall-tile-#{tile.id}"
end
