defmodule Kanban.Repo.Migrations.AddTasksColumnIdLastTouchedIndex do
  use Ecto.Migration

  # The Agents page always loads what was created, claimed or approved today and each
  # agent's latest task of the last 14 days, whatever else was updated since
  # (`Kanban.Agents.ShownTasks`, D527). Both rules ask for the tasks of the viewer's
  # columns that work touched after a time, and `updated_at` cannot answer that: a bulk
  # archive or import sets it on every task. Without an index each load reads the
  # whole table.
  #
  # The expression must stay the one in `Kanban.Agents.ShownTasks.touched/0`, or
  # Postgres no longer uses the index.
  #
  # `tasks` is a hot table, so the index is built concurrently, without a write lock.
  @disable_ddl_transaction true
  @disable_migration_lock true

  def change do
    create index(
             :tasks,
             [
               :column_id,
               "GREATEST(inserted_at, completed_at, claimed_at, last_signal_at, reviewed_at, returned_to_doing_at)"
             ],
             name: :tasks_column_id_last_touched_index,
             concurrently: true
           )
  end
end
