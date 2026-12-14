defmodule Kanban.Repo.Migrations.CreateImportRunBoards do
  @moduledoc """
  The boards a Jira import run wrote (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  sections 16.4 and 17).

  One row per run and container (the Jira project or board the issues came
  from, or `all` for one board for everything), unique on
  `(run_id, container_key)`. It is the first row written in a board's
  transaction, so a retried job finds it and writes nothing. The row goes
  with its run and with its board.

  The CHECK constraint holds `status` to `written` and `failed`. `error` is a
  short, redacted code for a failed board. The section 17 `created` column is
  added by the task that uses it.

  `container_key` and `error` are `text`, not `varchar(255)`: the key comes
  from Jira, and an overlong one must not fail the board it names.
  """

  use Ecto.Migration

  def change do
    create table(:import_run_boards) do
      add :run_id, references(:import_runs, on_delete: :delete_all), null: false
      add :container_key, :text, null: false
      add :board_id, references(:boards, on_delete: :delete_all), null: false
      add :status, :string, null: false
      add :error, :text

      timestamps(type: :utc_datetime)
    end

    create unique_index(:import_run_boards, [:run_id, :container_key])
    create index(:import_run_boards, [:board_id])

    create constraint(:import_run_boards, :import_run_boards_status_check,
             check: "status IN ('written', 'failed')"
           )
  end
end
