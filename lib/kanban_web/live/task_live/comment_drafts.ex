defmodule KanbanWeb.TaskLive.CommentDrafts do
  @moduledoc """
  The unsaved text and files of a `KanbanWeb.TaskLive.CommentThreadComponent`,
  for the host that asks before it discards them.
  """
  alias KanbanWeb.TaskLive.CommentAttachments

  @doc """
  `true` when the thread's assigns hold something a close would lose: text in
  the composer, a staged file, or an open edit whose text was changed.
  """
  @spec dirty?(map()) :: boolean()
  def dirty?(assigns), do: composer?(assigns) or staged(assigns) != [] or edited?(assigns)

  @doc "Cancels every file staged in the composer."
  @spec cancel_staged(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def cancel_staged(socket) do
    socket.assigns
    |> staged()
    |> Enum.reduce(socket, &CommentAttachments.cancel_entry(&2, &1.ref))
  end

  # Without a composer (the viewer may not comment) there is nothing to lose.
  defp composer?(%{can_comment: true, comment_form: form}),
    do: form[:content].value |> to_string() |> String.trim() != ""

  defp composer?(_assigns), do: false

  defp staged(%{uploads: %{comment_attachments: %{entries: entries}}}), do: entries
  defp staged(_assigns), do: []

  defp edited?(%{editing_id: id, edit_form: form, entries: entries}) when is_integer(id) do
    Enum.any?(entries, fn %{comment: comment} ->
      comment.id == id and normalize(form[:content].value) != normalize(comment.content)
    end)
  end

  defp edited?(_assigns), do: false

  # A browser sends a textarea's line breaks as CRLF.
  defp normalize(text), do: text |> to_string() |> String.replace("\r\n", "\n")
end
