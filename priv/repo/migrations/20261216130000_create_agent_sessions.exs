defmodule Kanban.Repo.Migrations.CreateAgentSessions do
  use Ecto.Migration

  # One row per live agent session between tasks (Live Agent View design,
  # section 14.4). A claim by the same token deletes the token's rows and
  # Kanban.AgentActivity.Retention sweeps rows past the Silent threshold.
  def change do
    create table(:agent_sessions) do
      add :api_token_id, references(:api_tokens, on_delete: :delete_all), null: false
      add :board_id, references(:boards, on_delete: :delete_all), null: false
      add :owner_id, references(:users, on_delete: :delete_all), null: false
      add :session_key, :string, size: 64, null: false
      add :agent_name, :string
      add :activity, :string
      add :client_plugin, :string
      add :client_version, :string
      add :last_signal_at, :utc_datetime_usec, null: false

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:agent_sessions, [:api_token_id, :session_key])
    create index(:agent_sessions, [:board_id, :last_signal_at])
    create index(:agent_sessions, [:last_signal_at])
    create index(:agent_sessions, [:owner_id])

    create constraint(:agent_sessions, :agent_sessions_session_key_hex,
             check: "session_key ~ '^[0-9a-f]{64}$'"
           )
  end
end
