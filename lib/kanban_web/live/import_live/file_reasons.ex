defmodule KanbanWeb.ImportLive.FileReasons do
  @moduledoc """
  Why a Jira file is not in Stride, as a translated sentence. The import
  report (`KanbanWeb.ImportLive.FilesSection`) and an imported task
  (`KanbanWeb.TaskLive.ImportedFromComponent`) say it with the same words.
  """
  use Gettext, backend: KanbanWeb.Gettext

  alias KanbanWeb.TaskLive.AttachmentUploads

  @doc """
  The sentence for a code of `t:Kanban.Imports.Rewrite.SourceFiles.reason/0`,
  stored as text, or for the report's `"not_used"`. An unknown code is said
  to have failed. A copy refused for the reason an upload is says the same
  thing; `too_large` is not quite that, since a small file that is more than
  Jira said has it too.
  """
  @spec message(String.t()) :: String.t()
  def message("too_large"),
    do: gettext("This file is over the size limit, or larger than Jira reported.")

  def message("empty"), do: AttachmentUploads.error_message(:empty)
  def message("type_not_stored"), do: AttachmentUploads.error_message(:type_not_allowed)
  def message("type_mismatch"), do: AttachmentUploads.error_message(:type_mismatch)
  def message("too_many_files"), do: AttachmentUploads.error_message(:too_many_files)

  # Said of when it was copied: there may be room again, and copying stops at the
  # first file that does not fit, so this one may be smaller than what was left.
  def message("quota"),
    do: gettext("Attachment storage ran out while this import's files were being copied.")

  def message("plan"), do: AttachmentUploads.error_message({:plan_required, :attachments})
  def message("bad_name"), do: gettext("This file name can't be used.")
  def message("link_only"), do: gettext("This import was set to leave its files in Jira.")
  def message("not_used"), do: gettext("No task written from this issue uses this file.")
  def message(_failed), do: gettext("This file could not be copied from Jira.")
end
