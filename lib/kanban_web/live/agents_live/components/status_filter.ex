defmodule KanbanWeb.AgentsLive.Components.StatusFilter do
  @moduledoc """
  The status selector of `/agents`, beside the board selector in the form of
  `KanbanWeb.AgentsHeader`: every status, or one of
  `KanbanWeb.AgentsLive.Filters.statuses/0`. Each option carries the name the
  cards and the header counts use for that status. Pure, no DB access.
  """
  use KanbanWeb, :html

  alias KanbanWeb.AgentsLive.Filters
  alias KanbanWeb.SignalLight

  attr :status, :atom, default: nil, doc: "the chosen status, nil for every status"
  attr :style, :any, required: true, doc: "the style the form's selectors share"

  def status_filter(assigns) do
    ~H"""
    <select id="agents-filter-status" name="status" aria-label={gettext("Status")} style={@style}>
      <option value="" selected={is_nil(@status)}>{gettext("All statuses")}</option>
      <option :for={status <- Filters.statuses()} value={status} selected={@status == status}>
        {label(status)}
      </option>
    </select>
    """
  end

  @doc "The translated name of a status."
  @spec label(Filters.status()) :: String.t()
  def label(:failed_hook), do: gettext("Failed hook")
  def label(:between_tasks), do: gettext("Between tasks")
  def label(:waiting), do: gettext("Waiting")
  def label(:idle), do: gettext("Idle")
  def label(signal), do: SignalLight.state_label(signal)
end
