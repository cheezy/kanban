defmodule KanbanWeb.ImportLive.RunMessages do
  @moduledoc """
  The translated state and refusals of the run page
  (`KanbanWeb.ImportLive.Show`), and which of its actions a run still allows.
  """
  use Gettext, backend: KanbanWeb.Gettext

  alias Kanban.Imports.FetchTurn
  alias Kanban.Imports.Undo.Refusal
  alias KanbanWeb.LocalTime

  @doc "Whether the page offers **Cancel**."
  @spec cancellable?(%{status: atom()}) :: boolean()
  def cancellable?(%{status: status}), do: status in [:draft, :fetching, :fetched]

  @doc "Whether the page offers **Undo import**."
  @spec undoable?(%{status: atom()}) :: boolean()
  def undoable?(%{status: status}), do: status == :imported

  @doc "Why an Undo is refused, or its dialog closed, once the run moved on."
  @spec undo_too_late() :: String.t()
  def undo_too_late, do: gettext("This import can no longer be undone.")

  @doc """
  When and why the last Undo of an import that can still be undone was
  refused (`Kanban.Imports.Undo.Refusal.last/1`), or nil when none was.
  """
  @spec undo_refusal(%{status: atom(), progress: map() | nil}) :: String.t() | nil
  def undo_refusal(%{status: :imported} = run), do: run |> Refusal.last() |> refusal_message()
  def undo_refusal(_run), do: nil

  defp refusal_message(nil), do: nil

  defp refusal_message(%{reason: :legal_hold, at: at}) do
    gettext(
      "Undo was refused on %{time} because a board of this import was under a legal hold. Nothing was cancelled or deleted. Once the hold is released, the import can be undone.",
      time: LocalTime.format(at, :datetime)
    )
  end

  @doc "Why Leave in Jira is refused, or its dialog closed, once the rewrite moved on."
  @spec leave_too_late() :: String.t()
  def leave_too_late, do: gettext("This rewrite can no longer be left in Jira.")

  @doc """
  Why Leave in Jira is refused, or its dialog closed, while the rewrite's
  bundle is being built: it can be left again once the bundle is ready.
  """
  @spec leave_waits() :: String.t()
  def leave_waits do
    gettext(
      "This rewrite's bundle is being built, so it cannot be left in Jira yet. Try again when it is ready."
    )
  end

  @doc "What a rebuild that could build no new bundle came to."
  @spec bundle_kept() :: String.t()
  def bundle_kept do
    gettext("The bundle could not be built again, so the rewrite still has the one from before.")
  end

  @doc """
  Whether a bundle that was being built in `before` came out as it was in
  `now`, both the rows of `Kanban.Imports.list_rewrites/3`: the rewrite is
  open again with the same bundle and still needs a rebuild.
  """
  @spec bundle_kept?([map()], [map()]) :: boolean()
  def bundle_kept?(before, now) do
    building =
      for %{status: :preparing, id: id, bundle_sha256: sha256} when is_binary(sha256) <- before,
          do: {id, sha256}

    Enum.any?(now, &(&1.rebuild_needed and {&1.id, &1.bundle_sha256} in building))
  end

  @doc "Why a button of a rewrite that is no longer there did nothing."
  @spec rewrite_gone() :: String.t()
  def rewrite_gone do
    gettext("This rewrite no longer exists. Its board was deleted, or the import was undone.")
  end

  @doc """
  What the page says a run is doing: its status, or **Queued** while its fetch
  waits for another one of the workspace (`Kanban.Imports.FetchTurn`).
  """
  @spec state_label(%{status: atom(), progress: map() | nil}) :: String.t()
  def state_label(%{status: status} = run),
    do: if(FetchTurn.queued?(run), do: gettext("Queued"), else: status_label(status))

  @doc "Why a queued run waits, or nil when it does not."
  @spec queued_message(%{status: atom(), progress: map() | nil}) :: String.t() | nil
  def queued_message(run) do
    if FetchTurn.queued?(run) do
      gettext(
        "Only one import at a time fetches from Jira in this workspace. This one continues by itself when its turn comes."
      )
    end
  end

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

  def error_message("archive_failed"),
    do:
      gettext(
        "Everything was fetched, but Stride could not store the file of your Jira data. Try again with a new import."
      )

  def error_message("import_failed"),
    do:
      gettext(
        "No board could be written. The reason for each board is listed below. Start a new import to try again."
      )

  def error_message(_code),
    do: gettext("The fetch from Jira could not finish. Try again with a new import.")
end
