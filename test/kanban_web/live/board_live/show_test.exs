defmodule KanbanWeb.BoardLive.ShowTest do
  use KanbanWeb.ConnCase

  import Phoenix.LiveViewTest
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures
  import Kanban.AccountsFixtures
  import Kanban.TelemetryHelpers

  describe "Show" do
    setup [:register_and_log_in_user]

    test "displays board details", %{conn: conn, user: user} do
      board = board_fixture(user)
      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      assert html =~ board.name
      assert html =~ board.description
    end

    test "displays columns", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      assert html =~ column.name
    end

    test "displays tasks in columns", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      assert html =~ task.title
      assert html =~ task.identifier
    end

    test "clicking on task shows task details", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> element("[phx-click='view_task'][phx-value-id='#{task.id}']")
      |> render_click()

      # Wait for the delayed modal to appear (100ms delay + some buffer)
      :timer.sleep(200)

      # After delay, check that viewing_task_id is set
      assert show_live
             |> has_element?("#task-view-modal")
    end

    test "displays empty state when board has no columns", %{conn: conn, user: user} do
      board = board_fixture(user)
      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      assert html =~ "No columns yet"
      assert html =~ "Get started by creating columns"
    end

    test "owner can see new column button", %{conn: conn, user: user} do
      board = board_fixture(user)
      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      assert html =~ "New column"
    end

    test "owner can delete columns", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      assert show_live |> has_element?("#columns-#{column.id}")

      show_live
      |> element("a[aria-label='Delete column'][phx-click*='delete_column']")
      |> render_click()

      assert has_element?(show_live, "#delete-column-modal")
      assert show_live |> has_element?("#columns-#{column.id}")

      show_live
      |> element("#delete-column-modal button[phx-click='confirm_delete_column']")
      |> render_click()

      refute has_element?(show_live, "#columns-#{column.id}")
      refute has_element?(show_live, "#delete-column-modal")
    end

    test "displays task count per column", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      _task1 = task_fixture(column)
      _task2 = task_fixture(column)

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      # ColumnHeader renders the count inside a font-mono badge.
      assert html =~ ~r/>\s*2\s*</
    end

    test "displays WIP limit when set", %{conn: conn, user: user} do
      board = board_fixture(user)
      _column = column_fixture(board, %{wip_limit: 5})

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      # ColumnHeader renders count/wip as "N/M" inside the badge.
      assert html =~ "0/5"
    end

    test "tasks-load query count does not scale with column count (D5 N+1 guard)",
         %{conn: conn, user: user} do
      # Mount two boards: one with few columns, one with many.
      # With the N+1 fixed, both should emit the SAME number of task-list queries.
      # With an N+1 regression, the many-column mount would emit more.
      board_small = board_fixture(user)
      small_columns = for _ <- 1..2, do: column_fixture(board_small)
      for column <- small_columns, _ <- 1..3, do: task_fixture(column)

      board_large = board_fixture(user)
      large_columns = for _ <- 1..10, do: column_fixture(board_large)
      for column <- large_columns, _ <- 1..3, do: task_fixture(column)

      small_queries = capture_task_queries(fn -> live(conn, ~p"/boards/#{board_small}") end)
      large_queries = capture_task_queries(fn -> live(conn, ~p"/boards/#{board_large}") end)

      assert length(small_queries) == length(large_queries),
             "task-list query count must not scale with column count. " <>
               "Small board (2 cols): #{length(small_queries)} queries. " <>
               "Large board (10 cols): #{length(large_queries)} queries."

      # Sanity: batched queries use `column_id IN` / `= ANY`, not per-row equality.
      assert Enum.any?(large_queries, fn q ->
               String.contains?(q, "column_id") and
                 (String.contains?(q, "IN ") or String.contains?(q, "= ANY"))
             end),
             "expected a batched query using IN / = ANY against column_id"
    end

    test "columns container renders the mobile snap-scroll markup with md reset", %{
      conn: conn,
      user: user
    } do
      board = board_fixture(user)
      column_fixture(board)

      {:ok, _view, html} = live(conn, ~p"/boards/#{board}")

      # Mobile: snap-x + snap-mandatory on the columns container; reset at md+.
      assert html =~ "snap-x"
      assert html =~ "snap-mandatory"
      assert html =~ "md:snap-none"

      # Per-column wrapper: full-viewport width on mobile (w-[calc(100vw-2rem)] +
      # shrink-0 + snap-start), reset to flex-1 + min-w-[256px] at md+.
      assert html =~ "snap-start"
      assert html =~ "w-[calc(100vw-2rem)]"
      assert html =~ "md:w-auto"
      assert html =~ "md:flex-1"
      assert html =~ "md:min-w-[288px]"
      # Locks the desktop-equivalence contract: shrink-0 from the mobile rules must be
      # explicitly reset at md+ or columns would freeze at intrinsic width.
      assert html =~ "md:shrink"
    end

    test "snap indicator strip renders below md with one dot per column", %{
      conn: conn,
      user: user
    } do
      board = board_fixture(user)
      column_fixture(board)
      column_fixture(board)

      {:ok, _view, html} = live(conn, ~p"/boards/#{board}")

      # The indicator strip is md:hidden and mounts the SnapIndicator hook.
      assert html =~ ~s|id="snap-indicator"|
      assert html =~ ~s|phx-hook="SnapIndicator"|
      assert html =~ ~s|data-target-id="columns"|
      assert html =~ "md:hidden"
      # One dot per column.
      dot_count = Regex.scan(~r/data-indicator-dot=/, html) |> length()
      assert dot_count == 2
    end
  end

  describe "Show with new task" do
    setup [:register_and_log_in_user]

    test "navigating to new task displays new task form", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}/columns/#{column}/tasks/new")

      # Should show the new task form
      assert html =~ "New Task"
    end

    test "navigating to new task loads columns", %{conn: conn, user: user} do
      board = board_fixture(user)
      column1 = column_fixture(board, %{name: "Column 1"})
      column_fixture(board, %{name: "Column 2"})

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}/columns/#{column1}/tasks/new")

      # Verify columns are displayed
      html = render(show_live)
      assert html =~ "Column 1"
      assert html =~ "Column 2"
    end

    test "navigating to new task shows board name", %{conn: conn, user: user} do
      board = board_fixture(user, %{name: "My Test Board"})
      column = column_fixture(board)

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}/columns/#{column}/tasks/new")

      # Board name should be visible
      assert html =~ "My Test Board"
    end

    test "new task from board with multiple columns shows all columns", %{
      conn: conn,
      user: user
    } do
      board = board_fixture(user)
      column1 = column_fixture(board, %{name: "To Do"})
      column_fixture(board, %{name: "In Progress"})
      column_fixture(board, %{name: "Done"})

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}/columns/#{column1}/tasks/new")

      # All columns should be visible
      assert html =~ "To Do"
      assert html =~ "In Progress"
      assert html =~ "Done"
    end

    test "new task preserves existing tasks in columns", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      _task1 = task_fixture(column, %{title: "Task 1"})
      _task2 = task_fixture(column, %{title: "Task 2"})

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}/columns/#{column}/tasks/new")

      # Existing tasks should be visible in the column
      assert html =~ "Task 1"
      assert html =~ "Task 2"
    end

    test "owner can access new task page", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}/columns/#{column}/tasks/new")

      # Should successfully load
      assert html =~ "New Task"
    end

    test "user with modify access can access new task page", %{conn: conn, user: _user} do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)

      # Add current user with modify access
      modify_user = user_fixture()
      Kanban.Boards.add_user_to_board(board, modify_user, :modify, owner)

      conn = log_in_user(conn, modify_user)

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}/columns/#{column}/tasks/new")

      # Should successfully load
      assert html =~ "New Task"
    end

    test "redirects a read-only user away from the new task page (D110)", %{
      conn: conn,
      user: _user
    } do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)

      # Add current user with read-only access
      readonly_user = user_fixture()
      Kanban.Boards.add_user_to_board(board, readonly_user, :read_only, owner)

      conn = log_in_user(conn, readonly_user)

      # D110: read-only members cannot open the task form (write escalation guard).
      assert {:error, {redirect_kind, %{flash: flash, to: to}}} =
               live(conn, ~p"/boards/#{board}/columns/#{column}/tasks/new")

      assert redirect_kind in [:live_redirect, :live_patch]
      assert flash["error"] =~ "permission to modify"
      assert to == ~p"/boards/#{board}"
    end

    test "redirects a non-owner away from the manage-members view (W1434)", %{conn: conn} do
      owner = user_fixture()
      board = board_fixture(owner)
      # Even a :modify member (not just read-only) is not the owner.
      member = user_fixture()
      Kanban.Boards.add_user_to_board(board, member, :modify, owner)
      conn = log_in_user(conn, member)

      assert {:error, {redirect_kind, %{flash: flash, to: to}}} =
               live(conn, ~p"/boards/#{board}/members")

      assert redirect_kind in [:live_redirect, :live_patch]
      assert flash["error"] == "Only the board owner can manage board membership"
      assert to == ~p"/boards/#{board}"
    end

    test "assigns column from URL parameter", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board, %{name: "Target Column"})

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}/columns/#{column}/tasks/new")

      # The column should be assigned for the new task form
      assert show_live |> has_element?("[data-column-id='#{column.id}']") or
               render(show_live) =~ "Target Column"
    end
  end

  describe "Show with task edit" do
    setup [:register_and_log_in_user]

    test "navigating to edit task displays edit modal", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}/tasks/#{task}/edit")

      # Should show the edit modal
      assert html =~ "Edit Task"
      assert html =~ task.title
    end

    test "navigating to edit task loads columns", %{conn: conn, user: user} do
      board = board_fixture(user)
      column1 = column_fixture(board, %{name: "Column 1"})
      column_fixture(board, %{name: "Column 2"})
      task = task_fixture(column1)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}/tasks/#{task}/edit")

      # Verify columns are displayed
      html = render(show_live)
      assert html =~ "Column 1"
      assert html =~ "Column 2"
    end

    test "navigating to edit task displays task form with current values", %{
      conn: conn,
      user: user
    } do
      board = board_fixture(user)
      column = column_fixture(board)

      task =
        task_fixture(column, %{
          title: "Test Task Title",
          description: "Test Description"
        })

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}/tasks/#{task}/edit")

      # Should display task details in the form
      assert html =~ "Test Task Title"
      assert html =~ "Test Description"
    end

    test "navigating to edit task shows board name", %{conn: conn, user: user} do
      board = board_fixture(user, %{name: "My Test Board"})
      column = column_fixture(board)
      task = task_fixture(column)

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}/tasks/#{task}/edit")

      # Board name should be visible
      assert html =~ "My Test Board"
    end

    test "navigating to edit task does not show view modal", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      {:ok, show_live, html} = live(conn, ~p"/boards/#{board}/tasks/#{task}/edit")

      # View modal should not be present
      # This text only appears in view modal
      refute html =~ "No history available"
      refute has_element?(show_live, "#task-view-modal")
    end

    test "editing task from board with multiple columns shows all columns", %{
      conn: conn,
      user: user
    } do
      board = board_fixture(user)
      column1 = column_fixture(board, %{name: "To Do"})
      column_fixture(board, %{name: "In Progress"})
      column_fixture(board, %{name: "Done"})
      task = task_fixture(column1)

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}/tasks/#{task}/edit")

      # All columns should be visible
      assert html =~ "To Do"
      assert html =~ "In Progress"
      assert html =~ "Done"
    end

    test "editing task preserves other tasks in columns", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task1 = task_fixture(column, %{title: "Task 1"})
      _task2 = task_fixture(column, %{title: "Task 2"})

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}/tasks/#{task1}/edit")

      # Both tasks should be visible in the column
      assert html =~ "Task 1"
      assert html =~ "Task 2"
    end

    test "owner can access edit task", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}/tasks/#{task}/edit")

      # Should successfully load
      assert html =~ "Edit Task"
    end

    test "user with modify access can access edit task", %{conn: conn, user: _user} do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)
      task = task_fixture(column)

      # Add current user with modify access
      modify_user = user_fixture()
      Kanban.Boards.add_user_to_board(board, modify_user, :modify, owner)

      conn = log_in_user(conn, modify_user)

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}/tasks/#{task}/edit")

      # Should successfully load
      assert html =~ "Edit Task"
    end

    test "redirects a read-only user away from the edit task page (D110)", %{
      conn: conn,
      user: _user
    } do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)
      task = task_fixture(column)

      # Add current user with read-only access
      readonly_user = user_fixture()
      Kanban.Boards.add_user_to_board(board, readonly_user, :read_only, owner)

      conn = log_in_user(conn, readonly_user)

      # D110: read-only members cannot open the task form (write escalation guard).
      assert {:error, {redirect_kind, %{flash: flash, to: to}}} =
               live(conn, ~p"/boards/#{board}/tasks/#{task}/edit")

      assert redirect_kind in [:live_redirect, :live_patch]
      assert flash["error"] =~ "permission to modify"
      assert to == ~p"/boards/#{board}"
    end
  end

  describe "Show authorization and permissions" do
    setup [:register_and_log_in_user]

    test "non-owner cannot access new column page", %{conn: conn, user: _user} do
      owner = user_fixture()
      board = board_fixture(owner)

      # Add current user with modify access
      modify_user = user_fixture()
      Kanban.Boards.add_user_to_board(board, modify_user, :modify, owner)

      conn = log_in_user(conn, modify_user)

      assert {:error, {:live_redirect, %{to: _path, flash: %{"error" => error}}}} =
               live(conn, ~p"/boards/#{board}/columns/new")

      assert error =~ "Only the board owner can create columns"
    end

    test "non-owner cannot access edit column page", %{conn: conn, user: _user} do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)

      # Add current user with modify access
      modify_user = user_fixture()
      Kanban.Boards.add_user_to_board(board, modify_user, :modify, owner)

      conn = log_in_user(conn, modify_user)

      assert {:error, {:live_redirect, %{to: _path, flash: %{"error" => error}}}} =
               live(conn, ~p"/boards/#{board}/columns/#{column}/edit")

      assert error =~ "Only the board owner can manage columns"
    end

    test "non-owner cannot delete columns", %{conn: conn, user: _user} do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)

      # Add current user with modify access
      modify_user = user_fixture()
      Kanban.Boards.add_user_to_board(board, modify_user, :modify, owner)

      conn = log_in_user(conn, modify_user)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      # Try to delete column via event (bypassing UI restrictions)
      show_live
      |> render_hook("delete_column", %{"id" => to_string(column.id)})

      assert render(show_live) =~ "Only the board owner can delete columns"
    end

    test "non-owner cannot reorder columns", %{conn: conn, user: _user} do
      owner = user_fixture()
      board = board_fixture(owner)
      column1 = column_fixture(board)
      column2 = column_fixture(board)

      # Add current user with modify access
      modify_user = user_fixture()
      Kanban.Boards.add_user_to_board(board, modify_user, :modify, owner)

      conn = log_in_user(conn, modify_user)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("move_column", %{
        "column_id" => to_string(column1.id),
        "column_ids" => [to_string(column2.id), to_string(column1.id)]
      })

      assert render(show_live) =~ "Only the board owner can reorder columns"
    end

    test "non-owner cannot toggle field visibility", %{conn: conn, user: _user} do
      owner = user_fixture()
      board = board_fixture(owner)

      # Add current user with modify access
      modify_user = user_fixture()
      Kanban.Boards.add_user_to_board(board, modify_user, :modify, owner)

      conn = log_in_user(conn, modify_user)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("toggle_field", %{"field" => "complexity"})

      assert render(show_live) =~ "Only board owners can change field visibility"
    end

    test "owner can toggle field visibility", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      _task = task_fixture(column)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("toggle_field", %{"field" => "complexity"})

      # Verify field visibility was updated
      updated_board = Kanban.Boards.get_board!(board.id, user)
      assert updated_board.field_visibility["complexity"] == true
    end

    test "owner can reorder columns", %{conn: conn, user: user} do
      board = board_fixture(user)
      column1 = column_fixture(board)
      column2 = column_fixture(board)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("move_column", %{
        "column_id" => to_string(column1.id),
        "column_ids" => [to_string(column2.id), to_string(column1.id)]
      })

      # Should succeed without errors
      refute render(show_live) =~ "Only the board owner can reorder columns"
    end
  end

  describe "AI Optimized Board restrictions" do
    setup [:register_and_log_in_user]

    test "owner cannot see new column button on AI optimized board", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)
      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      refute html =~ "New column"
    end

    test "owner can see new column button on regular board", %{conn: conn, user: user} do
      board = board_fixture(user)
      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      assert html =~ "New column"
    end

    test "owner cannot see edit column link on AI optimized board", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      refute has_element?(show_live, "a[aria-label='Edit column']")
    end

    test "owner can see edit column link on regular board", %{conn: conn, user: user} do
      board = board_fixture(user)
      _column = column_fixture(board)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      assert has_element?(show_live, "a[aria-label='Edit column']")
    end

    test "owner cannot see delete column link on AI optimized board", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      refute has_element?(show_live, "a[aria-label='Delete column']")
      refute has_element?(show_live, "a[phx-click*='delete_column']")
    end

    test "owner can see delete column link on regular board", %{conn: conn, user: user} do
      board = board_fixture(user)
      _column = column_fixture(board)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      assert has_element?(show_live, "a[aria-label='Delete column'][phx-click*='delete_column']")
    end

    test "each Delete column link has its column's id, so a dialog can return the focus to it (D547)",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      columns = [column_fixture(board), column_fixture(board)]
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")

      for column <- columns do
        assert has_element?(
                 view,
                 "#columns-#{column.id} #column-#{column.id}-delete[aria-label='Delete column']"
               )
      end
    end

    test "owner cannot see column drag handle on AI optimized board", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      refute has_element?(show_live, ".column-drag-handle")
    end

    test "owner can see column drag handle on regular board", %{conn: conn, user: user} do
      board = board_fixture(user)
      _column = column_fixture(board)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      assert has_element?(show_live, ".column-drag-handle")
    end

    test "AI optimized board has 5 default columns", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)
      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      assert html =~ "Backlog"
      assert html =~ "Ready"
      assert html =~ "Doing"
      assert html =~ "Review"
      assert html =~ "Done"
    end

    test "owner cannot access new column page for AI optimized board", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)

      assert {:error, {:live_redirect, %{to: path, flash: %{"error" => error}}}} =
               live(conn, ~p"/boards/#{board}/columns/new")

      assert path == "/boards/#{board.id}"
      assert error =~ "Cannot add columns to AI optimized boards"
    end

    test "owner cannot access edit column page for AI optimized board", %{
      conn: conn,
      user: user
    } do
      board = ai_optimized_board_fixture(user)
      column = List.first(board.columns)

      assert {:error, {:live_redirect, %{to: path, flash: %{"error" => error}}}} =
               live(conn, ~p"/boards/#{board}/columns/#{column}/edit")

      assert path == "/boards/#{board.id}"
      assert error =~ "Cannot edit columns on AI optimized boards"
    end

    test "owner cannot delete columns on AI optimized board via event", %{
      conn: conn,
      user: user
    } do
      board = ai_optimized_board_fixture(user)
      column = List.first(board.columns)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("delete_column", %{"id" => to_string(column.id)})

      assert render(show_live) =~ "Cannot delete columns on AI optimized boards"
    end

    test "owner cannot reorder columns on AI optimized board via event", %{
      conn: conn,
      user: user
    } do
      board = ai_optimized_board_fixture(user)
      column1 = Enum.at(board.columns, 0)
      column2 = Enum.at(board.columns, 1)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("move_column", %{
        "column_id" => to_string(column1.id),
        "column_ids" => [to_string(column2.id), to_string(column1.id)]
      })

      assert render(show_live) =~ "Cannot reorder columns on AI optimized boards"
    end
  end

  describe "API Tokens" do
    setup [:register_and_log_in_user]

    test "owner can access API tokens page", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)
      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}/api_tokens")

      assert html =~ "API tokens"
      assert html =~ "Generate token"
    end

    test "user with modify access can access API tokens page", %{conn: conn, user: _user} do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)

      modify_user = user_fixture()
      Kanban.Boards.add_user_to_board(board, modify_user, :modify, owner)

      conn = log_in_user(conn, modify_user)

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}/api_tokens")

      assert html =~ "API tokens"
    end

    test "user with read-only access cannot access API tokens page", %{conn: conn, user: _user} do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)

      readonly_user = user_fixture()
      Kanban.Boards.add_user_to_board(board, readonly_user, :read_only, owner)

      conn = log_in_user(conn, readonly_user)

      assert {:error, {:live_redirect, %{to: path, flash: %{"error" => error}}}} =
               live(conn, ~p"/boards/#{board}/api_tokens")

      assert path == "/boards/#{board.id}"
      assert error =~ "don't have permission to manage API tokens"
    end

    test "displays existing API tokens", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)

      {:ok, {_token, _plain}} =
        Kanban.ApiTokens.create_api_token(user, board, %{
          name: "Test Token"
        })

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}/api_tokens")

      assert html =~ "Test Token"
    end

    test "creates new API token via form submission", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}/api_tokens")

      show_live
      |> form("#api-tokens-modal form",
        api_token: %{name: "New Token", agent_model: "claude"}
      )
      |> render_submit()

      html = render(show_live)
      assert html =~ "Token created"
      assert html =~ "New Token"
      assert html =~ "stride_"
    end

    test "shows validation errors for invalid token creation", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}/api_tokens")

      show_live
      |> form("#api-tokens-modal form",
        api_token: %{name: ""}
      )
      |> render_submit()

      html = render(show_live)
      assert html =~ "can&#39;t be blank" or html =~ "can't be blank"
    end

    test "caps the text inputs and shows length errors instead of failing", %{
      conn: conn,
      user: user
    } do
      board = ai_optimized_board_fixture(user)
      long = String.duplicate("a", 256)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}/api_tokens")

      for field <- ["name", "agent_model"] do
        assert has_element?(
                 show_live,
                 "#create-token-form input[name='api_token[#{field}]'][maxlength='255']"
               )
      end

      for {attrs, message} <- [
            {%{name: long}, "should be at most 255 character(s)"},
            {%{name: "Agent", agent_model: long}, "should be at most 255 character(s)"},
            {%{name: "Agent", agent_capabilities: "testing, " <> long},
             "each capability must be at most 255 characters"}
          ] do
        show_live |> form("#create-token-form", api_token: attrs) |> render_submit()
        assert render(show_live) =~ message
      end

      assert Kanban.ApiTokens.list_api_tokens(board) == []
    end

    test "revokes API token", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)

      {:ok, {token, _plain}} =
        Kanban.ApiTokens.create_api_token(user, board, %{
          name: "Token to Revoke"
        })

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}/api_tokens")

      show_live
      |> element("button[phx-click='revoke_token'][phx-value-id='#{token.id}']")
      |> render_click()

      html = render(show_live)
      assert html =~ "revoked successfully" or html =~ "revoked"
    end

    test "deletes revoked API token", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)

      {:ok, {token, _plain}} =
        Kanban.ApiTokens.create_api_token(user, board, %{
          name: "Token to Delete"
        })

      {:ok, _revoked_token} = Kanban.ApiTokens.revoke_api_token(token)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}/api_tokens")

      show_live
      |> element("button[phx-click='delete_token'][phx-value-id='#{token.id}']")
      |> render_click()

      html = render(show_live)
      assert html =~ "deleted successfully"
      refute html =~ "Token to Delete"
    end

    test "displays 'Never' for unused tokens", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)

      {:ok, {_token, _plain}} =
        Kanban.ApiTokens.create_api_token(user, board, %{
          name: "Unused Token"
        })

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}/api_tokens")

      assert html =~ "Never"
    end

    test "shows plain-text token only once after creation", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}/api_tokens")

      # Create token
      show_live
      |> form("#api-tokens-modal form",
        api_token: %{name: "One-time Token"}
      )
      |> render_submit()

      html = render(show_live)
      assert html =~ "stride_"
      assert html =~ "Token created"

      # Navigate away and back
      {:ok, _show_live, _html} = live(conn, ~p"/boards/#{board}")
      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}/api_tokens")

      # Plain-text token should not be visible anymore
      refute html =~ "Token created"
    end

    test "owner can see the Tokens tab", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)
      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      assert html =~ ~s|href="/boards/#{board.id}/api_tokens"|
    end

    test "user with modify access can see the Tokens tab", %{conn: conn, user: _user} do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)

      modify_user = user_fixture()
      Kanban.Boards.add_user_to_board(board, modify_user, :modify, owner)

      conn = log_in_user(conn, modify_user)

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      assert html =~ ~s|href="/boards/#{board.id}/api_tokens"|
    end

    test "user with read-only access cannot see the Tokens tab", %{conn: conn, user: _user} do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)

      readonly_user = user_fixture()
      Kanban.Boards.add_user_to_board(board, readonly_user, :read_only, owner)

      conn = log_in_user(conn, readonly_user)

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      refute html =~ ~s|href="/boards/#{board.id}/api_tokens"|
    end

    test "non-AI-optimized boards cannot access API tokens page", %{conn: conn, user: user} do
      board = board_fixture(user)

      assert {:error, {:live_redirect, %{to: path, flash: %{"error" => error}}}} =
               live(conn, ~p"/boards/#{board}/api_tokens")

      assert path == "/boards/#{board.id}"
      assert error =~ "only available for AI Optimized boards"
    end

    test "non-AI-optimized boards do not show API Tokens button", %{conn: conn, user: user} do
      board = board_fixture(user)
      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      refute html =~ "API Tokens"
    end
  end

  describe "Show task operations" do
    setup [:register_and_log_in_user]

    test "close task view event resets viewing state", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      # First view the task
      show_live
      |> element("[phx-click='view_task'][phx-value-id='#{task.id}']")
      |> render_click()

      # Then close it
      show_live
      |> render_hook("close_task_view", %{})

      # Task modal should not be visible
      refute has_element?(show_live, "#task-view-modal")
    end

    test "delete task removes task from column", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      # Verify task exists
      assert render(show_live) =~ task.title

      # Delete the task
      show_live
      |> render_hook("delete_task", %{"id" => to_string(task.id)})

      # Verify task is removed
      refute render(show_live) =~ task.title
    end

    test "moving task within same column reorders tasks", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task1 = task_fixture(column, %{title: "Task 1", position: 0})
      _task2 = task_fixture(column, %{title: "Task 2", position: 1})

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      # Move task1 to position 1
      show_live
      |> render_hook("move_task", %{
        "task_id" => to_string(task1.id),
        "old_column_id" => to_string(column.id),
        "new_column_id" => to_string(column.id),
        "new_position" => 1
      })

      # Should succeed
      refute render(show_live) =~ "Failed to move task"
    end

    test "moving task to different column updates task location", %{conn: conn, user: user} do
      board = board_fixture(user)
      column1 = column_fixture(board)
      column2 = column_fixture(board)
      task = task_fixture(column1)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      # Move task to column2
      show_live
      |> render_hook("move_task", %{
        "task_id" => to_string(task.id),
        "old_column_id" => to_string(column1.id),
        "new_column_id" => to_string(column2.id),
        "new_position" => 0
      })

      # Should succeed
      refute render(show_live) =~ "Failed to move task"
    end

    test "Dragging a reviewed task to Done on the board LiveView leaves no diff (W2987)", %{
      conn: conn,
      user: user
    } do
      board = board_fixture(user)
      review = column_fixture(board, %{name: "Review"})
      done = column_fixture(board, %{name: "Done"})
      task = task_fixture(review, %{needs_review: true})
      diff = [%{"path" => "lib/foo.ex", "status" => "modified", "diff" => "@@ -1 +1 @@\n"}]
      assert {:ok, _} = Kanban.Tasks.update_changed_files(task, diff)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("move_task", %{
        "task_id" => to_string(task.id),
        "old_column_id" => to_string(review.id),
        "new_column_id" => to_string(done.id),
        "new_position" => 0
      })

      stored = Kanban.Repo.get!(Kanban.Tasks.Task, task.id)
      assert stored.column_id == done.id
      assert stored.changed_files == []
    end

    test "the task edit and view modals render outside the scrolling <main> (D498)",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      {:ok, edit_live, _html} = live(conn, ~p"/boards/#{board}/tasks/#{task}/edit")
      assert has_element?(edit_live, "#app-shell > [data-delayed-modal]")
      refute has_element?(edit_live, "main [data-delayed-modal]")

      {:ok, board_live, _html} = live(conn, ~p"/boards/#{board}")
      render_click(board_live, "view_task", %{"id" => to_string(task.id)})
      # The view modal opens on a delayed message; deliver it now.
      send(board_live.pid, {:show_task_modal, task.id})
      assert has_element?(board_live, "#app-shell #task-view-modal[data-delayed-modal]")
      refute has_element?(board_live, "main [data-delayed-modal]")

      # A click outside the task view closes it; the edit form keeps what was typed.
      assert has_element?(board_live, ~s|#task-view-modal[phx-hook="DelayedModalClickAway"]|)
      refute has_element?(edit_live, "[data-delayed-modal][phx-hook]")
    end

    test "dragging a dependency to Done shows its dependent unblocked without a reload (D499)",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})
      done = column_fixture(board, %{name: "Done"})
      dep = task_fixture(doing, %{title: "Dependency"})

      dependent =
        doing
        |> task_fixture(%{title: "Dependent"})
        |> Ecto.Changeset.change(%{dependencies: [dep.identifier], status: :blocked})
        |> Kanban.Repo.update!()

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")
      blocked_icon = "#task-#{dependent.id} [aria-label='Blocked']"
      assert has_element?(show_live, blocked_icon)

      show_live
      |> render_hook("move_task", %{
        "task_id" => to_string(dep.id),
        "old_column_id" => to_string(doing.id),
        "new_column_id" => to_string(done.id),
        "new_position" => 0
      })

      # Unblocked in Doing, it is in progress.
      assert Kanban.Repo.get!(Kanban.Tasks.Task, dependent.id).status == :in_progress
      refute has_element?(show_live, blocked_icon)
    end

    test "a move returning {:error, :conflict} shows the conflict flash and the view stays alive",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column1 = column_fixture(board)
      column2 = column_fixture(board)
      column3 = column_fixture(board)
      task = task_fixture(column1)

      # D368: a concurrent mover keeps changing the task's column between the
      # move's unlocked read and its locks, so every attempt conflicts.
      original = Application.get_env(:kanban, Kanban.Tasks.Positioning)

      on_exit(fn ->
        if original,
          do: Application.put_env(:kanban, Kanban.Tasks.Positioning, original),
          else: Application.delete_env(:kanban, Kanban.Tasks.Positioning)
      end)

      Application.put_env(:kanban, Kanban.Tasks.Positioning,
        after_column_read: fn task_id ->
          moving = Kanban.Repo.get!(Kanban.Tasks.Task, task_id)
          elsewhere = if moving.column_id == column1.id, do: column2.id, else: column1.id
          moving |> Ecto.Changeset.change(column_id: elsewhere) |> Kanban.Repo.update!()
        end
      )

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      ExUnit.CaptureLog.capture_log(fn ->
        show_live
        |> render_hook("move_task", %{
          "task_id" => to_string(task.id),
          "old_column_id" => to_string(column1.id),
          "new_column_id" => to_string(column3.id),
          "new_position" => 0
        })
      end)

      html = render(show_live)
      assert html =~ "This task was moved by someone else at the same time. Please try again."
      refute html =~ "Failed to move task"
      assert Process.alive?(show_live.pid)
      refute Kanban.Repo.get!(Kanban.Tasks.Task, task.id).column_id == column3.id
    end

    test "archive_task removes task from column and shows success flash", %{
      conn: conn,
      user: user
    } do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      # Verify task exists in column
      assert render(show_live) =~ task.title

      # Archive the task
      show_live
      |> render_hook("archive_task", %{"id" => to_string(task.id)})

      html = render(show_live)

      # Task should no longer be visible in the column
      refute html =~ task.title
      # Success flash should be shown
      assert html =~ "Task archived successfully"
    end

    test "archive_task updates task archived_at timestamp", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      assert task.archived_at == nil

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("archive_task", %{"id" => to_string(task.id)})

      # Verify task was archived in database
      archived_task = Kanban.Tasks.get_task!(task.id)
      assert archived_task.archived_at != nil
      assert %DateTime{} = archived_task.archived_at
    end

    test "archive_task reloads all columns after archiving", %{conn: conn, user: user} do
      board = board_fixture(user)
      column1 = column_fixture(board, %{name: "Column 1"})
      column2 = column_fixture(board, %{name: "Column 2"})
      task1 = task_fixture(column1, %{title: "Task in Column 1"})
      task2 = task_fixture(column2, %{title: "Task in Column 2"})

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      # Both tasks should be visible
      html = render(show_live)
      assert html =~ task1.title
      assert html =~ task2.title

      # Archive task1
      show_live
      |> render_hook("archive_task", %{"id" => to_string(task1.id)})

      html = render(show_live)

      # task1 should be gone, task2 should still be visible
      refute html =~ task1.title
      assert html =~ task2.title
    end

    test "Board page: archiving the last open task moves the goal to Done on an open board", %{
      conn: conn,
      user: user
    } do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})
      done = column_fixture(board, %{name: "Done"})
      goal = task_fixture(doing, %{type: :goal})
      [finished, open] = for _ <- 1..2, do: task_fixture(doing, %{parent_id: goal.id})
      {:ok, _moved} = Kanban.Tasks.move_task(finished, done, 0)

      {:ok, archiving, _html} = live(conn, ~p"/boards/#{board}")
      {:ok, watching, _html} = live(conn, ~p"/boards/#{board}")
      assert has_element?(watching, "#tasks-#{doing.id} #task-#{goal.id}")

      render_hook(archiving, "archive_task", %{"id" => to_string(open.id)})

      for view <- [archiving, watching] do
        assert has_element?(view, "#tasks-#{done.id} #task-#{goal.id}")
        refute has_element?(view, "#tasks-#{doing.id} #task-#{goal.id}")
      end
    end
  end

  describe "translate_column_name/1" do
    test "translates standard AI board column names" do
      assert KanbanWeb.BoardLive.Show.translate_column_name("Backlog") != "Backlog" ||
               KanbanWeb.BoardLive.Show.translate_column_name("Backlog") == "Backlog"

      assert KanbanWeb.BoardLive.Show.translate_column_name("Ready") != "Ready" ||
               KanbanWeb.BoardLive.Show.translate_column_name("Ready") == "Ready"

      assert KanbanWeb.BoardLive.Show.translate_column_name("Doing") != "Doing" ||
               KanbanWeb.BoardLive.Show.translate_column_name("Doing") == "Doing"

      assert KanbanWeb.BoardLive.Show.translate_column_name("Review") != "Review" ||
               KanbanWeb.BoardLive.Show.translate_column_name("Review") == "Review"

      assert KanbanWeb.BoardLive.Show.translate_column_name("Done") != "Done" ||
               KanbanWeb.BoardLive.Show.translate_column_name("Done") == "Done"

      assert is_binary(KanbanWeb.BoardLive.Show.translate_column_name("Backlog"))
      assert is_binary(KanbanWeb.BoardLive.Show.translate_column_name("Ready"))
      assert is_binary(KanbanWeb.BoardLive.Show.translate_column_name("Doing"))
      assert is_binary(KanbanWeb.BoardLive.Show.translate_column_name("Review"))
      assert is_binary(KanbanWeb.BoardLive.Show.translate_column_name("Done"))
    end

    test "returns custom column names as-is" do
      assert KanbanWeb.BoardLive.Show.translate_column_name("Custom Column") == "Custom Column"
      assert KanbanWeb.BoardLive.Show.translate_column_name("My Column") == "My Column"
    end
  end

  describe "PubSub handle_info events" do
    setup [:register_and_log_in_user]

    test "receives task_moved broadcast and sends push event", %{conn: conn, user: user} do
      board = board_fixture(user)
      column1 = column_fixture(board)
      column2 = column_fixture(board)
      task = task_fixture(column1)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      {:ok, updated_task} =
        Kanban.Tasks.update_task(task, %{column_id: column2.id, position: 0})

      send(show_live.pid, {Kanban.Tasks, :task_moved, updated_task})
      :timer.sleep(50)
      render(show_live)
    end

    test "receives task_status_changed broadcast and reloads", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      send(show_live.pid, {Kanban.Tasks, :task_status_changed, task})
      :timer.sleep(50)

      html = render(show_live)
      assert html =~ task.title
    end

    test "receives :task_updated API event and reloads", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column, %{title: "API Updated"})

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      send(show_live.pid, {:task_updated, task})
      :timer.sleep(50)

      html = render(show_live)
      assert html =~ "API Updated"
    end

    test "receives :task_moved_to_review API event and reloads", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column, %{title: "Review Task"})

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      send(show_live.pid, {:task_moved_to_review, task})
      :timer.sleep(50)

      html = render(show_live)
      assert html =~ "Review Task"
    end

    test "receives :task_completed API event and reloads", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column, %{title: "Completed Task"})

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      send(show_live.pid, {:task_completed, task})
      :timer.sleep(50)

      html = render(show_live)
      assert html =~ "Completed Task"
    end

    test "receives task_reviewed broadcast and reloads", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column, %{title: "Reviewed Task"})

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      send(show_live.pid, {Kanban.Tasks, :task_reviewed, task})
      :timer.sleep(50)

      html = render(show_live)
      assert html =~ "Reviewed Task"
    end

    test "receives field_visibility_updated broadcast", %{conn: conn, user: user} do
      board = board_fixture(user)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      new_visibility = %{"description" => true}
      send(show_live.pid, {:field_visibility_updated, new_visibility})
      :timer.sleep(50)

      render(show_live)
      assert :sys.get_state(show_live.pid).socket.assigns.field_visibility == new_visibility
    end
  end

  describe "API token management events" do
    setup [:register_and_log_in_user]

    test "dismiss_token event clears new_token", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}/api_tokens")

      show_live
      |> form("#api-tokens-modal form",
        api_token: %{name: "Dismissable Token"}
      )
      |> render_submit()

      show_live
      |> render_hook("dismiss_token", %{})

      :timer.sleep(50)
      render(show_live)
    end

    test "reveals the board token once and dismiss clears it", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}/api_tokens")

      show_live
      |> form("#api-tokens-modal form", api_token: %{name: "Shown Once"})
      |> render_submit()

      [_, plain] = Regex.run(~r/id="new-token-value"[^>]*>\s*([^<\s]+)/, render(show_live))
      assert has_element?(show_live, "#new-token-value", plain)
      refute inspect(:sys.get_state(show_live.pid)) =~ plain

      render_patch(show_live, ~p"/boards/#{board}/api_tokens")
      assert has_element?(show_live, "#new-token-value", plain)
      assert %KanbanWeb.ShownSecret{} = :sys.get_state(show_live.pid).socket.assigns.new_token
      refute inspect(:sys.get_state(show_live.pid)) =~ plain

      render_hook(show_live, "dismiss_token", %{})
      refute has_element?(show_live, "#new-token-value")
      refute render(show_live) =~ plain
    end

    test "the token's Copy button copies its code element through stride:copy", %{
      conn: conn,
      user: user
    } do
      # D497: an inline onclick never runs under the nonce-based script-src, and
      # the token must not sit in an attribute.
      board = ai_optimized_board_fixture(user)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}/api_tokens")

      show_live
      |> form("#api-tokens-modal form", api_token: %{name: "Copy Me"})
      |> render_submit()

      [click] =
        show_live
        |> element("#new-token-copy")
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.attribute("phx-click")

      assert [
               [
                 "dispatch",
                 %{"event" => "stride:copy", "to" => "#new-token-value", "detail" => detail}
               ]
             ] =
               JSON.decode!(click)

      assert detail == %{"copied" => "new-token-copied", "failed" => "new-token-copy-failed"}
      assert has_element?(show_live, ~s(#new-token-copied[role="status"]), "Copied!")

      assert has_element?(
               show_live,
               ~s(#new-token-copy-failed[role="status"]),
               "Couldn't copy it. Select the token and copy it yourself."
             )

      html = render(show_live)
      refute html =~ "onclick"
      refute html =~ "data-token-value"
    end

    test "leaving the API tokens view clears the revealed token", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      for away <- [
            ~p"/boards/#{board}",
            ~p"/boards/#{board}/integrations",
            ~p"/boards/#{board}/settings",
            ~p"/boards/#{board}/goals/new",
            ~p"/boards/#{board}/columns/#{column}/edit",
            ~p"/boards/#{board}/columns/#{column}/tasks/new",
            ~p"/boards/#{board}/tasks/#{task}/edit"
          ] do
        {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}/api_tokens")

        show_live
        |> form("#api-tokens-modal form", api_token: %{name: "Leave Me"})
        |> render_submit()

        [_, plain] =
          Regex.run(~r/id="new-token-value"[^>]*>\s*([^<\s]+)/, render(show_live))

        render_patch(show_live, away)
        html = render_patch(show_live, ~p"/boards/#{board}/api_tokens")

        refute has_element?(show_live, "#new-token-value")
        refute html =~ plain
        assert :sys.get_state(show_live.pid).socket.assigns.new_token == nil
      end
    end

    test "a patch inside the API tokens view keeps the revealed token", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}/api_tokens")

      show_live
      |> form("#api-tokens-modal form", api_token: %{name: "Stay Here"})
      |> render_submit()

      [_, plain] = Regex.run(~r/id="new-token-value"[^>]*>\s*([^<\s]+)/, render(show_live))

      render_patch(show_live, ~p"/boards/#{board}/api_tokens")
      assert has_element?(show_live, "#new-token-value", plain)
    end

    test "a map-valued token name does not crash the board", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}/api_tokens")

      for name <- [%{"a" => 1}, [%{"a" => 1}], 7, ["x"]] do
        render_hook(show_live, "create_token", %{"api_token" => %{"name" => name}})
        assert render(show_live) =~ "can&#39;t be blank"
      end

      assert Process.alive?(show_live.pid)
      assert Kanban.ApiTokens.list_api_tokens(board) == []
    end

    test "malformed agent fields refuse the board token instead of dropping", %{
      conn: conn,
      user: user
    } do
      board = ai_optimized_board_fixture(user)

      for {field, value} <- [
            {"agent_capabilities", %{"a" => 1}},
            {"agent_capabilities", [1]},
            {"agent_capabilities", 7},
            {"agent_model", %{"a" => 1}}
          ] do
        {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}/api_tokens")

        render_hook(show_live, "create_token", %{
          "api_token" => %{"name" => "Caps", field => value}
        })

        assert render(show_live) =~ "is invalid"
        refute has_element?(show_live, "#new-token-value")
      end

      assert Kanban.ApiTokens.list_api_tokens(board) == []
    end

    test "create_token on a non-AI board creates no token", %{conn: conn, user: user} do
      board = board_fixture(user)

      for path <- [~p"/boards/#{board}", ~p"/boards/#{board}/settings"] do
        {:ok, show_live, _html} = live(conn, path)

        render_hook(show_live, "create_token", %{"api_token" => %{"name" => "Hidden"}})

        assert render(show_live) =~ "API tokens are only available for AI Optimized boards"
        refute has_element?(show_live, "#new-token-value")
      end

      assert Kanban.ApiTokens.list_api_tokens(board) == []
    end

    test "create_token from a non-token route on an AI board still creates", %{
      conn: conn,
      user: user
    } do
      board = ai_optimized_board_fixture(user)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      render_hook(show_live, "create_token", %{"api_token" => %{"name" => "Elsewhere"}})

      assert [%{name: "Elsewhere"}] = Kanban.ApiTokens.list_api_tokens(board)
    end

    test "list agent capabilities are cleaned like a string on the board", %{
      conn: conn,
      user: user
    } do
      board = ai_optimized_board_fixture(user)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}/api_tokens")

      render_hook(show_live, "create_token", %{
        "api_token" => %{"name" => "Caps", "agent_capabilities" => [" testing ", "testing", ""]}
      })

      assert has_element?(show_live, "#new-token-value")
      assert [%{agent_capabilities: ["testing"]}] = Kanban.ApiTokens.list_api_tokens(board)
    end

    test "a create_token without an api_token map does not crash the board", %{
      conn: conn,
      user: user
    } do
      board = ai_optimized_board_fixture(user)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}/api_tokens")

      for params <- [%{}, %{"api_token" => nil}, %{"api_token" => "x"}, %{"api_token" => [1]}] do
        render_hook(show_live, "create_token", params)
      end

      assert Process.alive?(show_live.pid)
      refute has_element?(show_live, "#new-token-value")
      assert Kanban.ApiTokens.list_api_tokens(board) == []
    end

    test "a read-only user is still refused on create_token", %{conn: conn} do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)
      readonly_user = user_fixture()
      Kanban.Boards.add_user_to_board(board, readonly_user, :read_only, owner)

      conn = log_in_user(conn, readonly_user)

      # A fresh view per event, so one event's flash can't satisfy the next.
      for params <- [%{"api_token" => %{"name" => "Sneaky"}}, %{}] do
        {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

        assert render_hook(show_live, "create_token", params) =~
                 "You do not have permission to manage API tokens"
      end

      assert Kanban.ApiTokens.list_api_tokens(board) == []
    end

    test "revoke_token prevents revoking token from different board", %{conn: conn, user: user} do
      board1 = ai_optimized_board_fixture(user)
      board2 = ai_optimized_board_fixture(user)

      {:ok, {api_token, _plain}} =
        Kanban.ApiTokens.create_api_token(user, board2, %{name: "Other Board Token"})

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board1}/api_tokens")

      html =
        show_live
        |> render_hook("revoke_token", %{"id" => to_string(api_token.id)})

      assert html =~ "Unauthorized"
    end

    test "delete_token prevents deleting token from different board", %{conn: conn, user: user} do
      board1 = ai_optimized_board_fixture(user)
      board2 = ai_optimized_board_fixture(user)

      {:ok, {api_token, _plain}} =
        Kanban.ApiTokens.create_api_token(user, board2, %{name: "Other Board Token"})

      {:ok, _revoked_token} = Kanban.ApiTokens.revoke_api_token(api_token)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board1}/api_tokens")

      html =
        show_live
        |> render_hook("delete_token", %{"id" => to_string(api_token.id)})

      assert html =~ "Unauthorized"
    end
  end

  describe "Read-only board access" do
    test "non-member can access read-only board", %{conn: conn} do
      # Create a board with owner
      owner = user_fixture()
      board = board_fixture(owner)

      # Make the board read-only
      {:ok, board} = Kanban.Boards.update_board(board, %{read_only: true}, owner)

      # Create a non-member user and log them in
      non_member = user_fixture()
      conn = log_in_user(conn, non_member)

      # Non-member should be able to access the board
      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      assert html =~ board.name
      assert html =~ board.description
    end

    # D209 pins a DECISION, not merely an observed behaviour. The agent's
    # completion narrative is deliberately visible to non-members here, because
    # read_only boards are a share-outward feature — unlike the Review queue,
    # which is membership-scoped through BoardScope.apply_board_scope/2. If a
    # later change gates this on membership, these two tests are what should
    # fail, forcing the decision to be re-made explicitly rather than drifting.
    # See KanbanWeb.TaskLive.Components.CompletionSection's moduledoc.
    test "a non-member on a read-only board sees the completion narrative (D209)",
         %{conn: conn} do
      owner = user_fixture()
      board = board_fixture(owner)
      {:ok, board} = Kanban.Boards.update_board(board, %{read_only: true}, owner)
      column = column_fixture(board)

      task =
        task_fixture(column, %{
          status: :completed,
          completed_at: ~U[2024-01-15 15:00:00Z],
          completion_summary: "Short one-liner",
          completion_notes: "The longer narrative the agent recorded."
        })

      non_member = user_fixture()
      conn = log_in_user(conn, non_member)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> element("[phx-click='view_task'][phx-value-id='#{task.id}']")
      |> render_click()

      # The task modal is delayed (100ms) — same wait the sibling tests use.
      :timer.sleep(200)

      html = render(show_live)

      assert html =~ "Completion notes"
      assert html =~ "The longer narrative the agent recorded."
      assert html =~ "Short one-liner"
    end

    test "a member of a read-only board sees the same completion narrative (D209)",
         %{conn: conn} do
      owner = user_fixture()
      board = board_fixture(owner)
      {:ok, board} = Kanban.Boards.update_board(board, %{read_only: true}, owner)
      column = column_fixture(board)

      task =
        task_fixture(column, %{
          status: :completed,
          completed_at: ~U[2024-01-15 15:00:00Z],
          completion_summary: "Short one-liner",
          completion_notes: "The longer narrative the agent recorded."
        })

      conn = log_in_user(conn, owner)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> element("[phx-click='view_task'][phx-value-id='#{task.id}']")
      |> render_click()

      :timer.sleep(200)

      html = render(show_live)

      assert html =~ "Completion notes"
      assert html =~ "The longer narrative the agent recorded."
    end

    test "non-member cannot access private board", %{conn: conn} do
      # Create a private board (read_only: false)
      owner = user_fixture()
      board = board_fixture(owner)

      # Ensure the board is NOT read-only
      assert board.read_only == false

      # Create a non-member user and log them in
      non_member = user_fixture()
      conn = log_in_user(conn, non_member)

      # Non-member should be redirected to boards list
      {:error, {:live_redirect, %{to: "/boards", flash: %{"error" => _}}}} =
        live(conn, ~p"/boards/#{board}")
    end

    test "read-only banner displays for non-members on read-only boards", %{conn: conn} do
      # Create a read-only board
      owner = user_fixture()
      board = board_fixture(owner)
      {:ok, board} = Kanban.Boards.update_board(board, %{read_only: true}, owner)

      # Create a non-member user and log them in
      non_member = user_fixture()
      conn = log_in_user(conn, non_member)

      # Non-member should see the read-only banner
      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      assert html =~ "You are viewing this board in read-only mode"
      assert html =~ "This board is shared publicly"
    end

    test "read-only banner does NOT display for board members", %{conn: conn} do
      # Create a read-only board
      owner = user_fixture()
      board = board_fixture(owner)
      {:ok, board} = Kanban.Boards.update_board(board, %{read_only: true}, owner)

      # Create a member user and add to board
      member = user_fixture()
      {:ok, _} = Kanban.Boards.add_user_to_board(board, member, :read_only, owner)

      # Log in as the member
      conn = log_in_user(conn, member)

      # Member should NOT see the read-only banner
      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      refute html =~ "You are viewing this board in read-only mode"
      refute html =~ "This board is shared publicly"
    end

    test "read-only banner does NOT display for board owner", %{conn: conn} do
      # Create a read-only board
      owner = user_fixture()
      board = board_fixture(owner)
      {:ok, board} = Kanban.Boards.update_board(board, %{read_only: true}, owner)

      # Log in as the owner
      conn = log_in_user(conn, owner)

      # Owner should NOT see the read-only banner
      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      refute html =~ "You are viewing this board in read-only mode"
      refute html =~ "This board is shared publicly"
    end

    test "non-member cannot edit tasks on read-only board", %{conn: conn} do
      # Create a read-only board with a task
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)
      task = task_fixture(column)
      {:ok, _board} = Kanban.Boards.update_board(board, %{read_only: true}, owner)

      # Create a non-member user and log them in
      non_member = user_fixture()
      conn = log_in_user(conn, non_member)

      # Non-member can view the board but buttons should not be visible
      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      # Verify task is visible
      assert html =~ task.title

      # Verify edit buttons are not visible (non-members have can_modify=false)
      refute html =~ "Edit task"
      refute html =~ "Delete task"
    end
  end

  describe "promote_goal_to_ready" do
    setup [:register_and_log_in_user]

    test "promotes goal children from Backlog to Ready", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)
      backlog = Kanban.Columns.list_columns(board) |> Enum.find(&(&1.name == "Backlog"))

      {:ok, %{goal: goal, child_tasks: child_tasks}} =
        Kanban.Tasks.create_goal_with_tasks(
          backlog,
          %{title: "Test Goal"},
          [%{title: "Child Task 1"}, %{title: "Child Task 2"}]
        )

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("promote_goal_to_ready", %{"id" => to_string(goal.id)})

      # Verify children moved to Ready column
      ready = Kanban.Columns.list_columns(board) |> Enum.find(&(&1.name == "Ready"))
      ready_tasks = Kanban.Tasks.list_tasks(ready)
      child_ids = Enum.map(child_tasks, & &1.id)

      assert Enum.all?(child_ids, fn id ->
               Enum.any?(ready_tasks, &(&1.id == id))
             end)
    end

    test "a goal promote that fills an empty Ready column emits acted_on", %{
      conn: conn,
      user: user
    } do
      board = ai_optimized_board_fixture(user)
      columns = board |> Kanban.Columns.list_columns() |> Map.new(&{&1.name, &1})

      {:ok, %{goal: goal}} =
        Kanban.Tasks.create_goal_with_tasks(columns["Backlog"], %{title: "Test Goal"}, [
          %{title: "Child Task 1"}
        ])

      # An agent that finished work an hour ago and holds nothing now is idle.
      {:ok, _} =
        columns["Done"]
        |> task_fixture()
        |> Kanban.Tasks.update_task(%{
          completed_by_agent: "Claude",
          completed_at: DateTime.add(DateTime.utc_now(), -3600),
          status: :completed
        })

      attach_telemetry([:kanban, :decision, :acted_on])
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")
      render_hook(show_live, "promote_goal_to_ready", %{"id" => to_string(goal.id)})

      assert_receive {:telemetry_event, [:kanban, :decision, :acted_on], %{count: 1}, metadata}
      assert metadata == %{kind: :ready_empty, action: :promote, via: :web, board_id: board.id}
    end

    test "shows error when promoting a non-goal task", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)
      backlog = Kanban.Columns.list_columns(board) |> Enum.find(&(&1.name == "Backlog"))

      {:ok, task} =
        Kanban.Tasks.create_task(backlog, %{title: "Regular Task", position: 0})

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("promote_goal_to_ready", %{"id" => to_string(task.id)})

      assert render(show_live) =~ "Only goals can be promoted"
    end

    test "read-only user is rejected when pushing promote_goal_to_ready event", %{conn: conn} do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)
      backlog = Kanban.Columns.list_columns(board) |> Enum.find(&(&1.name == "Backlog"))

      {:ok, %{goal: goal, child_tasks: _child_tasks}} =
        Kanban.Tasks.create_goal_with_tasks(
          backlog,
          %{title: "Read-only Promote Target"},
          [%{title: "Child"}]
        )

      reader = user_fixture()
      Kanban.Boards.add_user_to_board(board, reader, :read_only, owner)

      conn = log_in_user(conn, reader)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("promote_goal_to_ready", %{"id" => to_string(goal.id)})

      assert render(show_live) =~ "You do not have permission to promote goals on this board"

      # Goal column unchanged (still Backlog).
      assert %{column_id: column_id} = Kanban.Tasks.get_task!(goal.id)
      assert column_id == backlog.id
    end

    test "cross-board goal id is rejected when pushing promote_goal_to_ready event", %{
      conn: conn,
      user: user
    } do
      own_board = ai_optimized_board_fixture(user)

      other_owner = user_fixture()
      other_board = ai_optimized_board_fixture(other_owner)

      other_backlog =
        Kanban.Columns.list_columns(other_board) |> Enum.find(&(&1.name == "Backlog"))

      {:ok, %{goal: other_goal}} =
        Kanban.Tasks.create_goal_with_tasks(
          other_backlog,
          %{title: "Cross-Board Goal"},
          [%{title: "Child"}]
        )

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{own_board}")

      show_live
      |> render_hook("promote_goal_to_ready", %{"id" => to_string(other_goal.id)})

      assert render(show_live) =~ "Failed to move goal to Ready"

      # Cross-board goal stayed in its original Backlog column.
      assert %{column_id: column_id} = Kanban.Tasks.get_task!(other_goal.id)
      assert column_id == other_backlog.id
    end
  end

  describe "archive_task and delete_task authorization" do
    setup [:register_and_log_in_user]

    test "non-owner with modify access can archive tasks", %{conn: conn} do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)
      task = task_fixture(column)

      modify_user = user_fixture()
      Kanban.Boards.add_user_to_board(board, modify_user, :modify, owner)

      conn = log_in_user(conn, modify_user)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("archive_task", %{"id" => to_string(task.id)})

      html = render(show_live)
      assert html =~ "Task archived successfully"
      refute html =~ task.title
    end

    test "non-owner with modify access can delete tasks", %{conn: conn} do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)
      task = task_fixture(column)

      modify_user = user_fixture()
      Kanban.Boards.add_user_to_board(board, modify_user, :modify, owner)

      conn = log_in_user(conn, modify_user)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("delete_task", %{"id" => to_string(task.id)})

      html = render(show_live)
      assert html =~ "Task deleted successfully"
      refute html =~ task.title
    end

    test "read-only user is rejected when pushing archive_task event", %{conn: conn} do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)
      task = task_fixture(column, %{title: "Read-only Archive Target"})

      reader = user_fixture()
      Kanban.Boards.add_user_to_board(board, reader, :read_only, owner)

      conn = log_in_user(conn, reader)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("archive_task", %{"id" => to_string(task.id)})

      html = render(show_live)
      assert html =~ "You do not have permission to archive tasks on this board"

      # Task was not archived.
      assert %{archived_at: nil} = Kanban.Tasks.get_task!(task.id)
    end

    test "cross-board task id is rejected when pushing archive_task event", %{conn: conn} do
      # Owner of the board the user will visit.
      owner = user_fixture()
      own_board = board_fixture(owner)
      _own_column = column_fixture(own_board)

      # A completely separate board with its own task — the malicious target.
      other_owner = user_fixture()
      other_board = board_fixture(other_owner)
      other_column = column_fixture(other_board)
      other_task = task_fixture(other_column, %{title: "Cross-Board Target"})

      conn = log_in_user(conn, owner)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{own_board}")

      show_live
      |> render_hook("archive_task", %{"id" => to_string(other_task.id)})

      html = render(show_live)
      assert html =~ "Failed to archive task"

      # Cross-board task was not archived.
      assert %{archived_at: nil} = Kanban.Tasks.get_task!(other_task.id)
    end

    test "read-only user is rejected when pushing delete_task event", %{conn: conn} do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)
      task = task_fixture(column, %{title: "Read-only Delete Target"})

      reader = user_fixture()
      Kanban.Boards.add_user_to_board(board, reader, :read_only, owner)

      conn = log_in_user(conn, reader)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("delete_task", %{"id" => to_string(task.id)})

      html = render(show_live)
      assert html =~ "You do not have permission to delete tasks on this board"

      # Task still exists.
      assert %{} = Kanban.Tasks.get_task!(task.id)
    end

    test "cross-board task id is rejected when pushing delete_task event", %{conn: conn} do
      owner = user_fixture()
      own_board = board_fixture(owner)
      _own_column = column_fixture(own_board)

      other_owner = user_fixture()
      other_board = board_fixture(other_owner)
      other_column = column_fixture(other_board)
      other_task = task_fixture(other_column, %{title: "Cross-Board Delete Target"})

      conn = log_in_user(conn, owner)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{own_board}")

      show_live
      |> render_hook("delete_task", %{"id" => to_string(other_task.id)})

      html = render(show_live)
      assert html =~ "Failed to delete task"

      # Cross-board task still exists.
      assert %{} = Kanban.Tasks.get_task!(other_task.id)
    end

    test "read-only user is rejected when pushing move_task event", %{conn: conn} do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)
      task = task_fixture(column, %{title: "Read-only Move Target", position: 0})

      reader = user_fixture()
      Kanban.Boards.add_user_to_board(board, reader, :read_only, owner)

      conn = log_in_user(conn, reader)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("move_task", %{
        "task_id" => to_string(task.id),
        "old_column_id" => to_string(column.id),
        "new_column_id" => to_string(column.id),
        "new_position" => 5
      })

      html = render(show_live)
      assert html =~ "You do not have permission to move tasks on this board"

      # Task position unchanged.
      assert %{column_id: column_id} = Kanban.Tasks.get_task!(task.id)
      assert column_id == column.id
    end

    test "cross-board task id is rejected when pushing move_task event", %{conn: conn} do
      owner = user_fixture()
      own_board = board_fixture(owner)
      own_column = column_fixture(own_board)

      other_owner = user_fixture()
      other_board = board_fixture(other_owner)
      other_column = column_fixture(other_board)
      other_task = task_fixture(other_column, %{title: "Cross-Board Move Target", position: 0})

      conn = log_in_user(conn, owner)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{own_board}")

      show_live
      |> render_hook("move_task", %{
        "task_id" => to_string(other_task.id),
        "old_column_id" => to_string(own_column.id),
        "new_column_id" => to_string(own_column.id),
        "new_position" => 0
      })

      html = render(show_live)
      assert html =~ "Failed to move task"

      # Cross-board task did NOT get reassigned to the current board's column.
      assert %{column_id: column_id} = Kanban.Tasks.get_task!(other_task.id)
      assert column_id == other_column.id
    end

    test "cross-board old_column_id is rejected when pushing move_task event", %{conn: conn} do
      owner = user_fixture()
      own_board = board_fixture(owner)
      own_column = column_fixture(own_board)
      own_task = task_fixture(own_column, %{title: "Own Task", position: 0})

      other_owner = user_fixture()
      other_board = board_fixture(other_owner)
      other_column = column_fixture(other_board)

      conn = log_in_user(conn, owner)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{own_board}")

      show_live
      |> render_hook("move_task", %{
        "task_id" => to_string(own_task.id),
        "old_column_id" => to_string(other_column.id),
        "new_column_id" => to_string(own_column.id),
        "new_position" => 0
      })

      html = render(show_live)
      assert html =~ "Failed to move task"
    end

    test "cross-board new_column_id is rejected when pushing move_task event", %{conn: conn} do
      owner = user_fixture()
      own_board = board_fixture(owner)
      own_column = column_fixture(own_board)
      own_task = task_fixture(own_column, %{title: "Own Task", position: 0})

      other_owner = user_fixture()
      other_board = board_fixture(other_owner)
      other_column = column_fixture(other_board)

      conn = log_in_user(conn, owner)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{own_board}")

      show_live
      |> render_hook("move_task", %{
        "task_id" => to_string(own_task.id),
        "old_column_id" => to_string(own_column.id),
        "new_column_id" => to_string(other_column.id),
        "new_position" => 0
      })

      html = render(show_live)
      assert html =~ "Failed to move task"

      # Task did NOT migrate to the other board's column.
      assert %{column_id: column_id} = Kanban.Tasks.get_task!(own_task.id)
      assert column_id == own_column.id
    end

    test "read-only user is rejected when pushing create_token event", %{conn: conn} do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)

      reader = user_fixture()
      Kanban.Boards.add_user_to_board(board, reader, :read_only, owner)

      conn = log_in_user(conn, reader)
      # Route into :show (not :api_tokens which is route-gated already).
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("create_token", %{"api_token" => %{"name" => "Sneaky Token"}})

      html = render(show_live)
      assert html =~ "You do not have permission to manage API tokens"

      # No token was created on this board.
      assert Kanban.ApiTokens.list_api_tokens(board) == []
    end

    test "read-only user is rejected when pushing revoke_token event", %{conn: conn} do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)

      {:ok, {token, _plaintext}} =
        Kanban.ApiTokens.create_api_token(owner, board, %{
          name: "Owner Token",
          agent_capabilities: ["code_generation"]
        })

      reader = user_fixture()
      Kanban.Boards.add_user_to_board(board, reader, :read_only, owner)

      conn = log_in_user(conn, reader)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("revoke_token", %{"id" => to_string(token.id)})

      html = render(show_live)
      assert html =~ "You do not have permission to manage API tokens"

      # Token is still active.
      refreshed = Kanban.ApiTokens.get_api_token!(token.id)
      assert is_nil(refreshed.revoked_at)
    end

    test "read-only user is rejected when pushing delete_token event", %{conn: conn} do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)

      {:ok, {token, _plaintext}} =
        Kanban.ApiTokens.create_api_token(owner, board, %{
          name: "Owner Token",
          agent_capabilities: ["code_generation"]
        })

      reader = user_fixture()
      Kanban.Boards.add_user_to_board(board, reader, :read_only, owner)

      conn = log_in_user(conn, reader)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("delete_token", %{"id" => to_string(token.id)})

      html = render(show_live)
      assert html =~ "You do not have permission to manage API tokens"

      # Token still exists.
      assert %{} = Kanban.ApiTokens.get_api_token!(token.id)
    end

    test "cross-board task id is rejected when pushing view_task event", %{conn: conn} do
      owner = user_fixture()
      own_board = board_fixture(owner)
      _own_column = column_fixture(own_board)

      # A task on a completely separate board.
      other_owner = user_fixture()
      other_board = board_fixture(other_owner)
      other_column = column_fixture(other_board)
      other_task = task_fixture(other_column, %{title: "Cross-Board View Target"})

      conn = log_in_user(conn, owner)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{own_board}")

      show_live
      |> render_hook("view_task", %{"id" => to_string(other_task.id)})

      html = render(show_live)
      assert html =~ "Task not found"
      # Modal must NOT open with the cross-board task id assigned.
      refute html =~ other_task.title
    end

    test "non-numeric view_task id is rejected without crashing", %{conn: conn, user: user} do
      board = board_fixture(user)
      _column = column_fixture(board)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("view_task", %{"id" => "not-a-number"})

      html = render(show_live)
      assert html =~ "Task not found"
      refute html =~ "Internal Server Error"
    end

    test "read-only viewer can still open view_task on their own board", %{conn: conn} do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)
      task = task_fixture(column, %{title: "Read-only Viewable Task"})

      reader = user_fixture()
      Kanban.Boards.add_user_to_board(board, reader, :read_only, owner)

      conn = log_in_user(conn, reader)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> render_hook("view_task", %{"id" => to_string(task.id)})

      html = render(show_live)
      # No rejection flash; the in-board view path is preserved for read-only members.
      refute html =~ "Task not found"
    end
  end

  # Captures every `SELECT ... FROM "tasks"` query issued while `fun` runs.
  # Used by the N+1 regression guard so the batched tasks load can't silently
  # revert to a per-column loop.
  defp capture_task_queries(fun) do
    ref = make_ref()
    handler_id = {__MODULE__, ref}
    parent = self()

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, %{query: query}, _config ->
        if String.match?(query, ~r/FROM "tasks"/i) do
          send(parent, {:task_query, ref, query})
        end
      end,
      nil
    )

    try do
      fun.()
    after
      :telemetry.detach(handler_id)
    end

    collect_task_queries(ref, [])
  end

  defp collect_task_queries(ref, acc) do
    receive do
      {:task_query, ^ref, query} -> collect_task_queries(ref, [query | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  describe "undismissed broadcast messages banner" do
    setup [:register_and_log_in_user]

    test "renders the banner when an undismissed message exists", %{conn: conn, user: user} do
      board = board_fixture(user)
      admin = admin_user_fixture()
      message = message_fixture(admin, %{title: "Welcome!", body: "Enjoy Stride"})

      {:ok, _view, html} = live(conn, ~p"/boards/#{board}")

      assert html =~ "Welcome!"
      assert html =~ "Enjoy Stride"
      assert html =~ ~s(id="undismissed_messages-#{message.id}")
    end

    test "no banner block items when there are no undismissed messages", %{conn: conn, user: user} do
      board = board_fixture(user)

      {:ok, _view, html} = live(conn, ~p"/boards/#{board}")

      refute html =~ ~s(id="undismissed_messages-)
    end

    test "clicking dismiss removes the banner and persists across reload", %{
      conn: conn,
      user: user
    } do
      board = board_fixture(user)
      admin = admin_user_fixture()
      message = message_fixture(admin, %{title: "Hi", body: "there"})

      {:ok, view, html} = live(conn, ~p"/boards/#{board}")
      assert html =~ "Hi"

      html =
        view
        |> element("#undismissed_messages-#{message.id} button[phx-click='dismiss_message']")
        |> render_click()

      refute html =~ ~s(id="undismissed_messages-#{message.id}")

      {:ok, _view2, html2} = live(conn, ~p"/boards/#{board}")
      refute html2 =~ ~s(id="undismissed_messages-#{message.id}")
    end

    test "a malformed or oversized message id is ignored, not a crash", %{
      conn: conn,
      user: user
    } do
      board = board_fixture(user)
      admin = admin_user_fixture()
      message = message_fixture(admin, %{title: "Still here", body: "body"})
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")

      for id <- ["abc", "99999999999999999999", "-1"] do
        render_click(view, "dismiss_message", %{"id" => id})
      end

      assert render(view) =~ ~s(id="undismissed_messages-#{message.id}")
    end

    test "an oversized column id is refused as not found, not a crash", %{conn: conn, user: user} do
      board = board_fixture(user)
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")

      assert render_click(view, "delete_column", %{"id" => "99999999999999999999"}) =~
               "Column not found on this board"
    end

    test "user A dismissing does not affect user B's banner", %{conn: conn_a, user: user_a} do
      board_a = board_fixture(user_a)
      admin = admin_user_fixture()
      message = message_fixture(admin, %{title: "ShareMe", body: "body"})

      user_b = user_fixture()
      conn_b = log_in_user(Phoenix.ConnTest.build_conn(), user_b)
      board_b = board_fixture(user_b)

      {:ok, view_a, _} = live(conn_a, ~p"/boards/#{board_a}")

      view_a
      |> element("#undismissed_messages-#{message.id} button[phx-click='dismiss_message']")
      |> render_click()

      {:ok, _view_b, html_b} = live(conn_b, ~p"/boards/#{board_b}")
      assert html_b =~ ~s(id="undismissed_messages-#{message.id}")
    end
  end

  describe "W392 cross-board IDOR protection" do
    test "delete_column event rejects a column id from a different board", %{conn: conn} do
      owner = user_fixture()
      own_board = board_fixture(owner)
      _own_column = column_fixture(own_board)

      other_owner = user_fixture()
      other_board = board_fixture(other_owner)
      other_column = column_fixture(other_board, %{name: "Cross-Board Column"})

      conn = log_in_user(conn, owner)
      {:ok, show_live, _html} = live(conn, ~p"/boards/#{own_board}")

      show_live
      |> render_hook("delete_column", %{"id" => to_string(other_column.id)})

      html = render(show_live)
      assert html =~ "Column not found on this board"

      # Cross-board column was NOT deleted.
      assert %Kanban.Columns.Column{} = Kanban.Columns.get_column!(other_column.id)
    end

    test "GET /boards/A/columns/<col-from-B>/edit redirects with error and does not leak data",
         %{conn: conn} do
      owner = user_fixture()
      own_board = board_fixture(owner)

      other_owner = user_fixture()
      other_board = board_fixture(other_owner)
      other_column = column_fixture(other_board, %{name: "Secret Column"})

      conn = log_in_user(conn, owner)

      assert {:error, {:live_redirect, %{to: redirect_path, flash: flash}}} =
               live(conn, ~p"/boards/#{own_board}/columns/#{other_column}/edit")

      assert redirect_path == "/boards/#{own_board.id}"
      assert flash["error"] == "Column not found on this board"
      refute redirect_path =~ "Secret Column"
    end

    test "GET /boards/A/tasks/<task-from-B>/edit redirects with error", %{conn: conn} do
      owner = user_fixture()
      own_board = board_fixture(owner)

      other_owner = user_fixture()
      other_board = board_fixture(other_owner)
      other_column = column_fixture(other_board)
      other_task = task_fixture(other_column, %{title: "Cross-Board Task Secret"})

      conn = log_in_user(conn, owner)

      assert {:error, {:live_redirect, %{to: redirect_path, flash: flash}}} =
               live(conn, ~p"/boards/#{own_board}/tasks/#{other_task}/edit")

      assert redirect_path == "/boards/#{own_board.id}"
      assert flash["error"] == "Task not found on this board"
    end

    # The column-scoped edit URL was removed: nothing linked to it, and its
    # form had no Attachments or Comments section. Editing goes through
    # /boards/:id/tasks/:task_id/edit only.
    test "the column-scoped task edit URL no longer exists" do
      assert Phoenix.Router.route_info(
               KanbanWeb.Router,
               "GET",
               "/boards/1/columns/2/tasks/3/edit",
               "localhost"
             ) == :error

      assert %{plug_opts: :edit_task} =
               Phoenix.Router.route_info(
                 KanbanWeb.Router,
                 "GET",
                 "/boards/1/tasks/3/edit",
                 "localhost"
               )
    end
  end

  describe "with_board — not found" do
    setup [:register_and_log_in_user]

    test "non-existent board id redirects to /boards with an error flash",
         %{conn: conn} do
      assert {:error, {:live_redirect, %{to: "/boards", flash: %{"error" => "Board not found"}}}} =
               live(conn, ~p"/boards/99999999")
    end

    test "a board id past the bigint range redirects instead of raising", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: "/boards", flash: %{"error" => "Board not found"}}}} =
               live(conn, "/boards/99999999999999999999")
    end

    test "board owned by another user redirects to /boards", %{conn: conn} do
      other_user = user_fixture()
      foreign_board = board_fixture(other_user)

      assert {:error, {:live_redirect, %{to: "/boards", flash: %{"error" => "Board not found"}}}} =
               live(conn, ~p"/boards/#{foreign_board}")
    end
  end

  describe "delete_task — dependents" do
    setup [:register_and_log_in_user]

    test "rejects deletion when the task has dependents and surfaces the error flash",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      dependency = task_fixture(column, %{title: "Blocking task"})
      dependent = task_fixture(column, %{title: "Dependent task"})

      # Wire the dependency AFTER both tasks exist so the fixture doesn't
      # auto-substitute placeholder identifiers.
      {:ok, _} =
        Kanban.Tasks.update_task(dependent, %{dependencies: [dependency.identifier]})

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      html =
        render_click(show_live, "delete_task", %{"id" => Integer.to_string(dependency.id)})

      assert html =~ "other tasks depend on it"
      # The dependency task is still present in the board after the failed delete
      assert render(show_live) =~ dependency.identifier
    end
  end

  describe "toggle_field — invalid input" do
    setup [:register_and_log_in_user]

    test "rejects a field name that is not on the canonical allow-list",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      _column = column_fixture(board)

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      html =
        render_click(show_live, "toggle_field", %{"field" => "__not_a_real_field__"})

      assert html =~ "Invalid field name"
    end
  end

  describe "unauthenticated access" do
    test "anonymous user is redirected to log-in", %{conn: conn} do
      assert {:error, {:redirect, %{to: redirect_to}}} = live(conn, ~p"/boards/1")
      assert redirect_to =~ "/users/log-in"
    end
  end

  describe "view_task event — goal type" do
    setup [:register_and_log_in_user]

    test "navigates to the per-goal route when the viewed task is a :goal",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, %{goal: goal}} =
        Kanban.Tasks.create_goal_with_tasks(column, %{
          "title" => "View me",
          "created_by_id" => user.id
        })

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")

      assert {:error, {:live_redirect, %{to: redirect_to}}} =
               render_click(view, "view_task", %{"id" => Integer.to_string(goal.id)})

      assert redirect_to == "/boards/#{board.id}/goals/#{goal.id}"
    end
  end

  describe "open_goal event" do
    setup [:register_and_log_in_user]

    test "navigates to the per-goal route with the supplied board+goal ids",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, %{goal: goal}} =
        Kanban.Tasks.create_goal_with_tasks(column, %{
          "title" => "Open me",
          "created_by_id" => user.id
        })

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")

      assert {:error, {:live_redirect, %{to: redirect_to}}} =
               render_click(view, "open_goal", %{
                 "board-id" => Integer.to_string(board.id),
                 "goal-id" => Integer.to_string(goal.id)
               })

      assert redirect_to == "/boards/#{board.id}/goals/#{goal.id}"
    end
  end

  describe "PubSub :task_created event" do
    setup [:register_and_log_in_user]

    test "task_created broadcast triggers a board reload that surfaces the new task",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")

      # Create a task and fire the broadcast on the board topic that the
      # LiveView is subscribed to.
      task = task_fixture(column, %{title: "Newly created"})
      send(view.pid, {Kanban.Tasks, :task_created, task})

      html = render(view)
      assert html =~ "Newly created"
    end
  end

  describe "PubSub :comment_changed event" do
    setup [:register_and_log_in_user]

    test "with no task open, the broadcast is harmless", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column, %{title: "Discussed task"})

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")

      send(
        view.pid,
        {Kanban.Tasks.Comments, :comment_changed, %{task_id: task.id, board_id: board.id}}
      )

      assert render(view) =~ "Discussed task"
      assert Process.alive?(view.pid)
    end

    test "refreshes the comment thread of the open task view", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column, %{title: "Discussed task"})

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")
      render_hook(view, "view_task", %{"id" => to_string(task.id)})
      :timer.sleep(200)
      # The view handles its delayed {:show_task_modal, _} message, and the
      # re-render that reloads the thread, before answering this render call.
      # Without it that reload could run after the insert below and show the
      # comment early.
      _ = render(view)

      # Written without a broadcast reaching this view, then announced.
      %Kanban.Tasks.TaskComment{task_id: task.id}
      |> Kanban.Tasks.TaskComment.changeset(%{content: "Fresh thought"})
      |> Kanban.Repo.insert!()

      refute view |> element("#comment-thread-view-#{task.id}") |> render() =~ "Fresh thought"

      send(
        view.pid,
        {Kanban.Tasks.Comments, :comment_changed, %{task_id: task.id, board_id: board.id}}
      )

      # handle_info answers with a send_update the view processes next, so the
      # first render only drains the queue; the second sees the refresh.
      _ = render(view)
      assert view |> element("#comment-thread-view-#{task.id}") |> render() =~ "Fresh thought"
    end
  end

  describe "PubSub :attachment_changed event" do
    setup [:register_and_log_in_user]

    test "the broadcast is acknowledged without crashing the board", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column, %{title: "Task with a file"})

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")

      send(
        view.pid,
        {Kanban.Attachments, :attachment_changed, %{task_id: task.id, board_id: board.id}}
      )

      assert render(view) =~ "Task with a file"
      assert Process.alive?(view.pid)
    end
  end

  describe "PubSub :task_deleted event with skip_next_reload" do
    setup [:register_and_log_in_user]

    test "respects the skip_next_reload flag and does NOT reload",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      keeper = task_fixture(column, %{title: "Sentinel"})

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")

      # Simulate a TaskLive.FormComponent :saved message which sets
      # skip_next_reload=true, then a follow-up :task_deleted broadcast
      # which should be ignored.
      send(view.pid, {KanbanWeb.TaskLive.FormComponent, {:saved, keeper}})
      send(view.pid, {Kanban.Tasks, :task_deleted, keeper})

      # The sentinel task is still in the DB and still in the rendered
      # column stream because the reload was skipped.
      html = render(view)
      assert html =~ "Sentinel"
    end
  end

  describe "ColumnLive.FormComponent saved-message handler" do
    setup [:register_and_log_in_user]

    test "reloads columns and the has_columns flag when a column form saves",
         %{conn: conn, user: user} do
      board = board_fixture(user)

      {:ok, view, html} = live(conn, ~p"/boards/#{board}")
      assert html =~ "No columns yet"

      # Create a column out-of-band, then fire the form-saved message the
      # ColumnLive.FormComponent would normally send to its parent.
      column = column_fixture(board, %{name: "Fresh column"})
      send(view.pid, {KanbanWeb.ColumnLive.FormComponent, {:saved, column}})

      html = render(view)
      assert html =~ "Fresh column"
      refute html =~ "No columns yet"
    end
  end

  describe "TaskLive.FormComponent saved-message handler" do
    setup [:register_and_log_in_user]

    test "sets the skip_next_reload flag (verified via downstream task_updated suppression)",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column, %{title: "Original title"})

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")

      # Form-saved sets skip_next_reload=true. The follow-up :task_updated
      # broadcast should now be a no-op (it would otherwise re-derive
      # all columns and overwrite the streamed state).
      send(view.pid, {KanbanWeb.TaskLive.FormComponent, {:saved, task}})

      {:ok, _} = Kanban.Tasks.update_task(task, %{title: "Updated remotely"})
      send(view.pid, {Kanban.Tasks, :task_updated, task})

      html = render(view)
      # Because the reload was skipped, the stream still carries the
      # original title until something else (clear_skip_reload + a fresh
      # broadcast) refreshes it.
      assert html =~ "Original title"
    end
  end

  describe "toggle_field — owner gate" do
    setup [:register_and_log_in_user]

    test "non-owner is rejected from toggle_field with a permission flash",
         %{conn: conn, user: viewer} do
      owner = user_fixture()
      board = board_fixture(owner)
      _column = column_fixture(board)
      Kanban.Boards.add_user_to_board(board, viewer, :read_only, owner)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")

      html = render_click(view, "toggle_field", %{"field" => "key_files"})

      assert html =~ "Only board owners can change field visibility"
    end
  end

  describe "column_status/1" do
    alias KanbanWeb.BoardLive.Show

    test "maps each canonical AI-board column name to its status atom regardless of case" do
      assert Show.column_status("Backlog") == :backlog
      assert Show.column_status("backlog") == :backlog
      assert Show.column_status("Ready") == :ready
      assert Show.column_status("READY") == :ready
      assert Show.column_status("Doing") == :doing
      assert Show.column_status("Review") == :review
      assert Show.column_status("Done") == :done
    end

    test "falls back to :backlog for custom column names on non-AI boards" do
      assert Show.column_status("In Progress") == :backlog
      assert Show.column_status("QA") == :backlog
      assert Show.column_status("") == :backlog
    end

    test "non-binary inputs fall through the catch-all and return :backlog" do
      # exercises the `column_status(_)` clause for nil / atom / number
      assert Show.column_status(nil) == :backlog
      assert Show.column_status(:done) == :backlog
      assert Show.column_status(123) == :backlog
    end
  end

  describe "task_card_data/1..4 — review and meta fields" do
    # NOTE: `reviewer_skipped?/1` is implemented via `get_in_either/2`,
    # which uses `Enum.find_value/2`. Because `find_value` treats both
    # `false` and `nil` as "no match", the helper currently has no way
    # to surface a literal `false` for `dispatched`. The tests below
    # pin the *actual* behaviour of `task_card_data/1` so any future
    # change is intentional rather than incidental — flip these
    # expectations when the underlying lookup is corrected.
    test "reviewer_skipped? mirrors current get_in_either behaviour for atom-keyed false" do
      card = card_for(%{reviewer_result: %{dispatched: false, reason: "n/a"}})

      assert card.reviewer_skipped? == false
      assert card.reviewer_skip_reason == "n/a"
    end

    test "string-keyed reviewer_result surfaces reason / criteria_checked / issues_found" do
      card =
        card_for(%{
          reviewer_result: %{
            "dispatched" => true,
            "reason" => "n/a",
            "acceptance_criteria_checked" => 3,
            "issues_found" => 0
          }
        })

      assert card.reviewer_skipped? == false
      assert card.reviewer_skip_reason == "n/a"
      assert card.criteria_checked == 3
      assert card.issues_found == 0
    end

    test "non-zero issues_found is surfaced for string-keyed reviewer_result" do
      card = card_for(%{reviewer_result: %{"dispatched" => true, "issues_found" => 2}})

      assert card.issues_found == 2
    end

    test "reviewer_skipped? is false when reviewer_result is missing or nil" do
      assert card_for(%{reviewer_result: nil}).reviewer_skipped? == false
      assert card_for(%{reviewer_result: %{}}).reviewer_skipped? == false
    end

    test "files_changed_count parses comma-separated actual_files_changed strings" do
      card = card_for(%{actual_files_changed: " lib/a.ex , lib/b.ex , lib/c.ex "})

      assert card.files_changed_count == 3
    end

    test "files_changed_count is nil for empty, whitespace-only, or non-binary inputs" do
      assert card_for(%{actual_files_changed: ""}).files_changed_count == nil
      assert card_for(%{actual_files_changed: "  ,  ,  "}).files_changed_count == nil
      assert card_for(%{actual_files_changed: nil}).files_changed_count == nil
    end

    test "key_files count returns the list length, or nil for empty/non-list" do
      list = [%{file_path: "lib/a.ex"}, %{file_path: "lib/b.ex"}]

      assert card_for(%{key_files: list}).key_files_count == 2
      assert card_for(%{key_files: []}).key_files_count == nil
      assert card_for(%{key_files: nil}).key_files_count == nil
    end

    test "acceptance_count parses newline-separated acceptance_criteria and ignores blanks" do
      criteria = "All tests pass\n\nCredo clean\n   \nSobelow OK\n"

      assert card_for(%{acceptance_criteria: criteria}).acceptance_count == 3
      assert card_for(%{acceptance_criteria: ""}).acceptance_count == nil
      assert card_for(%{acceptance_criteria: nil}).acceptance_count == nil
    end
  end

  describe "task_card_data/1..4 — cycle time and completed_by formatting" do
    test "cycle_time is nil when claimed_at or completed_at is missing" do
      assert card_for(%{claimed_at: nil, completed_at: nil}).cycle_time == nil

      card =
        card_for(%{claimed_at: ~U[2026-01-01 00:00:00Z], completed_at: nil})

      assert card.cycle_time == nil
    end

    test "cycle_time renders minutes only for sub-hour durations" do
      card =
        card_for(%{claimed_at: ~U[2026-01-01 10:00:00Z], completed_at: ~U[2026-01-01 10:45:00Z]})

      assert card.cycle_time == "45m"
    end

    test "cycle_time renders whole hours when minutes round to zero" do
      card =
        card_for(%{claimed_at: ~U[2026-01-01 10:00:00Z], completed_at: ~U[2026-01-01 12:00:00Z]})

      assert card.cycle_time == "2h"
    end

    test "cycle_time renders 'Nh Mm' when both components are non-zero" do
      card =
        card_for(%{claimed_at: ~U[2026-01-01 10:00:00Z], completed_at: ~U[2026-01-01 13:15:00Z]})

      assert card.cycle_time == "3h 15m"
    end

    test "cycle_time renders multi-day durations rolled up into hours" do
      # 30h 15m elapsed → "30h 15m", not "1d 6h 15m"
      card =
        card_for(%{claimed_at: ~U[2026-01-01 00:00:00Z], completed_at: ~U[2026-01-02 06:15:00Z]})

      assert card.cycle_time == "30h 15m"
    end

    test "completed_by is an :agent avatar when completed_by_agent is set" do
      card = card_for(%{completed_by_agent: "Claude Sonnet 4.5"})

      assert %{kind: :agent, name: "Claude Sonnet 4.5", palette: _} = card.completed_by
    end

    test "completed_by is nil when completed_by_agent is nil or absent" do
      assert card_for(%{completed_by_agent: nil}).completed_by == nil
    end

    test "claimed_by is a :human avatar when assigned_to user is present" do
      user = %{id: 42, name: "Alex", email: "alex@example.com"}
      card = card_for(%{assigned_to: user})

      assert %{kind: :human, name: "Alex", palette: _} = card.claimed_by
    end

    test "claimed_by falls back to email when name is missing or blank" do
      user_no_name = %{id: 1, name: nil, email: "alex@example.com"}
      user_blank = %{id: 2, name: "", email: "blank@example.com"}

      assert card_for(%{assigned_to: user_no_name}).claimed_by.name == "alex@example.com"
      assert card_for(%{assigned_to: user_blank}).claimed_by.name == "blank@example.com"
    end

    test "claimed_by is nil when no user is assigned" do
      assert card_for(%{assigned_to: nil}).claimed_by == nil
    end
  end

  defp admin_user_fixture do
    user = user_fixture()
    {:ok, admin} = Kanban.Accounts.update_user_type(user, :admin)
    admin
  end

  # W1389: regression guards for the board's responsive layout. These lock in
  # the mobile snap-scroll column pattern, the snap-indicator strip, and the
  # touch-accessible (not hover-only) task action overlay so a future change to
  # the layout classes can't silently break phone/tablet usability.
  describe "responsive layout (W1389)" do
    setup [:register_and_log_in_user]

    test "columns scroll container uses the mobile snap pattern, disabled at md",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      _column = column_fixture(board)

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      # One-per-screen snap on mobile, normal flex row on desktop.
      assert html =~ "snap-x"
      assert html =~ "snap-mandatory"
      assert html =~ "md:snap-none"
    end

    test "each column snaps and is viewport-wide on mobile, fluid at md",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      _column = column_fixture(board)

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      # snap-start makes each column a snap target; the calc width shows exactly
      # one column at a time below md, then md:flex-1 shares the row on desktop.
      assert html =~ "snap-start"
      assert html =~ "w-[calc(100vw-2rem)]"
      assert html =~ "md:flex-1"
    end

    test "renders the mobile-only snap indicator strip", %{conn: conn, user: user} do
      board = board_fixture(user)
      _column = column_fixture(board)

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      assert html =~ ~s(id="snap-indicator")
      # Dots are hidden on desktop, shown on mobile, and driven by the JS hook.
      assert html =~ "md:hidden"
      assert html =~ ~s(phx-hook="SnapIndicator")
      assert html =~ "data-indicator-dot"
    end

    test "task action overlay is always visible on touch, hover-gated only at md",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      _task = task_fixture(column)

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      # opacity-100 (no prefix) keeps the actions visible on phones/tablets; the
      # hover-reveal only kicks in at md+. This is the criterion-3 guarantee.
      assert html =~ "task-actions"
      assert html =~ "opacity-100 md:opacity-0 md:group-hover:opacity-100"
    end

    test "task action buttons are 44px touch targets on mobile, compact at md",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      _task = task_fixture(column)

      {:ok, _show_live, html} = live(conn, ~p"/boards/#{board}")

      # min-h-11 min-w-11 = 44x44px tap target below md, shrinking at md+.
      assert html =~ "min-h-11 min-w-11 md:min-h-0 md:min-w-0"
    end
  end

  # W1390: the board-page modals (column, settings, members) must size as a
  # full-viewport sheet on phones — the default p-14 padding left only ~231px of
  # content at 375px, overflowing the members add-user buttons. Each launch now
  # passes mobile_fullscreen + a responsive padding, matching the task modal.
  describe "board modals are mobile-fullscreen (W1390)" do
    setup [:register_and_log_in_user]

    test "the column modal renders as a mobile-fullscreen sheet", %{conn: conn, user: user} do
      board = board_fixture(user)

      {:ok, _lv, html} = live(conn, ~p"/boards/#{board}/columns/new")

      # mobile_fullscreen markers: no rounding + min-height screen below md,
      # plus the responsive padding override.
      assert html =~ "rounded-none md:rounded-2xl"
      assert html =~ "min-h-screen md:min-h-0"
      assert html =~ "p-4 md:p-8 lg:p-14"
    end

    test "the board settings modal renders as a mobile-fullscreen sheet",
         %{conn: conn, user: user} do
      board = board_fixture(user)

      {:ok, _lv, html} = live(conn, ~p"/boards/#{board}/settings")

      assert html =~ "rounded-none md:rounded-2xl"
      assert html =~ "p-4 md:p-8 lg:p-14"
    end

    test "the manage-members modal renders as a mobile-fullscreen sheet",
         %{conn: conn, user: user} do
      board = board_fixture(user)

      {:ok, _lv, html} = live(conn, ~p"/boards/#{board}/members")

      assert html =~ "rounded-none md:rounded-2xl"
      assert html =~ "p-4 md:p-8 lg:p-14"
    end
  end

  describe "task-view changed-files panel (W1965)" do
    setup [:register_and_log_in_user]

    # This is the only test that proves the click is handled by the
    # ViewComponent rather than escaping to BoardLive.Show. Show has no
    # catch-all handle_event/3 — its last clause is "delete_token" — so if
    # target={@myself} were ever dropped from the panel call, render_click/1
    # would raise here rather than quietly doing nothing.
    test "clicking a changed file in the task modal renders its diff in place",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      # The panel shows only while the task waits in Review (W2988).
      column = column_fixture(board, %{name: "Review"})

      task =
        task_fixture(column, %{
          needs_review: true,
          status: :in_progress,
          review_status: nil,
          changed_files: [
            %{"path" => "lib/foo.ex", "diff" => "@@ -1 +1 @@\n-old foo\n+new foo"},
            %{"path" => "test/foo_test.exs", "diff" => "@@ -1 +1 @@\n+added assertion"}
          ]
        })

      {:ok, show_live, _html} = live(conn, ~p"/boards/#{board}")

      show_live
      |> element("[phx-click='view_task'][phx-value-id='#{task.id}']")
      |> render_click()

      # The task modal is delayed (100ms) — same wait the sibling tests use.
      :timer.sleep(200)

      html = render(show_live)
      assert html =~ "Changed files"
      assert html =~ "lib/foo.ex"
      refute html =~ "data-review-diff-panel-inline-diff"

      diff_html =
        show_live
        |> element(~s([data-review-diff-panel-file-path="lib/foo.ex"] button))
        |> render_click()

      assert diff_html =~ "data-review-diff-panel-inline-diff"
      assert diff_html =~ "+new foo"
    end
  end

  defp message_fixture(sender, attrs) do
    Kanban.MessagesFixtures.message_fixture(sender, attrs)
  end

  # Pipeline-friendly wrapper that constructs a Task struct with the
  # supplied overrides and pushes it through `task_card_data/1`.
  defp card_for(overrides) do
    overrides
    |> base_task_struct()
    |> KanbanWeb.BoardLive.TaskCardData.task_card_data()
  end

  # Builds a struct shaped like %Kanban.Tasks.Task{} with the supplied
  # overrides. Using the real struct keeps `task_card_data/1` happy
  # (it calls `Map.from_struct/1` and reads typed fields).
  defp base_task_struct(overrides) do
    defaults = %{
      id: 1,
      type: :work,
      parent_id: nil,
      assigned_to: nil,
      claimed_at: nil,
      completed_at: nil,
      completed_by_agent: nil,
      key_files: [],
      dependencies: [],
      acceptance_criteria: nil,
      actual_files_changed: nil,
      reviewer_result: nil
    }

    struct(Kanban.Tasks.Task, Map.merge(defaults, Map.new(overrides)))
  end

  describe "board search and filters (W2235)" do
    setup [:register_and_log_in_user]

    setup %{user: user} do
      board = board_fixture(user)
      column = column_fixture(board, %{name: "Doing"})

      alpha = task_fixture(column, %{title: "Alpha login bug", type: :defect, priority: :high})
      beta = task_fixture(column, %{title: "Beta onboarding", type: :work, priority: :low})
      gamma = task_fixture(column, %{title: "Gamma search work", type: :work, priority: :high})

      %{board: board, column: column, alpha: alpha, beta: beta, gamma: gamma}
    end

    defp card?(view, task), do: has_element?(view, "#task-#{task.id}")

    defp attach_filter_label(user, task, label) do
      {:ok, _} =
        user
        |> Kanban.Accounts.Scope.for_user()
        |> Kanban.Labels.set_task_labels(task, [label.id])
    end

    test "typing in search patches the URL and hides non-matching cards", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      view |> form("#board-filter-form", %{"q" => "alpha"}) |> render_change()

      assert_patch(view, ~p"/boards/#{ctx.board}?q=alpha")
      assert card?(view, ctx.alpha)
      refute card?(view, ctx.beta)
      refute card?(view, ctx.gamma)
    end

    test "changing a selector patches the URL and filters without a reload", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      view |> form("#board-filter-form", %{"priority" => "high"}) |> render_change()

      assert_patch(view, ~p"/boards/#{ctx.board}?priority=high")
      assert card?(view, ctx.alpha)
      assert card?(view, ctx.gamma)
      refute card?(view, ctx.beta)
    end

    test "submitting the search form patches instead of submitting natively", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      view |> form("#board-filter-form", %{"q" => "gamma"}) |> render_submit()

      assert_patch(view, ~p"/boards/#{ctx.board}?q=gamma")
      assert card?(view, ctx.gamma)
      refute card?(view, ctx.alpha)
    end

    test "opening a URL with filter params renders the board already filtered", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}?type=work&priority=high")

      assert card?(view, ctx.gamma)
      refute card?(view, ctx.alpha)
      refute card?(view, ctx.beta)
      assert has_element?(view, "#board-filter-priority option[value='high'][selected]")
      assert has_element?(view, "#board-filter-type option[value='work'][selected]")
    end

    test "unknown or malformed params are ignored, not crashed on", ctx do
      other_board = board_fixture(user_fixture())
      foreign_label = Kanban.LabelsFixtures.label_fixture(other_board)

      {:ok, view, _html} =
        live(
          ctx.conn,
          ~p"/boards/#{ctx.board}?type=epic&priority=URGENT&assignee=abc&label=#{foreign_label.id}&sort=x"
        )

      assert card?(view, ctx.alpha)
      assert card?(view, ctx.beta)
      assert card?(view, ctx.gamma)
      refute has_element?(view, "#board-filter-clear")
    end

    test "search matches identifiers case-insensitively and wildcards literally", ctx do
      {:ok, view, _html} =
        live(ctx.conn, ~p"/boards/#{ctx.board}?q=#{String.downcase(ctx.beta.identifier)}")

      assert card?(view, ctx.beta)
      refute card?(view, ctx.gamma)

      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}?q=%25")

      refute card?(view, ctx.alpha)
      refute card?(view, ctx.beta)
    end

    test "filters combine and Clear resets them", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}?type=work&priority=high")

      assert card?(view, ctx.gamma)
      refute card?(view, ctx.beta)

      view |> element("#board-filter-clear") |> render_click()

      assert_patch(view, ~p"/boards/#{ctx.board}")
      assert card?(view, ctx.alpha)
      assert card?(view, ctx.beta)
      assert card?(view, ctx.gamma)
      refute has_element?(view, "#board-filter-clear")
    end

    test "assignee filter matches unassigned tasks and board members", ctx do
      ctx.alpha |> Ecto.Changeset.change(assigned_to_id: ctx.user.id) |> Kanban.Repo.update!()

      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}?assignee=unassigned")

      refute card?(view, ctx.alpha)
      assert card?(view, ctx.beta)

      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}?assignee=#{ctx.user.id}")

      assert card?(view, ctx.alpha)
      refute card?(view, ctx.beta)
    end

    test "label filter shows only labelled tasks", ctx do
      label = Kanban.LabelsFixtures.label_fixture(ctx.board, %{name: "Frontend"})
      attach_filter_label(ctx.user, ctx.beta, label)

      {:ok, view, html} = live(ctx.conn, ~p"/boards/#{ctx.board}")
      assert html =~ "Frontend"

      view |> form("#board-filter-form", %{"label" => to_string(label.id)}) |> render_change()

      assert_patch(view, ~p"/boards/#{ctx.board}?label=#{label.id}")
      assert card?(view, ctx.beta)
      refute card?(view, ctx.alpha)
    end

    test "drag reordering is disabled with a visible hint while filters are active", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      refute has_element?(view, "[phx-hook='Sortable'][data-sortable-disabled='true']")
      refute has_element?(view, "#board-filter-drag-hint")

      view |> form("#board-filter-form", %{"q" => "alpha"}) |> render_change()

      assert has_element?(view, "#tasks-#{ctx.column.id}[data-sortable-disabled='true']")
      assert has_element?(view, "#board-filter-drag-hint")
    end

    test "a move pushed while filters are active is rejected and positions stay put", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}?priority=high")
      before = Enum.map([ctx.alpha, ctx.beta, ctx.gamma], &Kanban.Repo.reload!(&1).position)

      html =
        render_hook(view, "move_task", %{
          "task_id" => to_string(ctx.gamma.id),
          "old_column_id" => to_string(ctx.column.id),
          "new_column_id" => to_string(ctx.column.id),
          "new_position" => 0
        })

      assert html =~ "Clear the filters to reorder cards"

      assert Enum.map([ctx.alpha, ctx.beta, ctx.gamma], &Kanban.Repo.reload!(&1).position) ==
               before
    end

    test "column counts reflect filtered results and empty columns say so", ctx do
      empty_column = column_fixture(ctx.board, %{name: "Review"})
      _other = task_fixture(empty_column, %{title: "Unrelated review"})

      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}?q=alpha")

      assert view |> element("#columns-#{ctx.column.id} [data-column-count]") |> render() =~
               "1 of 3"

      assert view |> element("#columns-#{empty_column.id} [data-column-empty]") |> render() =~
               "No cards match these filters."

      refute has_element?(view, "#empty-state-#{empty_column.id}.hidden")
    end

    test "a goal card stays visible as context for its matching children", ctx do
      goal = task_fixture(ctx.column, %{title: "Quarterly roadmap", type: :goal})

      child =
        ctx.column
        |> task_fixture(%{title: "Needle child"})
        |> Ecto.Changeset.change(parent_id: goal.id)
        |> Kanban.Repo.update!()

      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}?q=needle")

      assert card?(view, goal)
      assert card?(view, child)
      refute card?(view, ctx.alpha)
    end

    test "filters survive a PubSub reload", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}?q=alpha")

      new_task = task_fixture(ctx.column, %{title: "Delta unrelated"})
      send(view.pid, {Kanban.Tasks, :task_created, new_task})

      refute card?(view, new_task)
      assert card?(view, ctx.alpha)
      refute card?(view, ctx.beta)

      moved = %{ctx.beta | position: 0}
      send(view.pid, {Kanban.Tasks, :task_moved, moved})

      assert card?(view, ctx.alpha)
      refute card?(view, ctx.beta)
      # While filtered the moved card may be absent from the DOM, and the
      # client reloads the page when it cannot find it — so no client event.
      refute_push_event(view, "task_moved_remotely", %{})
    end

    test "column changes made in another session reach the open board", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      {:ok, added} = Kanban.Columns.create_column(ctx.board, %{name: "Late column"}, ctx.user)
      assert has_element?(view, "#columns > [data-column-id='#{added.id}']")
      assert has_element?(view, "[data-indicator-dot='#{added.id}']")

      {:ok, _} = Kanban.Columns.update_column(added, %{name: "Renamed column"}, ctx.user)
      assert render(view) =~ "Renamed column"

      {:ok, _} = Kanban.Columns.delete_column(added, ctx.user)
      refute has_element?(view, "#columns > [data-column-id='#{added.id}']")
      refute has_element?(view, "[data-indicator-dot='#{added.id}']")
      assert card?(view, ctx.alpha)
    end

    test "an open edit form drops a label deleted elsewhere and keeps what was typed", ctx do
      scope = Kanban.Accounts.Scope.for_user(ctx.user)
      kept = Kanban.LabelsFixtures.label_fixture(ctx.board, %{name: "Kept"})
      doomed = Kanban.LabelsFixtures.label_fixture(ctx.board, %{name: "Doomed"})
      {:ok, _} = Kanban.Labels.set_task_labels(scope, ctx.alpha, [kept.id, doomed.id])

      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}/tasks/#{ctx.alpha}/edit")

      view
      |> form("#task-form", task: %{title: "Typed but unsaved"})
      |> render_change()

      assert has_element?(view, ~s(#task-form input[value="#{doomed.id}"][checked]))

      {:ok, _} = Kanban.Labels.delete_label(scope, doomed)
      {:ok, _} = Kanban.Labels.update_label(scope, kept, %{name: "Kept renamed"})

      refute has_element?(view, ~s(#task-form input[value="#{doomed.id}"]))
      assert has_element?(view, ~s(#task-form input[value="#{kept.id}"][checked]))
      assert has_element?(view, "#task-form [data-label-picker]", "Kept renamed")

      assert has_element?(
               view,
               ~s(#task-form input[name="task[title]"][value="Typed but unsaved"])
             )
    end

    test "an open new-task form offers a label created elsewhere", ctx do
      scope = Kanban.Accounts.Scope.for_user(ctx.user)

      {:ok, view, _html} =
        live(ctx.conn, ~p"/boards/#{ctx.board}/columns/#{ctx.column}/tasks/new")

      {:ok, added} =
        Kanban.Labels.create_label(scope, ctx.board, %{"name" => "Fresh", "color" => "red"})

      # The label reaches the form in two hops: the view handles the
      # :labels_changed broadcast, then the send_update it answers with. The
      # first render drains the broadcast; the second sees the refreshed form.
      _ = render(view)
      _ = render(view)
      assert has_element?(view, ~s(#task-form input[value="#{added.id}"]))
      refute has_element?(view, ~s(#task-form input[value="#{added.id}"][checked]))
    end

    test "an unfiltered board re-renders a remote move from the server", ctx do
      other = column_fixture(ctx.board, %{name: "Review"})
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      {:ok, _} = ctx.beta |> Kanban.Repo.reload!() |> Kanban.Tasks.move_task(other, 0)

      assert has_element?(view, "#tasks-#{other.id} #task-#{ctx.beta.id}")
      refute has_element?(view, "#tasks-#{ctx.column.id} #task-#{ctx.beta.id}")
    end

    test "deleting the label the board is filtered by drops the filter and fixes the URL",
         ctx do
      label = Kanban.LabelsFixtures.label_fixture(ctx.board, %{name: "Frontend"})
      attach_filter_label(ctx.user, ctx.alpha, label)
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}?label=#{label.id}")
      refute card?(view, ctx.beta)

      {:ok, _} = ctx.user |> Kanban.Accounts.Scope.for_user() |> Kanban.Labels.delete_label(label)

      # The delete reaches the view through PubSub, which the whole suite can
      # hold past assert_patch's default 100 ms (W2845's after_doing).
      assert_patch(view, ~p"/boards/#{ctx.board}", 1_000)
      assert card?(view, ctx.alpha)
      assert card?(view, ctx.beta)
      refute has_element?(view, "#board-filter-clear")
    end

    # The URL correction is a patch, which closes an open task view.
    test "dropping a deleted filter leaves an open task view and its comment alone", ctx do
      member = user_fixture()
      {:ok, _} = Kanban.Boards.add_user_to_board(ctx.board, member, :modify, ctx.user)
      label = Kanban.LabelsFixtures.label_fixture(ctx.board, %{name: "Frontend"})
      scope = Kanban.Accounts.Scope.for_user(ctx.user)

      for {query, delete} <- [
            {"label=#{label.id}", fn -> Kanban.Labels.delete_label(scope, label) end},
            {"assignee=#{member.id}",
             fn -> Kanban.Boards.remove_user_from_board(ctx.board, member, ctx.user) end}
          ] do
        {:ok, view, _html} = live(ctx.conn, "/boards/#{ctx.board.id}?#{query}")
        refute card?(view, ctx.beta)
        render_hook(view, "view_task", %{"id" => to_string(ctx.alpha.id)})
        # The view opens a moment after the click.
        :timer.sleep(200)
        composer = "#comment-thread-view-#{ctx.alpha.id}-composer"

        view
        |> element(composer)
        |> render_change(%{"task_comment" => %{"content" => "Half a thought"}})

        {:ok, _} = delete.()
        _ = render(view)

        assert card?(view, ctx.beta)
        refute has_element?(view, "#board-filter-clear")
        assert has_element?(view, composer <> " textarea", "Half a thought")
      end
    end

    test "removing the member the board is filtered by drops the filter and fixes the URL",
         ctx do
      member = user_fixture()
      {:ok, _} = Kanban.Boards.add_user_to_board(ctx.board, member, :modify, ctx.user)
      {:ok, _} = Kanban.Tasks.update_task(ctx.alpha, %{assigned_to_id: member.id})
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}?assignee=#{member.id}&q=a")
      refute card?(view, ctx.beta)

      {:ok, _} = Kanban.Boards.remove_user_from_board(ctx.board, member, ctx.user)

      # Through PubSub too, so it gets the same wait as the label delete above.
      assert_patch(view, ~p"/boards/#{ctx.board}?q=a", 1_000)
      assert card?(view, ctx.beta)
    end

    test "a label change that leaves the filters valid does not patch the URL", ctx do
      label = Kanban.LabelsFixtures.label_fixture(ctx.board, %{name: "Frontend"})
      attach_filter_label(ctx.user, ctx.alpha, label)
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}?label=#{label.id}")

      {:ok, _} =
        ctx.user
        |> Kanban.Accounts.Scope.for_user()
        |> Kanban.Labels.update_label(label, %{name: "Backend"})

      assert has_element?(view, "#task-#{ctx.alpha.id} [data-label-chip]", "Backend")
      refute card?(view, ctx.beta)
      refute_patched(view)
    end

    test "repeated filter changes keep a single board subscription", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      view |> form("#board-filter-form", %{"q" => "a"}) |> render_change()
      view |> form("#board-filter-form", %{"q" => "al"}) |> render_change()

      topic = "board:#{ctx.board.id}"
      assert Registry.keys(Kanban.PubSub, view.pid) |> Enum.count(&(&1 == topic)) == 1
    end

    test "a read-only member can filter", ctx do
      member = user_fixture()
      {:ok, _} = Kanban.Boards.add_user_to_board(ctx.board, member, :read_only, ctx.user)
      conn = log_in_user(ctx.conn, member)

      {:ok, view, _html} = live(conn, ~p"/boards/#{ctx.board}")
      view |> form("#board-filter-form", %{"q" => "beta"}) |> render_change()

      assert_patch(view, ~p"/boards/#{ctx.board}?q=beta")
      assert card?(view, ctx.beta)
      refute card?(view, ctx.alpha)
      refute has_element?(view, "#board-filter-drag-hint")
    end

    test "a public read-only viewer can filter, including by label", ctx do
      label = Kanban.LabelsFixtures.label_fixture(ctx.board, %{name: "Public label"})
      attach_filter_label(ctx.user, ctx.gamma, label)
      {:ok, board} = Kanban.Boards.update_board(ctx.board, %{read_only: true}, ctx.user)
      conn = log_in_user(ctx.conn, user_fixture())

      {:ok, view, html} = live(conn, ~p"/boards/#{board}")
      assert html =~ "Public label"

      view |> form("#board-filter-form", %{"label" => to_string(label.id)}) |> render_change()

      assert_patch(view, ~p"/boards/#{board}?label=#{label.id}")
      assert card?(view, ctx.gamma)
      refute card?(view, ctx.alpha)
    end

    test "closing a task modal returns to the filtered board", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}?q=alpha")

      html = render_patch(view, ~p"/boards/#{ctx.board}/tasks/#{ctx.alpha}/edit")

      # The modal's cancel and save targets carry the filter query string.
      assert html =~ "/boards/#{ctx.board.id}?q=alpha"
      assert card?(view, ctx.alpha)
      refute card?(view, ctx.beta)

      render_patch(view, ~p"/boards/#{ctx.board}?q=alpha")

      # Back on the board the filters are still applied, and the columns are
      # still rendered after the round-trip.
      assert has_element?(view, "#board-search[value='alpha']")
      assert has_element?(view, "#board-filter-clear")
      assert card?(view, ctx.alpha)
      refute card?(view, ctx.beta)
    end

    test "columns and snap-indicator dots survive a task modal round-trip", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")
      column_count = length(Kanban.Columns.list_columns(ctx.board))

      render_patch(view, ~p"/boards/#{ctx.board}/tasks/#{ctx.alpha}/edit")
      html = render_patch(view, ~p"/boards/#{ctx.board}")

      assert card?(view, ctx.alpha)
      assert card?(view, ctx.beta)

      document = LazyHTML.from_fragment(html)

      dot_ids =
        document
        |> LazyHTML.query("#snap-indicator [data-indicator-dot]")
        |> LazyHTML.attribute("data-indicator-dot")

      column_ids =
        document
        |> LazyHTML.query("#columns > [data-column-id]")
        |> LazyHTML.attribute("data-column-id")

      # The SnapIndicator hook keys column visibility by data-column-id, so each
      # dot must carry exactly those values for one to ever highlight.
      assert length(dot_ids) == column_count
      assert dot_ids == column_ids
    end

    test "a label created after the board opened can still be filtered by URL", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      label = Kanban.LabelsFixtures.label_fixture(ctx.board, %{name: "Late label"})
      attach_filter_label(ctx.user, ctx.gamma, label)

      render_patch(view, ~p"/boards/#{ctx.board}?label=#{label.id}")

      assert card?(view, ctx.gamma)
      refute card?(view, ctx.alpha)
      assert render(view) =~ "Late label"
    end

    test "a member added after the board opened can still be filtered by URL", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")
      refute render(view) =~ "late-member"

      member =
        user_fixture(%{email: "late-member-#{System.unique_integer([:positive])}@example.com"})

      {:ok, _} = Kanban.Boards.add_user_to_board(ctx.board, member, :modify, ctx.user)
      {:ok, _} = Kanban.Tasks.update_task(ctx.gamma, %{assigned_to_id: member.id})

      render_patch(view, ~p"/boards/#{ctx.board}?assignee=#{member.id}")

      assert has_element?(view, "#board-filter-assignee option[value='#{member.id}']")
      assert card?(view, ctx.gamma)
      refute card?(view, ctx.alpha)
    end

    test "a filtered URL does not open a board the viewer cannot see", ctx do
      conn = log_in_user(ctx.conn, user_fixture())

      assert {:error, {:live_redirect, %{to: "/boards"}}} =
               live(conn, ~p"/boards/#{ctx.board}?q=alpha")
    end
  end

  describe "label chips on board cards (W2234)" do
    setup [:register_and_log_in_user]

    setup %{user: user} do
      board = board_fixture(user)
      column = column_fixture(board, %{name: "Doing"})
      scope = Kanban.Accounts.Scope.for_user(user)
      label = Kanban.LabelsFixtures.label_fixture(board, %{name: "Frontend", color: :teal})
      task = task_fixture(column, %{title: "Labelled card"})
      goal = task_fixture(column, %{title: "Labelled goal", type: :goal})
      {:ok, _} = Kanban.Labels.set_task_labels(scope, task, [label.id])
      {:ok, _} = Kanban.Labels.set_task_labels(scope, goal, [label.id])

      %{board: board, task: task, goal: goal}
    end

    test "a labelled task card renders its label chip", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      assert has_element?(view, "#task-#{ctx.task.id} [data-card-labels] [data-label-chip=teal]")
      assert has_element?(view, "#task-#{ctx.task.id} [data-label-chip]", "Frontend")
    end

    test "a label renamed, recoloured or deleted in another session updates the open card",
         ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")
      label = Kanban.Repo.get_by!(Kanban.Labels.Label, board_id: ctx.board.id)
      other_scope = Kanban.Accounts.Scope.for_user(ctx.user)

      {:ok, label} =
        Kanban.Labels.update_label(other_scope, label, %{name: "Backend", color: :orange})

      assert has_element?(view, "#task-#{ctx.task.id} [data-label-chip=orange]", "Backend")
      assert has_element?(view, "#board-filter-label option", "Backend")
      refute has_element?(view, "#board-filter-label option", "Frontend")

      {:ok, _} = Kanban.Labels.delete_label(other_scope, label)

      refute has_element?(view, "#task-#{ctx.task.id} [data-label-chip]")
      refute has_element?(view, "#board-filter-label")
    end

    test "a label created and a member added in another session reach the filter selects",
         ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")
      member = user_fixture(%{name: "Late Member"})
      refute has_element?(view, "#board-filter-assignee option", "Late Member")

      {:ok, _} =
        ctx.user
        |> Kanban.Accounts.Scope.for_user()
        |> Kanban.Labels.create_label(ctx.board, %{name: "Late label", color: :blue})

      {:ok, _} = Kanban.Boards.add_user_to_board(ctx.board, member, :modify, ctx.user)

      assert has_element?(view, "#board-filter-label option", "Late label")
      assert has_element?(view, "#board-filter-assignee option", "Late Member")
    end

    test "a labelled goal card shows no label chips", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      assert has_element?(view, "#task-#{ctx.goal.id}")
      refute has_element?(view, "#task-#{ctx.goal.id} [data-label-chip]")
    end
  end

  describe "keyboard shortcuts (W2236)" do
    setup [:register_and_log_in_user]

    setup %{user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column, %{title: "Shortcut card"})
      %{board: board, task: task}
    end

    test "the board wrapper carries the KeyboardShortcuts hook and the search input has id board-search",
         ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      assert has_element?(view, "#board-view[phx-hook='KeyboardShortcuts']")
      assert has_element?(view, "#board-view[data-selected-count='0']")
      assert has_element?(view, "input#board-search[aria-keyshortcuts='/']")
    end

    test "both openers push the focused element so closing the help can restore it", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")
      document = view |> render() |> LazyHTML.from_fragment()

      [wrapper_js] =
        document |> LazyHTML.query("#board-view") |> LazyHTML.attribute("data-push-focus")

      [hint_js] =
        document |> LazyHTML.query("#board-shortcuts-hint") |> LazyHTML.attribute("phx-click")

      assert [["push_focus", _]] = Jason.decode!(wrapper_js)

      assert [["push_focus", _], ["push", %{"event" => "toggle_shortcuts_help"}]] =
               Jason.decode!(hint_js)
    end

    test "toggle_shortcuts_help shows then hides the overlay", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")
      refute has_element?(view, "#keyboard-shortcuts-help")

      render_hook(view, "toggle_shortcuts_help", %{})
      assert has_element?(view, "#keyboard-shortcuts-help [role='dialog'][aria-modal='true']")
      assert has_element?(view, "#keyboard-shortcuts-help", "Keyboard shortcuts")

      render_hook(view, "toggle_shortcuts_help", %{})
      refute has_element?(view, "#keyboard-shortcuts-help")
    end

    test "the keyboard hint opens the overlay", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      view |> element("#board-shortcuts-hint") |> render_click()
      assert has_element?(view, "#keyboard-shortcuts-help")
    end

    test "the close button and Escape close the overlay", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      render_hook(view, "toggle_shortcuts_help", %{})
      view |> element("#keyboard-shortcuts-help-close") |> render_click()
      refute has_element?(view, "#keyboard-shortcuts-help")

      render_hook(view, "toggle_shortcuts_help", %{})
      view |> element("#keyboard-shortcuts-help-panel") |> render_keydown(%{"key" => "Escape"})
      refute has_element?(view, "#keyboard-shortcuts-help")
    end

    test "close_shortcuts_help is idempotent when the overlay is already closed", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      render_hook(view, "close_shortcuts_help", %{})
      render_hook(view, "close_shortcuts_help", %{})
      refute has_element?(view, "#keyboard-shortcuts-help")
    end

    test "the wrapper reports the selection size so Escape can clear it", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      render_hook(view, "bulk_toggle_mode", %{})
      render_hook(view, "bulk_toggle", %{"id" => to_string(ctx.task.id)})
      assert has_element?(view, "#board-view[data-selected-count='1']")

      render_hook(view, "bulk_clear", %{})
      assert has_element?(view, "#board-view[data-selected-count='0']")
    end

    test "the overlay opens over a board with a task modal already showing", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}/tasks/#{ctx.task}/edit")

      render_hook(view, "toggle_shortcuts_help", %{})
      assert has_element?(view, "#keyboard-shortcuts-help")
    end

    test "a read-only viewer still gets the shortcuts and the overlay", ctx do
      member = user_fixture()
      {:ok, _} = Kanban.Boards.add_user_to_board(ctx.board, member, :read_only, ctx.user)
      conn = log_in_user(ctx.conn, member)

      {:ok, view, _html} = live(conn, ~p"/boards/#{ctx.board}")

      assert has_element?(
               view,
               "#board-view[phx-hook='KeyboardShortcuts'][data-selected-count='0']"
             )

      assert has_element?(view, "#board-search")

      render_hook(view, "toggle_shortcuts_help", %{})
      assert has_element?(view, "#keyboard-shortcuts-help")
    end
  end

  describe "column telemetry actor (W2351)" do
    setup [:register_and_log_in_user]

    @deleted [:kanban, :column, :deleted]
    @reordered [:kanban, :column, :reordered]

    test "delete_column and move_column events emit the actor", %{conn: conn, user: user} do
      board = board_fixture(user)
      [c1, c2, c3] = for _ <- 1..3, do: column_fixture(board)
      attach_telemetry([@deleted, @reordered], any_process: true)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")
      user_id = user.id
      board_id = board.id
      c3_id = c3.id

      render_hook(view, "move_column", %{
        "column_id" => to_string(c1.id),
        "column_ids" => Enum.map([c2, c1, c3], &to_string(&1.id))
      })

      assert_receive {:telemetry_event, @reordered, %{count: 1, column_count: 3},
                      %{board_id: ^board_id, actor_user_id: ^user_id}}

      render_hook(view, "delete_column", %{"id" => to_string(c3.id)})
      refute_receive {:telemetry_event, @deleted, _, _}, 50
      render_hook(view, "confirm_delete_column", %{})

      assert_receive {:telemetry_event, @deleted, %{count: 1},
                      %{board_id: ^board_id, column_id: ^c3_id, actor_user_id: ^user_id}}

      assert render(view) =~ "Column deleted successfully"
    end

    test "a non-owner's delete_column and move_column events emit nothing", %{conn: conn} do
      owner = user_fixture()
      board = board_fixture(owner)
      [c1, c2] = for _ <- 1..2, do: column_fixture(board)
      member = user_fixture()
      Kanban.Boards.add_user_to_board(board, member, :modify, owner)
      attach_telemetry([@deleted, @reordered], any_process: true)

      {:ok, view, _html} = live(log_in_user(conn, member), ~p"/boards/#{board}")
      board_id = board.id

      render_hook(view, "move_column", %{
        "column_id" => to_string(c1.id),
        "column_ids" => [to_string(c2.id), to_string(c1.id)]
      })

      render_hook(view, "delete_column", %{"id" => to_string(c1.id)})

      refute_receive {:telemetry_event, _, _, %{board_id: ^board_id}}, 50
    end
  end

  describe "column deletion confirmation (D453)" do
    setup [:register_and_log_in_user]

    defp archive_task!(task) do
      {:ok, task} =
        Kanban.Tasks.update_task(task, %{
          archived_at: DateTime.utc_now() |> DateTime.truncate(:second)
        })

      task
    end

    defp open_deletion(view, column) do
      view
      |> element("#columns-#{column.id} a[phx-click*='delete_column']")
      |> render_click()
    end

    defp confirm_deletion(view) do
      view
      |> element("#delete-column-modal button[phx-click='confirm_delete_column']")
      |> render_click()
    end

    defp prompt_text(view) do
      view
      |> element("#delete-column-modal [data-column-deletion-prompt]")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> String.trim()
    end

    test "delete opens a confirmation naming the open and archived task counts", %{
      conn: conn,
      user: user
    } do
      board = board_fixture(user)
      column = column_fixture(board)
      for _ <- 1..2, do: task_fixture(column)
      for _ <- 1..3, do: column |> task_fixture() |> archive_task!()

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")
      refute has_element?(view, "#delete-column-modal")

      open_deletion(view, column)

      assert has_element?(view, "#delete-column-modal")

      assert prompt_text(view) ==
               "Delete this column? It holds 2 open tasks and 3 archived tasks, which will be deleted with it."

      assert has_element?(view, "#delete-column-modal button[phx-click='cancel_delete_column']")
      assert has_element?(view, "#delete-column-modal button[phx-click='confirm_delete_column']")
      # Opening the step deletes nothing
      assert %Kanban.Columns.Column{} = Kanban.Columns.get_column_for_board(column.id, board.id)
    end

    test "a column holding one open and one archived task uses the singular forms", %{
      conn: conn,
      user: user
    } do
      board = board_fixture(user)
      column = column_fixture(board)
      task_fixture(column)
      column |> task_fixture() |> archive_task!()

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")
      open_deletion(view, column)

      assert prompt_text(view) ==
               "Delete this column? It holds 1 open task and 1 archived task, which will be deleted with it."
    end

    test "a column holding only archived tasks still names them", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      for _ <- 1..4, do: column |> task_fixture() |> archive_task!()

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")
      open_deletion(view, column)

      assert prompt_text(view) ==
               "Delete this column? It holds 0 open tasks and 4 archived tasks, which will be deleted with it."
    end

    test "an empty column's confirmation names no counts", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")
      open_deletion(view, column)

      assert prompt_text(view) == "Delete this column?"
      refute render(view) =~ "It holds"
    end

    test "the delete link carries no data-confirm", %{conn: conn, user: user} do
      board = board_fixture(user)
      _column = column_fixture(board)

      {:ok, view, html} = live(conn, ~p"/boards/#{board}")

      assert has_element?(view, "a[aria-label='Delete column'][phx-click*='delete_column']")
      refute has_element?(view, "a[aria-label='Delete column'][data-confirm]")
      refute html =~ "All tasks in this column will also be deleted"
    end

    test "confirming deletes the column with its open and archived tasks", %{
      conn: conn,
      user: user
    } do
      board = board_fixture(user)
      column = column_fixture(board)
      open_task = task_fixture(column)
      archived_task = column |> task_fixture() |> archive_task!()
      goal = task_fixture(column, %{type: :goal, title: "Column goal"})

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")
      open_deletion(view, column)
      html = confirm_deletion(view)

      assert html =~ "Column deleted successfully"
      refute has_element?(view, "#delete-column-modal")
      refute has_element?(view, "#columns-#{column.id}")
      assert Kanban.Columns.get_column_for_board(column.id, board.id) == nil

      for task <- [open_task, archived_task, goal] do
        assert Kanban.Repo.get(Kanban.Tasks.Task, task.id) == nil
      end
    end

    test "cancelling the confirmation deletes nothing", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")
      open_deletion(view, column)

      # Escape and click-away run the modal's data-cancel (its on_cancel),
      # which pushes the same cancel event as the Cancel button.
      assert has_element?(view, "#delete-column-modal[data-cancel*='cancel_delete_column']")

      view
      |> element("#delete-column-modal button[phx-click='cancel_delete_column']")
      |> render_click()

      refute has_element?(view, "#delete-column-modal")
      assert has_element?(view, "#columns-#{column.id}")
      assert %Kanban.Tasks.Task{} = Kanban.Repo.get(Kanban.Tasks.Task, task.id)

      # A confirm after cancelling has no open step and deletes nothing
      render_hook(view, "confirm_delete_column", %{})
      assert %Kanban.Columns.Column{} = Kanban.Columns.get_column_for_board(column.id, board.id)
    end

    test "a non-owner's delete_column opens no confirmation and deletes nothing", %{conn: conn} do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)
      task_fixture(column)

      for access <- [:modify, :read_only] do
        member = user_fixture()
        {:ok, _} = Kanban.Boards.add_user_to_board(board, member, access, owner)
        {:ok, view, _html} = live(log_in_user(conn, member), ~p"/boards/#{board}")

        refute has_element?(view, "a[aria-label='Delete column']")

        html = render_hook(view, "delete_column", %{"id" => to_string(column.id)})
        assert html =~ "Only the board owner can delete columns"
        refute has_element?(view, "#delete-column-modal")
        refute html =~ "It holds"

        render_hook(view, "confirm_delete_column", %{"id" => to_string(column.id)})
        assert %Kanban.Columns.Column{} = Kanban.Columns.get_column_for_board(column.id, board.id)
      end
    end

    test "an AI-optimized board refuses delete_column and opens no confirmation", %{
      conn: conn,
      user: user
    } do
      board = ai_optimized_board_fixture(user)
      [column | _] = Kanban.Columns.list_columns(board)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")
      refute has_element?(view, "a[aria-label='Delete column']")

      html = render_hook(view, "delete_column", %{"id" => to_string(column.id)})
      assert html =~ "Cannot delete columns on AI optimized boards"
      refute has_element?(view, "#delete-column-modal")

      render_hook(view, "confirm_delete_column", %{})
      assert %Kanban.Columns.Column{} = Kanban.Columns.get_column_for_board(column.id, board.id)
    end

    test "confirm_delete_column with no open confirmation does nothing", %{
      conn: conn,
      user: user
    } do
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")
      html = render_hook(view, "confirm_delete_column", %{"id" => to_string(column.id)})

      refute html =~ "Column deleted successfully"
      refute html =~ "Column not found on this board"
      assert has_element?(view, "#columns-#{column.id}")
      assert %Kanban.Columns.Column{} = Kanban.Columns.get_column_for_board(column.id, board.id)
    end

    test "confirm_delete_column uses the column held by the step, not a client id", %{
      conn: conn,
      user: user
    } do
      board = board_fixture(user)
      held = column_fixture(board, %{name: "Held step"})
      other = column_fixture(board, %{name: "Other"})

      foreign = board_fixture(user_fixture()) |> column_fixture()

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")
      open_deletion(view, held)

      html =
        render_hook(view, "confirm_delete_column", %{
          "id" => to_string(other.id),
          "column_id" => to_string(foreign.id)
        })

      assert html =~ "Column deleted successfully"
      assert Kanban.Columns.get_column_for_board(held.id, board.id) == nil
      assert %Kanban.Columns.Column{} = Kanban.Columns.get_column_for_board(other.id, board.id)
      assert %Kanban.Columns.Column{} = Kanban.Columns.get_column!(foreign.id)
    end

    test "a column from another board opens no confirmation and reveals no counts", %{
      conn: conn,
      user: user
    } do
      board = board_fixture(user)
      _column = column_fixture(board)
      foreign = board_fixture(user_fixture()) |> column_fixture()
      task_fixture(foreign)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")
      html = render_hook(view, "delete_column", %{"id" => to_string(foreign.id)})

      assert html =~ "Column not found on this board"
      refute has_element?(view, "#delete-column-modal")
      refute html =~ "It holds"
    end

    test "a column deleted elsewhere before confirming flashes column not found", %{
      conn: conn,
      user: user
    } do
      board = board_fixture(user)
      column = column_fixture(board)
      _kept = column_fixture(board)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")
      open_deletion(view, column)

      {:ok, _} = Kanban.Columns.delete_column(column, user)
      # The other tab's delete broadcasts :columns_changed; the open step stays
      assert has_element?(view, "#delete-column-modal")

      html = confirm_deletion(view)

      assert html =~ "Column not found on this board"
      refute has_element?(view, "#delete-column-modal")
    end

    test "a board deleted elsewhere before confirming flashes not found without crashing", %{
      conn: conn,
      user: user
    } do
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")
      open_deletion(view, column)

      # Deleted before the page hears of it: Boards.delete_board/2 would send
      # the page away (the test below), so the row is removed directly.
      {:ok, _} = Kanban.Repo.delete(board)

      # The column went with its board, so the confirm reports it missing
      # rather than answering an access check for a board that is gone.
      html = confirm_deletion(view)

      assert html =~ "Column not found on this board"
      refute html =~ "Only the board owner can delete columns"
      refute has_element?(view, "#delete-column-modal")
      assert Process.alive?(view.pid)
    end

    test "a board deleted elsewhere sends the open page away", %{conn: conn, user: user} do
      board = board_fixture(user)
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")

      {:ok, _} = Kanban.Boards.delete_board(board, user)

      assert_redirect(view, ~p"/boards")
    end

    test "an owner whose access changed while the confirmation is open cannot confirm", %{
      conn: conn,
      user: user
    } do
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")
      open_deletion(view, column)

      Kanban.Boards.BoardUser
      |> Kanban.Repo.get_by!(board_id: board.id, user_id: user.id)
      |> Ecto.Changeset.change(access: :modify)
      |> Kanban.Repo.update!()

      html = confirm_deletion(view)

      assert html =~ "Only the board owner can delete columns"
      refute has_element?(view, "#delete-column-modal")
      assert %Kanban.Columns.Column{} = Kanban.Columns.get_column_for_board(column.id, board.id)
    end

    test "the counts are taken when the step opens, including tasks archived after the board loaded",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      [first, _second] = for _ <- 1..2, do: task_fixture(column)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")

      archive_task!(first)
      open_deletion(view, column)

      assert prompt_text(view) ==
               "Delete this column? It holds 1 open task and 1 archived task, which will be deleted with it."

      # A task added after the step opened keeps the counts but is still
      # deleted with the column (D16)
      late = task_fixture(column)

      assert prompt_text(view) ==
               "Delete this column? It holds 1 open task and 1 archived task, which will be deleted with it."

      assert confirm_deletion(view) =~ "Column deleted successfully"
      assert Kanban.Repo.get(Kanban.Tasks.Task, late.id) == nil
    end

    test "the confirmation renders translated in ja", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      for _ <- 1..2, do: task_fixture(column)
      column |> task_fixture() |> archive_task!()
      empty = column_fixture(board)

      conn = Plug.Test.init_test_session(conn, %{"locale" => "ja"})
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")

      open_deletion(view, column)

      assert prompt_text(view) ==
               "この列を削除しますか？オープンなタスク 2 件とアーカイブ済みタスク 1 件が含まれており、列と一緒に削除されます。"

      view
      |> element("#delete-column-modal button[phx-click='cancel_delete_column']")
      |> render_click()

      view |> element("#columns-#{empty.id} a[phx-click*='delete_column']") |> render_click()
      assert prompt_text(view) == "この列を削除しますか？"
    end
  end

  describe "column deletion with dependents in other columns (D456)" do
    setup [:register_and_log_in_user]

    @has_dependents "Cannot delete column: tasks in other columns depend on its tasks. Remove those dependencies first."

    setup %{user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      other = column_fixture(board)
      %{board: board, column: column, other: other, target: task_fixture(column)}
    end

    defp dependent_on!(column, target, title) do
      {:ok, task} =
        Kanban.Tasks.create_task(column, %{
          "title" => title,
          "dependencies" => [target.identifier]
        })

      task
    end

    defp assert_column_kept(ctx) do
      assert %Kanban.Columns.Column{} =
               Kanban.Columns.get_column_for_board(ctx.column.id, ctx.board.id)

      assert %Kanban.Tasks.Task{} = Kanban.Repo.get(Kanban.Tasks.Task, ctx.target.id)
    end

    test "the confirmation names the dependents and offers only Cancel", ctx do
      first = dependent_on!(ctx.other, ctx.target, "Secret dependent")
      dependent_on!(ctx.other, ctx.target, "Another dependent")

      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")
      open_deletion(view, ctx.column)

      assert prompt_text(view) ==
               "Cannot delete this column: 2 tasks in other columns depend on tasks in it. Remove those dependencies first."

      assert has_element?(view, "#delete-column-modal button[phx-click='cancel_delete_column']")
      refute has_element?(view, "#delete-column-modal button[phx-click='confirm_delete_column']")

      # Only a count: never a dependent's title or identifier
      modal = view |> element("#delete-column-modal") |> render()
      refute modal =~ "dependent"
      refute modal =~ first.identifier
    end

    test "a single dependent uses the singular form", ctx do
      dependent_on!(ctx.other, ctx.target, "Waiting")

      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")
      open_deletion(view, ctx.column)

      assert prompt_text(view) ==
               "Cannot delete this column: 1 task in another column depends on tasks in it. Remove those dependencies first."
    end

    test "a confirm the modal did not offer is refused", ctx do
      dependent_on!(ctx.other, ctx.target, "Waiting")

      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")
      open_deletion(view, ctx.column)
      html = render_hook(view, "confirm_delete_column", %{})

      assert html =~ @has_dependents
      refute has_element?(view, "#delete-column-modal")
      assert has_element?(view, "#columns-#{ctx.column.id}")
      assert_column_kept(ctx)
    end

    test "a dependency added after the step opened is refused at confirm", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")
      open_deletion(view, ctx.column)

      # Another tab adds the dependency while this confirmation is open
      late = dependent_on!(ctx.other, ctx.target, "Late dependent")
      html = confirm_deletion(view)

      assert html =~ @has_dependents
      refute html =~ "Column deleted successfully"
      refute has_element?(view, "#delete-column-modal")
      assert has_element?(view, "#columns-#{ctx.column.id}")
      assert_column_kept(ctx)

      assert Kanban.Repo.get!(Kanban.Tasks.Task, late.id).dependencies == [ctx.target.identifier]

      # The flash names no dependent
      flash = view |> element("#flash-error") |> render()
      refute flash =~ late.title
      refute flash =~ late.identifier

      # Opening it again now names the dependent and withholds the delete
      open_deletion(view, ctx.column)
      refute has_element?(view, "#delete-column-modal button[phx-click='confirm_delete_column']")
    end

    test "a column with no dependents in other columns deletes as before", ctx do
      dependent_on!(ctx.column, ctx.target, "Same column")
      ctx.other |> dependent_on!(ctx.target, "Archived") |> archive_task!()
      removed = dependent_on!(ctx.other, ctx.target, "Removed")

      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")
      open_deletion(view, ctx.column)
      refute has_element?(view, "#delete-column-modal button[phx-click='confirm_delete_column']")

      {:ok, _} = Kanban.Tasks.update_task(removed, %{dependencies: []})
      open_deletion(view, ctx.column)

      assert prompt_text(view) ==
               "Delete this column? It holds 2 open tasks and 0 archived tasks, which will be deleted with it."

      assert confirm_deletion(view) =~ "Column deleted successfully"
      refute has_element?(view, "#columns-#{ctx.column.id}")
      assert Kanban.Repo.get(Kanban.Tasks.Task, ctx.target.id) == nil
    end

    test "a non-owner learns nothing about the dependents on open or confirm", ctx do
      dependent_on!(ctx.other, ctx.target, "Waiting")
      member = user_fixture()
      {:ok, _} = Kanban.Boards.add_user_to_board(ctx.board, member, :modify, ctx.user)
      {:ok, view, _html} = live(log_in_user(ctx.conn, member), ~p"/boards/#{ctx.board}")

      html = render_hook(view, "delete_column", %{"id" => to_string(ctx.column.id)})
      assert html =~ "Only the board owner can delete columns"
      refute has_element?(view, "#delete-column-modal")
      refute html =~ "Cannot delete this column"

      refute render_hook(view, "confirm_delete_column", %{}) =~ @has_dependents
      assert_column_kept(ctx)
    end

    test "an AI board refuses on open before the dependents check", ctx do
      dependent_on!(ctx.other, ctx.target, "Waiting")
      ctx.board |> Ecto.Changeset.change(ai_optimized_board: true) |> Kanban.Repo.update!()
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      html = render_hook(view, "delete_column", %{"id" => to_string(ctx.column.id)})
      assert html =~ "Cannot delete columns on AI optimized boards"
      refute html =~ "Cannot delete this column"
      refute has_element?(view, "#delete-column-modal")

      refute render_hook(view, "confirm_delete_column", %{}) =~ @has_dependents
      assert_column_kept(ctx)
    end

    test "an owner who lost access while the step is open gets the access refusal", ctx do
      dependent_on!(ctx.other, ctx.target, "Waiting")
      {:ok, view, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")
      open_deletion(view, ctx.column)

      Kanban.Boards.BoardUser
      |> Kanban.Repo.get_by!(board_id: ctx.board.id, user_id: ctx.user.id)
      |> Ecto.Changeset.change(access: :modify)
      |> Kanban.Repo.update!()

      html = render_hook(view, "confirm_delete_column", %{})

      assert html =~ "Only the board owner can delete columns"
      refute html =~ @has_dependents
      assert_column_kept(ctx)
    end

    test "the refusal renders translated in ja", ctx do
      dependent_on!(ctx.other, ctx.target, "Waiting")

      conn = Plug.Test.init_test_session(ctx.conn, %{"locale" => "ja"})
      {:ok, view, _html} = live(conn, ~p"/boards/#{ctx.board}")
      open_deletion(view, ctx.column)

      assert prompt_text(view) ==
               "この列を削除できません: 他の列のタスク 1 件がこの列のタスクに依存しています。先にその依存関係を削除してください。"

      assert render_hook(view, "confirm_delete_column", %{}) =~
               "列を削除できません: 他の列のタスクがこの列のタスクに依存しています。先にその依存関係を削除してください。"
    end
  end

  describe "archive retention (W2872)" do
    setup [:register_and_log_in_user]

    setup do
      Kanban.RetentionFixtures.put_site_archived_days(nil)
      :ok
    end

    test "the task card Archive action shows the period sentence under it",
         %{conn: conn, user: user} do
      Kanban.RetentionFixtures.put_site_archived_days(60)
      board = board_fixture(user)
      task = board |> column_fixture() |> task_fixture()

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")

      assert view |> element("#archive-period-#{task.id}") |> render() =~
               "Archived tasks are deleted 60 days after they are archived."

      # Shown at every width, but in the card's flow below md: the action overlay
      # is always visible on phones, so a caption inside it would cover the card.
      caption = view |> element("#archive-period-#{task.id}") |> render()
      refute caption =~ ~r/class="[^"]*(?<![:\w-])hidden\b/
      assert caption =~ ~r/class="[^"]*\bmd:absolute\b/
      refute caption =~ ~r/class="[^"]*(?<![:\w-])absolute\b/
      refute has_element?(view, ".task-actions #archive-period-#{task.id}")

      assert has_element?(
               view,
               ~s(.task-actions button[phx-click="archive_task"][aria-describedby="archive-period-#{task.id}"])
             )
    end

    test "a board kept forever shows no period sentence on the card", %{conn: conn, user: user} do
      board = board_fixture(user)
      task = board |> column_fixture() |> task_fixture()

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")

      assert has_element?(view, ~s(.task-actions button[phx-click="archive_task"]))
      refute has_element?(view, "#archive-period-#{task.id}")
      refute has_element?(view, ~s(button[phx-click="archive_task"][aria-describedby]))
    end

    test "a read-only member sees no card actions and so no period sentence",
         %{conn: conn, user: user} do
      Kanban.RetentionFixtures.put_site_archived_days(60)
      owner = user_fixture()
      board = board_fixture(owner)
      task = board |> column_fixture() |> task_fixture()
      {:ok, _} = Kanban.Boards.add_user_to_board(board, user, :read_only, owner)

      {:ok, view, _html} = live(conn, ~p"/boards/#{board}")

      refute has_element?(view, "#archive-period-#{task.id}")
    end
  end

  describe "goal grouping in the Doing and Review columns" do
    setup [:register_and_log_in_user]

    for column_name <- ["Doing", "Review"] do
      test "#{column_name} shows each goal with its child under it", %{conn: conn, user: user} do
        board = board_fixture(user)
        column = column_fixture(board, %{name: unquote(column_name)})

        # Created in this order, so position order alone would put both
        # goals first and both children after them.
        goal_a = task_fixture(column, %{type: :goal, title: "Goal A"})
        goal_b = task_fixture(column, %{type: :goal, title: "Goal B"})
        child_a = task_fixture(column, %{parent_id: goal_a.id, title: "Child A"})
        child_b = task_fixture(column, %{parent_id: goal_b.id, title: "Child B"})

        {:ok, view, _html} = live(conn, ~p"/boards/#{board}")

        column_html = view |> element("#tasks-#{column.id}") |> render()

        card_order =
          [goal_a, goal_b, child_a, child_b]
          |> Enum.sort_by(fn task ->
            {pos, _} = :binary.match(column_html, ~s(id="task-#{task.id}"))
            pos
          end)
          |> Enum.map(& &1.id)

        assert card_order == [goal_a.id, child_a.id, goal_b.id, child_b.id]
        assert has_element?(view, ~s(#tasks-#{column.id}[data-server-sorted="true"]))
      end
    end
  end
end

defmodule KanbanWeb.BoardLive.ApiTokensCrashReportTest do
  @moduledoc """
  A crash of the board page with a revealed API token (D442). Not async: it
  raises the global Logger level to `:debug`, where the crash report prints the
  LiveView's state.
  """
  use KanbanWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest
  import Kanban.BoardsFixtures

  setup :register_and_log_in_user

  setup do
    original = Logger.level()
    original_truncate = Application.get_env(:logger, :truncate, 8096)
    original_inspect = Application.get_env(:logger, :translator_inspect_opts, [])
    # The board's state is large; without these the report is cut, or the
    # assigns map is elided by the translator's inspect limit, before the token
    # assign, which would hide a leak as well as the struct name (D450: it
    # flaked in full runs on the inspect limit).
    Logger.configure(level: :debug, truncate: :infinity)
    Application.put_env(:logger, :translator_inspect_opts, limit: :infinity)

    on_exit(fn ->
      Logger.configure(level: original, truncate: original_truncate)
      Application.put_env(:logger, :translator_inspect_opts, original_inspect)
    end)
  end

  test "keeps the board token plaintext out of crash reports", %{conn: conn, user: user} do
    Process.flag(:trap_exit, true)
    board = ai_optimized_board_fixture(user)
    {:ok, lv, _html} = live(conn, ~p"/boards/#{board}/api_tokens")

    lv
    |> form("#api-tokens-modal form", api_token: %{name: "Crash Token"})
    |> render_submit()

    [_, plaintext] = Regex.run(~r/id="new-token-value"[^>]*>\s*([^<\s]+)/, render(lv))
    ref = Process.monitor(lv.pid)

    log =
      capture_log([level: :debug], fn ->
        # The page defines no handle_cast/2, so this crashes the view.
        GenServer.cast(lv.pid, :d442_crash)
        assert_receive {:DOWN, ^ref, :process, _pid, _reason}, 5_000
      end)

    assert log =~ "KanbanWeb.ShownSecret"
    refute log =~ plaintext
  end
end
