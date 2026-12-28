defmodule Kanban.Repo.Migrations.AddHeldOutKeysToImportRewrites do
  @moduledoc """
  The keys of the issues a rewrite's bundle held out for credential-shaped text,
  kept when Leave in Jira clears the bundle that listed them, so a download of
  the import's report still leaves their titles and files' names out
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 21.3).

  Nullable with no default, so nothing is rewritten and running code that does
  not know the column goes on working. A rewrite left in Jira before it has
  null: its bundle is gone, so the keys cannot be filled in.
  """

  use Ecto.Migration

  def after_begin, do: repo().query!("SET LOCAL lock_timeout TO '5s'")

  def change do
    alter table(:import_rewrites) do
      add :held_out_keys, {:array, :text}
    end
  end
end
