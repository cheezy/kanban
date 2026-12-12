defmodule Kanban.Repo.Migrations.CreateImportConnections do
  @moduledoc """
  The Jira connections the import reads from
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 5.3).

  A connection belongs to a workspace and goes with it. `api_token` is
  encrypted by `Kanban.Encryption.TolerantEncryptedBinary` and nullable, so
  the credential can be deleted while the connection row stays.
  `created_by_id` is recorded only and grants nothing.
  """

  use Ecto.Migration

  def change do
    create table(:import_connections) do
      add :workspace_id, references(:workspaces, on_delete: :delete_all), null: false
      add :source, :string, null: false
      add :site_url, :string, null: false
      add :email, :string, null: false
      add :api_token, :binary
      add :created_by_id, references(:users, on_delete: :nilify_all)
      add :last_used_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create index(:import_connections, [:workspace_id])
    create index(:import_connections, [:created_by_id])
  end
end
