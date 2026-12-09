defmodule KanbanWeb.OrgLive.LegalHoldsView do
  @moduledoc """
  The labels the org-admin legal hold pages share
  (`KanbanWeb.OrgLive.LegalHolds`, `LegalHoldForm` and `LegalHoldDetail`):
  what a hold covers, who acted, the state of a release request, the counts,
  and the release estimate sentence. Every text is translated; every date goes
  through `KanbanWeb.LocalTime`.
  """
  use Gettext, backend: KanbanWeb.Gettext

  alias Kanban.LegalHolds.ReleaseRequest
  alias KanbanWeb.LocalTime

  @doc "What a hold covers: its scope type and the name of that scope."
  @spec scope_label(:organization | :workspace | :board, String.t() | nil) :: String.t()
  def scope_label(:organization, name),
    do: gettext("Organization: %{name}", name: name || gone())

  def scope_label(:workspace, name), do: gettext("Workspace: %{name}", name: name || gone())
  def scope_label(:board, name), do: gettext("Board: %{name}", name: name || gone())

  defp gone, do: gettext("no longer in this Organization")

  @doc "A person's email, or a deleted account when they have none."
  @spec person(String.t() | nil) :: String.t()
  def person(email) when is_binary(email), do: email
  def person(nil), do: gettext("A deleted account")

  @doc "Whether a release request is `:open`, `:cancelled` or `:applied`."
  @spec request_state(ReleaseRequest.t()) :: :open | :cancelled | :applied
  def request_state(%ReleaseRequest{applied_at: %DateTime{}}), do: :applied
  def request_state(%ReleaseRequest{cancelled_at: %DateTime{}}), do: :cancelled
  def request_state(%ReleaseRequest{}), do: :open

  @doc "The label of a release request's state."
  @spec request_state_label(:open | :cancelled | :applied) :: String.t()
  def request_state_label(:open), do: gettext("Pending")
  def request_state_label(:cancelled), do: gettext("Cancelled")
  def request_state_label(:applied), do: gettext("Applied")

  @doc "The status-token name the state pill is coloured with."
  @spec request_state_token(:open | :cancelled | :applied) :: String.t()
  def request_state_token(:open), do: "doing"
  def request_state_token(:cancelled), do: "backlog"
  def request_state_token(:applied), do: "done"

  @doc "A hold's board, task and revision counts, in one line."
  @spec counts(map()) :: String.t()
  def counts(%{board_count: boards, task_count: tasks, revision_count: revisions}) do
    Enum.join(
      [
        ngettext("%{count} board", "%{count} boards", boards),
        ngettext("%{count} task", "%{count} tasks", tasks),
        ngettext("%{count} kept revision", "%{count} kept revisions", revisions)
      ],
      " · "
    )
  end

  @doc "A date in the viewer's zone and language, with the year."
  @spec date(DateTime.t()) :: String.t()
  def date(%DateTime{} = at), do: LocalTime.format(at, :date)

  @doc """
  What a release would make deletable: the release date and about how many
  archived tasks past the retention period the next nightly run deletes.
  """
  @spec estimate_sentence(DateTime.t(), non_neg_integer()) :: String.t()
  def estimate_sentence(%DateTime{} = release_at, count) do
    ngettext(
      "When this hold is released on %{date}, about %{count} archived task that is past the retention period will be deleted at the next nightly run.",
      "When this hold is released on %{date}, about %{count} archived tasks that are past the retention period will be deleted at the next nightly run.",
      count,
      date: LocalTime.format(release_at, :datetime)
    )
  end
end
