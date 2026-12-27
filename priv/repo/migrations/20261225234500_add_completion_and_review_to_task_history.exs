defmodule Kanban.Repo.Migrations.AddCompletionAndReviewToTaskHistory do
  use Ecto.Migration

  # Who completed a task and how its review ended, written to its history when
  # the task is reopened and its own fields are cleared
  # (Kanban.Tasks.Reopening, D525). The person is in from_user_id. No backfill:
  # rows written before this have neither.
  def change do
    alter table(:task_history) do
      add :agent_name, :string
      add :review_status, :string
    end
  end
end
