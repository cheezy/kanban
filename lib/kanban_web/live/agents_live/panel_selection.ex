defmodule KanbanWeb.AgentsLive.PanelSelection do
  @moduledoc """
  Which agent's live panel is open on `KanbanWeb.AgentsLive`, for the roster and
  the wall alike.

  The agent of a click is client-supplied, so `select/2` takes only one the page
  lists. The wall also lists the older idle agents it folds away, which the roster
  leaves out. Selecting the open agent again closes its panel, unless the event asks
  to `open` it, as the button of a tile that needs the user does.

  The selection is an assign, so a tick, a broadcast and a change of status leave
  it. `load/2` moves the wall's panel on with a load.
  """

  import Phoenix.Component, only: [assign: 2, assign: 3]

  alias Kanban.Agents.LivePanel
  alias Kanban.Agents.LiveRoster
  alias KanbanWeb.AgentsLive.Activity
  alias KanbanWeb.AgentsLive.DataLoader
  alias KanbanWeb.AgentsLive.Filters
  alias KanbanWeb.AgentsLive.WallState
  alias Phoenix.LiveView.Socket

  @doc "The socket after a `select_agent` event with `params`."
  @spec select(Socket.t(), map()) :: Socket.t()
  def select(socket, %{"agent" => name, "owner" => owner_key} = params) do
    identity = {name, owner_key}

    cond do
      not on_page?(socket.assigns, identity) -> socket
      params["open"] == true and socket.assigns.selected_agent == identity -> socket
      true -> toggle(socket, identity)
    end
  end

  def select(socket, _params), do: socket

  defp toggle(socket, identity) do
    socket
    |> show(Filters.toggle_agent(socket.assigns.selected_agent, identity))
    |> tap(&emit_opened/1)
  end

  @doc "The socket with no agent selected and no panel."
  @spec close(Socket.t()) :: Socket.t()
  def close(socket), do: show(socket, nil)

  @doc """
  The wall's panel read again from the `task_sets` of a load, which costs no query
  while none is open.

  An agent that has left the page, because its last task was taken away or its
  session ended, keeps its panel, without the task, as on its own page. One whose
  tasks are on a board the wall no longer shows, lost or filtered out, has its panel
  closed. A panel with no task names no board, so
  `DataLoader.drop_released_panel/1` takes it off before this runs.
  """
  @spec load(Socket.t(), LiveRoster.sets()) :: Socket.t()
  def load(%{assigns: %{agent_panel: before}} = socket, task_sets) do
    socket = DataLoader.assign_agent_panel(socket, task_sets)

    cond do
      socket.assigns.agent_panel ->
        socket

      still_shown?(before, socket.assigns) ->
        assign(socket, agent_panel: LivePanel.not_working(before))

      true ->
        assign(socket, selected_agent: nil)
    end
  end

  defp still_shown?(%{cards: cards}, assigns),
    do: Enum.all?(cards, &shown_board?(&1.task.board_id, assigns))

  defp still_shown?(nil, _assigns), do: false

  defp shown_board?(id, %{board_id: nil, boards: boards}), do: Enum.any?(boards, &(&1.id == id))
  defp shown_board?(id, %{board_id: board_id}), do: id == board_id

  defp on_page?(assigns, identity),
    do: assigns |> listed() |> Enum.any?(&(Filters.identity(&1) == identity))

  defp listed(%{view: :wall, agents: agents, older_idle_agents: older}), do: agents ++ older
  defp listed(%{agents: agents}), do: agents

  defp show(%{assigns: %{selected_agent: previous}} = socket, selected) do
    socket
    |> assign(:selected_agent, selected)
    |> DataLoader.assign_agent_panel()
    |> show_selection([previous, selected])
  end

  # An agent that left between the last load and the click has no panel to open.
  defp show_selection(%{assigns: %{view: :wall, agent_panel: nil}} = socket, changed),
    do: socket |> assign(:selected_agent, nil) |> WallState.refresh_tiles(changed)

  defp show_selection(%{assigns: %{view: :wall}} = socket, changed),
    do: WallState.refresh_tiles(socket, changed)

  defp show_selection(%{assigns: assigns} = socket, changed) do
    events = Filters.apply_filters(assigns.all_events, assigns.filter, assigns.selected_agent)

    socket
    |> Activity.refresh_cards(changed)
    |> assign(:events, events)
    |> DataLoader.assign_apps_view()
  end

  # Counts a panel the viewer opened beside the agents; closing one, or a refresh
  # of the open one, is not counted. The full page (AgentsLive.Live) emits the same
  # event with its own :view.
  defp emit_opened(%{assigns: %{agent_panel: nil}}), do: :ok

  defp emit_opened(_socket) do
    Kanban.Telemetry.emit([:kanban, :agents_live, :panel_opened], %{count: 1}, %{view: :inline})
  end
end
