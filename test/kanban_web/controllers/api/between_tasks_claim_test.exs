defmodule KanbanWeb.API.BetweenTasksClaimTest do
  @moduledoc """
  W3257: a claim by a session's token ends its Between tasks state on the
  next roster read, so the agent is counted once, for the claim.
  """
  use KanbanWeb.ConnCase

  import Kanban.AccountsFixtures
  import Kanban.AgentSessionsFixtures
  import Kanban.BoardsFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Agents
  alias Kanban.ApiTokens
  alias Kanban.Columns
  alias Kanban.Tasks

  @moduletag capture_log: true

  setup %{conn: conn} do
    user = user_fixture()
    board = ai_optimized_board_fixture(user)
    ready = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))

    {:ok, task} =
      Tasks.create_task(ready, %{"title" => "W3257 ready task", "created_by_id" => user.id})

    {:ok, {token, plain}} = ApiTokens.create_api_token(user, board, %{"name" => "W3257"})

    conn =
      conn
      |> put_req_header("accept", "application/json")
      |> put_req_header("authorization", "Bearer #{plain}")

    %{conn: conn, scope: Scope.for_user(user), task: task, token: token}
  end

  test "A claim by the session's token ends Between tasks at once", ctx do
    live_session_fixture(ctx.token, %{agent_name: "Claude"})

    assert [%{name: "Claude", status: :idle, between_tasks: [_]}] =
             Agents.list_agents_for_app(ctx.scope).agents

    assert Agents.working_count_for_app(ctx.scope) == 1

    ctx.conn
    |> post(~p"/api/tasks/claim", %{
      "identifier" => ctx.task.identifier,
      "agent_name" => "Claude",
      "before_doing_result" => %{"exit_code" => 0, "output" => "ok", "duration_ms" => 1}
    })
    |> json_response(200)

    assert Kanban.Agents.BetweenTasks.fetch(scope: ctx.scope) == []

    assert Enum.all?(Agents.list_agents_for_app(ctx.scope).agents, &(&1.between_tasks == []))
    assert Agents.working_count_for_app(ctx.scope) == 1
  end
end
