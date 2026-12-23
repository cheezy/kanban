defmodule Kanban.Repo.Migrations.AddCompletionAnnouncedAtToTasks do
  use Ecto.Migration

  # When the task's last completion was announced to its agent's followers;
  # null when no completion was, or the last one still has to be
  # (Kanban.Tasks.CompletionAnnouncement). No backfill: a task completed
  # earlier counts as never announced, so completing it again while it waits
  # in Review tells its followers once more.
  def change do
    alter table(:tasks) do
      add :completion_announced_at, :utc_datetime_usec
    end
  end
end
