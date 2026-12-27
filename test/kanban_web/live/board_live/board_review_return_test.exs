defmodule KanbanWeb.BoardLive.BoardReviewReturnTest do
  @moduledoc """
  A task its agent takes back to Doing after a review, on the open board (D539).
  """
  # Not async: the LiveView reads the test's database connection.
  use KanbanWeb.ConnCase, async: false

  import Kanban.AgentWorkflowHelpers
  import Phoenix.LiveViewTest

  alias Kanban.Repo
  alias Kanban.Tasks.AgentWorkflow

  setup :register_and_log_in_user

  setup %{user: user} do
    board = Kanban.BoardsFixtures.ai_optimized_board_fixture(user)
    cols = board |> Kanban.Columns.list_columns() |> Map.new(&{&1.name, &1})
    task = cols["Ready"] |> create_open_task(user, %{"needs_review" => true})

    {:ok, in_review, _hooks} =
      task
      |> claim_for(user, board)
      |> AgentWorkflow.complete_task(user, valid_complete_params(), "Claude")

    %{board: board, cols: cols, task: Repo.preload(in_review, :column)}
  end

  for verdict <- [:changes_requested, :rejected] do
    test "#{verdict}: the open board moves the card to Doing and keeps the open form",
         %{conn: conn, user: user, board: board, cols: cols, task: task} do
      sent_back = set_review_status(task, unquote(verdict), user)
      card = &"#tasks-#{cols[&1].id} #task-#{task.id}"
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")
      {:ok, form, _html} = live(conn, ~p"/boards/#{board}/tasks/#{task}/edit")
      assert has_element?(view, card.("Review"))
      form |> form("#task-form", task: %{title: "Half-typed"}) |> render_change()

      {:ok, _task} = AgentWorkflow.mark_reviewed(sent_back, user)

      assert has_element?(view, card.("Doing"))
      refute has_element?(view, card.("Review"))
      assert has_element?(form, "#task-form input[value='Half-typed']")
    end
  end
end
