defmodule Kanban.Targets.StatusZoneMigrationTest do
  @moduledoc """
  Round-trips the status zone and date migration (W3453) down and up inside the
  sandbox transaction, so the schema it leaves behind is rolled back when the
  test ends.
  """
  # async: false because the round trip alters delivery_targets and programs,
  # taking locks held until the sandbox rolls back.
  use Kanban.DataCase, async: false

  @migration "priv/repo/migrations/20261231190000_add_status_zone_and_date_to_targets_and_programs.exs"
  @version 20_261_231_190_000
  @module Kanban.Repo.Migrations.AddStatusZoneAndDateToTargetsAndPrograms

  # A migrate run earlier in this VM may already hold the module; requiring the
  # file again would redefine it and warn under --warnings-as-errors.
  setup_all do
    unless Code.ensure_loaded?(@module), do: Code.require_file(@migration)
    :ok
  end

  test "rolling back removes the four columns, and forward again adds them empty" do
    before = columns()

    assert before == [
             ["delivery_targets", "status_target_date", "date", nil, "YES"],
             ["delivery_targets", "status_time_zone", "character varying", nil, "YES"],
             ["programs", "status_target_date", "date", nil, "YES"],
             ["programs", "status_time_zone", "character varying", nil, "YES"]
           ]

    # migration_lock: false because the migrator runs in a Task that shares the
    # sandbox connection (see Kanban.Programs.ProgramsMigrationTest).
    assert :ok = Ecto.Migrator.down(Repo, @version, @module, log: false, migration_lock: false)
    assert columns() == []

    assert :ok = Ecto.Migrator.up(Repo, @version, @module, log: false, migration_lock: false)
    assert columns() == before
  end

  defp columns do
    Repo.query!("""
    SELECT table_name, column_name, data_type, column_default, is_nullable
    FROM information_schema.columns
    WHERE table_name IN ('delivery_targets', 'programs')
      AND column_name IN ('status_time_zone', 'status_target_date')
    ORDER BY table_name, column_name
    """).rows
  end
end
