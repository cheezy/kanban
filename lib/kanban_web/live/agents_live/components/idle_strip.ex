defmodule KanbanWeb.AgentsLive.Components.IdleStrip do
  @moduledoc """
  The strip of idle agents below the cards of the wall at `/agents?view=wall`
  (Live Agent View design, section 8): how many there are, then each one's name,
  owner and last activity, the most recently active first.

  `KanbanWeb.AgentsLive.WallState` chooses the agents and
  `KanbanWeb.AgentsLive.Components.Wall` the statuses that show the strip. The
  order is the roster's (`Kanban.Agents.live_order/2`), where an agent with no
  activity time comes last. With no agent there is no strip.

  An entry is one link to `/agents/live/:agent_key`, which opens the live agent
  panel in the same tab and carries only the key of `KanbanWeb.AgentKey`. The
  entries share rows as they fit, and a name or an owner too long for its row
  wraps, so nothing is cut off on a phone. Both are text people or agents wrote,
  rendered through HEEx escaping only. Pure, no DB access.
  """
  use KanbanWeb, :html

  alias Kanban.Agents
  alias KanbanWeb.AgentKey
  alias KanbanWeb.AgentRosterCard

  attr :agents, :list, required: true, doc: "the idle agents, as `Kanban.Agents.Agent`"

  def idle_strip(assigns) do
    assigns = assign(assigns, :agents, Agents.live_order(assigns.agents, DateTime.utc_now()))

    ~H"""
    <section
      :if={@agents != []}
      data-wall-idle
      aria-labelledby="wall-idle-title"
      class="stride-screen"
      style={[
        "display: flex; flex-wrap: wrap; align-items: flex-start; gap: 0 18px;",
        "padding: 4px 14px; font-size: 12px;",
        "background: var(--surface); border: 1px solid var(--line); border-radius: 10px;"
      ]}
    >
      <%!-- As tall as an entry, so it stays in line with the first row of them. --%>
      <h2
        id="wall-idle-title"
        style={[
          "display: flex; align-items: center; min-height: 44px; margin: 0;",
          "font-family: var(--font-mono); font-size: 10.5px;",
          "font-weight: 400; text-transform: uppercase; letter-spacing: 0.04em;",
          "color: var(--ink-3);"
        ]}
      >
        {gettext("Idle")} · {length(@agents)}
      </h2>
      <ul style={[
        "display: flex; flex: 1 1 200px; flex-wrap: wrap; gap: 0 18px; min-width: 0;",
        "list-style: none; margin: 0; padding: 0;"
      ]}>
        <.entry :for={agent <- @agents} :key={{agent.name, agent.owner_key}} agent={agent} />
      </ul>
    </section>
    """
  end

  attr :agent, :map, required: true

  defp entry(assigns) do
    ~H"""
    <li data-wall-idle-agent style="min-width: 0; max-width: 100%;">
      <.link
        navigate={~p"/agents/live/#{AgentKey.encode({@agent.name, @agent.owner_key})}"}
        id={"wall-idle-#{AgentKey.encode({@agent.name, @agent.owner_key})}"}
        class="focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2"
        style={[
          "display: flex; flex-wrap: wrap; align-items: center; align-content: center;",
          "gap: 0 5px; min-width: 44px; min-height: 44px; padding: 4px 0;",
          "overflow-wrap: anywhere; text-decoration: none; color: var(--ink);"
        ]}
      >
        <span class="sr-only">{gettext("Open live view of %{agent}", agent: @agent.name)}</span>
        <span data-wall-idle-name style="min-width: 0; font-weight: 500; color: var(--ink);">
          {@agent.name}
        </span>
        <span
          :if={owner = AgentRosterCard.owner_label(@agent.owner)}
          data-agent-owner
          style="min-width: 0; color: var(--ink-3);"
        >
          <span aria-hidden="true">·</span>
          <span class="sr-only">{gettext("Operator")}</span>
          {owner}
        </span>
        <span
          :if={@agent.last_active_at}
          data-wall-idle-last-active
          style="min-width: 0; color: var(--ink-3);"
        >
          <span aria-hidden="true">·</span>
          {gettext("Last active")}
          <.local_time value={@agent.last_active_at} style={:short_datetime} />
        </span>
      </.link>
    </li>
    """
  end
end
