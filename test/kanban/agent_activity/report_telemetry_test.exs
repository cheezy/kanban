defmodule Kanban.AgentActivity.ReportTelemetryTest do
  # Not async: the telemetry handler is global.
  use ExUnit.Case, async: false

  import Kanban.TelemetryHelpers

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.Report
  alias Kanban.AgentActivity.ReportTelemetry

  @recorded [:kanban, :api, :agent_activity_recorded]
  @hook [:kanban, :api, :hook_outcome_recorded]

  defp event(step, state, extra \\ %{}),
    do: Map.merge(%{step: step, state: state, duration_ms: nil, reason_code: nil}, extra)

  describe "emit/1" do
    test "tallies agent_activity_recorded per step and state, hook steps included" do
      attach_telemetry(@recorded)

      ReportTelemetry.emit([
        event("after_doing", "started"),
        event("after_doing", "started"),
        event("heartbeat", nil)
      ])

      assert_receive {:telemetry_event, @recorded, %{count: 2},
                      %{step: :after_doing, state: :started}}

      assert_receive {:telemetry_event, @recorded, %{count: 1}, %{step: :heartbeat, state: :none}}
      refute_receive {:telemetry_event, @recorded, _, _}
    end

    test "emits hook_outcome_recorded with passed, failed and timed_out statuses" do
      attach_telemetry(@hook)

      ReportTelemetry.emit([
        event("after_review", "finished", %{duration_ms: 5}),
        event("before_doing", "failed"),
        event("after_doing", "failed", %{reason_code: "timed_out", duration_ms: 9})
      ])

      assert_receive {:telemetry_event, @hook, %{count: 1, duration_ms: 5},
                      %{hook: :after_review, status: :passed, source: :live}}

      assert_receive {:telemetry_event, @hook, measurements,
                      %{hook: :before_doing, status: :failed, source: :live}}

      assert measurements == %{count: 1}

      assert_receive {:telemetry_event, @hook, %{count: 1, duration_ms: 9},
                      %{hook: :after_doing, status: :timed_out, source: :live}}
    end

    test "emits no hook outcome for started, skipped or non-hook events" do
      attach_telemetry(@hook)

      ReportTelemetry.emit([
        event("after_doing", "started"),
        event("before_review", "skipped"),
        event("reviewer", "failed"),
        event("heartbeat", nil)
      ])

      refute_receive {:telemetry_event, @hook, _, _}
    end
  end

  describe "tag_keys/0" do
    test "covers every accepted step, state and hook step" do
      {steps, states, hooks} = ReportTelemetry.tag_keys()

      assert Enum.sort(steps) == Enum.sort(Report.unstored_steps() ++ Report.accepted_steps())
      # A result-only step (after_goal) is a hook too (W3277).
      assert Enum.sort(hooks) ==
               Enum.sort(ActivityEvent.hook_steps() ++ ActivityEvent.result_steps())

      assert Enum.sort(states, &(to_string(&1) <= to_string(&2))) ==
               Enum.sort([nil | ActivityEvent.states()], &(to_string(&1) <= to_string(&2)))
    end
  end
end
