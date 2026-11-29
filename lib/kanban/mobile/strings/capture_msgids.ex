defmodule Kanban.Mobile.Strings.CaptureMsgids do
  @moduledoc """
  Lists the `mobile` strings of the New task sheet (design section 6.11,
  W2805), for `Kanban.Mobile.Strings.Msgids`: the form, the confirmation
  after a save and why a save was refused. Add a string here, then run
  `MIX_ENV=test mix gettext.extract --merge` and translate it in every locale.
  """
  use Gettext, backend: KanbanWeb.Gettext

  @doc """
  The English text of the New task sheet's strings. Cancel, Save, Board, Type,
  Work, Defect and Title are copied from the web's default domain; the rest
  are the app's own.
  """
  @spec msgids() :: [String.t()]
  def msgids do
    Enum.concat([capture_form_msgids(), capture_outcome_msgids()])
  end

  # The form: its buttons, the board, the type, the two fields and the
  # dictation hint.
  defp capture_form_msgids do
    [
      dpgettext_noop("mobile", "capture_cancel", "Cancel"),
      dpgettext_noop("mobile", "capture_save", "Save"),
      dpgettext_noop("mobile", "capture_board", "Board"),
      dpgettext_noop("mobile", "capture_type", "Type"),
      dpgettext_noop("mobile", "capture_work", "Work"),
      dpgettext_noop("mobile", "capture_defect", "Defect"),
      dpgettext_noop("mobile", "capture_title", "Title"),
      dpgettext_noop("mobile", "capture_about", "One sentence about it"),
      dpgettext_noop("mobile", "capture_dictate", "Dictate with the keyboard's microphone"),
      dpgettext_noop("mobile", "capture_loading", "Loading boards"),
      dpgettext_noop("mobile", "capture_no_boards", "There's no board you can add a task to."),
      dpgettext_noop("mobile", "capture_needs_connection", "Saving needs a connection.")
    ]
  end

  # The confirmation after a save, and why one was refused.
  defp capture_outcome_msgids do
    [
      dpgettext_noop(
        "mobile",
        "capture_saved",
        "Saved in %{board} Backlog. Add acceptance criteria and key files on the web before you move it to Ready."
      ),
      dpgettext_noop(
        "mobile",
        "capture_forbidden",
        "You can only read this board, so the task wasn't saved."
      ),
      dpgettext_noop(
        "mobile",
        "capture_board_gone",
        "This board is no longer shared with you, so the task wasn't saved."
      ),
      dpgettext_noop(
        "mobile",
        "capture_no_backlog",
        "This board has no Backlog column, so the task wasn't saved."
      ),
      dpgettext_noop(
        "mobile",
        "capture_backlog_full",
        "Backlog has no room for this task under its WIP limit, so it wasn't saved."
      ),
      dpgettext_noop(
        "mobile",
        "capture_plan_required",
        "The Stride app is available to boards in an Organization, so the task wasn't saved."
      ),
      dpgettext_noop("mobile", "capture_failed", "The task couldn't be saved. Try again.")
    ]
  end
end
