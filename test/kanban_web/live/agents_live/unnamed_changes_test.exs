defmodule KanbanWeb.AgentsLive.UnnamedChangesTest do
  @moduledoc """
  Changes that name no task, on an agent's own open page (D539): a renamed column and
  the archive of old completed tasks. Both may change what the agent holds.
  """
  # Not async: the LiveViews read the test's database connection.
  use KanbanWeb.ConnCase, async: false

  import Kanban.AgentWorkflowHelpers
  import Phoenix.LiveViewTest

  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.AgentWorkflow
  alias KanbanWeb.AgentKey

  @agent "Test Agent"

  setup :setup_board

  # The agent holds one task in Doing and one in Review.
  setup %{conn: conn, user: user, board: board, ready: ready} do
    for _ <- 1..2, do: create_open_task(ready, user, %{"needs_review" => true})
    [first, _second] = for _ <- 1..2, do: claim_next(user, board)

    {:ok, in_review, _hooks} =
      AgentWorkflow.complete_task(first, user, valid_complete_params(), @agent)

    %{conn: log_in_user(conn, user), in_review: in_review}
  end

  defp claim_next(user, board) do
    {:ok, claimed, _hook} = AgentWorkflow.claim_next_task([], user, board.id, nil, @agent)
    claimed
  end

  defp path(user), do: ~p"/agents/live/#{AgentKey.encode({@agent, to_string(user.id)})}"

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    view
  end

  defp shown?(view, task), do: has_element?(view, "[data-live-panel-task='#{task.identifier}']")
  defp reload_waits?(view), do: :sys.get_state(view.pid).socket.assigns.refresh_scheduled?

  # The page must have asked for the load itself, which then runs now.
  defp follow(view) do
    assert reload_waits?(view)
    send(view.pid, :refresh)
    render(view)
  end

  test "the agent's own page follows a renamed Review column", ctx do
    view = open(ctx.conn, path(ctx.user))
    assert shown?(view, ctx.in_review)

    {:ok, _column} = Columns.update_column(ctx.review, %{name: "QA"}, ctx.user)

    follow(view)
    refute shown?(view, ctx.in_review)
  end

  test "the agent's own page follows the archive of old completed tasks", ctx do
    long_ago = :second |> DateTime.utc_now() |> DateTime.add(-40, :day)

    ctx.in_review
    |> Ecto.Changeset.change(status: :completed, completed_at: long_ago)
    |> Repo.update!()

    view = open(ctx.conn, path(ctx.user))
    assert shown?(view, ctx.in_review)

    assert {:ok, 1} = Tasks.bulk_archive_completed_tasks_older_than(ctx.board.id)

    follow(view)
    refute shown?(view, ctx.in_review)
  end

  test "a replay, which shows the past, follows neither", ctx do
    view = open(ctx.conn, path(ctx.user) <> "/tasks/#{ctx.in_review.id}")
    assert has_element?(view, "[data-agent-live-replay]")

    {:ok, _column} = Columns.update_column(ctx.review, %{name: "QA"}, ctx.user)

    refute reload_waits?(view)
  end
end
