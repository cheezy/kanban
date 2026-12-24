defmodule Kanban.Imports.Mapping.Changelog do
  @moduledoc """
  What a run's mapping says about the statuses named in an issue's changelog
  (`Kanban.Imports.Item` `transitions`), for the completion date, `claimed_at`
  and the task history.

  The default mapping names only the statuses the run's issues are in now, but
  a changelog also names those they passed through. The category of such a
  status is the one the fetch wrote on the change, from the site's own status
  list, so one issue is read the same way whatever else the run holds. A run
  fetched before the fetch did that, or a status since deleted from the site,
  has none, and the status counts as unknown.
  """

  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Defaults

  @typedoc "Which status of a change: the one left or the one entered."
  @type side :: :from | :to

  @doc """
  The mapping's entry for the status on `side` of `change`: its own entry,
  else one with only the `"category"` Jira gives the status, else an empty map.

      iex> alias Kanban.Imports.Mapping
      iex> change = %{to_id: "3", to: "Doing", to_category: :in_progress}
      iex> Kanban.Imports.Mapping.Changelog.entry(%Mapping{}, change, :to)
      %{"category" => "in_progress"}
      iex> Kanban.Imports.Mapping.Changelog.entry(%Mapping{}, %{to_id: "3", to: "Doing"}, :to)
      %{}
  """
  @spec entry(Mapping.t(), Item.transition() | map(), side()) :: map()
  def entry(%Mapping{statuses: statuses}, change, side) when is_map(statuses) do
    case Map.get(statuses, status_key(change, side)) do
      %{} = entry -> entry
      _none -> own_entry(change, side)
    end
  end

  def entry(%Mapping{}, change, side), do: own_entry(change, side)

  @doc "The category of `entry/3` as a string, or nil when it is not known."
  @spec category(Mapping.t(), Item.transition() | map(), side()) :: String.t() | nil
  def category(%Mapping{} = mapping, change, side), do: entry(mapping, change, side)["category"]

  defp status_key(change, :from),
    do: Defaults.status_key(%{id: change[:from_id], name: change[:from]})

  defp status_key(change, :to), do: Defaults.status_key(%{id: change[:to_id], name: change[:to]})

  defp own_entry(change, side) do
    case change |> own_category(side) |> Defaults.category_string() do
      nil -> %{}
      category -> %{"category" => category}
    end
  end

  defp own_category(change, :from), do: change[:from_category]
  defp own_category(change, :to), do: change[:to_category]
end
