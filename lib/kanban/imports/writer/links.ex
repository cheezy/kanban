defmodule Kanban.Imports.Writer.Links do
  @moduledoc """
  The import links of one imported board (`Kanban.Imports.TaskLink`), written
  last in `Kanban.Imports.Writer`'s transaction
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 12, 13.5 and 16.4).

  One link per goal and task, with the issue's unmapped data and the field
  snapshot. The snapshot is what re-sync compares Jira's next version and
  Stride's current one against (section 13.5): for each field the import
  wrote, a SHA-256 hash of the value as written, so it holds no Jira text
  and no person:

      %{"v" => 1, "fields" => %{"title" => "<hex>", "description" => "<hex>",
        "column" => "<hex>", "priority" => "<hex>", "type" => "<hex>",
        "status" => "<hex>", "complexity" => "<hex>", "labels" => "<hex>"}}

  A value is hashed as its text (`""` for none); the labels as their sorted
  names, one per line. Jira account ids and email addresses are removed from
  the unmapped data before it is stored (section 12).
  """

  alias Ecto.Changeset
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Writer.Rows

  @snapshot_version 1

  @doc """
  The field snapshot of a goal or task `entry`, written with the label
  `names`. See the module documentation for its shape.
  """
  @spec snapshot(map(), [String.t()]) :: map()
  def snapshot(entry, names) when is_list(names) do
    attrs = entry.attrs

    fields = %{
      "title" => attrs[:title],
      "description" => attrs[:description],
      "column" => entry.column,
      "priority" => attrs[:priority],
      "type" => attrs[:type],
      "status" => attrs[:status],
      "complexity" => attrs[:complexity],
      "labels" => names |> Enum.sort() |> Enum.join("\n")
    }

    %{"v" => @snapshot_version, "fields" => Map.new(fields, fn {k, v} -> {k, hash(v)} end)}
  end

  defp hash(value), do: :crypto.hash(:sha256, text(value)) |> Base.encode16(case: :lower)

  defp text(nil), do: ""
  defp text(value) when is_binary(value), do: value
  defp text(value) when is_atom(value), do: Atom.to_string(value)
  defp text(value) when is_number(value), do: to_string(value)

  @doc """
  Validates a link for each `entry` through `Kanban.Imports.TaskLink.changeset/2`
  and inserts them all in chunks.

  `context` holds the `board_id`, `run_id`, `source` and `source_site`,
  `task_ids` (an entry's `external_id` to its task id), `label_names` (its
  `external_id` to the label names it was written with) and `now`. Returns
  `{:ok, count}`, or `{:error, {:invalid_row, external_key, changeset}}`
  before any insert.
  """
  @spec insert_links(Ecto.Repo.t(), [map()], map()) ::
          {:ok, non_neg_integer()} | {:error, {:invalid_row, String.t(), Changeset.t()}}
  def insert_links(repo, entries, context) do
    with {:ok, rows} <- Rows.validate_each(entries, &link_row(&1, context)) do
      count =
        rows
        |> Enum.chunk_every(Rows.chunk_size())
        |> Enum.reduce(0, fn chunk, total ->
          {count, _} = repo.insert_all(TaskLink, chunk)
          total + count
        end)

      {:ok, count}
    end
  end

  defp link_row(entry, context) do
    now = DateTime.truncate(context.now, :second)

    %TaskLink{
      board_id: context.board_id,
      run_id: context.run_id,
      task_id: Map.fetch!(context.task_ids, entry.external_id),
      inserted_at: now,
      updated_at: now
    }
    |> TaskLink.changeset(%{
      source: context.source,
      source_site: context.source_site,
      external_id: entry.external_id,
      key: entry.external_key,
      unmapped: TaskLink.strip_personal_ids(entry.unmapped),
      snapshot: snapshot(entry, Map.get(context.label_names, entry.external_id, []))
    })
    |> Changeset.apply_action(:insert)
    |> case do
      {:ok, link} -> {:ok, Map.take(link, TaskLink.__schema__(:fields) -- [:id])}
      {:error, changeset} -> {:error, changeset}
    end
  end
end
