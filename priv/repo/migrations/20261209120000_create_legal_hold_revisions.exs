defmodule Kanban.Repo.Migrations.CreateLegalHoldRevisions do
  @moduledoc """
  Creates `legal_hold_revisions` (design §9.3), where an edit on a held board
  keeps what it overwrote, with its guard and the revision triggers on
  `tasks`, `task_comments`, `task_history`, `task_attachments`, `labels` and
  `task_labels` (§6.5, §7.2 and §7.3).

  The functions and triggers come from
  `Kanban.LegalHolds.Guards.RevisionTriggers`, the one place their text lives,
  so `Kanban.Release.legal_hold_status/0` checks the live catalog against
  exactly what this migration created. Because this migration runs that live
  code at its own position, `RevisionTriggers` must never reference an object
  created by a later migration. Every trigger is `ENABLE ALWAYS`.

  `board_id` is copied, not a foreign key: a held board can't be deleted, and
  the revision purge removes rows later. A revision can't be changed, and
  can't be deleted or truncated while a hold it was kept for is active, so a
  later migration that removes revisions must check for active holds first.
  """
  use Ecto.Migration

  alias Kanban.LegalHolds.Guards.RevisionTriggers

  def up do
    create table(:legal_hold_revisions) do
      add :board_id, :bigint, null: false
      add :entity_type, :string, null: false
      add :entity_id, :bigint, null: false
      add :task_id, references(:tasks, on_delete: :delete_all)
      add :hold_ids, {:array, :bigint}, null: false
      add :before, :map, null: false
      add :changed_by_id, :bigint

      add :inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
    end

    create constraint(:legal_hold_revisions, :legal_hold_revisions_entity_type_check,
             check:
               "entity_type IN ('task', 'comment', 'history', 'attachment', 'label', 'task_label')"
           )

    create index(:legal_hold_revisions, [:board_id, :inserted_at])
    create index(:legal_hold_revisions, [:task_id])
    create index(:legal_hold_revisions, [:hold_ids], using: :gin)

    Enum.each(RevisionTriggers.up_statements(), &execute/1)
  end

  def down do
    Enum.each(RevisionTriggers.down_statements(), &execute/1)

    drop table(:legal_hold_revisions)
  end
end
