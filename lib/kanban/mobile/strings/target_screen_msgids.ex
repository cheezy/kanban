defmodule Kanban.Mobile.Strings.TargetScreenMsgids do
  @moduledoc """
  Lists the `mobile` strings of the Target screen (design section 6.17,
  W2808), for `Kanban.Mobile.Strings.Msgids`: its title and loading line, the
  at-risk box's heading, the progress rows, the goals heading, the line a
  target with no goals shows, a done goal's pill, the footer that points to
  the web, and the line and button a person who may not view the target (a
  404) reads and is sent to Goals with (W2976). The status labels, the slip
  sentence, the stuck and dormant chips and the task and goal counts are
  listed with the shared views in
  `Kanban.Mobile.Strings.Msgids`. "Target", "Goals", "Done" and "No goals in
  this target yet." read as the web's translations. Add a string here, then
  run `MIX_ENV=test mix gettext.extract --merge` and translate it in every
  locale.
  """
  use Gettext, backend: KanbanWeb.Gettext

  @doc "The English text of the Target screen's own strings."
  @spec msgids() :: [String.t()]
  def msgids do
    [
      dpgettext_noop("mobile", "target_title", "Target"),
      dpgettext_noop("mobile", "target_loading", "Loading the target"),
      dpgettext_noop("mobile", "target_risk_heading", "Why it's at risk"),
      dpgettext_noop("mobile", "target_work_done", "Work done"),
      dpgettext_noop("mobile", "target_estimated_finish", "Estimated finish"),
      dpgettext_noop("mobile", "target_goals", "Goals"),
      dpgettext_noop("mobile", "target_no_goals", "No goals in this target yet."),
      dpgettext_noop("mobile", "goal_done", "Done"),
      dpgettext_noop(
        "mobile",
        "target_footer",
        "Edit the target, assign goals or archive it on the web."
      ),
      dpgettext_noop("mobile", "target_show_goals", "Show Goals"),
      dpgettext_noop(
        "mobile",
        "target_not_found",
        "This target can't be opened. It is gone, or you can no longer see it."
      )
    ]
  end
end
