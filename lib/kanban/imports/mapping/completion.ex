defmodule Kanban.Imports.Mapping.Completion do
  @moduledoc """
  When an issue that is done in Jira was completed
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 9.1).

  It is Jira's resolution date. Two cases are repaired, each with a message
  for the preview's warning:

    * with no resolution date it is the last changelog move into a
      *Done*-category status, else the last update, else the creation time;
    * when the issue was reopened after its resolution date and then closed
      again, the resolution date is from the earlier close, and the last move
      into Done is used. Without this the task would be completed before the
      work on it began.

  A move between two Done statuses is not a reopening. A status whose
  category is not known (`Kanban.Imports.Mapping.Changelog`) never counts as
  one that was left or entered.
  """

  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Changelog

  @done "done"

  @typedoc "The completion time, and what was used when it is not Jira's own."
  @type completed :: {:resolved, DateTime.t()} | {:repaired, DateTime.t(), String.t()}

  @doc "When `item` was completed under `mapping`, or nil when nothing says."
  @spec completed_at(Item.t(), Mapping.t()) :: completed() | nil
  def completed_at(%Item{resolved_at: %DateTime{} = resolved_at} = item, %Mapping{} = mapping) do
    case closed_again_at(item, mapping, resolved_at) do
      nil ->
        {:resolved, resolved_at}

      at ->
        {:repaired, at, "reopened after its resolution date, the last move to Done used"}
    end
  end

  def completed_at(%Item{} = item, %Mapping{} = mapping) do
    [
      {"last move to Done", last_done_at(item, mapping)},
      {"last update time", item.updated_at},
      {"creation time", item.created_at}
    ]
    |> Enum.find(fn {_source, at} -> is_struct(at, DateTime) end)
    |> repaired()
  end

  defp repaired(nil), do: nil
  defp repaired({source, at}), do: {:repaired, at, "no resolution date, the #{source} used"}

  defp last_done_at(item, mapping) do
    item
    |> status_moves()
    |> Enum.filter(&(Changelog.category(mapping, &1, :to) == @done))
    |> last_at()
  end

  # The time of the last close, when the issue was reopened after `resolved_at`
  # and closed after that.
  defp closed_again_at(item, mapping, resolved_at) do
    moves = status_moves(item)
    reopened_at = moves |> Enum.filter(&reopening?(&1, mapping, resolved_at)) |> last_at()
    closed_at = moves |> Enum.filter(&closing?(&1, mapping)) |> last_at()

    if reopened_at && closed_at && DateTime.after?(closed_at, reopened_at), do: closed_at
  end

  defp reopening?(move, mapping, resolved_at) do
    DateTime.after?(move.at, resolved_at) and
      Changelog.category(mapping, move, :from) == @done and
      Changelog.category(mapping, move, :to) not in [@done, nil]
  end

  defp closing?(move, mapping) do
    Changelog.category(mapping, move, :to) == @done and
      Changelog.category(mapping, move, :from) != @done
  end

  defp status_moves(%Item{transitions: transitions}) do
    for %{field: "status", at: %DateTime{}} = move <- transitions || [], do: move
  end

  defp last_at(moves), do: moves |> Enum.map(& &1.at) |> Enum.max(DateTime, fn -> nil end)
end
