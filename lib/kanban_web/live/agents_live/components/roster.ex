defmodule KanbanWeb.AgentsLive.Components.Roster do
  @moduledoc """
  The agent-roster markup on `KanbanWeb.AgentsLive`: the left-hand roster
  aside (the agents `KanbanWeb.AgentsLive.Filters.fold_idle/2` keeps, and the
  empty-state line, which names the status filter when only that hides them) and
  the "Filtering by <agent>" chip shown above the activity feed while a roster
  agent is selected. Dormant and older idle agents are not shown, and a
  subagent's work is shown under its parent agent (W3171).

  Split out of `KanbanWeb.AgentsLive` to keep it under the module-size
  guideline in `AGENTS.md`. Chosen as the seam because it was the largest
  stretch of the LiveView's template and is entirely presentational: it reads
  the roster/selection assigns the LiveView passes in and renders, pushing the
  `select_agent` and `clear_agent_filter` events to the
  LiveView, which keeps the `handle_event/3` clauses and the selection state.
  The helpers here (the roster card's target annotation and the selected
  agent's display name) are used only by this markup. Pure, no DB access.
  """
  use KanbanWeb, :html

  alias KanbanWeb.AgentRosterCard
  alias KanbanWeb.AgentsLive.Components.StatusFilter

  attr :agents, :any,
    required: true,
    doc: "the `:roster` stream; a card is rendered when its agent is inserted"

  attr :empty?, :boolean, required: true

  attr :unmatched_status, :atom,
    default: nil,
    doc: "the status filter no agent matches, nil when one does or there are no agents"

  attr :selected_agent, :any, required: true

  attr :goal_targets, :map,
    required: true,
    doc: "goal id => Kanban.Targets.goal_target(), from Kanban.Targets.goal_targets/2"

  def roster(assigns) do
    ~H"""
    <aside
      data-agents-roster
      class="w-full md:w-[380px] md:flex-shrink-0 md:overflow-y-auto"
      style={[
        "padding: 16px;",
        "border-right: 1px solid var(--line);",
        "background: var(--surface-2);",
        "display: flex; flex-direction: column; gap: 8px;"
      ]}
    >
      <p
        :if={@empty? or @unmatched_status}
        data-agents-roster-empty={@empty?}
        data-agents-roster-no-match={@unmatched_status}
        style={[
          "margin: 0; padding: 16px; text-align: center;",
          "font-size: 12px; font-style: italic;",
          "color: var(--ink-3);"
        ]}
      >
        {empty_text(@unmatched_status)}
      </p>
      <div
        id="agents-roster"
        phx-update="stream"
        style="display: flex; flex-direction: column; gap: 8px;"
      >
        <AgentRosterCard.card
          :for={{dom_id, agent} <- @agents}
          id={dom_id}
          agent={agent}
          annotation={annotation(@goal_targets, agent)}
          on_select="select_agent"
          selected?={{agent.name, agent.owner_key} == @selected_agent}
        />
      </div>
    </aside>
    """
  end

  defp empty_text(nil), do: gettext("No agents to show right now.")

  defp empty_text(status),
    do: gettext("No agent matches the status “%{status}”.", status: StatusFilter.label(status))

  attr :selected_agent, :any, required: true

  def selected_agent_filter(assigns) do
    ~H"""
    <div
      :if={@selected_agent}
      data-agent-filter-indicator
      data-selected-agent={selected_agent_name(@selected_agent)}
      style={[
        "display: inline-flex; align-items: center; gap: 8px;",
        "align-self: flex-start;",
        "margin-bottom: 12px; padding: 4px 4px 4px 12px;",
        "background: var(--stride-violet-soft);",
        "color: var(--stride-violet);",
        "border-radius: 999px;",
        "font-size: 12px; font-weight: 500;"
      ]}
    >
      <span>{gettext("Filtering by %{agent}", agent: selected_agent_name(@selected_agent))}</span>
      <button
        type="button"
        phx-click="clear_agent_filter"
        data-clear-agent-filter
        class="min-h-11 md:min-h-0 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2"
        style={[
          "display: inline-flex; align-items: center; gap: 4px;",
          "padding: 2px 9px;",
          "border: 1px solid var(--stride-violet); border-radius: 999px;",
          "background: transparent; color: var(--stride-violet);",
          "cursor: pointer; font-size: 11px; font-weight: 600; line-height: 1.4;"
        ]}
      >
        <span aria-hidden="true" style="display: inline-flex;">
          <.icon name="hero-x-mark" class="w-3 h-3" />
        </span>
        <span>{gettext("Clear")}</span>
      </button>
    </div>
    """
  end

  # The target+goal annotation a roster card renders: the delivery target of
  # the agent's current task's goal (W3181), or nil when the agent has no
  # current task, the task has no goal, or the goal names no target the viewer
  # can see.
  defp annotation(goal_targets, %{current_task: %{parent_id: goal_id}})
       when not is_nil(goal_id),
       do: Map.get(goal_targets, goal_id)

  defp annotation(_goal_targets, _agent), do: nil

  # The human-readable agent name from a selected identity, for display.
  defp selected_agent_name({name, _owner_key}), do: name
end
