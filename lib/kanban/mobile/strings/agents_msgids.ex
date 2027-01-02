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
    Enum.concat([
      agents_screen_msgids(),
      agent_row_msgids(),
      agent_signal_msgids(),
      agent_step_msgids(),
      agent_spoken_msgids()
    ])
  end

  # The screen: the live marker, the switch, the lists' headings and counts,
  # the line that opens the idle agents last active too long ago (W3365) and
  # what VoiceOver says of its list, open or closed (W3366), the Goals side the
  # Android app opens in a later version (W2849), and the loading and empty
  # states (Targets is in `Kanban.Mobile.Strings.TargetsMsgids`).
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
      dpngettext_noop(
        "mobile",
        "agents_not_seen",
        "Show %{count} not seen in %{hours} hours",
        "Show %{count} not seen in %{hours} hours"
      ),
      dpgettext_noop("mobile", "agents_not_seen_expanded", "Expanded"),
      dpgettext_noop("mobile", "agents_not_seen_collapsed", "Collapsed"),
      dpngettext_noop("mobile", "agents_goals_open", "%{count} open", "%{count} open"),
      dpgettext_noop("mobile", "agents_loading", "Loading agents"),
      dpgettext_noop("mobile", "agents_detail_empty", "Pick a target or a goal to see it here."),
      dpgettext_noop(
        "mobile",
        "agents_empty",
        "No agents yet. An agent shows here once it claims a task on one of your boards."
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

  # The word of an agent's signal light (W3458), as the web's `signal light`
  # context says it, and the line of an agent that has none because its plugin
  # reports nothing while it works.
  defp agent_signal_msgids do
    [
      dpgettext_noop("mobile", "agent_signal_active", "Active"),
      dpgettext_noop("mobile", "agent_signal_quiet", "Quiet"),
      dpgettext_noop("mobile", "agent_signal_silent", "Silent"),
      dpgettext_noop("mobile", "agent_signal_failed", "Failed"),
      dpgettext_noop("mobile", "agent_signal_waiting", "Waiting for you"),
      dpgettext_noop("mobile", "agent_no_live_reporting", "No live reporting")
    ]
  end

  # The step a task is in and how long it has been there, a failed hook, and a
  # session between tasks (W3459). A hook and a step the app does not know show
  # the name the server sent, so they have no string.
  defp agent_step_msgids do
    [
      dpgettext_noop("mobile", "agent_chip_between", "Between tasks"),
      dpgettext_noop("mobile", "agent_step_exploring", "Exploring"),
      dpgettext_noop("mobile", "agent_step_planning", "Planning"),
      dpgettext_noop("mobile", "agent_step_implementing", "Implementing"),
      dpgettext_noop("mobile", "agent_step_reviewing", "Reviewing"),
      dpgettext_noop("mobile", "agent_step_review_gate", "Review gate"),
      dpgettext_noop("mobile", "agent_step_time", "%{step} · %{time}"),
      dpgettext_noop("mobile", "agent_hook_failed", "%{hook} failed"),
      dpgettext_noop("mobile", "agent_running", "Running %{activity}"),
      dpgettext_noop("mobile", "agent_open_task", "Open %{identifier}")
    ]
  end

  # What VoiceOver says for a row, as one sentence (W3459).
  defp agent_spoken_msgids do
    [
      dpgettext_noop("mobile", "agent_spoken_row", "%{name}, %{state}, %{work}, %{activity}"),
      dpgettext_noop("mobile", "agent_spoken_row_idle", "%{name}, %{state}, %{activity}"),
      dpgettext_noop("mobile", "agent_spoken_task", "%{identifier} %{title}, %{step}"),
      dpgettext_noop("mobile", "agent_spoken_step", "%{step}, %{time}")
    ]
  end
end
