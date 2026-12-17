defmodule Kanban.Repo.Migrations.CreateAgentActivityEvents do
  use Ecto.Migration

  # Activity events for the Live Agent View (design, section 14.2): one row
  # per step a claim holder reports as started, finished, failed or skipped.
  # attempt, failed_command and source exist from the start so the hooks
  # list (Phase 8) needs no further migration. There is no hook_runs table
  # (section 14.3) and heartbeats are never stored (section 11.2).
  #
  # The vocabularies below are literals on purpose: a migration is history and
  # must not change when Kanban.AgentActivity.ActivityEvent does.
  def change do
    create table(:agent_activity_events) do
      add :task_id, references(:tasks, on_delete: :delete_all), null: false
      add :board_id, references(:boards, on_delete: :delete_all), null: false
      add :owner_id, references(:users, on_delete: :nilify_all)
      add :agent_name, :string
      add :step, :string, null: false
      add :state, :string, null: false
      add :reason, :string, size: 200
      add :reason_code, :string
      add :duration_ms, :integer
      add :attempt, :integer
      add :failed_command, :string, size: 200
      add :source, :string, null: false, default: "live"
      add :client_plugin, :string
      add :client_version, :string
      add :clock_skew, :boolean, null: false, default: false
      add :occurred_at, :utc_datetime_usec, null: false

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create_indexes()
    create_constraints()
  end

  defp create_indexes do
    create index(:agent_activity_events, [:task_id, :occurred_at])
    create index(:agent_activity_events, [:board_id, :inserted_at])
    create index(:agent_activity_events, [:owner_id])
  end

  defp create_constraints do
    create constraint(:agent_activity_events, :agent_activity_events_step_check,
             check:
               "step IN ('claim', 'before_doing', 'explorer', 'planner', 'implementation', " <>
                 "'reviewer', 'after_doing', 'complete', 'before_review', 'review_gate', " <>
                 "'after_review')"
           )

    create constraint(:agent_activity_events, :agent_activity_events_state_check,
             check: "state IN ('started', 'finished', 'failed', 'skipped')"
           )

    create constraint(:agent_activity_events, :agent_activity_events_source_check,
             check: "source IN ('live', 'result_payload')"
           )

    create constraint(:agent_activity_events, :agent_activity_events_duration_ms_check,
             check: "duration_ms IS NULL OR duration_ms >= 0"
           )

    create constraint(:agent_activity_events, :agent_activity_events_attempt_check,
             check: "attempt IS NULL OR attempt >= 1"
           )

    create constraint(:agent_activity_events, :agent_activity_events_hook_fields_check,
             check:
               "step IN ('before_doing', 'after_doing', 'before_review', 'after_review') " <>
                 "OR (attempt IS NULL AND failed_command IS NULL)"
           )
  end
end
