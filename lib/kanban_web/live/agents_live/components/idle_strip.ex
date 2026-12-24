defmodule KanbanWeb.AgentsLive.Components.IdleStrip do
  @moduledoc """
  The strip of idle agents below the cards of the wall at `/agents?view=wall`
  (Live Agent View design, section 8): how many there are, then each one's name,
  owner and last activity, the most recently active first.

  `KanbanWeb.AgentsLive.WallState` chooses the agents and
  `KanbanWeb.AgentsLive.Components.Wall` the statuses that show the strip. The
  order is the roster's (`Kanban.Agents.live_order/2`), where an agent with no
  activity time comes last. With no agent there is no strip.

  Its last line folds the older idle agents, the ones past
  `Kanban.Agents.idle_hours/0`: a button that says how many there are, and opens
  and closes a list of them with the same entries. The count in the heading leaves
  them out. With no older agent there is no such line, and with only older ones the
  strip is that line alone, without a heading.

  The controls of `KanbanWeb.WallOpener` cover an entry, as they do a tile, and the
  entry of the agent whose panel is open is marked. The entries share rows as they fit, and a name or an owner too long for its row
  wraps, so nothing is cut off on a phone. Both are text people or agents wrote,
  rendered through HEEx escaping only. Pure, no DB access.
  """
  use KanbanWeb, :html

  alias Kanban.Agents
  alias KanbanWeb.AgentKey
  alias KanbanWeb.AgentRosterCard
  alias KanbanWeb.AgentsLive.Filters
  alias KanbanWeb.WallOpener

  attr :agents, :list, required: true, doc: "the idle agents, as `Kanban.Agents.Agent`"
  attr :older, :list, default: [], doc: "the idle agents past the page's limit"
  attr :open?, :boolean, default: false, doc: "whether the list of the older ones is open"
  attr :selected_agent, :any, default: nil, doc: "the `{name, owner_key}` of the open panel"

  def idle_strip(assigns) do
    now = DateTime.utc_now()

    assigns =
      assign(assigns,
        agents: Agents.live_order(assigns.agents, now),
        older: Agents.live_order(assigns.older, now)
      )

    ~H"""
    <section
      :if={@agents != [] or @older != []}
      data-wall-idle
      aria-label={gettext("Idle")}
      class="stride-screen"
      style={[
        "display: flex; flex-wrap: wrap; align-items: flex-start; gap: 0 18px;",
        "padding: 4px 14px; font-size: 12px;",
        "background: var(--surface); border: 1px solid var(--line); border-radius: 10px;"
      ]}
    >
      <%!-- As tall as an entry, so it stays in line with the first row of them. --%>
      <h2
        :if={@agents != []}
        style={[
          "display: flex; align-items: center; min-height: 44px; margin: 0;",
          "font-family: var(--font-mono); font-size: 10.5px;",
          "font-weight: 400; text-transform: uppercase; letter-spacing: 0.04em;",
          "color: var(--ink-3);"
        ]}
      >
        {gettext("Idle")} · {length(@agents)}
      </h2>
      <.entries
        :if={@agents != []}
        data-wall-idle-recent
        agents={@agents}
        selected_agent={@selected_agent}
      />
      <div :if={@older != []} data-wall-idle-older style="flex: 1 1 100%; min-width: 0;">
        <button
          id="wall-idle-older-toggle"
          type="button"
          phx-click="toggle_older_idle"
          aria-expanded={to_string(@open?)}
          aria-controls={@open? && "wall-idle-older-list"}
          class="focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2"
          style={[
            "display: flex; align-items: center; gap: 6px; max-width: 100%; min-height: 44px;",
            "padding: 4px 0; border: 0; background: transparent; cursor: pointer;",
            "text-align: left; font-size: 12px; color: var(--ink-2);"
          ]}
        >
          <.icon
            name={if @open?, do: "hero-chevron-down", else: "hero-chevron-right"}
            class="size-3.5"
          />
          {ngettext(
            "Show %{count} not seen in %{hours} hours",
            "Show %{count} not seen in %{hours} hours",
            length(@older),
            hours: Agents.idle_hours()
          )}
        </button>
        <.entries
          :if={@open?}
          id="wall-idle-older-list"
          agents={@older}
          selected_agent={@selected_agent}
        />
      </div>
    </section>
    """
  end

  attr :agents, :list, required: true
  attr :selected_agent, :any, required: true
  attr :rest, :global

  defp entries(assigns) do
    ~H"""
    <ul
      style={[
        "display: flex; flex: 1 1 200px; flex-wrap: wrap; gap: 0; min-width: 0;",
        "list-style: none; margin: 0; padding: 0;"
      ]}
      {@rest}
    >
      <.entry
        :for={agent <- @agents}
        :key={Filters.identity(agent)}
        agent={agent}
        selected?={Filters.identity(agent) == @selected_agent}
      />
    </ul>
    """
  end

  attr :agent, :map, required: true
  attr :selected?, :boolean, required: true

  # The border is always there, so an entry keeps its place when it is selected.
  defp entry(assigns) do
    key = AgentKey.encode({assigns.agent.name, assigns.agent.owner_key})
    assigns = assign(assigns, :id, "wall-idle-#{key}")

    ~H"""
    <li
      id={@id}
      data-wall-idle-agent
      data-selected={to_string(@selected?)}
      style={[
        "position: relative; min-width: 0; max-width: 100%;",
        "padding: 0 8px; border: 1px solid transparent; border-radius: 10px;",
        WallOpener.selected_style(@selected?)
      ]}
    >
      <div
        id={"#{@id}-text"}
        style={[
          "display: flex; flex-wrap: wrap; align-items: center; align-content: center;",
          "gap: 0 5px; min-width: 44px; min-height: 44px; padding: 4px 0;",
          "overflow-wrap: anywhere; color: var(--ink);"
        ]}
      >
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
      </div>
      <WallOpener.opener
        id={@id}
        name={@agent.name}
        owner_key={@agent.owner_key}
        selected?={@selected?}
        describedby={"#{@id}-text"}
      />
    </li>
    """
  end
end
