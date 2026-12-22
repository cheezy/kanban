defmodule Kanban.AgentActivity.ResultOutcomesTest do
  # Not async: the telemetry handler is global.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.ResultOutcomes
  alias Kanban.Agents.TaskStep
  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim

  @hook_event [:kanban, :api, :hook_outcome_recorded]
  @audit_event [:kanban, :audit, :agent_activity_credential_redacted]

  setup do
    owner = user_fixture()
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    task = task_fixture(cols["Ready"])

    {:ok, claimed, _hook} = Tasks.claim_next_task([], owner, board.id, task.identifier)

    %{owner: owner, board: board, cols: cols, task: claimed, claim_id: claimed.claim_id}
  end

  # Built at run time so no token-shaped literal sits in the source.
  defp stride_token, do: "stride_" <> "dev_" <> String.duplicate("Ab1", 12)

  defp fresh(task), do: Task |> where([t], t.id == ^task.id) |> preload(:column) |> Repo.one!()

  defp rows(task),
    do: ActivityEvent |> where([e], e.task_id == ^task.id) |> order_by(:id) |> Repo.all()

  defp result(exit_code, extra \\ %{}),
    do: Map.merge(%{"exit_code" => exit_code, "output" => "ok", "duration_ms" => 1200}, extra)

  defp live(ctx, events) do
    params = %{"claim_id" => ctx.claim_id, "events" => events}
    ctx.owner |> Scope.for_user() |> AgentActivity.record_events(fresh(ctx.task), params)
  end

  defp step_states(user, tasks),
    do: user |> Scope.for_user() |> AgentActivity.held_claims(tasks) |> TaskStep.states()

  defp live_outcome(hook, state),
    do: %{"step" => hook, "state" => state, "attempt" => 1, "duration_ms" => 10}

  defp goal_with_attempts(ctx, attempts) do
    {:ok, goal} =
      Tasks.create_task(ctx.cols["Doing"], %{
        "title" => "Goal-#{System.unique_integer([:positive])}",
        "type" => "goal",
        "created_by_id" => ctx.owner.id
      })

    goal
    |> Ecto.Changeset.change(after_goal_attempts: attempts)
    |> Repo.update!()
  end

  describe "record_result_outcome/4 for task hooks" do
    test "AgentActivity.record_result_outcome records a passed before_doing outcome from the claim",
         ctx do
      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(ctx.task, "before_doing", result(0))

      assert [row] = rows(ctx.task)

      assert %{
               step: "before_doing",
               state: "finished",
               duration_ms: 1200,
               source: "result_payload",
               attempt: nil,
               failed_command: nil,
               reason_code: nil,
               board_id: board_id,
               owner_id: owner_id
             } = row

      assert board_id == ctx.board.id
      assert owner_id == ctx.owner.id
    end

    test "an outcome that arrives after the task was claimed again is skipped", ctx do
      {:ok, _} = TaskClaim.record(ctx.task.id, DateTime.add(ctx.task.claimed_at, 60))

      assert {:ok, :skipped} =
               AgentActivity.record_result_outcome(ctx.task, "before_doing", result(0))

      assert rows(ctx.task) == []
    end

    test "a failed payload is stored failed with its redacted failed_command", ctx do
      attach_telemetry([@audit_event])
      token = stride_token()
      payload = result(1, %{"failed_command" => "deploy --token #{token}"})

      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(ctx.task, "after_doing", payload)

      assert [%{state: "failed", failed_command: command}] = rows(ctx.task)
      assert command =~ "[redacted: stride_token]"
      refute command =~ token

      task_id = ctx.task.id
      assert_receive {:telemetry_event, @audit_event, _, %{task_id: ^task_id}}
    end

    test "AgentActivity.record_result_outcome takes failed_command from the payload only through the Redactor",
         ctx do
      payload = result(2, %{"failed_command" => "mix test\e[31m"})

      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(ctx.task, "after_doing", payload)

      assert [%{failed_command: "mix test"}] = rows(ctx.task)
    end

    test "a passed payload never stores a failed_command", ctx do
      payload = result(0, %{"failed_command" => "mix test"})

      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(ctx.task, "after_doing", payload)

      assert [%{state: "finished", failed_command: nil}] = rows(ctx.task)
    end

    test "a timed-out payload is failed with reason_code timed_out", ctx do
      payload = result(124, %{"timed_out" => true})

      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(ctx.task, "before_review", payload)

      assert [%{state: "failed", reason_code: "timed_out"}] = rows(ctx.task)
    end

    test "AgentActivity.record_result_outcome stores no output, stdout or stderr from the payload",
         ctx do
      secret = "OUTPUT-SECRET-" <> stride_token()

      payload =
        result(1, %{
          "output" => secret,
          "stdout" => secret,
          "stderr" => secret,
          "reason" => secret,
          "agent_name" => secret,
          "duration_ms" => 7
        })

      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(ctx.task, "after_doing", payload)

      assert [row] = rows(ctx.task)
      refute inspect(row) =~ "OUTPUT-SECRET"
      assert row.reason == nil
      assert row.duration_ms == 7
      refute row.agent_name =~ "OUTPUT-SECRET"
    end

    test "AgentActivity.record_result_outcome ignores a payload without exit_code", ctx do
      for payload <- [%{"output" => "x", "duration_ms" => 1}, %{"exit_code" => "0"}, nil, "0"] do
        assert {:ok, :skipped} =
                 AgentActivity.record_result_outcome(ctx.task, "before_doing", payload)
      end

      assert rows(ctx.task) == []
    end

    test "a negative or non-integer duration is not stored", ctx do
      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(
                 ctx.task,
                 "before_doing",
                 result(0, %{"duration_ms" => -1})
               )

      assert [%{duration_ms: nil}] = rows(ctx.task)
    end

    test "AgentActivity.record_result_outcome skips a hook that already has a live outcome for the current claim",
         ctx do
      assert {:ok, _} = live(ctx, [live_outcome("after_doing", "finished")])

      assert {:ok, :skipped} =
               ctx.task
               |> fresh()
               |> AgentActivity.record_result_outcome("after_doing", result(0))

      assert [%{source: "live"}] = rows(ctx.task)
    end

    test "a live started event does not suppress the payload outcome", ctx do
      assert {:ok, _} = live(ctx, [%{"step" => "after_doing", "state" => "started"}])

      assert {:ok, :recorded} =
               ctx.task
               |> fresh()
               |> AgentActivity.record_result_outcome("after_doing", result(0))
    end

    test "a live outcome of another hook does not suppress the payload outcome", ctx do
      assert {:ok, _} = live(ctx, [live_outcome("after_doing", "finished")])

      assert {:ok, :recorded} =
               ctx.task
               |> fresh()
               |> AgentActivity.record_result_outcome("before_review", result(0))
    end

    test "a live outcome from an earlier claim does not suppress the payload outcome", ctx do
      assert {:ok, _} = live(ctx, [live_outcome("after_doing", "finished")])

      # A later claim starts after the live outcome was stored.
      later = DateTime.add(DateTime.utc_now(), 60, :second)
      {:ok, _} = TaskClaim.record(ctx.task.id, later)

      Task
      |> where([t], t.id == ^ctx.task.id)
      |> Repo.update_all(set: [claimed_at: DateTime.truncate(later, :second)])

      assert {:ok, :recorded} =
               ctx.task
               |> fresh()
               |> AgentActivity.record_result_outcome("after_doing", result(0))
    end

    test "a live outcome stored after the payload outcome replaces it", ctx do
      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(ctx.task, "before_review", result(0))

      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(ctx.task, "before_doing", result(0))

      assert {:ok, _} = live(ctx, [live_outcome("before_review", "failed")])

      assert [%{step: "before_doing", source: "result_payload"}, live_row] = rows(ctx.task)
      assert %{step: "before_review", source: "live", state: "failed"} = live_row
    end

    test "AgentActivity.record_result_outcome emits hook_outcome_recorded with source result_payload",
         ctx do
      attach_telemetry([@hook_event])

      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(ctx.task, "before_doing", result(0))

      assert_receive {:telemetry_event, @hook_event, %{count: 1, duration_ms: 1200},
                      %{hook: :before_doing, status: :passed, source: :result_payload}}

      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(
                 ctx.task,
                 "after_doing",
                 result(1, %{"timed_out" => true})
               )

      assert_receive {:telemetry_event, @hook_event, _,
                      %{hook: :after_doing, status: :timed_out, source: :result_payload}}
    end

    test "a skipped payload emits no telemetry", ctx do
      attach_telemetry([@hook_event])
      assert {:ok, :skipped} = AgentActivity.record_result_outcome(ctx.task, "after_doing", nil)
      refute_receive {:telemetry_event, @hook_event, _, _}
    end

    test "a write error is logged and returned, never raised", ctx do
      gone = %{ctx.task | id: -1, column: nil, column_id: -1}

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert {:error, _reason} =
                   AgentActivity.record_result_outcome(gone, "before_doing", result(0))
        end)

      assert log =~ "hook outcome from result payload not recorded"
    end

    test "an exception while storing is logged and returned, never raised", ctx do
      # A malformed attempt history makes the attempt count raise.
      broken = %{goal_with_attempts(ctx, [result(1)]) | after_goal_attempts: :not_a_list}

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert {:error, ArgumentError} =
                   AgentActivity.record_result_outcome(broken, "after_goal", result(1))
        end)

      assert log =~ "hook=after_goal reason=ArgumentError"
      assert rows(broken) == []
    end

    test "a result_payload before_doing row leaves the current step tracker working", ctx do
      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(ctx.task, "before_doing", result(0))

      state = step_states(ctx.owner, [fresh(ctx.task)])
      assert %{step: _} = Map.fetch!(state, ctx.task.id)
    end
  end

  describe "record_result_outcome/4 for after_goal" do
    test "AgentActivity.record_result_outcome records a failed after_goal attempt with its exit code as failed",
         ctx do
      goal = goal_with_attempts(ctx, [result(3), result(1)])

      assert {:ok, :recorded} = AgentActivity.record_result_outcome(goal, "after_goal", result(1))

      assert [row] = rows(goal)

      assert %{
               step: "after_goal",
               state: "failed",
               attempt: 2,
               source: "result_payload",
               failed_command: nil
             } = row
    end

    test "a passing after_goal attempt is finished", ctx do
      goal = goal_with_attempts(ctx, [result(0)])
      assert {:ok, :recorded} = AgentActivity.record_result_outcome(goal, "after_goal", result(0))
      assert [%{state: "finished", attempt: 1, duration_ms: 1200}] = rows(goal)
    end

    test "a second report of the same attempt is skipped", ctx do
      goal = goal_with_attempts(ctx, [result(1)])
      assert {:ok, :recorded} = AgentActivity.record_result_outcome(goal, "after_goal", result(1))
      assert {:ok, :skipped} = AgentActivity.record_result_outcome(goal, "after_goal", result(1))
      assert [_one] = rows(goal)
    end

    test "Pull the Rug: a goal deleted before the report is logged, not raised", ctx do
      goal = goal_with_attempts(ctx, [result(1)])
      Repo.delete!(goal)

      ExUnit.CaptureLog.capture_log(fn ->
        assert {:error, _reason} =
                 AgentActivity.record_result_outcome(goal, "after_goal", result(1))
      end)

      assert rows(goal) == []
    end

    test "an after_goal row does not reach the current step tracker", ctx do
      goal = goal_with_attempts(ctx, [result(0)])
      assert {:ok, :recorded} = AgentActivity.record_result_outcome(goal, "after_goal", result(0))

      state = step_states(ctx.owner, [fresh(ctx.task), goal])

      refute Map.has_key?(state, goal.id)
    end
  end

  describe "supersede/2" do
    test "removes only the payload outcomes of hooks with a live outcome", ctx do
      for hook <- ["after_doing", "before_review"] do
        assert {:ok, :recorded} = AgentActivity.record_result_outcome(ctx.task, hook, result(0))
      end

      assert ResultOutcomes.supersede(ctx.task.id, [
               %{step: "after_doing", state: "finished"},
               %{step: "after_doing", state: "started"},
               %{step: "implementation", state: "finished"}
             ]) == 1

      assert [%{step: "before_review"}] = rows(ctx.task)
    end

    test "removes nothing for rows with no hook outcome", ctx do
      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(ctx.task, "after_doing", result(0))

      assert ResultOutcomes.supersede(ctx.task.id, [%{step: "after_doing", state: "started"}]) ==
               0
    end
  end
end
