defmodule KanbanWeb.WallOpener do
  @moduledoc """
  What selecting an agent on the wall (`/agents?view=wall`) does: the two controls
  that cover a tile (`KanbanWeb.WallTile`) or an idle agent
  (`KanbanWeb.AgentsLive.Components.IdleStrip`), of which one shows at a time.

    * A button, where the wall has room for its right column beside the tiles. It
      opens the agent's live panel there, and closes it again while it is open.
    * A link to `/agents/live/:agent_key`, the agent's own page, where it has not.

  CSS chooses by the width of the wall's own `@container/wall`
  (`KanbanWeb.AgentsLive.Components.Wall`), not of the window, whose side menu
  takes a part of it. The hidden control is out of the tab order and out of a
  screen reader's reach. Neither sets its `display` inline, which would win over
  the class that hides it.

  They lie over what they open, as siblings of its text, so no button is inside a
  link and the text is rendered once. The element around them has to be
  `position: relative`, and `describedby` names the text for a screen reader.

  The link carries only the URL-safe key of `KanbanWeb.AgentKey`. The button sends
  the agent's name and owner key, which `KanbanWeb.AgentsLive.PanelSelection`
  checks against the page.
  """
  use KanbanWeb, :html

  alias KanbanWeb.AgentKey

  attr :id, :string, required: true, doc: "the DOM id of what they cover"
  attr :name, :string, required: true, doc: "the agent's name"
  attr :owner_key, :string, required: true
  attr :selected?, :boolean, required: true, doc: "whether the agent's panel is open"
  attr :describedby, :string, required: true, doc: "the DOM id of the text they cover"
  attr :title, :string, default: nil, doc: "the tooltip, since they cover any other"

  def opener(assigns) do
    assigns = assign(assigns, :key, AgentKey.encode({assigns.name, assigns.owner_key}))

    ~H"""
    <.link
      navigate={~p"/agents/live/#{@key}"}
      id={"#{@id}-page"}
      data-wall-open-page
      data-wall-opener={@key}
      aria-describedby={@describedby}
      title={@title}
      class={[control_class(), "@min-[1040px]/wall:hidden"]}
    >
      <span class="sr-only">{gettext("Open details of %{agent}", agent: @name)}</span>
    </.link>
    <button
      type="button"
      id={"#{@id}-panel"}
      data-wall-open-panel
      data-wall-opener={@key}
      phx-click={
        JS.push_focus() |> JS.push("select_agent", value: %{agent: @name, owner: @owner_key})
      }
      aria-expanded={to_string(@selected?)}
      aria-controls={@selected? && panel_id({@name, @owner_key})}
      aria-describedby={@describedby}
      title={@title}
      class={[control_class(), "hidden cursor-pointer @min-[1040px]/wall:block"]}
    >
      <span class="sr-only">{gettext("Show live panel of %{agent}", agent: @name)}</span>
    </button>
    """
  end

  @doc "The DOM id of the wall's panel while it shows the agent `identity`."
  @spec panel_id({String.t(), String.t()}) :: String.t()
  def panel_id(identity), do: "wall-panel-" <> AgentKey.encode(identity)

  @doc "What marks the selected agent's tile or entry, beside its button's own state."
  @spec selected_style(boolean()) :: String.t()
  def selected_style(true),
    do: "border-color: var(--stride-violet); box-shadow: 0 0 0 1px var(--stride-violet);"

  def selected_style(false), do: ""

  defp control_class,
    do:
      "absolute inset-0 w-full h-full rounded-[10px] focus-visible:outline " <>
        "focus-visible:outline-2 focus-visible:outline-offset-2"
end
