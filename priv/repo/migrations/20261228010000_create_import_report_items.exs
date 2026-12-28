defmodule Kanban.Repo.Migrations.CreateImportReportItems do
  @moduledoc """
  What the report of a Jira import run counts once its staging is purged
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 17 and 21.3).

  One row per staged issue, with the columns of `import_staged_items` that the
  report reads and only the parts of `data` it needs: no description, comment
  or person. `Kanban.Imports.Report.Ledger` writes a run's rows in the
  transaction that purges its staging, never through a changeset. The row goes
  with its run, and so with its workspace.

  No existing table changes and nothing is filled in: a run purged before this
  table existed has no rows. Rolling back deletes them for good, since the
  staging they came from is gone.
  """

  use Ecto.Migration

  # The foreign key locks import_runs for a moment, so do not queue behind a
  # long import for it.
  def after_begin, do: repo().query!("SET LOCAL lock_timeout TO '5s'")

  def change do
    create table(:import_report_items) do
      add :run_id, references(:import_runs, on_delete: :delete_all), null: false
      add :external_id, :text, null: false
      add :key, :text, null: false
      add :status_category, :text
      add :epic_key, :text
      add :parent_key, :text
      add :data, :map, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:import_report_items, [:run_id, :external_id])
  end
end
