defmodule Kanban.Repo.Migrations.CreateImportRewrites do
  @moduledoc """
  One rewrite per epic group of an import run
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 4 and 17).

  `status` holds the MVP rewrite states of section 4: `preparing`,
  `pending`, `drafted`, `signed_off` and `left_in_jira`. A group has at most
  one open rewrite (`preparing`, `pending` or `drafted`); a new round after a
  sign-off gets the next `round`.

  The group is named by `group_key` and `round`, with the epic's Jira id and
  key in `epic_external_id` and `epic_external_key` (nil for the group of
  issues with no epic). The bundle is stored as the exact bytes that were
  hashed, `bundle_json` text with its `bundle_sha256`, because jsonb does not
  keep the bytes (section 17).

  Leave in Jira keeps only the keys, the reason, who and when: the bundle,
  the draft and the coverage are cleared in the same update, and
  `import_rewrites_left_in_jira_cleared_check` refuses a `left_in_jira` row
  that still holds any of them. Its reason must show
  (`import_rewrites_left_in_jira_reason_check`).

  The re-sync and Rebuild columns (`stale`) are added by the tasks that use
  them. The Jira-sourced and free text columns are `text`. No existing table
  changes.
  """

  use Ecto.Migration

  def change do
    create table(:import_rewrites) do
      add :run_id, references(:import_runs, on_delete: :delete_all), null: false
      add :board_id, references(:boards, on_delete: :delete_all), null: false
      add :goal_id, references(:tasks, on_delete: :nilify_all)
      add :group_key, :text, null: false
      add :round, :integer, null: false, default: 1
      add :epic_external_id, :text
      add :epic_external_key, :text
      add :status, :string, null: false, default: "preparing"
      add :bundle_json, :text
      add :bundle_sha256, :string
      add :bundle_ready_at, :utc_datetime
      add :draft, :map
      add :draft_sha256, :string
      add :coverage, :map
      add :drafted_by_agent, :text
      add :drafted_with, :text
      add :drafted_at, :utc_datetime
      add :send_back_note, :text
      add :signed_off_by_id, references(:users, on_delete: :nilify_all)
      add :signed_off_at, :utc_datetime
      add :left_in_jira_reason, :text
      add :left_in_jira_by_id, references(:users, on_delete: :nilify_all)
      add :left_in_jira_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create_indexes()
    create_constraints()
  end

  defp create_indexes do
    create unique_index(:import_rewrites, [:run_id, :group_key, :round])

    create unique_index(:import_rewrites, [:run_id, :group_key],
             where: "status IN ('preparing', 'pending', 'drafted')",
             name: :import_rewrites_open_group_index
           )

    create index(:import_rewrites, [:board_id])
    create index(:import_rewrites, [:goal_id])
    create index(:import_rewrites, [:signed_off_by_id])
    create index(:import_rewrites, [:left_in_jira_by_id])
  end

  defp create_constraints do
    create constraint(:import_rewrites, :import_rewrites_status_check,
             check: "status IN ('preparing', 'pending', 'drafted', 'signed_off', 'left_in_jira')"
           )

    create constraint(:import_rewrites, :import_rewrites_round_check, check: "round >= 1")

    create constraint(:import_rewrites, :import_rewrites_left_in_jira_reason_check,
             check:
               "status <> 'left_in_jira' OR " <>
                 "(left_in_jira_reason IS NOT NULL AND btrim(left_in_jira_reason) <> '')"
           )

    create constraint(:import_rewrites, :import_rewrites_left_in_jira_cleared_check,
             check:
               "status <> 'left_in_jira' OR " <>
                 "(bundle_json IS NULL AND bundle_sha256 IS NULL AND draft IS NULL " <>
                 "AND draft_sha256 IS NULL AND coverage IS NULL)"
           )
  end
end
