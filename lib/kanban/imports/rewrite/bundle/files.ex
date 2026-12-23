defmodule Kanban.Imports.Rewrite.Bundle.Files do
  @moduledoc """
  The bundle's two lists of source files
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.5 and 14.3).

  `files` lists each file Stride holds for the rewrite with the eight keys of
  a task attachment in the API (`KanbanWeb.API.TaskAttachmentJSON`): `id`,
  `filename`, `content_type`, `byte_size`, `sha256`, `comment_id` (always
  `null`, because the file is on no Stride comment yet), `uploaded_at` and
  `download_url`. `key` after them is the Jira issue the file is on.

  `files_not_copied` lists every other visible file as a link to Jira: its
  issue's `key`, `filename`, `url` and a fixed `reason`
  (`t:Kanban.Imports.Rewrite.SourceFiles.reason/0`).

  Both come from the visible attachments of the items the bundle sends, so a
  file marked `restricted?`, or a file of an issue that was left out or held
  out, is in neither.
  """

  alias Jason.OrderedObject
  alias Kanban.Imports.Item
  alias Kanban.Imports.Rewrite.Bundle.Entry
  alias Kanban.Imports.Rewrite.SourceFiles
  alias Kanban.Imports.RewriteFile

  @typedoc """
  What the lists are built from: the rewrite's id, the files it holds, by
  their Jira attachment id, and why a file could not be copied, by the same
  id.
  """
  @type sources :: %{
          rewrite_id: integer(),
          stored: %{optional(String.t()) => RewriteFile.t()},
          reasons: %{optional(String.t()) => SourceFiles.reason()}
        }

  @doc """
  The `{files, files_not_copied}` of `items`, in their order. A file the
  rewrite holds is listed as held whatever its reason, and one with neither
  a copy nor a reason as `failed`, so no visible file goes missing. Without
  `sources` both lists are empty.
  """
  @spec sections([Item.t()], sources() | nil) :: {[OrderedObject.t()], [OrderedObject.t()]}
  def sections(_items, nil), do: {[], []}

  def sections(items, %{stored: stored} = sources) do
    {held, linked} =
      items
      |> Enum.flat_map(&visible/1)
      |> Enum.split_with(fn {_item, file} -> is_map_key(stored, file.external_id) end)

    {held_section(held, sources), linked_section(linked, items, sources)}
  end

  defp visible(item), do: item |> Entry.visible_files() |> Enum.map(&{item, &1})

  defp held_section(held, %{stored: stored, rewrite_id: rewrite_id}) do
    for {item, file} <- held,
        do: held(item, Map.fetch!(stored, file.external_id), rewrite_id)
  end

  defp linked_section(linked, items, %{reasons: reasons}) do
    reasons = Map.merge(SourceFiles.plan(items).refused, reasons)

    for {item, file} <- linked,
        do: linked(item, file, Map.get(reasons, file.external_id, :failed))
  end

  defp held(item, %RewriteFile{} = file, rewrite_id) do
    OrderedObject.new([
      {"id", file.id},
      {"filename", file.filename},
      {"content_type", file.content_type},
      {"byte_size", file.byte_size},
      {"sha256", file.sha256},
      {"comment_id", nil},
      {"uploaded_at", DateTime.to_iso8601(file.uploaded_at || file.inserted_at)},
      {"download_url", "/api/import_rewrites/#{rewrite_id}/files/#{file.id}"},
      {"key", item.external_key}
    ])
  end

  defp linked(item, file, reason) do
    OrderedObject.new([
      {"key", item.external_key},
      {"filename", file[:filename]},
      {"url", file[:url]},
      {"reason", reason}
    ])
  end
end
