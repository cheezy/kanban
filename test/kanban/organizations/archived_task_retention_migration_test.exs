defmodule Kanban.Organizations.ArchivedTaskRetentionMigrationTest do
  @moduledoc """
  Round-trips the archived task retention migration (W2868) down and up inside
  the sandbox transaction, so the schema it leaves behind is rolled back when
  the test ends.
  """
  # async: false because the round trip alters organization_security_policies
  # and boards, taking locks held until the sandbox rolls back.
  use Kanban.DataCase, async: false

  @migration "priv/repo/migrations/20261206004600_add_archived_task_retention.exs"
  @version 20_261_206_004_600

  @constraints ~w(
    archived_task_retention_choice
    archived_task_retention_days_rule
    organization_security_policies_retention_requested_by_fkey
    pending_archived_task_retention_choice
    pending_archived_task_retention_complete
    pending_archived_task_retention_days_rule
  )

  @module Kanban.Repo.Migrations.AddArchivedTaskRetention

  # A migrate run earlier in this VM (as on a partitioned test database) may
  # already hold the module; requiring the file again would redefine it and
  # warn under --warnings-as-errors.
  setup_all do
    unless Code.ensure_loaded?(@module), do: Code.require_file(@migration)
    %{migration: @module}
  end

  test "rolling the migration back and forward again leaves the same constraints", %{
    migration: migration
  } do
    before = schema_snapshot()
    assert Enum.map(before.constraints, &elem(&1, 0)) == @constraints
    assert "organization_security_policies_retention_requested_by_index" in before.indexes
    assert length(before.columns) == 7
    assert Enum.any?(before.columns, &match?({"boards", "organization_joined_at", _, _, _}, &1))

    # migration_lock: false because the migrator runs in a Task that shares the
    # sandbox connection (see Kanban.Programs.ProgramsMigrationTest).
    assert :ok = Ecto.Migrator.down(Repo, @version, migration, log: false, migration_lock: false)

    rolled_back = schema_snapshot()
    assert rolled_back.constraints == []
    assert rolled_back.indexes == []
    assert rolled_back.columns == []

    assert :ok = Ecto.Migrator.up(Repo, @version, migration, log: false, migration_lock: false)

    assert schema_snapshot() == before
  end

  defp schema_snapshot do
    %{
      constraints:
        rows(
          """
          SELECT conname, pg_get_constraintdef(oid)
          FROM pg_constraint
          WHERE conrelid = 'organization_security_policies'::regclass
            AND conname = ANY($1)
          ORDER BY conname
          """,
          [@constraints]
        ),
      indexes:
        "SELECT indexname FROM pg_indexes WHERE indexname = $1"
        |> rows(["organization_security_policies_retention_requested_by_index"])
        |> Enum.map(&elem(&1, 0)),
      columns:
        rows(
          """
          SELECT table_name, column_name, data_type, column_default, is_nullable
          FROM information_schema.columns
          WHERE (table_name = 'organization_security_policies'
                 AND column_name LIKE '%archived_task_retention%')
             OR (table_name = 'boards' AND column_name = 'organization_joined_at')
          ORDER BY table_name, column_name
          """,
          []
        )
    }
  end

  defp rows(sql, params),
    do: Repo.query!(sql, params).rows |> Enum.map(&List.to_tuple/1)
end
