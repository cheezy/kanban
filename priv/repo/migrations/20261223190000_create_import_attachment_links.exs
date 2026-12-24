defmodule Kanban.Repo.Migrations.CreateImportAttachmentLinks do
  @moduledoc """
  The permanent link from a Jira attachment to the copy of it on a Stride task
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 14.3 and 17).

  A row is written in the transaction that inserts the `task_attachments` row,
  so the two commit together. Unique on
  `(board_id, source_site, external_id, task_id)`, so a retried copy cannot
  store a file twice; the index is named here because its default name is
  longer than PostgreSQL keeps.

  `task_attachment_id` is nilified when the file is removed in Stride and the
  row stays, so the file is never copied again; a trigger then sets
  `deleted_in_stride_at`. `comment_id` is nilified with its comment and
  `run_id` with its run. The row goes with its task and its board.

  The Jira-sourced columns are `text`. No existing table changes.
  """

  use Ecto.Migration

  def up do
    create table(:import_attachment_links) do
      add :task_attachment_id, references(:task_attachments, on_delete: :nilify_all)
      add :task_id, references(:tasks, on_delete: :delete_all), null: false
      add :comment_id, references(:task_comments, on_delete: :nilify_all)
      add :board_id, references(:boards, on_delete: :delete_all), null: false
      add :run_id, references(:import_runs, on_delete: :nilify_all)
      add :source_site, :text, null: false
      add :external_id, :text, null: false
      add :deleted_in_stride_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(
             :import_attachment_links,
             [:board_id, :source_site, :external_id, :task_id],
             name: :import_attachment_links_file_index
           )

    create unique_index(:import_attachment_links, [:task_attachment_id])
    create index(:import_attachment_links, [:task_id])
    create index(:import_attachment_links, [:comment_id])
    create index(:import_attachment_links, [:run_id])

    execute """
    CREATE FUNCTION import_attachment_links_mark_deleted() RETURNS trigger AS $$
    BEGIN
      NEW.deleted_in_stride_at := date_trunc('second', now() AT TIME ZONE 'UTC');
      RETURN NEW;
    END;
    $$ LANGUAGE plpgsql
    """

    execute """
    CREATE TRIGGER import_attachment_links_mark_deleted_rows
    BEFORE UPDATE OF task_attachment_id ON import_attachment_links
    FOR EACH ROW
    WHEN (OLD.task_attachment_id IS NOT NULL AND NEW.task_attachment_id IS NULL)
    EXECUTE FUNCTION import_attachment_links_mark_deleted()
    """
  end

  def down do
    drop table(:import_attachment_links)
    execute "DROP FUNCTION import_attachment_links_mark_deleted()"
  end
end
