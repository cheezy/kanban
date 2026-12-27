defmodule KanbanWeb.BoardLive.OpenTaskViewTest do
  @moduledoc """
  A task open in the board's task view, changed by someone else (D539): the view
  follows, and keeps what the person has open or typed in it.
  """
  # Not async: the LiveView reads the test's database connection.
  use KanbanWeb.ConnCase, async: false

  import Kanban.AgentWorkflowHelpers
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.AgentWorkflow
  alias Kanban.Tasks.BulkActions

  setup :setup_board

  setup %{conn: conn, user: user, board: board, ready: ready} do
    task =
      ready
      |> create_open_task(user, %{"needs_review" => true})
      |> claim_for(user, board)

    {:ok, in_review, _hooks} =
      AgentWorkflow.complete_task(task, user, valid_complete_params(), "Claude")

    %{conn: log_in_user(conn, user), task: in_review}
  end

  defp open_task(ctx) do
    {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")
    render_hook(view, "view_task", %{"id" => to_string(ctx.task.id)})
    # The view opens with a message the page sends itself.
    send(view.pid, {:show_task_modal, ctx.task.id})
    assert shown_column?(view, "Review")
    view
  end

  # The page tells the open view of a change in a message to itself, so the change can
  # show one render later.
  defp shown_column?(view, name, attempts \\ 40) do
    cond do
      column?(view, name) -> true
      attempts == 0 -> false
      true -> Process.sleep(25) && shown_column?(view, name, attempts - 1)
    end
  end

  # The status says Doing too, so the column is read with its label.
  defp column?(view, name) do
    aside = view |> element("[data-task-detail-aside]") |> render()

    text =
      aside |> LazyHTML.from_fragment() |> LazyHTML.text() |> String.split() |> Enum.join(" ")

    text =~ "Column #{name}"
  end

  test "the open task follows its return to Doing and keeps a half-typed comment", ctx do
    sent_back = set_review_status(ctx.task, :changes_requested, ctx.user)
    view = open_task(ctx)
    draft = "form[phx-submit=add_comment]"
    view |> element(draft) |> render_change(%{task_comment: %{content: "Half-typed"}})

    {:ok, _task} = AgentWorkflow.mark_reviewed(sent_back, ctx.user)

    assert shown_column?(view, "Doing")
    assert view |> element(draft) |> render() =~ "Half-typed"
  end

  test "the open task follows a bulk move that ends with another task", ctx do
    last = create_open_task(ctx.review, ctx.user)
    view = open_task(ctx)

    {:ok, %{count: 2}} =
      ctx.user
      |> Scope.for_user()
      |> BulkActions.move(ctx.board, [ctx.task.id, last.id], ctx.done.id)

    assert shown_column?(view, "Done")
  end

  test "the open task follows a drag to another column and a renamed column", ctx do
    view = open_task(ctx)

    {:ok, _task} = Tasks.move_task(ctx.task, ctx.done, 0)
    assert shown_column?(view, "Done")

    {:ok, _column} = Columns.update_column(ctx.done, %{name: "Shipped"}, ctx.user)
    assert shown_column?(view, "Shipped")
  end
end
