defmodule Kanban.Mobile.Strings.GoalsListMsgids do
  @moduledoc """
  Lists the `mobile` strings of the Goals list on the Agents tab (design
  section 6.19, W2810), for `Kanban.Mobile.Strings.Msgids`: its Open filter,
  the filter bar's label, "No target" (the third filter and a row's place
  when its goal has no target), its loading line and its empty line. The Done
  filter is the Goal screen's Done, and Show more is the Boards one. "Open"
  reads as the web's translation. Add a string here, then run
  `MIX_ENV=test mix gettext.extract --merge` and translate it in every locale.
  """
  use Gettext, backend: KanbanWeb.Gettext

  @doc "The English text of the Goals list's own strings."
  @spec msgids() :: [String.t()]
  def msgids do
    [
      dpgettext_noop("mobile", "goals_filter_open", "Open"),
      dpgettext_noop("mobile", "goals_filter_label", "Filter goals"),
      dpgettext_noop("mobile", "goals_no_target", "No target"),
      dpgettext_noop("mobile", "goals_loading", "Loading goals"),
      dpgettext_noop("mobile", "goals_empty", "No goals match this filter.")
    ]
  end
end
