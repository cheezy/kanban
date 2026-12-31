defmodule Kanban.Devices.Attestation do
  @moduledoc """
  What a device keeps after it proved it is a real Stride app on a real device,
  whichever company's check it passed.

  Three columns of `user_devices` are shared by every check:

    * `attestation_kind`: `:app_attest`, Apple's App Attest
      (`Kanban.Devices.AppAttest`), or `:play_integrity`, Google's, which is not
      built yet;
    * `attestation_checked_at`: when it passed;
    * `attestation_environment`: `:production`, or `:development` for a build run
      from a developer's machine.

  Apple's key and counter are in columns of their own (`app_attest_key_id`,
  `app_attest_public_key`, `app_attest_counter`), and another check adds its own.

  A device that never sent a check, and one whose check failed, has nil in all of
  them and works as before: nothing about signing in or approving reads this. Ask
  `passed?/1` whether a device passed; nothing else needs to know the columns.
  """

  import Ecto.Changeset

  alias Kanban.Devices.Device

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

  @doc "The changes that take a device's check away, whichever kind it was."
  @spec cleared() :: keyword(nil)
  def cleared, do: @cleared
end
