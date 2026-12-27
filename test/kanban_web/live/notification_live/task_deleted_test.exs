defmodule KanbanWeb.NotificationLive.TaskDeletedTest do
  @moduledoc """
  The bell and the open notifications list when a task with notifications is deleted,
  which deletes them too (D539).
  """
  # Not async: the LiveViews read the test's database connection.
  use KanbanWeb.ConnCase, async: false

  import Kanban.AgentWorkflowHelpers
  import Kanban.NotificationsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Tasks

  @badge "#notification-bell-badge"

  setup :setup_board

  setup %{conn: conn, user: user} do
    %{conn: log_in_user(conn, user)}
  end

  defp notify(ctx, task) do
    notification_fixture(ctx.user, %{
      event_type: :review_requested,
      board_id: ctx.board.id,
      task_id: task.id
    })
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    view
  end

  defp row(notification), do: "#notifications-#{notification.id}"

  test "deleting a task takes its notification off the bell and the open list", ctx do
    [doomed, kept] = for _ <- 1..2, do: create_open_task(ctx.ready, ctx.user)
    [gone, stays] = for task <- [doomed, kept], do: notify(ctx, task)
    board = open(ctx.conn, ~p"/boards/#{ctx.board}")
    list = open(ctx.conn, ~p"/notifications")
    for view <- [board, list], do: assert(has_element?(view, @badge, "2"))

    {:ok, _task} = Tasks.delete_task(doomed, ctx.other)

    for view <- [board, list], do: assert(has_element?(view, @badge, "1"))
    refute has_element?(list, row(gone))
    assert has_element?(list, row(stays))
  end

  test "deleting a goal's last task takes the goal's notification off the list too", ctx do
    goal = task_fixture(ctx.ready, %{type: :goal, created_by_id: ctx.user.id})
    child = create_open_task(ctx.ready, ctx.user)
    child = child |> Ecto.Changeset.change(parent_id: goal.id) |> Kanban.Repo.update!()
    notification = notify(ctx, goal)
    list = open(ctx.conn, ~p"/notifications")
    assert has_element?(list, row(notification))

    {:ok, _task} = Tasks.delete_task(child, ctx.user)

    refute has_element?(list, row(notification))
    refute has_element?(list, @badge)
  end
end
