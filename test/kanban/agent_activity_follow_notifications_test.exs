defmodule Kanban.AgentActivityFollowNotificationsTest do
  @moduledoc """
  Where a followed agent's failed hook and completed task tell its followers
  (W3308). `Kanban.Notifications.EventsTest` covers what is sent and to whom;
  the Silent sweep is in `Kanban.Notifications.AgentSilentWorkerTest`.
  """
  use KanbanWeb.ConnCase, async: true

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
  alias Kanban.Notifications.Notification
  alias Kanban.Repo
  alias Kanban.Reviews
  alias Kanban.Tasks.AgentWorkflow
  alias Kanban.Tasks.Task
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

  defp complete(task, user),
    do: AgentWorkflow.complete_task(task, user, valid_complete_params(), @agent)

  defp complete_over_http(ctx, results) do
    params =
      valid_complete_params()
      |> Map.merge(%{"after_doing_result" => @passed, "before_review_result" => @passed})
      |> Map.merge(results)

    patch(ctx.conn, ~p"/api/tasks/#{ctx.task.id}/complete", params)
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
      assert row.metadata == %{"hook" => "after_doing"}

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

  describe "completing a task" do
    test "Completing a task notifies the agent's followers", ctx do
      task = claimed_task(ctx, %{"needs_review" => false})

      assert {:ok, done, _hooks} = complete(task, ctx.user)

      assert [row] = rows(:agent_task_completed)
      assert {row.user_id, row.task_id} == {ctx.follower.id, task.id}

      assert row.dedupe_key ==
               "agent_task_completed:#{task.id}:#{DateTime.to_unix(done.completed_at)}"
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

    test "a refused completion sends nothing", ctx do
      assert {:error, :not_authorized} = complete(ctx.task, ctx.other)
      assert rows(:agent_task_completed) == []
    end

    test "an Events failure does not fail the completion", ctx do
      task = claimed_task(ctx, %{"needs_review" => false})
      break_notification_inserts()

      log =
        capture_log([level: :warning], fn ->
          assert {:ok, %Task{status: :completed}, _hooks} = complete(task, ctx.user)
        end)

      assert log =~ "notification agent_task_completed not emitted for task #{task.id}"
    end
  end
end
