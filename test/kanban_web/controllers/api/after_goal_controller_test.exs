defmodule KanbanWeb.API.AfterGoalControllerTest do
  @moduledoc """
  Integration tests for the after_goal protocol (W493 / G113):

    * `PATCH /api/tasks/:id/after_goal` endpoint behavior
    * Goal Done gating on `after_goal_status`
    * Back-compat path via the Oban grace worker
    * Idempotency on duplicate / late reports
  """

  use KanbanWeb.ConnCase
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures

  alias Kanban.AfterGoal.GraceWorker
  alias Kanban.ApiTokens
  alias Kanban.Columns
  alias Kanban.Notifications.Notification
  alias Kanban.Tasks

  @moduletag capture_log: true

  setup %{conn: conn} do
    user = user_fixture()
    board = ai_optimized_board_fixture(user)

    {:ok, {_token_struct, plain_token}} =
      ApiTokens.create_api_token(user, board, %{
        "name" => "Test Token",
        "agent_capabilities" => ["code_generation", "testing"]
      })

    columns = Columns.list_columns(board)
    doing_column = Enum.find(columns, &(&1.name == "Doing"))
    done_column = Enum.find(columns, &(&1.name == "Done"))

    conn =
      conn
      |> put_req_header("accept", "application/json")
      |> put_req_header("authorization", "Bearer #{plain_token}")

    %{
      conn: conn,
      user: user,
      board: board,
      doing_column: doing_column,
      done_column: done_column
    }
  end

  defp valid_completion_params do
    %{
      "completion_summary" => "Implemented feature",
      "actual_complexity" => "small",
      "actual_files_changed" => "1 file",
      "time_spent_minutes" => 10,
      "after_doing_result" => %{
        "exit_code" => 0,
        "output" => "tests pass",
        "duration_ms" => 100
      },
      "before_review_result" => %{
        "exit_code" => 0,
        "output" => "PR created",
        "duration_ms" => 100
      }
    }
  end

  defp create_goal_with_single_child(ctx) do
    %{user: user, doing_column: doing_column} = ctx

    {:ok, goal} =
      Tasks.create_task(doing_column, %{
        "title" => "Goal-#{System.unique_integer([:positive])}",
        "type" => "goal",
        "created_by_id" => user.id
      })

    {:ok, child} =
      Tasks.create_task(doing_column, %{
        "title" => "Only child",
        "status" => "in_progress",
        "needs_review" => false,
        "claimed_at" => DateTime.utc_now(),
        "claim_expires_at" => DateTime.add(DateTime.utc_now(), 3600, :second),
        "assigned_to_id" => user.id,
        "created_by_id" => user.id,
        "parent_id" => goal.id
      })

    %{goal: goal, child: child}
  end

  describe "auto-done last-child completion sets after_goal_status :pending and gates goal Done" do
    test "goal stays In Progress (not in Done) until after_goal reports succeeded", ctx do
      %{conn: conn, done_column: done_column} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)

      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      reloaded_goal = Tasks.get_task!(goal.id)
      assert reloaded_goal.after_goal_status == :pending
      refute reloaded_goal.column_id == done_column.id
    end

    test "Oban grace worker is enqueued on last-child completion", ctx do
      %{conn: conn} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)

      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      assert_enqueued(worker: GraceWorker, args: %{"goal_id" => goal.id})
    end
  end

  # W2059: the slim completion view exists to stop the echoed review payload
  # truncating the response and silently killing after_goal detection. These
  # tests pin the hook contract stride-hook.sh actually depends on:
  # `.hooks[].name`, `.hooks[].env`, and `.data.parent_id` as the GOAL_ID
  # fallback. If any of them stops surviving the slim view, the goal-completion
  # push stops firing with no error anywhere — the exact silent failure D118
  # and D119 were written to work around.
  describe "last-child completion under response_view=slim" do
    test "the after_goal hook entry still rides on the slim response", ctx do
      %{conn: conn} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)

      conn =
        patch(
          conn,
          ~p"/api/tasks/#{child.id}/complete?response_view=slim",
          valid_completion_params()
        )

      body = json_response(conn, 200)

      after_goal = Enum.find(body["hooks"] || [], &(&1["name"] == "after_goal"))
      assert after_goal, "after_goal hook entry must survive the slim view"
      assert after_goal["env"], "the hook's env block must survive"
      assert_goal_env(after_goal["env"], goal)

      # The GOAL_ID fallback the plugin keeps for older servers.
      assert body["data"]["parent_id"] == goal.id
    end

    test "the slim response omits the echoed review payload", ctx do
      %{conn: conn} = ctx
      %{child: child} = create_goal_with_single_child(ctx)

      conn =
        patch(
          conn,
          ~p"/api/tasks/#{child.id}/complete?response_view=slim",
          valid_completion_params()
        )

      data = json_response(conn, 200)["data"]

      for field <- ~w(reviewer_result explorer_result review_report workflow_steps
                      completion_notes completion_summary changed_files) do
        refute Map.has_key?(data, field), "slim completion must not echo #{field}"
      end
    end

    test "the goal still transitions exactly as it does under the full view", ctx do
      %{conn: conn, done_column: done_column} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)

      patch(
        conn,
        ~p"/api/tasks/#{child.id}/complete?response_view=slim",
        valid_completion_params()
      )

      reloaded_goal = Tasks.get_task!(goal.id)
      assert reloaded_goal.after_goal_status == :pending
      refute reloaded_goal.column_id == done_column.id
      assert_enqueued(worker: GraceWorker, args: %{"goal_id" => goal.id})
    end

    test "the full view still carries the after_goal entry too", ctx do
      %{conn: conn} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)

      conn = patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())
      body = json_response(conn, 200)

      after_goal = Enum.find(body["hooks"] || [], &(&1["name"] == "after_goal"))
      assert after_goal
      assert_goal_env(after_goal["env"], goal)
      # ... and still echoes the full task, unchanged.
      assert Map.has_key?(body["data"], "completion_summary")
    end
  end

  describe "PATCH /api/tasks/:id/after_goal — success path" do
    test "exit_code 0 flips status to :succeeded and promotes goal to Done", ctx do
      %{conn: conn, done_column: done_column} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      conn =
        patch(conn, ~p"/api/tasks/#{goal.id}/after_goal", %{
          "exit_code" => 0,
          "output" => "after_goal ran",
          "duration_ms" => 1234
        })

      assert json_response(conn, 200)
      reloaded_goal = Tasks.get_task!(goal.id)
      assert reloaded_goal.after_goal_status == :succeeded
      assert reloaded_goal.column_id == done_column.id
      assert reloaded_goal.after_goal_result["exit_code"] == 0
      assert reloaded_goal.after_goal_result["output"] == "after_goal ran"
      assert length(reloaded_goal.after_goal_attempts) == 1
    end

    test "API: after a successful after_goal report the next task is the one that waited for the goal",
         ctx do
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      ready = ctx.board |> Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))

      {:ok, waiting} =
        Tasks.create_task(ready, %{
          "title" => "Work after the goal",
          "dependencies" => [goal.identifier],
          "created_by_id" => ctx.user.id
        })

      patch(ctx.conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())
      assert ctx.conn |> get(~p"/api/tasks/next") |> json_response(404)

      ctx.conn
      |> patch(~p"/api/tasks/#{goal.id}/after_goal", %{
        "exit_code" => 0,
        "output" => "ok",
        "duration_ms" => 1
      })
      |> json_response(200)

      assert %{"data" => next} = ctx.conn |> get(~p"/api/tasks/next") |> json_response(200)
      assert next["identifier"] == waiting.identifier
    end

    # An empty `## after_goal` section did no work and reports exactly this
    # body, so zero is the lower bound that must be accepted.
    test "a zero duration_ms is accepted and stored", ctx do
      %{conn: conn, done_column: done_column} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      conn =
        patch(conn, ~p"/api/tasks/#{goal.id}/after_goal", %{
          "exit_code" => 0,
          "output" => "",
          "duration_ms" => 0
        })

      assert json_response(conn, 200)
      reloaded_goal = Tasks.get_task!(goal.id)
      assert reloaded_goal.after_goal_status == :succeeded
      assert reloaded_goal.column_id == done_column.id
      assert reloaded_goal.after_goal_result["duration_ms"] == 0
    end

    test "result has reported_at timestamp appended by the server", ctx do
      %{conn: conn} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      patch(conn, ~p"/api/tasks/#{goal.id}/after_goal", %{
        "exit_code" => 0,
        "output" => "ok",
        "duration_ms" => 1
      })

      reloaded_goal = Tasks.get_task!(goal.id)
      assert reloaded_goal.after_goal_result["reported_at"]
    end

    test "promotion to Done broadcasts :task_moved on the board topic", ctx do
      %{conn: conn, board: board, done_column: done_column} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{board.id}")

      patch(conn, ~p"/api/tasks/#{goal.id}/after_goal", %{
        "exit_code" => 0,
        "output" => "ok",
        "duration_ms" => 1
      })

      assert_receive {Kanban.Tasks, :task_moved, broadcasted_goal}, 500
      assert broadcasted_goal.id == goal.id
      assert broadcasted_goal.column_id == done_column.id
    end
  end

  describe "PATCH /api/tasks/:id/after_goal — failure path" do
    test "non-zero exit appends to audit log; goal stays In Progress; succeeds on retry", ctx do
      %{conn: conn, done_column: done_column} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      # First attempt: failure.
      patch(conn, ~p"/api/tasks/#{goal.id}/after_goal", %{
        "exit_code" => 1,
        "output" => "tests failed",
        "duration_ms" => 500
      })

      reloaded_goal = Tasks.get_task!(goal.id)
      assert reloaded_goal.after_goal_status == :pending
      refute reloaded_goal.column_id == done_column.id
      assert length(reloaded_goal.after_goal_attempts) == 1
      [first_attempt] = reloaded_goal.after_goal_attempts
      assert first_attempt["exit_code"] == 1

      # Second attempt: success — promotes.
      patch(conn, ~p"/api/tasks/#{goal.id}/after_goal", %{
        "exit_code" => 0,
        "output" => "all green",
        "duration_ms" => 250
      })

      retried_goal = Tasks.get_task!(goal.id)
      assert retried_goal.after_goal_status == :succeeded
      assert retried_goal.column_id == done_column.id
      assert length(retried_goal.after_goal_attempts) == 2
      assert Enum.map(retried_goal.after_goal_attempts, & &1["exit_code"]) == [1, 0]
    end
  end

  describe "back-compat: Oban grace window fallback" do
    test "draining the grace queue promotes the goal when agent never reports", ctx do
      %{conn: conn, done_column: done_column} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      assert_enqueued(worker: GraceWorker, args: %{"goal_id" => goal.id})

      # Drain — simulates the grace window expiring without an agent report.
      assert %{success: 1} =
               Oban.drain_queue(queue: :after_goal_grace, with_scheduled: true)

      reloaded_goal = Tasks.get_task!(goal.id)
      assert reloaded_goal.after_goal_status == :succeeded
      assert reloaded_goal.column_id == done_column.id

      [grace_attempt] = reloaded_goal.after_goal_attempts
      assert grace_attempt["source"] == "after_goal_grace_worker"
      assert grace_attempt["exit_code"] == 0
    end

    test "agent report before grace fire makes the worker a no-op", ctx do
      %{conn: conn} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      # Agent reports first.
      patch(conn, ~p"/api/tasks/#{goal.id}/after_goal", %{
        "exit_code" => 0,
        "output" => "agent reported",
        "duration_ms" => 100
      })

      pre_drain_goal = Tasks.get_task!(goal.id)
      assert pre_drain_goal.after_goal_status == :succeeded
      assert length(pre_drain_goal.after_goal_attempts) == 1

      # Now drain — worker should observe :succeeded and no-op.
      Oban.drain_queue(queue: :after_goal_grace, with_scheduled: true)

      post_drain_goal = Tasks.get_task!(goal.id)
      assert post_drain_goal.after_goal_status == :succeeded
      # No additional attempts appended by the worker.
      assert length(post_drain_goal.after_goal_attempts) == 1
    end

    test "a failed report through the API keeps the goal open when the job runs", ctx do
      %{conn: conn, done_column: done_column} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())
      waiting_column_id = Tasks.get_task!(goal.id).column_id
      refute waiting_column_id == done_column.id

      failure = %{"exit_code" => 1, "output" => "push rejected", "duration_ms" => 500}
      conn |> patch(~p"/api/tasks/#{goal.id}/after_goal", failure) |> json_response(200)

      # The job runs, is done with the goal and is not retried.
      assert %{success: 1, failure: 0} =
               Oban.drain_queue(queue: :after_goal_grace, with_scheduled: true)

      failed_goal = Tasks.get_task!(goal.id)

      assert {failed_goal.after_goal_status, failed_goal.column_id} ==
               {:pending, waiting_column_id}

      assert [%{"exit_code" => 1, "output" => "push rejected"}] = failed_goal.after_goal_attempts

      # A later success still finishes it.
      success = %{"exit_code" => 0, "output" => "pushed", "duration_ms" => 500}
      conn |> patch(~p"/api/tasks/#{goal.id}/after_goal", success) |> json_response(200)

      finished_goal = Tasks.get_task!(goal.id)

      assert {finished_goal.after_goal_status, finished_goal.column_id} ==
               {:succeeded, done_column.id}

      assert Enum.map(finished_goal.after_goal_attempts, & &1["exit_code"]) == [1, 0]
    end
  end

  describe "PATCH /api/tasks/:id/after_goal — response" do
    test "the after_goal response keeps its shape", ctx do
      %{conn: conn, done_column: done_column} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())
      waiting_column_id = Tasks.get_task!(goal.id).column_id

      shown = conn |> get(~p"/api/tasks/#{goal.id}") |> json_response(200)
      task_view_keys = shown["data"] |> Map.drop(["attachments", "comment_count"]) |> Map.keys()

      # A failure, then the success that moves the goal, which answers with
      # the goal as it was before the move.
      for exit_code <- [1, 0] do
        report = %{"exit_code" => exit_code, "output" => "hook", "duration_ms" => 5}

        body =
          conn |> patch(~p"/api/tasks/#{goal.id}/after_goal", report) |> json_response(200)

        assert Map.keys(body) == ["current_skills_version", "data"]
        assert Map.keys(body["data"]) == task_view_keys
        assert {body["data"]["id"], body["data"]["column_id"]} == {goal.id, waiting_column_id}
      end

      assert Tasks.get_task!(goal.id).column_id == done_column.id
    end
  end

  describe "idempotency" do
    test "duplicate success report after goal already :succeeded is audit-logged but no-op",
         ctx do
      %{conn: conn, done_column: done_column} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      patch(conn, ~p"/api/tasks/#{goal.id}/after_goal", %{
        "exit_code" => 0,
        "output" => "first",
        "duration_ms" => 1
      })

      # Second report after already :succeeded — must be accepted (200)
      # and appended to the audit log; no re-promotion needed.
      conn =
        patch(conn, ~p"/api/tasks/#{goal.id}/after_goal", %{
          "exit_code" => 0,
          "output" => "second",
          "duration_ms" => 2
        })

      assert json_response(conn, 200)
      reloaded_goal = Tasks.get_task!(goal.id)
      assert reloaded_goal.after_goal_status == :succeeded
      assert reloaded_goal.column_id == done_column.id
      assert length(reloaded_goal.after_goal_attempts) == 2
    end
  end

  describe "endpoint validation" do
    test "returns 422 for a negative duration_ms and records nothing", ctx do
      %{conn: conn} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      conn =
        patch(conn, ~p"/api/tasks/#{goal.id}/after_goal", %{
          "exit_code" => 0,
          "output" => "",
          "duration_ms" => -1
        })

      assert json_response(conn, 422)["error"] =~ "duration_ms: non-negative integer"
      assert Tasks.get_task!(goal.id).after_goal_attempts in [nil, []]
    end

    # D383: JSON "\u0000" decodes to a NUL byte, which the jsonb columns cannot
    # store. The body is sent as raw JSON so the escape goes through the parser.
    test "returns 422 for an output holding a NUL byte and records nothing", ctx do
      %{conn: conn} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      conn =
        conn
        |> put_req_header("content-type", "application/json")
        |> patch(
          ~p"/api/tasks/#{goal.id}/after_goal",
          ~s({"exit_code": 0, "output": "pushed\\u0000done", "duration_ms": 5})
        )

      error = json_response(conn, 422)["error"]
      assert error =~ "after_goal output contains characters that are not allowed"
      refute error =~ "pushed"
      assert Tasks.get_task!(goal.id).after_goal_attempts in [nil, []]
    end

    test "returns 422 when target task is not a goal", ctx do
      %{conn: conn, user: user, doing_column: doing_column} = ctx

      {:ok, work_task} =
        Tasks.create_task(doing_column, %{
          "title" => "Work, not a goal",
          "created_by_id" => user.id
        })

      conn =
        patch(conn, ~p"/api/tasks/#{work_task.id}/after_goal", %{
          "exit_code" => 0,
          "output" => "x",
          "duration_ms" => 1
        })

      assert response = json_response(conn, 422)
      assert response["error"] =~ "after_goal can only be reported against tasks of type goal"
    end

    test "returns 422 when goal has no in-flight after_goal lifecycle", ctx do
      %{conn: conn, user: user, doing_column: doing_column} = ctx

      {:ok, goal} =
        Tasks.create_task(doing_column, %{
          "title" => "Standalone goal",
          "type" => "goal",
          "created_by_id" => user.id
        })

      conn =
        patch(conn, ~p"/api/tasks/#{goal.id}/after_goal", %{
          "exit_code" => 0,
          "output" => "x",
          "duration_ms" => 1
        })

      assert response = json_response(conn, 422)
      assert response["error"] =~ "no in-flight after_goal lifecycle"
    end

    test "returns 422 on malformed payload (missing exit_code)", ctx do
      %{conn: conn} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      conn =
        patch(conn, ~p"/api/tasks/#{goal.id}/after_goal", %{
          "output" => "no exit code",
          "duration_ms" => 1
        })

      assert response = json_response(conn, 422)
      assert response["error"] =~ "after_goal payload requires"
    end

    test "returns 422 on negative duration_ms", ctx do
      %{conn: conn} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      conn =
        patch(conn, ~p"/api/tasks/#{goal.id}/after_goal", %{
          "exit_code" => 0,
          "output" => "ok",
          "duration_ms" => -1
        })

      assert json_response(conn, 422)
    end
  end

  describe "mark_reviewed path also schedules after_goal" do
    test "approved last-child review sets after_goal_status :pending and enqueues grace worker",
         ctx do
      %{conn: conn, user: user, doing_column: doing_column, board: board} = ctx
      review_column = Columns.list_columns(board) |> Enum.find(&(&1.name == "Review"))

      {:ok, goal} =
        Tasks.create_task(doing_column, %{
          "title" => "Goal needing review",
          "type" => "goal",
          "created_by_id" => user.id
        })

      {:ok, child} =
        Tasks.create_task(review_column, %{
          "title" => "Only child in review",
          "status" => "in_progress",
          "assigned_to_id" => user.id,
          "created_by_id" => user.id,
          "parent_id" => goal.id
        })

      {:ok, child} =
        Tasks.update_task(child, %{
          "review_status" => "approved",
          "reviewed_by_id" => user.id,
          "reviewed_at" => DateTime.utc_now()
        })

      conn =
        patch(conn, ~p"/api/tasks/#{child.id}/mark_reviewed", %{
          "after_review_result" => %{
            "exit_code" => 0,
            "output" => "deployed",
            "duration_ms" => 100
          }
        })

      reloaded_goal = Tasks.get_task!(goal.id)
      assert reloaded_goal.after_goal_status == :pending
      assert_enqueued(worker: GraceWorker, args: %{"goal_id" => goal.id})

      body = json_response(conn, 200)
      after_goal = Enum.find(body["hooks"] || [], &(&1["name"] == "after_goal"))
      assert after_goal, "the approving mark_reviewed response must carry after_goal"
      assert_goal_env(after_goal["env"], goal)
    end
  end

  # The after_goal hook's env names the goal it runs for: the four GOAL_* keys
  # the plugin's export_after_goal_env reads.
  defp assert_goal_env(env, goal) do
    assert env["GOAL_ID"] == to_string(goal.id)
    assert env["GOAL_IDENTIFIER"] == goal.identifier
    assert env["GOAL_TITLE"] == goal.title
    assert env["GOAL_DESCRIPTION"] == (goal.description || "")
    assert env["HOOK_NAME"] == "after_goal"
  end

  defp create_goal_with_two_children(ctx) do
    %{user: user, doing_column: doing_column} = ctx

    {:ok, goal} =
      Tasks.create_task(doing_column, %{
        "title" => "Goal-#{System.unique_integer([:positive])}",
        "type" => "goal",
        "created_by_id" => user.id
      })

    child_attrs = fn title ->
      %{
        "title" => title,
        "status" => "in_progress",
        "needs_review" => false,
        "claimed_at" => DateTime.utc_now(),
        "claim_expires_at" => DateTime.add(DateTime.utc_now(), 3600, :second),
        "assigned_to_id" => user.id,
        "created_by_id" => user.id,
        "parent_id" => goal.id
      }
    end

    {:ok, child_a} = Tasks.create_task(doing_column, child_attrs.("Child A"))
    {:ok, child_b} = Tasks.create_task(doing_column, child_attrs.("Child B"))
    %{goal: goal, child_a: child_a, child_b: child_b}
  end

  describe "GET /api/tasks/:id/after_goal_status" do
    test "returns armed=true with goal_id/identifier and GOAL_* env for a last child", ctx do
      %{conn: conn, board: board} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)

      # Completing the only child arms the goal's after_goal (status :pending).
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())
      goal = Tasks.get_task!(goal.id)
      assert goal.after_goal_status == :pending

      conn = get(conn, ~p"/api/tasks/#{child.id}/after_goal_status")
      body = json_response(conn, 200)

      assert body["after_goal_armed"] == true
      assert body["goal_id"] == goal.id
      assert body["goal_identifier"] == goal.identifier

      env = body["env"]
      assert env["GOAL_ID"] == to_string(goal.id)
      assert env["GOAL_IDENTIFIER"] == goal.identifier
      assert env["GOAL_TITLE"] == goal.title
      assert env["HOOK_NAME"] == "after_goal"
      assert env["BOARD_ID"] == to_string(board.id)
      assert env["BOARD_NAME"] == board.name
    end

    test "returns armed=true when queried with the goal id directly", ctx do
      %{conn: conn} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      conn = get(conn, ~p"/api/tasks/#{goal.id}/after_goal_status")
      body = json_response(conn, 200)

      assert body["after_goal_armed"] == true
      assert body["goal_id"] == goal.id
    end

    test "returns armed=false for a non-last-child completion", ctx do
      %{conn: conn} = ctx
      # child_b stays open in the DB, so completing child_a does NOT arm the goal.
      %{child_a: child_a} = create_goal_with_two_children(ctx)

      patch(conn, ~p"/api/tasks/#{child_a.id}/complete", valid_completion_params())

      conn = get(conn, ~p"/api/tasks/#{child_a.id}/after_goal_status")
      body = json_response(conn, 200)

      assert body["after_goal_armed"] == false
      assert body["goal_id"] == nil
      assert body["goal_identifier"] == nil
      assert body["env"] == %{}
    end

    test "returns armed=false for a task with no parent goal", ctx do
      %{conn: conn, doing_column: doing_column, user: user} = ctx

      {:ok, task} =
        Tasks.create_task(doing_column, %{
          "title" => "Standalone task",
          "created_by_id" => user.id
        })

      conn = get(conn, ~p"/api/tasks/#{task.id}/after_goal_status")
      body = json_response(conn, 200)

      assert body["after_goal_armed"] == false
      assert body["goal_id"] == nil
      assert body["env"] == %{}
    end

    test "response is compact — exactly the four keys, no reviewer_result", ctx do
      %{conn: conn} = ctx
      %{child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      conn = get(conn, ~p"/api/tasks/#{child.id}/after_goal_status")
      body = json_response(conn, 200)

      assert body |> Map.keys() |> Enum.sort() ==
               ["after_goal_armed", "env", "goal_id", "goal_identifier"]

      refute Map.has_key?(body, "reviewer_result")
      refute Map.has_key?(body, "data")
    end

    test "returns 404 for a task on a different board (no existence oracle, D160)", %{
      conn: conn,
      user: user
    } do
      other_board = ai_optimized_board_fixture(user)

      other_column =
        Columns.list_columns(other_board) |> Enum.find(&(&1.name == "Backlog"))

      {:ok, task} =
        Tasks.create_task(other_column, %{title: "Other board task", position: 0})

      # A cross-board task id is indistinguishable from an unknown id — both 404.
      conn = get(conn, ~p"/api/tasks/#{task.id}/after_goal_status")
      assert json_response(conn, 404)["error"] =~ "Task not found"
    end

    test "returns 404 for an unknown id", %{conn: conn} do
      conn = get(conn, ~p"/api/tasks/999_999_999/after_goal_status")
      assert json_response(conn, 404)["error"] =~ "not found"
    end
  end

  describe "PATCH /api/tasks/:id/after_goal — authorization (D108)" do
    test "rejects after_goal from a token whose user lacks board-write access", ctx do
      %{conn: conn, board: board, user: user} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      # Simulate access lost after the token was minted, without the token being
      # revoked — the in-flight/edge case the W1430 live re-check guards.
      Kanban.Repo.get_by!(Kanban.Boards.BoardUser, board_id: board.id, user_id: user.id)
      |> Ecto.Changeset.change(access: :read_only)
      |> Kanban.Repo.update!()

      conn =
        patch(conn, ~p"/api/tasks/#{goal.id}/after_goal", %{
          "exit_code" => 0,
          "output" => "after_goal ran",
          "duration_ms" => 1
        })

      assert json_response(conn, 403)
      # Goal was not promoted; it stays pending for a re-run by an authorized caller.
      assert Tasks.get_task!(goal.id).after_goal_status == :pending
    end
  end

  describe "after_goal and goal-completion notifications (W2204)" do
    defp event_rows(event_type, goal_id) do
      import Ecto.Query

      Notification
      |> where(event_type: ^event_type, task_id: ^goal_id)
      |> Kanban.Repo.all()
    end

    defp report(conn, goal, exit_code, output \\ "hook output") do
      patch(conn, ~p"/api/tasks/#{goal.id}/after_goal", %{
        "exit_code" => exit_code,
        "output" => output,
        "duration_ms" => 500
      })
    end

    test "a failing report notifies the goal creator with the exit code and a goal link", ctx do
      %{conn: conn, user: user, board: board} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      report(conn, goal, 1)

      assert [%Notification{} = n] = event_rows(:after_goal_failed, goal.id)
      assert n.user_id == user.id
      assert n.metadata["exit_code"] == 1
      assert n.url_path == "/boards/#{board.id}/tasks/#{goal.id}/edit"
    end

    test "repeated failures notify once; a failure after a later success notifies again", ctx do
      %{conn: conn} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      report(conn, goal, 1)
      report(conn, goal, 2)
      assert length(event_rows(:after_goal_failed, goal.id)) == 1

      report(conn, goal, 0)
      report(conn, goal, 1)
      assert length(event_rows(:after_goal_failed, goal.id)) == 2
    end

    test "the hook output never reaches the notification", ctx do
      %{conn: conn} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      report(conn, goal, 1, "leaked /Users/x host-secret")

      assert [n] = event_rows(:after_goal_failed, goal.id)
      refute inspect(n) =~ "host-secret"
      refute inspect(n) =~ "/Users/x"
    end

    test "a success report notifies goal_completed once", ctx do
      %{conn: conn} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      report(conn, goal, 0)
      report(conn, goal, 0)

      assert [%Notification{}] = event_rows(:goal_completed, goal.id)
    end

    test "a failure is not followed by a goal_completed until a success is reported (D519)",
         ctx do
      %{conn: conn} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      report(conn, goal, 1)
      Oban.drain_queue(queue: :after_goal_grace, with_scheduled: true)

      assert [%Notification{}] = event_rows(:after_goal_failed, goal.id)
      assert [] = event_rows(:goal_completed, goal.id)

      report(conn, goal, 0)

      assert [%Notification{}] = event_rows(:goal_completed, goal.id)
    end
  end

  # W3277: each stored report is also a hook outcome on the goal.
  describe "after_goal reports recorded as hook outcomes" do
    defp goal_outcomes(goal_id) do
      require Ecto.Query

      Kanban.AgentActivity.ActivityEvent
      |> Ecto.Query.where([e], e.task_id == ^goal_id and e.step == "after_goal")
      |> Ecto.Query.order_by(:id)
      |> Kanban.Repo.all()
    end

    test "PATCH /api/tasks/:id/after_goal records each attempt as an outcome on the goal", ctx do
      %{conn: conn} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      for {exit_code, output} <- [{1, "push rejected"}, {0, "pushed"}] do
        conn
        |> patch(~p"/api/tasks/#{goal.id}/after_goal", %{
          "exit_code" => exit_code,
          "output" => output,
          "duration_ms" => 900
        })
        |> json_response(200)
      end

      assert [failed, finished] = goal_outcomes(goal.id)

      assert %{state: "failed", attempt: 1, source: "result_payload", duration_ms: 900} = failed
      assert %{state: "finished", attempt: 2, source: "result_payload"} = finished
      refute inspect([failed, finished]) =~ "push"
    end

    test "a refused after_goal report records nothing", ctx do
      %{conn: conn} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      # Recordable on its own (an integer exit code), refused for no output.
      conn =
        patch(conn, ~p"/api/tasks/#{goal.id}/after_goal", %{"exit_code" => 1, "duration_ms" => 5})

      assert conn.status == 422
      assert goal_outcomes(goal.id) == []
    end

    test "a grace-window promotion records no outcome", ctx do
      %{conn: conn} = ctx
      %{goal: goal, child: child} = create_goal_with_single_child(ctx)
      patch(conn, ~p"/api/tasks/#{child.id}/complete", valid_completion_params())

      assert %{success: 1} = Oban.drain_queue(queue: :after_goal_grace, with_scheduled: true)
      assert goal_outcomes(goal.id) == []
    end
  end
end
