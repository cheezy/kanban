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
  the scope. A viewer removed from the board leaves for `/agents` at once.
  """
  use KanbanWeb, :live_view

  alias Kanban.Agents.LivePanel
  alias Kanban.Boards
  alias KanbanWeb.AgentKey
  alias KanbanWeb.AgentsLive.AppsView
  alias KanbanWeb.LiveAgentPanel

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
        board_ids: MapSet.new()
      )

    if connected?(socket), do: {:ok, open(socket, params["agent_key"])}, else: {:ok, socket}
  end

  @impl true
  def handle_event("toggle_section", %{"section" => "apps"}, socket) do
    {:noreply, socket |> update(:expanded_sections, &toggle(&1, "apps")) |> load_apps_view()}
  end

  # The section is client-supplied, so an unknown one changes nothing.
  def handle_event("toggle_section", _params, socket), do: {:noreply, socket}

  @impl true
  def handle_info({Kanban.Boards, :members_changed, _board_id}, socket) do
    case socket |> subscribe_boards() |> load() do
      {:ok, socket} -> {:noreply, socket}
      :not_found -> {:noreply, not_found(socket)}
    end
  end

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
        class="stride-screen"
        data-agent-live-view={@live_action}
        style="display: flex; flex-direction: column; gap: 16px; padding: 20px 24px;"
      >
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
          expanded_sections={@expanded_sections}
          on_toggle="toggle_section"
          apps_view={@apps_view}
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
          <LiveAgentPanel.task_section card={@content} now={DateTime.utc_now()} />
        </div>
      </div>
    </Layouts.app>
    """
  end

  # Subscribes before it reads, so an access change in between is not missed.
  defp open(socket, agent_key) do
    with {:ok, identity} <- AgentKey.decode(agent_key),
         {:ok, socket} <- socket |> assign(identity: identity) |> subscribe_boards() |> load() do
      Kanban.Telemetry.emit([:kanban, :agents_live, :panel_opened], %{count: 1}, %{
        view: view(socket.assigns.live_action)
      })

      socket
    else
      _missing -> not_found(socket)
    end
  end

  defp load(%{assigns: assigns} = socket) do
    with {:ok, content} <- read(assigns.live_action, assigns) do
      {:ok, socket |> assign(content: content) |> load_apps_view()}
    end
  end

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
  # make the page read itself again through the scope.
  defp subscribe_boards(socket) do
    visible = socket.assigns.current_scope.user |> Boards.list_boards() |> MapSet.new(& &1.id)
    followed = socket.assigns.board_ids

    for id <- MapSet.difference(visible, followed) do
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{id}")
    end

    assign(socket, board_ids: MapSet.union(followed, visible))
  end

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
