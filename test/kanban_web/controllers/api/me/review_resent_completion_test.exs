defmodule KanbanWeb.API.Me.ReviewResentCompletionTest do
  @moduledoc """
  What two reviewers see over the API when the agent sends its completion again
  or moves a decided task on (found in W2864's exploratory sessions).
  """
  use KanbanWeb.ConnCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.AgentWorkflowHelpers
  import Kanban.DevicesFixtures
  import Ecto.Query, only: [where: 2]

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.ApiTokens
  alias Kanban.Boards
  alias Kanban.Repo
  alias Kanban.Reviews.Approval
  alias Kanban.Reviews.ApprovalChallenge
  alias Kanban.Tasks.Task
  alias Kanban.TelemetryHelpers

  @hook_result %{"exit_code" => 0, "output" => "ok", "duration_ms" => 100}
  @completion %{
    "completion_summary" => "Implemented feature",
    "actual_complexity" => "small",
    "actual_files_changed" => "lib/a.ex",
    "time_spent_minutes" => 10,
    "after_doing_result" => @hook_result,
    "before_review_result" => @hook_result
  }

  # The completions here carry no explorer or reviewer result and no diff, and
  # the server says so in its log.
  @moduletag :capture_log

  setup :setup_board

  setup ctx do
    {:ok, {_token, agent_token}} =
      ApiTokens.create_api_token(ctx.user, ctx.board, %{"name" => "Agent Token"})

    task = create_open_task(ctx.ready, ctx.user, %{"needs_review" => true})
    claim_for(task, ctx.user, ctx.board)
    assert agent_token |> agent_sends(task.id, "complete", @completion) |> json_response(200)

    %{
      agent_token: agent_token,
      task: Repo.get!(Task, task.id),
      reviewer_a: reviewer!(ctx, "Reviewer A"),
      reviewer_b: reviewer!(ctx, "Reviewer B")
    }
  end

  defp reviewer!(ctx, name) do
    user = user_fixture(%{name: name})
    {:ok, _} = Boards.add_user_to_board(ctx.board, user, :modify, ctx.user)
    key = approval_keypair_fixture()

    {_device, tokens} =
      device_with_tokens_fixture(Scope.for_user(user), %{
        device_class: :phone,
        approval_public_key: key.public_key
      })

    %{user: user, token: tokens.access_token, key: key}
  end

  defp authorized(token) do
    build_conn()
    |> put_req_header("authorization", "Bearer " <> token)
    |> put_req_header("content-type", "application/json")
  end

  defp agent_sends(token, task_id, action, body),
    do: token |> authorized() |> patch("/api/tasks/#{task_id}/#{action}", Jason.encode!(body))

  defp review(reviewer, task_id, action, body),
    do:
      reviewer.token
      |> authorized()
      |> post("/api/me/reviews/#{task_id}/#{action}", Jason.encode!(body))

  defp request_changes(reviewer, task) do
    review(reviewer, task.id, "request_changes", %{
      "review_requested_at" => DateTime.to_iso8601(task.review_requested_at),
      "notes" => "Handle the empty list."
    })
  end

  # What the app does: take a challenge for the review it shows and sign it.
  defp signed_approval(reviewer, task) do
    fingerprint = %{"review_fingerprint" => ApprovalChallenge.review_fingerprint(task)}

    %{"data" => %{"nonce" => nonce}} =
      reviewer |> review(task.id, "approval_challenge", fingerprint) |> json_response(201)

    message = Approval.signing_string(nonce, task.id, task.review_requested_at)

    %{
      "review_requested_at" => DateTime.to_iso8601(task.review_requested_at),
      "nonce" => nonce,
      "signature" => sign_approval(reviewer.key.private_key, message)
    }
  end

  defp activity_count(task),
    do: ActivityEvent |> where(task_id: ^task.id) |> Repo.aggregate(:count)

  test "a request for changes survives the resend, and the second reviewer hears of it", ctx do
    assert ctx.reviewer_a |> request_changes(ctx.task) |> json_response(200)

    resent =
      ctx.agent_token
      |> agent_sends(ctx.task.id, "complete", @completion)
      |> json_response(200)

    assert resent["data"]["review_status"] == "changes_requested"

    refused = ctx.reviewer_b |> request_changes(ctx.task) |> json_response(409)
    assert refused["error"] == "already_decided"
    assert refused["review"]["reviewed_by"] == "Reviewer A"
  end

  test "an approval in hand is still accepted after the resend", ctx do
    approval = signed_approval(ctx.reviewer_a, ctx.task)

    assert ctx.agent_token
           |> agent_sends(ctx.task.id, "complete", @completion)
           |> json_response(200)

    assert ctx.reviewer_a |> review(ctx.task.id, "approve", approval) |> json_response(200)
    assert Repo.get!(Task, ctx.task.id).reviewed_by_id == ctx.reviewer_a.user.id
  end

  test "the resend answers like the first and is recorded once", ctx do
    TelemetryHelpers.attach_telemetry([:kanban, :api, :task_completed])
    Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{ctx.board.id}")
    recorded = activity_count(ctx.task)
    assert recorded > 0

    resent =
      ctx.agent_token
      |> agent_sends(ctx.task.id, "complete", @completion)
      |> json_response(200)

    assert resent["data"]["id"] == ctx.task.id
    assert is_list(resent["hooks"])
    assert activity_count(ctx.task) == recorded
    refute_received {:telemetry_event, [:kanban, :api, :task_completed], _counts, _metadata}
    refute_received {:agent_activity, _event}
  end

  test "a completion that reports something else is recorded again", ctx do
    TelemetryHelpers.attach_telemetry([:kanban, :api, :task_completed])
    recorded = activity_count(ctx.task)
    other = Map.put(@completion, "completion_summary", "Handled the empty list")

    assert ctx.agent_token |> agent_sends(ctx.task.id, "complete", other) |> json_response(200)

    assert activity_count(ctx.task) > recorded
    assert_received {:telemetry_event, [:kanban, :api, :task_completed], _counts, _metadata}
  end

  test "the agent's mark_reviewed keeps the reviewer the second one is told of", ctx do
    assert ctx.reviewer_a |> request_changes(ctx.task) |> json_response(200)

    assert ctx.agent_token
           |> agent_sends(ctx.task.id, "mark_reviewed", %{"after_review_result" => @hook_result})
           |> json_response(200)

    refused = ctx.reviewer_b |> request_changes(ctx.task) |> json_response(409)
    assert refused["review"]["reviewed_by"] == "Reviewer A"
  end
end
