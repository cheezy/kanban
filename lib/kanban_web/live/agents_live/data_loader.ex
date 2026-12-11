defmodule KanbanWeb.AgentsLive.DataLoader do
  @moduledoc """
  The data-load path for `KanbanWeb.AgentsLive`, extracted from the LiveView to
  keep it under the module-size guideline.

  Fetches the board-scoped task sets and the delivery rollup through
  `Kanban.Agents` / `Kanban.Targets.DeliveryRollup` (no Ecto in the LiveView),
  derives every task-dependent assign (roster, events, header stats, fleet
  health, drill-down, reassignable goal ids) and merges them onto the socket.
  The zero-DB placeholder used on the disconnected mount runs the same
  derivation on empty inputs, so both paths emit an identical set of assign
  keys. Keeps the narrow DB-error rescue that keeps last-good data (D125) and
  the single task fetch per load (W1734).

  The LiveView keeps the mount/event/info callbacks that call into this module,
  and passes `load_agents_data/1` to `KanbanWeb.AgentsLive.Interventions` as
  the reload that refreshes the page after a reassign, reprioritize or undo.
  """

  use Gettext, backend: KanbanWeb.Gettext

  import Phoenix.Component, only: [assign: 2]
  import Phoenix.LiveView, only: [put_flash: 3]

  alias Kanban.Agents
  alias Kanban.Agents.Rollup
  alias Kanban.FeatureFlags
  alias Kanban.Targets
  alias Kanban.Targets.AppDependencies
  alias Kanban.Targets.DeliveryRollup
  alias KanbanWeb.AgentsLive.AppsView
  alias KanbanWeb.AgentsLive.Filters
  alias KanbanWeb.AgentsLive.Interventions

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
    assign_agents_data(socket, {[], []}, empty_delivery_rollup(), no_dependencies())
  end

  # The dependency assigns with :target_dependencies off: the placeholder uses
  # it so the static mount stays zero-DB (no flag lookup).
  defp no_dependencies, do: %{dependencies?: false, waiting_on: %{}}

  # Behind :target_dependencies, checked with the current scope: the
  # predecessor that moved each at-risk target's estimate, resolved in one
  # batch and named only when the viewer can see it (W3164).
  defp dependency_assigns(scope, delivery_rollup) do
    case FeatureFlags.enabled?(scope, :target_dependencies) do
      true ->
        %{
          dependencies?: true,
          waiting_on: AppDependencies.resolve_waiting_on(scope, delivery_rollup.targets)
        }

      false ->
        no_dependencies()
    end
  end

  # The delivery rollup for a workspace with no accessible targets — the exact
  # shape DeliveryRollup.build/2 returns in that case (see its @type t()), used
  # by the disconnected placeholder without a DB round trip.
  defp empty_delivery_rollup, do: %{targets: [], unrolled_agents: [], agent_targets: %{}}

  @doc false
  def load_agents_data(socket) do
    scope = socket.assigns.current_scope

    try do
      {tasks, claims} = fetch_task_sets(socket, scope)
      # Build the delivery rollup once (board-scoped, no LiveView Ecto) and reuse
      # it for the at-risk explainer and the roster's risk-first ordering
      # (W1589). The card and feed target names come from goal_targets_for/3
      # instead, which needs no rollup (W3181).
      delivery_rollup = DeliveryRollup.build(scope, timezone: socket.assigns.timezone)

      socket
      |> assign_agents_data(
        {tasks, claims},
        delivery_rollup,
        dependency_assigns(scope, delivery_rollup)
      )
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

  # Derives every task-dependent assign from an already-fetched task set + rollup
  # and merges them onto the socket. Shared by the connected load
  # (load_agents_data/1, real data) and the disconnected placeholder
  # (assign_placeholder_data/1, empty data) so both paths emit an identical set
  # of assign keys.
  defp assign_agents_data(
         socket,
         {tasks, claims},
         delivery_rollup,
         dependencies
       ) do
    timezone = socket.assigns.timezone
    # The roster and the drill-down read the fetched tasks plus every live
    # claim (W3170), so an agent working a task outside the fetched set (past
    # the max_tasks cap) still shows as working. Events and header stats stay
    # on the fetched tasks.
    roster_tasks = Agents.merge_current_claims(tasks, claims)
    # Only the agents the page shows: subagents are rolled up under their
    # parent (W3171) and dormant agents left out before the fleet health and
    # the roster are built, so the two agree and a parent and its subagent
    # count as one agent. The dormant flag is derived in the context (W1222).
    agents =
      roster_tasks |> Agents.list_rolled_up_agents_from(timezone) |> Agents.displayed_roster()

    events = Agents.recent_activity_from(tasks, @recent_activity_limit)

    metrics = metric_assigns(tasks, agents, timezone)

    assigns =
      socket
      |> base_assigns(roster_tasks, agents, events, delivery_rollup)
      |> Map.merge(metrics)
      |> Map.merge(dependencies)
      |> Map.put(:delivery_rollup, delivery_rollup)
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

  # The two board-scoped reads every derivation shares, one query each (W1734):
  # the tasks, fetched unbounded in time and capped at max_tasks by
  # Agents.fetch_tasks/1, which drive the roster, events and header stats; and
  # the live claims (W3170), read with no time window and their own cap, so a
  # claim on an old task still reaches the roster. Only the board id reaches the fetch,
  # scoped through the current scope.
  defp fetch_task_sets(socket, scope) do
    board_id = socket.assigns.board_id

    tasks = Agents.fetch_tasks(scope: scope, board_id: board_id)

    claims = Agents.fetch_current_claims(scope: scope, board_id: board_id)

    {tasks, claims}
  end

  # The roster, event, and drill-down assigns derived from the shared task fetch.
  defp base_assigns(socket, tasks, agents, events, delivery_rollup) do
    %{
      # Order the roster risk-first: agents advancing a goal inside an at-risk
      # target float to the top, everything else keeps its recency order.
      agents: order_risk_first(agents, delivery_rollup.agent_targets),
      all_events: events,
      events: Filters.apply_filters(events, socket.assigns.filter, socket.assigns.selected_agent),
      # Recompute the open agent's drill-down so it refreshes on the same
      # PubSub debounce as the rest of the view; nil when nothing is selected.
      agent_detail: agent_detail_for(tasks, socket.assigns.selected_agent),
      event_count_24h: count_events_within_24h(events),
      # The subset of on-screen stalled goals the current user may reassign, so
      # the Reassign control renders only where can_intervene?/2 allows.
      # Computed once per rebuild so the template membership test is a cheap
      # MapSet lookup; the write path re-checks can_intervene?/2 on every id.
      reassignable_goal_ids:
        Interventions.reassignable_goal_ids(
          socket.assigns.current_scope,
          delivery_rollup.targets
        )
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
      fleet_health: Agents.fleet_health_from(agents)
    }
  end

  # Stable risk-first ordering: agents advancing a goal inside an at-risk target
  # sort ahead of the rest, and (because Enum.sort_by/3 is stable) each group
  # keeps the roster's recency order. Agents with no target stay in the second
  # group and still render — none are dropped.
  # The rollup keys targets by each identity the agents acted under, so a
  # subagent's annotations are rolled up to match the roster entry (W3171).
  defp order_risk_first(agents, agent_targets) do
    rolled_targets = Rollup.roll_up_keys(agent_targets)
    Enum.sort_by(agents, &if(on_at_risk?(&1, rolled_targets), do: 0, else: 1))
  end

  defp on_at_risk?(agent, agent_targets) do
    agent_targets
    |> Map.get({agent.name, agent.owner_key}, [])
    |> Enum.any?(&(&1.status == :at_risk))
  end

  # The drill-down for the selected agent, or nil when no agent is selected.
  # Reads from the shared task list already fetched in load_agents_data/1 (no
  # query in the LiveView).
  defp agent_detail_for(_tasks, nil), do: nil

  defp agent_detail_for(tasks, {_name, _owner_key} = identity),
    do: Agents.agent_detail_from(tasks, identity)

  # On a discrete select-agent click we don't have the shared task list in hand,
  # so fall back to the keyword API (a single fetch on the click path — not the
  # per-render hot path that load_agents_data/1 optimizes).
  @doc false
  def selected_agent_detail(_scope, nil), do: nil

  def selected_agent_detail(scope, {_name, _owner_key} = identity),
    do: Agents.agent_detail(identity, scope: scope)

  # The apps' view of the selected agent (W3175), loaded only while the
  # panel's "apps" section is expanded, so a collapsed section, or no
  # selection, costs no query. Called on every load (so a claim or a plan
  # change refreshes an open section), on selection changes and on the
  # section's toggle.
  @doc false
  def assign_apps_view(socket) do
    assign(socket, apps_view: apps_view_for(socket.assigns))
  end

  defp apps_view_for(%{selected_agent: {_name, _owner_key} = identity} = assigns) do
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
