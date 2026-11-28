defmodule Kanban.Mobile.Strings.BoardMsgids do
  @moduledoc """
  Lists the `mobile` strings of the Boards tab, for
  `Kanban.Mobile.Strings.Msgids`: its header and board picker, its column
  chips and its cards (W2803). Add a string here, in the list for its part of
  the screen, then run `MIX_ENV=test mix gettext.extract --merge` and
  translate it in every locale.
  """
  use Gettext, backend: KanbanWeb.Gettext

  @doc """
  The English text of the Boards tab's strings: the header and picker, the
  columns, then the cards.
  """
  @spec msgids() :: [String.t() | {String.t(), String.t()}]
  def msgids do
    Enum.concat([board_header_msgids(), board_column_msgids(), board_card_msgids()])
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

  # A card's counts, as design section 6.9 reads them.
  defp board_card_msgids do
    [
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
end
