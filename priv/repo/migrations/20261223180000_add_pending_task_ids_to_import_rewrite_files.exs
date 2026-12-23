defmodule Kanban.Repo.Migrations.AddPendingTaskIdsToImportRewriteFiles do
  @moduledoc """
  The tasks a source file still has to be copied onto
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.7 and 17).

  Sign-off fills it for the files its tasks cite, and each copy takes its own
  task out in the transaction that inserts the attachment, so a retried job
  copies nothing twice. An empty array on a file of a signed-off rewrite means
  there is nothing left to copy.

  Additive, with a constant default, so no row is rewritten. The ids have no
  foreign key: a task deleted before its copy is taken out by the job.
  """

  use Ecto.Migration

  def change do
    alter table(:import_rewrite_files) do
      add :pending_task_ids, {:array, :bigint}, null: false, default: []
    end
  end
end
