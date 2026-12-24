defmodule Kanban.Repo.Migrations.KeepImportSourceLinksWithoutTask do
  @moduledoc """
  Keeps a rewritten task's source links when the task is deleted or purged,
  with `task_id` nil, as `import_task_links` already does. The import report
  reads them to say which Jira issues were rewritten into tasks, so losing
  them made it say that no task was written for the issue.

  The links still go with their rewrite, and so with its board.

  The table holds one row per issue a rewritten task covers, so checking its
  rows against the new foreign key is quick. The `lock_timeout` keeps a
  waiting lock from queueing every write to `tasks` behind it; when it runs
  out, nothing has changed and the migration can be run again.

  Rolling back deletes the links whose task is gone, which the old column
  cannot hold.
  """

  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def up do
    execute "ALTER TABLE import_source_links DROP CONSTRAINT import_source_links_task_id_fkey"
    execute "ALTER TABLE import_source_links ALTER COLUMN task_id DROP NOT NULL"

    execute """
    ALTER TABLE import_source_links
      ADD CONSTRAINT import_source_links_task_id_fkey
      FOREIGN KEY (task_id) REFERENCES tasks(id) ON DELETE SET NULL
    """
  end

  def down do
    execute "DELETE FROM import_source_links WHERE task_id IS NULL"
    execute "ALTER TABLE import_source_links DROP CONSTRAINT import_source_links_task_id_fkey"
    execute "ALTER TABLE import_source_links ALTER COLUMN task_id SET NOT NULL"

    execute """
    ALTER TABLE import_source_links
      ADD CONSTRAINT import_source_links_task_id_fkey
      FOREIGN KEY (task_id) REFERENCES tasks(id) ON DELETE CASCADE
    """
  end
end
