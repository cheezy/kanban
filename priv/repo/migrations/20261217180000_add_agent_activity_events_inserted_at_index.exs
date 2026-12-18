defmodule Kanban.Repo.Migrations.AddAgentActivityEventsInsertedAtIndex do
  use Ecto.Migration

  # Kanban.AgentActivity.Retention deletes events inserted before a cutoff
  # across every board, every five minutes. The (board_id, inserted_at) index
  # cannot serve a filter on inserted_at alone, so without this index each run
  # scans the whole table, even when nothing has expired (W3269).
  def change do
    create index(:agent_activity_events, [:inserted_at])
  end
end
