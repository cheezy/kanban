defmodule Kanban.Repo.Migrations.CreateImportArchives do
  @moduledoc """
  The Jira data archive of a run: one gzip file of everything it fetched,
  kept in blob storage after its staging is purged
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 4 and 17).

  A run has at most one (the unique index), written by its fetch job in the
  transaction that moves the run to `fetched`. `item_count` is how many
  issues the file holds and `sha256` the hash of the file as stored.

  The row goes with its run, and so with its workspace. An `AFTER DELETE`
  trigger queues the blob of every deleted row in
  `attachment_blob_deletions`, exactly as the ones on `task_attachments` and
  `import_rewrite_files` do, whichever path deleted it. It is row-level, so
  `TRUNCATE` skips it; never TRUNCATE this table.

  No existing table changes.
  """

  use Ecto.Migration

  def up do
    create table(:import_archives) do
      add :run_id, references(:import_runs, on_delete: :delete_all), null: false
      add :item_count, :integer, null: false
      add :byte_size, :bigint, null: false
      add :sha256, :string, size: 64, null: false
      add :storage_key, :string, size: 512, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:import_archives, [:run_id])
    create unique_index(:import_archives, [:storage_key])

    create constraint(:import_archives, :import_archives_byte_size_check, check: "byte_size > 0")

    create constraint(:import_archives, :import_archives_item_count_check,
             check: "item_count >= 0"
           )

    execute """
    CREATE FUNCTION import_archives_queue_blob_deletion() RETURNS trigger AS $$
    BEGIN
      INSERT INTO attachment_blob_deletions (storage_key, delete_after)
      VALUES (OLD.storage_key, now() AT TIME ZONE 'UTC');

      RETURN OLD;
    END;
    $$ LANGUAGE plpgsql
    """

    execute """
    CREATE TRIGGER import_archives_queue_blob_deletion_rows
    AFTER DELETE ON import_archives
    FOR EACH ROW EXECUTE FUNCTION import_archives_queue_blob_deletion()
    """
  end

  # The rows are deleted first, so their blobs are queued: attachment_blob_deletions
  # stays, and the cleanup worker removes them. Dropping the table alone would
  # skip the trigger and leave every stored file behind.
  def down do
    execute "DELETE FROM import_archives"

    execute "DROP TRIGGER IF EXISTS import_archives_queue_blob_deletion_rows ON import_archives"
    execute "DROP FUNCTION IF EXISTS import_archives_queue_blob_deletion()"

    drop table(:import_archives)
  end
end
