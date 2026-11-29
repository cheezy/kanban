defmodule Kanban.Mobile.Strings.AgentsMsgids do
  @moduledoc """
  Lists the `mobile` strings of the Agents tab (design section 6.10, W2806),
  for `Kanban.Mobile.Strings.Msgids`: the Agents, Targets and Goals switch,
  the Working now list with each agent's status chip, and the states the tab
  shows while it loads or has nothing. Add a string here, then run
  `MIX_ENV=test mix gettext.extract --merge` and translate it in every locale.
  """
  use Gettext, backend: KanbanWeb.Gettext

  @doc """
  The English text of the Agents tab's strings. Stuck, Dormant and the goal
  strings are listed with the shared views; these are the tab's own.
  """
  @spec msgids() :: [String.t()]
  def msgids do
    Enum.concat([agents_screen_msgids(), agent_row_msgids()])
  end

  # The screen: the live marker, the switch, the list's heading and count,
  # and the loading, empty and later states.
  defp agents_screen_msgids do
    [
      dpgettext_noop("mobile", "agents_live", "Live"),
      dpgettext_noop("mobile", "agents_side_agents", "Agents"),
      dpgettext_noop("mobile", "agents_side_targets", "Targets"),
      dpgettext_noop("mobile", "agents_side_goals", "Goals"),
      dpgettext_noop("mobile", "agents_working_now", "Working now"),
      dpngettext_noop(
        "mobile",
        "agents_busy_count",
        "%{busy} of %{count} busy",
        "%{busy} of %{count} busy"
      ),
      dpgettext_noop("mobile", "agents_loading", "Loading agents"),
      dpgettext_noop(
        "mobile",
        "agents_empty",
        "No agents yet. An agent shows here once it claims a task on one of your boards."
      ),
      dpgettext_noop(
        "mobile",
        "agents_targets_later",
        "Targets open here in the next version of the app. Until then, see them on the web."
      ),
      dpgettext_noop(
        "mobile",
        "agents_goals_later",
        "Every goal opens here in the next version of the app. The goals your agents work on now are under Agents."
      )
    ]
  end

  # An agent's row: its chip, what it works on and when it was last active.
  defp agent_row_msgids do
    [
      dpgettext_noop("mobile", "agent_chip_doing", "Doing"),
      dpgettext_noop("mobile", "agent_chip_review", "Review"),
      dpgettext_noop("mobile", "agent_chip_idle", "Idle"),
      dpgettext_noop("mobile", "agent_on_task", "%{identifier} · %{title}"),
      dpgettext_noop("mobile", "agent_waiting_review", "Waiting for review"),
      dpgettext_noop("mobile", "agent_last_active", "Last active %{time}"),
      dpgettext_noop("mobile", "agent_no_activity", "No activity yet")
    ]
  end
end
