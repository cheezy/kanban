defmodule KanbanWeb.API.ImportedTaskSurfacesTest do
  # The task view shows an imported task's link and unmapped data, and a
  # rewritten task's Written from issues
  # (KanbanWeb.TaskLive.ImportedFromComponent). The task API, which the mobile
  # apps read, and MCP deliberately return none of them in Phase 1
  # (docs/plans/IMPORT-FROM-JIRA-DESIGN.md, section 12).
  use KanbanWeb.ConnCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.ApiTokens
  alias Kanban.Columns

  @moduletag capture_log: true

  @unmapped %{"story_points" => 8, "environment" => "staging-cluster-unmapped-marker"}

  setup %{conn: conn} do
    user = user_fixture()
    board = ai_optimized_board_fixture(user)
    {:ok, {_token, plain_token}} = ApiTokens.create_api_token(user, board, %{"name" => "Token"})
    column = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
    task = task_fixture(column)
    task_link_fixture(board, task, unmapped: @unmapped)

    # A task a signed-off rewrite wrote: its Written from issues stay on the
    # task view too.
    run = run_fixture(org_workspace_fixture(organization_fixture()), status: :imported)
    rewrite = rewrite_fixture(run, board, status: :signed_off)

    source_link_fixture(rewrite, task,
      external_id: "10091",
      external_key: "PAY-91",
      external_url: "https://acme.atlassian.net/browse/PAY-91"
    )

    conn =
      conn
      |> put_req_header("accept", "application/json, text/event-stream")
      |> put_req_header("authorization", "Bearer #{plain_token}")

    %{conn: conn, task: task}
  end

  defp refute_import_data(body) do
    refute body =~ "PAY-88"
    refute body =~ "staging-cluster-unmapped-marker"
    refute body =~ "acme.atlassian.net"
    refute body =~ "PAY-91"
    refute body =~ "covered_lines"
  end

  test "the task API returns no import link or unmapped data", %{conn: conn, task: task} do
    conn = get(conn, ~p"/api/tasks/#{task.id}")

    assert json_response(conn, 200)["data"]["id"] == task.id
    refute_import_data(response(conn, 200))
  end

  test "MCP returns no import link or unmapped data", %{conn: conn, task: task} do
    request = %{
      "jsonrpc" => "2.0",
      "id" => 1,
      "method" => "tools/call",
      "params" => %{"name" => "stride_get_task", "arguments" => %{"id" => task.identifier}}
    }

    conn =
      conn
      |> put_req_header("content-type", "application/json")
      |> post(~p"/api/mcp", Jason.encode!(request))

    body = json_response(conn, 200)
    [%{"text" => text}] = body["result"]["content"]

    refute body["result"]["isError"]
    assert text =~ task.identifier
    refute_import_data(text)
  end
end
