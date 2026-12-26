defmodule KanbanWeb.TaskLive.CommentDrafts do
  @moduledoc """
  The unsaved text and files of a `KanbanWeb.TaskLive.CommentThreadComponent`:
  a new comment in the composer, the files staged in it, and the open edit of a
  comment (`KanbanWeb.TaskLive.CommentEditing`).

  The text is kept in the thread's assigns as it is typed. When a load of the
  thread finds that the viewer can no longer send it, `keep_unsent/3` keeps it,
  and the thread shows it to be copied
  (`KanbanWeb.TaskLive.Components.CommentComposer.unsent/1`):

    * `:unsent` — why there is no composer any more, `:task_gone` or
      `:no_access`, or `nil`. The text itself stays in `:comment_form`.
    * `:unsent_edit` — the `:text` of an edit that a load closed and the
      `:reason`, which can also be `:comment_gone`, or `nil`.
  """
  import Phoenix.Component, only: [assign: 3, to_form: 2]
  import Phoenix.LiveView, only: [send_update: 2]

  alias Kanban.Tasks.TaskComment
  alias KanbanWeb.TaskLive.AttachmentUploads
  alias KanbanWeb.TaskLive.CommentAttachments
  alias KanbanWeb.TaskLive.CommentEditing
  alias Phoenix.LiveView.Socket

  @type before_load :: %{composer?: boolean(), edit: String.t()}

  @doc """
  `true` when the thread's assigns hold something a close would lose: text in
  the composer or kept to be copied, a staged file, or an open edit whose text
  was changed.
  """
  @spec dirty?(map()) :: boolean()
  def dirty?(assigns) do
    written?(assigns) or staged(assigns) != [] or CommentEditing.changed?(assigns) or
      not is_nil(Map.get(assigns, :unsent_edit))
  end

  @doc "Starts the thread with nothing written, staged, edited or kept."
  @spec reset(Socket.t()) :: Socket.t()
  def reset(socket) do
    socket
    |> cancel_staged()
    |> put(%{})
    |> assign(:unsent, nil)
    |> discard_edit()
    |> CommentEditing.close()
  end

  @doc "Puts the submitted or typed `params` in the composer, with no errors shown."
  @spec put(Socket.t(), map()) :: Socket.t()
  def put(socket, params),
    do: put_changeset(socket, TaskComment.changeset(%TaskComment{}, params))

  @doc "Puts a refused `changeset` in the composer, which then shows its errors."
  @spec put_changeset(Socket.t(), Ecto.Changeset.t()) :: Socket.t()
  def put_changeset(socket, changeset),
    do: assign(socket, :comment_form, to_form(changeset, id: "#{socket.assigns.id}-composer"))

  @doc "The text of the composer or edit `form`, or an empty string when it is blank."
  @spec text(Phoenix.HTML.Form.t()) :: String.t()
  def text(form) do
    case form[:content].value do
      text when is_binary(text) -> if String.trim(text) == "", do: "", else: text
      _none -> ""
    end
  end

  @doc "The names to show for the files staged in the composer, the first chosen first."
  @spec file_names(map()) :: [String.t()]
  def file_names(assigns),
    do: assigns |> staged() |> Enum.map(&AttachmentUploads.display_name(&1.client_name))

  @doc """
  What a load of the thread must not lose, read before it: whether the viewer
  has a composer (or the box that replaced it), and the changed text of an open
  edit. A viewer who never had a composer has nothing to keep.
  """
  @spec before_load(map()) :: before_load()
  def before_load(assigns) do
    edit = if CommentEditing.changed?(assigns), do: text(assigns.edit_form), else: ""
    %{composer?: composer?(assigns), edit: edit}
  end

  @doc """
  Sets `:unsent` and `:unsent_edit` after a load of the thread. `before` is
  `before_load/1` of the assigns before it, and `result` what
  `Kanban.Tasks.list_comment_thread/2` returned.
  """
  @spec keep_unsent(Socket.t(), before_load(), {:ok, map()} | {:error, :not_found}) ::
          Socket.t()
  def keep_unsent(socket, before, result) do
    reason = refusal(result)

    socket
    |> assign(:unsent, if(before.composer?, do: reason))
    |> keep_edit(before.edit, reason || :comment_gone)
  end

  @doc "Drops the text of an edit that was kept to be copied."
  @spec discard_edit(Socket.t()) :: Socket.t()
  def discard_edit(socket), do: assign(socket, :unsent_edit, nil)

  @doc """
  Tells the task form around the thread (`:host_form`) when the thread starts or
  stops holding something unsaved. Only what the viewer can still finish or
  clear counts, so a viewer without a composer never holds the form back.
  """
  @spec report_unsaved(Socket.t()) :: Socket.t()
  def report_unsaved(%{assigns: %{host_form: nil}} = socket), do: socket

  def report_unsaved(%{assigns: %{host_form: form, can_comment: can_comment} = assigns} = socket) do
    unsaved? = can_comment and dirty?(assigns)

    if unsaved? != Map.get(assigns, :reported_unsaved?, false),
      do: send_update(form, unsaved_comment?: unsaved?)

    assign(socket, :reported_unsaved?, unsaved?)
  end

  defp refusal({:error, :not_found}), do: :task_gone
  defp refusal({:ok, %{can_comment: false}}), do: :no_access
  defp refusal({:ok, _thread}), do: nil

  # Only an edit that this load closed: one still open keeps its own text. A text
  # kept earlier and not dismissed stays above the new one.
  defp keep_edit(%{assigns: %{editing_id: nil} = assigns} = socket, text, reason)
       when text != "" do
    text = if kept = assigns[:unsent_edit], do: kept.text <> "\n\n" <> text, else: text
    assign(socket, :unsent_edit, %{text: text, reason: reason})
  end

  defp keep_edit(socket, _text, _reason), do: socket

  defp cancel_staged(socket) do
    socket.assigns
    |> staged()
    |> Enum.reduce(socket, &CommentAttachments.cancel_entry(&2, &1.ref))
  end

  # With neither a composer nor the box that replaced it there is no text to lose.
  defp written?(assigns), do: composer?(assigns) and text(assigns.comment_form) != ""

  defp composer?(assigns),
    do: Map.get(assigns, :can_comment, false) or not is_nil(Map.get(assigns, :unsent))

  defp staged(%{uploads: %{comment_attachments: %{entries: entries}}}), do: entries
  defp staged(_assigns), do: []
end
