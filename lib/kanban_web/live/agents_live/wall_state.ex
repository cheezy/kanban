defmodule KanbanWeb.AgentsLive.WallState do
  @moduledoc """
  The wall mode of `KanbanWeb.AgentsLive` (`/agents?view=wall`), kept out of the
  LiveView to stay under the module-size guideline.

  `load/2` reads the wall from the one task fetch of a load: the agents and the
  sets they came from, the counts of the stat cards, and the tiles of
  `Kanban.Agents.wall_tiles/4`, in a `:wall_tiles` stream. The counts are the
  roster's own (`KanbanWeb.AgentsLive.DataLoader.count_assigns/2`), over every
  agent of the page. It also reads the entries of the Latest activity panel
  (`Kanban.Agents.latest_activity/3`) and the goal and delivery target of every
  tile's task (`Kanban.Targets.goal_targets/2`): one query each, the only ones a
  load of the wall adds to that fetch while no agent's panel is open, and no target
  lookup when no task has a goal. It derives none of the roster's feed, which the
  wall does not show.

  `apply_payload/2` and `refresh/1` move the wall on with no query: one
  `{:agent_activity, _}` broadcast, or the passing of time on the 15-second tick.
  Both work the counts out again, compare the tiles with the ones shown and send
  only the tiles that changed; a tile whose sort position changed is deleted and
  inserted again at its new place. The tick sends the unchanged tiles again too,
  each where it is: a tile renders its ages from the clock, so one that is not
  sent keeps the times it showed. A broadcast moves only the agent that reported,
  as on the roster, and the tick moves every agent and drops a session between
  tasks that has gone Silent. The status filter applies to the tiles and never
  to the counts or the latest activity: a tile is shown while its agent is in the
  chosen status, and Between tasks shows only the sessions between tasks.

  The tiles keep the goals and targets of the last load, so a renamed or archived
  target shows as it was until the next one, as on the roster.

  The idle agents of the strip below the tiles (`idle_agents/1`) are chosen with the
  counts and by the same rule, so the strip holds as many as the fleet card says.
  They too are the page's, whatever the status. An idle agent too old for the page
  (`KanbanWeb.AgentsLive.Filters.fold_idle/2`) is in neither: it is kept apart, for
  the line that ends the strip, and `toggle_older_idle/1` opens and closes the list
  behind that line. Whether it is open is the page's, so it stays so through a
  load, a broadcast and a tick.

  A broadcast's event also joins the latest activity when its board is shown,
  whether or not the wall holds its task. Otherwise only a load changes the
  entries, so a claim, a move to Review and a completion appear with the reload
  they cause.
  """

  import Phoenix.Component, only: [assign: 2, assign: 3, update: 3]

  import Phoenix.LiveView,
    only: [stream: 4, stream_configure: 3, stream_delete: 3, stream_insert: 3, stream_insert: 4]

  alias Kanban.Agents
  alias Kanban.Agents.LiveRoster
  alias Kanban.Agents.Metrics
  alias Kanban.Targets
  alias KanbanWeb.AgentsLive.DataLoader
  alias KanbanWeb.AgentsLive.Filters
  alias KanbanWeb.AgentsLive.PanelSelection
  alias KanbanWeb.WallTile

  @doc """
  Declares the wall's stream, where a tile's DOM id is the one `KanbanWeb.WallTile`
  renders, and holds no activity and no idle agent until the first load. The list
  of older idle agents starts closed.
  """
  def configure(socket) do
    socket
    |> assign(latest_activity: [], idle_agents: [])
    |> assign(older_idle_agents: [], older_idle_open?: false)
    |> stream_configure(:wall_tiles, dom_id: &WallTile.dom_id/1)
  end

  @doc """
  The socket with the wall of `task_sets`: the agents, the sets, the counts, the
  idle agents, the latest activity, the goals' targets, the open panel
  (`KanbanWeb.AgentsLive.PanelSelection.load/2`) and the tiles. The wall has no
  apps' view.
  """
  def load(%{assigns: %{timezone: timezone} = assigns} = socket, task_sets) do
    %{current_scope: scope, board_id: board_id} = assigns
    entries = Agents.latest_activity(scope, task_sets.roster_tasks, board_id: board_id)
    agents = Filters.recompute_signals(task_sets, timezone)

    socket
    |> assign(task_sets: task_sets, apps_view: nil)
    |> assign(latest_activity: entries, goal_targets: goal_targets(scope, agents))
    |> assign_agents(agents)
    |> PanelSelection.load(task_sets)
    |> stream_tiles()
  end

  # The target of every task the page's agents hold, whatever the status, so a
  # change of status needs no lookup.
  defp goal_targets(scope, agents) do
    goal_ids =
      for agent <- agents,
          %{parent_id: goal_id} when not is_nil(goal_id) <- agent.current_tasks,
          uniq: true,
          do: goal_id

    Targets.goal_targets(scope, goal_ids)
  end

  @doc "Renders the wall again: the tiles of the page's agents in the chosen status."
  def stream_tiles(socket) do
    tiles = tiles(socket.assigns)
    socket |> assign(:wall_tiles, tiles) |> stream(:wall_tiles, tiles, reset: true)
  end

  @doc """
  Sends the tiles of the agents in `identities` again, each where it is. A tile is
  rendered only when it is sent, so one whose selection changed needs this.
  """
  def refresh_tiles(%{assigns: %{wall_tiles: tiles}} = socket, identities) do
    tiles
    |> Enum.filter(&(Filters.identity(&1) in identities))
    |> Enum.reduce(socket, &stream_insert(&2, :wall_tiles, &1))
  end

  @doc """
  The socket with one broadcast applied: its event joins the latest activity, and
  the tiles and the counts move when the wall holds its task. The caller has
  checked that the viewer can see its board
  (`KanbanWeb.AgentsLive.Activity.apply_payload/2`).
  """
  def apply_payload(socket, payload),
    do: socket |> add_activity(payload) |> move_tiles(payload)

  # The page hears of every board the viewer can see, also while it shows one.
  defp add_activity(%{assigns: %{board_id: shown} = assigns} = socket, %{board_id: id} = payload)
       when shown in [nil, id] do
    %{latest_activity: entries, task_sets: %{roster_tasks: tasks}} = assigns
    assign(socket, :latest_activity, Agents.add_latest_activity(entries, payload, tasks))
  end

  defp add_activity(socket, _payload), do: socket

  defp move_tiles(%{assigns: %{task_sets: sets} = assigns} = socket, payload) do
    case LiveRoster.apply_event(sets, payload) do
      ^sets ->
        socket

      updated ->
        reporting = {payload.name, payload.owner_key}
        held = assigns.agents ++ assigns.older_idle_agents
        agents = Filters.recompute_agent(held, updated, reporting, assigns.timezone)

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

  @doc "The socket with the list of older idle agents opened, or closed when it is open."
  def toggle_older_idle(socket), do: update(socket, :older_idle_open?, &(not &1))

  # The agents, the idle ones, the older idle ones apart and the counts, from the
  # sets already on the socket.
  defp assign_agents(socket, agents) do
    {shown, older} = Filters.fold_idle(agents, DateTime.utc_now())

    socket
    |> assign(agents: shown, idle_agents: idle_agents(shown), older_idle_agents: older)
    |> assign(DataLoader.count_assigns(shown, socket.assigns))
  end

  @doc """
  The `agents` of the idle strip, in their order: the ones the fleet card counts as
  Idle (`Kanban.Agents.Metrics.fleet_health_from/1`), so no dormant agent. Give it
  the agents the page shows, without the older idle ones.
  """
  @spec idle_agents([Agents.Agent.t()]) :: [Agents.Agent.t()]
  def idle_agents(agents), do: Enum.filter(agents, &(not &1.dormant and Metrics.idle?(&1)))

  defp tiles(%{agents: agents, status: status, task_sets: sets, goal_targets: goal_targets}),
    do:
      agents
      |> Filters.filter_agents(status)
      |> Agents.wall_tiles(DateTime.utc_now(), sets.claims, goal_targets)
      |> Filters.filter_tiles(status)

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
end
