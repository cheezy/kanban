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
  names, one per line.

  Beside the fields, `"comments"` says which task comment each of the issue's
  Jira comments became, by id (`%{"10231" => 512}`), when it had any. The copy
  of the issue's files puts a file on its comment by it
  (`Kanban.Imports.Attachments.CommentMatch`).

  Jira account ids and email addresses are removed from the unmapped data
  before it is stored (section 12).
  """

  alias Ecto.Changeset
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Writer.Rows

  @snapshot_version 1

  @doc """
  The snapshot of a goal or task `entry`, written with the label `names` and
  the comments `comment_ids` (Jira comment id to task comment id). See the
  module documentation for its shape.
  """
  @spec snapshot(map(), [String.t()], %{String.t() => integer()}) :: map()
  def snapshot(entry, names, comment_ids \\ %{}) when is_list(names) and is_map(comment_ids) do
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

    put_comments(
      %{"v" => @snapshot_version, "fields" => Map.new(fields, fn {k, v} -> {k, hash(v)} end)},
      comment_ids
    )
  end

  defp put_comments(snapshot, ids) when map_size(ids) == 0, do: snapshot
  defp put_comments(snapshot, ids), do: Map.put(snapshot, "comments", ids)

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
  `external_id` to the label names it was written with), `comment_ids` (its
  `external_id` to its Jira comment ids and theirs) and `now`. Returns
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
    names = Map.get(context.label_names, entry.external_id, [])
    comment_ids = Map.get(context.comment_ids, entry.external_id, %{})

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
      snapshot: snapshot(entry, names, comment_ids)
    })
    |> Changeset.apply_action(:insert)
    |> case do
      {:ok, link} -> {:ok, Map.take(link, TaskLink.__schema__(:fields) -- [:id])}
      {:error, changeset} -> {:error, changeset}
    end
  end
end
