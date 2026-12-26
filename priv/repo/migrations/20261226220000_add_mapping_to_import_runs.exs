defmodule Kanban.Repo.Migrations.AddMappingToImportRuns do
  @moduledoc """
  The section 17 column that holds what an org-admin changed on the Mapping
  page (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 11.5 and 17), null
  until the first change, and the number of times it was changed.

  `mapping_version` counts saves, so a page that was opened before another
  save can be told apart. It is not the format version kept inside the
  mapping itself (`Kanban.Imports.Mapping.version/0`).
  """

  use Ecto.Migration

  def after_begin, do: repo().query!("SET LOCAL lock_timeout TO '5s'")

  def change do
    alter table(:import_runs) do
      add :mapping, :map
      add :mapping_version, :integer, null: false, default: 0
    end
  end
end
