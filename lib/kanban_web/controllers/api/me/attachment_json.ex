defmodule KanbanWeb.API.Me.AttachmentJSON do
  @moduledoc """
  One attachment as the app sees it (W3444): `MeTaskAttachment` in
  `priv/openapi/stride-api.json`, the answer to an upload and each item of
  the lists in a task's detail and in a review (W3445).

  It is the agent API's object (`KanbanWeb.API.TaskAttachmentJSON`) without
  `download_url`, which names a route that takes an agent's token and not a
  device's, and with `uploaded_by_name`. The app fetches the bytes with
  `GET /api/me/tasks/:id/attachments/:attachment_id`. No storage key, path or
  byte of the file is rendered.

  `uploaded_by_name` is the person's name, or their email address when they
  have none, as the web shows it. It is `null` when nobody can be named: the
  account was deleted, or an import could not match the file's author to a
  person. The app then says so in its own language.
  """

  alias Kanban.Accounts.User
  alias Kanban.Attachments.TaskAttachment
  alias KanbanWeb.API.TaskAttachmentJSON

  @doc "The body of a stored upload."
  @spec create(%{attachment: TaskAttachment.t()}) :: map()
  def create(%{attachment: attachment}), do: %{data: attachment(attachment)}

  @doc "One attachment, with its eight keys. It needs `:uploaded_by` loaded."
  @spec attachment(TaskAttachment.t()) :: map()
  def attachment(%TaskAttachment{} = attachment) do
    attachment
    |> TaskAttachmentJSON.attachment()
    |> Map.take([
      :id,
      :filename,
      :content_type,
      :byte_size,
      :sha256,
      :comment_id,
      :uploaded_at
    ])
    |> Map.put(:uploaded_by_name, uploader_name(attachment.uploaded_by))
  end

  defp uploader_name(%User{name: name}) when is_binary(name) and name != "", do: name
  defp uploader_name(%User{email: email}), do: email
  defp uploader_name(nil), do: nil
end
