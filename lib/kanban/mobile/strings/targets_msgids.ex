defmodule Kanban.Mobile.Strings.TargetsMsgids do
  @moduledoc """
  Lists the `mobile` strings of the Targets side of the Agents tab (design
  section 6.16, W2807), for `Kanban.Mobile.Strings.Msgids`: each target's
  dates, the line a target the person does not own shows, the footer, the
  label of a status this version of the app does not know, and the states the
  list shows while it loads or has nothing. The status labels, the task and
  goal counts and the at-risk heading are listed with the shared views in
  `Kanban.Mobile.Strings.Msgids`. Add a string here, then run
  `MIX_ENV=test mix gettext.extract --merge` and translate it in every locale.
  """
  use Gettext, backend: KanbanWeb.Gettext

  @doc "The English text of the Targets side's own strings."
  @spec msgids() :: [String.t()]
  def msgids do
    [
      dpgettext_noop("mobile", "targets_due", "Due %{date}"),
      dpgettext_noop("mobile", "targets_due_estimate", "Due %{date} · est. %{estimate}"),
      dpgettext_noop(
        "mobile",
        "targets_owner_only",
        "Only the owner can open this target. Its goals are in Goals."
      ),
      dpgettext_noop(
        "mobile",
        "targets_footer",
        "Status as the web shows it, in your time zone. Pull down to refresh."
      ),
      dpgettext_noop("mobile", "targets_status_unknown", "Unknown status"),
      dpgettext_noop("mobile", "targets_loading", "Loading targets"),
      dpgettext_noop(
        "mobile",
        "targets_empty",
        "No targets yet. A target shows here once you or a teammate sets one on the web."
      )
    ]
  end
end
