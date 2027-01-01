defmodule Kanban.Mobile.Strings.SettingsMsgids do
  @moduledoc """
  Lists the `mobile` strings of the Settings the avatar opens, a sheet on iOS
  and a pushed screen on Android (design sections 6.12 and 7.9, W2814, W2857),
  for `Kanban.Mobile.Strings.Msgids`. The two modes, quiet hours and its line
  are the notifications prompt's own strings
  (`Kanban.Mobile.Strings.NotifyMsgids`). "Notify me", "Custom", "Starts",
  "Ends", "Time zone", "Review requested", "Goal completed", "Target status
  changed", "Sign out", "Cancel" and "Save" read as the web's translations; the
  rest are the app's own. Add a string here, then run
  `MIX_ENV=test mix gettext.extract --merge` and translate it in every locale.
  """
  use Gettext, backend: KanbanWeb.Gettext

  @doc "The English text of the Settings sheet's strings."
  @spec msgids() :: [String.t() | {String.t(), String.t()}]
  def msgids do
    Enum.concat([
      section_msgids(),
      event_msgids(),
      event_detail_msgids(),
      device_msgids(),
      notice_msgids()
    ])
  end

  # The section headings, the Custom line and quiet hours' rows.
  defp section_msgids do
    [
      dpgettext_noop("mobile", "settings_notify_me", "Notify me"),
      dpgettext_noop("mobile", "settings_decisions", "Decisions"),
      dpgettext_noop("mobile", "settings_updates", "Updates"),
      dpgettext_noop("mobile", "settings_custom", "Custom"),
      dpgettext_noop(
        "mobile",
        "settings_custom_detail",
        "Your switches below follow neither preset"
      ),
      dpgettext_noop("mobile", "settings_quiet_starts", "Starts"),
      dpgettext_noop("mobile", "settings_quiet_ends", "Ends"),
      dpgettext_noop("mobile", "settings_time_zone", "Time zone"),
      dpgettext_noop("mobile", "settings_time_zone_search", "Search time zones"),
      dpgettext_noop("mobile", "settings_time_zone_search_prompt", "Search"),
      dpgettext_noop("mobile", "settings_time_zone_none", "No time zone matches “%{query}”")
    ]
  end

  # The eleven switches' names: four decisions, then seven updates. Android
  # gets the last two later (`Kanban.Mobile.AndroidStrings.ios_only/0`).
  defp event_msgids do
    [
      dpgettext_noop("mobile", "settings_event_review_requested", "Review requested"),
      dpgettext_noop("mobile", "settings_event_task_unclaimed", "Task released"),
      dpgettext_noop("mobile", "settings_event_claim_expired", "Claim expired"),
      dpgettext_noop("mobile", "settings_event_after_goal_failed", "Goal hook failed"),
      dpgettext_noop("mobile", "settings_event_task_reviewed", "Review recorded"),
      dpgettext_noop("mobile", "settings_event_goal_completed", "Goal completed"),
      dpgettext_noop("mobile", "settings_event_target_status_changed", "Target status changed"),
      dpgettext_noop("mobile", "settings_event_mentioned", "Mentioned"),
      dpgettext_noop("mobile", "settings_event_agent_waiting", "Agent waiting"),
      dpgettext_noop("mobile", "settings_event_agent_hook_failed", "Hook failed"),
      dpgettext_noop("mobile", "settings_event_agent_silent", "Agent silent")
    ]
  end

  # The line under each switch's name.
  defp event_detail_msgids do
    [
      dpgettext_noop(
        "mobile",
        "settings_event_review_requested_detail",
        "An agent finished a task that needs you"
      ),
      dpgettext_noop(
        "mobile",
        "settings_event_task_unclaimed_detail",
        "An agent gave a task back with a reason"
      ),
      dpgettext_noop(
        "mobile",
        "settings_event_claim_expired_detail",
        "An agent held a task for 60 min with no update"
      ),
      dpgettext_noop(
        "mobile",
        "settings_event_after_goal_failed_detail",
        "The after_goal hook did not finish"
      ),
      dpgettext_noop(
        "mobile",
        "settings_event_task_reviewed_detail",
        "A reviewer approved your task or asked for changes"
      ),
      dpgettext_noop(
        "mobile",
        "settings_event_goal_completed_detail",
        "Every task in one of your goals is done"
      ),
      dpgettext_noop(
        "mobile",
        "settings_event_target_status_changed_detail",
        "A target you own is at risk or missed its date"
      ),
      dpgettext_noop(
        "mobile",
        "settings_event_mentioned_detail",
        "Someone mentioned you in a comment"
      ),
      dpgettext_noop(
        "mobile",
        "settings_event_agent_waiting_detail",
        "An agent you follow has waited 2 min for you"
      ),
      dpgettext_noop(
        "mobile",
        "settings_event_agent_hook_failed_detail",
        "An agent you follow fails a hook"
      ),
      dpgettext_noop(
        "mobile",
        "settings_event_agent_silent_detail",
        "An agent you follow stops sending signals while working on a task"
      )
    ]
  end

  # The links, this device, Sign out and its confirmation, and the foot note.
  defp device_msgids do
    [
      dpgettext_noop("mobile", "settings_system_sounds", "Sounds and banners in iOS Settings"),
      dpgettext_noop(
        "mobile",
        "settings_android_sounds",
        "Sound and vibration for each event in Android settings"
      ),
      dpgettext_noop("mobile", "settings_this_device", "This device"),
      dpgettext_noop("mobile", "settings_signed_in", "Signed in %{date}"),
      dpgettext_noop(
        "mobile",
        "settings_signed_in_admin",
        "Signed in %{date} · your admin can sign it out"
      ),
      dpgettext_noop("mobile", "settings_manage_devices", "Manage your other devices on the web"),
      dpgettext_noop("mobile", "settings_account", "Account"),
      dpgettext_noop("mobile", "settings_privacy_policy", "Privacy Policy"),
      dpgettext_noop("mobile", "settings_delete_account", "Delete your account"),
      dpgettext_noop("mobile", "settings_sign_out", "Sign out of this device"),
      dpgettext_noop("mobile", "settings_sign_out_title", "Sign out of this device?"),
      dpgettext_noop(
        "mobile",
        "settings_sign_out_message",
        "You'll need to sign in again to use Stride here, " <>
          "and this device stops getting notifications."
      ),
      dpgettext_noop("mobile", "settings_sign_out_confirm", "Sign out"),
      dpgettext_noop("mobile", "settings_cancel", "Cancel"),
      dpgettext_noop("mobile", "settings_time_save", "Save"),
      dpgettext_noop("mobile", "settings_signing_out", "Signing out…"),
      dpgettext_noop(
        "mobile",
        "settings_follows_ios",
        "Language and light or dark follow your iOS settings."
      ),
      dpgettext_noop(
        "mobile",
        "settings_follows_android",
        "Language and light or dark follow your Android settings."
      )
    ]
  end

  # What a failed save or load says.
  defp notice_msgids do
    [
      dpgettext_noop(
        "mobile",
        "settings_not_saved",
        "That change wasn't saved. Check your connection and try again."
      ),
      dpgettext_noop(
        "mobile",
        "settings_quiet_same_time",
        "Quiet hours can't start and end at the same time, so that change wasn't saved."
      ),
      dpgettext_noop(
        "mobile",
        "settings_zone_unknown",
        "Stride doesn't know that time zone, so it wasn't saved."
      ),
      dpgettext_noop(
        "mobile",
        "settings_plan_required",
        "Notification settings are part of the Organization plan."
      ),
      dpgettext_noop("mobile", "settings_loading", "Loading your settings"),
      dpgettext_noop("mobile", "settings_load_failed", "Your settings couldn't be loaded."),
      dpgettext_noop("mobile", "settings_retry", "Try again"),
      dpgettext_noop(
        "mobile",
        "settings_offline_nothing",
        "You're offline, and no settings are saved on this device yet."
      ),
      dpgettext_noop(
        "mobile",
        "settings_needs_connection",
        "Changing these needs a connection."
      )
    ]
  end
end
