defmodule Kanban.Imports.Rewrite.ClosedKeys do
  @moduledoc """
  Which staged issues were closed without being done, for
  `Kanban.Imports.Rewrite.Split` (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  section 6.2). Pure.

  `Kanban.Imports.Mapping.Closed` decides the same about the issues an import
  writes, from what the mapping made of them. The split comes before that and
  sees staged rows, so the rule is told again here, and the two must agree: an
  issue the split calls live and the import leaves out would bring its epic in
  as an empty goal.

  An issue counts when its resolution says so
  (`Kanban.Imports.Mapping.Resolution`) and the run's mapping puts its status in
  Done. One Jira itself does not call done was finished by the mapping alone, so
  a resolution from before it entered its status
  (`Kanban.Imports.Mapping.Completion`) is a leftover of an earlier close, and
  the issue does not count.
  """

  alias Kanban.Imports.Item
  alias Kanban.Imports.Item.Decoder
  alias Kanban.Imports.Mapping.Completion
  alias Kanban.Imports.Mapping.Defaults
  alias Kanban.Imports.Mapping.Overlay
  alias Kanban.Imports.Mapping.Resolution
  alias Kanban.Imports.StagedItem

  @doc """
  The keys of the `items` closed without being done under `stored`, the run's
  mapping. `imported` are the ones imported directly, whose statuses the import
  maps.

  Reads the `key`, the `status_category`, and `"kind"`, `"resolution"` and
  `"status"` of `data`. Of an issue with a resolution in a status that is not
  done in Jira it reads `"resolved_at"` and `"transitions"` too.
  """
  @spec closed_keys([StagedItem.t()], [StagedItem.t()], map() | nil) :: MapSet.t(String.t())
  def closed_keys(items, imported, stored) when is_list(items) and is_list(imported) do
    {done_in_jira, made_done} =
      items
      |> closed(Overlay.read!(stored).statuses)
      |> Enum.split_with(&done_in_jira?/1)

    made_done
    |> without_leftovers(imported, stored)
    |> Enum.concat(done_in_jira)
    |> MapSet.new(& &1.key)
  end

  defp closed(items, changed), do: Enum.filter(items, &closed?(&1, changed))

  defp closed?(item, changed),
    do: Resolution.reason(item.data["resolution"]) != nil and done?(item, changed)

  defp done?(item, changed) do
    case column(item, changed) do
      nil -> done_in_jira?(item)
      column -> column == "Done"
    end
  end

  defp done_in_jira?(item), do: item.status_category == "done"

  # The column an org-admin moved the item's status to, or nil when it has its
  # default one.
  defp column(%StagedItem{data: %{"status" => %{} = status}}, changed) do
    key = Defaults.status_key(%{id: status["id"], name: status["name"]})
    get_in(changed, [key, "column"])
  end

  defp column(_no_status, _changed), do: nil

  defp without_leftovers([], _imported, _stored), do: []

  defp without_leftovers(items, imported, stored) do
    mapping =
      imported
      |> Enum.uniq_by(&{&1.data["kind"], &1.data["status"]})
      |> Enum.map(&decode(&1, ["kind", "status"]))
      |> Overlay.build(stored)

    Enum.reject(items, &leftover?(decode(&1, ["resolved_at", "transitions"]), mapping))
  end

  defp leftover?(%Item{resolved_at: %DateTime{} = resolved_at} = item, mapping),
    do: item |> Completion.completed_at(mapping) |> elem(1) |> DateTime.after?(resolved_at)

  defp leftover?(_no_resolution_date, _mapping), do: false

  defp decode(%StagedItem{key: key, data: data}, fields) do
    {:ok, item} =
      data
      |> Map.take(fields)
      |> Map.merge(%{"external_id" => key, "external_key" => key})
      |> Decoder.decode()

    item
  end
end
