defmodule Kanban.Devices.IdempotencyKey do
  @moduledoc """
  An `Idempotency-Key` a device sent with one review decision, one captured
  task or one attached photo, ready to look up and store
  (`Kanban.Devices.Nonces.idempotency_key/6`, `capture_key/3` and
  `attachment_key/4` there).

  It carries the device, the hash the key is stored under (never the key
  itself), and `status` and `render`, the HTTP status and the function that
  turns the result into the JSON body it is stored with.

  A decision's body is exactly what the first request answered, and its
  request is part of `key_hash`. The body of a capture or an upload holds the
  id of the task or attachment it made and `request_hash`, the digest of the
  request the key was sent with, and never the task's title or text or the
  file's name; `request_hash` is `nil` for a decision.
  """

  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Tasks.Task

  @typedoc "What a request made: the task, or the attachment."
  @type result :: Task.t() | TaskAttachment.t()

  @enforce_keys [:device_id, :key_hash, :render]
  defstruct [:device_id, :key_hash, :render, :request_hash, status: 200]

  @type t :: %__MODULE__{
          device_id: integer(),
          key_hash: String.t(),
          render: (result() -> map()),
          request_hash: String.t() | nil,
          status: pos_integer()
        }

  defimpl Inspect do
    def inspect(%{device_id: device_id}, _opts),
      do: "#Kanban.Devices.IdempotencyKey<device_id: #{device_id}>"
  end
end
