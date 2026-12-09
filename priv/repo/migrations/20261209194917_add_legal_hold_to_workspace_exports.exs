defmodule Kanban.Repo.Migrations.AddLegalHoldToWorkspaceExports do
  @moduledoc """
  Per-hold workspace exports (W2883, RETENTION-AND-LEGAL-HOLD-DESIGN.md
  sections 2, 8 and 9.5, D19).

  `legal_hold_id` names the hold an export was requested for, `board_ids`
  the boards it is limited to (empty: every board of the workspace) and
  `signed_key_id` the key that signs it (H11). An ordinary export leaves all
  three empty. `legal_hold_id` is a plain bigint with no foreign key, as
  `legal_hold_revisions.hold_ids` is: holds are never deleted, and a key
  would make TRUNCATE of legal_holds stop at this table before the hold
  guard's own refusal, and tie legal_holds' migration to this one.

  `workspace_exports_one_active_index` keeps its name, so
  `WorkspaceExport`'s unique_constraint still matches, but now allows one
  pending or running export per workspace and hold: an ordinary export
  (`coalesce(legal_hold_id, 0)` is 0) and each hold's export have their own
  slot, so they never block each other.
  """

  use Ecto.Migration

  def up do
    alter table(:workspace_exports) do
      add :legal_hold_id, :bigint
      add :board_ids, {:array, :bigint}
      add :signed_key_id, :string
    end

    create index(:workspace_exports, [:legal_hold_id])

    drop index(:workspace_exports, [:workspace_id], name: :workspace_exports_one_active_index)

    create unique_index(:workspace_exports, [:workspace_id, "coalesce(legal_hold_id, 0)"],
             name: :workspace_exports_one_active_index,
             where: "status IN ('pending', 'running')"
           )
  end

  def down do
    drop index(:workspace_exports, [:workspace_id, "coalesce(legal_hold_id, 0)"],
           name: :workspace_exports_one_active_index
         )

    execute """
    UPDATE workspace_exports SET status = 'failed', error = 'export_failed'
    WHERE legal_hold_id IS NOT NULL AND status IN ('pending', 'running')
    """

    create unique_index(:workspace_exports, [:workspace_id],
             name: :workspace_exports_one_active_index,
             where: "status IN ('pending', 'running')"
           )

    drop index(:workspace_exports, [:legal_hold_id])

    alter table(:workspace_exports) do
      remove :signed_key_id
      remove :board_ids
      remove :legal_hold_id
    end
  end
end
