defmodule Kanban.Tasks.ClaimStateMigrationTest do
  @moduledoc """
  Round-trips the migration adding `claimed_by_agent` and `last_signal_at` to
  `tasks` (W3167) down and up inside the sandbox transaction, so the schema it
  leaves behind is rolled back when the test ends.
  """
  # async: false because the round trip alters tasks, taking locks held until
  # the sandbox rolls back.
  use Kanban.DataCase, async: false

  @migration "priv/repo/migrations/20261211100000_add_claimed_by_agent_and_last_signal_at_to_tasks.exs"
  @version 20_261_211_100_000
  @module Kanban.Repo.Migrations.AddClaimedByAgentAndLastSignalAtToTasks

  # A migrate run earlier in this VM may already hold the module; requiring
  # the file again would redefine it and warn under --warnings-as-errors.
  setup_all do
    unless Code.ensure_loaded?(@module), do: Code.require_file(@migration)
    %{migration: @module}
  end

  test "Migration up and down leaves the tasks table as it was", %{migration: migration} do
    before = tasks_columns()

    assert {"claimed_by_agent", "character varying", 255, "YES"} in before
    assert {"last_signal_at", "timestamp without time zone", nil, "YES"} in before

    # migration_lock: false because the migrator runs in a Task that shares the
    # sandbox connection.
    assert :ok = Ecto.Migrator.down(Repo, @version, migration, log: false, migration_lock: false)

    rolled_back = tasks_columns()

    assert rolled_back ==
             Enum.reject(before, &(elem(&1, 0) in ~w(claimed_by_agent last_signal_at)))

    assert :ok = Ecto.Migrator.up(Repo, @version, migration, log: false, migration_lock: false)

    assert tasks_columns() == before
  end

  defp tasks_columns do
    %{rows: rows} =
      Repo.query!("""
      SELECT column_name, data_type, character_maximum_length, is_nullable
      FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'tasks'
      ORDER BY column_name
      """)

    Enum.map(rows, &List.to_tuple/1)
  end
end
