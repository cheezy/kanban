defmodule Kanban.Repo.Migrations.CreateImportSourceLinks do
  @moduledoc """
  The link from a task a signed-off rewrite created to the Jira issue it
  came from (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 17).

  Unique on `(task_id, external_id)`: one task may cover several issues, and
  names each once. `external_key` is indexed so an issue key finds the tasks
  that cover it. The link goes with its task and with its rewrite.

  `covered_lines` lists the source ids of the issue's lines the task covers.
  Section 17 draws it as jsonb; it is a flat list of strings, so it is an
  array, of `text` because the ids are Jira-sourced.

  The Jira-sourced text columns are `text`. No existing table changes.
  """

  use Ecto.Migration

  def change do
    create table(:import_source_links) do
      add :task_id, references(:tasks, on_delete: :delete_all), null: false
      add :rewrite_id, references(:import_rewrites, on_delete: :delete_all), null: false
      add :external_id, :text, null: false
      add :external_key, :text
      add :external_url, :text
      add :covered_lines, {:array, :text}, null: false, default: []

      timestamps(type: :utc_datetime)
    end

    create unique_index(:import_source_links, [:task_id, :external_id])
    create index(:import_source_links, [:external_key])
    create index(:import_source_links, [:rewrite_id])
  end
end
