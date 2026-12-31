defmodule Kanban.Devices.IdempotencyKey do
  @moduledoc """
  An `Idempotency-Key` a device sent with one review decision or one captured
  task, ready to look up and store (`Kanban.Devices.Nonces.idempotency_key/6`
  and `Kanban.Devices.Nonces.capture_key/3`).

  It carries the device, the hash the key is stored under (never the key
  itself), and `status` and `render`, the HTTP status and the function that
  turns the task into the JSON body the result is stored with.

  A decision's body is exactly what the first request answered, and its
  request is part of `key_hash`. A capture's body holds the created task's id
  and `request_hash`, the digest of the request the key was sent with, and
  never the task's title or text; `request_hash` is `nil` for a decision.
  """

  alias Kanban.Tasks.Task

  @enforce_keys [:device_id, :key_hash, :render]
  defstruct [:device_id, :key_hash, :render, :request_hash, status: 200]

  @type t :: %__MODULE__{
          device_id: integer(),
          key_hash: String.t(),
          render: (Task.t() -> map()),
          request_hash: String.t() | nil,
          status: pos_integer()
        }

  defimpl Inspect do
    def inspect(%{device_id: device_id}, _opts),
      do: "#Kanban.Devices.IdempotencyKey<device_id: #{device_id}>"
  end
end
