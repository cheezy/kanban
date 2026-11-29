defmodule Kanban.Mobile.Strings.GoalScreenMsgids do
  @moduledoc """
  Lists the `mobile` strings of the Goal status screen (design section 6.18,
  W2809), for `Kanban.Mobile.Strings.Msgids`: its title and loading line, the
  line a goal that is gone shows, the target the goal is part of, and how long
  a task has been in its column, for VoiceOver. The column names, the empty
  column line, the "N archived" count and the progress fraction are listed
  with the Boards and shared strings, and the gone screen's button is the
  Target screen's Show Goals. "Goal" reads as the web's translation. Add a
  string here, then run `MIX_ENV=test mix gettext.extract --merge` and
  translate it in every locale.
  """
  use Gettext, backend: KanbanWeb.Gettext

  @doc "The English text of the Goal screen's own strings."
  @spec msgids() :: [String.t()]
  def msgids do
    [
      dpgettext_noop("mobile", "goal_title", "Goal"),
      dpgettext_noop("mobile", "goal_loading", "Loading the goal"),
      dpgettext_noop("mobile", "goal_gone", "This goal is gone, or you can no longer see it."),
      dpgettext_noop("mobile", "goal_part_of", "Part of %{target}"),
      dpgettext_noop("mobile", "goal_task_in_column", "In %{column} for %{time}")
    ]
  end
end
