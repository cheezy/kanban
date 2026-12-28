defmodule KanbanWeb.AgentsLive.Live do
  @moduledoc """
  One agent's live view as a page of its own (Live Agent View design, sections
  5 and 7.5):

    * `/agents/live/:agent_key` (`:show`) renders `KanbanWeb.LiveAgentPanel`
      over `Kanban.Agents.LivePanel.build/3`;
    * `/agents/live/:agent_key/tasks/:task_id` (`:replay`) shows the steps,
      hooks and activity of a task the agent worked on before, from
      `Kanban.Agents.LivePanel.replay/4`.

  Both parameters come from the URL, so each is looked up through the viewer's
  scope. A malformed key, an agent the viewer cannot see and a task the agent
  never held all end the same way, at `/agents` with one flash, so the page
  never tells a missing agent from a hidden one.

  The static first render reads nothing and shows a loading line; the
  connected mount loads the page (D120), and only that mount emits
  `[:kanban, :agents_live, :panel_opened]`, once the page has something to
  show. Its one metadata key is the view, `:page` or `:replay`.

  The page listens for `{Kanban.Boards, :members_changed, board_id}` on the
  topic of every board the viewer can see, and then reads itself again through
  the scope. A viewer removed from the board leaves for `/agents` at once. An
  agent with no work left to show does not end a live view while the viewer
  still sees the board that changed.

  A live view (`:show`) also listens on the viewer's `Kanban.Boards.AccessSignal`
  topic (D533). A gain re-reads their boards and never ends the page. When they own
  other boards than before, as after they became an org-admin, the buttons follow
  without another read of the panel. A new board reads the panel again, debounced,
  since the agent may work there too. A gain that changes neither does nothing. A
  replay offers no action, so it does not listen.

  A live view also follows the `"agents:ID"` topic of those boards,
  and stops following a board the viewer loses. A step or hook outcome
  (`{:agent_activity, payload}`) is applied to the panel without a query, together with
  the others that arrive close to it (`KanbanWeb.AgentsLive.WaitingEvents`), as on
  `/agents`; any other `{:agent_event, _}` (a claim, a completion, a held task
  archived) reads the panel again, at most once per `@refresh_debounce_ms`. So does an edit
  that changes what the panel shows of a task or a goal, such as its title, which comes on
  the board's topic (`KanbanWeb.AgentsLive.ShownEdits`), and a changed column or an
  archive of old completed tasks, which name no task. Every 15 seconds a
  `:tick` (`KanbanWeb.AgentsLive.Tick`) moves the panel's light on, and reads at most the
  last signals the light needs, and the apps' view of an agent whose state changed while
  that section is open. A replay shows a past claim, follows neither and has no timer.

  A live view's task cards offer Release task (`ReleaseActions`) and Comment
  on task (`CommentActions`), and its header Follow (`FollowActions`); a replay
  offers none of them.

  Both pages open with a link back to `/agents`, above the content and there
  while it loads. The panel inside `/agents` has none, so it is not part of
  `KanbanWeb.LiveAgentPanel`.
  """
  use KanbanWeb, :live_view

  alias Kanban.Agents.LivePanel
  alias Kanban.Boards
  alias Kanban.Boards.AccessSignal
  alias Kanban.Tasks.Task
  alias KanbanWeb.AgentKey
  alias KanbanWeb.AgentsLive.AppsView
  alias KanbanWeb.AgentsLive.CommentActions
  alias KanbanWeb.AgentsLive.DataLoader
  alias KanbanWeb.AgentsLive.FollowActions
  alias KanbanWeb.AgentsLive.ReleaseActions
  alias KanbanWeb.AgentsLive.ShownEdits
  alias KanbanWeb.AgentsLive.Tick
  alias KanbanWeb.AgentsLive.WaitingEvents
  alias KanbanWeb.LiveAgentPanel
  alias KanbanWeb.LiveAgentPanel.Actions

  @refresh_debounce_ms 250
  @release_events ~w(open_release cancel_release release_task)
  @comment_events ~w(open_comment keep_comment discard_comment)
  @comment_sources CommentActions.message_sources()

  @impl true
  def mount(params, _session, socket) do
    socket =
      assign(socket,
        page_title: page_title(socket.assigns.live_action),
        identity: nil,
        task_id: params["task_id"],
        content: nil,
        expanded_sections: MapSet.new(),
        apps_view: nil,
        release: nil,
        comment: nil,
        owner_board_ids: MapSet.new(),
        board_ids: MapSet.new(),
        visible_ids: MapSet.new(),
        refresh_scheduled?: false
      )
      |> assign(DataLoader.no_failures())

    if connected?(socket), do: {:ok, open(socket, params["agent_key"])}, else: {:ok, socket}
  end

  @impl true
  def handle_event("toggle_section", %{"section" => "apps"}, socket) do
    {:noreply, socket |> update(:expanded_sections, &toggle(&1, "apps")) |> load_apps_view()}
  end

  # The section is client-supplied, so an unknown one changes nothing.
  def handle_event("toggle_section", _params, socket), do: {:noreply, socket}

  # A replay offers no action, so a forged one is ignored.
  def handle_event(event, params, %{assigns: %{live_action: :show}} = socket)
      when event in @release_events do
    ReleaseActions.handle_event(event, params, socket,
      panel_key: :content,
      reload: &reload/1,
      owner_board_ids: socket.assigns.owner_board_ids
    )
  end

  def handle_event(event, params, %{assigns: %{live_action: :show}} = socket)
      when event in @comment_events,
      do: CommentActions.handle_event(event, params, socket, panel_key: :content)

  def handle_event("toggle_follow", params, %{assigns: %{live_action: :show}} = socket),
    do: FollowActions.handle_event("toggle_follow", params, socket, panel_key: :content)

  def handle_event(event, _params, socket)
      when event in @release_events or event in @comment_events or event == "toggle_follow",
      do: {:noreply, socket}

  @impl true
  def handle_info({Kanban.Boards, :members_changed, board_id}, socket) do
    socket = subscribe_boards(socket)

    case load(socket) do
      {:ok, socket} -> {:noreply, sync_dialogs(socket)}
      :not_found -> {:noreply, without_panel(socket, board_id)}
    end
  end

  # The ids are only a wake-up: what the viewer gained, if anything, is read.
  def handle_info({Kanban.Boards, :access_gained, _board_ids}, socket),
    do: {:noreply, socket |> subscribe_boards() |> show_gain(socket.assigns)}

  def handle_info({:agent_activity, payload}, %{assigns: %{live_action: :show}} = socket),
    do: {:noreply, WaitingEvents.add(socket, payload)}

  # Whether the viewer sees an event's board is asked now, not when the event came.
  def handle_info(:apply_events, %{assigns: %{content: %{} = panel}} = socket) do
    {payloads, socket} = WaitingEvents.take(socket)
    visible = Enum.filter(payloads, &follows?(socket, &1.board_id))
    {:noreply, assign(socket, content: LivePanel.apply_events(panel, visible))}
  end

  # The step itself arrives as `{:agent_activity, _}`; what the apps are shown
  # of it can only be read again. So with `:heard`: the tick reads the signals.
  def handle_info({:agent_event, %{kind: kind}}, %{assigns: %{apps_view: nil}} = socket)
      when kind in [:step, :heard],
      do: {:noreply, socket}

  def handle_info({:agent_event, _payload}, socket), do: {:noreply, schedule_refresh(socket)}

  # The panel names the agent's owner and the target of a goal, but no board.
  def handle_info({Kanban.Agents, event, _board_id}, socket)
      when event in [:owner_renamed, :target_changed],
      do: {:noreply, schedule_refresh(socket)}

  def handle_info(:tick, %{assigns: %{content: %{} = panel}} = socket),
    do: {:noreply, socket |> move_on(panel) |> Tick.schedule()}

  def handle_info(:refresh, socket),
    do: {:noreply, socket |> assign(refresh_scheduled?: false) |> reload()}

  # An ordinary edit sends no agent event, so it comes only on the board's topic (D538).
  def handle_info({Kanban.Tasks, _event, %Task{} = task}, socket),
    do: {:noreply, refresh_if_shown(socket, [task])}

  def handle_info({:task_updated, %Task{} = task}, socket),
    do: {:noreply, refresh_if_shown(socket, [task])}

  # The tasks of a bulk action, on the agents topic.
  def handle_info({:tasks_changed, tasks}, socket),
    do: {:noreply, refresh_if_shown(socket, tasks)}

  # Neither names a task: a renamed column may be the one a shown task is in, and the
  # archive of old completed tasks may hold one that Earlier today lists.
  def handle_info({source, event, _board_id}, %{assigns: %{live_action: :show}} = socket)
      when {source, event} in [
             {Kanban.Columns, :columns_changed},
             {Kanban.Tasks, :tasks_bulk_archived}
           ],
      do: {:noreply, schedule_refresh(socket)}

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
        <.link navigate={~p"/agents"} class="hover:underline">{gettext("Agents")}</.link>
        <span style="color: var(--ink-4);">/</span>
        <span style="color: var(--ink); font-weight: 500;">{@page_title}</span>
      </:breadcrumbs>

      <div
        id="agent-live-view"
        tabindex="-1"
        class="stride-screen outline-none"
        data-agent-live-view={@live_action}
        style="display: flex; flex-direction: column; gap: 16px; padding: 20px 24px;"
      >
        <.link
          navigate={~p"/agents"}
          data-agent-live-back
          aria-label={gettext("Back to Agents")}
          class={["hover:underline", Actions.focus_class()]}
          style="align-self: flex-start; font-size: 12px; color: var(--ink-2);"
        >
          <span aria-hidden="true">←</span> {gettext("Agents")}
        </.link>

        <h1 class={if @live_action == :show, do: "sr-only"} style={title_style()}>{@page_title}</h1>

        <p
          :if={@content == nil}
          data-agent-live-loading
          role="status"
          style="margin: 0; font-size: 12.5px; color: var(--ink-2);"
        >
          {gettext("Loading the agent's activity…")}
        </p>

        <LiveAgentPanel.live_agent_panel
          :if={@content != nil and @live_action == :show}
          panel={@content}
          tick={@tick_timer}
          expanded_sections={@expanded_sections}
          on_toggle="toggle_section"
          apps_view={@apps_view}
          owner_board_ids={@owner_board_ids}
        />

        <div
          :if={@content != nil and @live_action == :replay}
          data-agent-live-replay
          style="display: flex; flex-direction: column; gap: 16px; min-width: 0;"
        >
          <p
            data-agent-live-replay-agent
            style="margin: 0; font-size: 12.5px; color: var(--ink-2); overflow-wrap: anywhere;"
          >
            {gettext("Worked on by %{agent}", agent: elem(@identity, 0))}
          </p>
          <LiveAgentPanel.task_section card={@content} now={DateTime.utc_now()} level={2} />
        </div>
      </div>

      <:modals>
        <Actions.release_dialog :if={@release} release={@release} />
        <Actions.comment_dialog :if={@comment} comment={@comment} current_scope={@current_scope} />
      </:modals>
    </Layouts.app>
    """
  end

  # Subscribes before it reads, so an access change in between is not missed.
  defp open(socket, agent_key) do
    if socket.assigns.live_action == :show,
      do: AccessSignal.subscribe(socket.assigns.current_scope)

    with {:ok, identity} <- AgentKey.decode(agent_key),
         {:ok, socket} <- socket |> assign(identity: identity) |> subscribe_boards() |> load() do
      Kanban.Telemetry.emit([:kanban, :agents_live, :panel_opened], %{count: 1}, %{
        view: view(socket.assigns.live_action)
      })

      start_tick(socket)
    else
      _missing -> not_found(socket)
    end
  end

  defp move_on(socket, %{source: %{sets: sets}} = panel) do
    Tick.with_signals(socket, [sets], fn socket, signals ->
      content = LivePanel.refresh(panel, signals)
      socket = assign(socket, content: content)
      if state(content) == state(panel), do: socket, else: load_apps_view(socket)
    end)
  end

  # What the apps are shown of an agent that time alone can change.
  defp state(%{header: header}), do: Map.take(header, [:status, :stuck, :signal])

  defp start_tick(%{assigns: %{live_action: :show}} = socket), do: Tick.schedule(socket)
  defp start_tick(socket), do: socket

  defp load(%{assigns: assigns} = socket) do
    with {:ok, content} <- read(assigns.live_action, assigns) do
      {:ok, socket |> assign(content: content) |> DataLoader.load_worked() |> load_apps_view()}
    end
  end

  # Reads the page again, keeping what it shows when the database cannot answer.
  # An agent that has left the roster (its only task was archived, deleted or
  # moved away, or it went dormant) has no panel to read: the page stays, since
  # only a lost board ends it, and shows the agent without its tasks.
  defp reload(socket) do
    case load(socket) do
      {:ok, socket} -> socket
      :not_found -> socket |> not_working() |> load_apps_view()
    end
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] ->
      DataLoader.load_failed(socket, error)
  end

  defp not_working(socket),
    do: socket |> update(:content, &LivePanel.not_working/1) |> DataLoader.load_worked()

  defp read(:show, assigns),
    do: LivePanel.build(assigns.current_scope, assigns.identity, timezone: assigns.timezone)

  defp read(:replay, assigns) do
    LivePanel.replay(assigns.current_scope, assigns.identity, assigns.task_id,
      timezone: assigns.timezone
    )
  end

  # The apps' entry is read only while its section is open.
  defp load_apps_view(%{assigns: assigns} = socket) do
    if MapSet.member?(assigns.expanded_sections, AppsView.section()) do
      view = AppsView.load(assigns.current_scope, assigns.identity, timezone: assigns.timezone)
      assign(socket, apps_view: view)
    else
      assign(socket, apps_view: nil)
    end
  end

  # Follows the boards the viewer can see now; a board already followed is not
  # subscribed to twice. A lost board's topic is kept, as its messages only
  # make the page read itself again through the scope. That topic tells of a loss, so
  # after a new one the boards are read again: one lost before it was followed is then
  # not among them (D521).
  defp subscribe_boards(socket) do
    boards = Boards.list_boards(socket.assigns.current_scope.user)
    visible = MapSet.new(boards, & &1.id)
    followed = socket.assigns.board_ids

    socket =
      socket
      |> follow_boards(visible)
      |> follow_agents(visible)
      |> assign(owner_board_ids: ReleaseActions.owner_board_ids(boards))

    if MapSet.subset?(visible, followed), do: socket, else: subscribe_boards(socket)
  end

  # After a gain, with the assigns from before it. The panel holds no right, so only a
  # change of the boards themselves needs it read again.
  defp show_gain(%{assigns: assigns} = socket, before) do
    cond do
      not MapSet.equal?(assigns.visible_ids, before.visible_ids) ->
        socket |> sync_dialogs() |> schedule_refresh()

      not MapSet.equal?(assigns.owner_board_ids, before.owner_board_ids) ->
        sync_dialogs(socket)

      true ->
        socket
    end
  end

  # A replay's content is one card of the past, which follows nothing.
  defp refresh_if_shown(%{assigns: %{live_action: :show} = assigns} = socket, tasks) do
    if Enum.any?(tasks, &ShownEdits.on_panel?(assigns.content, &1, assigns.visible_ids)),
      do: schedule_refresh(socket),
      else: socket
  end

  defp refresh_if_shown(socket, _tasks), do: socket

  defp schedule_refresh(%{assigns: %{refresh_scheduled?: true}} = socket), do: socket

  defp schedule_refresh(socket) do
    Process.send_after(self(), :refresh, @refresh_debounce_ms)
    assign(socket, refresh_scheduled?: true)
  end

  defp follow_boards(%{assigns: %{board_ids: followed}} = socket, visible) do
    for id <- MapSet.difference(visible, followed),
        do: Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{id}")

    assign(socket, board_ids: MapSet.union(followed, visible))
  end

  # A lost board's agents topic is left, since its messages carry the event.
  defp follow_agents(%{assigns: %{live_action: :replay}} = socket, _visible), do: socket

  defp follow_agents(%{assigns: %{visible_ids: before}} = socket, visible) do
    for id <- MapSet.difference(before, visible),
        do: Phoenix.PubSub.unsubscribe(Kanban.PubSub, "agents:#{id}")

    for id <- MapSet.difference(visible, before),
        do: Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{id}")

    assign(socket, visible_ids: visible)
  end

  # An agent whose work has ended has no panel, which is no reason to leave (and
  # lose an open comment draft) when the change was to a board the viewer still
  # sees. A replay is of one past task, so not finding it ends the page.
  defp without_panel(%{assigns: %{live_action: :show}} = socket, board_id) do
    if follows?(socket, board_id), do: sync_dialogs(socket), else: not_found(socket)
  end

  defp without_panel(socket, _board_id), do: not_found(socket)

  defp sync_dialogs(socket),
    do: socket |> ReleaseActions.sync(socket.assigns.owner_board_ids) |> CommentActions.sync()

  defp follows?(socket, board_id), do: MapSet.member?(socket.assigns.visible_ids, board_id)

  # One flash for every reason, so it does not say which.
  defp not_found(socket) do
    socket
    |> put_flash(:error, gettext("Agent activity not found"))
    |> push_navigate(to: ~p"/agents")
  end

  defp toggle(sections, section) do
    if MapSet.member?(sections, section),
      do: MapSet.delete(sections, section),
      else: MapSet.put(sections, section)
  end

  defp page_title(:show), do: gettext("Live agent view")
  defp page_title(:replay), do: gettext("Earlier task")

  defp view(:show), do: :page
  defp view(:replay), do: :replay

  defp title_style,
    do:
      "margin: 0; font-size: 18px; font-weight: 600; letter-spacing: -0.01em; color: var(--ink);"
end
