defmodule Kanban.Devices.Nonce do
  @moduledoc """
  A single-use value of a device (docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md
  §7.5, §8), in `device_nonces`: a key it sent, or a challenge it was given.

  An `:idempotency` row is the first successful result of an app review
  decision sent with an `Idempotency-Key` header: the HTTP status and the
  JSON body the device was sent, kept until `expires_at` (24 hours) so a
  retried request with the same key gets the same answer. For a task captured
  in the app the body is only the task's id and a digest of the request, never
  its title or text, and for a photo attached to a task only the attachment's
  id and such a digest, never the file's name.

  A `:socket_token` row is the id of a socket token the app connected
  `/api/socket` with, kept until just after the token expires so it can never
  connect twice; it has no response.

  An `:attestation_challenge` row is a challenge the server gave the device to
  answer a device check with, kept until `expires_at` (five minutes). `used_at`
  is set when it is answered, so it can never be answered twice
  (`Kanban.Devices.AttestationChallenges`). The other kinds leave `used_at` nil.

  Only `key_hash` is stored: a SHA-256 hash of the key together with the
  action and, for a decision, the task it was sent for, or of the socket token
  id (`Kanban.Devices.Nonces`), or of the challenge, so none of them is ever
  compared, logged or stored in plain text. Rows are unique on
  `(device_id, kind, key_hash)` and are written only through
  `Kanban.Devices.Nonces` and `Kanban.Devices.AttestationChallenges`, so the
  schema has no changeset.
  """
  use Ecto.Schema

  alias Kanban.Devices.Device

  @type kind :: :idempotency | :socket_token | :attestation_challenge
  @type t :: %__MODULE__{}

  schema "device_nonces" do
    field :kind, Ecto.Enum, values: [:idempotency, :socket_token, :attestation_challenge]
    field :key_hash, :string, redact: true
    field :response_status, :integer
    field :response_body, :map
    field :expires_at, :utc_datetime
    field :used_at, :utc_datetime

    belongs_to :device, Device

    timestamps(type: :utc_datetime, updated_at: false)
  end
end
