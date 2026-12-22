defmodule Kanban.Repo.Migrations.CreateAgentFollows do
  use Ecto.Migration

  # One row per agent a user follows (Live Agent View design, section 9). The
  # agent is its identity, {agent_name, owner_key}, as in Kanban.Agents.Agent:
  # no board is stored, since an agent spans boards.
  def change do
    create table(:agent_follows) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :agent_name, :string, size: 255, null: false
      add :owner_key, :string, null: false

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    # Also serves the per-user count and list.
    create unique_index(:agent_follows, [:user_id, :agent_name, :owner_key])
    create index(:agent_follows, [:agent_name, :owner_key])
  end
end
