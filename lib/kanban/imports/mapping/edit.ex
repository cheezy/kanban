defmodule Kanban.Imports.Mapping.Edit do
  @moduledoc """
  Puts a change made on the Mapping page into the mapping a run stores. Pure;
  the change has passed `Kanban.Imports.Mapping.Validation.check/3`.

  A run stores only what differs from the defaults of its items, so putting a
  value back to its default takes it out again, and a save that changes nothing
  leaves the mapping equal to what it was:

    * `statuses` - a status's key to `%{"column" => column}`
    * `types` and `priorities` - a Jira name to the Stride value
    * `labels` - a label's merge key to `%{"name", "color"}` when it was renamed
      or given another colour, or to `%{"into" => key}` when it was merged

  A merge is always one step long. Merging into a label that was itself merged
  goes to the label that one was merged into, and the labels already merged into
  the one that moves go with it.
  """

  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Validation

  @doc """
  `stored`, the run's changes so far (`Kanban.Imports.Mapping.Overlay.read!/1`),
  with `change` put in. `defaults` is what the run's items have with nothing
  changed (`Kanban.Imports.Mapping.Overlay.defaults/2`) and `mapping` what they
  have now (`Kanban.Imports.Mapping.Overlay.build/2`).
  """
  @spec put(Mapping.t(), Validation.change(), Mapping.t(), Mapping.t()) :: Mapping.t()
  def put(%Mapping{} = stored, {:statuses, columns}, %Mapping{} = defaults, _mapping) do
    statuses =
      Enum.reduce(columns, stored.statuses, fn {key, column}, statuses ->
        put_changed(statuses, key, %{"column" => column}, %{
          "column" => defaults.statuses[key]["column"]
        })
      end)

    %{stored | statuses: statuses}
  end

  def put(%Mapping{} = stored, {:types, types, stories?}, defaults, _mapping),
    do: %{
      stored
      | types: put_table(stored.types, types, defaults.types),
        stories_as_goals: stories?
    }

  def put(%Mapping{} = stored, {:priorities, priorities}, defaults, _mapping),
    do: %{stored | priorities: put_table(stored.priorities, priorities, defaults.priorities)}

  def put(%Mapping{} = stored, {:label, key, %{name: name, color: color}}, defaults, _mapping) do
    entry = %{"name" => String.trim(name), "color" => color}
    default = Map.take(defaults.labels[key], ["name", "color"])
    %{stored | labels: put_changed(stored.labels, key, entry, default)}
  end

  def put(%Mapping{} = stored, {:merge_label, key, into}, _defaults, mapping) do
    root = Validation.root(into, mapping.labels)

    labels =
      stored.labels
      |> drop_merge(root)
      |> Map.new(fn
        {other, %{"into" => ^key}} -> {other, %{"into" => root}}
        unchanged -> unchanged
      end)
      |> Map.put(key, %{"into" => root})

    %{stored | labels: labels}
  end

  def put(%Mapping{} = stored, {:separate_label, key}, _defaults, _mapping),
    do: %{stored | labels: drop_merge(stored.labels, key)}

  # Puts a merged label back on its own. A root can still have an entry like
  # this: it was merged into a label that no item brings any more, such as a
  # `jira-status:` label of a status that moved to another column.
  defp drop_merge(labels, key) do
    case labels do
      %{^key => %{"into" => _root}} -> Map.delete(labels, key)
      _kept -> labels
    end
  end

  defp put_table(stored, changes, defaults) do
    Enum.reduce(changes, stored, fn {key, value}, table ->
      put_changed(table, key, value, defaults[key])
    end)
  end

  defp put_changed(table, key, default, default), do: Map.delete(table, key)
  defp put_changed(table, key, value, _default), do: Map.put(table, key, value)
end
