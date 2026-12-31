defmodule KanbanWeb.API.Me.AttachmentRefusal do
  @moduledoc """
  Why the app's photo upload was refused (W3444), or why its board's plan or
  storage could not give it a file it asked for (W3445), as an HTTP status and
  a JSON body: `error`, the code the app matches on, and `message`, a sentence
  it can show as it is.

  The sentences are the web's own
  (`KanbanWeb.TaskLive.AttachmentUploads.error_message/1`), in the current
  Gettext locale, which `KanbanWeb.API.Me.FallbackController` sets to the
  device's. The two the web has no use for are here: a request with no file
  or with several, and an `Idempotency-Key` used again for another file. The
  last is for the app's developer, so it stays in English, as its sibling for
  a captured task does.

  A changeset is a file name that cannot be kept. It is answered as
  `invalid_file` and never rendered, since its errors could quote the name.
  """
  use Gettext, backend: KanbanWeb.Gettext

  alias KanbanWeb.TaskLive.AttachmentUploads

  @answers %{
    incomplete: {:bad_request, "upload_incomplete"},
    unauthorized: {:forbidden, "Forbidden"},
    idempotency_key_reused: {:conflict, "idempotency_key_reused"},
    too_large: {:request_entity_too_large, "too_large"},
    not_multipart: {:unsupported_media_type, "unsupported_media_type"},
    file_missing: {:unprocessable_entity, "file_missing"},
    one_file_only: {:unprocessable_entity, "one_file_only"},
    empty: {:unprocessable_entity, "empty"},
    type_not_allowed: {:unprocessable_entity, "type_not_allowed"},
    type_mismatch: {:unprocessable_entity, "type_mismatch"},
    too_many_files: {:unprocessable_entity, "too_many_files"},
    unreadable: {:service_unavailable, "unreadable"},
    storage_unavailable: {:service_unavailable, "storage_unavailable"}
  }

  @doc "The status and the JSON body of the refusal `reason`."
  @spec answer(term()) :: {atom(), map()}
  def answer({:plan_required, :attachments} = reason),
    do: {:forbidden, "plan_required" |> body(reason) |> Map.put(:feature, "attachments")}

  def answer({:quota_exceeded, _held_bytes} = reason),
    do: {:unprocessable_entity, body("quota_exceeded", reason)}

  def answer(%Ecto.Changeset{} = changeset),
    do: {:unprocessable_entity, body("invalid_file", changeset)}

  def answer(reason) when is_map_key(@answers, reason) do
    {status, code} = Map.fetch!(@answers, reason)
    {status, body(code, reason)}
  end

  defp body(code, reason), do: %{error: code, message: message(reason)}

  defp message(reason) when reason in [:file_missing, :one_file_only],
    do: gettext("Send one file at a time.")

  defp message(:idempotency_key_reused),
    do: "This Idempotency-Key was already used for another file. Send a new key."

  defp message(:not_multipart), do: AttachmentUploads.error_message(:external_client_failure)
  defp message(reason), do: AttachmentUploads.error_message(reason)
end
