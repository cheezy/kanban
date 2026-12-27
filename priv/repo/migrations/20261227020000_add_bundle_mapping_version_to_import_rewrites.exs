defmodule Kanban.Repo.Migrations.AddBundleMappingVersionToImportRewrites do
  @moduledoc """
  The section 17 column that says which `import_runs.mapping_version` a
  rewrite's bundle was built with
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 4 and 17), so a rewrite
  whose run's mapping has changed since can be told apart.

  Every bundle frozen before this column was built with version 0: runs had
  no mapping to change until the migration just before this one.
  """

  use Ecto.Migration

  def after_begin, do: repo().query!("SET LOCAL lock_timeout TO '5s'")

  def change do
    alter table(:import_rewrites) do
      add :bundle_mapping_version, :integer, null: false, default: 0
    end
  end
end
