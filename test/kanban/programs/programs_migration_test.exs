defmodule Kanban.Programs.ProgramsMigrationTest do
  @moduledoc """
  Round-trips the create_programs migration down and up inside the sandbox
  transaction, so the schema it leaves behind is rolled back when the test
  ends.
  """
  # async: false because the round trip drops and recreates programs and
  # delivery_targets.program_id, taking locks held until the sandbox rolls back.
  use Kanban.DataCase, async: false

  @migration "priv/repo/migrations/20261127120000_create_programs.exs"
  @version 20_261_127_120_000

  # program_forecasts references programs, so the later forecasts migration is
  # rolled down first and back up last, as the migrator would order them.
  @forecasts_migration "priv/repo/migrations/20261203000100_create_target_and_program_forecasts.exs"
  @forecasts_version 20_261_203_000_100

  setup_all do
    [{migration, _}] = Code.require_file(@migration)
    [{forecasts, _}] = Code.require_file(@forecasts_migration)
    %{migration: migration, forecasts: forecasts}
  end

  test "migration up and down in MIX_ENV=test leaves the schema consistent", %{
    migration: migration,
    forecasts: forecasts
  } do
    assert schema_present?()

    assert :ok =
             Ecto.Migrator.down(Repo, @forecasts_version, forecasts,
               log: false,
               migration_lock: false
             )

    # migration_lock: false because the migrator runs in a Task that shares the
    # sandbox connection; holding the schema_migrations lock on that same
    # connection from the test process would leave the Task waiting on it.
    assert :ok = Ecto.Migrator.down(Repo, @version, migration, log: false, migration_lock: false)

    refute table_exists?("programs")
    refute column_exists?("delivery_targets", "program_id")
    refute index_exists?("delivery_targets_program_id_index")

    assert :ok = Ecto.Migrator.up(Repo, @version, migration, log: false, migration_lock: false)

    assert :ok =
             Ecto.Migrator.up(Repo, @forecasts_version, forecasts,
               log: false,
               migration_lock: false
             )

    assert schema_present?()
    assert table_exists?("program_forecasts")
  end

  defp schema_present? do
    table_exists?("programs") and column_exists?("delivery_targets", "program_id") and
      index_exists?("delivery_targets_program_id_index") and
      index_exists?("programs_owner_id_index") and
      nilify_fk?("delivery_targets", "program_id", "programs") and
      nilify_fk?("programs", "owner_id", "users")
  end

  # confdeltype "n" is ON DELETE SET NULL.
  defp nilify_fk?(table, column, referenced),
    do:
      count(
        """
        SELECT 1
        FROM pg_constraint c
        JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = ANY (c.conkey)
        WHERE c.contype = 'f'
          AND c.conrelid = $1::text::regclass
          AND c.confrelid = $2::text::regclass
          AND a.attname = $3
          AND c.confdeltype = 'n'
        """,
        [table, referenced, column]
      ) == 1

  defp table_exists?(table),
    do: count("SELECT 1 FROM information_schema.tables WHERE table_name = $1", [table]) == 1

  defp column_exists?(table, column),
    do:
      count(
        "SELECT 1 FROM information_schema.columns WHERE table_name = $1 AND column_name = $2",
        [table, column]
      ) == 1

  defp index_exists?(index),
    do: count("SELECT 1 FROM pg_indexes WHERE indexname = $1", [index]) == 1

  defp count(sql, params), do: Repo.query!(sql, params).num_rows
end
