defmodule KanbanWeb.ArchiveLiveTest do
  use KanbanWeb.ConnCase

  import Ecto.Query, only: [where: 3]
  import Phoenix.LiveViewTest
  import Kanban.BoardsFixtures
  import Kanban.AccountsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Tasks

  describe "Archive Index" do
    setup [:register_and_log_in_user, :create_board_with_column]

    test "displays archive page with board name", %{conn: conn, board: board} do
      {:ok, _index_live, html} = live(conn, ~p"/boards/#{board}/archive")

      assert html =~ "data-archive-screen"
      assert html =~ "Archive"
      assert html =~ board.name

      # W1396: the header row (title + board name + action buttons) wraps so the
      # buttons drop to a new line instead of overflowing at 375px.
      assert html =~ "display: flex; flex-wrap: wrap; align-items: center"
    end

    test "displays back to board link", %{conn: conn, board: board} do
      {:ok, _index_live, html} = live(conn, ~p"/boards/#{board}/archive")

      assert html =~ "Back to Board"
      assert html =~ ~p"/boards/#{board}"
    end

    test "displays the new stats strip and filter chips", %{conn: conn, board: board} do
      {:ok, _index_live, html} = live(conn, ~p"/boards/#{board}/archive")

      assert html =~ "data-archive-stats-strip"
      assert html =~ "data-archive-filter-chips"
    end

    test "displays empty state when no archived tasks exist", %{conn: conn, board: board} do
      {:ok, _index_live, html} = live(conn, ~p"/boards/#{board}/archive")

      assert html =~ "data-archive-empty"
      assert html =~ "No archived tasks match this filter."
    end

    test "displays archived tasks via the ArchiveRow component",
         %{conn: conn, board: board, column: column} do
      task = task_fixture(column, %{title: "Test Task", type: :work})
      {:ok, archived_task} = Tasks.archive_task(task)

      {:ok, _index_live, html} = live(conn, ~p"/boards/#{board}/archive")

      refute html =~ "data-archive-empty"
      assert html =~ "data-archive-row"
      assert html =~ "Test Task"
      assert html =~ archived_task.identifier

      # W1396: the 8-column archive table (~696px min-content) scrolls within its
      # own card on a phone instead of overflow:hidden silently clipping the
      # right ~400px of every row.
      assert html =~ "overflow-x: auto"
      refute html =~ "overflow: hidden; display: flex; flex-direction: column;"
    end

    test "renders the type icon for each archived task type",
         %{conn: conn, board: board, column: column} do
      work = task_fixture(column, %{title: "Work Task", type: :work})
      defect = task_fixture(column, %{title: "Defect Task", type: :defect})
      goal = task_fixture(column, %{title: "Goal Task", type: :goal})

      Tasks.archive_task(work)
      Tasks.archive_task(defect)
      Tasks.archive_task(goal)

      {:ok, _index_live, html} = live(conn, ~p"/boards/#{board}/archive")

      assert html =~ "hero-document-text"
      assert html =~ "hero-bug-ant"
      assert html =~ "hero-flag"
    end

    test "does not render month section headers",
         %{conn: conn, board: board, column: column} do
      task = task_fixture(column, %{title: "Test Task"})
      {:ok, _} = Tasks.archive_task(task)

      {:ok, _index_live, html} = live(conn, ~p"/boards/#{board}/archive")

      refute html =~ "data-archive-month-header"
    end

    test "renders the kebab action menu trigger when user can modify",
         %{conn: conn, board: board, column: column} do
      task = task_fixture(column, %{title: "Test Task"})
      Tasks.archive_task(task)

      {:ok, _index_live, html} = live(conn, ~p"/boards/#{board}/archive")

      assert html =~ "data-archive-row-kebab"
    end

    test "unarchive button restores task to board", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column, %{title: "Test Task"})
      {:ok, archived_task} = Tasks.archive_task(task)

      {:ok, index_live, html} = live(conn, ~p"/boards/#{board}/archive")
      assert html =~ "Test Task"

      # Click unarchive button
      index_live |> render_click("unarchive", %{"id" => archived_task.id})

      html = render(index_live)
      assert html =~ "Task unarchived successfully"

      # Verify task is no longer in archived list
      refute html =~ "Test Task"
    end

    test "Archive page: restoring a goal removes it and its tasks from the list", %{
      conn: conn,
      board: board,
      column: column
    } do
      goal = task_fixture(column, %{type: :goal, title: "Shipped goal"})
      earlier = task_fixture(column, %{parent_id: goal.id, title: "Dropped before"})
      task_fixture(column, %{parent_id: goal.id, title: "Went with it"})
      {:ok, _} = Tasks.archive_task(earlier)
      {:ok, _} = Tasks.archive_task(goal)

      {:ok, view, html} = live(conn, ~p"/boards/#{board}/archive")
      {:ok, other, _html} = live(conn, ~p"/boards/#{board}/archive")
      {:ok, board_view, board_html} = live(conn, ~p"/boards/#{board}")
      assert html =~ "Went with it"
      refute board_html =~ "Went with it"

      render_click(view, "unarchive", %{"id" => goal.id})

      for page <- [view, other] do
        html = render(page)
        refute html =~ "Went with it"
        assert html =~ "Dropped before"
      end

      html = render(board_view)
      assert html =~ "Went with it"
      refute html =~ "Dropped before"
    end

    test "unarchive event reloads archived tasks list", %{
      conn: conn,
      board: board,
      column: column
    } do
      task1 = task_fixture(column, %{title: "Task 1"})
      task2 = task_fixture(column, %{title: "Task 2"})
      {:ok, archived_task1} = Tasks.archive_task(task1)
      {:ok, _archived_task2} = Tasks.archive_task(task2)

      {:ok, index_live, html} = live(conn, ~p"/boards/#{board}/archive")
      assert html =~ "Task 1"
      assert html =~ "Task 2"

      # Unarchive task 1
      index_live |> render_click("unarchive", %{"id" => archived_task1.id})

      html = render(index_live)
      refute html =~ "Task 1"
      assert html =~ "Task 2"
    end

    test "delete button removes task permanently", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column, %{title: "Test Task"})
      {:ok, archived_task} = Tasks.archive_task(task)

      {:ok, index_live, html} = live(conn, ~p"/boards/#{board}/archive")
      assert html =~ "Test Task"

      # Click delete button
      index_live |> render_click("delete", %{"id" => archived_task.id})

      html = render(index_live)
      assert html =~ "Task deleted successfully"
      refute html =~ "Test Task"

      # Verify task no longer exists in database
      assert_raise Ecto.NoResultsError, fn ->
        Tasks.get_task!(archived_task.id)
      end
    end

    test "displays multiple archived tasks", %{
      conn: conn,
      board: board,
      column: column
    } do
      task1 = task_fixture(column, %{title: "First Task"})
      task2 = task_fixture(column, %{title: "Second Task"})
      task3 = task_fixture(column, %{title: "Third Task"})

      Tasks.archive_task(task1)
      Tasks.archive_task(task2)
      Tasks.archive_task(task3)

      {:ok, _index_live, html} = live(conn, ~p"/boards/#{board}/archive")

      # All tasks should be displayed
      assert html =~ "First Task"
      assert html =~ "Second Task"
      assert html =~ "Third Task"
    end

    test "only displays archived tasks, not active tasks", %{
      conn: conn,
      board: board,
      column: column
    } do
      archived_task = task_fixture(column, %{title: "Archived Task"})
      _active_task = task_fixture(column, %{title: "Active Task"})

      Tasks.archive_task(archived_task)

      {:ok, _index_live, html} = live(conn, ~p"/boards/#{board}/archive")

      assert html =~ "Archived Task"
      refute html =~ "Active Task"
    end

    test "cannot access archive page for other users' boards", %{conn: conn} do
      other_user = user_fixture()
      other_board = board_fixture(other_user)

      {:error, {:live_redirect, %{to: "/boards", flash: %{"error" => _}}}} =
        live(conn, ~p"/boards/#{other_board}/archive")
    end

    test "handles task_updated PubSub event", %{conn: conn, board: board, column: column} do
      task = task_fixture(column, %{title: "Original Title"})
      {:ok, archived_task} = Tasks.archive_task(task)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      # Update the task
      {:ok, _updated_task} = Tasks.update_task(archived_task, %{title: "Updated Title"})

      html = render(index_live)
      assert html =~ "Updated Title"
    end

    test "handles task_deleted PubSub event", %{conn: conn, board: board, column: column} do
      task1 = task_fixture(column, %{title: "Task 1"})
      task2 = task_fixture(column, %{title: "Task 2"})
      {:ok, archived_task1} = Tasks.archive_task(task1)
      {:ok, _archived_task2} = Tasks.archive_task(task2)

      {:ok, index_live, html} = live(conn, ~p"/boards/#{board}/archive")
      assert html =~ "Task 1"
      assert html =~ "Task 2"

      # Delete task 1
      {:ok, _} = Tasks.delete_task(archived_task1, Kanban.AccountsFixtures.user_fixture())

      html = render(index_live)
      refute html =~ "Task 1"
      assert html =~ "Task 2"
    end

    test "user with read-only access sees archived tasks but no action buttons", %{
      conn: conn,
      user: user
    } do
      # Create a board owned by another user
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board, %{name: "Test Column"})

      # Grant read-only access to the current user
      Kanban.Boards.add_user_to_board(board, user, :read_only, owner)

      task = task_fixture(column, %{title: "Test Task"})
      Tasks.archive_task(task)

      {:ok, index_live, html} = live(conn, ~p"/boards/#{board}/archive")
      assert html =~ "Test Task"

      # Open the menu for this row — the buttons are gated by @can_modify
      # so a read-only viewer should see the "Read-only access" placeholder
      # instead.
      kebab_html =
        render_click(index_live, "open_archive_menu", %{"id" => task.id})

      assert kebab_html =~ "data-archive-menu-read-only"
      refute kebab_html =~ "data-archive-menu-restore"
      refute kebab_html =~ "data-archive-menu-delete"
    end

    test "shows error message when unarchive fails", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column, %{title: "Test Task"})
      {:ok, _archived_task} = Tasks.archive_task(task)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      # Try to unarchive with invalid ID
      index_live |> render_click("unarchive", %{"id" => 999_999})

      html = render(index_live)
      assert html =~ "Failed to unarchive task"
    end

    test "an out-of-range id flashes an error instead of crashing the LiveView", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column, %{title: "Out Of Range Task"})
      {:ok, _archived_task} = Tasks.archive_task(task)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      # Integer.parse/1 is unbounded, so 2^63 parses cleanly and would then raise
      # DBConnection.EncodeError when Ecto encoded it as a bigint parameter —
      # taking this LiveView down. Out-of-range reuses the existing failure
      # branch rather than a new message. (D149)
      index_live |> render_click("unarchive", %{"id" => "9223372036854775808"})

      assert render(index_live) =~ "Failed to unarchive task"

      # LiveView params are JSON-decoded, so a crafted event can deliver a bare
      # number rather than a string — that reaches the is_integer clause, which
      # Integer.parse never sees. Guarding only the string path leaves this open.
      index_live |> render_click("unarchive", %{"id" => 9_223_372_036_854_775_808})

      assert render(index_live) =~ "Failed to unarchive task"

      # The task is still archived — no id ever reached the query.
      assert render(index_live) =~ "Out Of Range Task"
    end

    test "a zero or negative id flashes an error", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column, %{title: "Still Archived Task"})
      {:ok, _archived_task} = Tasks.archive_task(task)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      # Ids are positive serials, so the guard's 1.. lower bound rejects 0 and
      # negatives. This locks in that intent across both the string and
      # JSON-number shapes — it does not prove the guard is what rejected them:
      # without it, 0/-1 simply match no row and reach this same branch.
      for id <- ["0", "-1", 0, -1] do
        index_live |> render_click("unarchive", %{"id" => id})

        assert render(index_live) =~ "Failed to unarchive task"
      end

      assert render(index_live) =~ "Still Archived Task"
    end

    test "read-only user is rejected when pushing unarchive event", %{
      conn: conn,
      user: user
    } do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board, %{name: "Test Column"})
      Kanban.Boards.add_user_to_board(board, user, :read_only, owner)

      task = task_fixture(column, %{title: "Read-only Task"})
      {:ok, archived_task} = Tasks.archive_task(task)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      # A malicious client can push the event even though the UI button is hidden.
      index_live |> render_click("unarchive", %{"id" => archived_task.id})

      html = render(index_live)
      assert html =~ "You do not have permission to unarchive tasks on this board"

      # Task stayed archived.
      assert %{archived_at: archived_at} = Tasks.get_task!(archived_task.id)
      refute is_nil(archived_at)
    end

    test "cross-board task id is rejected when pushing unarchive event", %{
      conn: conn,
      board: own_board,
      user: user
    } do
      # Build a second board that the current user cannot modify, archive a task on it.
      other_owner = user_fixture()
      other_board = board_fixture(other_owner)
      other_column = column_fixture(other_board, %{name: "Other Column"})
      other_task = task_fixture(other_column, %{title: "Cross-Board Task"})
      {:ok, archived_other_task} = Tasks.archive_task(other_task)

      # Current user owns own_board and visits its archive page.
      {:ok, index_live, _html} = live(conn, ~p"/boards/#{own_board}/archive")

      # Push the cross-board archived task id through the unarchive event.
      index_live |> render_click("unarchive", %{"id" => archived_other_task.id})

      html = render(index_live)
      assert html =~ "Failed to unarchive task"

      # Cross-board task stayed archived.
      assert %{archived_at: archived_at} = Tasks.get_task!(archived_other_task.id)
      refute is_nil(archived_at)

      # Guard against unused variable warning.
      _ = user
    end

    test "shows error message when delete fails", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column, %{title: "Test Task"})
      {:ok, _archived_task} = Tasks.archive_task(task)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      # Try to delete with invalid ID
      index_live |> render_click("delete", %{"id" => 999_999})

      html = render(index_live)
      assert html =~ "Failed to delete task"
    end

    test "read-only user is rejected when pushing delete event", %{
      conn: conn,
      user: user
    } do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board, %{name: "Test Column"})
      Kanban.Boards.add_user_to_board(board, user, :read_only, owner)

      task = task_fixture(column, %{title: "Read-only Delete Target"})
      {:ok, archived_task} = Tasks.archive_task(task)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      index_live |> render_click("delete", %{"id" => archived_task.id})

      html = render(index_live)
      assert html =~ "You do not have permission to delete tasks on this board"

      # Task still exists (not deleted).
      assert %{} = Tasks.get_task!(archived_task.id)
    end

    test "cross-board task id is rejected when pushing delete event", %{
      conn: conn,
      board: own_board,
      user: user
    } do
      other_owner = user_fixture()
      other_board = board_fixture(other_owner)
      other_column = column_fixture(other_board, %{name: "Other Column"})
      other_task = task_fixture(other_column, %{title: "Cross-Board Delete"})
      {:ok, archived_other_task} = Tasks.archive_task(other_task)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{own_board}/archive")

      index_live |> render_click("delete", %{"id" => archived_other_task.id})

      html = render(index_live)
      assert html =~ "Failed to delete task"

      # Cross-board task was not deleted.
      assert %{} = Tasks.get_task!(archived_other_task.id)

      _ = user
    end

    test "non-archived task id is rejected when pushing delete event", %{
      conn: conn,
      board: board,
      column: column
    } do
      # A task that is NOT archived must not be deletable via the archive page.
      task = task_fixture(column, %{title: "Active Task"})

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      index_live |> render_click("delete", %{"id" => task.id})

      html = render(index_live)
      assert html =~ "Failed to delete task"

      # Active task was not deleted.
      assert %{} = Tasks.get_task!(task.id)
    end

    test "string-encoded id is accepted by unarchive happy path", %{
      conn: conn,
      board: board,
      column: column
    } do
      # Drag-and-drop and phx-value-id payloads arrive as strings; the parse_id
      # binary branch must accept fully-numeric strings.
      task = task_fixture(column, %{title: "String ID Task"})
      {:ok, archived_task} = Tasks.archive_task(task)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      # Push a string id (not the integer); render_click coerces to whatever we pass.
      index_live |> render_click("unarchive", %{"id" => to_string(archived_task.id)})

      html = render(index_live)
      assert html =~ "Task unarchived successfully"
    end

    test "non-numeric id is rejected by unarchive without raising", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column, %{title: "Untouchable"})
      {:ok, archived_task} = Tasks.archive_task(task)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      # A crafted payload with a non-numeric id must produce the standard error
      # flash, NOT crash the LiveView.
      index_live |> render_click("unarchive", %{"id" => "definitely-not-a-number"})

      html = render(index_live)
      assert html =~ "Failed to unarchive task"

      # Original archived task is untouched.
      assert %{archived_at: archived_at} = Tasks.get_task!(archived_task.id)
      refute is_nil(archived_at)
    end

    test "non-numeric id is rejected by delete without raising", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = task_fixture(column, %{title: "Untouchable Delete"})
      {:ok, archived_task} = Tasks.archive_task(task)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      index_live |> render_click("delete", %{"id" => "not-a-number"})

      html = render(index_live)
      assert html =~ "Failed to delete task"

      # Original archived task is untouched.
      assert %{} = Tasks.get_task!(archived_task.id)
    end

    test "handle_info ignores unknown messages without crashing", %{
      conn: conn,
      board: board
    } do
      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      # Send a message that doesn't match any specific handle_info clause.
      send(index_live.pid, {:something_unrelated, :payload})

      # Render must still succeed — the catch-all clause swallows the message.
      assert render(index_live) =~ "data-archive-screen"
    end

    test "filter_archive narrows to :completed; a removed-reason task still shows under :all",
         %{conn: conn, board: board, column: column} do
      completed = task_fixture(column, %{title: "Completed Work"})
      cancelled = task_fixture(column, %{title: "Cancelled Work"})

      {:ok, _} = Tasks.archive_task(completed, %{archive_reason: :completed})

      {:ok, _} =
        Tasks.archive_task(cancelled, %{
          archive_reason: :cancelled,
          archive_note: "Killed in flight"
        })

      {:ok, index_live, html} = live(conn, ~p"/boards/#{board}/archive")
      # The default :all view shows every archived row, including the task
      # carrying a removed reason (:cancelled) — no archived data is hidden.
      assert html =~ "Completed Work"
      assert html =~ "Cancelled Work"

      # Narrow to :completed — only the completed task remains; the
      # removed-reason task is filtered out of the Completed bucket.
      filtered =
        render_click(index_live, "filter_archive", %{"reason" => "completed"})

      assert filtered =~ "Completed Work"
      refute filtered =~ "Cancelled Work"
    end

    test "open_archive_menu reveals Restore + Delete buttons for an owner",
         %{conn: conn, board: board, column: column} do
      task = task_fixture(column, %{title: "Test Task"})
      Tasks.archive_task(task)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      html = render_click(index_live, "open_archive_menu", %{"id" => task.id})

      assert html =~ "data-archive-row-menu"
      assert html =~ "data-archive-menu-restore"
      assert html =~ "data-archive-menu-delete"
      assert html =~ "Restore"
      assert html =~ "Delete forever"
    end

    test "close_archive_menu hides the menu",
         %{conn: conn, board: board, column: column} do
      task = task_fixture(column, %{title: "Test Task"})
      Tasks.archive_task(task)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      opened = render_click(index_live, "open_archive_menu", %{"id" => task.id})
      assert opened =~ "data-archive-row-menu"

      closed = render_click(index_live, "close_archive_menu", %{})
      refute closed =~ "data-archive-row-menu"
    end

    test "opening the menu for a second task closes the first menu",
         %{conn: conn, board: board, column: column} do
      a = task_fixture(column, %{title: "First"})
      b = task_fixture(column, %{title: "Second"})
      Tasks.archive_task(a)
      Tasks.archive_task(b)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      _ = render_click(index_live, "open_archive_menu", %{"id" => a.id})
      html = render_click(index_live, "open_archive_menu", %{"id" => b.id})

      # The :menu_open_for assign holds only one id at a time, so only one
      # menu overlay should be rendered after switching.
      menus = Regex.scan(~r/data-archive-row-menu/, html)
      assert length(menus) == 1
    end

    test "filter_archive buckets a reasonless row as completed only when its task completed",
         %{conn: conn, board: board, column: column} do
      finished = task_fixture(column, %{title: "Legacy finished"})
      abandoned = task_fixture(column, %{title: "Archived from Review"})
      explicit = task_fixture(column, %{title: "Explicitly completed"})

      Kanban.Tasks.Task
      |> Ecto.Query.where([t], t.id == ^finished.id)
      |> Kanban.Repo.update_all(
        set: [status: :completed, completed_at: DateTime.utc_now(:second)]
      )

      {:ok, _} = finished |> Kanban.Repo.reload!() |> Tasks.archive_task(%{archive_reason: nil})
      {:ok, _} = Tasks.archive_task(abandoned, %{archive_reason: nil})
      {:ok, _} = Tasks.archive_task(explicit, %{archive_reason: :completed})

      {:ok, index_live, html} = live(conn, ~p"/boards/#{board}/archive")
      assert html =~ "Archived from Review"
      assert has_element?(index_live, ~s([data-archive-row-reason="none"]), "Archived")

      html = render_click(index_live, "filter_archive", %{"reason" => "completed"})

      assert html =~ "Legacy finished"
      assert html =~ "Explicitly completed"
      refute html =~ "Archived from Review"
    end

    @tag :capture_log
    test "filter_archive with an unknown reason falls back to :all and renders every row",
         %{conn: conn, board: board, column: column} do
      keeper = task_fixture(column, %{title: "Stays visible"})
      {:ok, _} = Tasks.archive_task(keeper, %{archive_reason: :completed})

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      html = render_click(index_live, "filter_archive", %{"reason" => "totally-bogus"})

      assert html =~ "Stays visible"
      # Logger.warning is fired on the server side; we don't assert log
      # contents here, but the absence of a crash + the keeper still
      # rendering proves the :all fallback path executes.
    end

    test "filter_archive with the \"all\" reason renders every archived row",
         %{conn: conn, board: board, column: column} do
      completed = task_fixture(column, %{title: "Completed one"})
      cancelled = task_fixture(column, %{title: "Cancelled one"})
      {:ok, _} = Tasks.archive_task(completed, %{archive_reason: :completed})

      {:ok, _} =
        Tasks.archive_task(cancelled, %{
          archive_reason: :cancelled,
          archive_note: "no longer needed"
        })

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      # Narrow first, then widen back to "all" to exercise parse_filter("all").
      render_click(index_live, "filter_archive", %{"reason" => "completed"})
      html = render_click(index_live, "filter_archive", %{"reason" => "all"})

      assert html =~ "Completed one"
      assert html =~ "Cancelled one"
    end

    test "filter narrowed to zero rows shows the empty-state copy",
         %{conn: conn, board: board, column: column} do
      task = task_fixture(column, %{title: "Only cancelled"})

      {:ok, _} =
        Tasks.archive_task(task, %{archive_reason: :cancelled, archive_note: "nope"})

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      # Narrow to :completed — the only archived task carries a removed reason,
      # so the Completed bucket is empty and the empty-state copy shows.
      html = render_click(index_live, "filter_archive", %{"reason" => "completed"})

      assert html =~ "data-archive-empty"
      assert html =~ "No archived tasks match this filter."
      refute html =~ "Only cancelled"
    end

    test "opening the assignee menu lists each archived assignee plus Unassigned and All assignees",
         %{conn: conn, board: board, column: column} do
      ada = user_fixture(%{name: "Ada Lovelace"})
      grace = user_fixture(%{name: "Grace Hopper"})

      a1 = task_fixture(column, %{title: "Ada one", assigned_to_id: ada.id})
      a2 = task_fixture(column, %{title: "Ada two", assigned_to_id: ada.id})
      g1 = task_fixture(column, %{title: "Grace one", assigned_to_id: grace.id})
      none = task_fixture(column, %{title: "Nobody"})

      for t <- [a1, a2, g1, none], do: {:ok, _} = Tasks.archive_task(t)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      html = render_click(index_live, "toggle_assignee_menu", %{})

      assert html =~ "data-archive-assignee-menu"
      assert html =~ "All assignees"
      assert html =~ "Ada Lovelace"
      assert html =~ "Grace Hopper"
      assert html =~ "Unassigned"
      # Each distinct assignee appears once as an option.
      assert html =~ ~s(data-archive-assignee-option="#{ada.id}")
      assert html =~ ~s(data-archive-assignee-option="#{grace.id}")
      assert length(Regex.scan(~r/data-archive-assignee-option="#{ada.id}"/, html)) == 1
    end

    test "selecting an assignee filters to that user's rows and closes the menu",
         %{conn: conn, board: board, column: column} do
      ada = user_fixture(%{name: "Ada Lovelace"})
      grace = user_fixture(%{name: "Grace Hopper"})

      ada_task = task_fixture(column, %{title: "Ada task", assigned_to_id: ada.id})
      grace_task = task_fixture(column, %{title: "Grace task", assigned_to_id: grace.id})
      none = task_fixture(column, %{title: "Unassigned task"})

      for t <- [ada_task, grace_task, none], do: {:ok, _} = Tasks.archive_task(t)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      html =
        render_click(index_live, "filter_assignee", %{"assignee" => to_string(ada.id)})

      assert html =~ "Ada task"
      refute html =~ "Grace task"
      refute html =~ "Unassigned task"
      # The dropdown closes after a selection.
      refute html =~ "data-archive-assignee-menu"
    end

    test "selecting Unassigned narrows to nil-assignee rows",
         %{conn: conn, board: board, column: column} do
      ada = user_fixture(%{name: "Ada Lovelace"})

      ada_task = task_fixture(column, %{title: "Ada task", assigned_to_id: ada.id})
      none = task_fixture(column, %{title: "Unassigned task"})

      for t <- [ada_task, none], do: {:ok, _} = Tasks.archive_task(t)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      html = render_click(index_live, "filter_assignee", %{"assignee" => "unassigned"})

      assert html =~ "Unassigned task"
      refute html =~ "Ada task"
    end

    test "selecting All assignees clears the assignee filter",
         %{conn: conn, board: board, column: column} do
      ada = user_fixture(%{name: "Ada Lovelace"})

      ada_task = task_fixture(column, %{title: "Ada task", assigned_to_id: ada.id})
      none = task_fixture(column, %{title: "Unassigned task"})

      for t <- [ada_task, none], do: {:ok, _} = Tasks.archive_task(t)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      render_click(index_live, "filter_assignee", %{"assignee" => to_string(ada.id)})
      html = render_click(index_live, "filter_assignee", %{"assignee" => "all"})

      assert html =~ "Ada task"
      assert html =~ "Unassigned task"
    end

    test "the assignee filter composes with the reason filter and survives a PubSub reload",
         %{conn: conn, board: board, column: column} do
      ada = user_fixture(%{name: "Ada Lovelace"})
      grace = user_fixture(%{name: "Grace Hopper"})

      ada_completed =
        task_fixture(column, %{title: "Ada completed", assigned_to_id: ada.id})

      ada_cancelled =
        task_fixture(column, %{title: "Ada cancelled", assigned_to_id: ada.id})

      grace_completed =
        task_fixture(column, %{title: "Grace completed", assigned_to_id: grace.id})

      {:ok, _} = Tasks.archive_task(ada_completed, %{archive_reason: :completed})

      {:ok, _} =
        Tasks.archive_task(ada_cancelled, %{
          archive_reason: :cancelled,
          archive_note: "stop"
        })

      {:ok, _} = Tasks.archive_task(grace_completed, %{archive_reason: :completed})

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      # Compose Completed reason AND Ada assignee.
      render_click(index_live, "filter_archive", %{"reason" => "completed"})
      html = render_click(index_live, "filter_assignee", %{"assignee" => to_string(ada.id)})

      assert html =~ "Ada completed"
      # Reason filter excludes Ada's cancelled task; assignee filter excludes Grace.
      refute html =~ "Ada cancelled"
      refute html =~ "Grace completed"

      # A PubSub reload must preserve BOTH dimensions.
      send(index_live.pid, {Kanban.Tasks, :task_updated, ada_completed})
      reloaded = render(index_live)

      assert reloaded =~ "Ada completed"
      refute reloaded =~ "Ada cancelled"
      refute reloaded =~ "Grace completed"
    end

    test "the Unassigned option is absent when every archived task has an assignee",
         %{conn: conn, board: board, column: column} do
      ada = user_fixture(%{name: "Ada Lovelace"})
      a1 = task_fixture(column, %{title: "Ada one", assigned_to_id: ada.id})
      {:ok, _} = Tasks.archive_task(a1)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      html = render_click(index_live, "toggle_assignee_menu", %{})

      assert html =~ "Ada Lovelace"
      refute html =~ ~s(data-archive-assignee-option="unassigned")
    end

    test "close_assignee_menu closes the dropdown",
         %{conn: conn, board: board, column: column} do
      ada = user_fixture(%{name: "Ada Lovelace"})
      a1 = task_fixture(column, %{title: "Ada one", assigned_to_id: ada.id})
      {:ok, _} = Tasks.archive_task(a1)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      opened = render_click(index_live, "toggle_assignee_menu", %{})
      assert opened =~ "data-archive-assignee-menu"

      closed = render_click(index_live, "close_assignee_menu", %{})
      refute closed =~ "data-archive-assignee-menu"
    end

    test "filter_assignee with an unparseable value falls back to :all without crashing",
         %{conn: conn, board: board, column: column} do
      ada = user_fixture(%{name: "Ada Lovelace"})
      ada_task = task_fixture(column, %{title: "Ada task", assigned_to_id: ada.id})
      none = task_fixture(column, %{title: "Unassigned task"})

      for t <- [ada_task, none], do: {:ok, _} = Tasks.archive_task(t)

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      html = render_click(index_live, "filter_assignee", %{"assignee" => "not-a-number"})

      # Degrades to :all — both rows remain visible, no crash.
      assert html =~ "Ada task"
      assert html =~ "Unassigned task"
    end

    test "filter_date_range narrows rows to those archived within the inclusive range",
         %{conn: conn, board: board, column: column} do
      archive_on(column, "Early Jan", ~U[2026-01-10 12:00:00Z])
      archive_on(column, "Mid Jan", ~U[2026-01-15 12:00:00Z])
      archive_on(column, "Late Jan", ~U[2026-01-20 12:00:00Z])

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      html =
        render_click(view, "filter_date_range", %{"from" => "2026-01-12", "to" => "2026-01-18"})

      assert html =~ "Mid Jan"
      refute html =~ "Early Jan"
      refute html =~ "Late Jan"
    end

    test "filter_date_range includes rows archived on the from/to boundary dates",
         %{conn: conn, board: board, column: column} do
      archive_on(column, "On From", ~U[2026-01-10 23:59:59Z])
      archive_on(column, "On To", ~U[2026-01-20 00:00:01Z])

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      html =
        render_click(view, "filter_date_range", %{"from" => "2026-01-10", "to" => "2026-01-20"})

      assert html =~ "On From"
      assert html =~ "On To"
    end

    test "filter_date_range supports open-ended ranges (only from, or only to)",
         %{conn: conn, board: board, column: column} do
      archive_on(column, "Early", ~U[2026-01-10 12:00:00Z])
      archive_on(column, "Late", ~U[2026-01-20 12:00:00Z])

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      only_from = render_click(view, "filter_date_range", %{"from" => "2026-01-15", "to" => ""})
      assert only_from =~ "Late"
      refute only_from =~ "Early"

      only_to = render_click(view, "filter_date_range", %{"from" => "", "to" => "2026-01-15"})
      assert only_to =~ "Early"
      refute only_to =~ "Late"
    end

    test "clear_date_range restores the rows matching the other filters",
         %{conn: conn, board: board, column: column} do
      archive_on(column, "Early", ~U[2026-01-10 12:00:00Z])
      archive_on(column, "Late", ~U[2026-01-20 12:00:00Z])

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      render_click(view, "filter_date_range", %{"from" => "2026-01-18", "to" => ""})
      cleared = render_click(view, "clear_date_range", %{})

      assert cleared =~ "Early"
      assert cleared =~ "Late"
    end

    test "the date filter composes with the reason filter",
         %{conn: conn, board: board, column: column} do
      archive_on(column, "Completed in range", ~U[2026-01-15 12:00:00Z], %{
        archive_reason: :completed
      })

      archive_on(column, "Cancelled in range", ~U[2026-01-15 12:00:00Z], %{
        archive_reason: :cancelled,
        archive_note: "stop"
      })

      archive_on(column, "Completed out of range", ~U[2026-02-15 12:00:00Z], %{
        archive_reason: :completed
      })

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      render_click(view, "filter_archive", %{"reason" => "completed"})

      html =
        render_click(view, "filter_date_range", %{"from" => "2026-01-01", "to" => "2026-01-31"})

      assert html =~ "Completed in range"
      # Excluded by the reason filter.
      refute html =~ "Cancelled in range"
      # Excluded by the date filter.
      refute html =~ "Completed out of range"
    end

    test "filter_date_range with an invalid date string degrades to an open bound without crashing",
         %{conn: conn, board: board, column: column} do
      archive_on(column, "Early", ~U[2026-01-10 12:00:00Z])
      archive_on(column, "Late", ~U[2026-01-20 12:00:00Z])

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      # "from" is garbage -> nil (open lower bound); "to" still caps at the 15th.
      html =
        render_click(view, "filter_date_range", %{"from" => "not-a-date", "to" => "2026-01-15"})

      assert html =~ "Early"
      refute html =~ "Late"
    end

    test "search_archive narrows rows to titles matching the query (case-insensitive)",
         %{conn: conn, board: board, column: column} do
      task_fixture(column, %{title: "Deploy pipeline"}) |> Tasks.archive_task()
      task_fixture(column, %{title: "Write docs"}) |> Tasks.archive_task()

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      # Lowercase query matches the mixed-case title by substring.
      html = render_hook(view, "search_archive", %{"query" => "deploy"})
      assert html =~ "Deploy pipeline"
      refute html =~ "Write docs"
    end

    test "an empty/whitespace search query restores all rows",
         %{conn: conn, board: board, column: column} do
      task_fixture(column, %{title: "Deploy pipeline"}) |> Tasks.archive_task()
      task_fixture(column, %{title: "Write docs"}) |> Tasks.archive_task()

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      render_hook(view, "search_archive", %{"query" => "deploy"})
      restored = render_hook(view, "search_archive", %{"query" => "   "})

      assert restored =~ "Deploy pipeline"
      assert restored =~ "Write docs"
    end

    test "a search query matching no titles yields an empty result without crashing",
         %{conn: conn, board: board, column: column} do
      task_fixture(column, %{title: "Deploy pipeline"}) |> Tasks.archive_task()

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      html = render_hook(view, "search_archive", %{"query" => "nonexistent"})
      refute html =~ "Deploy pipeline"
      # The empty state is search-aware once a query is active (W1362).
      assert html =~ "data-archive-empty"
      assert html =~ "nonexistent"
    end

    test "search composes with the reason filter",
         %{conn: conn, board: board, column: column} do
      completed = task_fixture(column, %{title: "Deploy completed"})
      cancelled = task_fixture(column, %{title: "Deploy cancelled"})
      {:ok, _} = Tasks.archive_task(completed, %{archive_reason: :completed})

      {:ok, _} =
        Tasks.archive_task(cancelled, %{archive_reason: :cancelled, archive_note: "stop"})

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      render_click(view, "filter_archive", %{"reason" => "completed"})
      html = render_hook(view, "search_archive", %{"query" => "deploy"})

      assert html =~ "Deploy completed"
      # Excluded by the reason filter even though the title matches the search.
      refute html =~ "Deploy cancelled"
    end

    test "search composes with the assignee filter",
         %{conn: conn, board: board, column: column} do
      ada = user_fixture(%{name: "Ada Lovelace"})
      ada_task = task_fixture(column, %{title: "Deploy by Ada", assigned_to_id: ada.id})
      other_task = task_fixture(column, %{title: "Deploy by nobody"})
      {:ok, _} = Tasks.archive_task(ada_task)
      {:ok, _} = Tasks.archive_task(other_task)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      render_click(view, "filter_assignee", %{"assignee" => to_string(ada.id)})
      html = render_hook(view, "search_archive", %{"query" => "deploy"})

      assert html =~ "Deploy by Ada"
      # Excluded by the assignee filter even though the title matches the search.
      refute html =~ "Deploy by nobody"
    end

    test "renders the archive search input with no clear control when empty",
         %{conn: conn, board: board, column: column} do
      task_fixture(column, %{title: "Deploy pipeline"}) |> Tasks.archive_task()

      {:ok, _view, html} = live(conn, ~p"/boards/#{board}/archive")

      assert html =~ "data-archive-search"
      # The clear (x) affordance is hidden while the query is empty.
      refute html =~ "data-archive-search-clear"
    end

    test "typing in the search input narrows the rendered rows and reveals the clear control",
         %{conn: conn, board: board, column: column} do
      task_fixture(column, %{title: "Deploy pipeline"}) |> Tasks.archive_task()
      task_fixture(column, %{title: "Write docs"}) |> Tasks.archive_task()

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      html =
        view
        |> element("form[phx-change='search_archive']")
        |> render_change(%{"query" => "deploy"})

      assert html =~ "Deploy pipeline"
      refute html =~ "Write docs"
      assert html =~ "data-archive-search-clear"
    end

    test "the search clear control resets the search and restores rows",
         %{conn: conn, board: board, column: column} do
      task_fixture(column, %{title: "Deploy pipeline"}) |> Tasks.archive_task()
      task_fixture(column, %{title: "Write docs"}) |> Tasks.archive_task()

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      view
      |> element("form[phx-change='search_archive']")
      |> render_change(%{"query" => "deploy"})

      cleared = view |> element("[data-archive-search-clear]") |> render_click()

      assert cleared =~ "Deploy pipeline"
      assert cleared =~ "Write docs"
      refute cleared =~ "data-archive-search-clear"
    end

    test "an active search that matches nothing shows a search-aware empty state",
         %{conn: conn, board: board, column: column} do
      task_fixture(column, %{title: "Deploy pipeline"}) |> Tasks.archive_task()

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      html = render_hook(view, "search_archive", %{"query" => "nonexistent"})

      assert html =~ "data-archive-empty"
      assert html =~ "nonexistent"
      # The generic copy is replaced by the search-aware message.
      refute html =~ "No archived tasks match this filter."
    end

    test "the empty state uses the generic copy when no search is active",
         %{conn: conn, board: board} do
      {:ok, _view, html} = live(conn, ~p"/boards/#{board}/archive")

      assert html =~ "data-archive-empty"
      assert html =~ "No archived tasks match this filter."
    end

    test "the searched term is HTML-escaped in the empty-state message",
         %{conn: conn, board: board, column: column} do
      task_fixture(column, %{title: "Deploy pipeline"}) |> Tasks.archive_task()

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      html = render_hook(view, "search_archive", %{"query" => "<script>"})

      assert html =~ "&lt;script&gt;"
      refute html =~ "<script>"
    end

    test "an active search persists across a PubSub reload",
         %{conn: conn, board: board, column: column} do
      match = task_fixture(column, %{title: "Deploy pipeline"})
      other = task_fixture(column, %{title: "Write docs"})
      {:ok, archived_match} = Tasks.archive_task(match)
      {:ok, _} = Tasks.archive_task(other)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")
      render_hook(view, "search_archive", %{"query" => "deploy"})

      # A PubSub reload must re-apply the active search, not reset it.
      send(view.pid, {Kanban.Tasks, :task_updated, archived_match})
      reloaded = render(view)

      assert reloaded =~ "Deploy pipeline"
      refute reloaded =~ "Write docs"
    end

    test "clicking the Date range chip opens the date popover",
         %{conn: conn, board: board, column: column} do
      archive_on(column, "A Task", ~U[2026-01-15 12:00:00Z])

      {:ok, view, html} = live(conn, ~p"/boards/#{board}/archive")
      refute html =~ "data-archive-date-menu"

      opened = render_click(view, "toggle_date_menu", %{})
      assert opened =~ "data-archive-date-menu"
      assert opened =~ "data-archive-date-from"
      assert opened =~ "data-archive-date-to"
    end

    test "Escape closes the date popover, and a second Escape does not open it again (D547)",
         %{conn: conn, board: board, column: column} do
      archive_on(column, "A Task", ~U[2026-01-15 12:00:00Z])
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")
      render_click(view, "toggle_date_menu", %{})

      view |> element("[data-archive-date-menu]") |> render_keydown(%{"key" => "Escape"})
      refute has_element?(view, "[data-archive-date-menu]")

      render_click(view, "close_date_menu", %{})
      refute has_element?(view, "[data-archive-date-menu]")
    end

    test "the date range filter uses the viewer's local day",
         %{conn: conn, board: board, column: column} do
      # 03:00 UTC on Jan 11 is 10 PM on Jan 10 in Toronto.
      archive_on(column, "Late Evening", ~U[2026-01-11 03:00:00Z])
      archive_on(column, "Next Day", ~U[2026-01-11 18:00:00Z])

      conn = init_test_session(conn, %{"timezone" => "America/Toronto"})
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")
      render_click(view, "toggle_date_menu", %{})

      html =
        view
        |> element("[data-archive-date-menu] form")
        |> render_submit(%{"from" => "2026-01-10", "to" => "2026-01-10"})

      assert html =~ "Late Evening"
      refute html =~ "Next Day"
    end

    test "submitting the From/To popover form narrows the rows and closes the popover",
         %{conn: conn, board: board, column: column} do
      archive_on(column, "In Range", ~U[2026-01-15 12:00:00Z])
      archive_on(column, "Out Of Range", ~U[2026-02-15 12:00:00Z])

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")
      render_click(view, "toggle_date_menu", %{})

      html =
        view
        |> element("[data-archive-date-menu] form")
        |> render_submit(%{"from" => "2026-01-01", "to" => "2026-01-31"})

      assert html =~ "In Range"
      refute html =~ "Out Of Range"
      # The popover closes after Apply, and the chip reflects the active range.
      refute html =~ "data-archive-date-menu"
      assert html =~ "Jan 1, 2026 – Jan 31, 2026"
    end

    test "the Date range chip Clear button resets the range and restores rows",
         %{conn: conn, board: board, column: column} do
      archive_on(column, "In Range", ~U[2026-01-15 12:00:00Z])
      archive_on(column, "Out Of Range", ~U[2026-02-15 12:00:00Z])

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      render_click(view, "filter_date_range", %{"from" => "2026-01-01", "to" => "2026-01-31"})
      refute render(view) =~ "Out Of Range"

      # Re-open the popover and click Clear.
      render_click(view, "toggle_date_menu", %{})
      cleared = view |> element("[data-archive-date-clear]") |> render_click()

      assert cleared =~ "In Range"
      assert cleared =~ "Out Of Range"
      refute cleared =~ "data-archive-date-menu"
    end

    test "handle_info :task_deleted PubSub event triggers a reload",
         %{conn: conn, board: board, column: column} do
      keeper = task_fixture(column, %{title: "Sticks around"})
      gone = task_fixture(column, %{title: "Will disappear"})
      Tasks.archive_task(keeper)
      Tasks.archive_task(gone)

      {:ok, index_live, html} = live(conn, ~p"/boards/#{board}/archive")
      assert html =~ "Sticks around"
      assert html =~ "Will disappear"

      {:ok, _} = Tasks.delete_task(gone, Kanban.AccountsFixtures.user_fixture())

      html = render(index_live)
      assert html =~ "Sticks around"
      refute html =~ "Will disappear"
    end

    test "renders the footer hint copy and an Export CSV download link",
         %{conn: conn, board: board, column: column} do
      task_fixture(column, %{title: "Test Task"}) |> Tasks.archive_task()

      {:ok, _view, html} = live(conn, ~p"/boards/#{board}/archive")

      assert html =~ "data-archive-footer"
      # The misleading 180-day read-only claim is gone (no such rule exists).
      refute html =~ "Archive is read-only after 180 days."
      assert html =~ "searchable and in the audit log"
      assert html =~ "data-archive-export-csv"
      assert html =~ "Export CSV"
      # The Export CSV control is now a real download link to the controller.
      assert html =~ ~p"/boards/#{board}/archive/export"
    end

    test "archived rows spanning multiple months render in one flat goal-grouped list",
         %{conn: conn, board: board, column: column} do
      sixty_days_ago =
        DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.add(-60 * 86_400, :second)

      this_month = task_fixture(column, %{title: "This month"})
      old = task_fixture(column, %{title: "Two months back"})

      {:ok, _} = Tasks.archive_task(this_month)
      {:ok, _} = Kanban.Tasks.update_task(old, %{archived_at: sixty_days_ago})

      {:ok, _view, html} = live(conn, ~p"/boards/#{board}/archive")

      # No month sections — both rows appear in the single flat list.
      refute html =~ "data-archive-month-header"
      assert html =~ this_month.identifier
      assert html =~ old.identifier
    end

    test "a present goal carries the chevron on its own row with no duplicate header line",
         %{conn: conn, board: board, column: column} do
      goal = task_fixture(column, %{title: "Launch flow", type: :goal})
      child = task_fixture(column, %{title: "Child of goal", type: :work, parent_id: goal.id})
      standalone = task_fixture(column, %{title: "Lonely task", type: :work})

      {:ok, _} = Tasks.archive_task(goal)
      {:ok, _} = Tasks.archive_task(child)
      {:ok, _} = Tasks.archive_task(standalone)

      {:ok, _view, html} = live(conn, ~p"/boards/#{board}/archive")
      goal_key = goal_group_key(goal)

      # The goal's own row carries the chevron toggle (keys are month-qualified,
      # e.g. "2026-6:goal:5")...
      assert html =~ ~s(phx-value-group_key="#{goal_key}")
      assert html =~ goal.identifier

      # ...and there is NO separate goal-group header line for it (the duplicate
      # that this defect removes — headers carry data-archive-goal-group-key).
      refute html =~ ~s(data-archive-goal-group-key="#{goal_key}")

      # Standalone tasks still get a synthetic Tasks Without Goals header.
      assert html =~ ~s(data-archive-goal-group-key="#{no_goal_group_key()}")
      assert html =~ "Tasks Without Goals"

      # The Tasks Without Goals group renders at the top, above the goal groups.
      assert :binary.match(html, "no_goal") < :binary.match(html, goal_key)

      # Every archived row still renders.
      assert html =~ child.identifier
      assert html =~ standalone.identifier
    end

    test "toggling a present goal hides its children but keeps the goal row visible",
         %{conn: conn, board: board, column: column} do
      goal = task_fixture(column, %{title: "Launch flow", type: :goal})
      child = task_fixture(column, %{title: "Child of goal", type: :work, parent_id: goal.id})

      {:ok, _} = Tasks.archive_task(goal)
      {:ok, _} = Tasks.archive_task(child)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")
      assert has_element?(view, archive_row_selector(goal))
      assert has_element?(view, archive_row_selector(child))

      html = toggle_goal_group(view, goal_group_key(goal))

      # The child row hides, but the goal's own row stays visible.
      refute has_element?(view, archive_row_selector(child))
      assert has_element?(view, archive_row_selector(goal))
      assert html =~ "hero-chevron-right"
    end

    test "a goal with no archived children renders no chevron",
         %{conn: conn, board: board, column: column} do
      goal = task_fixture(column, %{title: "Childless goal", type: :goal})
      {:ok, _} = Tasks.archive_task(goal)

      {:ok, _view, html} = live(conn, ~p"/boards/#{board}/archive")

      assert html =~ goal.identifier
      refute html =~ "data-archive-goal-group-toggle"
    end

    test "the expand/collapse-all control collapses then expands every goal group",
         %{conn: conn, board: board, column: column} do
      goal = task_fixture(column, %{title: "Launch Goal", type: :goal})
      child = task_fixture(column, %{title: "Child Task", type: :work, parent_id: goal.id})
      {:ok, _} = Tasks.archive_task(goal)
      {:ok, _} = Tasks.archive_task(child)

      {:ok, view, html} = live(conn, ~p"/boards/#{board}/archive")
      # Expanded by default — the control offers "Collapse all".
      assert html =~ "data-archive-toggle-all-goals"
      assert html =~ "Collapse all"
      assert html =~ "Child Task"

      collapsed = render_click(view, "toggle_all_goal_groups", %{})
      # The child row hides; the goal's own row stays; the control flips.
      refute collapsed =~ "Child Task"
      assert collapsed =~ "Launch Goal"
      assert collapsed =~ "Expand all"

      expanded = render_click(view, "toggle_all_goal_groups", %{})
      assert expanded =~ "Child Task"
      assert expanded =~ "Collapse all"
    end

    test "the all-toggle composes with the per-group toggle_goal_group",
         %{conn: conn, board: board, column: column} do
      goal = task_fixture(column, %{title: "Launch Goal", type: :goal})
      child = task_fixture(column, %{title: "Child Task", type: :work, parent_id: goal.id})
      {:ok, _} = Tasks.archive_task(goal)
      {:ok, _} = Tasks.archive_task(child)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      # Collapse everything, then expand just this one group via its chevron.
      render_click(view, "toggle_all_goal_groups", %{})
      refute render(view) =~ "Child Task"

      html = toggle_goal_group(view, goal_group_key(goal))
      assert html =~ "Child Task"
    end

    test "the expand/collapse-all control is hidden when there are no collapsible groups",
         %{conn: conn, board: board, column: column} do
      # A childless archived goal renders no chevron and forms no collapsible
      # group, so the control is hidden.
      goal = task_fixture(column, %{title: "Childless goal", type: :goal})
      {:ok, _} = Tasks.archive_task(goal)

      {:ok, _view, html} = live(conn, ~p"/boards/#{board}/archive")

      refute html =~ "data-archive-toggle-all-goals"
    end

    test "the expand/collapse-all control includes the Tasks Without Goals group",
         %{conn: conn, board: board, column: column} do
      goal = task_fixture(column, %{title: "Launch Goal", type: :goal})
      child = task_fixture(column, %{title: "Child Task", type: :work, parent_id: goal.id})
      standalone = task_fixture(column, %{title: "Standalone Task"})
      {:ok, _} = Tasks.archive_task(goal)
      {:ok, _} = Tasks.archive_task(child)
      {:ok, _} = Tasks.archive_task(standalone)

      {:ok, view, html} = live(conn, ~p"/boards/#{board}/archive")
      assert html =~ "Child Task"
      assert html =~ "Standalone Task"

      # Collapse-all hides BOTH the goal-group child and the no-goal standalone.
      collapsed = render_click(view, "toggle_all_goal_groups", %{})
      refute collapsed =~ "Child Task"
      refute collapsed =~ "Standalone Task"

      # Expand-all brings both back.
      expanded = render_click(view, "toggle_all_goal_groups", %{})
      assert expanded =~ "Child Task"
      assert expanded =~ "Standalone Task"
    end

    test "the control is shown and collapses a board with only ungrouped tasks",
         %{conn: conn, board: board, column: column} do
      task_fixture(column, %{title: "Standalone Task"}) |> Tasks.archive_task()

      {:ok, view, html} = live(conn, ~p"/boards/#{board}/archive")
      # The no_goal group is collapsible, so the control is shown.
      assert html =~ "data-archive-toggle-all-goals"

      collapsed = render_click(view, "toggle_all_goal_groups", %{})
      refute collapsed =~ "Standalone Task"
    end

    test "a goal whose own row is not archived renders a synthetic header with the violet background",
         %{conn: conn, board: board, column: column} do
      # The goal stays active on the board; only its child is archived. The goal
      # appears in the archive solely as a synthetic header (no archived goal row).
      goal = task_fixture(column, %{title: "Active goal", type: :goal})
      child = task_fixture(column, %{title: "Archived child", type: :work, parent_id: goal.id})
      {:ok, _} = Tasks.archive_task(child)

      {:ok, _view, html} = live(conn, ~p"/boards/#{board}/archive")

      # Synthetic header for the goal, carrying the soft-violet goal background.
      assert html =~ ~s(data-archive-goal-group-key="#{goal_group_key(goal)}")
      assert html =~ "background: var(--stride-violet-soft)"
      assert html =~ child.identifier
    end

    test "the Tasks Without Goals header uses the goal violet background for consistency",
         %{conn: conn, board: board, column: column} do
      standalone = task_fixture(column, %{title: "Lonely task", type: :work})
      {:ok, _} = Tasks.archive_task(standalone)

      {:ok, _view, html} = live(conn, ~p"/boards/#{board}/archive")

      assert html =~ "Tasks Without Goals"
      assert html =~ "background: var(--stride-violet-soft)"
    end

    test "collapses and expands a goal group when its chevron is toggled",
         %{conn: conn, board: board, column: column} do
      goal = task_fixture(column, %{title: "Launch flow", type: :goal})
      child = task_fixture(column, %{title: "Child of goal", type: :work, parent_id: goal.id})

      {:ok, _} = Tasks.archive_task(goal)
      {:ok, _} = Tasks.archive_task(child)

      {:ok, view, html} = live(conn, ~p"/boards/#{board}/archive")
      key = goal_group_key(goal)

      # Expanded by default: the child row is visible and the chevron points down.
      assert has_element?(view, archive_row_selector(child))
      assert html =~ "hero-chevron-down"

      # Collapsing hides the child row and flips the chevron to point right.
      html = toggle_goal_group(view, key)
      refute has_element?(view, archive_row_selector(child))
      assert html =~ "hero-chevron-right"

      # Expanding again brings the child row back.
      _html = toggle_goal_group(view, key)
      assert has_element?(view, archive_row_selector(child))
    end

    test "the Tasks Without Goals group toggles like a goal group",
         %{conn: conn, board: board, column: column} do
      standalone = task_fixture(column, %{title: "Lonely task", type: :work})
      {:ok, _} = Tasks.archive_task(standalone)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")
      key = no_goal_group_key()

      assert has_element?(view, archive_row_selector(standalone))

      html = toggle_goal_group(view, key)
      # The standalone row hides but the group header still renders.
      refute has_element?(view, archive_row_selector(standalone))
      assert html =~ "Tasks Without Goals"
    end

    test "renders goal rows with the violet background and non-goal rows on surface",
         %{conn: conn, board: board, column: column} do
      goal = task_fixture(column, %{title: "Violet goal", type: :goal})
      work = task_fixture(column, %{title: "Plain work", type: :work})
      defect = task_fixture(column, %{title: "A defect", type: :defect})

      {:ok, _} = Tasks.archive_task(goal)
      {:ok, _} = Tasks.archive_task(work)
      {:ok, _} = Tasks.archive_task(defect)

      {:ok, _view, html} = live(conn, ~p"/boards/#{board}/archive")

      # The goal row carries the board goal-card violet; non-goal rows keep surface.
      assert html =~ "background: var(--stride-violet-soft)"
      assert html =~ "background: var(--surface)"

      # All three archived rows render.
      assert html =~ goal.identifier
      assert html =~ work.identifier
      assert html =~ defect.identifier
    end
  end

  describe "targeted, debounced reload (D486)" do
    setup [:register_and_log_in_user, :create_board_with_column]

    # The archive list load is the one query with the board-scoped goal join.
    defp count_archive_loads(pid, fun) do
      ref = :counters.new(1, [])
      handler_id = "d486-lv-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        handler_id,
        [:kanban, :repo, :query],
        fn _event, _measurements, metadata, _config ->
          if self() == pid and is_binary(metadata[:query]) and
               metadata.query =~ "IN (SELECT id FROM columns WHERE board_id" do
            :counters.add(ref, 1, 1)
          end
        end,
        nil
      )

      try do
        fun.()
      after
        :telemetry.detach(handler_id)
      end

      :counters.get(ref, 1)
    end

    defp with_debounce(ms) do
      previous = Application.get_env(:kanban, :archive_reload_debounce_ms)
      Application.put_env(:kanban, :archive_reload_debounce_ms, ms)
      on_exit(fn -> Application.put_env(:kanban, :archive_reload_debounce_ms, previous) end)
    end

    test "the archive page renders identifiers, titles, assignees, goals and filter counts from the slim rows",
         %{conn: conn, board: board, column: column} do
      ada = user_fixture(%{name: "Ada Lovelace"})
      goal = task_fixture(column, %{title: "Launch Goal", type: :goal})

      child =
        task_fixture(column, %{title: "Slim child", parent_id: goal.id, assigned_to_id: ada.id})

      {:ok, _} = Tasks.archive_task(child, %{archive_reason: :completed})

      {:ok, _} =
        column
        |> task_fixture(%{title: "Dropped idea"})
        |> Tasks.archive_task(%{archive_reason: :wontdo, archive_note: "Out of scope for v2"})

      {:ok, view, html} = live(conn, ~p"/boards/#{board}/archive")

      assert html =~ "Out of scope for v2"
      assert has_element?(view, archive_row_selector(child))
      assert html =~ child.identifier
      assert html =~ "Slim child"
      assert html =~ "Ada Lovelace"
      assert html =~ goal.identifier
      assert html =~ "Launch Goal"
      assert has_element?(view, ~s([data-archive-goal-group-key="#{goal_group_key(goal)}"]))
    end

    test "a task update for a task that is neither archived nor in the list does not reload the archive",
         %{conn: conn, board: board, column: column} do
      archived = task_fixture(column, %{title: "Archived one"})
      {:ok, archived} = Tasks.archive_task(archived)
      unrelated = task_fixture(column, %{title: "Live board task"})

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")
      before = render(view)

      loads =
        count_archive_loads(view.pid, fn ->
          {:ok, _} = Tasks.update_task(unrelated, %{title: "Renamed live task"})
          render(view)
        end)

      assert loads == 0
      assert render(view) == before

      # The same path does reload for a listed task, so the 0 above is real.
      assert count_archive_loads(view.pid, fn ->
               {:ok, _} = Tasks.update_task(archived, %{title: "Archived renamed"})
               render(view)
             end) == 1

      assert render(view) =~ "Archived renamed"
    end

    test "a change to a listed row's goal reloads the archive",
         %{conn: conn, board: board, column: column} do
      goal = task_fixture(column, %{title: "Old goal name", type: :goal})
      child = task_fixture(column, %{title: "Child", parent_id: goal.id})
      {:ok, _} = Tasks.archive_task(child, %{archive_reason: :completed})

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")
      {:ok, _} = Tasks.update_task(goal, %{title: "New goal name"})

      assert render(view) =~ "New goal name"
    end

    test "archiving a task adds it and unarchiving or deleting one removes it",
         %{conn: conn, board: board, column: column} do
      first = task_fixture(column, %{title: "First archived"})
      second = task_fixture(column, %{title: "Second archived"})
      later = task_fixture(column, %{title: "Archived later"})
      {:ok, first} = Tasks.archive_task(first)
      {:ok, second} = Tasks.archive_task(second)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")
      refute render(view) =~ "Archived later"

      {:ok, _} = Tasks.archive_task(later)
      assert render(view) =~ "Archived later"

      {:ok, _} = Tasks.unarchive_task(first)
      refute has_element?(view, archive_row_selector(first))

      {:ok, _} = Tasks.delete_task(second, Kanban.AccountsFixtures.user_fixture())
      refute has_element?(view, archive_row_selector(second))
      assert render(view) =~ "Archived later"
    end

    test "a burst of task updates causes one reload",
         %{conn: conn, board: board, column: column} do
      # A debounce far longer than the test, flushed by hand: no sleeping.
      with_debounce(60_000)
      task = task_fixture(column, %{title: "Bursty"})
      {:ok, archived} = Tasks.archive_task(task)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      loads =
        count_archive_loads(view.pid, fn ->
          for _ <- 1..3, do: send(view.pid, {Kanban.Tasks, :task_updated, archived})
          render(view)
          # Nothing has reloaded yet: the burst waits for the debounce.
          assert count_archive_loads(view.pid, fn -> render(view) end) == 0
          assert :sys.get_state(view.pid).socket.assigns.reload_timer
          send(view.pid, :reload_archive)
          render(view)
        end)

      assert loads == 1
      refute :sys.get_state(view.pid).socket.assigns.reload_timer
    end

    test "filters, search and the collapse state survive a debounced reload",
         %{conn: conn, board: board, column: column} do
      with_debounce(60_000)
      goal = task_fixture(column, %{title: "Launch Goal", type: :goal})
      child = task_fixture(column, %{title: "Launch child", parent_id: goal.id})
      other = task_fixture(column, %{title: "Write docs"})
      {:ok, _} = Tasks.archive_task(goal)
      {:ok, child} = Tasks.archive_task(child)
      {:ok, _} = Tasks.archive_task(other)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")
      render_hook(view, "search_archive", %{"query" => "launch"})
      toggle_goal_group(view, goal_group_key(goal))
      refute has_element?(view, archive_row_selector(child))

      {:ok, _} = Tasks.update_task(child, %{title: "Launch child renamed"})
      send(view.pid, :reload_archive)
      html = render(view)

      assert html =~ "Launch Goal"
      refute html =~ "Write docs"
      # The goal group stays collapsed, so the renamed child is still hidden.
      refute has_element?(view, archive_row_selector(child))
      toggle_goal_group(view, goal_group_key(goal))
      assert render(view) =~ "Launch child renamed"
    end

    test "a pending reload after the board is deleted sends the viewer to the board list",
         %{conn: conn, board: board, column: column, user: user} do
      with_debounce(60_000)
      task = task_fixture(column, %{title: "Doomed"})
      {:ok, archived} = Tasks.archive_task(task)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")
      send(view.pid, {Kanban.Tasks, :task_updated, archived})
      {:ok, _} = Kanban.Boards.delete_board(board, user)
      send(view.pid, :reload_archive)

      assert_redirect(view, ~p"/boards")
    end

    test "a viewer removed from the board while a reload is pending is sent to the board list",
         %{conn: conn, user: user} do
      with_debounce(60_000)
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board, %{name: "Shared"})
      {:ok, _} = Kanban.Boards.add_user_to_board(board, user, :modify, owner)

      {:ok, archived} =
        column |> task_fixture(%{title: "Shared archived"}) |> Tasks.archive_task()

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")
      send(view.pid, {Kanban.Tasks, :task_updated, archived})
      {:ok, _} = Kanban.Boards.remove_user_from_board(board, user, owner)
      send(view.pid, :reload_archive)

      assert_redirect(view, ~p"/boards")
    end

    test "a member downgraded to read-only while the page is open cannot unarchive or delete",
         %{conn: conn, user: user} do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board, %{name: "Shared"})
      {:ok, _} = Kanban.Boards.add_user_to_board(board, user, :modify, owner)
      {:ok, archived} = column |> task_fixture(%{title: "Kept archived"}) |> Tasks.archive_task()

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")
      {:ok, _} = Kanban.Boards.update_user_access(board, user, :read_only, owner)

      assert render_click(view, "unarchive", %{"id" => archived.id}) =~
               "You do not have permission"

      assert render_click(view, "delete", %{"id" => archived.id}) =~
               "You do not have permission"

      assert Tasks.get_archived_task_for_board(archived.id, board.id)
    end

    test "a downgrade with no task event makes the row menu read-only",
         %{conn: conn, user: user} do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board, %{name: "Shared"})
      {:ok, _} = Kanban.Boards.add_user_to_board(board, user, :modify, owner)
      {:ok, archived} = column |> task_fixture(%{title: "Menu row"}) |> Tasks.archive_task()

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")
      render_click(view, "open_archive_menu", %{"id" => archived.id})
      assert has_element?(view, "[data-archive-menu-restore]")

      {:ok, _} = Kanban.Boards.update_user_access(board, user, :read_only, owner)
      render_click(view, "open_archive_menu", %{"id" => archived.id})

      assert has_element?(view, "[data-archive-menu-read-only]")
      refute has_element?(view, "[data-archive-menu-restore]")
      refute has_element?(view, "[data-archive-menu-delete]")
    end

    test "a viewer removed from the board with no reload pending is sent to the board list",
         %{conn: conn, user: user} do
      owner = user_fixture()
      board = board_fixture(owner)
      _column = column_fixture(board, %{name: "Shared"})
      {:ok, _} = Kanban.Boards.add_user_to_board(board, user, :modify, owner)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")
      {:ok, _} = Kanban.Boards.remove_user_from_board(board, user, owner)

      assert_redirect(view, ~p"/boards")
    end

    test "deleting a column removes its archived rows from an open archive",
         %{conn: conn, board: board, column: column, user: user} do
      doomed = column_fixture(board, %{name: "Doomed column"})
      {:ok, gone} = doomed |> task_fixture(%{title: "In doomed column"}) |> Tasks.archive_task()
      {:ok, kept} = column |> task_fixture(%{title: "In kept column"}) |> Tasks.archive_task()

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")
      assert has_element?(view, archive_row_selector(gone))

      {:ok, _} = Kanban.Columns.delete_column(doomed, user)

      refute has_element?(view, archive_row_selector(gone))
      assert has_element?(view, archive_row_selector(kept))
    end

    test "deleting a task from the archive reloads the acting view once",
         %{conn: conn, board: board, column: column} do
      {:ok, archived} = column |> task_fixture(%{title: "Delete me"}) |> Tasks.archive_task()
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      loads =
        count_archive_loads(view.pid, fn ->
          render_click(view, "delete", %{"id" => archived.id})
          render(view)
        end)

      assert loads == 1
      refute has_element?(view, archive_row_selector(archived))
    end

    test "archive old in one tab updates the other tab and the board page, reloading the acting tab once",
         %{conn: conn, board: board, column: column} do
      old = column |> task_fixture(%{title: "Old finished work"}) |> complete_task!(days_ago(45))

      {:ok, acting_tab, _} = live(conn, ~p"/boards/#{board}/archive")
      {:ok, other_tab, _} = live(conn, ~p"/boards/#{board}/archive")
      {:ok, board_view, board_html} = live(conn, ~p"/boards/#{board}")
      assert board_html =~ "Old finished work"

      loads =
        count_archive_loads(acting_tab.pid, fn ->
          render_click(acting_tab, "bulk_archive_old")
          render(acting_tab)
        end)

      assert loads == 1
      assert has_element?(acting_tab, archive_row_selector(old))
      assert has_element?(other_tab, archive_row_selector(old))
      refute render(board_view) =~ "Old finished work"
    end

    test "two archive tabs and the board page all follow a task being archived",
         %{conn: conn, board: board, column: column} do
      task = task_fixture(column, %{title: "Finished by an agent"})

      {:ok, first_tab, _} = live(conn, ~p"/boards/#{board}/archive")
      {:ok, second_tab, _} = live(conn, ~p"/boards/#{board}/archive")
      {:ok, board_view, board_html} = live(conn, ~p"/boards/#{board}")
      assert board_html =~ "Finished by an agent"

      {:ok, archived} = Tasks.archive_task(task, %{archive_reason: :completed})

      assert has_element?(first_tab, archive_row_selector(archived))
      assert has_element?(second_tab, archive_row_selector(archived))
      refute render(board_view) =~ "Finished by an agent"
    end
  end

  defp create_board_with_column(%{user: user}) do
    board = board_fixture(user)
    column = column_fixture(board, %{name: "Test Column"})
    %{board: board, column: column}
  end

  defp goal_group_key(goal), do: "goal:#{goal.id}"

  defp no_goal_group_key, do: "no_goal"

  # Match the row element itself rather than `html =~ task.identifier`.
  # Identifiers are per-board `max + 1`, so the first work task in a fresh board
  # is always the two-character string "W1" — and the sidebar's log-out link
  # carries a random 56-char CSRF token (`data-csrf=`) that contains "W1" about
  # 0.7% of the time. A raw substring refute therefore failed at random, roughly
  # one CI run in 150, even though the row was correctly hidden. This also keeps
  # "W1" from matching a "W10" row.
  defp archive_row_selector(task),
    do: ~s([data-archive-row][data-archive-row-id="#{task.id}"])

  defp toggle_goal_group(view, key) do
    view
    |> element(~s([data-archive-goal-group-toggle][phx-value-group_key="#{key}"]))
    |> render_click()
  end

  defp complete_task!(task, completed_at) do
    Kanban.Tasks.Task
    |> where([t], t.id == ^task.id)
    |> Kanban.Repo.update_all(set: [status: :completed, completed_at: completed_at])

    Kanban.Tasks.get_task!(task.id)
  end

  defp days_ago(days) do
    DateTime.utc_now()
    |> DateTime.truncate(:second)
    |> DateTime.add(-days * 86_400, :second)
  end

  # Creates an archived task with a specific archived_at timestamp (and any
  # extra archive attrs), used by the date-range filter tests.
  defp archive_on(column, title, %DateTime{} = archived_at, extra \\ %{}) do
    {:ok, task} =
      column
      |> task_fixture(%{title: title})
      |> Tasks.update_task(Map.merge(%{archived_at: archived_at}, extra))

    task
  end

  describe "bulk archive button" do
    setup [:register_and_log_in_user, :create_board_with_column]

    test "renders the bulk archive button for owners", %{conn: conn, board: board} do
      {:ok, _index_live, html} = live(conn, ~p"/boards/#{board}/archive")

      assert html =~ "data-archive-bulk-old"
      assert html =~ "Archive old"
      assert html =~ "Archive all completed tasks older than 30 days?"
    end

    test "does not render the bulk archive button for read-only users", %{
      conn: conn,
      user: user
    } do
      owner = user_fixture()
      board = board_fixture(owner)
      _column = column_fixture(board, %{name: "Test Column"})
      Kanban.Boards.add_user_to_board(board, user, :read_only, owner)

      {:ok, _index_live, html} = live(conn, ~p"/boards/#{board}/archive")

      refute html =~ "data-archive-bulk-old"
    end

    test "bulk_archive_old archives matching tasks and refreshes the list",
         %{conn: conn, board: board, column: column} do
      old_task =
        column
        |> task_fixture(%{title: "Old Done Task"})
        |> complete_task!(days_ago(45))

      recent_task =
        column
        |> task_fixture(%{title: "Recent Done Task"})
        |> complete_task!(days_ago(5))

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      html = render_click(index_live, "bulk_archive_old")

      assert html =~ "Archived 1 completed task older than 30 days."
      assert html =~ "Old Done Task"

      assert Kanban.Tasks.get_task!(old_task.id).archived_at != nil
      assert Kanban.Tasks.get_task!(recent_task.id).archived_at == nil
    end

    test "bulk_archive_old flashes the pluralized count when several tasks match",
         %{conn: conn, board: board, column: column} do
      column
      |> task_fixture(%{title: "Old Done One"})
      |> complete_task!(days_ago(45))

      column
      |> task_fixture(%{title: "Old Done Two"})
      |> complete_task!(days_ago(50))

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      html = render_click(index_live, "bulk_archive_old")

      assert html =~ "Archived 2 completed tasks older than 30 days."
    end

    test "bulk_archive_old flashes the zero-count message when no tasks match",
         %{conn: conn, board: board, column: column} do
      _recent =
        column
        |> task_fixture(%{title: "Recent Done Task"})
        |> complete_task!(days_ago(5))

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      html = render_click(index_live, "bulk_archive_old")

      assert html =~ "No completed tasks older than 30 days were found."
    end

    test "read-only user pushing bulk_archive_old gets a permission error", %{
      conn: conn,
      user: user
    } do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board, %{name: "Test Column"})
      Kanban.Boards.add_user_to_board(board, user, :read_only, owner)

      old_task =
        column
        |> task_fixture(%{title: "Old Done Task"})
        |> complete_task!(days_ago(45))

      {:ok, index_live, _html} = live(conn, ~p"/boards/#{board}/archive")

      html = render_click(index_live, "bulk_archive_old")

      assert html =~ "You do not have permission to archive tasks on this board"
      assert Kanban.Tasks.get_task!(old_task.id).archived_at == nil
    end
  end

  describe "on a board under a legal hold" do
    setup [:register_and_log_in_user, :create_board_with_column]

    @sentence "Deleting is turned off on this board by your Organization."
    @refusal "This can&#39;t be deleted: deleting is turned off on this board by your Organization."

    defp archived(column, title) do
      {:ok, task} = column |> task_fixture(%{title: title}) |> Tasks.archive_task()
      task
    end

    defp open_menu(view, task), do: render_click(view, "open_archive_menu", %{"id" => task.id})

    test "rows show On hold and Delete forever is disabled with the sentence; Restore stays",
         %{conn: conn, user: user, board: board, column: column} do
      task = archived(column, "Held work")
      %{hold: hold} = held_board_fixture(board, user)

      {:ok, view, html} = live(conn, ~p"/boards/#{board}/archive")

      assert has_element?(view, "#archive-hold-notice", @sentence)
      refute html =~ hold.matter_name

      assert has_element?(
               view,
               archive_row_selector(task) <> ~s( [data-archive-row-state="on_hold"]),
               "On hold"
             )

      open_menu(view, task)
      assert has_element?(view, "[data-archive-menu-delete-held] button[disabled]")
      assert has_element?(view, "[data-archive-menu-delete-held]", @sentence)
      refute has_element?(view, "[data-archive-menu-delete]")
      assert has_element?(view, "[data-archive-menu-restore]")
      assert has_element?(view, "[data-archive-bulk-old]")
    end

    test "Archive old (30d+) still archives an old completed task",
         %{conn: conn, user: user, board: board, column: column} do
      old_task =
        column
        |> task_fixture(%{title: "Old held work"})
        |> complete_task!(days_ago(45))

      held_board_fixture(board, user)
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      html = render_click(view, "bulk_archive_old")

      assert html =~ "Archived 1 completed task older than 30 days."
      refute html =~ @refusal
      assert Kanban.Tasks.get_task!(old_task.id).archived_at != nil
    end

    test "a forced delete is refused with the refusal flash and the row is kept",
         %{conn: conn, user: user, board: board, column: column} do
      task = archived(column, "Held work")
      held_board_fixture(board, user)
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      assert render_click(view, "delete", %{"id" => task.id}) =~ @refusal
      assert Tasks.get_task!(task.id).archived_at
      assert has_element?(view, archive_row_selector(task))
    end

    test "a hold placed after the page loaded refuses the delete and marks the rows On hold",
         %{conn: conn, user: user, board: board, column: column} do
      task = archived(column, "Held work")
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")
      refute has_element?(view, ~s([data-archive-row-state="on_hold"]))

      held_board_fixture(board, user)

      assert render_click(view, "delete", %{"id" => task.id}) =~ @refusal
      assert Tasks.get_task!(task.id)
      assert has_element?(view, archive_row_selector(task) <> ~s( [data-archive-row-state]))
      assert has_element?(view, "#archive-hold-notice")
    end

    test "restoring still works on a held board",
         %{conn: conn, user: user, board: board, column: column} do
      task = archived(column, "Held work")
      held_board_fixture(board, user)
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      assert render_click(view, "unarchive", %{"id" => task.id}) =~ "Task unarchived successfully"
      assert Tasks.get_task!(task.id).archived_at == nil
    end

    test "a board with no hold shows no On hold state and keeps Delete forever",
         %{conn: conn, board: board, column: column} do
      task = archived(column, "Free work")
      {:ok, view, html} = live(conn, ~p"/boards/#{board}/archive")

      refute html =~ @sentence
      refute has_element?(view, ~s([data-archive-row-state]))
      open_menu(view, task)
      assert has_element?(view, "[data-archive-menu-delete]")
    end
  end

  describe "retention (W2872)" do
    setup [:register_and_log_in_user, :create_board_with_column]

    setup do
      Kanban.RetentionFixtures.put_site_archived_days(nil)
      :ok
    end

    defp into_organization(board, choice, days, opts \\ []) do
      organization = Kanban.OrganizationsFixtures.organization_fixture()
      Kanban.RetentionFixtures.archived_retention_fixture(organization, choice, days, opts)
      workspace = Kanban.WorkspacesFixtures.org_workspace_fixture(organization)

      Kanban.Boards.Board
      |> where([b], b.id == ^board.id)
      |> Kanban.Repo.update_all(set: [workspace_id: workspace.id])

      organization
    end

    test "the header says how long archived tasks are kept", %{conn: conn, board: board} do
      into_organization(board, :days, 30)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      assert view |> element("[data-archive-retention-period]") |> render() =~
               "Archived tasks are deleted 30 days after they are archived."

      refute has_element?(view, "[data-archive-retention-pending]")
    end

    test "a board kept forever says so in the header", %{conn: conn, board: board} do
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      assert view |> element("[data-archive-retention-period]") |> render() =~
               "Archived tasks on this board are kept forever."
    end

    test "a pending change adds the From date line", %{conn: conn, board: board} do
      effective_at = :second |> DateTime.utc_now() |> DateTime.add(5 * 86_400, :second)
      into_organization(board, :days, 365, pending: {:days, 90}, effective_at: effective_at)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      assert view |> element("[data-archive-retention-period]") |> render() =~
               "deleted 365 days after"

      assert view |> element("[data-archive-retention-pending]") |> render() =~
               "From #{KanbanWeb.LocalTime.format(effective_at, :date)}, archived tasks will be deleted 90 days after they are archived."
    end

    test "each row shows its state", %{conn: conn, board: board, column: column} do
      into_organization(board, :days, 30)
      plain = archive_on(column, "Plain", days_ago(3))

      {:ok, goal} =
        column
        |> task_fixture(%{title: "Goal", type: :goal})
        |> Tasks.update_task(%{archived_at: days_ago(3)})

      _open_child = task_fixture(column, %{title: "Open child", parent_id: goal.id})
      needed = archive_on(column, "Needed", days_ago(3))

      {:ok, _} =
        column
        |> task_fixture(%{title: "Dependent"})
        |> Tasks.update_task(%{dependencies: [needed.identifier]})

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      deleted_after =
        plain.archived_at
        |> DateTime.add(30 * 86_400, :second)
        |> KanbanWeb.LocalTime.format(:short_date)

      assert view
             |> element(
               ~s(#{archive_row_selector(plain)} [data-archive-row-retention="deleted_after"])
             )
             |> render() =~
               "Deleted on or after #{deleted_after}"

      assert view
             |> element(
               ~s([data-archive-row-id="#{goal.id}"] [data-archive-row-retention="kept_goal"])
             )
             |> render() =~
               "Kept while a task in this goal is open"

      assert view
             |> element(
               ~s(#{archive_row_selector(needed)} [data-archive-row-retention="kept_dependency"])
             )
             |> render() =~
               "Kept while another task depends on it"
    end

    test "a read-only member sees the period and row states but no archive actions",
         %{conn: conn, user: user} do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board, %{name: "Test Column"})
      Kanban.Boards.add_user_to_board(board, user, :read_only, owner)
      into_organization(board, :days, 30)
      task = archive_on(column, "Read only row", days_ago(3))

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      assert view |> element("[data-archive-retention-period]") |> render() =~
               "deleted 30 days after"

      assert has_element?(
               view,
               ~s(#{archive_row_selector(task)} [data-archive-row-retention="deleted_after"])
             )

      refute has_element?(view, "[data-archive-bulk-old]")
      render_click(view, "open_archive_menu", %{"id" => task.id})
      refute has_element?(view, "[data-archive-menu-restore]")
      refute has_element?(view, "[data-archive-menu-delete]")
    end

    test "rows on a board kept forever say Kept forever", %{
      conn: conn,
      board: board,
      column: column
    } do
      task = archive_on(column, "Kept", days_ago(400))

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      assert view
             |> element(
               ~s(#{archive_row_selector(task)} [data-archive-row-retention="kept_forever"])
             )
             |> render() =~
               "Kept forever"
    end

    test "deletion dates are in the reader's locale with the year", %{
      conn: conn,
      board: board,
      column: column
    } do
      Kanban.RetentionFixtures.put_site_archived_days(3650)
      task = archive_on(column, "Long kept", days_ago(1))
      deleted_at = DateTime.add(task.archived_at, 3650 * 86_400, :second)

      {:ok, view, _html} =
        conn
        |> Plug.Test.init_test_session(%{"locale" => "fr"})
        |> live(~p"/boards/#{board}/archive")

      expected =
        Gettext.with_locale(KanbanWeb.Gettext, "fr", fn ->
          KanbanWeb.LocalTime.format(deleted_at, :short_date)
        end)

      html =
        view
        |> element(~s(#{archive_row_selector(task)} [data-archive-row-retention]))
        |> render()

      assert html =~ expected
      assert html =~ Integer.to_string(deleted_at.year)
      refute html =~ "Deleted on"
    end

    test "Archive old (30d+) confirmation carries the period sentence on a board with a period",
         %{conn: conn, board: board} do
      into_organization(board, :days, 45)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      assert has_element?(
               view,
               ~s([data-archive-bulk-old][data-confirm="Archive all completed tasks older than 30 days? Archived tasks are deleted 45 days after they are archived."])
             )
    end

    test "no period sentence on a board kept forever", %{conn: conn, board: board} do
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")

      assert has_element?(
               view,
               ~s([data-archive-bulk-old][data-confirm="Archive all completed tasks older than 30 days?"])
             )
    end

    test "a row archived after the page loaded shows its state after the archive broadcast",
         %{conn: conn, board: board, column: column} do
      into_organization(board, :days, 30)
      task = task_fixture(column, %{title: "Archived later"})

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/archive")
      refute has_element?(view, archive_row_selector(task))

      {:ok, archived} = Tasks.archive_task(task)
      _ = render(view)

      expected =
        archived.archived_at
        |> DateTime.add(30 * 86_400, :second)
        |> KanbanWeb.LocalTime.format(:short_date)

      assert view
             |> element(
               ~s(#{archive_row_selector(task)} [data-archive-row-retention="deleted_after"])
             )
             |> render() =~
               "Deleted on or after #{expected}"
    end
  end
end
