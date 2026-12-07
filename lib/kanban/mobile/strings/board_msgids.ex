defmodule Kanban.Mobile.Strings.BoardMsgids do
  @moduledoc """
  Lists the `mobile` strings of the Boards tab, for
  `Kanban.Mobile.Strings.Msgids`: its header and board picker, its column
  chips and its cards (W2803), the goal cards over a goal's tasks (W3033),
  and promoting Backlog cards and goals to Ready (W2804, W3034). Add a string here, in the list for its part of
  the screen, then run `MIX_ENV=test mix gettext.extract --merge` and
  translate it in every locale.
  """
  use Gettext, backend: KanbanWeb.Gettext

  @doc """
  The English text of the Boards tab's strings: the header and picker, the
  columns, the cards, then promoting cards to Ready and what came of it.
  """
  @spec msgids() :: [String.t() | {String.t(), String.t()}]
  def msgids do
    Enum.concat([
      board_header_msgids(),
      board_column_msgids(),
      board_card_msgids(),
      board_promote_msgids(),
      board_promote_outcome_msgids()
    ])
  end

  # The header, its status line and the board picker's groups.
  defp board_header_msgids do
    [
      dpgettext_noop("mobile", "boards_loading", "Loading boards"),
      dpgettext_noop(
        "mobile",
        "boards_empty",
        "No boards yet. Boards shared with you on the web show here."
      ),
      dpgettext_noop("mobile", "boards_choose", "Choose a board"),
      dpgettext_noop("mobile", "boards_group_personal", "Personal"),
      dpgettext_noop("mobile", "boards_group_shared", "Shared with you"),
      dpgettext_noop("mobile", "boards_read_only", "Read-only"),
      dpgettext_noop("mobile", "boards_board_gone", "That board is no longer shared with you."),
      dpgettext_noop("mobile", "boards_status", "%{idle} · %{ready}"),
      dpgettext_noop("mobile", "boards_ready_empty", "Ready is empty"),
      dpngettext_noop(
        "mobile",
        "boards_idle_agents",
        "%{count} agent idle",
        "%{count} agents idle"
      ),
      dpngettext_noop(
        "mobile",
        "boards_ready_count",
        "%{count} task in Ready",
        "%{count} tasks in Ready"
      )
    ]
  end

  # The column chips, Done behind its own chip, and a column's states.
  defp board_column_msgids do
    [
      dpgettext_noop("mobile", "boards_column_backlog", "Backlog"),
      dpgettext_noop("mobile", "boards_column_ready", "Ready"),
      dpgettext_noop("mobile", "boards_column_doing", "Doing"),
      dpgettext_noop("mobile", "boards_column_review", "Review"),
      dpgettext_noop("mobile", "boards_column_done", "Done"),
      dpgettext_noop("mobile", "boards_column_loading", "Loading cards"),
      dpgettext_noop("mobile", "boards_column_empty", "Nothing in %{column}."),
      dpgettext_noop("mobile", "boards_done_read_only", "Done is read-only."),
      dpgettext_noop("mobile", "boards_show_more", "Show more")
    ]
  end

  # A card's counts, as design section 6.9 reads them, and what VoiceOver
  # reads for a goal's card over its tasks (W3033).
  defp board_card_msgids do
    [
      dpgettext_noop("mobile", "boards_goal_card", "Goal %{identifier}, %{title}, %{progress}"),
      dpgettext_noop("mobile", "boards_no_security", "No security notes"),
      dpngettext_noop(
        "mobile",
        "boards_card_criteria",
        "%{count} criterion",
        "%{count} criteria"
      ),
      dpngettext_noop("mobile", "boards_card_files", "%{count} key file", "%{count} key files"),
      dpngettext_noop(
        "mobile",
        "boards_card_security",
        "%{count} security note",
        "%{count} security notes"
      )
    ]
  end

  # Choosing Backlog cards, the Review them before Done switch and the Move
  # button (design 6.9).
  defp board_promote_msgids do
    [
      dpgettext_noop("mobile", "boards_promote_heading", "Choose what agents can pick up"),
      dpgettext_noop("mobile", "boards_promote_select", "Select %{identifier}"),
      dpgettext_noop(
        "mobile",
        "boards_promote_goal_hint",
        "Moves all of this goal's Backlog tasks to Ready."
      ),
      dpgettext_noop("mobile", "boards_promote_with_goal", "Picked with its goal"),
      dpgettext_noop("mobile", "boards_promote_review", "Review them before Done"),
      dpgettext_noop(
        "mobile",
        "boards_promote_review_detail",
        "Sets needs_review on the selected tasks"
      ),
      dpgettext_noop("mobile", "boards_promote_clear", "Clear"),
      dpgettext_noop(
        "mobile",
        "boards_promote_offline",
        "Moving tasks to Ready needs a connection."
      ),
      dpngettext_noop(
        "mobile",
        "boards_promote_move",
        "Move %{count} to Ready",
        "Move %{count} to Ready"
      )
    ]
  end

  # What a promote did, or why it moved nothing: the server moves all of the
  # chosen tasks or none of them.
  defp board_promote_outcome_msgids do
    [
      dpngettext_noop(
        "mobile",
        "boards_promote_moved",
        "Moved %{count} task to Ready.",
        "Moved %{count} tasks to Ready."
      ),
      dpngettext_noop(
        "mobile",
        "boards_promote_already",
        "%{count} was already in Ready.",
        "%{count} were already in Ready."
      ),
      dpgettext_noop("mobile", "boards_promote_moved_and_already", "%{moved} %{already}"),
      dpngettext_noop(
        "mobile",
        "boards_promote_not_promotable",
        "%{count} selected task can't move to Ready any more, so nothing moved.",
        "%{count} selected tasks can't move to Ready any more, so nothing moved."
      ),
      dpgettext_noop(
        "mobile",
        "boards_promote_conflict",
        "Someone else moved a task at the same time, so nothing moved. Try again."
      ),
      dpgettext_noop("mobile", "boards_promote_forbidden", "You can't move tasks on this board."),
      dpgettext_noop(
        "mobile",
        "boards_promote_full",
        "Ready has no room for these tasks under its WIP limit, so nothing moved."
      ),
      dpgettext_noop(
        "mobile",
        "boards_promote_no_ready",
        "This board has no Ready column, so nothing moved."
      ),
      dpgettext_noop(
        "mobile",
        "boards_promote_gone",
        "A selected task or goal was archived or moved to another board, or a selected goal has no task left in Backlog, so nothing moved."
      ),
      dpgettext_noop(
        "mobile",
        "boards_promote_goal_too_large",
        "The selected goals and tasks come to more than 100 tasks, so nothing moved."
      ),
      dpgettext_noop("mobile", "boards_promote_failed", "The tasks couldn't be moved. Try again.")
    ]
  end
end
