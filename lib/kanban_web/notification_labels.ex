defmodule KanbanWeb.NotificationLabels do
  @moduledoc """
  Human-readable, translated wording for notifications, shared by the email,
  the inbox, the unsubscribe page and the preferences page.

  `category/1` names a whole category of notifications and `description/1`
  says when it is sent (the preferences page shows both); `detail/1` words the
  event-specific facts stored on one notification, so it is translated at
  render time rather than stored as text. Free text (review notes, an unclaim
  reason) stays raw in the body, which `detail/1` may introduce but never
  copies.

  Each clause calls `gettext/1` with a literal so the strings are extracted;
  every type in `Kanban.Notifications.event_types/0` must have a `category/1`
  clause.
  """

  use Gettext, backend: KanbanWeb.Gettext

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.Notifications.Notification

  @access_levels ~w(owner modify read_only)
  @hooks ActivityEvent.hook_steps() ++ ActivityEvent.result_steps()

  @doc """
  Returns the translated category name for an event type, e.g.
  `"Review requests"` for `:review_requested`.
  """
  @spec category(atom()) :: String.t()
  def category(:review_requested), do: gettext("Review requests")
  def category(:task_assigned), do: gettext("Task assignments")
  def category(:claim_expired), do: gettext("Expired claims")
  def category(:goal_completed), do: gettext("Completed goals")
  def category(:weekly_digest), do: gettext("Weekly digest")
  def category(:comment_added), do: gettext("Comments")
  def category(:mentioned), do: gettext("Mentions")
  def category(:task_reviewed), do: gettext("Review results")
  def category(:task_unclaimed), do: gettext("Unclaimed tasks")
  def category(:board_access_changed), do: gettext("Board access changes")
  def category(:after_goal_failed), do: gettext("After-goal hook failures")
  def category(:target_status_changed), do: gettext("Delivery target status")
  def category(:program_status_changed), do: gettext("Program status")
  def category(:agent_hook_failed), do: gettext("Followed agent hook failures")
  def category(:agent_silent), do: gettext("Followed agent silent")
  def category(:agent_task_completed), do: gettext("Followed agent completed tasks")
  def category(:agent_waiting), do: gettext("Followed agent waiting for you")

  @doc """
  Returns a short translated sentence saying when an event type is sent,
  shown under its category on the preferences page.
  """
  @spec description(atom()) :: String.t()
  def description(:review_requested),
    do: gettext("A task you can review is waiting in the review queue.")

  def description(:task_reviewed),
    do: gettext("A reviewer approved or requested changes on your task.")

  def description(:task_assigned), do: gettext("Someone assigns a task to you.")

  def description(:task_unclaimed),
    do: gettext("An agent releases a task it had claimed for you.")

  def description(:claim_expired),
    do: gettext("An agent's claim on your task expires before it is finished.")

  def description(:goal_completed), do: gettext("A goal you created or own reaches Done.")

  def description(:after_goal_failed),
    do: gettext("A goal's after_goal hook fails on the agent's machine.")

  def description(:target_status_changed),
    do: gettext("A delivery target you own becomes at risk or misses its date.")

  def description(:program_status_changed),
    do: gettext("A program you own becomes at risk or misses its date.")

  def description(:agent_hook_failed), do: gettext("An agent you follow fails a hook.")

  def description(:agent_silent),
    do: gettext("An agent you follow stops sending signals while working on a task.")

  def description(:agent_task_completed), do: gettext("An agent you follow completes a task.")

  def description(:agent_waiting),
    do: gettext("An agent you follow has waited two minutes for its user.")

  def description(:board_access_changed),
    do: gettext("You are added to or removed from a board, or your access changes.")

  def description(:comment_added), do: gettext("Someone comments on your task.")
  def description(:mentioned), do: gettext("Someone mentions you in a comment.")

  def description(:weekly_digest),
    do: gettext("A weekly summary of activity on your boards.")

  @doc """
  Returns the translated detail line for a notification, or `nil` when its
  event type has none:

    * `:after_goal_failed` — the exit code and, when known, the duration in
      milliseconds;
    * `:task_reviewed` — the review outcome, approved or changes requested;
    * `:task_unclaimed` — that the task went back to Ready, introducing the
      reason in the body when there is one;
    * `:board_access_changed` — that the user was added (with their access
      level), had their access changed (with the new level) or was removed,
      plus how many API tokens a removal or a downgrade to read-only revoked
      (left out when none were);
    * `:target_status_changed` and `:program_status_changed` — that the
      target or program became at risk of missing its date or missed it,
      with the date;
    * `:agent_hook_failed` — which hook failed;
    * `:agent_silent` and `:agent_task_completed` — what the followed agent
      did;
    * `:agent_waiting` — whether the followed agent needs permission or asked
      a question, never what it asked.
  """
  @spec detail(Notification.t()) :: String.t() | nil
  def detail(%Notification{
        event_type: :after_goal_failed,
        metadata: %{"exit_code" => code, "duration_ms" => ms}
      })
      when is_integer(code) and is_integer(ms),
      do: gettext("Exit code %{code} after %{ms} ms", code: code, ms: ms)

  def detail(%Notification{event_type: :after_goal_failed, metadata: %{"exit_code" => code}})
      when is_integer(code),
      do: gettext("Exit code %{code}", code: code)

  def detail(%Notification{event_type: :task_reviewed, metadata: %{"outcome" => "approved"}}),
    do: gettext("Approved")

  def detail(%Notification{
        event_type: :task_reviewed,
        metadata: %{"outcome" => "changes_requested"}
      }),
      do: gettext("Changes requested")

  def detail(%Notification{
        event_type: :task_unclaimed,
        metadata: %{"released_by_owner" => true}
      }),
      do: gettext("Released by the board owner")

  def detail(%Notification{event_type: :task_unclaimed, body: body})
      when is_binary(body) and body != "",
      do: gettext("Returned to Ready. Reason:")

  def detail(%Notification{event_type: :task_unclaimed}), do: gettext("Returned to Ready")

  def detail(%Notification{event_type: :board_access_changed, metadata: metadata}),
    do: board_access_detail(metadata)

  def detail(%Notification{event_type: type, metadata: metadata})
      when type in [:target_status_changed, :program_status_changed],
      do: target_status_detail(metadata)

  def detail(%Notification{event_type: :agent_hook_failed, metadata: %{"hook" => hook}})
      when hook in @hooks,
      do: gettext("The %{hook} hook failed.", hook: hook)

  def detail(%Notification{event_type: :agent_silent}),
    do: gettext("The agent went Silent on this task.")

  def detail(%Notification{event_type: :agent_task_completed}),
    do: gettext("The agent completed this task.")

  def detail(%Notification{event_type: :agent_waiting, metadata: metadata}),
    do: waiting_detail(metadata)

  def detail(_notification), do: nil

  defp waiting_detail(%{"kind" => "permission"}),
    do: gettext("The agent needs permission to go on with this task.")

  defp waiting_detail(%{"kind" => "question"}),
    do: gettext("The agent asked a question and is waiting for the answer.")

  defp waiting_detail(_metadata), do: gettext("The agent is waiting for its user.")

  defp board_access_detail(%{"change" => "removed", "tokens_revoked" => 0}),
    do: gettext("You were removed from this board.")

  defp board_access_detail(%{"change" => "removed", "tokens_revoked" => count})
       when is_integer(count) and count > 0,
       do:
         ngettext(
           "You were removed from this board. %{count} API token was revoked.",
           "You were removed from this board. %{count} API tokens were revoked.",
           count
         )

  defp board_access_detail(%{"change" => "added", "access" => access})
       when access in @access_levels,
       do: gettext("You were added with %{access} access.", access: access_label(access))

  defp board_access_detail(%{
         "change" => "access_changed",
         "access" => "read_only",
         "tokens_revoked" => count
       })
       when is_integer(count) and count > 0,
       do:
         ngettext(
           "Your access changed to %{access}. %{count} API token was revoked.",
           "Your access changed to %{access}. %{count} API tokens were revoked.",
           count,
           access: access_label("read_only")
         )

  defp board_access_detail(%{"change" => "access_changed", "access" => access})
       when access in @access_levels,
       do: gettext("Your access changed to %{access}.", access: access_label(access))

  defp board_access_detail(_metadata), do: nil

  defp target_status_detail(%{"status" => "at_risk", "target_date" => date})
       when is_binary(date),
       do: gettext("At risk of missing its target date of %{date}.", date: date)

  defp target_status_detail(%{"status" => "missed", "target_date" => date})
       when is_binary(date),
       do: gettext("Missed its target date of %{date}.", date: date)

  defp target_status_detail(%{"status" => "at_risk"}),
    do: gettext("At risk of missing its target date.")

  defp target_status_detail(%{"status" => "missed"}), do: gettext("Missed its target date.")
  defp target_status_detail(_metadata), do: nil

  # The same labels the board membership page shows.
  defp access_label("owner"), do: gettext("Owner")
  defp access_label("modify"), do: gettext("Can Edit")
  defp access_label("read_only"), do: gettext("Read Only")
end
