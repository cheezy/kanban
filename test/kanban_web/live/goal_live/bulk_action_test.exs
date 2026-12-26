defmodule KanbanWeb.GoalLive.BulkActionTest do
  @moduledoc """
  A bulk action on tasks of a goal whose page is open (D539). The board's topic names
  the action's last task only, so here that one is never the goal's.
  """
  # Not async: the LiveView reads the test's database connection.
  use KanbanWeb.ConnCase, async: false

  import Kanban.AgentWorkflowHelpers, only: [create_open_task: 2, setup_board: 1]
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.Tasks.BulkActions

  setup :setup_board

  setup %{conn: conn, user: user, ready: ready} do
    goal = task_fixture(ready, %{type: :goal, created_by_id: user.id})
    [child, sibling, last] = for _ <- 1..3, do: create_open_task(ready, user)

    # The sibling stays, so the goal does not move with the child: the page would hear
    # of that by itself.
    [child, _sibling] =
      for task <- [child, sibling],
          do: task |> Ecto.Changeset.change(parent_id: goal.id) |> Kanban.Repo.update!()

    %{conn: log_in_user(conn, user), goal: goal, child: child, last: last}
  end

  defp open(ctx) do
    {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}/goals/#{ctx.goal.id}")
    view
  end

  defp in_section?(view, section, child),
    do: has_element?(view, "[data-goal-section=#{section}] [data-goal-child-row]", child.title)

  defp reload_waits?(view), do: :sys.get_state(view.pid).socket.assigns.refresh_scheduled?

  # The page must have asked for the reload itself, which then runs now.
  defp follow(view) do
    assert reload_waits?(view)
    send(view.pid, :refresh_goal)
    render(view)
  end

  test "a bulk move that ends with a task outside the goal moves the child", ctx do
    view = open(ctx)
    refute in_section?(view, :review, ctx.child)

    ids = [ctx.child.id, ctx.last.id]

    {:ok, %{count: 2}} =
      ctx.user |> Scope.for_user() |> BulkActions.move(ctx.board, ids, ctx.review.id)

    follow(view)
    assert in_section?(view, :review, ctx.child)
  end

  test "a bulk archive that ends with a task outside the goal drops the child", ctx do
    view = open(ctx)

    ids = [ctx.child.id, ctx.last.id]
    {:ok, %{count: 2}} = ctx.user |> Scope.for_user() |> BulkActions.archive(ctx.board, ids)

    follow(view)
    refute has_element?(view, "[data-goal-child-row]", ctx.child.title)
  end

  test "a bulk action on tasks outside the goal reloads nothing", ctx do
    other = create_open_task(ctx.ready, ctx.user)
    view = open(ctx)

    ids = [ctx.last.id, other.id]
    {:ok, %{count: 2}} = ctx.user |> Scope.for_user() |> BulkActions.archive(ctx.board, ids)

    refute reload_waits?(view)
  end

  test "a page that was sent away follows neither topic of the board", ctx do
    alias KanbanWeb.GoalLive.LiveUpdates

    socket = %Phoenix.LiveView.Socket{
      transport_pid: self(),
      assigns: %{__changed__: %{}, flash: %{}, board: ctx.board}
    }

    topics = ["agents:#{ctx.board.id}", "board:#{ctx.board.id}"]
    followed = fn -> Kanban.PubSub |> Registry.keys(self()) |> Enum.filter(&(&1 in topics)) end

    socket = LiveUpdates.subscribe(socket, ctx.board.id)
    assert Enum.sort(followed.()) == topics

    LiveUpdates.access_lost(socket)
    assert followed.() == []
  end
end
