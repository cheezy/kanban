defmodule Kanban.Tasks.UserWaitMigrationTest do
  @moduledoc """
  Round-trips the migration adding `user_wait_kind` and `user_wait_started_at`
  to `tasks` (W3374) down and up inside the sandbox transaction, so the schema
  it leaves behind is rolled back when the test ends.
  """
  # async: false because the round trip alters tasks, taking locks held until
  # the sandbox rolls back.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  @migration "priv/repo/migrations/20261225230000_add_user_wait_to_tasks.exs"
  @version 20_261_225_230_000
  @module Kanban.Repo.Migrations.AddUserWaitToTasks

  # A migrate run earlier in this VM may already hold the module; requiring
  # the file again would redefine it and warn under --warnings-as-errors.
  setup_all do
    unless Code.ensure_loaded?(@module), do: Code.require_file(@migration)
    %{migration: @module}
  end

  test "both fields are empty on a task that existed before, up, down and up again",
       %{migration: migration} do
    task = user_fixture() |> board_fixture() |> column_fixture() |> task_fixture()
    before = tasks_columns()

    assert {"user_wait_kind", "character varying", 255, "YES"} in before
    assert {"user_wait_started_at", "timestamp without time zone", nil, "YES"} in before

    # migration_lock: false because the migrator runs in a Task that shares the
    # sandbox connection.
    assert :ok = Ecto.Migrator.down(Repo, @version, migration, log: false, migration_lock: false)

    assert tasks_columns() ==
             Enum.reject(before, &(elem(&1, 0) in ~w(user_wait_kind user_wait_started_at)))

    assert :ok = Ecto.Migrator.up(Repo, @version, migration, log: false, migration_lock: false)

    assert tasks_columns() == before

    assert %{rows: [[nil, nil]]} =
             Repo.query!("SELECT user_wait_kind, user_wait_started_at FROM tasks WHERE id = $1", [
               task.id
             ])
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
