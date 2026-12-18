defmodule Kanban.Repo.Migrations.AllowAfterGoalResultOutcomes do
  use Ecto.Migration

  # Hook outcomes from the *_result payloads (Live Agent View design, sections
  # 11.3 and 13.1, Phase 8). An after_goal report is stored on the goal as a
  # result_payload row only: it is not in the live step vocabulary, so the
  # activity endpoint still refuses it. It carries the goal's 1-based attempt
  # number, and the partial unique index keeps two concurrent reports of the
  # same attempt to one row.
  #
  # The vocabularies below are literals on purpose: a migration is history and
  # must not change when Kanban.AgentActivity.ActivityEvent does.

  @old_steps "step IN ('claim', 'before_doing', 'explorer', 'planner', 'implementation', " <>
               "'reviewer', 'after_doing', 'complete', 'before_review', 'review_gate', " <>
               "'after_review')"
  @new_steps "step IN ('claim', 'before_doing', 'explorer', 'planner', 'implementation', " <>
               "'reviewer', 'after_doing', 'complete', 'before_review', 'review_gate', " <>
               "'after_review', 'after_goal')"
  @old_hook_fields "step IN ('before_doing', 'after_doing', 'before_review', 'after_review') " <>
                     "OR (attempt IS NULL AND failed_command IS NULL)"
  @new_hook_fields "step IN ('before_doing', 'after_doing', 'before_review', 'after_review', " <>
                     "'after_goal') OR (attempt IS NULL AND failed_command IS NULL)"

  def up do
    replace_checks(@new_steps, @new_hook_fields)

    create constraint(:agent_activity_events, :agent_activity_events_after_goal_source_check,
             check: "step <> 'after_goal' OR source = 'result_payload'"
           )

    create unique_index(:agent_activity_events, [:task_id, :step, :attempt],
             name: :agent_activity_events_result_payload_attempt_index,
             where: "source = 'result_payload' AND attempt IS NOT NULL"
           )
  end

  def down do
    execute "DELETE FROM agent_activity_events WHERE step = 'after_goal'"

    drop index(:agent_activity_events, [:task_id, :step, :attempt],
           name: :agent_activity_events_result_payload_attempt_index
         )

    drop constraint(:agent_activity_events, :agent_activity_events_after_goal_source_check)

    replace_checks(@old_steps, @old_hook_fields)
  end

  defp replace_checks(steps, hook_fields) do
    drop constraint(:agent_activity_events, :agent_activity_events_step_check)
    drop constraint(:agent_activity_events, :agent_activity_events_hook_fields_check)

    create constraint(:agent_activity_events, :agent_activity_events_step_check, check: steps)

    create constraint(:agent_activity_events, :agent_activity_events_hook_fields_check,
             check: hook_fields
           )
  end
end
