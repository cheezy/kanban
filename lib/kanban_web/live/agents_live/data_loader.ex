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

  The roster is rendered from the `:roster` stream, reset on every load to the
  agents in the chosen status (`stream_roster/1`). The page keeps the list and the sets it came from (`agents`, `task_sets`) as
  well, for what needs the whole roster and so that
  `KanbanWeb.AgentsLive.Activity` can apply a broadcast event without a query.

  In wall mode (`KanbanWeb.AgentsLive.WallState`) a load derives only the tiles
  and the counts, and reads the latest activity and the tiles' delivery targets in
  one more query each. Both views take the counts from `count_assigns/2`, so for
  the same boards they show the same numbers.

  The LiveView keeps the mount/event/info callbacks that call into this module.
  """

  use Gettext, backend: KanbanWeb.Gettext

  import Phoenix.Component, only: [assign: 2]
  import Phoenix.LiveView, only: [put_flash: 3, stream: 4, stream_configure: 3]

  alias Kanban.Agents
  alias Kanban.Agents.LivePanel
  alias Kanban.Agents.LiveRoster
  alias Kanban.Agents.Metrics
  alias Kanban.Targets
  alias KanbanWeb.AgentKey
  alias KanbanWeb.AgentsLive.AppsView
  alias KanbanWeb.AgentsLive.Filters
  alias KanbanWeb.AgentsLive.WallState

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
    socket
    |> stream_configure(:roster, dom_id: &card_id/1)
    |> WallState.configure()
    |> assign_agents_data(LiveRoster.empty())
    |> WallState.stream_tiles()
    |> assign_agent_panel()
  end

  @doc false
  def load_agents_data(socket) do
    scope = socket.assigns.current_scope

    try do
      # No delivery rollup (W3183): the card and feed target names come from
      # goal_targets_for/3 (W3181) and the roster order from
      # Agents.live_order/2 (W3182).
      task_sets = LiveRoster.fetch(scope, socket.assigns.board_id)

      load_view(socket, task_sets)
    rescue
      error in [DBConnection.ConnectionError, Postgrex.Error] -> keep_last_data(socket, error)
    end
  end

  # The wall shows its counts and tiles, so it derives nothing else from the fetch.
  defp load_view(%{assigns: %{view: :wall}} = socket, task_sets),
    do: WallState.load(socket, task_sets)

  defp load_view(socket, task_sets) do
    socket
    |> assign_agents_data(task_sets)
    |> assign_agent_panel(task_sets)
    |> assign_apps_view()
  end

  @doc """
  Logs a failed reload and says so in a flash, keeping the last-good or
  placeholder assigns already on the socket.

  A transient DB failure (e.g. a statement timeout on a large history) must not
  crash the LiveView → "Something went wrong" → reconnect → remount → reload loop
  (D125). Callers rescue only DB connection and timeout errors; any other
  exception re-raises so genuine logic bugs are never masked.
  """
  def keep_last_data(socket, error) do
    Logger.error("[AgentsLive] load failed, keeping last-good data: " <> Exception.message(error))

    put_flash(
      socket,
      :error,
      gettext("Agent data could not be refreshed just now. Showing the last available data.")
    )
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
    # which an agent's own panel reads too), without the older idle ones.
    agents = shown_agents(task_sets, timezone)

    events = Agents.recent_activity_from(tasks, @recent_activity_limit)

    assigns =
      socket
      |> base_assigns(agents, events)
      |> Map.merge(count_assigns(agents, %{task_sets: task_sets, timezone: timezone}))
      |> Map.put(:task_sets, task_sets)
      |> Map.put(:goal_targets, goal_targets_for(socket.assigns.current_scope, agents, events))

    socket |> assign(assigns) |> stream_roster()
  end

  defp shown_agents(task_sets, timezone) do
    {shown, _older} =
      task_sets |> LiveRoster.agents(timezone) |> Filters.fold_idle(DateTime.utc_now())

    shown
  end

  @doc "Renders the view again: the page's agents (or their tiles) in the chosen status."
  def restream(%{assigns: %{view: :wall}} = socket), do: WallState.stream_tiles(socket)
  def restream(socket), do: stream_roster(socket)

  @doc "Renders the roster again: the page's agents in the chosen status, in order."
  def stream_roster(%{assigns: %{agents: agents, status: status}} = socket),
    do: stream(socket, :roster, Filters.filter_agents(agents, status), reset: true)

  defp card_id(agent), do: "agent-" <> AgentKey.encode({agent.name, agent.owner_key})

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

  @doc """
  The counts of the roster's header and of the wall's stat cards: the fleet
  health of `agents`, and the tasks created, claimed, completed and approved
  today in the viewer's timezone.

  Runs no query, so both views work the counts out again on a load, a broadcast
  and a tick. Give it every agent of the page, not those of the chosen status.
  `today` is the viewer's current day, read from the clock when it is nil.
  """
  @spec count_assigns(
          [Agents.Agent.t()],
          %{
            :task_sets => %{:tasks => [map()], optional(any()) => any()},
            :timezone => String.t(),
            optional(any()) => any()
          },
          Date.t() | nil
        ) :: %{fleet_health: map(), between_tasks_count: non_neg_integer(), stats: map()}
  def count_assigns(agents, assigns, today \\ nil) do
    %{task_sets: %{tasks: tasks}, timezone: timezone} = assigns

    %{
      stats: Agents.header_stats_from(tasks, timezone, today),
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
  # it. On the roster the selection itself stays, so the feed stays filtered, Clear
  # stays in reach, and the panel returns when the agent does; the wall ends it
  # (PanelSelection.load/2). A load passes the sets it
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
      :not_found -> released_panel(assigns[:agent_panel], assigns.selected_agent)
    end
  end

  # An agent whose only work was a task just released here has left the roster;
  # the page keeps the emptied panel while that agent stays selected.
  defp released_panel(%{released: true, header: header} = panel, {name, owner_key}) do
    if header.name == name and header.owner_key == owner_key, do: panel
  end

  defp released_panel(_panel, _identity), do: nil

  # The loss of a board, or a change of the board filter, ends what a release left
  # on the page, so the next load reads the panel through the viewer's scope alone.
  # So does a panel with no task: nothing in it says which boards it was read from.
  @doc false
  def drop_released_panel(%{assigns: %{agent_panel: %{released: true}}} = socket),
    do: assign(socket, agent_panel: nil)

  def drop_released_panel(%{assigns: %{agent_panel: %{cards: []}}} = socket),
    do: assign(socket, agent_panel: nil)

  def drop_released_panel(socket), do: socket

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
