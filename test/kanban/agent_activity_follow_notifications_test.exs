defmodule Kanban.AgentActivityFollowNotificationsTest do
  @moduledoc """
  Where a followed agent's failed hook and completed task tell its followers
  (W3308). `Kanban.Notifications.EventsTest` covers what is sent and to whom;
  the Silent sweep is in `Kanban.Notifications.AgentSilentWorkerTest`.
  """
  # Not async: `fail_on_the_way_to_done/2` alters the tasks table, and its lock
  # would hold up every other test that uses tasks.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.AgentWorkflowHelpers

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentFollows.AgentFollow
  alias Kanban.ApiTokens
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Notifications.Notification
  alias Kanban.Repo
  alias Kanban.Reviews
  alias Kanban.Tasks
  alias Kanban.Tasks.AgentWorkflow
  alias Kanban.Tasks.BulkActions
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim
  alias Kanban.Telemetry.AfterCommit

  @agent "Test Agent"
  @passed %{"exit_code" => 0, "output" => "ok", "duration_ms" => 1}
  @failed %{"exit_code" => 1, "output" => "boom", "duration_ms" => 1}

  setup :setup_board

  setup %{conn: conn} = ctx do
    follower = user_fixture()
    {:ok, _} = Boards.add_user_to_board(ctx.board, follower, :read_only, ctx.user)
    follow(follower, ctx.user)

    {:ok, {_token, plain}} =
      ApiTokens.create_api_token(ctx.user, ctx.board, %{"name" => "Agent token"})

    conn =
      conn
      |> put_req_header("accept", "application/json")
      |> put_req_header("authorization", "Bearer " <> plain)

    %{conn: conn, follower: follower, task: claimed_task(ctx)}
  end

  defp follow(user, owner) do
    Repo.insert!(%AgentFollow{
      user_id: user.id,
      agent_name: @agent,
      owner_key: Integer.to_string(owner.id)
    })
  end

  defp claimed_task(ctx, attrs \\ %{}),
    do: ctx.ready |> create_open_task(ctx.user, attrs) |> claim_for(ctx.user, ctx.board)

  defp fresh(task), do: Task |> where(id: ^task.id) |> preload(:column) |> Repo.one!()

  defp report(ctx, events) do
    params = %{"claim_id" => ctx.task.claim_id, "events" => events}
    ctx.user |> Scope.for_user() |> AgentActivity.record_events(fresh(ctx.task), params)
  end

  defp hook(state, extra \\ %{}),
    do: Map.merge(%{"step" => "after_doing", "state" => state}, extra)

  # Names the agent as the API does (`AgentAttribution.work_agent/2`): a reopened
  # task has no claim left to name it (D525).
  defp complete(task, user) do
    params = Map.put(valid_complete_params(), "completed_by_agent", @agent)
    AgentWorkflow.complete_task(task, user, params, @agent)
  end

  defp complete_with(task, user, summary) do
    params = Map.put(valid_complete_params(), "completion_summary", summary)
    AgentWorkflow.complete_task(task, user, params, @agent)
  end

  defp complete_over_http(ctx, results) do
    params =
      valid_complete_params()
      |> Map.merge(%{"after_doing_result" => @passed, "before_review_result" => @passed})
      |> Map.merge(results)

    patch(ctx.conn, ~p"/api/tasks/#{ctx.task.id}/complete", params)
  end

  defp drag(task, columns),
    do: for(column <- columns, do: {:ok, _} = task |> fresh() |> Tasks.move_task(column, 0))

  defp set(task, fields), do: Task |> where(id: ^task.id) |> Repo.update_all(set: fields)

  # A task whose move to Done failed before W3414, which left it in Review with its
  # report stored and its followers not told. Both moves are one save now, so the
  # row is put back by hand.
  defp fail_on_the_way_to_done(task, user) do
    {:ok, done, _hooks} = complete(task, user)
    review = Columns.get_column_by_name(done.column.board_id, "Review")

    set(task,
      status: :in_progress,
      column_id: review.id,
      completed_at: nil,
      completion_announced_at: nil
    )

    Repo.delete_all(Notification)

    assert %Task{status: :in_progress, column: %{name: "Review"}} = fresh(task)
    assert rows(:agent_task_completed) == []
  end

  # Runs `fun` once, right after the next completion in this process has
  # committed and before the followers are told. Telemetry swallows a failure in
  # `fun`, so the test asserts that it was sent `:ran_in_between`.
  defp once_in_review(fun) do
    test_pid = self()
    handler_id = "once-in-review-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :task, :moved_to_review],
      fn _event, _measurements, _metadata, _config ->
        if self() == test_pid do
          :telemetry.detach(handler_id)
          fun.()
          send(test_pid, :ran_in_between)
        end
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  defp rows(type), do: Notification |> where(event_type: ^type) |> order_by(:id) |> Repo.all()

  defp keys(type), do: type |> rows() |> Enum.map(& &1.dedupe_key)

  defp stored(task), do: ActivityEvent |> where(task_id: ^task.id) |> Repo.aggregate(:count)

  defp hook_key(ctx, step, attempt),
    do: "agent_hook_failed:#{ctx.task.claim_id}:#{step}:#{attempt}"

  defp break_notification_inserts do
    Repo.query!(
      "ALTER TABLE notifications ADD CONSTRAINT w3308_always_fails CHECK (false) NOT VALID"
    )
  end

  describe "a live hook outcome" do
    test "A failed live hook outcome notifies followers once per attempt", ctx do
      first = hook("failed", %{"attempt" => 1, "failed_command" => "mix test"})

      assert {:ok, %{accepted: 1}} = report(ctx, [first])
      assert [row] = rows(:agent_hook_failed)
      assert {row.user_id, row.task_id} == {ctx.follower.id, ctx.task.id}

      assert row.metadata == %{
               "hook" => "after_doing",
               "attempt" => 1,
               "claim_id" => ctx.task.claim_id
             }

      # The agent resends the same report.
      assert {:ok, _} = report(ctx, [first])
      assert keys(:agent_hook_failed) == [hook_key(ctx, "after_doing", 1)]

      assert {:ok, _} =
               report(ctx, [hook("started", %{"attempt" => 2}), %{first | "attempt" => 2}])

      assert keys(:agent_hook_failed) ==
               [hook_key(ctx, "after_doing", 1), hook_key(ctx, "after_doing", 2)]
    end

    test "every failed attempt in one report notifies", ctx do
      events = for attempt <- [1, 2, 2], do: hook("failed", %{"attempt" => attempt})

      assert {:ok, %{accepted: 3}} = report(ctx, events)
      assert length(rows(:agent_hook_failed)) == 2
    end

    test "five failed attempts of one hook in one claim each notify once", ctx do
      for attempt <- 1..5, _sent <- 1..2 do
        assert {:ok, _} = report(ctx, [hook("failed", %{"attempt" => attempt})])
      end

      assert keys(:agent_hook_failed) == for(n <- 1..5, do: hook_key(ctx, "after_doing", n))
    end

    test "a sixth failed attempt of one hook in one claim notifies nobody", ctx do
      # The agent chooses the numbers, so they need not follow each other.
      for attempt <- [10, 20, 30, 40, 50] do
        assert {:ok, _} = report(ctx, [hook("failed", %{"attempt" => attempt})])
      end

      assert {:ok, %{accepted: 1}} = report(ctx, [hook("failed", %{"attempt" => 6})])
      assert [_, _, _, _, _] = rows(:agent_hook_failed)
      refute hook_key(ctx, "after_doing", 6) in keys(:agent_hook_failed)
      assert stored(ctx.task) == 6

      # Another hook of the claim has a count of its own.
      other = %{"step" => "before_review", "state" => "failed", "attempt" => 1}
      assert {:ok, _} = report(ctx, [other])
      assert :agent_hook_failed |> keys() |> List.last() == hook_key(ctx, "before_review", 1)
    end

    test "six failed attempts in one report notify five times", ctx do
      events = for attempt <- 1..6, do: hook("failed", %{"attempt" => attempt})

      assert {:ok, %{accepted: 6}} = report(ctx, events)
      assert keys(:agent_hook_failed) == for(n <- 1..5, do: hook_key(ctx, "after_doing", n))
    end

    test "a new claim starts its own count", ctx do
      events = for attempt <- 1..6, do: hook("failed", %{"attempt" => attempt})
      assert {:ok, _} = report(ctx, events)

      {:ok, _} = ctx.task |> fresh() |> Tasks.unclaim_task(ctx.user, nil)
      ctx = %{ctx | task: ctx.task |> fresh() |> claim_for(ctx.user, ctx.board)}
      assert {:ok, _} = report(ctx, [hook("failed", %{"attempt" => 1})])

      assert length(rows(:agent_hook_failed)) == 6
      assert :agent_hook_failed |> keys() |> List.last() == hook_key(ctx, "after_doing", 1)
    end

    test "a failed outcome with no attempt number counts as the first", ctx do
      assert {:ok, _} = report(ctx, [hook("failed"), hook("failed", %{"attempt" => 1})])
      assert keys(:agent_hook_failed) == [hook_key(ctx, "after_doing", 1)]

      later = for attempt <- 2..6, do: hook("failed", %{"attempt" => attempt})
      assert {:ok, _} = report(ctx, later)
      assert keys(:agent_hook_failed) == for(n <- 1..5, do: hook_key(ctx, "after_doing", n))
    end

    test "a hook that timed out notifies", ctx do
      event = hook("failed", %{"attempt" => 1, "reason_code" => "timed_out"})

      assert {:ok, _} = report(ctx, [event])
      assert keys(:agent_hook_failed) == [hook_key(ctx, "after_doing", 1)]
    end

    test "a heartbeat, another state or a failed step that is no hook sends nothing", ctx do
      events = [
        %{"step" => "heartbeat"},
        hook("started", %{"attempt" => 1}),
        hook("finished", %{"attempt" => 1}),
        hook("skipped"),
        %{"step" => "implementation", "state" => "failed"}
      ]

      assert {:ok, %{accepted: 5}} = report(ctx, events)
      assert rows(:agent_hook_failed) == []
    end

    test "a report the claim check refuses sends nothing", ctx do
      task = %{ctx.task | claim_id: ctx.task.claim_id + 1}

      assert {:error, :not_claim_holder} =
               report(%{ctx | task: task}, [hook("failed", %{"attempt" => 1})])

      assert rows(:agent_hook_failed) == []
    end

    test "An Events failure does not fail POST /api/tasks/:id/activity", ctx do
      break_notification_inserts()
      events = [hook("failed", %{"attempt" => 1})]
      params = %{"claim_id" => ctx.task.claim_id, "events" => events}

      log =
        capture_log([level: :warning], fn ->
          assert ctx.conn
                 |> post(~p"/api/tasks/#{ctx.task.id}/activity", params)
                 |> json_response(202) == %{"accepted" => 1, "directive" => nil}
        end)

      assert log =~ "notification agent_hook_failed not emitted for task #{ctx.task.id}"
      refute log =~ ctx.task.title
      assert stored(ctx.task) == 1
    end
  end

  describe "a hook outcome from a result payload" do
    # /complete answers 422 to a failed after_doing_result before it stores
    # anything (next test), so this records the outcome as the endpoint does.
    test "A failed after_doing result on complete notifies followers", ctx do
      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(ctx.task, "after_doing", @failed)

      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(ctx.task, "after_doing", @failed)

      assert [row] = rows(:agent_hook_failed)
      assert row.user_id == ctx.follower.id
      assert row.dedupe_key == hook_key(ctx, "after_doing", 1)
    end

    test "a completion refused for its failed after_doing result sends nothing", ctx do
      assert ctx |> complete_over_http(%{"after_doing_result" => @failed}) |> json_response(422)

      assert rows(:agent_hook_failed) ++ rows(:agent_task_completed) == []
      assert stored(ctx.task) == 0
    end

    test "a failed after_review result accepted by /complete notifies once", ctx do
      ctx = %{ctx | task: claimed_task(ctx, %{"needs_review" => false})}

      assert ctx |> complete_over_http(%{"after_review_result" => @failed}) |> json_response(200)

      assert keys(:agent_hook_failed) == [hook_key(ctx, "after_review", 1)]
      assert [%Notification{}] = rows(:agent_task_completed)
    end

    test "a passed result sends nothing", ctx do
      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(ctx.task, "after_doing", @passed)

      assert rows(:agent_hook_failed) == []
    end

    test "the payload and the live report of one failure notify once, in either order", ctx do
      assert {:ok, :recorded} =
               AgentActivity.record_result_outcome(ctx.task, "before_doing", @failed)

      assert {:ok, _} =
               report(ctx, [%{"step" => "before_doing", "state" => "failed", "attempt" => 1}])

      assert keys(:agent_hook_failed) == [hook_key(ctx, "before_doing", 1)]

      assert {:ok, _} = report(ctx, [hook("failed", %{"attempt" => 1})])

      assert {:ok, :skipped} =
               AgentActivity.record_result_outcome(ctx.task, "after_doing", @failed)

      assert keys(:agent_hook_failed) ==
               [hook_key(ctx, "before_doing", 1), hook_key(ctx, "after_doing", 1)]
    end

    test "waits for the caller's commit, and a rolled-back outcome sends nothing", ctx do
      in_transaction = fn ending ->
        AfterCommit.after_commit(fn ->
          Repo.transaction(fn ->
            AgentActivity.record_result_outcome(ctx.task, "before_doing", @failed)
            assert rows(:agent_hook_failed) == []
            ending.()
          end)
        end)
      end

      in_transaction.(fn -> Repo.rollback(:undone) end)
      assert rows(:agent_hook_failed) == []

      in_transaction.(fn -> :kept end)
      assert [%Notification{}] = rows(:agent_hook_failed)
    end

    test "an Events failure does not fail the recording", ctx do
      break_notification_inserts()

      log =
        capture_log([level: :warning], fn ->
          assert {:ok, :recorded} =
                   AgentActivity.record_result_outcome(ctx.task, "after_doing", @failed)
        end)

      assert log =~ "notification agent_hook_failed not emitted for task #{ctx.task.id}"
      assert stored(ctx.task) == 1
    end
  end

  describe "a goal's failed after-goal step" do
    # The goal's last task, completed over the API by the followed agent.
    setup ctx do
      goal = create_open_task(ctx.ready, ctx.user, %{"type" => "goal"})
      child = claimed_task(ctx, %{"needs_review" => false, "parent_id" => goal.id})
      by_agent = %{"agent_name" => @agent}
      assert %{ctx | task: child} |> complete_over_http(by_agent) |> json_response(200)
      assert fresh(goal).after_goal_status == :pending

      %{goal: goal}
    end

    defp report_after_goal(ctx, result),
      do:
        ctx.conn |> patch(~p"/api/tasks/#{ctx.goal.id}/after_goal", result) |> json_response(200)

    test "a failed report through the API notifies the follower", ctx do
      report_after_goal(ctx, @failed)
      report_after_goal(ctx, @failed)

      assert [row] = rows(:agent_hook_failed)
      assert {row.user_id, row.task_id} == {ctx.follower.id, ctx.goal.id}
      assert row.metadata == %{"hook" => "after_goal", "streak_start" => 0}
      assert row.dedupe_key == "agent_hook_failed:goal:#{ctx.goal.id}:0"
      assert [%Notification{user_id: creator_id}] = rows(:after_goal_failed)
      assert creator_id == ctx.user.id
    end

    test "a goal that was claimed before it became one tells the follower once", ctx do
      {:ok, _claim_id} = TaskClaim.record(ctx.goal.id, DateTime.utc_now())
      set(ctx.goal, claimed_by_agent: @agent, assigned_to_id: ctx.user.id)

      report_after_goal(ctx, @failed)
      assert [_one] = rows(:agent_hook_failed)
    end

    test "a passed report tells the follower nothing", ctx do
      report_after_goal(ctx, @passed)
      assert rows(:agent_hook_failed) == []
    end
  end

  describe "completing a task" do
    test "Completing a task notifies the agent's followers", ctx do
      task = claimed_task(ctx, %{"needs_review" => false})

      assert {:ok, done, _hooks} = complete(task, ctx.user)

      assert [row] = rows(:agent_task_completed)
      assert {row.user_id, row.task_id} == {ctx.follower.id, task.id}

      assert row.dedupe_key ==
               "agent_task_completed:#{task.id}:#{DateTime.to_unix(done.completion_announced_at, :microsecond)}"
    end

    # D525: reopening clears the claim the followers are otherwise found by.
    test "a reopened task completed without a new claim notifies the completer's followers",
         ctx do
      task = claimed_task(ctx, %{"needs_review" => false})
      assert {:ok, _done, _hooks} = complete(task, ctx.user)
      Repo.delete_all(Notification)
      drag(task, [ctx.doing])
      assert %{claimed_by_agent: nil, completed_by_agent: nil} = fresh(task)

      assert {:ok, %Task{status: :completed}, _hooks} = complete(fresh(task), ctx.user)

      assert [row] = rows(:agent_task_completed)
      assert {row.user_id, row.task_id} == {ctx.follower.id, task.id}
    end

    test "Who Else Is Watching: two followers of the agent on the same board each hear once",
         ctx do
      second = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, second, :read_only, ctx.user)
      follow(second, ctx.user)
      task = claimed_task(ctx, %{"needs_review" => true})

      assert {:ok, _in_review, _hooks} = complete(task, ctx.user)
      set(task, needs_review: false)
      assert {:ok, _done, _hooks} = complete(fresh(task), ctx.user)

      assert :agent_task_completed |> rows() |> Enum.map(& &1.user_id) |> Enum.sort() ==
               Enum.sort([ctx.follower.id, second.id])
    end

    test "a task that needs review notifies when its agent completes it, not at the approval",
         ctx do
      task = claimed_task(ctx, %{"needs_review" => true})

      assert {:ok, %Task{completed_at: nil} = in_review, _hooks} = complete(task, ctx.user)
      assert [%Notification{user_id: user_id}] = rows(:agent_task_completed)
      assert user_id == ctx.follower.id

      assert {:ok, %Task{status: :completed}} =
               ctx.user |> Scope.for_user() |> Reviews.approve_review(fresh(in_review))

      assert length(rows(:agent_task_completed)) == 1
    end

    test "completing it again after changes were requested notifies again", ctx do
      task = claimed_task(ctx, %{"needs_review" => true})
      assert {:ok, in_review, _hooks} = complete(task, ctx.user)

      sent_back = set_review_status(in_review, :changes_requested, ctx.user)
      assert {:ok, reworked} = AgentWorkflow.mark_reviewed(sent_back, ctx.user)
      assert length(rows(:agent_task_completed)) == 1

      assert {:ok, _again, _hooks} = complete(fresh(reworked), ctx.user)
      assert length(rows(:agent_task_completed)) == 2
    end

    test "a retried completion of a task waiting for its review sends nothing more", ctx do
      task = claimed_task(ctx, %{"needs_review" => true})
      assert {:ok, _in_review, _hooks} = complete(task, ctx.user)
      assert {:already_completed, _again, _hooks} = complete(fresh(task), ctx.user)

      assert length(rows(:agent_task_completed)) == 1
    end

    test "the first completion of a task someone moved to Review by hand notifies", ctx do
      task = claimed_task(ctx, %{"needs_review" => true})
      review = Kanban.Columns.get_column_by_name(ctx.board.id, "Review")
      Task |> where(id: ^task.id) |> Repo.update_all(set: [column_id: review.id])

      assert {:ok, _in_review, _hooks} = complete(fresh(task), ctx.user)
      assert length(rows(:agent_task_completed)) == 1
    end

    test "a new claim's completion of a task moved back to Review by hand notifies", ctx do
      task = claimed_task(ctx, %{"needs_review" => true})
      assert {:ok, in_review, _hooks} = complete(task, ctx.user)

      claimed_again = DateTime.add(in_review.review_requested_at, 1)
      Task |> where(id: ^task.id) |> Repo.update_all(set: [claimed_at: claimed_again])

      assert {:ok, _in_review, _hooks} = complete(fresh(task), ctx.user)
      assert length(rows(:agent_task_completed)) == 2
    end

    test "A completion after a hand move out of Review and back notifies followers again", ctx do
      task = claimed_task(ctx, %{"needs_review" => true})
      assert {:ok, in_review, _hooks} = complete(task, ctx.user)

      drag(task, [ctx.doing, ctx.review])
      assert fresh(task).completed_by_id == in_review.completed_by_id

      assert {:ok, _again, _hooks} = complete(fresh(task), ctx.user)
      assert length(rows(:agent_task_completed)) == 2
    end

    test "A retry after needs_review was switched off notifies followers once", ctx do
      task = claimed_task(ctx, %{"needs_review" => true})
      assert {:ok, _in_review, _hooks} = complete(task, ctx.user)
      set(task, needs_review: false)

      assert {:ok, %Task{status: :completed}, _hooks} = complete(fresh(task), ctx.user)
      assert length(rows(:agent_task_completed)) == 1
    end

    test "new work completed after needs_review was switched off notifies again", ctx do
      task = claimed_task(ctx, %{"needs_review" => true})
      assert {:ok, in_review, _hooks} = complete(task, ctx.user)
      set_review_status(in_review, :changes_requested, ctx.user)
      set(task, needs_review: false)

      assert {:ok, %Task{status: :completed}, _hooks} = complete(fresh(task), ctx.user)
      assert length(rows(:agent_task_completed)) == 2
    end

    test "corrections sent while the task waits for its review send nothing more", ctx do
      task = claimed_task(ctx, %{"needs_review" => true})
      assert {:ok, _in_review, _hooks} = complete(task, ctx.user)

      for summary <- ["Corrected", "Corrected again"] do
        assert {:ok, _corrected, _hooks} = complete_with(fresh(task), ctx.user, summary)
      end

      assert length(rows(:agent_task_completed)) == 1
    end

    test "A retry after the move to Done failed still notifies followers", ctx do
      task = claimed_task(ctx, %{"needs_review" => false})
      fail_on_the_way_to_done(task, ctx.user)

      assert {:ok, %Task{status: :completed}, _hooks} = complete(fresh(task), ctx.user)
      assert length(rows(:agent_task_completed)) == 1
    end

    test "a second move to Done that failed after an announced completion notifies on its retry",
         ctx do
      task = claimed_task(ctx, %{"needs_review" => false})
      assert {:ok, _done, _hooks} = complete(task, ctx.user)
      Repo.delete_all(Notification)
      drag(task, [ctx.doing])
      fail_on_the_way_to_done(fresh(task), ctx.user)

      assert {:ok, %Task{status: :completed}, _hooks} = complete(fresh(task), ctx.user)
      assert length(rows(:agent_task_completed)) == 1
    end

    test "a completion that failed on its way to Done notifies once a person finishes the task",
         ctx do
      scope = Scope.for_user(ctx.user)

      finishes = %{
        drag: &Tasks.move_task(&1, ctx.done, 0),
        bulk_move: &BulkActions.move(scope, ctx.board, [&1.id], ctx.done.id),
        mark_done: &AgentWorkflow.mark_done(&1, ctx.user),
        approval: fn task ->
          set(task, needs_review: true)
          in_review = fresh(task)
          Reviews.approve_review(scope, in_review)
        end
      }

      for {way, finish} <- finishes do
        task = claimed_task(ctx, %{"needs_review" => false})
        fail_on_the_way_to_done(task, ctx.user)

        task |> fresh() |> finish.()
        assert fresh(task).status == :completed

        assert {way, [task.id]} ==
                 {way, :agent_task_completed |> rows() |> Enum.map(& &1.task_id)}

        # Finished again after a return, with no new completion.
        drag(task, [ctx.doing, ctx.done])
        assert length(rows(:agent_task_completed)) == 1
        Repo.delete_all(Notification)
      end
    end

    test "a task no agent completed, or one taken up again since, notifies nobody when a person finishes it",
         ctx do
      drag(ctx.task, [ctx.done])

      task = claimed_task(ctx, %{"needs_review" => false})
      fail_on_the_way_to_done(task, ctx.user)
      drag(task, [ctx.doing, ctx.done])

      assert rows(:agent_task_completed) == []
    end

    test "Shadow Decision: needs_review switched on after a completion failed on its way to Done notifies once",
         ctx do
      task = claimed_task(ctx, %{"needs_review" => false})
      fail_on_the_way_to_done(task, ctx.user)
      set(task, needs_review: true)

      # The same completion, so the review it finds is left as it is.
      for _ <- 1..2 do
        assert {:already_completed, _task, _hooks} = complete(fresh(task), ctx.user)
        assert length(rows(:agent_task_completed)) == 1
      end
    end

    test "Shadow Decision: needs_review switched on after a completion reached Done notifies for the next one",
         ctx do
      task = claimed_task(ctx, %{"needs_review" => false})
      assert {:ok, _done, _hooks} = complete(task, ctx.user)
      set(task, needs_review: true)

      # In the same second, and with no stamp of a return from Review.
      drag(task, [ctx.doing])
      assert {:ok, _in_review, _hooks} = complete(fresh(task), ctx.user)
      assert length(rows(:agent_task_completed)) == 2

      drag(task, [ctx.done, ctx.review])
      assert {:ok, _in_review, _hooks} = complete(fresh(task), ctx.user)
      assert length(rows(:agent_task_completed)) == 3
    end

    test "Two simultaneous completions notify followers once", ctx do
      for needs_review <- [true, false] do
        task = claimed_task(ctx, %{"needs_review" => needs_review})

        results =
          [task, task]
          |> Elixir.Task.async_stream(&complete(&1, ctx.user))
          |> Enum.map(fn {:ok, result} -> result end)

        assert Enum.any?(results, &match?({:ok, _task, _hooks}, &1))
        assert :agent_task_completed |> rows() |> Enum.count(&(&1.task_id == task.id)) == 1
      end
    end

    test "two completions that both read the task in Review notify followers once", ctx do
      task = claimed_task(ctx, %{"needs_review" => true})
      drag(task, [ctx.review])
      read_by_both = fresh(task)

      assert {:ok, _first, _hooks} = complete(read_by_both, ctx.user)
      assert {:ok, _second, _hooks} = complete(read_by_both, ctx.user)
      assert length(rows(:agent_task_completed)) == 1
    end

    test "a second completion before the followers are told is refused, and they are told once",
         ctx do
      task = claimed_task(ctx, %{"needs_review" => false})

      once_in_review(fn ->
        assert {:error, :invalid_status} = complete(fresh(task), ctx.user)
        assert {:error, :invalid_status} = complete(task, ctx.user)
        assert rows(:agent_task_completed) == []
      end)

      assert {:ok, %Task{status: :completed}, _hooks} = complete(task, ctx.user)
      assert_received :ran_in_between
      assert length(rows(:agent_task_completed)) == 1
    end

    test "a completion by the person a task in Review was reassigned to notifies", ctx do
      {:ok, _} = Boards.add_user_to_board(ctx.board, ctx.other, :modify, ctx.user)
      follow(ctx.follower, ctx.other)
      task = claimed_task(ctx, %{"needs_review" => true})
      assert {:ok, _in_review, _hooks} = complete(task, ctx.user)
      set(task, assigned_to_id: ctx.other.id)

      # The same words, from someone else's agent.
      assert {:ok, again, _hooks} = complete(fresh(task), ctx.other)
      assert again.completed_by_id == ctx.other.id
      assert length(rows(:agent_task_completed)) == 2

      assert {:ok, _corrected, _hooks} = complete_with(fresh(task), ctx.other, "Corrected")
      assert length(rows(:agent_task_completed)) == 2
    end

    test "a verdict recorded while a correction is on its way does not outlive it", ctx do
      task = claimed_task(ctx, %{"needs_review" => true})
      assert {:ok, _in_review, _hooks} = complete(task, ctx.user)
      read_before = fresh(task)
      set_review_status(fresh(task), :changes_requested, ctx.other)

      assert {:ok, _new_round, _hooks} = complete_with(read_before, ctx.user, "Corrected")
      assert %Task{review_status: nil, reviewed_at: nil, reviewed_by_id: nil} = fresh(task)
      assert length(rows(:agent_task_completed)) == 2

      assert {:ok, _corrected, _hooks} = complete_with(fresh(task), ctx.user, "And again")
      assert length(rows(:agent_task_completed)) == 2
    end

    test "a task unclaimed before the followers are told still notifies those of its agent",
         ctx do
      task = claimed_task(ctx, %{"needs_review" => false})

      once_in_review(fn ->
        # What a release leaves of it.
        set(task,
          status: :open,
          column_id: ctx.ready.id,
          assigned_to_id: nil,
          claimed_by_agent: nil,
          completed_by_agent: nil
        )
      end)

      assert {:ok, _task, _hooks} = complete(task, ctx.user)
      assert_received :ran_in_between
      assert [%Notification{user_id: user_id}] = rows(:agent_task_completed)
      assert user_id == ctx.follower.id
    end

    test "Pull the Rug: a task deleted between its completion and the notification sends nothing",
         ctx do
      task = claimed_task(ctx, %{"needs_review" => true})
      once_in_review(fn -> Task |> where(id: ^task.id) |> Repo.delete_all() end)

      log =
        capture_log([level: :warning], fn ->
          assert {:ok, _in_review, _hooks} = complete(task, ctx.user)
        end)

      assert_received :ran_in_between

      assert rows(:agent_task_completed) == []
      assert log =~ "notification agent_task_completed not emitted for task #{task.id}"
      refute log =~ task.title
    end

    # No stamp counts as never announced: one more notice, then no more.
    test "a task completed before the migration, with no stamp, completed again in Review notifies once more",
         ctx do
      for summary <- ["Did the work", "Corrected"] do
        task = claimed_task(ctx, %{"needs_review" => true})
        assert {:ok, _in_review, _hooks} = complete(task, ctx.user)
        set(task, completion_announced_at: nil)
        Repo.delete_all(Notification)

        for _ <- 1..2 do
          complete_with(fresh(task), ctx.user, summary)
          assert length(rows(:agent_task_completed)) == 1
        end
      end
    end

    test "The stamp never appears in the task JSON and cannot be set through the API", ctx do
      field = "completion_announced_at"
      forged = "2026-01-01T00:00:00.000000Z"
      task = claimed_task(ctx, %{"needs_review" => true})

      completed = ctx |> Map.put(:task, task) |> complete_over_http(%{}) |> response(200)
      assert %DateTime{} = announced_at = fresh(task).completion_announced_at
      shown = ctx.conn |> get(~p"/api/tasks/#{task.id}") |> response(200)
      listed = ctx.conn |> get(~p"/api/tasks") |> response(200)
      slim = ctx.conn |> get(~p"/api/tasks?response_view=slim") |> response(200)

      for body <- [completed, shown, listed, slim] do
        assert body =~ task.identifier
        refute body =~ field
      end

      assert ctx.conn |> get(~p"/api/tasks/#{task.id}?fields=#{field}") |> response(422)

      assert ctx.conn
             |> patch(~p"/api/tasks/#{task.id}", task: %{field => forged})
             |> json_response(422)

      assert fresh(task).completion_announced_at == announced_at

      single = %{"title" => "Forged single", field => forged}
      child = %{"title" => "Forged child", "type" => "work", field => forged}
      goal = %{"title" => "Forged goal", "type" => "goal", field => forged, "tasks" => [child]}
      assert ctx.conn |> post(~p"/api/tasks", task: single) |> json_response(201)
      assert ctx.conn |> post(~p"/api/tasks/batch", goals: [goal]) |> json_response(201)

      stamps =
        Task |> where([t], like(t.title, "Forged%")) |> select([t], t.completion_announced_at)

      assert Repo.all(stamps) == [nil, nil, nil]
    end

    test "a refused completion sends nothing", ctx do
      assert {:error, :not_authorized} = complete(ctx.task, ctx.other)
      assert rows(:agent_task_completed) == []
    end

    test "A failure while announcing does not fail the completion", ctx do
      break_notification_inserts()

      for {needs_review, column} <- [{false, "Done"}, {true, "Review"}] do
        task = claimed_task(ctx, %{"needs_review" => needs_review})

        log =
          capture_log([level: :warning], fn ->
            assert {:ok, %Task{}, _hooks} = complete(task, ctx.user)
          end)

        assert fresh(task).column.name == column
        assert log =~ "notification agent_task_completed not emitted for task #{task.id}"
        refute log =~ task.title
        refute log =~ @agent
        refute log =~ ctx.follower.email
      end
    end
  end
end
