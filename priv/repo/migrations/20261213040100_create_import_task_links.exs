defmodule Kanban.Repo.Migrations.CreateImportTaskLinks do
  @moduledoc """
  The permanent link from an imported Jira issue to the Stride task it became
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 12, 16.4 and 17).

  Unique on `(board_id, source, source_site, external_id)`, so a re-sync finds
  the link and a second run into the same board cannot duplicate an issue.
  The same issue on another board is a separate link.

  `task_id` is nilified when the task is deleted in Stride and the row stays,
  so the issue is never created again. `deleted_in_stride_at` is meant to
  record when: section 17 sets it with a trigger when `task_id` is nilified,
  and that trigger is added by the task that needs it, so nothing sets the
  column yet. `run_id` is nilified with its run; the link goes with its
  board.

  `unmapped` is the issue's data that has no Stride field (section 12) and
  `snapshot` the issue as it was imported. Both are untrusted Jira data.

  The Jira-sourced text columns are `text`, not `varchar(255)`: an overlong
  value must not fail the import it arrives in. No existing table changes
  (section 17).
  """

  use Ecto.Migration

  def change do
    create table(:import_task_links) do
      add :task_id, references(:tasks, on_delete: :nilify_all)
      add :board_id, references(:boards, on_delete: :delete_all), null: false
      add :run_id, references(:import_runs, on_delete: :nilify_all)
      add :source, :string, null: false
      add :source_site, :text, null: false
      add :external_id, :text, null: false
      add :key, :text
      add :unmapped, :map, null: false, default: %{}
      add :snapshot, :map, null: false, default: %{}
      add :deleted_in_stride_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create_indexes()
  end

  defp create_indexes do
    create unique_index(:import_task_links, [:board_id, :source, :source_site, :external_id])
    create unique_index(:import_task_links, [:task_id])
    create index(:import_task_links, [:run_id])
  end
end
