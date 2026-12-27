defmodule KanbanWeb.AgentsLive.PanelSelection do
  @moduledoc """
  Which agent's live panel is open on `KanbanWeb.AgentsLive`.

  The agent of a click is client-supplied, so `select/2` takes only one the page
  lists, the older idle agents it folds away included. Selecting the open agent again
  closes its panel, unless the event asks to `open` it, as the button of a tile that
  needs the user does, or comes from another tile of that agent. That one moves the
  mark and leaves the panel open: an agent has one panel, and a tile for each task.

  The event names its tile, which `WallState.marked_tile/1` checks against the wall.

  The selection is an assign, so a tick, a broadcast and a change of status leave
  it. `load/2` moves the panel on with a load.
  """

  import Phoenix.Component, only: [assign: 2, assign: 3]

  alias Kanban.Agents.LivePanel
  alias Kanban.Agents.LiveRoster
  alias KanbanWeb.AgentsLive.DataLoader
  alias KanbanWeb.AgentsLive.Filters
  alias KanbanWeb.AgentsLive.NextLoad
  alias KanbanWeb.AgentsLive.WallState
  alias Phoenix.LiveView.Socket

  @doc "The socket after a `select_agent` event with `params`."
  @spec select(Socket.t(), map()) :: Socket.t()
  def select(%{assigns: assigns} = socket, %{"agent" => name, "owner" => owner_key} = params) do
    identity = {name, owner_key}

    cond do
      not on_page?(assigns, identity) -> socket
      assigns.selected_agent == identity -> select_open(socket, params)
      true -> open(socket, identity, params["tile"])
    end
  end

  def select(socket, _params), do: socket

  # The panel of the event's agent is open already.
  defp select_open(socket, params) do
    cond do
      other_tile?(socket.assigns, params["tile"]) -> mark(socket, params["tile"])
      params["open"] == true -> socket
      true -> close(socket)
    end
  end

  # Whether `tile` is a tile of the open agent that is not the marked one.
  defp other_tile?(assigns, tile),
    do: tile in WallState.selected_tiles(assigns) and tile != WallState.marked_tile(assigns)

  defp mark(%{assigns: %{selected_agent: identity}} = socket, tile),
    do: socket |> assign(:selected_tile, tile) |> WallState.refresh_tiles([identity])

  # A panel that cannot be read does not open: the page keeps what it shows, says so and
  # tries its load again (D522).
  defp open(socket, identity, tile) do
    socket
    |> assign(:selected_tile, tile)
    |> show(identity)
    |> tap(&emit_opened/1)
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] ->
      socket |> DataLoader.keep_last_data(error) |> try_again()
  end

  # A load that failed before has its retry waiting, which a click never puts off.
  defp try_again(%{assigns: %{load_failures: 0}} = socket),
    do: socket |> assign(:load_failures, 1) |> NextLoad.schedule()

  defp try_again(socket), do: socket

  @doc "The socket with no agent selected and no panel."
  @spec close(Socket.t()) :: Socket.t()
  def close(socket), do: show(socket, nil)

  @doc """
  The open panel read again from the `task_sets` of a load, which costs no query
  while none is open.

  An agent that has left the page, because its last task was taken away or its
  session ended, keeps its panel, without the task, as on its own page. One whose
  tasks are on a board the page no longer shows, lost or filtered out, has its panel
  closed. A panel with no task names no board, so after a change of the page's boards
  `DataLoader.load_agents_data/1` takes it off before this runs.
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

  @doc """
  The open panel with only what it holds of the boards `board_ids`, without a query. It
  closes when its agent is on none of them.
  """
  @spec keep_boards(Socket.t(), MapSet.t(integer())) :: Socket.t()
  def keep_boards(%{assigns: assigns} = socket, board_ids) do
    assign(socket, panel_on(assigns.agent_panel, assigns.selected_agent, board_ids))
  end

  defp panel_on(nil, _identity, _board_ids), do: [agent_panel: nil, selected_agent: nil]

  defp panel_on(%{source: source} = panel, identity, board_ids) do
    sets = LiveRoster.keep_boards(source.sets, board_ids)
    agents = LiveRoster.agents(sets, source.timezone)

    if Enum.any?(agents, &(Filters.identity(&1) == identity)),
      do: [agent_panel: LivePanel.refresh(%{panel | source: source_on(source, sets, board_ids)})],
      else: panel_on(nil, identity, board_ids)
  end

  # A task's goal can be on another board than the task, so its cards' goals go too.
  defp source_on(%{cards: cards} = source, sets, board_ids) do
    goals = Map.filter(cards.goals, fn {_id, %{goal: goal}} -> goal.board_id in board_ids end)
    %{source | sets: sets, cards: %{cards | goals: goals}}
  end

  defp still_shown?(%{cards: cards}, assigns),
    do: Enum.all?(cards, &shown_board?(&1.task.board_id, assigns))

  defp still_shown?(nil, _assigns), do: false

  defp shown_board?(id, %{board_id: nil, boards: boards}), do: Enum.any?(boards, &(&1.id == id))
  defp shown_board?(id, %{board_id: board_id}), do: id == board_id

  defp on_page?(%{agents: agents, older_idle_agents: older}, identity),
    do: Enum.any?(agents ++ older, &(Filters.identity(&1) == identity))

  defp show(%{assigns: %{selected_agent: previous}} = socket, selected) do
    socket
    |> assign(:selected_agent, selected)
    |> DataLoader.assign_agent_panel()
    |> drop_missing()
    |> WallState.refresh_tiles([previous, selected])
  end

  # An agent that left between the last load and the click has no panel to open.
  defp drop_missing(%{assigns: %{agent_panel: nil}} = socket),
    do: assign(socket, :selected_agent, nil)

  defp drop_missing(socket), do: socket

  # Counts a panel the viewer opened beside the agents; closing one, or a refresh
  # of the open one, is not counted. The full page (AgentsLive.Live) emits the same
  # event with its own :view.
  defp emit_opened(%{assigns: %{agent_panel: nil}}), do: :ok

  defp emit_opened(_socket) do
    Kanban.Telemetry.emit([:kanban, :agents_live, :panel_opened], %{count: 1}, %{view: :inline})
  end
end
