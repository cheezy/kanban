defmodule KanbanWeb.WallOpener do
  @moduledoc """
  What selecting an agent on the wall (`/agents`) does: the two controls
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

  A tile that needs the user has `action/1` as well, a labelled link and button with
  the same rule and the same two targets. It comes after the controls that cover the
  tile, so it lies over them. Its button never closes the panel: while the panel is
  open it moves the focus there. Each names its task to a screen reader.

  One tile is selected at a time. The other tiles of an agent whose panel is open
  are not: selecting one of them moves the mark there and leaves the panel open.

  The link carries only the URL-safe key of `KanbanWeb.AgentKey`. The button sends
  the agent's name and owner key and the DOM id of the tile, which
  `KanbanWeb.AgentsLive.PanelSelection` checks against the page.
  """
  use KanbanWeb, :html

  alias KanbanWeb.AgentKey
  alias KanbanWeb.LiveAgentPanel.Actions

  attr :id, :string, required: true, doc: "the DOM id of what they cover"
  attr :name, :string, required: true, doc: "the agent's name"
  attr :owner_key, :string, required: true
  attr :selected?, :boolean, required: true, doc: "whether it is what opened the panel"
  attr :describedby, :string, required: true, doc: "the DOM id of the text they cover"
  attr :title, :string, default: nil, doc: "the tooltip, since they cover any other"
  attr :task, :string, default: nil, doc: "the identifier of the task they stand for"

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
      <span class="sr-only">{named(gettext("Open details of %{agent}", agent: @name), @task)}</span>
    </.link>
    <button
      type="button"
      id={"#{@id}-panel"}
      data-wall-open-panel
      data-wall-opener={@key}
      phx-click={
        JS.push_focus()
        |> JS.push("select_agent", value: %{agent: @name, owner: @owner_key, tile: @id})
      }
      aria-expanded={to_string(@selected?)}
      aria-controls={@selected? && panel_id({@name, @owner_key})}
      aria-describedby={@describedby}
      title={@title}
      class={[control_class(), "hidden cursor-pointer @min-[1040px]/wall:block"]}
    >
      <span class="sr-only">{named(gettext("Show live panel of %{agent}", agent: @name), @task)}</span>
    </button>
    """
  end

  defp named(text, nil), do: text
  defp named(text, task), do: "#{text}, #{task}"

  attr :id, :string, required: true, doc: "the DOM id of the tile"
  attr :name, :string, required: true, doc: "the agent's name"
  attr :owner_key, :string, required: true
  attr :selected?, :boolean, required: true, doc: "whether it is what opened the panel"
  attr :task, :string, required: true, doc: "the task's identifier"
  attr :label, :string, required: true

  @doc "The labelled button of a tile that needs the user, a link where no panel fits."
  def action(assigns) do
    ~H"""
    <%!-- The button's own style sets a display, so the elements around it are hidden. --%>
    <span class="inline-flex @min-[1040px]/wall:hidden">
      <.link
        navigate={~p"/agents/live/#{AgentKey.encode({@name, @owner_key})}"}
        id={"#{@id}-action-page"}
        data-wall-action="page"
        class={action_class()}
        style={Actions.button_style()}
      >
        <.action_label label={@label} task={@task} />
      </.link>
    </span>
    <span class="hidden @min-[1040px]/wall:inline-flex">
      <button
        type="button"
        id={"#{@id}-action-panel"}
        data-wall-action="panel"
        phx-click={open_panel({@name, @owner_key}, @id, @selected?)}
        class={[action_class(), "cursor-pointer"]}
        style={Actions.button_style()}
      >
        <.action_label label={@label} task={@task} />
      </button>
    </span>
    """
  end

  attr :label, :string, required: true
  attr :task, :string, required: true

  @doc "The text of a tile's button: what it does and, for a screen reader, for which task."
  def action_label(assigns) do
    ~H"""
    <span>{@label} <span class="sr-only">{@task}</span></span>
    """
  end

  @doc "Puts a tile's button over the controls that cover the tile."
  @spec action_class() :: String.t()
  def action_class, do: "relative " <> Actions.focus_class()

  # The focus moves to a panel that is open. One that is not takes it as it opens.
  defp open_panel({name, owner_key} = identity, tile, false) do
    value = %{agent: name, owner: owner_key, tile: tile, open: true}
    identity |> open_panel(tile, true) |> JS.push("select_agent", value: value)
  end

  defp open_panel(identity, _tile, true),
    do: JS.push_focus() |> focus_in_place("#" <> panel_id(identity))

  @doc """
  Moves the focus to `to`, or to the element of the command when it is nil, without
  scrolling the page to it as `JS.focus/2` does (`assets/js/focus_in_place.js`).
  """
  @spec focus_in_place(JS.t(), String.t() | nil) :: JS.t()
  def focus_in_place(js \\ %JS{}, to \\ nil),
    do: JS.dispatch(js, "stride:focus-in-place", to: to)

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
