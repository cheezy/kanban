defmodule KanbanWeb.API.TaskResultOutcomesTest do
  @moduledoc """
  The `*_result` payloads of claim, complete and mark_reviewed recorded as
  hook outcomes with source `result_payload` (W3277). The after_goal report
  is covered in `KanbanWeb.API.AfterGoalControllerTest`.
  """

  # Not async: the telemetry handler is global.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.AgentWorkflowHelpers, only: [set_review_status: 3]
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import Phoenix.LiveViewTest

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.ApiTokens
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks

  @moduletag capture_log: true

  @hook_event [:kanban, :api, :hook_outcome_recorded]

  setup %{conn: conn} do
    user = user_fixture()
    board = ai_optimized_board_fixture(user)

    {:ok, {_token, plain_token}} =
      ApiTokens.create_api_token(user, board, %{
        "name" => "Test Token",
        "agent_capabilities" => ["code_generation", "testing"]
      })

    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})

    conn =
      conn
      |> put_req_header("accept", "application/json")
      |> put_req_header("authorization", "Bearer #{plain_token}")

    %{conn: conn, user: user, board: board, cols: cols}
  end

  defp result(exit_code, output \\ "hook output"),
    do: %{"exit_code" => exit_code, "output" => output, "duration_ms" => 1500}

  defp rows(task_id),
    do: ActivityEvent |> where([e], e.task_id == ^task_id) |> order_by(:id) |> Repo.all()

  defp payload_rows(task_id),
    do: task_id |> rows() |> Enum.filter(&(&1.source == "result_payload"))

  defp claim(ctx, attrs \\ %{}) do
    task = task_fixture(ctx.cols["Ready"], attrs)

    body =
      ctx.conn
      |> post(~p"/api/tasks/claim", %{
        "identifier" => task.identifier,
        "agent_name" => "Test Agent",
        "before_doing_result" => result(0)
      })
      |> json_response(200)

    {task, body["claim_id"]}
  end

  defp complete_params(extra \\ %{}) do
    Map.merge(
      %{
        "completion_summary" => "Done",
        "actual_complexity" => "small",
        "actual_files_changed" => "1",
        "time_spent_minutes" => 5,
        "after_doing_result" => result(0, "tests passed"),
        "before_review_result" => result(0, "pr opened")
      },
      extra
    )
  end

  defp live_after_doing(conn, task, claim_id, attempt) do
    conn
    |> post(~p"/api/tasks/#{task.id}/activity", %{
      "claim_id" => claim_id,
      "events" => [
        %{"step" => "after_doing", "state" => "started", "attempt" => attempt},
        %{"step" => "after_doing", "state" => "finished", "attempt" => attempt}
      ]
    })
    |> json_response(202)
  end

  describe "POST /api/tasks/claim" do
    test "POST /api/tasks/claim records a result_payload before_doing outcome", ctx do
      attach_telemetry([@hook_event])
      {task, _claim_id} = claim(ctx)

      assert [row] = rows(task.id)

      assert %{
               step: "before_doing",
               state: "finished",
               source: "result_payload",
               duration_ms: 1500
             } = row

      refute inspect(row) =~ "hook output"

      assert_receive {:telemetry_event, @hook_event, _,
                      %{hook: :before_doing, status: :passed, source: :result_payload}}
    end

    test "A refused claim with a failed before_doing_result records nothing", ctx do
      task = task_fixture(ctx.cols["Ready"])

      conn =
        post(ctx.conn, ~p"/api/tasks/claim", %{
          "identifier" => task.identifier,
          "before_doing_result" => result(1)
        })

      assert conn.status == 422
      assert rows(task.id) == []
    end
  end

  describe "PATCH /api/tasks/:id/complete" do
    test "PATCH /api/tasks/:id/complete records after_doing and before_review outcomes when none were sent live",
         ctx do
      {task, _claim_id} = claim(ctx, %{needs_review: true})

      ctx.conn
      |> patch(~p"/api/tasks/#{task.id}/complete", complete_params())
      |> json_response(200)

      assert ["before_doing", "after_doing", "before_review"] =
               task.id |> payload_rows() |> Enum.map(& &1.step)

      for row <- payload_rows(task.id) do
        refute inspect(row) =~ "tests passed"
        refute inspect(row) =~ "pr opened"
      end
    end

    test "PATCH /api/tasks/:id/complete after live after_doing outcomes records no duplicate",
         ctx do
      {task, claim_id} = claim(ctx, %{needs_review: true})
      live_after_doing(ctx.conn, task, claim_id, 1)
      live_after_doing(ctx.conn, task, claim_id, 2)

      ctx.conn
      |> patch(~p"/api/tasks/#{task.id}/complete", complete_params())
      |> json_response(200)

      after_doing = task.id |> rows() |> Enum.filter(&(&1.step == "after_doing"))
      assert Enum.all?(after_doing, &(&1.source == "live"))

      assert [1, 2] =
               after_doing |> Enum.filter(&(&1.state == "finished")) |> Enum.map(& &1.attempt)

      assert ["before_doing", "before_review"] =
               task.id |> payload_rows() |> Enum.map(& &1.step)
    end

    test "A complete racing a live after_doing outcome leaves one outcome per hook and attempt",
         ctx do
      # The payload outcome first, then the live one: the live outcome
      # replaces it. The other order is the test above.
      {task, claim_id} = claim(ctx, %{needs_review: true})

      ctx.conn
      |> patch(~p"/api/tasks/#{task.id}/complete", complete_params())
      |> json_response(200)

      assert task.id |> payload_rows() |> Enum.any?(&(&1.step == "after_doing"))

      live_after_doing(ctx.conn, task, claim_id, 1)

      outcomes =
        task.id
        |> rows()
        |> Enum.filter(&(&1.step == "after_doing" and &1.state in ["finished", "failed"]))

      assert [%{source: "live", attempt: 1}] = outcomes
    end

    test "a complete with needs_review false records the after_review outcome", ctx do
      {task, _claim_id} = claim(ctx, %{needs_review: false})

      params = complete_params(%{"after_review_result" => result(0)})

      ctx.conn
      |> patch(~p"/api/tasks/#{task.id}/complete", params)
      |> json_response(200)

      assert ["before_doing", "after_doing", "before_review", "after_review"] =
               task.id |> payload_rows() |> Enum.map(& &1.step)
    end

    test "a complete of a task that needs review records no after_review outcome", ctx do
      {task, _claim_id} = claim(ctx, %{needs_review: true})

      params = complete_params(%{"after_review_result" => result(0)})

      ctx.conn
      |> patch(~p"/api/tasks/#{task.id}/complete", params)
      |> json_response(200)

      refute task.id |> payload_rows() |> Enum.any?(&(&1.step == "after_review"))
    end

    test "a complete refused for a failed after_doing_result records nothing", ctx do
      {task, _claim_id} = claim(ctx, %{needs_review: true})

      conn =
        patch(
          ctx.conn,
          ~p"/api/tasks/#{task.id}/complete",
          complete_params(%{"after_doing_result" => result(1)})
        )

      assert conn.status == 422
      assert ["before_doing"] = task.id |> payload_rows() |> Enum.map(& &1.step)
    end
  end

  describe "a task that a second agent takes over after a review round" do
    test "API: claim by a second agent after a review round gives one agent's name in Latest activity",
         ctx do
      {task, _claim_id} = claim(ctx, %{needs_review: true})

      ctx.conn
      |> patch(
        ~p"/api/tasks/#{task.id}/complete",
        complete_params(%{"agent_name" => "Test Agent"})
      )
      |> json_response(200)

      # A minute before the next claim, as a review takes longer than one second.
      requested_at = :second |> DateTime.utc_now() |> DateTime.add(-60)

      Kanban.Tasks.Task
      |> Repo.get!(task.id)
      |> Ecto.Changeset.change(review_requested_at: requested_at)
      |> Repo.update!()
      |> set_review_status(:changes_requested, ctx.user)

      ctx.conn
      |> patch(~p"/api/tasks/#{task.id}/mark_reviewed", %{"after_review_result" => result(0)})
      |> json_response(200)

      ctx.conn |> post(~p"/api/tasks/#{task.id}/unclaim", %{}) |> json_response(200)

      ctx.conn
      |> post(~p"/api/tasks/claim", %{
        "identifier" => task.identifier,
        "agent_name" => "Second Agent",
        "before_doing_result" => result(0)
      })
      |> json_response(200)

      assert %{step: "before_doing", agent_name: "Second Agent"} =
               task.id |> rows() |> List.last()

      {:ok, view, _html} = build_conn() |> log_in_user(ctx.user) |> live(~p"/agents")

      entries =
        view
        |> element("[data-wall-latest-activity]")
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-latest-entry]")
        |> Enum.group_by(&entry_text(&1, "agent"), &entry_text(&1, "text"))

      # Sorted: entries of one second can come in either order.
      assert Enum.sort(entries["Second Agent"]) ==
               ["Claimed #{task.identifier}", "before_doing passed on #{task.identifier}"]

      assert "before_doing passed on #{task.identifier}" in entries["Test Agent"]
      assert entries |> Map.keys() |> Enum.sort() == ["Second Agent", "Test Agent"]
    end

    defp entry_text(entry, part),
      do: entry |> LazyHTML.query("[data-entry-#{part}]") |> LazyHTML.text() |> String.trim()
  end

  describe "PATCH /api/tasks/:id/mark_reviewed" do
    defp reviewed_task(ctx, review_status) do
      {:ok, task} =
        Tasks.create_task(ctx.cols["Review"], %{
          "title" => "Reviewed task",
          "status" => "in_progress",
          "assigned_to_id" => ctx.user.id,
          "created_by_id" => ctx.user.id
        })

      {:ok, task} =
        Tasks.update_task(task, %{
          "review_status" => review_status,
          "reviewed_by_id" => ctx.user.id,
          "reviewed_at" => DateTime.utc_now()
        })

      task
    end

    test "PATCH /api/tasks/:id/mark_reviewed records an after_review outcome", ctx do
      task = reviewed_task(ctx, "approved")

      ctx.conn
      |> patch(~p"/api/tasks/#{task.id}/mark_reviewed", %{
        "after_review_result" => result(0, "deployed")
      })
      |> json_response(200)

      assert [row] = rows(task.id)

      assert %{
               step: "after_review",
               state: "finished",
               source: "result_payload",
               duration_ms: 1500
             } =
               row

      refute inspect(row) =~ "deployed"
    end

    test "a mark_reviewed that sends the task back to Doing records nothing", ctx do
      task = reviewed_task(ctx, "changes_requested")

      ctx.conn
      |> patch(~p"/api/tasks/#{task.id}/mark_reviewed", %{
        "after_review_result" => result(0, "after_review not run")
      })
      |> json_response(200)

      assert rows(task.id) == []
    end

    test "a mark_reviewed refused for a failed after_review_result records nothing", ctx do
      task = reviewed_task(ctx, "approved")

      conn =
        patch(ctx.conn, ~p"/api/tasks/#{task.id}/mark_reviewed", %{
          "after_review_result" => result(1)
        })

      assert conn.status == 422
      assert rows(task.id) == []
    end
  end
end
