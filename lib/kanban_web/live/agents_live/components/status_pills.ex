defmodule KanbanWeb.AgentsLive.Components.StatusPills do
  @moduledoc """
  The status pills of `/agents`: All, then every status of
  `KanbanWeb.AgentsLive.Filters.statuses/0`, one chosen at a time. Each carries the
  name the tiles and the counts use for that status (`label/1`).

  Each pill is a button that patches the URL and keeps the board
  (`KanbanWeb.AgentsLive.Filters.query/2`). The chosen one has `aria-pressed`
  true and shows a check mark, so it does not stand out by colour alone. Below
  the `md` breakpoint a pill is at least 44 pixels high and wide, for touch.
  Pure, no DB access.
  """
  use KanbanWeb, :html

  alias KanbanWeb.AgentsLive.Filters
  alias KanbanWeb.SignalLight

  attr :board_id, :integer, default: nil, doc: "the chosen board, which every pill keeps"
  attr :status, :atom, default: nil, doc: "the chosen status, nil for All"

  def status_pills(assigns) do
    ~H"""
    <div
      id="agents-status-pills"
      role="group"
      aria-label={gettext("Status")}
      style="display: flex; flex-wrap: wrap; gap: 8px;"
    >
      <%!-- The ring names its colour: by default it takes the text's, which on
            the chosen pill is so near the page's that it would hardly show. --%>
      <button
        :for={status <- [nil | Filters.statuses()]}
        type="button"
        id={"agents-status-#{status || :all}"}
        aria-pressed={to_string(status == @status)}
        phx-click={JS.patch(~p"/agents?#{Filters.query(@board_id, status)}")}
        class={[
          "min-h-11 min-w-11 md:min-h-0 md:min-w-0 focus-visible:outline focus-visible:outline-2",
          "focus-visible:outline-offset-2 focus-visible:outline-[var(--ink)]"
        ]}
        style={[
          "display: inline-flex; align-items: center; justify-content: center; gap: 5px;",
          "padding: 5px 12px; border-radius: 999px; font-size: 12px; cursor: pointer;",
          if(status == @status,
            do:
              "font-weight: 600; background: var(--ink); color: var(--surface); border: 1px solid var(--ink);",
            else:
              "font-weight: 500; background: var(--surface); color: var(--ink-2); border: 1px solid var(--line-input);"
          )
        ]}
      >
        <.icon :if={status == @status} name="hero-check" class="w-3.5 h-3.5" />
        {label(status)}
      </button>
    </div>
    """
  end

  @doc "The translated name of a status, or of every status for nil."
  @spec label(Filters.status() | nil) :: String.t()
  def label(nil), do: gettext("All")
  def label(:failed_hook), do: gettext("Failed hook")
  def label(:between_tasks), do: gettext("Between tasks")
  def label(:waiting), do: gettext("Waiting")
  def label(:idle), do: gettext("Idle")
  def label(signal), do: SignalLight.state_label(signal)
end
