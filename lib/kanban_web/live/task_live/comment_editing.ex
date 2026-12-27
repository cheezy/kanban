defmodule KanbanWeb.TaskLive.CommentEditing do
  @moduledoc """
  The open edit of a `KanbanWeb.TaskLive.CommentThreadComponent`: which comment
  is being edited (`:editing_id`) and the form that holds its new text
  (`:edit_form`), kept as it is typed. At most one comment is edited at a time.

  `:edit_opened` is the stored text the edit started from, read by the server.
  A save is refused when the comment no longer holds it, since the same comment
  may be edited in another tab; `:edit_newer` is then the text it holds, which
  the thread shows and the next save replaces on purpose.

  Whether the viewer may edit a comment is read from the thread's loaded
  entries and is a hint only: `Kanban.Tasks.update_comment/3` decides again.
  """
  import Phoenix.Component, only: [assign: 2, to_form: 2]

  alias Kanban.Tasks
  alias Kanban.Tasks.TaskComment
  alias Phoenix.LiveView.Socket

  @doc "Opens the edit of `comment` with its stored text."
  @spec open(Socket.t(), TaskComment.t()) :: Socket.t()
  def open(socket, comment) do
    socket
    |> assign(editing_id: comment.id, edit_opened: comment.content, edit_newer: nil)
    |> put_changeset(TaskComment.changeset(comment, %{}))
  end

  @doc """
  Saves `params` as the new text of the comment being edited, on condition that
  it still holds the text the edit started from. Which comment and which text
  come from the open edit, never from the client.
  """
  @spec save(map(), map()) :: {:ok, TaskComment.t()} | {:error, term()}
  def save(%{editing_id: id, edit_opened: opened, current_scope: scope}, params),
    do: Tasks.update_comment(scope, %TaskComment{id: id}, params, opened: opened)

  @doc "Keeps the refused edit open over the `newer` text, which the next save replaces."
  @spec put_newer(Socket.t(), String.t()) :: Socket.t()
  def put_newer(socket, newer), do: assign(socket, edit_opened: newer, edit_newer: newer)

  @doc "Puts the typed or submitted `params` in the open edit; without one it does nothing."
  @spec put(Socket.t(), map()) :: Socket.t()
  def put(socket, params) do
    case entry(socket.assigns) do
      %{comment: comment} -> put_changeset(socket, TaskComment.changeset(comment, params))
      nil -> socket
    end
  end

  @doc "Puts a `changeset` in the open edit's form, which shows its errors when it was refused."
  @spec put_changeset(Socket.t(), Ecto.Changeset.t()) :: Socket.t()
  def put_changeset(%{assigns: %{id: id, editing_id: editing_id}} = socket, changeset),
    do: assign(socket, edit_form: to_form(changeset, id: "#{id}-edit-#{editing_id}"))

  @doc "Closes the edit."
  @spec close(Socket.t()) :: Socket.t()
  def close(socket),
    do: assign(socket, editing_id: nil, edit_form: nil, edit_opened: nil, edit_newer: nil)

  @doc "The loaded entry of the comment a client named by `raw_id`, or `nil`."
  @spec find_entry(map(), term()) :: map() | nil
  def find_entry(%{entries: entries}, raw_id) when is_binary(raw_id) do
    case Integer.parse(raw_id) do
      {id, ""} -> Enum.find(entries, &(&1.comment.id == id))
      _invalid -> nil
    end
  end

  def find_entry(_assigns, _raw_id), do: nil

  @doc "The loaded entry of the comment being edited, or `nil`."
  @spec entry(map()) :: map() | nil
  def entry(%{editing_id: id, entries: entries}) when is_integer(id),
    do: Enum.find(entries, &(&1.comment.id == id))

  def entry(_not_editing), do: nil

  @doc "`true` when the open edit's text differs from the text it started from."
  @spec changed?(map()) :: boolean()
  def changed?(%{editing_id: id, edit_form: form, edit_opened: opened}) when is_integer(id),
    do: not TaskComment.same_text?(form[:content].value, opened)

  def changed?(_not_editing), do: false

  @doc """
  Closes the edit after a load of the thread, unless its comment is still there
  and the viewer may still edit it.
  """
  @spec close_unless_editable(Socket.t()) :: Socket.t()
  def close_unless_editable(socket) do
    case entry(socket.assigns) do
      %{can_edit: true} -> socket
      _gone_or_refused -> close(socket)
    end
  end
end
