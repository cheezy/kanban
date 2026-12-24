defmodule KanbanWeb.AgentsLive do
  @moduledoc """
  Workspace-level Agents view at `/agents`, as a roster or, with `?view=wall`, a
  wall.

  The roster composes `KanbanWeb.AgentsHeader`, `KanbanWeb.AgentRosterCard`, and
  `KanbanWeb.AgentActivityFeed` into a two-column page that surfaces
  every AI agent active across the user's workspace. Heavy logic lives
  in `Kanban.Agents`; this LiveView only binds the context output to the
  presentational components, handles filter-tab clicks, and reacts to
  real-time `{:agent_event, _}` broadcasts on the board-scoped
  `"agents:\#{board_id}"` PubSub topics.

  The viewer subscribes to `"agents:\#{id}"` for every board they can access, so
  a task change only redrives this load for boards in the viewer's scope — a
  task change on an inaccessible board never triggers a reload (D125). Presence
  tracking stays on the shared `"agents"` topic and powers the "live · N
  connected" indicator.

  A step or a hook outcome an agent reports arrives as `{:agent_activity,
  payload}` on the same topics and is applied to the reporting agent's card and
  the open live panel without a query (`KanbanWeb.AgentsLive.Activity`). The
  `{:agent_event, %{kind: :step}}` sent beside it is for the apps, so it
  reloads only while the panel's section with the apps' view is open.

  The panel's two task actions live in `ReleaseActions` (Release task) and
  `CommentActions` (Comment on task, whose thread is also read again on a
  comment or attachment broadcast for its task). The Follow toggle in its header
  is handled by `FollowActions`.

  Re-derivation is debounced (`@refresh_debounce_ms`) so a burst of
  events does not redrive the full Agents queries on every message. A DB
  timeout or missing bridge on the load path degrades gracefully (logs, keeps
  last-good/placeholder data) rather than crashing the LiveView (D125).

  Session broadcasts (`Kanban.Tasks.Broadcaster.broadcast_session_event/3`: a
  session between tasks started, ended by a claim, or swept) arrive as the same
  `{:agent_event, _}` message on the same topics, so they redrive this same
  debounced load and the between-tasks cards and header count follow within a
  second (W3259). A repeated signal that only refreshes a row does not
  broadcast. After each load a timer fires when the first session between
  tasks passes the Silent threshold, so a session that goes quiet leaves the
  page then, without waiting for the sweep.

  Every 15 seconds a `:tick` (`KanbanWeb.AgentsLive.Tick`) derives each card,
  the header counts and the open panel again from the sets already read, without
  a query, so a light turns from Active to Quiet to Silent on time when no
  message arrives.

  The board and status filters are in the URL (`board_id`, `status`), so a
  filtered page can be reloaded and shared. Both are client-supplied: a board the
  viewer cannot see and an unknown status are ignored. The status only narrows
  what is already loaded, after each load, event and tick: the roster, or the
  wall's tiles and idle strip. It never changes the counts or the wall's latest
  activity.

  The page also listens for access changes, as the `me:agents` channel does:
  `{Kanban.Boards, :members_changed, board_id}` on each board's
  `"board:\#{id}"` topic (a member removed or downgraded, or the board
  deleted) and `{Kanban.Boards, :access_gained, board_ids}` on the viewer's
  `Kanban.Boards.AccessSignal` topic. Either re-reads the viewer's boards,
  moves the topic subscriptions to match, clears a filter on a lost board and
  reloads, so a lost board's agents leave the page at once. Apart from the open
  comment thread's broadcasts, every other message on a board topic is ignored.

  To stay under the module-size guideline the LiveView keeps only its
  callbacks and the page shell; the rest lives in focused modules under
  `KanbanWeb.AgentsLive.*`: `DataLoader` (the board-scoped load and every
  derived assign), `Activity` (a broadcast event or a tick applied without a
  load), `Tick` (the timer), `Filters` (payload parsing, the roster's status
  filter and the kind/agent event filter), `WallState` (the wall), and the components
  `Components.Roster`, `Components.StatusFilter`, `Components.StatusPills`,
  `Components.ViewToggle`, `Components.Wall`, `Components.WallStats`,
  `Components.IdleStrip`, `Components.LatestActivity` and
  `Components.LiveIndicator`.

  `?view=wall` shows the wall (`Components.Wall`) in place of the roster, feed and
  panel, on the same route and with the same filters and counts: a title row, the
  stat cards, the status pills in place of the status menu, a tile per held task
  and a card per session between tasks, the idle strip and the Latest activity
  panel.

  Each target's delivery status, its at-risk reasons and the Reassign,
  Reprioritize and Undo interventions live on the target page
  (`KanbanWeb.TargetLive.Show`), not here (W3183).
  """
  use KanbanWeb, :live_view

  alias Kanban.AgentActivity.Sessions
  alias Kanban.Boards
  alias Kanban.Boards.AccessSignal
  alias KanbanWeb.AgentActivityFeed
  alias KanbanWeb.AgentsHeader
  alias KanbanWeb.AgentsLive.Activity
  alias KanbanWeb.AgentsLive.CommentActions
  alias KanbanWeb.AgentsLive.Components.LiveIndicator
  alias KanbanWeb.AgentsLive.Components.Roster
  alias KanbanWeb.AgentsLive.Components.Wall
  alias KanbanWeb.AgentsLive.DataLoader
  alias KanbanWeb.AgentsLive.Filters
  alias KanbanWeb.AgentsLive.FollowActions
  alias KanbanWeb.AgentsLive.ReleaseActions
  alias KanbanWeb.AgentsLive.Tick
  alias KanbanWeb.AgentsLive.WallState
  alias KanbanWeb.AgentsPresence
  alias KanbanWeb.LiveAgentPanel
  alias KanbanWeb.LiveAgentPanel.Actions

  @default_filter :all
  @refresh_debounce_ms 250
  @min_silent_delay_ms 1_000
  @presence_topic "agents"
  @board_topics ["agents", "board"]

  # The live panel's sections that can be collapsed/expanded, to validate an
  # incoming toggle payload: the event can only flip a known section, never an
  # arbitrary key. "apps" (the apps' view of the agent, W3175) starts collapsed
  # and is loaded only while expanded, so a selection alone costs it no query.
  @detail_sections ~w(apps)

  # The events of the roster's panel and feed, which the wall has none of.
  @release_events ~w(open_release cancel_release release_task)
  # The wall opens no comment dialog, but one already open can still be closed.
  @comment_events ~w(open_comment keep_comment discard_comment)
  @comment_sources CommentActions.message_sources()
  @roster_events ~w(select_agent clear_agent_filter toggle_detail_section filter_events
                    open_comment toggle_follow) ++ @release_events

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
         %{assigns: %{board_id: board_id, status: status, view: view}} = socket,
         {board_id, status, view}
       ),
       do: socket

  defp show_filters(
         %{assigns: %{board_id: board_id, view: view}} = socket,
         {board_id, status, view}
       ),
       do: socket |> assign(:status, status) |> DataLoader.restream()

  defp show_filters(socket, {board_id, status, view}) do
    socket
    |> assign(board_id: board_id, status: status, view: view, release: nil)
    |> DataLoader.drop_released_panel()
    |> load_agents_data()
  end

  # The board, the status and the view of a URL or a form: nil for a board the
  # viewer cannot see or a status that is not known, the roster for any other view.
  defp filters(params, boards) do
    board_id = Filters.parse_board_id(params["board_id"])

    {kept_board_id(board_id, MapSet.new(boards, & &1.id)), Filters.parse_status(params["status"]),
     Filters.parse_view(params["view"])}
  end

  # Subscribe to (or unsubscribe from) the per-board topics of `boards`. A task
  # change broadcasts to "agents:#{board_id}", so this scopes reloads to the
  # viewer's boards — a change on a board the viewer is not a member of never
  # reaches them (D125). Before D125 every viewer subscribed to a single global
  # "agents" topic and reloaded on every task change across ALL boards,
  # producing the cross-board reload storm. "board:#{board_id}" is subscribed
  # for `{Kanban.Boards, :members_changed, board_id}` alone, the signal of an
  # access loss or a deleted board; every other message on it is ignored.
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

    socket
    |> assign(:boards, wanted)
    |> assign(:board_id, kept_board_id(socket.assigns.board_id, wanted_ids))
    |> DataLoader.drop_released_panel()
    |> ReleaseActions.sync(ReleaseActions.owner_board_ids(wanted))
    |> CommentActions.sync()
    |> maybe_schedule_refresh()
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
    {board_id, status, view} = filters(params, boards)

    %{
      filter: @default_filter,
      selected_agent: nil,
      refresh_scheduled?: false,
      silent_timer: nil,
      expanded_detail_sections: MapSet.new(),
      apps_view: nil,
      release: nil,
      comment: nil,
      connected_count: connected_count(socket),
      board_id: board_id,
      status: status,
      view: view,
      boards: boards
    }
  end

  # The wall has no panel, feed or selection, so a stale event for one is ignored.
  @impl true
  def handle_event(event, _params, %{assigns: %{view: :wall}} = socket)
      when event in @roster_events,
      do: {:noreply, socket}

  @impl true
  def handle_event("filter_events", %{"filter" => raw_filter}, socket) do
    filter = Filters.parse_filter(raw_filter)

    {:noreply,
     socket
     |> assign(:filter, filter)
     |> assign(
       :events,
       Filters.apply_filters(socket.assigns.all_events, filter, socket.assigns.selected_agent)
     )}
  end

  @impl true
  def handle_event("filter_change", params, socket) do
    {board_id, status, view} = filters(params, socket.assigns.boards)

    {:noreply, push_patch(socket, to: ~p"/agents?#{Filters.query(board_id, status, view)}")}
  end

  @impl true
  def handle_event("select_agent", %{"agent" => name, "owner" => owner_key}, socket) do
    identity = {name, owner_key}

    # Validate the click payload against the currently-rendered roster before
    # using it — never trust a raw phx-value as an identity (security).
    if known_agent_identity?(socket, identity) do
      previous = socket.assigns.selected_agent
      selected = Filters.toggle_agent(previous, identity)

      {:noreply,
       socket
       |> assign(:selected_agent, selected)
       |> Activity.refresh_cards([previous, identity])
       |> DataLoader.assign_agent_panel()
       |> tap(&emit_panel_opened/1)
       |> assign(
         :events,
         Filters.apply_filters(socket.assigns.all_events, socket.assigns.filter, selected)
       )
       |> DataLoader.assign_apps_view()}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("clear_agent_filter", _params, socket) do
    {:noreply,
     socket
     |> assign(:selected_agent, nil)
     |> Activity.refresh_cards([socket.assigns.selected_agent])
     |> assign(:agent_panel, nil)
     |> assign(:apps_view, nil)
     |> assign(
       :events,
       Filters.apply_filters(socket.assigns.all_events, socket.assigns.filter, nil)
     )}
  end

  @impl true
  def handle_event("toggle_detail_section", %{"section" => section}, socket)
      when section in @detail_sections do
    socket =
      assign(
        socket,
        :expanded_detail_sections,
        Filters.toggle_member(socket.assigns.expanded_detail_sections, section)
      )

    {:noreply, DataLoader.assign_apps_view(socket)}
  end

  # Ignore toggles for any key that is not a known live-panel section: the
  # payload is client-supplied, so an unrecognized section must not mutate
  # state (security).
  @impl true
  def handle_event("toggle_detail_section", _params, socket), do: {:noreply, socket}

  @impl true
  def handle_event(event, params, socket) when event in @release_events do
    ReleaseActions.handle_event(event, params, socket,
      panel_key: :agent_panel,
      reload: &load_agents_data/1,
      owner_board_ids: ReleaseActions.owner_board_ids(socket.assigns.boards)
    )
  end

  @impl true
  def handle_event(event, params, socket) when event in @comment_events,
    do: CommentActions.handle_event(event, params, socket, panel_key: :agent_panel)

  @impl true
  def handle_event("toggle_follow", params, socket),
    do: FollowActions.handle_event("toggle_follow", params, socket, panel_key: :agent_panel)

  @impl true
  def handle_event("toggle_older_idle", _params, socket),
    do: {:noreply, WallState.toggle_older_idle(socket)}

  # Any other event is ignored. A tab opened before W3183 can still send the
  # Reassign, Reprioritize and Undo events this page no longer handles; ignoring
  # them keeps the page alive instead of crashing it into a remount.
  @impl true
  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_info({:agent_activity, payload}, socket),
    do: {:noreply, Activity.apply_payload(socket, payload)}

  # The step itself arrives as `{:agent_activity, _}`; what the apps are shown
  # of it can only be read again.
  def handle_info({:agent_event, %{kind: :step}}, %{assigns: %{apps_view: nil}} = socket),
    do: {:noreply, socket}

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

  # Every other message on a board topic (task moves, edits) is ignored: the
  # agents topic already reports the changes this page shows.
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
        <%= if @view == :wall do %>
          <Wall.wall
            tiles={@streams.wall_tiles}
            empty?={@wall_tiles == []}
            idle_agents={@idle_agents}
            older_idle_agents={@older_idle_agents}
            older_idle_open?={@older_idle_open?}
            boards={@boards}
            board_id={@board_id}
            status={@status}
            connected_count={@connected_count}
            fleet_health={@fleet_health}
            between_tasks_count={@between_tasks_count}
            stats={@stats}
            latest_activity={@latest_activity}
          />
        <% else %>
          <AgentsHeader.header
            stats={@stats}
            fleet_health={@fleet_health}
            between_tasks={@between_tasks_count}
            event_count_24h={@event_count_24h}
            boards={@boards}
            board_id={@board_id}
            status={@status}
            view={@view}
          />

          <div data-agents-second-tier class="flex-1 min-h-0 flex flex-col">
            <LiveIndicator.live_indicator connected_count={@connected_count} />

            <div data-agents-panes class="flex-1 min-h-0 flex flex-col md:flex-row">
              <Roster.roster
                agents={@streams.roster}
                empty?={@agents == []}
                unmatched_status={Filters.unmatched_status(@agents, @status)}
                selected_agent={@selected_agent}
                goal_targets={@goal_targets}
              />

              <div class="flex-1 min-w-0 min-h-0 flex flex-col" style="padding: 16px;">
                <Roster.selected_agent_filter selected_agent={@selected_agent} />

                <div :if={@agent_panel} style="margin-bottom: 16px;">
                  <LiveAgentPanel.live_agent_panel
                    panel={@agent_panel}
                    show_live_link
                    expanded_sections={@expanded_detail_sections}
                    on_toggle="toggle_detail_section"
                    apps_view={@apps_view}
                    owner_board_ids={ReleaseActions.owner_board_ids(@boards)}
                  />
                </div>

                <AgentActivityFeed.feed
                  events={@events}
                  filter={@filter}
                  timezone={@timezone}
                  goal_targets={@goal_targets}
                  on_filter_change="filter_events"
                />
              </div>
            </div>
          </div>
        <% end %>
      </div>

      <:modals>
        <Actions.release_dialog :if={@release && @view != :wall} release={@release} />
        <%!-- Kept across a change of view, so browser back drops no draft unasked. --%>
        <Actions.comment_dialog :if={@comment} comment={@comment} current_scope={@current_scope} />
      </:modals>
    </Layouts.app>
    """
  end

  # Counts an inline panel the viewer opened; closing one, or a refresh of the
  # open one, is not counted. The full page (AgentsLive.Live) emits the same
  # event with its own :view.
  defp emit_panel_opened(%{assigns: %{agent_panel: nil}}), do: :ok

  defp emit_panel_opened(_socket) do
    Kanban.Telemetry.emit([:kanban, :agents_live, :panel_opened], %{count: 1}, %{view: :inline})
  end

  # Whether the {name, owner_key} identity is one of the agents currently in the
  # rendered roster. Dormant agents are not in it, and a subagent is rolled up
  # under its parent (W3171), so a select_agent for either is ignored. Guards select_agent against a forged or
  # stale phx-value before it becomes a selection/filter key.
  defp known_agent_identity?(socket, {name, owner_key}) do
    Enum.any?(
      socket.assigns.agents,
      &(&1.name == name and &1.owner_key == owner_key)
    )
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

  defp connected_count(socket) do
    if connected?(socket), do: AgentsPresence.count(), else: 0
  end
end
