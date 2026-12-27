defmodule Kanban.Imports.Mapping.Overlay do
  @moduledoc """
  The mapping a run is imported with: what an org-admin changed on the
  Mapping page, laid over the defaults of the run's items
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 10 and 11).

  `Kanban.Imports.Planner.map_run/2` builds it for the preview, for Import and
  for the writer alike, and the Mapping page shows it, so all of them read the
  same mapping. Pure.

    * A value the stored mapping does not name keeps its default, and a
      stored value no item has any more is ignored.
    * A status takes only its column from the stored mapping. Its Stride status
      always follows the column
      (`Kanban.Imports.Mapping.Defaults.status_for_column/1`), and its name and
      Jira category are never changed, since the completion date and the
      changelog read them.
    * The labels are those of the columns the items really land in, so a
      `jira-status:` label comes and goes with a status's column.
    * A label merged into another has the name and colour of the label at the end
      of its merges, whose key is its `"into"`. It keeps its name from Jira as
      `"jira_name"`, and as `"own_name"` the one it has again once separated.
  """

  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Defaults

  @doc """
  The mapping of `items` with `stored`, the run's `mapping` (nil when nothing
  was changed).

  Raises when `stored` cannot be read. Only the server writes it, so that is a
  bug, and importing with the defaults instead would write tasks the preview
  never showed.
  """
  @spec build([Item.t()], map() | nil) :: Mapping.t()
  def build(items, nil) when is_list(items), do: Defaults.from_items(items)

  def build(items, stored) when is_list(items) and is_map(stored) do
    changes = read!(stored)
    defaults = defaults(items, stored)

    %{
      defaults
      | statuses: statuses(defaults.statuses, changes.statuses),
        types: overlay(defaults.types, changes.types),
        priorities: overlay(defaults.priorities, changes.priorities),
        labels: put_label_changes(defaults.labels, changes.labels),
        stories_as_goals: changes.stories_as_goals
    }
  end

  @doc """
  The mapping `items` would have with nothing changed but the columns of their
  statuses: the defaults, with the labels those columns bring. A change is
  stored only where it differs from this (`Kanban.Imports.Mapping.Edit`).
  """
  @spec defaults([Item.t()], map() | nil) :: Mapping.t()
  def defaults(items, stored) when is_list(items) do
    defaults = Defaults.from_items(items)
    statuses = statuses(defaults.statuses, read!(stored).statuses)
    %{defaults | labels: labels(items, defaults, statuses)}
  end

  @doc "A run's stored mapping as a struct holding only the changes, empty for nil."
  @spec read!(map() | nil) :: Mapping.t()
  def read!(nil), do: %Mapping{}

  def read!(stored) when is_map(stored) do
    case Mapping.new(stored) do
      {:ok, mapping} -> mapping
      {:error, _changeset} -> raise ArgumentError, "the run's stored mapping cannot be read"
    end
  end

  defp overlay(defaults, changes),
    do: Map.new(defaults, fn {key, default} -> {key, Map.get(changes, key, default)} end)

  defp statuses(defaults, changes) do
    Map.new(defaults, fn {key, entry} ->
      case changes do
        %{^key => %{"column" => column}} -> {key, put_column(entry, column)}
        _unchanged -> {key, entry}
      end
    end)
  end

  defp put_column(entry, column),
    do: Map.merge(entry, %{"column" => column, "status" => Defaults.status_for_column(column)})

  # An initiative never becomes a task, so it brings no label.
  defp labels(items, defaults, statuses) do
    items
    |> Enum.reject(&match?(%Item{kind: :initiative}, &1))
    |> Defaults.labels_for(defaults.label_rules, &column(&1, statuses))
  end

  defp column(%Item{status: status}, statuses),
    do: get_in(statuses, [Defaults.status_key(status), "column"])

  defp put_label_changes(labels, changes) do
    renamed = Map.new(labels, fn {key, entry} -> {key, rename(entry, changes[key])} end)

    Map.new(labels, fn {key, %{"name" => jira_name}} ->
      {key, merge(key, jira_name, written_as(key, changes), renamed)}
    end)
  end

  defp rename(entry, nil), do: entry
  defp rename(entry, change), do: Map.merge(entry, Map.take(change, ["name", "color"]))

  # The key at the end of the merges of `key`. One it goes through may be gone
  # itself. No merge is followed twice, so this always ends.
  defp written_as(key, changes) do
    case Map.pop(changes, key) do
      {%{"into" => target}, others} -> written_as(target, others)
      {_not_merged, _others} -> key
    end
  end

  defp merge(key, _jira_name, key, labels), do: labels[key]

  # The label it was merged into may be gone, when no item brings it any more.
  defp merge(key, jira_name, target, labels) do
    case labels do
      %{^key => entry, ^target => %{"name" => name, "color" => color}} ->
        Map.merge(entry, %{
          "name" => name,
          "color" => color,
          "into" => target,
          "jira_name" => jira_name,
          "own_name" => entry["name"]
        })

      %{^key => entry} ->
        entry
    end
  end
end
