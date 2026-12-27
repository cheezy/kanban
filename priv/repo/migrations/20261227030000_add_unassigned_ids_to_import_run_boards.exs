defmodule Kanban.Repo.Migrations.AddUnassignedIdsToImportRunBoards do
  @moduledoc """
  The section 17 column that says which issues of a written board had a Jira
  assignee and were written unassigned
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 15.1 and 17), so the
  import report still says so once that person has joined.

  Null for a board written before this column, about which nobody knows.
  """

  use Ecto.Migration

  def after_begin, do: repo().query!("SET LOCAL lock_timeout TO '5s'")

  def change do
    alter table(:import_run_boards) do
      add :unassigned_ids, {:array, :text}
    end
  end
end
