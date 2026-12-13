defmodule Kanban.Repo.Migrations.CreateImportStagedItems do
  @moduledoc """
  The Jira import staging table (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  sections 6.3, 16.3 and 17).

  One row per fetched issue of a run, unique on `(run_id, external_id)` so a
  retried page replaces its rows rather than adding new ones. The row goes
  with its run. `byte_size` is the length of the encoded `data`, set on every
  upsert; the run's staging limit sums it (`Kanban.Imports.Staging`).

  The text columns are `text`, not `varchar(255)`: every value comes from
  Jira, and an overlong one must not fail the page it arrives in.
  """

  use Ecto.Migration

  def change do
    create table(:import_staged_items) do
      add :run_id, references(:import_runs, on_delete: :delete_all), null: false
      add :external_id, :text, null: false
      add :key, :text
      add :issue_type, :text
      add :status_category, :text
      add :epic_key, :text
      add :parent_key, :text
      add :data, :map, null: false, default: %{}
      add :byte_size, :integer, null: false, default: 0

      timestamps(type: :utc_datetime)
    end

    create unique_index(:import_staged_items, [:run_id, :external_id])
  end
end
