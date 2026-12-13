defmodule Kanban.Repo.Migrations.AddFetchColumnsToImportRuns do
  @moduledoc """
  The two section 17 columns the fetch needs
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 16.3 and 17).

  `error` is the fixed code a failed run ended with (`staging_limit`,
  `unauthorized` and the others in `Kanban.Imports.Fetch`), never a message
  from Jira, so the run page can say why without storing untrusted text.
  `imported_at` is when the run reached `imported`; the cleanup job purges a
  run's staged items 14 days after it.
  """

  use Ecto.Migration

  def change do
    alter table(:import_runs) do
      add :error, :string
      add :imported_at, :utc_datetime
    end
  end
end
