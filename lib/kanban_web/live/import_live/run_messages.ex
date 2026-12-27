defmodule KanbanWeb.ImportLive.RunMessages do
  @moduledoc """
  The translated state and refusals of the run page
  (`KanbanWeb.ImportLive.Show`), and which of its actions a run still allows.
  """
  use Gettext, backend: KanbanWeb.Gettext

  @doc "Whether the page offers **Cancel**."
  @spec cancellable?(%{status: atom()}) :: boolean()
  def cancellable?(%{status: status}), do: status in [:draft, :fetching, :fetched]

  @doc "Whether the page offers **Undo import**."
  @spec undoable?(%{status: atom()}) :: boolean()
  def undoable?(%{status: status}), do: status == :imported

  @doc "Why an Undo is refused, or its dialog closed, once the run moved on."
  @spec undo_too_late() :: String.t()
  def undo_too_late, do: gettext("This import can no longer be undone.")

  @doc "Why Leave in Jira is refused, or its dialog closed, once the rewrite moved on."
  @spec leave_too_late() :: String.t()
  def leave_too_late, do: gettext("This rewrite can no longer be left in Jira.")

  @doc "The name of a run's status."
  @spec status_label(atom()) :: String.t()
  def status_label(:draft), do: gettext("Choosing what to import")
  def status_label(:fetching), do: gettext("Fetching from Jira")
  def status_label(:fetched), do: gettext("Fetched")
  def status_label(:importing), do: gettext("Importing")
  def status_label(:imported), do: gettext("Imported")
  def status_label(:failed), do: gettext("Failed")
  def status_label(:cancelled), do: gettext("Cancelled")
  def status_label(:undone), do: gettext("Undone")

  @doc "Why a failed run failed, from its fixed error code."
  @spec error_message(String.t() | nil) :: String.t()
  def error_message("staging_limit"),
    do:
      gettext(
        "The issues chosen are more than one import can hold. Start a new import and choose less, by project, epic or date."
      )

  def error_message(code) when code in ["unauthorized", "token_missing"],
    do:
      gettext(
        "Jira did not accept the saved API token. Save a new token on the Connect page and start a new import."
      )

  def error_message("forbidden"),
    do: gettext("The Jira account cannot read some of the chosen work.")

  def error_message("invalid_query"),
    do:
      gettext(
        "Jira refused the query for the chosen work. Something chosen may have been deleted or hidden in Jira. Start a new import and check the choice."
      )

  def error_message("connection_missing"),
    do: gettext("This import's Jira connection was deleted. Start a new import.")

  def error_message("not_allowed"),
    do:
      gettext(
        "The person who started this import can no longer import into this workspace. An org-admin can start a new import."
      )

  def error_message("rate_limited"),
    do: gettext("Jira kept asking Stride to slow down. Try again later.")

  def error_message("workspace_archived"), do: gettext("This workspace is archived.")

  def error_message("import_failed"),
    do:
      gettext(
        "No board could be written. The reason for each board is listed below. Start a new import to try again."
      )

  def error_message(_code),
    do: gettext("The fetch from Jira could not finish. Try again with a new import.")
end
