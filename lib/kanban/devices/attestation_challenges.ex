defmodule Kanban.Devices.AttestationChallenges do
  @moduledoc """
  The one-time challenges a device answers when it proves it is a real app on a
  real device (`Kanban.Devices.AppAttest`, `Kanban.Devices.PlayIntegrity`).

  A challenge is 32 random bytes from the server, sent once as unpadded
  base64url. It belongs to the device it was given to, works once and expires
  after five minutes, so an old answer, another device's answer or an
  answer sent twice proves nothing.

  Each is an `:attestation_challenge` row in `device_nonces`
  (`Kanban.Devices.Nonce`). Only a SHA-256 hash of the challenge is stored,
  which also keeps the challenge itself out of the query log. The hourly sweep
  deletes a row once it has expired, whether it was used or not.
  """

  import Ecto.Query, warn: false

  alias Kanban.Devices.Device
  alias Kanban.Devices.DeviceToken
  alias Kanban.Devices.Nonce
  alias Kanban.Repo

  @ttl_seconds 300
  @challenge_bytes 32

  @typedoc "A new challenge: the plain value is shown only here."
  @type issued :: %{challenge: String.t(), expires_at: DateTime.t()}

  @type refusal :: :challenge_unknown | :challenge_used | :challenge_expired

  @doc "How long a challenge can be answered, in seconds: #{@ttl_seconds}."
  @spec ttl_seconds() :: pos_integer()
  def ttl_seconds, do: @ttl_seconds

  @doc "Gives `device` a new challenge at `now`."
  @spec issue(Device.t(), DateTime.t()) :: issued()
  def issue(%Device{id: device_id}, %DateTime{} = now) when is_integer(device_id) do
    at = DateTime.truncate(now, :second)
    expires_at = DateTime.add(at, @ttl_seconds, :second)

    challenge =
      @challenge_bytes |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

    {1, _rows} =
      Repo.insert_all(Nonce, [
        %{
          device_id: device_id,
          kind: :attestation_challenge,
          key_hash: challenge_hash(challenge),
          expires_at: expires_at,
          inserted_at: at
        }
      ])

    %{challenge: challenge, expires_at: expires_at}
  end

  @doc """
  Uses up the `challenge` given to `device`, at `now`. Returns `:ok` once, and
  afterwards, or when it is not a challenge of this device or its time is over,
  the reason it is refused. At exactly its expiry a challenge is refused.

  It is one conditional update, so of two answers to one challenge sent at the
  same moment only one gets `:ok`. Call it outside any transaction that the
  check itself can roll back: a challenge answered wrongly stays used.
  """
  @spec use_up(Device.t(), String.t(), DateTime.t()) :: :ok | {:error, refusal()}
  def use_up(%Device{id: device_id}, challenge, %DateTime{} = now) when is_binary(challenge) do
    at = DateTime.truncate(now, :second)
    hash = challenge_hash(challenge)

    query =
      from(n in Nonce,
        where: n.device_id == ^device_id,
        where: n.kind == :attestation_challenge and n.key_hash == ^hash
      )

    query
    |> where([n], is_nil(n.used_at) and n.expires_at > ^at)
    |> Repo.update_all(set: [used_at: at])
    |> case do
      {1, _rows} -> :ok
      {0, _rows} -> {:error, query |> Repo.one() |> refusal()}
    end
  end

  defp refusal(nil), do: :challenge_unknown
  defp refusal(%Nonce{used_at: nil}), do: :challenge_expired
  defp refusal(%Nonce{}), do: :challenge_used

  defp challenge_hash(challenge),
    do: DeviceToken.hash_token("attestation_challenge:v1:" <> challenge)
end
