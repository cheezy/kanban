defmodule Kanban.Repo.Migrations.AddReturnedToDoingAtToTasks do
  use Ecto.Migration

  # When a task last went from Review back to Doing. Its agent's silence counts
  # from then (Kanban.AgentActivity.Liveness.last_signal/1), so a task returned
  # long after its verdict, or with none, is not Silent at once. No backfill: a
  # task returned earlier keeps being judged by its signals and its verdict.
  def change do
    alter table(:tasks) do
      add :returned_to_doing_at, :utc_datetime_usec
    end
  end
end
