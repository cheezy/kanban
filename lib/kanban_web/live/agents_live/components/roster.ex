defmodule KanbanWeb.AgentsLive.Components.Roster do
  @moduledoc """
  The agent-roster markup on `KanbanWeb.AgentsLive`: the left-hand roster
  aside (the agents `Kanban.Agents.displayed_roster/1` keeps, and the
  empty-state line) and the "Filtering by <agent>" chip shown above the
  activity feed while a roster agent is selected. Dormant agents are not
  shown, and a subagent's work is shown under its parent agent (W3171).

  Split out of `KanbanWeb.AgentsLive` to keep it under the module-size
  guideline in `AGENTS.md`. Chosen as the seam because it was the largest
  stretch of the LiveView's template and is entirely presentational: it reads
  the roster/selection assigns the LiveView passes in and renders, pushing the
  `select_agent` and `clear_agent_filter` events to the
  LiveView, which keeps the `handle_event/3` clauses and the selection state.
  The helpers here (the roster card's target annotation and the selected
  agent's display name) are used only by this markup, and
  `selected_outcome_entry/3` hands the detail panel the selected agent's
  current hook outcome. Pure, no DB access.
  """
  use KanbanWeb, :html

  alias KanbanWeb.AgentRosterCard

  attr :agents, :list, required: true
  attr :selected_agent, :any, required: true

  attr :goal_targets, :map,
    required: true,
    doc:
      "goal id => %{goal: %{id, title}, target: %{id, name}}, from Kanban.Targets.goal_targets/2"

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
        :if={@agents == []}
        data-agents-roster-empty
        style={[
          "margin: 0; padding: 16px; text-align: center;",
          "font-size: 12px; font-style: italic;",
          "color: var(--ink-3);"
        ]}
      >
        {gettext("No agents have activity yet.")}
      </p>
      <AgentRosterCard.card
        :for={agent <- @agents}
        agent={agent}
        annotation={annotation(@goal_targets, agent)}
        on_select="select_agent"
        selected?={{agent.name, agent.owner_key} == @selected_agent}
      />
    </aside>
    """
  end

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

  @doc """
  The selected agent's `current_tasks` entry for the task the detail panel
  shows as its current work, so the panel can show the same last hook
  outcome as the roster card (W3279). Read from the roster's `agents`, which
  refresh on every agents broadcast. Nil when no agent is selected, the
  panel shows no current task, or the roster has no entry for it.
  """
  @spec selected_outcome_entry([map()], {String.t(), String.t()} | nil, map() | nil) ::
          map() | nil
  def selected_outcome_entry(agents, {name, owner_key}, %{current_task: %{identifier: id}}) do
    agents
    |> Enum.find(&(Map.get(&1, :name) == name and Map.get(&1, :owner_key) == owner_key))
    |> held_entry(id)
  end

  def selected_outcome_entry(_agents, _selected_agent, _detail), do: nil

  defp held_entry(nil, _identifier), do: nil

  defp held_entry(agent, identifier),
    do:
      agent |> Map.get(:current_tasks, []) |> Enum.find(&(Map.get(&1, :identifier) == identifier))

  # The human-readable agent name from a selected identity, for display.
  defp selected_agent_name({name, _owner_key}), do: name
end
