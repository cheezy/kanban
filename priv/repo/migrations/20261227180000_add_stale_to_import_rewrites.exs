defmodule Kanban.Repo.Migrations.AddStaleToImportRewrites do
  @moduledoc """
  The section 17 column that says a rewrite's draft was written from a bundle
  that has been built again since
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 4 and 17).

  No bundle was ever built twice before this column, so no draft is stale.
  """

  use Ecto.Migration

  def after_begin, do: repo().query!("SET LOCAL lock_timeout TO '5s'")

  def change do
    alter table(:import_rewrites) do
      add :stale, :boolean, null: false, default: false
    end
  end
end
