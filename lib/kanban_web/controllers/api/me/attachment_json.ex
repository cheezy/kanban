defmodule KanbanWeb.API.Me.AttachmentJSON do
  @moduledoc """
  One attachment as the app sees it (W3444): `MeTaskAttachment` in
  `priv/openapi/stride-api.json`.

  It is the agent API's object (`KanbanWeb.API.TaskAttachmentJSON`) without
  `download_url`, which names a route that takes an agent's token and not a
  device's. No storage detail or uploader field is rendered.
  """

  alias Kanban.Attachments.TaskAttachment
  alias KanbanWeb.API.TaskAttachmentJSON

  @doc "The body of a stored upload."
  @spec create(%{attachment: TaskAttachment.t()}) :: map()
  def create(%{attachment: attachment}), do: %{data: attachment(attachment)}

  @doc "One attachment, with its seven keys."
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
  end
end
