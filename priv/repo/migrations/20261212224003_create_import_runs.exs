defmodule Kanban.Repo.Migrations.CreateImportRuns do
  @moduledoc """
  The Jira import runs (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 4,
  16.3 and 17).

  A run belongs to a workspace and goes with it. `status` is moved only by a
  compare-and-set update (`Kanban.Imports.Queries.transition_run/2`), and the
  CHECK constraint holds it to the MVP states of section 4. The run stores no
  credential, only `connection_id`, which is nilified when the connection is
  deleted (archiving a workspace deletes its connections). `created_by_id` is
  recorded only and grants nothing.

  The fetch resume point is `page_token`, Jira's `nextPageToken` string, where
  section 17 sketches a `cursor` map. The other section 17 columns (`source`,
  `mapping`, `counts`, `report`, `error`, `imported_at`, `finished_at`) are
  added by the tasks that use them.
  """

  use Ecto.Migration

  def change do
    create table(:import_runs) do
      add :workspace_id, references(:workspaces, on_delete: :delete_all), null: false
      add :connection_id, references(:import_connections, on_delete: :nilify_all)
      add :status, :string, null: false, default: "draft"
      add :scope, :map, null: false, default: %{}
      add :options, :map, null: false, default: %{}
      add :progress, :map, null: false, default: %{}
      add :page_token, :text
      add :last_fetched_at, :utc_datetime
      add :created_by_id, references(:users, on_delete: :nilify_all)

      timestamps(type: :utc_datetime)
    end

    create index(:import_runs, [:workspace_id])
    create index(:import_runs, [:connection_id])
    create index(:import_runs, [:created_by_id])

    create constraint(:import_runs, :import_runs_status_check,
             check:
               "status IN ('draft', 'fetching', 'fetched', 'importing', 'imported', " <>
                 "'failed', 'cancelled', 'undone')"
           )
  end
end
