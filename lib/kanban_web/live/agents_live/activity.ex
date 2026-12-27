defmodule KanbanWeb.AgentsLive.Activity do
  @moduledoc """
  Moves `KanbanWeb.AgentsLive` on, when an event arrives and as time passes, without
  reading the page again.

  `apply_payloads/2` applies the `{:agent_activity, payload}` broadcasts
  (`Kanban.AgentActivity.ActivityPayload`) that `KanbanWeb.AgentsLive.WaitingEvents`
  gathered, in one update: `KanbanWeb.AgentsLive.WallState` moves the tiles, the
  counts and the latest activity on, and the open panel follows through
  `Kanban.Agents.LivePanel.apply_events/2`. The page then shows what it would after
  applying them one at a time.

  A payload is applied only when its board is one the page is subscribed to now, so not
  when the viewer lost the board while the payload waited.
  One for a task the sets do not hold, such as a task claimed since the last
  load or one deleted since, moves no tile or count: the claim's own
  `{:agent_event, _}` reloads the page. Its event still joins the latest activity.
  So does a goal's `after_goal` outcome, for which `KanbanWeb.AgentsLive` reloads the
  page as well.

  `recompute/1` derives the whole page again on each tick, the counts of today
  included, so they start again at the viewer's midnight, and folds away an idle
  agent that has passed the page's limit
  (`KanbanWeb.AgentsLive.Filters.fold_idle/2`). All it reads is the last
  signals that are due (`KanbanWeb.AgentsLive.Tick.with_signals/3`).
  """

  import Phoenix.Component, only: [assign: 3, update: 3]

  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.Agents.LivePanel
  alias Kanban.Agents.LiveRoster
  alias KanbanWeb.AgentsLive.Tick
  alias KanbanWeb.AgentsLive.WallState
  alias Phoenix.LiveView.Socket

  @doc "The socket with those of `payloads` applied that are for this page, in their order."
  @spec apply_payloads(Socket.t(), [ActivityPayload.t()]) :: Socket.t()
  def apply_payloads(%{assigns: %{boards: boards}} = socket, payloads) do
    board_ids = Enum.map(boards, & &1.id)
    visible = Enum.filter(payloads, &(&1.board_id in board_ids))

    socket |> WallState.apply_payloads(visible) |> apply_to_panel(visible)
  end

  @doc """
  The socket with every tile, the counts and the open panel as they stand now. The
  selection stays, also when its tile leaves the filter.
  """
  @spec recompute(Socket.t()) :: Socket.t()
  def recompute(%{assigns: %{task_sets: sets, agent_panel: panel}} = socket) do
    Tick.with_signals(socket, [sets | panel_sets(panel)], fn socket, signals ->
      socket
      |> update(:task_sets, &LiveRoster.put_signals(&1, signals))
      |> WallState.refresh()
      |> update(:agent_panel, &(&1 && LivePanel.refresh(&1, signals)))
    end)
  end

  defp panel_sets(nil), do: []
  defp panel_sets(%{source: %{sets: sets}}), do: [sets]

  defp apply_to_panel(%{assigns: %{agent_panel: nil}} = socket, _payloads), do: socket

  defp apply_to_panel(%{assigns: %{agent_panel: panel}} = socket, payloads),
    do: assign(socket, :agent_panel, LivePanel.apply_events(panel, payloads))
end
