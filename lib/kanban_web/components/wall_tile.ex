defmodule KanbanWeb.WallTile do
  @moduledoc """
  One tile of the live wall (Live Agent View design, section 23, Phase 12,
  item 34; sections 5, 6, 8, 10, 15, 17 and 21), built from a tile of
  `Kanban.Agents.Wall`.

  A tile shows the agent and its owner (with the agent that ran it, for a
  subagent), the task's identifier and title, the step chip as the roster card
  shows it (`KanbanWeb.AgentStepChip`), the eight-step strip
  (`KanbanWeb.StepTracker`, strip variant), the last hook outcome with its
  failing command (`KanbanWeb.AgentHookOutcome`) and the signal light
  (`KanbanWeb.SignalLight`). Those pieces are rendered, never copied, so a tile
  agrees with the roster card and the live panel.

  The whole tile is one link to `/agents/live/:agent_key`, built with
  `KanbanWeb.AgentKey`, so selecting it opens the live agent panel in the same
  tab. The link carries only that URL-safe key, never a database id or a token.
  A long title is cut with an ellipsis by CSS only: the full title stays in the
  link's text and in its tooltip. Every agent-sent or user-written text (the
  names, the title, the failing command) is rendered through HEEx escaping,
  never `raw/1`. The component runs no query; `KanbanWeb.AgentsLive.Components.Wall` puts the tiles
  on `/agents?view=wall`.
  """
  use KanbanWeb, :html

  alias KanbanWeb.AgentHookOutcome
  alias KanbanWeb.AgentKey
  alias KanbanWeb.AgentStepChip
  alias KanbanWeb.SignalLight
  alias KanbanWeb.StepTracker

  @doc """
  Renders one wall tile.

  ## Attrs

    * `tile` - a tile of `Kanban.Agents.Wall`.
    * `now` - the time elapsed times are measured to; `nil` means
      `DateTime.utc_now/0` at render.
  """
  attr :tile, :map, required: true
  attr :now, :any, default: nil

  def tile(assigns) do
    ~H"""
    <.link
      navigate={~p"/agents/live/#{AgentKey.encode({@tile.name, @tile.owner_key})}"}
      id={"wall-tile-#{@tile.id}"}
      data-wall-tile
      data-signal={@tile.signal}
      data-column={@tile.column}
      title={@tile.title}
      class="stride-screen focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2"
      style={[
        "display: flex; flex-direction: column; gap: 8px;",
        "min-width: 44px; min-height: 44px; padding: 14px;",
        "border: 1px solid var(--line); border-radius: 10px;",
        "background: var(--surface); color: var(--ink); text-decoration: none;"
      ]}
    >
      <span class="sr-only">{gettext("Open live view of %{agent}", agent: @tile.name)}</span>

      <header style="display: flex; align-items: flex-start; gap: 10px;">
        <div style="flex: 1; min-width: 0;">
          <div data-wall-tile-name style={[name_style(), "color: var(--ink);"]}>
            {@tile.name}
          </div>
          <div :if={@tile.via} data-agent-via style={[note_style(), "color: var(--ink-3);"]}>
            {gettext("via %{name}", name: @tile.via)}
          </div>
          <div
            :if={@tile.owner_name}
            data-agent-owner
            style={[note_style(), "color: var(--ink-3);"]}
          >
            <span class="sr-only">{gettext("Operator")}</span>
            {@tile.owner_name}
          </div>
        </div>
        <SignalLight.signal_light state={@tile.signal} at={@tile.last_signal_at} now={@now} />
      </header>

      <div style="display: flex; flex-direction: column; gap: 4px; min-width: 0;">
        <div style="display: flex; flex-wrap: wrap; align-items: center; gap: 6px; min-width: 0;">
          <AgentStepChip.chip entry={@tile} now={@now} />
        </div>
        <p
          data-wall-tile-title
          style={[
            "margin: 0; font-size: 13px; font-weight: 500; color: var(--ink-2);",
            "white-space: nowrap; overflow: hidden; text-overflow: ellipsis;"
          ]}
        >
          {@tile.title}
        </p>
      </div>

      <StepTracker.step_tracker variant={:strip} steps={@tile.steps} now={@now} />

      <AgentHookOutcome.line entry={@tile} />
    </.link>
    """
  end

  defp name_style do
    "font-size: 13px; font-weight: 600; white-space: nowrap; overflow: hidden; " <>
      "text-overflow: ellipsis;"
  end

  defp note_style do
    "font-size: 11px; font-weight: 500; white-space: nowrap; overflow: hidden; " <>
      "text-overflow: ellipsis;"
  end
end
