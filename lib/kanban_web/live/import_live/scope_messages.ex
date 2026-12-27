defmodule KanbanWeb.ImportLive.ScopeMessages do
  @moduledoc """
  The translated messages and labels of the Scope page
  (`KanbanWeb.ImportLive.Scope`). A Jira client error reads as on the Connect
  page (`KanbanWeb.ImportLive.ConnectionMessages`).
  """
  use Gettext, backend: KanbanWeb.Gettext

  alias Kanban.Imports.Scope
  alias KanbanWeb.ImportLive.ConnectionMessages

  @doc """
  Why Jira did not answer a call of `Kanban.Imports.Scoping`, or nil when the
  caller may not ask it at all. `fallback` is for an error the Connect page has
  no words for, a refused query included, and for a `404`: here it is one
  answer missing from a site that has answered before, not a wrong address.
  """
  @spec failure(term(), String.t()) :: String.t() | nil
  def failure({:source, :not_found}, fallback), do: fallback

  def failure({:source, reason}, fallback) do
    message = ConnectionMessages.source_error(reason)
    if message == ConnectionMessages.test_failed(), do: fallback, else: message
  end

  def failure(:connection_not_found, _fallback),
    do: gettext("This import's Jira connection no longer exists. Start a new import.")

  def failure(:not_recorded, _fallback), do: not_recorded()
  def failure(_refusal, _fallback), do: nil

  @doc "The message when the audit row a choice needs could not be written."
  @spec not_recorded() :: String.t()
  def not_recorded do
    gettext(
      "This choice could not be recorded in the audit log, so it was not saved. Please try again."
    )
  end

  @doc "The message when a tab's list, or the chosen projects' epics, did not load."
  @spec load_failed(:projects | :epics | :boards | :filters) :: String.t()
  def load_failed(:projects),
    do: gettext("The projects could not be loaded from Jira. Please try again.")

  def load_failed(:epics),
    do: gettext("The epics could not be loaded from Jira. Please try again.")

  def load_failed(:boards),
    do: gettext("The boards could not be loaded from Jira. Please try again.")

  def load_failed(:filters),
    do: gettext("The filters could not be loaded from Jira. Please try again.")

  @doc "The message when Jira would not count the choice."
  @spec count_failed() :: String.t()
  def count_failed do
    gettext(
      "Jira could not count the chosen issues. Untick anything that was deleted in Jira, or try again."
    )
  end

  @doc "The message when saving stopped before it answered."
  @spec not_saved() :: String.t()
  def not_saved, do: gettext("The scope could not be saved. Please try again.")

  @doc """
  What the page is waiting for: Jira's answer to a save (`saving?`), about the
  query or about the restricted issues of another choice, or else the count a
  fetch starts after.
  """
  @spec working(boolean(), String.t()) :: String.t()
  def working(true, "jql"), do: gettext("Checking the query with Jira…")
  def working(true, _by), do: gettext("Counting the restricted issues in Jira…")
  def working(false, _by), do: gettext("The fetch starts when the issues are counted.")

  @doc "The message when the choice was changed while an earlier one was being saved."
  @spec changed_meanwhile() :: String.t()
  def changed_meanwhile,
    do: gettext("The choice changed while it was being saved. Save it again.")

  @doc "The message when a chosen board shows another filter than the one listed."
  @spec boards_changed() :: String.t()
  def boards_changed do
    gettext(
      "A chosen board has another filter in Jira now, so the boards are loaded again. Check the choice and save it again."
    )
  end

  @doc "The message when a fetch that waited for its count was called off by a change."
  @spec fetch_called_off() :: String.t()
  def fetch_called_off,
    do: gettext("The choice changed, so nothing was fetched. Press Save and fetch again.")

  @doc "The message when another window saved a scope before this one's fetch began."
  @spec saved_elsewhere() :: String.t()
  def saved_elsewhere do
    gettext(
      "Another choice was saved for this import in the meantime, so nothing was fetched. Press Save and fetch again to use this one."
    )
  end

  @doc "The message for saving a run that has left its draft."
  @spec not_draft() :: String.t()
  def not_draft,
    do: gettext("This import is past choosing its scope, so its scope can no longer change.")

  @doc "The message for saving with nothing chosen in the way `by`."
  @spec nothing_chosen(String.t()) :: String.t()
  def nothing_chosen("projects"), do: gettext("Choose at least one project to import.")
  def nothing_chosen("boards"), do: gettext("Choose at least one board to import.")
  def nothing_chosen("filters"), do: gettext("Choose at least one filter to import.")
  def nothing_chosen("jql"), do: gettext("Type a query first.")

  @doc "The done-work select's options, as {label, value}."
  @spec closed_work_options() :: [{String.t(), String.t()}]
  def closed_work_options,
    do: Enum.map(Scope.closed_work_choices(), &{closed_work_label(&1), &1})

  @doc "The label of a done-work choice."
  @spec closed_work_label(String.t()) :: String.t()
  def closed_work_label("none"), do: gettext("None: leave done work in Jira")
  def closed_work_label("recent"), do: gettext("Done in the last 90 days")
  def closed_work_label("all"), do: gettext("All done work")
end
