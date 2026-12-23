defmodule Kanban.Repo.Migrations.AddCompletionReportedAtToTasks do
  use Ecto.Migration

  # When an agent last reported the task complete. `review_requested_at` cannot
  # say: a drag into Review stamps it too, so it hides that the task was worked
  # again before the drag. No backfill: with none stored, a completion sent
  # again asks for a new review, as it did before.
  def change do
    alter table(:tasks) do
      add :completion_reported_at, :utc_datetime_usec
    end
  end
end
