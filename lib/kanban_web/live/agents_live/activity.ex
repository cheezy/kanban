defmodule KanbanWeb.AgentsLive.Activity do
  @moduledoc """
  Moves `KanbanWeb.AgentsLive` on without a query, when an event arrives and as
  time passes.

  `apply_payload/2` applies one `{:agent_activity, payload}` broadcast
  (`Kanban.AgentActivity.ActivityPayload`): the event joins the sets the last load read
  (`Kanban.Agents.LiveRoster.apply_event/2`), the reporting agent's card is
  inserted into the roster stream again, and the open panel follows through
  `Kanban.Agents.LivePanel.apply_events/2`.

  A payload is applied only when its board is one the page is subscribed to.
  One for a task the sets do not hold, such as a task claimed since the last
  load or one deleted since, moves no card, tile or count: the claim's own
  `{:agent_event, _}` reloads the page. On the wall its event still joins the
  latest activity.

  `recompute/1` derives the whole page again on each tick, the counts of today
  included, so they start again at the viewer's midnight, and drops an idle agent
  that has passed the page's limit (`KanbanWeb.AgentsLive.Filters.fold_idle/2`).
  Both leave a card out
  of the stream while the status filter hides its agent; the header counts every
  agent either way. On the wall (`/agents?view=wall`) both go to
  `KanbanWeb.AgentsLive.WallState`, which moves the tiles and the counts on in the
  same way, and the open panel follows as on the roster.
  """

  import Phoenix.Component, only: [assign: 2, assign: 3, update: 3]
  import Phoenix.LiveView, only: [stream_delete: 3, stream_insert: 3, stream_insert: 4]

  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.Agents.LivePanel
  alias Kanban.Agents.LiveRoster
  alias KanbanWeb.AgentsLive.DataLoader
  alias KanbanWeb.AgentsLive.Filters
  alias KanbanWeb.AgentsLive.WallState
  alias Phoenix.LiveView.Socket

  @doc "The socket with `payload` applied, or unchanged when it is not for this page."
  @spec apply_payload(Socket.t(), ActivityPayload.t()) :: Socket.t()
  def apply_payload(%{assigns: assigns} = socket, payload) do
    if Enum.any?(assigns.boards, &(&1.id == payload.board_id)),
      do: socket |> apply_to_view(payload) |> apply_to_panel(payload),
      else: socket
  end

  defp apply_to_view(%{assigns: %{view: :wall}} = socket, payload),
    do: WallState.apply_payload(socket, payload)

  defp apply_to_view(socket, payload), do: apply_to_roster(socket, payload)

  @doc """
  The socket with every card, the header counts and the open panel as they
  stand now. The selection stays, also when its card leaves the filter.
  """
  @spec recompute(Socket.t()) :: Socket.t()
  def recompute(socket),
    do: socket |> recompute_view() |> update(:agent_panel, &(&1 && LivePanel.refresh(&1)))

  defp recompute_view(%{assigns: %{view: :wall}} = socket), do: WallState.refresh(socket)

  defp recompute_view(%{assigns: %{task_sets: sets, timezone: timezone} = assigns} = socket) do
    {agents, _older} =
      sets |> Filters.recompute_signals(timezone) |> Filters.fold_idle(DateTime.utc_now())

    socket
    |> assign(:agents, agents)
    |> assign(DataLoader.count_assigns(agents, assigns))
    |> DataLoader.stream_roster()
  end

  @doc """
  Inserts the cards of `identities` into the roster stream again, where they
  are. A stream item is rendered only when it is inserted, so a card whose
  selection changed needs this.
  """
  @spec refresh_cards(Socket.t(), [LivePanel.identity() | nil]) :: Socket.t()
  def refresh_cards(socket, identities) do
    socket.assigns.agents
    |> Filters.filter_agents(socket.assigns.status)
    |> Enum.filter(&(Filters.identity(&1) in identities))
    |> Enum.reduce(socket, &stream_insert(&2, :roster, &1))
  end

  defp apply_to_roster(%{assigns: %{task_sets: sets} = assigns} = socket, payload) do
    case LiveRoster.apply_event(sets, payload) do
      ^sets ->
        socket

      updated ->
        reporting = {payload.name, payload.owner_key}
        agents = Filters.recompute_agent(assigns.agents, updated, reporting, assigns.timezone)

        socket
        |> assign(:task_sets, updated)
        |> replace_agent(agents, shown_agent(agents, reporting))
    end
  end

  # The agent of `identity`, or nil while it is an older idle one: a task claimed
  # since the load reports under a name the sets do not hold it for yet.
  defp shown_agent(agents, identity) do
    {shown, _older} =
      agents
      |> Enum.filter(&(Filters.identity(&1) == identity))
      |> Filters.fold_idle(DateTime.utc_now())

    List.first(shown)
  end

  # The header counts the cards as they stand, so the two never disagree about
  # an agent whose card was not replaced. The card stays where it is unless the
  # event moves the agent in the live order, as a failed hook does.
  defp replace_agent(socket, _ordered, nil), do: socket

  defp replace_agent(%{assigns: %{agents: agents, status: status}} = socket, ordered, agent) do
    socket
    |> assign(:agents, ordered)
    |> assign(DataLoader.count_assigns(ordered, socket.assigns))
    |> place_card(agent, position(agents, status, agent), position(ordered, status, agent))
  end

  defp place_card(socket, _agent, nil, nil), do: socket
  defp place_card(socket, agent, _from, nil), do: stream_delete(socket, :roster, agent)

  defp place_card(socket, agent, at, at), do: stream_insert(socket, :roster, agent)

  defp place_card(socket, agent, _from, to),
    do: socket |> stream_delete(:roster, agent) |> stream_insert(:roster, agent, at: to)

  # Where the agent's card is in the stream, nil while the filter hides it.
  defp position(agents, status, agent) do
    agents
    |> Filters.filter_agents(status)
    |> Enum.find_index(&(Filters.identity(&1) == Filters.identity(agent)))
  end

  defp apply_to_panel(%{assigns: %{agent_panel: nil}} = socket, _payload), do: socket

  defp apply_to_panel(%{assigns: %{agent_panel: panel}} = socket, payload),
    do: assign(socket, :agent_panel, LivePanel.apply_events(panel, [payload]))
end
