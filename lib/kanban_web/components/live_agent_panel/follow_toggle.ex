defmodule KanbanWeb.LiveAgentPanel.FollowToggle do
  @moduledoc """
  The Follow toggle in the header of `KanbanWeb.LiveAgentPanel` (Live Agent
  View design, section 7.1), with the link to the notification preferences
  under it.

  Every viewer of the panel gets it. The word says the state, Follow or
  Following, and `aria-pressed` says it to a screen reader; the star only
  repeats it. It sends `toggle_follow` with the state asked for, not "the other
  one", so a click made on a page that shows an old state does what its label
  said. The throttle drops the second click of a double click, which could
  otherwise reach the button after it has turned into Following.
  `KanbanWeb.AgentsLive.FollowActions` handles the event and takes the agent
  from the page, never from the event.
  """
  use KanbanWeb, :html

  import KanbanWeb.LiveAgentPanel.Actions, only: [button_style: 0, focus_class: 0]

  attr :name, :string, required: true, doc: "the agent's name"
  attr :following, :boolean, required: true, doc: "whether the viewer follows the agent"

  def follow_toggle(assigns) do
    ~H"""
    <div
      data-live-panel-follow
      style="display: flex; flex-direction: column; align-items: flex-start; gap: 4px; min-width: 0;"
    >
      <button
        type="button"
        id="follow-agent-button"
        phx-click="toggle_follow"
        phx-value-follow={to_string(not @following)}
        phx-throttle="500"
        aria-pressed={to_string(@following)}
        aria-label={accessible_name(@following, @name)}
        class={["cursor-pointer", focus_class()]}
        style={[
          button_style(),
          "gap: 6px;",
          if(@following, do: "background: var(--surface-sunken);", else: "")
        ]}
      >
        <.icon name={if @following, do: "hero-star-solid", else: "hero-star"} class="w-4 h-4" />
        {if @following, do: gettext("Following"), else: gettext("Follow")}
      </button>
      <.link
        navigate={~p"/users/notifications"}
        data-live-panel-follow-preferences
        class={["underline", focus_class()]}
        style="font-size: 11.5px; color: var(--ink-2);"
      >
        {gettext("Choose how you hear about agents you follow")}
      </.link>
    </div>
    """
  end

  # Each name holds the visible word, so speech input finds the button by it.
  defp accessible_name(true, name), do: gettext("Following: %{agent}", agent: name)
  defp accessible_name(false, name), do: gettext("Follow: %{agent}", agent: name)
end
