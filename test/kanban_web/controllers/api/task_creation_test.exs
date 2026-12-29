defmodule KanbanWeb.API.TaskCreationTest do
  @moduledoc """
  The default column a task lands in when `POST /api/tasks` (or a batch goal)
  sends no `column_id` (D400). docs/api/post_tasks.md, post_tasks_batch.md and
  AI-WORKFLOW.md describe this chain: Backlog, then Ready, then the board's
  first column. Also the refusal of a goal whose tasks wait for each other (D586).
  """
  use KanbanWeb.ConnCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures

  alias Kanban.ApiTokens
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias KanbanWeb.API.TaskCreation

  setup do
    user = user_fixture()
    board = board_fixture(user)
    assert Columns.list_columns(board) == []
    %{board: board, user: user}
  end

  describe "a goal whose tasks wait for each other (D586)" do
    setup %{user: user} do
      board = ai_optimized_board_fixture(user)
      {:ok, {_token, plain}} = ApiTokens.create_api_token(user, board, %{"name" => "Test"})

      conn =
        build_conn()
        |> put_req_header("accept", "application/json")
        |> put_req_header("authorization", "Bearer #{plain}")

      cyclic = %{
        "title" => "Cyclic",
        "tasks" => [
          %{"title" => "One", "dependencies" => [1]},
          %{"title" => "Two", "dependencies" => [0]}
        ]
      }

      %{conn: conn, cyclic: cyclic}
    end

    test "API: a batch with a cycle answers 422 on dependencies and creates none of its goals",
         %{conn: conn, cyclic: cyclic} do
      goals = [cyclic, %{"title" => "Fine", "tasks" => []}]
      body = conn |> post("/api/tasks/batch", goals: goals) |> json_response(422)

      assert body["index"] == 0
      assert body["details"] == %{"dependencies" => ["creates a circular dependency"]}
      assert Repo.aggregate(Task, :count) == 0
    end

    test "API: a single goal with a cycle among its tasks is refused the same way",
         %{conn: conn, cyclic: cyclic} do
      goal = Map.put(cyclic, "type", "goal")
      body = conn |> post("/api/tasks", task: goal) |> json_response(422)

      assert body["errors"] == %{"dependencies" => ["creates a circular dependency"]}
      assert Repo.aggregate(Task, :count) == 0
    end
  end

  describe "get_default_column_id/1" do
    test "picks the column named Backlog even when it is not first", %{board: board} do
      column_fixture(board, %{name: "Ready"})
      backlog = column_fixture(board, %{name: "Backlog"})

      assert TaskCreation.get_default_column_id(board) == backlog.id
    end

    test "falls back to the column named Ready when the board has no Backlog", %{board: board} do
      column_fixture(board, %{name: "Doing"})
      ready = column_fixture(board, %{name: "Ready"})

      assert TaskCreation.get_default_column_id(board) == ready.id
    end

    test "finds Backlog and Ready named with other case and padding", %{board: board} do
      column_fixture(board, %{name: "Ideas"})
      ready = column_fixture(board, %{name: " ready\t"})
      assert TaskCreation.get_default_column_id(board) == ready.id

      backlog = column_fixture(board, %{name: "\u3000BACKLOG "})
      assert TaskCreation.get_default_column_id(board) == backlog.id
    end

    test "falls back to the board's first column when it has neither", %{board: board} do
      first = column_fixture(board, %{name: "Ideas"})
      column_fixture(board, %{name: "Doing"})

      assert TaskCreation.get_default_column_id(board) == first.id
    end

    test "an AI-optimized board defaults to its Backlog column" do
      board = ai_optimized_board_fixture(user_fixture())
      backlog = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Backlog"))

      assert TaskCreation.get_default_column_id(board) == backlog.id
    end

    test "get_default_column_id returns nil for a board with no columns", %{board: board} do
      assert TaskCreation.get_default_column_id(board) == nil
    end

    test "get_default_column_id still prefers Backlog, then Ready, then the first column", %{
      board: board
    } do
      first = column_fixture(board, %{name: "Ideas"})
      assert TaskCreation.get_default_column_id(board) == first.id

      ready = column_fixture(board, %{name: "Ready"})
      assert TaskCreation.get_default_column_id(board) == ready.id

      backlog = column_fixture(board, %{name: "Backlog"})
      assert TaskCreation.get_default_column_id(board) == backlog.id
    end
  end
end
