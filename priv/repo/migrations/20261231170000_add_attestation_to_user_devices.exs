defmodule Kanban.Repo.Migrations.AddAttestationToUserDevices do
  @moduledoc """
  Lets a device prove it is a real app on a real device, and remembers that it
  did.

  `user_devices` gets what a passed check leaves behind:

    * `attestation_kind`, `attestation_checked_at` and `attestation_environment`
      say which check passed, when, and for which kind of build. Apple's and
      Google's checks share them. All three are set, or none is.
    * `app_attest_key_id`, `app_attest_public_key` and `app_attest_counter` are
      Apple's alone: the key the device made, and the count it last signed with.
      They are set exactly when the kind is `app_attest`. One key belongs to one
      device.

  `device_nonces` gets the kind `attestation_challenge` and `used_at`, so a
  challenge used twice can be told apart from one that expired.

  Every new column is nullable with no default, so no table is rewritten. The
  constraints and the index are checked against existing rows here rather than
  in later migrations: `user_devices` holds one row for each phone or tablet and
  `device_nonces` a day of keys, so the scans are quick. The `lock_timeout` keeps
  a waiting lock from queueing every request behind it; when it runs out, nothing
  has changed and the migration can be run again.

  Rolling back deletes the challenges, which the old constraint cannot hold, and
  every passed check.
  """
  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def up do
    alter table(:device_nonces) do
      add :used_at, :utc_datetime
    end

    drop constraint(:device_nonces, :device_nonces_kind)

    create constraint(:device_nonces, :device_nonces_kind,
             check: "kind IN ('idempotency', 'socket_token', 'attestation_challenge')"
           )

    alter table(:user_devices) do
      add :attestation_kind, :string
      add :attestation_checked_at, :utc_datetime
      add :attestation_environment, :string
      add :app_attest_key_id, :text
      add :app_attest_public_key, :text
      add :app_attest_counter, :bigint
    end

    create constraint(:user_devices, :user_devices_attestation_kind,
             check: "attestation_kind IN ('app_attest', 'play_integrity')"
           )

    create constraint(:user_devices, :user_devices_attestation_environment,
             check: "attestation_environment IN ('production', 'development')"
           )

    create constraint(:user_devices, :user_devices_attestation_complete,
             check: """
             num_nonnulls(attestation_kind, attestation_checked_at, attestation_environment)
               IN (0, 3)
             """
           )

    create constraint(:user_devices, :user_devices_app_attest_complete,
             check: """
             num_nonnulls(app_attest_key_id, app_attest_public_key, app_attest_counter)
               = CASE WHEN attestation_kind = 'app_attest' THEN 3 ELSE 0 END
             """
           )

    create unique_index(:user_devices, [:app_attest_key_id],
             where: "app_attest_key_id IS NOT NULL"
           )
  end

  def down do
    drop index(:user_devices, [:app_attest_key_id])
    drop constraint(:user_devices, :user_devices_app_attest_complete)
    drop constraint(:user_devices, :user_devices_attestation_complete)
    drop constraint(:user_devices, :user_devices_attestation_environment)
    drop constraint(:user_devices, :user_devices_attestation_kind)

    alter table(:user_devices) do
      remove :attestation_kind
      remove :attestation_checked_at
      remove :attestation_environment
      remove :app_attest_key_id
      remove :app_attest_public_key
      remove :app_attest_counter
    end

    execute "DELETE FROM device_nonces WHERE kind = 'attestation_challenge'"

    drop constraint(:device_nonces, :device_nonces_kind)

    create constraint(:device_nonces, :device_nonces_kind,
             check: "kind IN ('idempotency', 'socket_token')"
           )

    alter table(:device_nonces) do
      remove :used_at
    end
  end
end
