defmodule KanbanWeb.AgentsLive.WallState do
  @moduledoc """
  The wall `KanbanWeb.AgentsLive` shows, kept out of the LiveView to stay under the
  module-size guideline.

  `load/2` reads the wall from the one task fetch of a load: the agents and the
  sets they came from, the counts of the stat cards, and the tiles of
  `Kanban.Agents.wall_tiles/4`, in one stream for each of their two groups. The
  counts are `KanbanWeb.AgentsLive.DataLoader.count_assigns/3`
  and `Kanban.Agents.needs_you_count/2`, over every agent of the page. It also reads
  the goals whose after-goal step failed (`Kanban.Agents.failed_goals/2`), the
  entries of the Latest activity panel
  (`Kanban.Agents.latest_activity/3`) and the goal and delivery target of every
  tile's task (`Kanban.Targets.goal_targets/2`), and which tasks waiting for review
  the viewer may decide (`Kanban.Reviews.reviewable_task_ids/2`): one query each, the
  only ones a load of the wall adds to that fetch while no agent's panel is open. There
  is no target lookup when no task has a goal, and no review one when no task waits
  for review. The Up next card (`Kanban.Agents.UpNext.read/2`) takes two more, or three
  while a task it shows waits for another one.

  `apply_payloads/2` and `refresh/1` move the wall on with no query: the
  `{:agent_activity, _}` broadcasts gathered over a short time
  (`KanbanWeb.AgentsLive.WaitingEvents`), or the passing of time on the 15-second tick,
  which reads some last signals first (`KanbanWeb.AgentsLive.Activity.recompute/1`).
  Both work the counts out again, compare the tiles with the ones shown and send
  only the tiles that changed; a tile whose sort position changed is deleted and
  inserted again at its new place, which can be in the other group. Both go out
  together, so a tile is never in two groups. The tick sends the unchanged tiles
  again too,
  each where it is: a tile renders its ages from the clock, so one that is not
  sent keeps the times it showed. Broadcasts send the unchanged tiles of the agents
  that reported again as well, so their times agree with the open panel and one of
  them carries the panel's mark. Broadcasts move only those agents,
  and the tick moves every agent and drops a session between
  tasks that has gone Silent. The status filter applies to the tiles and never
  to the counts or the latest activity: a tile is shown while its agent is in the
  chosen status, and Between tasks shows only the sessions between tasks.

  The tile of a goal whose after-goal step failed is the page's, not an agent's, so
  it never opens a panel or carries its mark. It shows with every status and with
  Failed hook only, it counts under Needs you and in no other number, and only a
  load adds or removes one.

  The tiles keep the goals and targets of the last load, so a renamed or archived
  target shows as it was until the next one. So do the viewer's
  review rights: a change of a board's members causes a load, but a new org-admin's
  rights on the boards the page already shows appear with the next one.

  The idle agents of the strip below the tiles (`idle_agents/1`) are chosen with the
  counts and by the same rule, so the strip holds as many as the fleet card says.
  They too are the page's, whatever the status. An idle agent too old for the page
  (`KanbanWeb.AgentsLive.Filters.fold_idle/2`) is in neither: it is kept apart, for
  the line that ends the strip, and `toggle_older_idle/1` opens and closes the list
  behind that line. Whether it is open is the page's, so it stays so through a
  load, a broadcast and a tick.

  The Finished today list (`Kanban.Agents.finished_today/3`) is worked out with the
  counts, from the same tasks and for the same day, so it always holds the tasks the
  Completed count counts, also when the viewer's day changes while the page is open.
  It is the page's too, whatever the status, and so is whether
  `toggle_finished_today/1` has opened the rows past its first ones.

  The Up next card is the page's as well, and only a load changes its tasks. It is nil
  until the first one, so the page never says that nothing is ready before it has
  looked. `changed_by?/2` says which changes need a load: no agent event reports an
  unclaimed task that is moved, reordered, edited, archived, unblocked, or completed or
  reopened in its edit form, or a new title of a task an agent holds.

  A broadcast's event also joins the latest activity when its board is shown,
  whether or not the wall holds its task. Otherwise only a load changes the
  entries, so a claim, a move to Review and a completion appear with the reload
  they cause.
  """

  import Phoenix.Component, only: [assign: 2, assign: 3, update: 3]

  import Phoenix.LiveView,
    only: [stream: 4, stream_configure: 3, stream_delete: 3, stream_insert: 3, stream_insert: 4]

  alias Kanban.Agents
  alias Kanban.Agents.FailedGoals
  alias Kanban.Agents.LiveRoster
  alias Kanban.Agents.Metrics
  alias Kanban.Agents.UpNext
  alias Kanban.Columns.Column
  alias Kanban.Reviews
  alias Kanban.Targets
  alias Kanban.Tasks.Task
  alias KanbanWeb.AgentsLive.DataLoader
  alias KanbanWeb.AgentsLive.Filters
  alias KanbanWeb.AgentsLive.PanelSelection
  alias KanbanWeb.AgentsLive.ShownEdits
  alias KanbanWeb.WallTile
  alias Phoenix.LiveView.Socket

  # The groups of `Kanban.Agents.Wall` in their order, each with its stream.
  @streams [needs_you: :needs_you_tiles, working: :working_tiles]

  @doc """
  Declares the stream of each group, where a tile's DOM id is the one
  `KanbanWeb.WallTile` renders, and holds no activity, no idle agent and no task to
  review until the first load. The list of older idle agents and the rest of
  Finished today start closed.
  """
  def configure(socket) do
    socket =
      socket
      |> assign(latest_activity: [], idle_agents: [])
      |> assign(older_idle_agents: [], older_idle_open?: false)
      |> assign(finished_today: [], finished_today_open?: false)
      |> assign(needs_you_count: 0, failed_goals: [], reviewable_task_ids: MapSet.new())
      |> assign(up_next: nil)

    Enum.reduce(@streams, socket, fn {_group, name}, socket ->
      stream_configure(socket, name, dom_id: &WallTile.dom_id/1)
    end)
  end

  @doc """
  The socket with the wall of `task_sets`: the agents, the sets, the failed goals,
  the counts, the idle agents, the latest activity, the goals' targets, the tasks up
  next, the open panel (`KanbanWeb.AgentsLive.PanelSelection.load/2`) and the tiles.
  """
  def load(%{assigns: %{current_scope: scope, board_id: board_id}} = socket, task_sets) do
    agents = Filters.recompute_signals(task_sets, socket.assigns.timezone)

    socket
    |> assign(task_sets: task_sets, goal_targets: goal_targets(scope, agents))
    |> assign(reads(scope, board_id, task_sets.roster_tasks))
    |> assign_agents(agents)
    |> PanelSelection.load(task_sets)
    |> stream_tiles()
  end

  # What a load reads besides the task fetch and the goals' targets.
  defp reads(scope, board_id, roster_tasks) do
    %{
      latest_activity: Agents.latest_activity(scope, roster_tasks, board_id: board_id),
      failed_goals: Agents.failed_goals(scope, board_id),
      up_next: UpNext.read(scope, board_id),
      reviewable_task_ids: Reviews.reviewable_task_ids(scope, roster_tasks)
    }
  end

  @doc """
  The socket with only what it holds of the boards `board_ids`, without a query: for a
  viewer who lost a board when the load that follows fails.

  An entry of the latest activity names no board, so it stays only when its task or its
  goal does. The Up next card's counts say nothing of the boards they are of, so the card
  stays only when it is of one board that does, and otherwise goes until the next load.
  So do the goals and targets the tiles name: they say no board, and a task's goal can be
  on another one. The review rights are read only for the tiles that stay.
  """
  @spec keep_boards(Socket.t(), MapSet.t(integer())) :: Socket.t()
  def keep_boards(%{assigns: %{task_sets: sets, timezone: timezone}} = socket, board_ids) do
    sets = LiveRoster.keep_boards(sets, board_ids)

    socket
    |> assign(task_sets: sets, goal_targets: %{})
    |> assign(:failed_goals, goals_on(socket.assigns.failed_goals, board_ids))
    |> assign(:up_next, up_next_on(socket.assigns.up_next, board_ids))
    |> keep_activity()
    |> assign_agents(Filters.recompute_signals(sets, timezone))
    |> PanelSelection.keep_boards(board_ids)
    |> stream_tiles()
  end

  # The entries of the tasks and the goals that stay.
  defp keep_activity(%{assigns: %{task_sets: sets, failed_goals: goals}} = socket) do
    ids = MapSet.new(sets.roster_tasks ++ goals, & &1.id)
    update(socket, :latest_activity, fn entries -> Enum.filter(entries, &(&1.task_id in ids)) end)
  end

  defp goals_on(goals, board_ids), do: Enum.filter(goals, &(&1.board_id in board_ids))

  defp up_next_on(%{board_id: board_id} = up_next, board_ids),
    do: if(board_id in board_ids, do: up_next)

  defp up_next_on(nil, _board_ids), do: nil

  @doc """
  Whether a change needs a load: one to a task, or to any of several, that can change the
  tile of a goal whose after-goal step failed or the Up next card, that puts the task
  on Finished today or takes it off, or that changes what the page shows of a task it
  holds (`KanbanWeb.AgentsLive.ShownEdits`), or a new order of a column's tasks that can
  change the card.
  """
  @spec changed_by?(map(), Task.t() | [Task.t()] | Column.t()) :: boolean()
  def changed_by?(assigns, tasks) when is_list(tasks),
    do: Enum.any?(tasks, &changed_by?(assigns, &1))

  def changed_by?(%{up_next: up_next}, %Column{} = column),
    do: UpNext.changed_by?(up_next, column)

  def changed_by?(%{failed_goals: failed_goals, up_next: up_next} = assigns, task) do
    FailedGoals.changed_by?(failed_goals, task, assigns.board_id) or
      UpNext.changed_by?(up_next, task) or finished_changed?(assigns, task) or
      ShownEdits.on_wall?(assigns, task)
  end

  # A status saved in the edit form of a task no agent is shown to hold sends no agent
  # event (D524).
  defp finished_changed?(%{finished_today: rows} = assigns, task),
    do: Enum.any?(rows, &(&1.id == task.id)) != finished_today?(assigns, task)

  # The list never holds a goal.
  defp finished_today?(_assigns, %{type: :goal}), do: false

  defp finished_today?(%{board_id: shown, timezone: timezone}, %{column: %Column{} = on} = task),
    do: shown in [nil, on.board_id] and Metrics.completed_today([task], timezone) != []

  defp finished_today?(_assigns, _task_without_its_column), do: false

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

    Enum.reduce(@streams, assign(socket, :wall_tiles, tiles), fn {group, _name}, socket ->
      send_op({:reset, group, in_group(tiles, group)}, socket)
    end)
  end

  @doc "The groups that `tiles` has a tile in, in the wall's order."
  @spec groups([map()]) :: [Agents.Wall.group()]
  def groups(tiles), do: tiles |> Enum.map(& &1.group) |> Enum.uniq()

  @doc "The DOM ids of the shown tiles of the agent whose panel is open."
  @spec selected_tiles(map()) :: [String.t()]
  def selected_tiles(%{selected_agent: nil}), do: []

  def selected_tiles(%{selected_agent: identity, wall_tiles: tiles}),
    do: for(tile <- tiles, Filters.identity(tile) == identity, do: WallTile.dom_id(tile))

  @doc """
  The DOM id of the one tile marked as selected: the tile the viewer chose, or the
  first of the agent's tiles while that one is not shown.
  """
  @spec marked_tile(map()) :: String.t() | nil
  def marked_tile(assigns) do
    ids = selected_tiles(assigns)

    if ids != [] and assigns.selected_tile in ids,
      do: assigns.selected_tile,
      else: List.first(ids)
  end

  @doc """
  Sends the tiles of the agents in `identities` again, each where it is. A tile is
  rendered only when it is sent, so one whose selection changed needs this.
  """
  def refresh_tiles(%{assigns: %{wall_tiles: tiles}} = socket, identities) do
    tiles
    |> Enum.filter(&(Filters.identity(&1) in identities))
    |> Enum.reduce(socket, &send_op({:insert, &1}, &2))
  end

  @doc """
  The socket with broadcasts applied, in the order they arrived: each event joins the
  latest activity, and the tiles and the counts move once for all of them when the wall
  holds a task of theirs. The caller has checked that the viewer can see their boards
  (`KanbanWeb.AgentsLive.Activity.apply_payloads/2`).
  """
  def apply_payloads(socket, payloads),
    do: payloads |> Enum.reduce(socket, &add_activity(&2, &1)) |> move_tiles(payloads)

  # The page hears of every board the viewer can see, also while it shows one.
  defp add_activity(%{assigns: %{board_id: shown} = assigns} = socket, %{board_id: id} = payload)
       when shown in [nil, id] do
    %{latest_activity: entries, task_sets: %{roster_tasks: tasks}} = assigns
    assign(socket, :latest_activity, Agents.add_latest_activity(entries, payload, tasks))
  end

  defp add_activity(socket, _payload), do: socket

  defp move_tiles(%{assigns: %{task_sets: sets}} = socket, payloads) do
    case Enum.filter(payloads, &is_map_key(sets.claims, &1.task_id)) do
      [] -> socket
      held -> socket |> apply_events(held) |> move_agents(identities(held))
    end
  end

  defp apply_events(socket, held) do
    update(socket, :task_sets, fn sets ->
      Enum.reduce(held, sets, &LiveRoster.apply_event(&2, &1))
    end)
  end

  defp identities(held), do: held |> Enum.map(&Filters.identity/1) |> Enum.uniq()

  defp move_agents(%{assigns: assigns} = socket, reporting) do
    agents = reported(assigns, assigns.task_sets, reporting)
    new = tiles(%{assigns | agents: agents})
    unchanged = Enum.filter(new, &(Filters.identity(&1) in reporting and shown?(&1, assigns)))

    socket |> assign_agents(agents) |> show(new, unchanged)
  end

  defp shown?(tile, %{wall_tiles: tiles}), do: tile in tiles

  # Only the agents that reported are worked out again, all of them together: one at a
  # time, agents of many people that share a name would each work out all of that name's
  # tasks.
  defp reported(assigns, sets, reporting) do
    held = assigns.agents ++ assigns.older_idle_agents
    Filters.recompute_agents(held, sets, reporting, assigns.timezone)
  end

  @doc "The socket with the signals and the times worked out again from the sets it holds."
  def refresh(%{assigns: %{task_sets: sets, timezone: timezone} = assigns} = socket) do
    agents = Filters.recompute_signals(sets, timezone)
    new = tiles(%{assigns | agents: agents})
    unchanged = Enum.filter(new, &shown?(&1, assigns))

    socket |> assign_agents(agents) |> show(new, unchanged)
  end

  @doc "The socket with the list of older idle agents opened, or closed when it is open."
  def toggle_older_idle(socket), do: update(socket, :older_idle_open?, &(not &1))

  @doc "The socket with the rest of Finished today shown, or hidden when it shows."
  def toggle_finished_today(socket), do: update(socket, :finished_today_open?, &(not &1))

  # The agents, the idle ones, the older idle ones apart, the counts and the tasks
  # finished today, from the sets already on the socket.
  defp assign_agents(%{assigns: %{failed_goals: failed_goals}} = socket, agents) do
    {shown, older} = Filters.fold_idle(agents, DateTime.utc_now())

    socket
    |> assign(agents: shown, idle_agents: idle_agents(shown), older_idle_agents: older)
    |> assign_day(shown)
    |> assign(:needs_you_count, Agents.needs_you_count(shown, failed_goals))
  end

  # The day is read once, so the list and its count are of the same one.
  defp assign_day(%{assigns: %{task_sets: sets, timezone: timezone} = assigns} = socket, shown) do
    today = Agents.local_today(timezone)

    socket
    |> assign(DataLoader.count_assigns(shown, assigns, today))
    |> assign(:finished_today, Agents.finished_today(sets.tasks, timezone, today))
  end

  @doc """
  The `agents` of the idle strip, in their order: the ones the fleet card counts as
  Idle (`Kanban.Agents.Metrics.fleet_health_from/1`), so no dormant agent. Give it
  the agents the page shows, without the older idle ones.
  """
  @spec idle_agents([Agents.Agent.t()]) :: [Agents.Agent.t()]
  def idle_agents(agents), do: Enum.filter(agents, &(not &1.dormant and Metrics.idle?(&1)))

  defp tiles(%{agents: agents, status: status, task_sets: sets} = assigns) do
    %{goal_targets: goal_targets, failed_goals: failed_goals} = assigns

    agents
    |> Filters.filter_agents(status)
    |> Agents.wall_tiles(sets.claims, goal_targets, failed_goals)
    |> Filters.filter_tiles(status)
  end

  # Shows `new` in place of the tiles shown now, sending only what differs and the
  # `unchanged` tiles whose times have to move on. A group that is sent whole has
  # them already.
  defp show(%{assigns: %{wall_tiles: old}} = socket, new, unchanged) do
    ops = diff(old, new)

    Enum.reduce(ops ++ again(ops, unchanged), assign(socket, :wall_tiles, new), &send_op/2)
  end

  defp again(ops, unchanged) do
    whole = for {:reset, group, _tiles} <- ops, do: group
    for tile <- unchanged, tile.group not in whole, do: {:insert, tile}
  end

  defp send_op({:reset, group, tiles}, socket),
    do: stream(socket, @streams[group], tiles, reset: true)

  defp send_op({:insert, tile}, socket), do: stream_insert(socket, @streams[tile.group], tile)

  defp send_op({:insert, tile, at}, socket),
    do: stream_insert(socket, @streams[tile.group], tile, at: at)

  defp send_op({:delete, tile}, socket), do: stream_delete(socket, @streams[tile.group], tile)

  @typedoc """
  What to send of a tile, to the group it names: insert it (where it is, or at a
  place in that group) or delete it. Or a group with all its tiles.
  """
  @type op ::
          {:insert, map()}
          | {:insert, map(), non_neg_integer()}
          | {:delete, map()}
          | {:reset, Agents.Wall.group(), [map()]}

  @doc """
  What to send to show the tiles `new` where `old` are shown, group by group.

  Tiles in the same places send only the ones that changed, each where it is. When
  the places differ, the ones that changed or went are deleted and the ones that
  changed inserted at their new place; if the tiles that did not change are not in
  the same order either, the whole group is sent again. A tile that changed its group
  is deleted from the one and inserted into the other.
  """
  @spec diff([map()], [map()]) :: [op()]
  def diff(old, new) do
    Enum.flat_map(@streams, fn {group, _name} ->
      diff_group(group, in_group(old, group), in_group(new, group))
    end)
  end

  defp in_group(tiles, group), do: Enum.filter(tiles, &(&1.group == group))

  defp diff_group(group, old, new) do
    changed = Enum.reject(new, &(&1 in old))

    cond do
      ids(old) == ids(new) ->
        Enum.map(changed, &{:insert, &1})

      same_order?(old, new, changed) ->
        Enum.map(old -- new, &{:delete, &1}) ++ placed(new, changed)

      true ->
        [{:reset, group, new}]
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
