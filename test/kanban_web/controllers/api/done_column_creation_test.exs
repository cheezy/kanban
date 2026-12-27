defmodule KanbanWeb.API.DoneColumnCreationTest do
  @moduledoc """
  The API never creates work in a Done column (D523): an agent must not record
  work as done without claiming it or running its hooks. Every refusal is a 422
  that creates nothing.
  """
  use KanbanWeb.ConnCase

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures

  alias Kanban.ApiTokens
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks.Task

  @into_done "cannot be the Done column; send the column_id of an earlier column, then claim and complete the work"
  @batch_into_done "is the Done column, because the board has no Backlog or Ready column and Done is its first column; add a Backlog column to the board, or create each goal with POST /api/tasks and the column_id of another column"
  @docs "https://raw.githubusercontent.com/cheezy/kanban/refs/heads/main/docs/api/post_tasks.md#unprocessable-entity-422"

  defp authorize(conn, user, board) do
    {:ok, {_token, plain}} = ApiTokens.create_api_token(user, board, %{"name" => "Test"})

    conn
    |> put_req_header("accept", "application/json")
    |> put_req_header("authorization", "Bearer #{plain}")
  end

  defp task_count, do: Repo.aggregate(Task, :count)

  describe "POST /api/tasks naming the Done column" do
    setup %{conn: conn} do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      done = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Done"))
      %{conn: authorize(conn, user, board), done: done}
    end

    test "refuses a work task, a defect and a goal", %{conn: conn, done: done} do
      for type <- ["work", "defect", "goal"] do
        params = %{"title" => "Sent", "type" => type, "column_id" => done.id}
        body = conn |> post(~p"/api/tasks", task: params) |> json_response(422)

        assert body["errors"] == %{"column_id" => [@into_done]}, type
        assert body["documentation"] == @docs
      end

      assert task_count() == 0
    end

    test "refuses a goal with nested tasks and creates none of them", %{conn: conn, done: done} do
      params = %{
        "title" => "Goal",
        "type" => "goal",
        "column_id" => done.id,
        "tasks" => [%{"title" => "Child", "type" => "work"}]
      }

      body = conn |> post(~p"/api/tasks", task: params) |> json_response(422)

      assert body["errors"] == %{"column_id" => [@into_done]}
      assert task_count() == 0
    end
  end

  describe "a board whose default column is Done" do
    setup %{conn: conn} do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      board |> Ecto.assoc(:columns) |> Repo.delete_all()
      column_fixture(board, %{name: "Done", position: 0})
      doing = column_fixture(board, %{name: "Doing", position: 1})
      %{conn: authorize(conn, user, board), doing: doing}
    end

    test "POST /api/tasks/batch refuses the batch and creates no goal", %{conn: conn} do
      goals =
        for n <- 1..2 do
          %{"title" => "Goal #{n}", "tasks" => [%{"title" => "Child", "type" => "work"}]}
        end

      body = conn |> post(~p"/api/tasks/batch", goals: goals) |> json_response(422)

      assert body == %{
               "error" => "Failed to create goal at index 0",
               "index" => 0,
               "details" => %{"column_id" => [@batch_into_done]}
             }

      assert task_count() == 0
    end

    test "POST /api/tasks without a column_id is refused, and another column works",
         %{conn: conn, doing: doing} do
      refused = post(conn, ~p"/api/tasks", task: %{"title" => "Sent"})
      assert json_response(refused, 422)["errors"] == %{"column_id" => [@into_done]}
      assert task_count() == 0

      params = %{"title" => "Sent", "column_id" => doing.id}
      created = conn |> post(~p"/api/tasks", task: params) |> json_response(201)
      assert created["data"]["column_id"] == doing.id
    end
  end
end
