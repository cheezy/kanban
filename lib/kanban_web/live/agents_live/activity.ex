defmodule KanbanWeb.AgentsLive.Activity do
  @moduledoc """
  Moves `KanbanWeb.AgentsLive` on without a query, when an event arrives and as
  time passes.

  `apply_payload/2` applies one `{:agent_activity, payload}` broadcast
  (`Kanban.AgentActivity.ActivityPayload`): `KanbanWeb.AgentsLive.WallState` moves
  the tiles, the counts and the latest activity on, and the open panel follows
  through `Kanban.Agents.LivePanel.apply_events/2`.

  A payload is applied only when its board is one the page is subscribed to.
  One for a task the sets do not hold, such as a task claimed since the last
  load or one deleted since, moves no tile or count: the claim's own
  `{:agent_event, _}` reloads the page. Its event still joins the latest activity.
  So does a goal's `after_goal` outcome, for which `KanbanWeb.AgentsLive` reloads the
  page as well.

  `recompute/1` derives the whole page again on each tick, the counts of today
  included, so they start again at the viewer's midnight, and folds away an idle
  agent that has passed the page's limit
  (`KanbanWeb.AgentsLive.Filters.fold_idle/2`).
  """

  import Phoenix.Component, only: [assign: 3, update: 3]

  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.Agents.LivePanel
  alias KanbanWeb.AgentsLive.WallState
  alias Phoenix.LiveView.Socket

  @doc "The socket with `payload` applied, or unchanged when it is not for this page."
  @spec apply_payload(Socket.t(), ActivityPayload.t()) :: Socket.t()
  def apply_payload(%{assigns: assigns} = socket, payload) do
    if Enum.any?(assigns.boards, &(&1.id == payload.board_id)),
      do: socket |> WallState.apply_payload(payload) |> apply_to_panel(payload),
      else: socket
  end

  @doc """
  The socket with every tile, the counts and the open panel as they stand now. The
  selection stays, also when its tile leaves the filter.
  """
  @spec recompute(Socket.t()) :: Socket.t()
  def recompute(socket) do
    socket |> WallState.refresh() |> update(:agent_panel, &(&1 && LivePanel.refresh(&1)))
  end

  defp apply_to_panel(%{assigns: %{agent_panel: nil}} = socket, _payload), do: socket

  defp apply_to_panel(%{assigns: %{agent_panel: panel}} = socket, payload),
    do: assign(socket, :agent_panel, LivePanel.apply_events(panel, [payload]))
end
