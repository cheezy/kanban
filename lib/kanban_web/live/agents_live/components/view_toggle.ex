defmodule KanbanWeb.AgentsLive.Components.ViewToggle do
  @moduledoc """
  The Roster | Wall toggle of `/agents`, beside the board selector.

  Two links that patch the URL of the page it is on, each keeping the board and
  the status the page shows (`KanbanWeb.AgentsLive.Filters.query/3`), with
  `aria-current` on the active view. Pure, no DB access.
  """
  use KanbanWeb, :html

  alias KanbanWeb.AgentsLive.Filters

  attr :view, :atom, default: :roster, values: [:roster, :wall], doc: "the active view"
  attr :board_id, :integer, default: nil
  attr :status, :atom, default: nil

  def view_toggle(assigns) do
    ~H"""
    <nav
      id="agents-view-toggle"
      aria-label={gettext("Agents view")}
      style="display: inline-flex; border: 1px solid var(--line-input); border-radius: 5px; overflow: hidden;"
    >
      <.link
        :for={{view, label} <- [roster: gettext("Roster"), wall: gettext("Wall")]}
        patch={~p"/agents?#{Filters.query(@board_id, @status, view)}"}
        id={"agents-view-#{view}"}
        aria-current={if view == @view, do: "page"}
        class="focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2"
        style={[
          "display: inline-flex; align-items: center; min-height: 28px; padding: 4px 12px;",
          "font-size: 12px; font-weight: 500; text-decoration: none;",
          if(view == @view,
            do: "background: var(--ink); color: var(--surface);",
            else: "background: var(--surface); color: var(--ink-2);"
          )
        ]}
      >
        {label}
      </.link>
    </nav>
    """
  end
end
