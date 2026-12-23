defmodule KanbanWeb.API.TaskCompletionClaimTest do
  @moduledoc """
  `PATCH /api/tasks/:id/complete` with the `claim_id` the claim returned
  (D506), by two agents of one member, each with its own token. The rule itself
  is covered in `Kanban.Tasks.AgentWorkflow.NamedClaimTest`.
  """
  use KanbanWeb.ConnCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.ApiTokens
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Task

  @moduletag capture_log: true

  setup do
    owner = user_fixture()
    member = user_fixture(%{name: "Member Holder"})
    board = ai_optimized_board_fixture(owner)
    {:ok, _} = Boards.add_user_to_board(board, member, :modify, owner)
    ready = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
    task = task_fixture(ready, %{})

    %{
      owner: owner,
      owner_agent: token_conn(owner, board, "Owner's agent"),
      agent_a: token_conn(member, board, "Agent A"),
      agent_b: token_conn(member, board, "Agent B"),
      task: task
    }
  end

  defp token_conn(user, board, name) do
    {:ok, {_token, plain}} = ApiTokens.create_api_token(user, board, %{"name" => name})

    build_conn()
    |> put_req_header("accept", "application/json")
    |> put_req_header("authorization", "Bearer " <> plain)
  end

  defp hook_result, do: %{"exit_code" => 0, "output" => "ok", "duration_ms" => 1}

  defp claim(conn, task) do
    conn
    |> post(~p"/api/tasks/claim", %{
      "identifier" => task.identifier,
      "before_doing_result" => hook_result()
    })
    |> json_response(200)
    |> Map.fetch!("claim_id")
  end

  defp owner_release(ctx) do
    {:ok, _} = ctx.owner |> Scope.for_user() |> Tasks.release_task_as_owner(ctx.task)
  end

  # Sent as JSON, so an integer stays one.
  defp complete(conn, task, extra) do
    params =
      Map.merge(
        %{
          "completion_summary" => "Done",
          "actual_complexity" => "small",
          "actual_files_changed" => "1",
          "time_spent_minutes" => 5,
          "after_doing_result" => hook_result(),
          "before_review_result" => hook_result()
        },
        extra
      )

    conn
    |> put_req_header("content-type", "application/json")
    |> patch(~p"/api/tasks/#{task.id}/complete", Jason.encode!(params))
  end

  defp stored(task), do: Repo.get!(Task, task.id)

  test "an ended claim is 409 not_claim_holder and the current one completes the task", ctx do
    ended = claim(ctx.agent_a, ctx.task)
    owner_release(ctx)
    current = claim(ctx.agent_b, ctx.task)
    before = stored(ctx.task)

    body =
      ctx.agent_a
      |> complete(ctx.task, %{"claim_id" => ended, "completion_summary" => "Agent A"})
      |> json_response(409)

    assert %{"error" => "not_claim_holder", "message" => message} = body
    assert is_binary(message)
    assert stored(ctx.task) == before

    data =
      ctx.agent_b
      |> complete(ctx.task, %{"claim_id" => current, "completion_summary" => "Agent B"})
      |> json_response(200)
      |> Map.fetch!("data")

    assert data["status"] == "completed"
    assert data["completion_summary"] == "Agent B"
  end

  test "the refusal is the same whoever holds the task now, and names no one", ctx do
    ended = claim(ctx.agent_a, ctx.task)
    refusal = fn -> complete(ctx.agent_a, ctx.task, %{"claim_id" => ended}) end

    owner_release(ctx)
    nobody = refusal.()

    claim(ctx.agent_b, ctx.task)
    same_member = refusal.()

    owner_release(ctx)
    claim(ctx.owner_agent, ctx.task)
    other_member = refusal.()

    for conn <- [nobody, same_member, other_member] do
      assert conn.status == 409
      assert conn.resp_body == nobody.resp_body
    end

    body = Jason.decode!(nobody.resp_body)
    assert body |> Map.keys() |> Enum.sort() == ["error", "message"]
  end

  test "without a claim_id the assignee's completion is accepted as before", ctx do
    claim(ctx.agent_a, ctx.task)
    owner_release(ctx)
    claim(ctx.agent_b, ctx.task)

    assert ctx.agent_a |> complete(ctx.task, %{}) |> json_response(200)
  end

  test "a claim_id that is not an integer is a 422 field error", ctx do
    claim_id = claim(ctx.agent_a, ctx.task)

    assert %{"errors" => %{"claim_id" => ["must be an integer"]}} =
             ctx.agent_a
             |> complete(ctx.task, %{"claim_id" => Integer.to_string(claim_id)})
             |> json_response(422)

    assert stored(ctx.task).status == :in_progress
  end
end
