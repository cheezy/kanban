defmodule Kanban.Repo.Migrations.CreateImportRewriteFiles do
  @moduledoc """
  The source files a rewrite holds: copies of the attachments of its Jira
  issues, kept until its tasks exist
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.5 and 17).

  `filename`, `content_type`, `byte_size`, `sha256` and `storage_key` are as
  on `task_attachments`. A Jira attachment (`external_id`) is on one issue,
  so a rewrite holds it at most once: the unique index is what keeps a
  retried copy from storing it twice.

  The row goes with its rewrite, and so with its run and its board. An
  `AFTER DELETE` trigger queues the blob of every deleted row in
  `attachment_blob_deletions`, exactly as the one on `task_attachments`
  does, whichever path deleted it. It is row-level, so `TRUNCATE` skips it;
  never TRUNCATE this table.

  The Jira-sourced id and key columns are `text`. No existing table changes.
  """

  use Ecto.Migration

  def up do
    create table(:import_rewrite_files) do
      add :rewrite_id, references(:import_rewrites, on_delete: :delete_all), null: false
      add :external_id, :text, null: false
      add :external_key, :text, null: false
      add :comment_external_id, :text
      add :filename, :string, null: false
      add :content_type, :string, null: false
      add :byte_size, :bigint, null: false
      add :sha256, :string, size: 64, null: false
      add :storage_key, :string, size: 512, null: false
      add :uploaded_by_id, references(:users, on_delete: :nilify_all)
      add :uploaded_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:import_rewrite_files, [:rewrite_id, :external_id])
    create unique_index(:import_rewrite_files, [:storage_key])
    create index(:import_rewrite_files, [:uploaded_by_id])

    create constraint(:import_rewrite_files, :import_rewrite_files_byte_size_check,
             check: "byte_size > 0"
           )

    execute """
    CREATE FUNCTION import_rewrite_files_queue_blob_deletion() RETURNS trigger AS $$
    BEGIN
      INSERT INTO attachment_blob_deletions (storage_key, delete_after)
      VALUES (OLD.storage_key, now() AT TIME ZONE 'UTC');

      RETURN OLD;
    END;
    $$ LANGUAGE plpgsql
    """

    execute """
    CREATE TRIGGER import_rewrite_files_queue_blob_deletion_rows
    AFTER DELETE ON import_rewrite_files
    FOR EACH ROW EXECUTE FUNCTION import_rewrite_files_queue_blob_deletion()
    """
  end

  # The rows are deleted first, so their blobs are queued: attachment_blob_deletions
  # stays, and the cleanup worker removes them. Dropping the table alone would
  # skip the trigger and leave every stored file behind.
  def down do
    execute "DELETE FROM import_rewrite_files"

    execute "DROP TRIGGER IF EXISTS import_rewrite_files_queue_blob_deletion_rows ON import_rewrite_files"
    execute "DROP FUNCTION IF EXISTS import_rewrite_files_queue_blob_deletion()"

    drop table(:import_rewrite_files)
  end
end
