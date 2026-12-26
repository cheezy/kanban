defmodule Kanban.Mobile.Strings.NotifyMsgids do
  @moduledoc """
  Lists the `mobile` strings of the Turn on notifications prompt, shown once
  after the first sign-in (design section 6.2, W2811), for
  `Kanban.Mobile.Strings.Msgids`. The three sample notifications are the
  server's own push texts (`Kanban.Push.PayloadBuilder`), and they, "Every
  event", "Quiet hours" and "Not now" read as the web's translations; the rest
  are the app's own, as are the notifications' Open and Open review actions
  (design section 6.13, W2812) and the name of Android's notification channel
  for an event the app does not know (W2855). Add a string here, then run
  `MIX_ENV=test mix gettext.extract --merge` and translate it in every locale.
  """
  use Gettext, backend: KanbanWeb.Gettext

  @doc "The English text of the prompt's strings."
  @spec msgids() :: [String.t() | {String.t(), String.t()}]
  def msgids,
    do: Enum.concat([sample_msgids(), choice_msgids(), action_msgids(), channel_msgids()])

  # The three sample notifications and the text above the choices.
  defp sample_msgids do
    [
      dpgettext_noop("mobile", "notify_sample_review", "%{identifier} is ready for review"),
      dpngettext_noop(
        "mobile",
        "notify_sample_holds_up",
        "Holds up %{count} task",
        "Holds up %{count} tasks"
      ),
      dpgettext_noop("mobile", "notify_sample_claim", "The claim on %{identifier} expired"),
      dpgettext_noop(
        "mobile",
        "notify_sample_hook",
        "The after-goal hook failed on %{identifier}"
      ),
      dpgettext_noop("mobile", "notify_sample_now", "now"),
      dpgettext_noop("mobile", "notify_samples_label", "Three example notifications"),
      dpgettext_noop("mobile", "notify_title", "Hear about it when work is waiting on you"),
      dpgettext_noop(
        "mobile",
        "notify_promise",
        "Stride only sends a notification when something holds up your agents. " <>
          "Each one opens the app. Nothing is approved from a notification."
      )
    ]
  end

  # The two modes, quiet hours and the prompt's buttons.
  defp choice_msgids do
    [
      dpgettext_noop("mobile", "notify_decisions", "Only when it blocks something"),
      dpgettext_noop(
        "mobile",
        "notify_decisions_detail",
        "Recommended. Reviews, released tasks, expired claims, failed goal hooks"
      ),
      dpgettext_noop("mobile", "notify_every", "Every event"),
      dpgettext_noop(
        "mobile",
        "notify_every_detail",
        "Also finished reviews and goals, target changes, mentions and waiting agents"
      ),
      dpgettext_noop("mobile", "notify_quiet_hours", "Quiet hours"),
      dpgettext_noop("mobile", "notify_quiet_hours_detail", "%{start} to %{end}, %{zone}"),
      dpgettext_noop(
        "mobile",
        "notify_quiet_hours_held",
        "Updates held in quiet hours arrive when quiet hours end, " <>
          "and decisions wait for one summary then."
      ),
      dpgettext_noop("mobile", "notify_turn_on", "Turn on notifications"),
      dpgettext_noop("mobile", "notify_not_now", "Not now"),
      dpgettext_noop(
        "mobile",
        "notify_save_failed",
        "Your choices weren't saved. Check your connection and try again."
      )
    ]
  end

  # The one action of each notification category: Open review on a review,
  # Open on every other event. notify_action_open_review reads as the Now
  # card's now_open_review today, but it is its own key so a translator sees it
  # as a notification's action, where iOS shows it in a narrow menu and a
  # shorter word may be needed, without changing the card's button.
  defp action_msgids do
    [
      dpgettext_noop("mobile", "notify_action_open", "Open"),
      dpgettext_noop("mobile", "notify_action_open_review", "Open review")
    ]
  end

  # Android lists a channel for each event under the event's own name, from the
  # settings' strings. This one names the channel of a push whose event an
  # older app does not know, so it says only that it is none of the others.
  defp channel_msgids do
    [dpgettext_noop("mobile", "notify_channel_other", "Other notifications")]
  end
end
