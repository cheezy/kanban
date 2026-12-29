defmodule Kanban.AgentActivity.ResultOutcomesTest do
  # Not async: the telemetry handler is global.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.AgentWorkflowHelpers, only: [set_review_status: 3, valid_complete_params: 0]
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.ResultOutcomes
  alias Kanban.AgentFollows.AgentFollow
  alias Kanban.Agents.TaskStep
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Notifications.Notification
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

  # A new task that "First Agent" finished, for which changes were requested and
  # whose claim was then released, so it is back in Ready.
  defp sent_back_task(ctx) do
    task = claim(ctx, task_fixture(ctx.cols["Ready"], %{needs_review: true}), "First Agent")
    completed = complete(ctx, task, "First Agent")

    {:ok, returned} =
      completed
      |> set_review_status(:changes_requested, ctx.owner)
      |> Tasks.mark_reviewed(ctx.owner)

    {:ok, _task} = Tasks.unclaim_task(returned, ctx.owner)
    fresh(task)
  end

  defp claim(ctx, task, agent) do
    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], ctx.owner, ctx.board.id, task.identifier, agent)

    claimed
  end

  # A claim clears an earlier completion (`Kanban.Tasks.Reopening.take_over/1`). A
  # task claimed before that rule still carries one.
  defp completed_before(task),
    do: %{task | completed_by_agent: "First Agent", completed_by_id: task.assigned_to_id}

  defp complete(ctx, task, agent) do
    params = Map.put(valid_complete_params(), "completed_by_agent", agent)
    {:ok, completed, _hooks} = task |> fresh() |> Tasks.complete_task(ctx.owner, params, agent)
    completed
  end

  # Another failed after_goal attempt of `goal`, reported through `Kanban.Tasks`.
  defp report!(goal, opts \\ []) do
    {:ok, goal} = goal |> fresh() |> Tasks.report_after_goal(result(1), opts)
    goal
  end

  # A task of `goal` completed `ago` seconds ago.
  defp finished_child(ctx, goal, ago, attrs) do
    at = :second |> DateTime.utc_now() |> DateTime.add(-ago)

    ctx.cols["Done"]
    |> task_fixture(%{parent_id: goal.id})
    |> Ecto.Changeset.change(Map.merge(%{status: :completed, completed_at: at}, attrs))
    |> Repo.update!()
  end

  defp names(goal), do: goal |> rows() |> Enum.map(& &1.agent_name)

  defp record!(task, hook, exit_code \\ 0) do
    assert {:ok, :recorded} = AgentActivity.record_result_outcome(task, hook, result(exit_code))
    task |> rows() |> List.last()
  end

  defp follower(ctx, agent) do
    user = user_fixture()
    {:ok, _} = Boards.add_user_to_board(ctx.board, user, :read_only, ctx.owner)

    Repo.insert!(%AgentFollow{
      user_id: user.id,
      agent_name: agent,
      owner_key: Integer.to_string(ctx.owner.id)
    })

    user
  end

  defp hook_failures_told(user) do
    Notification
    |> where([n], n.user_id == ^user.id and n.event_type == :agent_hook_failed)
    |> Repo.aggregate(:count)
  end

  describe "the agent an outcome names" do
    test "claim outcome: a second agent's before_doing carries its own name", ctx do
      task = claim(ctx, sent_back_task(ctx), "Second Agent")

      for task <- [task, completed_before(task)] do
        assert %{agent_name: "Second Agent", owner_id: owner_id} = record!(task, "before_doing")
        assert owner_id == ctx.owner.id
      end
    end

    test "claim outcome: the same agent's second claim keeps its name", ctx do
      task = claim(ctx, sent_back_task(ctx), "First Agent")

      for task <- [task, completed_before(task)] do
        assert %{agent_name: "First Agent"} = record!(task, "before_doing")
      end
    end

    test "claim outcome: a claim with no agent name does not borrow the earlier one", ctx do
      released = sent_back_task(ctx)

      {:ok, task, _hook} =
        Tasks.claim_next_task([], ctx.owner, ctx.board.id, released.identifier)

      assert %{agent_name: "Unknown"} = record!(task, "before_doing")
      assert %{agent_name: "Unknown"} = record!(completed_before(task), "before_doing")
    end

    test "claim outcome: a failed before_doing notifies the claiming agent's followers only",
         ctx do
      first = follower(ctx, "First Agent")
      second = follower(ctx, "Second Agent")
      task = claim(ctx, sent_back_task(ctx), "Second Agent")

      assert %{state: "failed", agent_name: "Second Agent"} =
               record!(completed_before(task), "before_doing", 1)

      assert hook_failures_told(second) == 1
      assert hook_failures_told(first) == 0
    end

    test "completion outcome: after_doing and before_review name the claim's agent", ctx do
      task = claim(ctx, sent_back_task(ctx), "Second Agent")
      completed = complete(ctx, task, "Closing Agent")

      for hook <- ["after_doing", "before_review"] do
        assert %{step: ^hook, agent_name: "Second Agent"} = record!(completed, hook)
      end
    end

    test "completion outcome: with no claim left, the completing agent and its owner are named",
         ctx do
      closer = user_fixture()

      task = %{
        fresh(ctx.task)
        | claimed_by_agent: nil,
          completed_by_agent: "Closing Agent",
          completed_by_id: closer.id
      }

      for hook <- ["after_doing", "before_review"] do
        assert %{agent_name: "Closing Agent", owner_id: owner_id} = record!(task, hook)
        assert owner_id == closer.id
      end
    end

    test "review outcome: after_review names the completing agent", ctx do
      closer = user_fixture()
      task = claim(ctx, sent_back_task(ctx), "Second Agent")

      {:ok, done, _hooks} =
        ctx
        |> complete(task, "Closing Agent")
        |> Ecto.Changeset.change(completed_by_id: closer.id)
        |> Repo.update!()
        |> set_review_status(:approved, ctx.owner)
        |> Tasks.mark_reviewed(ctx.owner)

      assert %{claimed_by_agent: "Second Agent"} = done
      assert %{agent_name: "Closing Agent", owner_id: owner_id} = record!(done, "after_review")
      assert owner_id == closer.id
    end

    test "review outcome: after_review names the claim's agent when no agent completed the task",
         ctx do
      task = claim(ctx, task_fixture(ctx.cols["Ready"]), "Second Agent")

      assert %{agent_name: "Second Agent", owner_id: owner_id} = record!(task, "after_review")
      assert owner_id == ctx.owner.id
    end

    test "a task no agent claimed or completed names nobody, for the person it is assigned to",
         ctx do
      task = task_fixture(ctx.cols["Review"], %{assigned_to_id: ctx.owner.id})

      for hook <- ["before_review", "after_review"] do
        assert %{agent_name: nil, owner_id: owner_id} = record!(task, hook)
        assert owner_id == ctx.owner.id
      end
    end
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

    test "a result payload with a password flag stores only the redacted command", ctx do
      payload = result(1, %{"failed_command" => "dump --password hunter2 db"})

      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(ctx.task, "after_doing", payload)

      assert [%{failed_command: "dump --password [redacted: password_flag] db"}] = rows(ctx.task)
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

    # D529: a task sent back from Review keeps its claim and starts a new round.
    test "a live outcome of an earlier round does not suppress the payload outcome", ctx do
      assert {:ok, _} = live(ctx, [live_outcome("after_doing", "finished")])
      send_back(ctx.task)

      assert {:ok, :recorded} =
               ctx.task
               |> fresh()
               |> AgentActivity.record_result_outcome("after_doing", result(0))

      assert [%{source: "live"}, %{source: "result_payload"}] = rows(ctx.task)
    end

    test "a live outcome keeps the payload outcome of an earlier round", ctx do
      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(ctx.task, "after_doing", result(0))

      send_back(ctx.task)

      assert {:ok, _} = live(ctx, [live_outcome("after_doing", "finished")])
      assert [%{source: "result_payload"}, %{source: "live"}] = rows(ctx.task)

      # The round's own payload outcome still gives way to the live one.
      assert {:ok, :skipped} =
               ctx.task
               |> fresh()
               |> AgentActivity.record_result_outcome("after_doing", result(0))
    end

    test "a live before_review that ends after the return removes its payload outcome", ctx do
      record = fn hook ->
        ctx.task |> fresh() |> AgentActivity.record_result_outcome(hook, result(0))
      end

      for hook <- ["after_doing", "before_review"], do: assert({:ok, :recorded} = record.(hook))
      send_back(ctx.task)

      assert {:ok, _} = live(ctx, [live_outcome("before_review", "finished")])

      assert [%{step: "after_doing"}, %{step: "before_review", source: "live"}] = rows(ctx.task)

      # The second round's own outcomes are still recorded.
      for hook <- ["after_doing", "before_review"], do: assert({:ok, :recorded} = record.(hook))
      assert length(rows(ctx.task)) == 4
    end

    defp send_back(task) do
      Task
      |> where([t], t.id == ^task.id)
      |> Repo.update_all(set: [returned_to_doing_at: DateTime.utc_now()])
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

  describe "the agent an after_goal outcome names (D551)" do
    setup ctx do
      %{goal: goal_with_attempts(ctx, []), other: user_fixture()}
    end

    test "after_goal outcome: carries the last task's agent when the report names none", ctx do
      finished_child(ctx, ctx.goal, 60, %{completed_by_agent: "Earlier"})
      last = %{completed_by_agent: "Codex", completed_by_id: ctx.other.id}
      finished_child(ctx, ctx.goal, 5, last)

      report!(ctx.goal)

      assert [%{agent_name: "Codex", owner_id: owner_id}] = rows(ctx.goal)
      assert owner_id == ctx.other.id
    end

    test "after_goal outcome: carries the reporting agent's name when it is given", ctx do
      finished_child(ctx, ctx.goal, 5, %{completed_by_agent: "Codex"})

      report!(ctx.goal, agent: {"Claude", ctx.other.id})

      assert [%{agent_name: "Claude", owner_id: owner_id}] = rows(ctx.goal)
      assert owner_id == ctx.other.id
    end

    test "after_goal outcome: with no agent known it stays Unknown", ctx do
      report!(ctx.goal)

      assert names(ctx.goal) == [nil]
      assert [%{name: "Unknown", step: "after_goal"}] = latest(ctx, ctx.goal)
    end

    test "after_goal outcome: names nobody when a person finished the last task", ctx do
      finished_child(ctx, ctx.goal, 60, %{completed_by_agent: "Codex"})
      finished_child(ctx, ctx.goal, 5, %{completed_by_id: ctx.other.id})

      report!(ctx.goal)

      assert names(ctx.goal) == [nil]
    end

    test "an earlier attempt keeps its own agent", ctx do
      finished_child(ctx, ctx.goal, 60, %{completed_by_agent: "Codex"})
      report!(ctx.goal)

      finished_child(ctx, ctx.goal, 5, %{completed_by_agent: "Gemini"})
      assert names(ctx.goal) == ["Codex"]

      report!(ctx.goal)
      assert names(ctx.goal) == ["Codex", "Gemini"]
    end

    test "after_goal outcome: each attempt names its own agent", ctx do
      finished_child(ctx, ctx.goal, 5, %{completed_by_agent: "Codex"})

      report!(ctx.goal, agent: {"Claude", ctx.owner.id})
      report!(ctx.goal, agent: {"Gemini", ctx.other.id})

      assert names(ctx.goal) == ["Claude", "Gemini"]
      assert [%{name: "Gemini"}, %{name: "Claude"}] = latest(ctx, ctx.goal)
    end

    defp latest(ctx, goal) do
      ctx.owner
      |> Scope.for_user()
      |> Kanban.Agents.latest_activity([])
      |> Enum.filter(&(&1.task_id == goal.id))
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
