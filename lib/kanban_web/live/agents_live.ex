defmodule KanbanWeb.AgentsLive do
  @moduledoc """
  Workspace-level Agents view at `/agents`: the wall (`Components.Wall`) of every AI
  agent active across the user's workspace.

  From top to bottom it has a title row, the stat cards, the status pills, a tile per
  held task, a card per session between tasks and a tile per goal whose after-goal
  step failed, under Needs you or Working, the idle strip, the Finished today and Up next
  cards and, at their right, the Latest activity panel, whose place the live panel of a
  selected agent takes. The selection is not in the URL.

  Heavy logic lives in `Kanban.Agents`; this LiveView only binds the context output
  to the presentational components, handles their events, and reacts to
  real-time `{:agent_event, _}` broadcasts on the board-scoped
  `"agents:\#{board_id}"` PubSub topics.

  The viewer subscribes to `"agents:\#{id}"` for every board they can access, so
  a task change only redrives this load for boards in the viewer's scope — a
  task change on an inaccessible board never triggers a reload (D125). Presence
  tracking stays on the shared `"agents"` topic and powers the "live · N
  connected" indicator.

  A step or a hook outcome an agent reports arrives as `{:agent_activity,
  payload}` on the same topics and is applied to the reporting agent's tile and
  the open live panel without a query (`KanbanWeb.AgentsLive.Activity`). The
  `{:agent_event, %{kind: :step}}` sent beside it is for the apps, so it is
  ignored here. An `after_goal` outcome also causes the debounced load, since only a
  load reads the goals whose step failed. So does any other change to a goal with an
  after-goal attempt, to a task of a goal that has a tile or to a task the Up next card
  depends on (`KanbanWeb.AgentsLive.WallState.changed_by?/2`), which arrives as
  `{Kanban.Tasks, _, task}` or `{:task_updated, task}` on its board's topic, and so do
  the archive of a board's old completed tasks and a change of its columns. The tasks of a
  bulk action and a new order of Ready arrive on the agents topics, as
  `{:tasks_changed, tasks}` and `{:tasks_reordered, column}`.

  The panel's two task actions live in `ReleaseActions` (Release task) and
  `CommentActions` (Comment on task, whose thread is also read again on a
  comment or attachment broadcast for its task). The Follow toggle in its header
  is handled by `FollowActions`, and Mark as finished on a goal's tile by
  `FinishGoalActions`.

  Re-derivation is debounced (`@refresh_debounce_ms`) so a burst of
  events does not redrive the full Agents queries on every message. A DB
  timeout or missing bridge on the load path degrades gracefully (logs, keeps
  last-good/placeholder data) rather than crashing the LiveView (D125).

  Session broadcasts (`Kanban.Tasks.Broadcaster.broadcast_session_event/3`: a
  session between tasks started, ended by a claim, or swept) arrive as the same
  `{:agent_event, _}` message on the same topics, so they redrive this same
  debounced load and the between-tasks cards and count follow within a
  second (W3259). A repeated signal that only refreshes a row does not
  broadcast. After each load a timer fires when the first session between
  tasks passes the Silent threshold, so a session that goes quiet leaves the
  page then, without waiting for the sweep.

  Every 15 seconds a `:tick` (`KanbanWeb.AgentsLive.Tick`) derives each tile,
  the counts and the open panel again from the sets already read, without
  a query, so a light turns from Active to Quiet to Silent on time when no
  message arrives.

  The board and status filters are in the URL (`board_id`, `status`), so a
  filtered page can be reloaded and shared. Both are client-supplied: a board the
  viewer cannot see and an unknown status are ignored. The status only narrows
  what is already loaded, after each load, event and tick: the tiles and the idle
  strip. It never changes the counts, the tasks finished today, the tasks up next or
  the latest activity. A `view` in the URL, as links from before the wall was the only view
  have (`wall` or `roster`), is not read, so they open this page with their board
  and status.

  The page also listens for access changes, as the `me:agents` channel does:
  `{Kanban.Boards, :members_changed, board_id}` on each board's
  `"board:\#{id}"` topic (a member removed or downgraded, or the board
  deleted) and `{Kanban.Boards, :access_gained, board_ids}` on the viewer's
  `Kanban.Boards.AccessSignal` topic. Either re-reads the viewer's boards,
  moves the topic subscriptions to match, clears a filter on a lost board and
  reloads, so a lost board's agents leave the page at once. Apart from those changes
  and the open comment thread's broadcasts, every other message on a board topic is
  ignored.

  To stay under the module-size guideline the LiveView keeps only its
  callbacks and the page shell; the rest lives in focused modules under
  `KanbanWeb.AgentsLive.*`: `DataLoader` (the board-scoped load, the counts and the
  panel's read), `Activity` (a broadcast event or a tick applied without a
  load), `Tick` (the timer), `Filters` (payload parsing and the status filter),
  `PanelSelection` (the agent whose panel is open), `WallState` (what the wall
  shows), and the components `Components.Wall`, `Components.BoardMenu`,
  `Components.StatusPills`, `Components.WallStats`, `Components.IdleStrip`,
  `Components.FinishedToday`, `Components.UpNext`, `Components.LatestActivity`,
  `Components.FinishGoalDialog` and `Components.LiveIndicator`.

  Each target's delivery status, its at-risk reasons and the Reassign,
  Reprioritize and Undo interventions live on the target page
  (`KanbanWeb.TargetLive.Show`), not here (W3183).
  """
  use KanbanWeb, :live_view

  alias Kanban.AgentActivity.Sessions
  alias Kanban.Boards
  alias Kanban.Boards.AccessSignal
  alias Kanban.Tasks.Task
  alias KanbanWeb.AgentsLive.Activity
  alias KanbanWeb.AgentsLive.CommentActions
  alias KanbanWeb.AgentsLive.Components.FinishGoalDialog
  alias KanbanWeb.AgentsLive.Components.Wall
  alias KanbanWeb.AgentsLive.DataLoader
  alias KanbanWeb.AgentsLive.Filters
  alias KanbanWeb.AgentsLive.FinishGoalActions
  alias KanbanWeb.AgentsLive.FollowActions
  alias KanbanWeb.AgentsLive.PanelSelection
  alias KanbanWeb.AgentsLive.ReleaseActions
  alias KanbanWeb.AgentsLive.Tick
  alias KanbanWeb.AgentsLive.WallState
  alias KanbanWeb.AgentsPresence
  alias KanbanWeb.LiveAgentPanel.Actions

  @refresh_debounce_ms 250
  @min_silent_delay_ms 1_000
  @presence_topic "agents"
  @board_topics ["agents", "board"]

  @release_events ~w(open_release cancel_release release_task)
  @finish_events ~w(open_finish_goal cancel_finish_goal finish_goal)
  @comment_events ~w(open_comment keep_comment discard_comment)
  @comment_sources CommentActions.message_sources()
  # The events of the Roster, the page's other view until W3362, which a tab opened
  # before then can still send.
  @removed_events ~w(filter_events toggle_detail_section)

  @impl true
  def mount(params, _session, socket) do
    # The heavy board-scoped reads run ONLY on the connected mount. The static
    # (disconnected) first render seeds the same zero-DB empty state an
    # agent-less workspace shows, so first paint is instant; the connected mount
    # then loads the real data and replaces it. This halves the per-load query
    # volume the old unconditional load incurred by running on BOTH the
    # disconnected and connected mount (D120). track_viewer/1 stays before
    # initial_assigns/1 so connected_count/1 still counts the current viewer.
    if connected?(socket) do
      # Presence stays on the shared "agents" topic (powers the connected count);
      # track_viewer/1 runs before initial_assigns/1 so connected_count/1 counts
      # the current viewer. Agent-event reloads are scoped to the viewer's
      # accessible boards (D125): subscribe per board AFTER initial_assigns/1
      # seeds socket.assigns.boards.
      Phoenix.PubSub.subscribe(Kanban.PubSub, @presence_topic)
      AgentsPresence.track_viewer(socket)
      AccessSignal.subscribe(socket.assigns.current_scope)
      socket = assign(socket, initial_assigns(socket, params))
      each_board_topic(socket.assigns.boards, &Phoenix.PubSub.subscribe/2)

      # Seed the empty placeholder baseline first so a DB failure on the very
      # first connected load has last-good data to fall back to (load_agents_data
      # degrades gracefully instead of leaving the data assigns unset).
      {:ok,
       socket |> DataLoader.assign_placeholder_data() |> load_agents_data() |> Tick.schedule()}
    else
      {:ok,
       socket |> assign(initial_assigns(socket, params)) |> DataLoader.assign_placeholder_data()}
    end
  end

  # The mount has already applied the first URL's filters, so only a change of
  # them does anything here. A new status needs no query.
  @impl true
  def handle_params(params, _uri, socket),
    do: {:noreply, show_filters(socket, filters(params, socket.assigns.boards))}

  defp show_filters(
         %{assigns: %{board_id: board_id, status: status}} = socket,
         {board_id, status}
       ),
       do: socket

  defp show_filters(%{assigns: %{board_id: board_id}} = socket, {board_id, status}),
    do: socket |> assign(:status, status) |> WallState.stream_tiles()

  defp show_filters(socket, {board_id, status}) do
    socket
    |> assign(board_id: board_id, status: status, release: nil, finishing: nil)
    |> DataLoader.drop_released_panel()
    |> load_agents_data()
  end

  # The board and the status of a URL or a form: nil for a board the viewer cannot
  # see or a status that is not known.
  defp filters(params, boards) do
    board_id = Filters.parse_board_id(params["board_id"])

    {kept_board_id(board_id, MapSet.new(boards, & &1.id)), Filters.parse_status(params["status"])}
  end

  # Subscribe to (or unsubscribe from) the per-board topics of `boards`. A task
  # change broadcasts to "agents:#{board_id}", so this scopes reloads to the
  # viewer's boards — a change on a board the viewer is not a member of never
  # reaches them (D125). Before D125 every viewer subscribed to a single global
  # "agents" topic and reloaded on every task change across ALL boards,
  # producing the cross-board reload storm. "board:#{board_id}" is subscribed
  # for `{Kanban.Boards, :members_changed, board_id}`, the signal of an access
  # loss or a deleted board, for the changes to a goal whose after-goal step was
  # tried or to the Up next card, and for the open comment thread; every other
  # message on it is ignored.
  defp each_board_topic(boards, fun) do
    Enum.each(boards, fn board ->
      Enum.each(@board_topics, &fun.(Kanban.PubSub, "#{&1}:#{board.id}"))
    end)
  end

  # Re-reads the viewer's boards after an access change, moves the board-topic
  # subscriptions to match, drops a board filter on a board they lost, and
  # schedules a reload, so a lost board's agents leave the page at once.
  defp sync_boards(socket) do
    wanted = Boards.list_boards(socket.assigns.current_scope.user)
    wanted_ids = move_board_topics(socket.assigns.boards, wanted)
    lost = boards_missing_from(socket.assigns.boards, wanted_ids)

    socket
    |> assign(:boards, wanted)
    |> assign(:board_id, kept_board_id(socket.assigns.board_id, wanted_ids))
    |> then(&if(lost == [], do: &1, else: DataLoader.drop_released_panel(&1)))
    |> sync_dialogs(wanted)
    |> maybe_schedule_refresh()
  end

  # Closes each open dialog the viewer's access no longer allows.
  defp sync_dialogs(socket, boards) do
    socket
    |> ReleaseActions.sync(ReleaseActions.owner_board_ids(boards))
    |> FinishGoalActions.sync()
    |> CommentActions.sync()
  end

  # Unsubscribes the topics of boards in `current` that `wanted` lacks and
  # subscribes those of boards new in `wanted`; returns the wanted board ids.
  defp move_board_topics(current, wanted) do
    wanted_ids = MapSet.new(wanted, & &1.id)
    current |> boards_missing_from(wanted_ids) |> each_board_topic(&Phoenix.PubSub.unsubscribe/2)

    wanted
    |> boards_missing_from(MapSet.new(current, & &1.id))
    |> each_board_topic(&Phoenix.PubSub.subscribe/2)

    wanted_ids
  end

  defp boards_missing_from(boards, ids), do: Enum.reject(boards, &MapSet.member?(ids, &1.id))

  defp kept_board_id(nil, _wanted_ids), do: nil

  defp kept_board_id(board_id, wanted_ids),
    do: if(MapSet.member?(wanted_ids, board_id), do: board_id)

  # The socket assigns that do not depend on the heavy task fetch. Seeded on both
  # the disconnected and connected mount so the first render has every
  # selector assign it needs before (or without) the data load.
  defp initial_assigns(socket, params) do
    boards = Boards.list_boards(socket.assigns.current_scope.user)
    {board_id, status} = filters(params, boards)

    %{
      selected_agent: nil,
      selected_tile: nil,
      refresh_scheduled?: false,
      silent_timer: nil,
      tick_timer: nil,
      release: nil,
      finishing: nil,
      comment: nil,
      connected_count: connected_count(socket),
      board_id: board_id,
      status: status,
      boards: boards
    }
  end

  @impl true
  def handle_event(event, _params, socket) when event in @removed_events,
    do: {:noreply, socket}

  @impl true
  def handle_event("filter_change", params, socket) do
    {board_id, status} = filters(params, socket.assigns.boards)

    {:noreply, push_patch(socket, to: ~p"/agents?#{Filters.query(board_id, status)}")}
  end

  @impl true
  def handle_event("select_agent", params, socket),
    do: {:noreply, PanelSelection.select(socket, params)}

  @impl true
  def handle_event("clear_agent_filter", _params, socket),
    do: {:noreply, PanelSelection.close(socket)}

  @impl true
  def handle_event(event, params, socket) when event in @release_events do
    ReleaseActions.handle_event(event, params, socket,
      panel_key: :agent_panel,
      reload: &load_agents_data/1,
      owner_board_ids: ReleaseActions.owner_board_ids(socket.assigns.boards)
    )
  end

  @impl true
  def handle_event(event, params, socket) when event in @finish_events,
    do: FinishGoalActions.handle_event(event, params, socket, &load_agents_data/1)

  @impl true
  def handle_event(event, params, socket) when event in @comment_events,
    do: CommentActions.handle_event(event, params, socket, panel_key: :agent_panel)

  @impl true
  def handle_event("toggle_follow", params, socket),
    do: FollowActions.handle_event("toggle_follow", params, socket, panel_key: :agent_panel)

  @impl true
  def handle_event("toggle_older_idle", _params, socket),
    do: {:noreply, WallState.toggle_older_idle(socket)}

  @impl true
  def handle_event("toggle_finished_today", _params, socket),
    do: {:noreply, WallState.toggle_finished_today(socket)}

  # Any other event is ignored. A tab opened before W3183 can still send the
  # Reassign, Reprioritize and Undo events this page no longer handles; ignoring
  # them keeps the page alive instead of crashing it into a remount.
  @impl true
  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_info({:agent_activity, payload}, socket),
    do: {:noreply, socket |> Activity.apply_payload(payload) |> refresh_after_goal(payload)}

  # The agents topic reports the changes to claimed tasks. A change to a goal whose
  # after-goal step was tried, to one of its finished tasks or to an unclaimed task comes
  # only here, and is ignored unless it can change what the page shows.
  def handle_info({Kanban.Tasks, _event, %Task{} = task}, socket),
    do: {:noreply, refresh_if_shown(socket, task)}

  # How `Kanban.Tasks.Dependencies` says that it blocked or unblocked a task.
  def handle_info({:task_updated, %Task{} = task}, socket),
    do: {:noreply, refresh_if_shown(socket, task)}

  # The tasks of a bulk action, and the column whose tasks were reordered.
  def handle_info({event, change}, socket) when event in [:tasks_changed, :tasks_reordered],
    do: {:noreply, refresh_if_shown(socket, change)}

  # A column may have become the Ready one, or stopped being it.
  def handle_info({Kanban.Columns, :columns_changed, _board_id}, socket),
    do: {:noreply, maybe_schedule_refresh(socket)}

  # The archive of old completed tasks names none of them, and may hold such a goal.
  def handle_info({Kanban.Tasks, :tasks_bulk_archived, _board_id}, socket),
    do: {:noreply, maybe_schedule_refresh(socket)}

  # The step itself arrives as `{:agent_activity, _}`, so this one, which is for the
  # apps, causes no reload.
  def handle_info({:agent_event, %{kind: :step}}, socket), do: {:noreply, socket}

  @impl true
  def handle_info({:agent_event, _payload}, socket) do
    {:noreply, maybe_schedule_refresh(socket)}
  end

  @impl true
  def handle_info(:refresh_agents_data, socket) do
    {:noreply,
     socket
     |> assign(:refresh_scheduled?, false)
     |> load_agents_data()}
  end

  @impl true
  def handle_info(:tick, socket),
    do: {:noreply, socket |> Activity.recompute() |> Tick.schedule()}

  def handle_info(%{event: "presence_diff"}, socket) do
    {:noreply, assign(socket, :connected_count, AgentsPresence.count())}
  end

  def handle_info({Kanban.Boards, :members_changed, _board_id}, socket),
    do: {:noreply, sync_boards(socket)}

  def handle_info({Kanban.Boards, :access_gained, board_ids}, socket) do
    covered = MapSet.new(socket.assigns.boards, & &1.id)

    if Enum.all?(board_ids, &MapSet.member?(covered, &1)),
      do: {:noreply, socket},
      else: {:noreply, sync_boards(socket)}
  end

  def handle_info(message, socket)
      when is_tuple(message) and elem(message, 0) in @comment_sources,
      do: CommentActions.handle_info(message, socket)

  # Every other message on a board topic is ignored.
  def handle_info(_other, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:agents}>
      <:breadcrumbs>
        <span>{gettext("Workspace")}</span>
        <span style="color: var(--ink-4);">/</span>
        <span style="color: var(--ink); font-weight: 500;">{gettext("Agents")}</span>
      </:breadcrumbs>

      <div
        class="stride-screen stride-pin-when-tall"
        style="display: flex; flex-direction: column; min-height: 0;"
      >
        <Wall.wall
          needs_you_tiles={@streams.needs_you_tiles}
          working_tiles={@streams.working_tiles}
          groups={WallState.groups(@wall_tiles)}
          reviewable_task_ids={@reviewable_task_ids}
          idle_agents={@idle_agents}
          older_idle_agents={@older_idle_agents}
          older_idle_open?={@older_idle_open?}
          finished_today={@finished_today}
          finished_today_open?={@finished_today_open?}
          up_next={@up_next}
          boards={@boards}
          board_id={@board_id}
          status={@status}
          connected_count={@connected_count}
          fleet_health={@fleet_health}
          needs_you_count={@needs_you_count}
          between_tasks_count={@between_tasks_count}
          stats={@stats}
          latest_activity={@latest_activity}
          panel={@agent_panel}
          tick={@tick_timer}
          selected_agent={@selected_agent}
          marked_tile={WallState.marked_tile(assigns)}
          owner_board_ids={ReleaseActions.owner_board_ids(@boards)}
          writable_board_ids={FinishGoalActions.writable_board_ids(@boards)}
        />
      </div>

      <:modals>
        <Actions.release_dialog :if={@release} release={@release} />
        <FinishGoalDialog.finish_goal_dialog :if={@finishing} goal={@finishing} />
        <Actions.comment_dialog :if={@comment} comment={@comment} current_scope={@current_scope} />
      </:modals>
    </Layouts.app>
    """
  end

  # Loads the data, then sets a timer for the moment the first session between
  # tasks passes the Silent threshold, so a session that goes quiet leaves the
  # page then rather than at the next sweep or unrelated event. A new load
  # replaces the timer.
  defp load_agents_data(socket) do
    socket = DataLoader.load_agents_data(socket)
    if ref = socket.assigns.silent_timer, do: Process.cancel_timer(ref)
    assign(socket, :silent_timer, silent_timer(Sessions.next_silent_at(socket.assigns.agents)))
  end

  defp silent_timer(nil), do: nil

  defp silent_timer(at) do
    delay = max(DateTime.diff(at, DateTime.utc_now(), :millisecond), @min_silent_delay_ms)
    Process.send_after(self(), :refresh_agents_data, delay)
  end

  defp maybe_schedule_refresh(%{assigns: %{refresh_scheduled?: true}} = socket), do: socket

  defp maybe_schedule_refresh(socket) do
    Process.send_after(self(), :refresh_agents_data, @refresh_debounce_ms)
    assign(socket, :refresh_scheduled?, true)
  end

  defp refresh_if_shown(%{assigns: assigns} = socket, task),
    do: if(WallState.changed_by?(assigns, task), do: maybe_schedule_refresh(socket), else: socket)

  # An after-goal outcome belongs to a goal, whose tile only a load brings or takes
  # away.
  defp refresh_after_goal(socket, %{step: "after_goal"}), do: maybe_schedule_refresh(socket)
  defp refresh_after_goal(socket, _payload), do: socket

  defp connected_count(socket) do
    if connected?(socket), do: AgentsPresence.count(), else: 0
  end
end
