defmodule Kanban.Mobile.Strings.TaskMsgids do
  @moduledoc """
  Lists the `mobile` strings of the read-only task screen (W2802), for
  `Kanban.Mobile.Strings.Msgids`. Its five section headings and "No comments
  yet" read as the web's do; the rest are the app's own. Add a string here,
  then run `MIX_ENV=test mix gettext.extract --merge` and translate it in
  every locale.
  """
  use Gettext, backend: KanbanWeb.Gettext

  @doc "The English text of the task screen's strings."
  @spec msgids() :: [String.t()]
  def msgids do
    [
      dpgettext_noop("mobile", "task_title", "Task"),
      dpgettext_noop("mobile", "task_loading", "Loading the task"),
      dpgettext_noop("mobile", "task_description", "Description"),
      dpgettext_noop("mobile", "task_criteria", "Acceptance criteria"),
      dpgettext_noop("mobile", "task_key_files", "Key files"),
      dpgettext_noop("mobile", "task_security", "Security considerations"),
      dpgettext_noop("mobile", "task_comments", "Comments"),
      dpgettext_noop("mobile", "task_no_description", "No description"),
      dpgettext_noop("mobile", "task_no_criteria", "No acceptance criteria yet"),
      dpgettext_noop("mobile", "task_no_key_files", "No key files yet"),
      dpgettext_noop("mobile", "task_no_security", "No security considerations"),
      dpgettext_noop("mobile", "task_no_comments", "No comments yet"),
      dpgettext_noop("mobile", "task_older_comments", "Older comments are on the web"),
      dpgettext_noop("mobile", "task_gone", "This task is no longer on your boards."),
      dpgettext_noop("mobile", "task_archived", "This task was archived."),
      dpgettext_noop("mobile", "task_open_on_web_hint", "Opens this task on the web"),
      dpgettext_noop("mobile", "task_comment_posted", "%{date} at %{time}")
    ]
  end
end
