defmodule KanbanWeb.AgentsLive.DataLoader do
  @moduledoc """
  The data-load path for `KanbanWeb.AgentsLive`, extracted from the LiveView to
  keep it under the module-size guideline.

  Fetches the board-scoped task sets through `Kanban.Agents.LiveRoster` (no
  Ecto in the LiveView), derives every task-dependent assign (roster, events, header
  stats, fleet health, each named goal's target) and merges them onto the
  socket, then loads the selected agent's live panel. It builds no delivery
  rollup: each target's status and its interventions are on the target page
  (W3183).
  The zero-DB placeholder used on the disconnected mount runs the same
  derivation on empty inputs, so both paths emit an identical set of assign
  keys. Keeps the narrow DB-error rescue that keeps last-good data (D125) and
  the single task fetch per load (W1734).

  The LiveView keeps the mount/event/info callbacks that call into this module.
  """

  use Gettext, backend: KanbanWeb.Gettext

  import Phoenix.Component, only: [assign: 2]
  import Phoenix.LiveView, only: [put_flash: 3]

  alias Kanban.Agents
  alias Kanban.Agents.LivePanel
  alias Kanban.Agents.LiveRoster
  alias Kanban.Agents.Metrics
  alias Kanban.Targets
  alias KanbanWeb.AgentsLive.AppsView
  alias KanbanWeb.AgentsLive.Filters

  require Logger

  @recent_activity_limit 200
  @event_window_hours 24

  # Zero-DB stand-in for the heavy load path, used on the disconnected mount so
  # the static first render is instant. Runs the same derivation helpers as the
  # connected load on empty inputs, so every assign key the connected path
  # produces exists here too (no nil-crash in the template) and the shell renders
  # the workspace empty state, replaced on connect by the real load.
  @doc false
  def assign_placeholder_data(socket) do
    socket |> assign_agents_data(LiveRoster.empty()) |> assign_agent_panel()
  end

  @doc false
  def load_agents_data(socket) do
    scope = socket.assigns.current_scope

    try do
      # No delivery rollup (W3183): the card and feed target names come from
      # goal_targets_for/3 (W3181) and the roster order from
      # Agents.live_order/2 (W3182).
      task_sets = LiveRoster.fetch(scope, socket.assigns.board_id)

      socket
      |> assign_agents_data(task_sets)
      |> assign_agent_panel(task_sets)
      |> assign_apps_view()
    rescue
      # Degrade gracefully on a transient DB failure (e.g. a statement timeout on
      # a large history) instead of letting the LiveView crash → "Something went
      # wrong" → reconnect → remount → reload loop (D125). Keep the last-good /
      # placeholder assigns already on the socket and log. The rescue is narrow —
      # only DB connection/timeout errors are caught; any other exception
      # re-raises so genuine logic bugs are never masked.
      error in [DBConnection.ConnectionError, Postgrex.Error] ->
        Logger.error(
          "[AgentsLive] load_agents_data failed, keeping last-good data: " <>
            Exception.message(error)
        )

        put_flash(
          socket,
          :error,
          gettext("Agent data could not be refreshed just now. Showing the last available data.")
        )
    end
  end

  # Derives every task-dependent assign from an already-fetched task set and
  # merges them onto the socket. Shared by the connected load
  # (load_agents_data/1, real data) and the disconnected placeholder
  # (assign_placeholder_data/1, empty data) so both paths emit an identical set
  # of assign keys.
  defp assign_agents_data(socket, %{tasks: tasks} = task_sets) do
    timezone = socket.assigns.timezone
    # The roster reads the fetched tasks plus every live claim (W3170); events
    # and header stats stay on the fetched tasks. Only the agents the page
    # shows, so the fleet health and the roster agree (Kanban.Agents.LiveRoster,
    # which an agent's own panel reads too).
    agents = LiveRoster.agents(task_sets, timezone)

    events = Agents.recent_activity_from(tasks, @recent_activity_limit)

    metrics = metric_assigns(tasks, agents, timezone)

    assigns =
      socket
      |> base_assigns(agents, events)
      |> Map.merge(metrics)
      |> Map.put(:goal_targets, goal_targets_for(socket.assigns.current_scope, agents, events))

    assign(socket, assigns)
  end

  # The delivery target of each goal a card or a feed row names (W3181): the
  # goal of every agent's current task and of every event's task, looked up in
  # one scoped query per load. Read from the unfiltered events so a filter tab
  # needs no reload; empty inputs (the placeholder) run no query.
  defp goal_targets_for(scope, agents, events) do
    task_goal_ids = Enum.map(agents, &current_goal_id/1)
    event_goal_ids = Enum.map(events, & &1.parent_id)

    goal_ids = (task_goal_ids ++ event_goal_ids) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    Targets.goal_targets(scope, goal_ids)
  end

  defp current_goal_id(%{current_task: %{parent_id: goal_id}}), do: goal_id
  defp current_goal_id(_agent), do: nil

  # The roster and event assigns derived from the shared task fetch.
  defp base_assigns(socket, agents, events) do
    %{
      # The live ordering (design section 6): the agents that need attention
      # first. The rule lives in the Agents context.
      agents: Agents.live_order(agents, DateTime.utc_now()),
      all_events: events,
      events: Filters.apply_filters(events, socket.assigns.filter, socket.assigns.selected_agent),
      event_count_24h: count_events_within_24h(events)
    }
  end

  # The fleet-level aggregate rollups, derived from the single shared task fetch
  # (and the roster built from it), grouped so load_agents_data/1 stays under the
  # complexity budget.
  defp metric_assigns(tasks, agents, timezone) do
    %{
      stats: Agents.header_stats_from(tasks, timezone),
      # Its :working is Agents.working_count_from/1 over the selected boards'
      # displayed roster: the same count the app's surfaces use (W3172).
      fleet_health: Agents.fleet_health_from(agents),
      # The between-tasks part of that :working, shown beside it as
      # "of which N between tasks" (W3259).
      between_tasks_count: Metrics.between_tasks_count_from(agents)
    }
  end

  # The selected agent's live panel (W3291), nil when no agent is selected or
  # the agent is not on the roster: it went dormant, or the board filter hides
  # it. The selection itself stays, so the feed stays filtered, Clear stays in
  # reach, and the panel returns when the agent does. A load passes the sets it
  # read, so the panel refreshes with the roster card and from the same read; a
  # selection reads them again.
  @doc false
  def assign_agent_panel(socket, task_sets \\ nil) do
    assign(socket, agent_panel: agent_panel_for(socket.assigns, task_sets))
  end

  defp agent_panel_for(%{selected_agent: nil}, _task_sets), do: nil

  defp agent_panel_for(%{current_scope: scope} = assigns, task_sets) do
    sets = task_sets || LiveRoster.fetch(scope, assigns.board_id)

    case LivePanel.build(scope, assigns.selected_agent, timezone: assigns.timezone, sets: sets) do
      {:ok, panel} -> panel
      :not_found -> nil
    end
  end

  # The apps' view of the selected agent (W3175), loaded only while the panel
  # is open with its "apps" section expanded, so a collapsed section, or no
  # panel, costs no query. Called on every load (so a claim or a plan change
  # refreshes an open section), on selection changes and on the section's
  # toggle, always after the panel is assigned.
  @doc false
  def assign_apps_view(socket) do
    assign(socket, apps_view: apps_view_for(socket.assigns))
  end

  defp apps_view_for(%{agent_panel: %{}, selected_agent: identity} = assigns) do
    case MapSet.member?(assigns.expanded_detail_sections, AppsView.section()) do
      true -> AppsView.load(assigns.current_scope, identity, timezone: assigns.timezone)
      false -> nil
    end
  end

  defp apps_view_for(_assigns), do: nil

  defp count_events_within_24h(events) do
    cutoff = DateTime.add(DateTime.utc_now(), -@event_window_hours, :hour)

    Enum.count(events, fn
      %{at: %DateTime{} = at} -> DateTime.compare(at, cutoff) != :lt
      _ -> false
    end)
  end
end
