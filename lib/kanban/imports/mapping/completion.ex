defmodule Kanban.Imports.Mapping.Completion do
  @moduledoc """
  When an issue that is done in Jira was completed
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 9.1).

  It is Jira's resolution date. Three cases are repaired, each with a message
  for the preview's warning:

    * with no resolution date it is the last changelog move into a
      *Done*-category status, else the last update, else the creation time;
    * when the issue was reopened after its resolution date and then closed
      again, the resolution date is from the earlier close, and the last move
      into Done is used. Without this the task would be completed before the
      work on it began;
    * when the issue left the status Jira resolved it in for one that only the
      mapping counts as Done, or left one the mapping does not count as Done, it
      was finished at that move, not at the earlier resolution.

  A status counts as Done by the column the mapping puts it in, so an issue in a
  status an org-admin mapped to Done was completed when it entered that status
  (`Kanban.Imports.Mapping.Changelog.done?/3`). Work that left a *Done*-category
  status was reopened whatever column that status is mapped to, since Jira's date
  is from before that. A move between two Done statuses is not a reopening. A
  status whose category is not known never counts as one that was left or
  entered.
  """

  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Changelog

  @typedoc "The completion time, and what was used when it is not Jira's own."
  @type completed :: {:resolved, DateTime.t()} | {:repaired, DateTime.t(), String.t()}

  @doc "When `item` was completed under `mapping`, or nil when nothing says."
  @spec completed_at(Item.t(), Mapping.t()) :: completed() | nil
  def completed_at(%Item{resolved_at: %DateTime{} = resolved_at} = item, %Mapping{} = mapping) do
    closed_again_at = closed_again_at(item, mapping, resolved_at)
    finished_at = finished_at(item, mapping, resolved_at)

    cond do
      later?(finished_at, closed_again_at) ->
        {:repaired, finished_at, "moved to Done after its resolution date, that move used"}

      closed_again_at ->
        {:repaired, closed_again_at,
         "reopened after its resolution date, the last move to Done used"}

      true ->
        {:resolved, resolved_at}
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
    |> Enum.filter(&Changelog.done?(mapping, &1, :to))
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

  # The time of the last move, after `resolved_at`, out of a status that is done
  # in Jira and into one that is done under the mapping, when the two do not
  # agree about both of its statuses: only then did the move finish the work.
  defp finished_at(item, mapping, resolved_at) do
    item
    |> status_moves()
    |> Enum.filter(&(DateTime.after?(&1.at, resolved_at) and finishing?(&1, mapping)))
    |> last_at()
  end

  defp finishing?(move, mapping) do
    Changelog.category(mapping, move, :from) == "done" and
      Changelog.done?(mapping, move, :to) == true and
      (Changelog.done?(mapping, move, :from) == false or left_done?(move, mapping))
  end

  defp later?(nil, _other), do: false
  defp later?(_at, nil), do: true
  defp later?(at, other), do: DateTime.after?(at, other)

  # Jira sets its date by its own categories, so leaving them is a reopening
  # too when the mapping puts the status that was left in another column.
  defp reopening?(move, mapping, resolved_at) do
    DateTime.after?(move.at, resolved_at) and
      Changelog.done?(mapping, move, :to) == false and
      (Changelog.done?(mapping, move, :from) == true or left_done?(move, mapping))
  end

  defp left_done?(move, mapping) do
    Changelog.category(mapping, move, :from) == "done" and
      Changelog.category(mapping, move, :to) != "done"
  end

  defp closing?(move, mapping) do
    Changelog.done?(mapping, move, :to) == true and
      Changelog.done?(mapping, move, :from) != true
  end

  defp status_moves(%Item{transitions: transitions}) do
    for %{field: "status", at: %DateTime{}} = move <- transitions || [], do: move
  end

  defp last_at(moves), do: moves |> Enum.map(& &1.at) |> Enum.max(DateTime, fn -> nil end)
end
