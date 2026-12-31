defmodule Kanban.Devices.Attestation do
  @moduledoc """
  What a device keeps after it proved it is a real Stride app on a real device,
  whichever company's check it passed.

  Three columns of `user_devices` are shared by every check:

    * `attestation_kind`: `:app_attest`, Apple's App Attest
      (`Kanban.Devices.AppAttest`), or `:play_integrity`, Google's Play Integrity
      (`Kanban.Devices.PlayIntegrity`);
    * `attestation_checked_at`: when it passed;
    * `attestation_environment`: `:production`, or `:development` for a build run
      from a developer's machine.

  Apple's key and counter are in columns of their own (`app_attest_key_id`,
  `app_attest_public_key`, `app_attest_counter`). Google's check has none.

  A device that never passed a check has nil in all of them and works as before:
  signing in does not read this, and approving reads it only to raise a phone's
  limit above Stride's own (`Kanban.Reviews.MobileLimits`). Ask `passed?/1`
  whether a device passed; nothing else needs to know the columns.
  """

  import Ecto.Changeset
  import Ecto.Query, only: [from: 2]

  alias Kanban.Devices.Device
  alias Kanban.Repo

  @type kind :: :app_attest | :play_integrity
  @type environment :: :production | :development

  @cleared [
    attestation_kind: nil,
    attestation_checked_at: nil,
    attestation_environment: nil,
    app_attest_key_id: nil,
    app_attest_public_key: nil,
    app_attest_counter: nil
  ]

  @doc """
  The environments whose checks this server takes: `:production` alone, unless
  its own `:attestation_environments` setting says otherwise, as
  `config/dev.exs` does. Nothing in a request changes it.
  """
  @spec accepted_environments() :: [environment()]
  def accepted_environments,
    do: Application.get_env(:kanban, :attestation_environments, [:production])

  @doc """
  Whether `device` proved it is a real app on a real device, in an environment
  this server takes. A revoked device lost its check, so it never did.
  """
  @spec passed?(Device.t()) :: boolean()
  def passed?(%Device{attestation_kind: nil}), do: false

  def passed?(%Device{attestation_environment: environment}),
    do: environment in accepted_environments()

  @doc """
  A changeset that marks `device` as checked at `now` by the check `kind` in
  `environment`. `own_fields` are the fields only that check has, such as Apple's
  key.
  """
  @spec passed_changeset(Device.t(), kind(), environment(), keyword(), DateTime.t()) ::
          Ecto.Changeset.t()
  def passed_changeset(%Device{} = device, kind, environment, own_fields, %DateTime{} = now) do
    at = DateTime.truncate(now, :second)

    device
    |> change(own_fields)
    |> change(
      attestation_kind: kind,
      attestation_checked_at: at,
      attestation_environment: environment,
      updated_at: at
    )
    |> unique_constraint(:app_attest_key_id)
  end

  @doc "`:ok` for a device that passed no check yet. It passes one once per sign-in."
  @spec unchecked(Device.t()) :: :ok | {:error, :already_attested}
  def unchecked(%Device{attestation_kind: nil}), do: :ok
  def unchecked(%Device{}), do: {:error, :already_attested}

  @doc """
  Stores that `device` passed the check `kind`, with the values of
  `passed_changeset/5`.

  The row is locked and read again, so of two proofs of one device the second
  finds the first and is `{:error, :already_attested}`, and a device revoked
  meanwhile is `{:error, :revoked}`. An error changeset is an Apple key another
  device already has.
  """
  @spec keep(Device.t(), kind(), environment(), keyword(), DateTime.t()) ::
          {:ok, Device.t()} | {:error, :already_attested | :revoked | Ecto.Changeset.t()}
  def keep(%Device{id: id}, kind, environment, own_fields, %DateTime{} = now) do
    Repo.transact(fn ->
      with {:ok, device} <- lock(id),
           :ok <- unchecked(device) do
        device |> passed_changeset(kind, environment, own_fields, now) |> Repo.update()
      end
    end)
  end

  defp lock(id) do
    query = from(d in Device, where: d.id == ^id, lock: "FOR UPDATE")

    case Repo.one(query) do
      %Device{revoked_at: nil} = device -> {:ok, device}
      _gone_or_revoked -> {:error, :revoked}
    end
  end

  @doc "The changes that take a device's check away, whichever kind it was."
  @spec cleared() :: keyword(nil)
  def cleared, do: @cleared
end
