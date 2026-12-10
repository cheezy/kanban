defmodule KanbanWeb.WaitingOnText do
  @moduledoc """
  The short "Waits on" line that explains an estimate a predecessor has moved
  (W3164), shared by `KanbanWeb.TargetProgressHeader` and
  `KanbanWeb.ProgramTargetRow` so the two surfaces read the same.

  It takes the resolved `t:Kanban.Targets.AppDependencies.waiting_on/0` the
  LiveView supplies and computes nothing: the name is already `nil` when the
  viewer cannot see the predecessor, and the line then names no target. The
  date goes through `KanbanWeb.LocalTime`.
  """
  use Gettext, backend: KanbanWeb.Gettext

  @doc """
  The line for a resolved waiting-on, or `nil` when there is nothing to
  explain: dependencies are off, nothing waits, or the predecessor has no
  estimate and so did not move the date.
  """
  @spec line(map() | nil, boolean()) :: String.t() | nil
  def line(%{estimate: %Date{} = estimate} = waiting_on, true) do
    date = KanbanWeb.LocalTime.format(estimate, :short_date)

    case Map.get(waiting_on, :name) do
      name when is_binary(name) ->
        gettext("Waits on %{name} (est. %{date})", name: name, date: date)

      _ ->
        gettext("Waits on another target (est. %{date})", date: date)
    end
  end

  def line(_waiting_on, _dependencies?), do: nil
end
