defmodule KanbanWeb.TargetLive.ShowTest do
  @moduledoc """
  Mount + scoping contract tests for `KanbanWeb.TargetLive.Show` — the
  `/targets/:id` member-goals drill-down.
  """
  use KanbanWeb.ConnCase

  import Ecto.Query, only: [from: 2]
  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Repo
  alias Kanban.Targets
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks.Task

  defp goal_fixture(column, attrs) do
    task_fixture(column, Map.merge(%{type: :goal}, attrs))
  end

  # Creates a goal, then force-stamps a specific identifier (e.g. "G131") so a
  # test can assert numeric-vs-alphabetical render order. `identifier` is
  # server-injected and not castable, so set it directly via
  # `Ecto.Changeset.change/2`, which bypasses the cast allow-list.
  defp goal_with_identifier(column, identifier, attrs) do
    column
    |> goal_fixture(attrs)
    |> Ecto.Changeset.change(identifier: identifier)
    |> Repo.update!()
  end

  defp complete_task(task) do
    {:ok, done} =
      task
      |> Task.changeset(%{status: :completed, completed_at: DateTime.utc_now()})
      |> Repo.update()

    done
  end

  # A target whose single member goal is complete — the only state that derives
  # :complete, and therefore the only state that renders the Archive action.
  defp complete_target(scope, user, column) do
    target = delivery_target_fixture(user)
    goal = column |> goal_fixture(%{title: "Delivered Goal"}) |> complete_task()
    assert {:ok, _} = Targets.assign_goal(scope, goal, target)

    target
  end

  # archived_at is only castable through archive_changeset/2, so change/2 sets it
  # directly, bypassing the cast allow-list. This keeps the fixture independent
  # of the :complete derivation archive_target/2 requires, so a target can be
  # both :complete and archived — the state that isolates the archived gate.
  defp archive!(%DeliveryTarget{} = target) do
    target
    |> Ecto.Changeset.change(archived_at: DateTime.utc_now())
    |> Repo.update!()
  end

  defp count_occurrences(haystack, needle) do
    haystack |> String.split(needle) |> length() |> Kernel.-(1)
  end

  describe "mount/3 — happy path" do
    setup [:register_and_log_in_user]

    test "renders the target name and its member goals, each linking to the goal drill-down",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      goal = goal_fixture(column, %{title: "Ship the migration"})
      target = delivery_target_fixture(user, %{name: "Q3 Launch"})
      scope = Scope.for_user(user)

      assert {:ok, _} = Targets.assign_goal(scope, goal, target)

      {:ok, _live, html} = live(conn, ~p"/targets/#{target}")

      assert html =~ "Q3 Launch"
      assert html =~ "Ship the migration"
      assert html =~ goal.identifier
      # Each member goal links to its OWN board's goal drill-down.
      assert html =~ ~p"/boards/#{board}/goals/#{goal}"
    end

    test "renders an Edit link pointing to the target's edit page", %{conn: conn, user: user} do
      target = delivery_target_fixture(user, %{name: "Q3 Launch"})

      {:ok, _live, html} = live(conn, ~p"/targets/#{target}")

      assert html =~ ~p"/targets/#{target}/edit"
      assert html =~ "Edit target"
    end

    test "renders the goals grid (not the empty state) when the target has member goals",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      goal = goal_fixture(column, %{title: "Only Goal"})
      target = delivery_target_fixture(user)
      scope = Scope.for_user(user)
      assert {:ok, _} = Targets.assign_goal(scope, goal, target)

      {:ok, _live, html} = live(conn, ~p"/targets/#{target}")

      refute html =~ "No goals in this target yet."
      assert html =~ "Only Goal"
      assert html =~ "data-target-goals"
    end
  end

  describe "mount/3 — hero and goals table" do
    setup [:register_and_log_in_user]

    test "renders the TargetProgressHeader hero with the aggregate percentage",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      goal = goal_fixture(column, %{title: "Ship it"})
      # 1 of 2 children complete => 50%.
      _incomplete = task_fixture(column, %{parent_id: goal.id})
      complete_task(task_fixture(column, %{parent_id: goal.id}))

      target = delivery_target_fixture(user, %{name: "Q3 Launch"})
      scope = Scope.for_user(user)
      assert {:ok, _} = Targets.assign_goal(scope, goal, target)

      {:ok, _live, html} = live(conn, ~p"/targets/#{target}")

      assert html =~ "data-target-progress-header"
      assert html =~ "Q3 Launch"
      assert html =~ "50%"
      assert html =~ "1 of 2 complete"
    end

    test "renders one TargetGoalRow per member goal, each linking to its goal drill-down",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      goal_a = goal_fixture(column, %{title: "Goal Alpha"})
      goal_b = goal_fixture(column, %{title: "Goal Beta"})

      target = delivery_target_fixture(user)
      scope = Scope.for_user(user)
      assert {:ok, _} = Targets.assign_goal(scope, goal_a, target)
      assert {:ok, _} = Targets.assign_goal(scope, goal_b, target)

      {:ok, _live, html} = live(conn, ~p"/targets/#{target}")

      assert html =~ "Goal Alpha"
      assert html =~ "Goal Beta"
      assert count_occurrences(html, "data-target-goal-row") == 2
      assert html =~ ~p"/boards/#{board}/goals/#{goal_a}"
      assert html =~ ~p"/boards/#{board}/goals/#{goal_b}"
    end

    test "renders the goals table rows in ascending numeric identifier order",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      g131 = goal_with_identifier(column, "G131", %{title: "Goal 131"})
      g18 = goal_with_identifier(column, "G18", %{title: "Goal 18"})
      g9 = goal_with_identifier(column, "G9", %{title: "Goal 9"})

      target = delivery_target_fixture(user)
      scope = Scope.for_user(user)
      for goal <- [g131, g18, g9], do: assert({:ok, _} = Targets.assign_goal(scope, goal, target))

      {:ok, _live, html} = live(conn, ~p"/targets/#{target}")

      # Identifiers must appear in numeric (not alphabetical) order in the markup.
      # Read the identifier cells themselves: a bare substring search over the
      # whole page also matches random tokens (CSRF, phx-session) that can
      # contain "G18" and so land before the table.
      identifiers =
        html
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-target-goal-row] [data-goal-col='identifier']")
        |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))

      assert identifiers == ["G9", "G18", "G131"]
    end

    test "aggregates completed/total across multiple member goals in the hero",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)

      goal_a = goal_fixture(column, %{title: "Alpha"})
      complete_task(task_fixture(column, %{parent_id: goal_a.id}))
      _a_incomplete = task_fixture(column, %{parent_id: goal_a.id})

      goal_b = goal_fixture(column, %{title: "Beta"})
      complete_task(task_fixture(column, %{parent_id: goal_b.id}))

      target = delivery_target_fixture(user)
      scope = Scope.for_user(user)
      assert {:ok, _} = Targets.assign_goal(scope, goal_a, target)
      assert {:ok, _} = Targets.assign_goal(scope, goal_b, target)

      {:ok, _live, html} = live(conn, ~p"/targets/#{target}")

      # 2 of 3 across both goals => 67%.
      assert html =~ "2 of 3 complete"
      assert html =~ "67%"
    end

    test "renders an archived-but-finished goal as complete (100%), not understated (D124)",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      goal = goal_fixture(column, %{title: "Shipped and archived"})
      complete_task(task_fixture(column, %{parent_id: goal.id}))

      target = delivery_target_fixture(user, %{name: "Q3 Launch"})
      scope = Scope.for_user(user)
      assert {:ok, goal} = Targets.assign_goal(scope, goal, target)
      # Archiving cascades to the completed child and collapses the old view to
      # 0/0 — after the fix it must still read complete.
      {:ok, _} = Kanban.Tasks.archive_task(goal)

      {:ok, _live, html} = live(conn, ~p"/targets/#{target}")

      assert html =~ "Shipped and archived"
      assert html =~ "1 of 1 complete"
      assert html =~ "100%"
    end

    test "shows agent attribution in the owner column for an agent-completed, unassigned goal (D132)",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)

      goal =
        goal_fixture(column, %{
          title: "Agent-built goal",
          completed_by_agent: "Claude Sonnet 4.5"
        })

      target = delivery_target_fixture(user)
      scope = Scope.for_user(user)
      assert {:ok, _} = Targets.assign_goal(scope, goal, target)

      {:ok, _live, html} = live(conn, ~p"/targets/#{target}")

      assert html =~ "data-target-goal-row"
      assert html =~ "Claude Sonnet 4.5"
      refute html =~ "unassigned"
    end

    test "renders the hero at 0% and an empty table (no rows) for a memberless target the owner views",
         %{conn: conn, user: user} do
      target = delivery_target_fixture(user, %{name: "Empty Target"})

      {:ok, _live, html} = live(conn, ~p"/targets/#{target}")

      assert html =~ "data-target-progress-header"
      assert html =~ "Empty Target"
      assert html =~ "0%"
      assert html =~ "No goals in this target yet."
      refute html =~ "data-target-goal-row"
    end
  end

  describe "mount/3 — scoping" do
    setup [:register_and_log_in_user]

    test "redirects with a flash when the target's only goal is on an inaccessible board",
         %{conn: conn} do
      other_user = user_fixture()
      other_board = board_fixture(other_user)
      other_column = column_fixture(other_board)
      goal = goal_fixture(other_column, %{title: "Secret Goal"})
      target = delivery_target_fixture(other_user)
      other_scope = Scope.for_user(other_user)

      assert {:ok, _} = Targets.assign_goal(other_scope, goal, target)

      assert {:error, {:live_redirect, %{to: "/boards", flash: %{"error" => "Target not found"}}}} =
               live(conn, ~p"/targets/#{target}")
    end

    test "lists only the member goals on boards the viewer can access",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      visible_goal = goal_fixture(column, %{title: "Visible Goal"})

      other_user = user_fixture()
      other_board = board_fixture(other_user)
      other_column = column_fixture(other_board)
      hidden_goal = goal_fixture(other_column, %{title: "Hidden Goal"})

      target = delivery_target_fixture(user)
      scope = Scope.for_user(user)
      other_scope = Scope.for_user(other_user)
      assert {:ok, _} = Targets.assign_goal(scope, visible_goal, target)
      assert {:ok, _} = Targets.assign_goal(other_scope, hidden_goal, target)

      {:ok, _live, html} = live(conn, ~p"/targets/#{target}")

      assert html =~ "Visible Goal"
      refute html =~ "Hidden Goal"
    end
  end

  describe "mount/3 — read-only viewer" do
    setup [:register_and_log_in_user]

    # A colleague owns the target and two boards, one goal on each, and the
    # first goal is complete; the logged-in viewer is added to the boards in
    # `shared`. With `complete_second?` the target derives :complete.
    defp colleague_target(viewer, shared, complete_second? \\ false) do
      owner = user_fixture()
      owner_scope = Scope.for_user(owner)
      board_a = board_fixture(owner)
      board_b = board_fixture(owner)

      target = complete_target(owner_scope, owner, column_fixture(board_a))
      assign_second_goal(owner_scope, board_b, target, complete_second?)

      boards = %{a: board_a, b: board_b}

      for key <- shared do
        assert {:ok, _} = Kanban.Boards.add_user_to_board(boards[key], viewer, :read_only, owner)
      end

      %{target: target, owner: owner, board_b: board_b}
    end

    defp assign_second_goal(owner_scope, board, target, complete?) do
      goal = board |> column_fixture() |> goal_fixture(%{title: "Second Goal"})
      goal = if complete?, do: complete_task(goal), else: goal
      assert {:ok, _} = Targets.assign_goal(owner_scope, goal, target)
    end

    test "a viewer with access to every board sees the target and its goal rows but no Edit link and no Archive button",
         %{conn: conn, user: user} do
      %{target: target} = colleague_target(user, [:a, :b], true)

      {:ok, live, html} = live(conn, ~p"/targets/#{target}")

      assert html =~ target.name
      assert html =~ "Delivered Goal"
      assert html =~ "Second Goal"
      assert count_occurrences(html, "data-target-goal-row") == 2
      refute has_element?(live, ~s|a[href="/targets/#{target.id}/edit"]|)
      refute html =~ "Edit target"
      refute has_element?(live, "[data-archive-target]")
    end

    test "a user missing one member board is redirected to /boards with 'Target not found'",
         %{conn: conn, user: user} do
      %{target: target} = colleague_target(user, [:a])

      assert {:error, {:live_redirect, %{to: "/boards", flash: %{"error" => "Target not found"}}}} =
               live(conn, ~p"/targets/#{target}")
    end

    test "a viewer removed from one member board is refused on the next mount",
         %{conn: conn, user: user} do
      %{target: target, owner: owner, board_b: board_b} = colleague_target(user, [:a, :b])
      assert {:ok, _live, _html} = live(conn, ~p"/targets/#{target}")

      assert {:ok, _} = Kanban.Boards.remove_user_from_board(board_b, user, owner)

      assert {:error, {:live_redirect, %{to: "/boards", flash: %{"error" => "Target not found"}}}} =
               live(conn, ~p"/targets/#{target}")
    end

    test "a viewer pushing archive_target on a complete target is refused and the target stays active",
         %{conn: conn, user: user} do
      %{target: target} = colleague_target(user, [:a, :b], true)

      {:ok, live, _html} = live(conn, ~p"/targets/#{target}")
      render_click(live, "archive_target", %{})

      flash = assert_redirect(live, ~p"/boards")
      assert flash["error"] =~ "Target not found"
      assert Repo.get!(DeliveryTarget, target.id).archived_at == nil
    end

    test "a viewer opens an archived target read-only", %{conn: conn, user: user} do
      %{target: target} = colleague_target(user, [:a, :b], true)
      archive!(target)

      {:ok, live, html} = live(conn, ~p"/targets/#{target}")

      assert html =~ "Archived"
      refute html =~ "Edit target"
      refute has_element?(live, "[data-archive-target]")
    end
  end

  describe "leave_program event" do
    setup [:register_and_log_in_user]

    setup %{user: user} do
      column = user |> board_fixture() |> column_fixture()
      target = complete_target(Scope.for_user(user), user, column)
      program = Kanban.ProgramsFixtures.program_fixture(user_fixture(), %{name: "Their Program"})
      target = target |> Ecto.Changeset.change(program_id: program.id) |> Repo.update!()
      %{target: target, program: program}
    end

    test "the target's owner removes it from someone else's program",
         %{conn: conn, target: target} do
      {:ok, live, html} = live(conn, ~p"/targets/#{target}")
      assert has_element?(live, "[data-leave-program]")
      assert html =~ "Remove this target from its program?"

      html = live |> element("[data-leave-program]") |> render_click()

      assert html =~ "Target removed from its program"
      refute has_element?(live, "[data-leave-program]")
      assert is_nil(Repo.get!(DeliveryTarget, target.id).program_id)
    end

    test "is not offered for a target in no program", %{conn: conn, user: user} do
      column = user |> board_fixture() |> column_fixture()
      free = complete_target(Scope.for_user(user), user, column)

      {:ok, live, _html} = live(conn, ~p"/targets/#{free}")
      refute has_element?(live, "[data-leave-program]")
    end
  end

  describe "leave_program event — viewer" do
    setup [:register_and_log_in_user]

    test "a viewer sees no button, and a forged event leaves the target in its program",
         %{conn: conn, user: user} do
      %{target: target} = colleague_target(user, [:a, :b])
      program = Kanban.ProgramsFixtures.program_fixture(user)
      target |> Ecto.Changeset.change(program_id: program.id) |> Repo.update!()

      {:ok, live, _html} = live(conn, ~p"/targets/#{target}")
      refute has_element?(live, "[data-leave-program]")

      render_click(live, "leave_program", %{})

      flash = assert_redirect(live, ~p"/boards")
      assert flash["error"] =~ "Target not found"
      assert Repo.get!(DeliveryTarget, target.id).program_id == program.id
    end
  end

  describe "archive_target event" do
    setup [:register_and_log_in_user]

    test "renders the Archive button with a confirm prompt for a :complete target",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      target = complete_target(Scope.for_user(user), user, column)

      {:ok, live, html} = live(conn, ~p"/targets/#{target}")

      assert has_element?(live, "[data-archive-target]")
      assert has_element?(live, ~s|a[href="/targets/#{target.id}/edit"]|)
      assert html =~ "Archive target"
      # data-confirm gates the click browser-side. LiveViewTest cannot drive the
      # browser dialog, so the attribute's presence is the assertable proof —
      # the context re-checks regardless.
      assert html =~ "data-confirm"
      assert html =~ "Archive this target?"
    end

    test "does not render the Archive button for an incomplete (:on_track) target",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      scope = Scope.for_user(user)
      goal = goal_fixture(column, %{title: "Still Going"})
      target = delivery_target_fixture(user)
      assert {:ok, _} = Targets.assign_goal(scope, goal, target)

      {:ok, live, html} = live(conn, ~p"/targets/#{target}")

      refute has_element?(live, "[data-archive-target]")
      refute html =~ "Archive target"
    end

    test "does not render the Archive button for a memberless target, which derives :on_track",
         %{conn: conn, user: user} do
      target = delivery_target_fixture(user, %{name: "Empty Target"})

      {:ok, live, _html} = live(conn, ~p"/targets/#{target}")

      refute has_element?(live, "[data-archive-target]")
    end

    test "does not render the Archive button for a :missed target", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      scope = Scope.for_user(user)
      goal = goal_fixture(column, %{title: "Late Goal"})
      target = delivery_target_fixture(user, %{target_date: ~D[2020-01-01]})
      assert {:ok, _} = Targets.assign_goal(scope, goal, target)

      {:ok, live, _html} = live(conn, ~p"/targets/#{target}")

      refute has_element?(live, "[data-archive-target]")
    end

    test "archiving a complete target flashes success, stamps archived_at and navigates to /boards",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      target = complete_target(Scope.for_user(user), user, column)

      {:ok, live, _html} = live(conn, ~p"/targets/#{target}")

      # Driven through the real button, so this also proves the markup wires
      # phx-click correctly.
      live |> element("[data-archive-target]") |> render_click()
      flash = assert_redirect(live, ~p"/boards")

      assert flash["info"] =~ "Target archived successfully"
      assert %DateTime{} = Repo.get!(DeliveryTarget, target.id).archived_at
    end

    test "archiving an incomplete target is refused by the context and stays on the page",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      scope = Scope.for_user(user)
      goal = goal_fixture(column, %{title: "Still Going"})
      target = delivery_target_fixture(user)
      assert {:ok, _} = Targets.assign_goal(scope, goal, target)

      {:ok, live, _html} = live(conn, ~p"/targets/#{target}")

      # Fired directly: the button never renders in this state, so this proves
      # the context re-checks completeness rather than trusting the hidden
      # button.
      html = render_click(live, "archive_target", %{})

      assert html =~ "Only a complete target can be archived"
      assert render(live) =~ "Still Going"
      assert Repo.get!(DeliveryTarget, target.id).archived_at == nil
    end

    test "archiving a target that vanished after mount flashes not-found and navigates to /boards",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      target = complete_target(Scope.for_user(user), user, column)

      {:ok, live, _html} = live(conn, ~p"/targets/#{target}")

      # The target is deleted in another session between mount and click.
      # tasks.target_id is ON DELETE nilify_all, so the member goal survives.
      Repo.delete!(target)

      render_click(live, "archive_target", %{})
      flash = assert_redirect(live, ~p"/boards")

      assert flash["error"] =~ "Target not found"
    end
  end

  describe "archived target" do
    setup [:register_and_log_in_user]

    test "renders the archived indicator in the header", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      target = Scope.for_user(user) |> complete_target(user, column) |> archive!()

      {:ok, live, _html} = live(conn, ~p"/targets/#{target}")

      # Text-scoped to the pill itself: a page-wide `html =~ "Archived"` would
      # match unrelated copy and prove nothing about the indicator.
      assert has_element?(live, "[data-target-archived-indicator]", "Archived")
    end

    test "titles the archived indicator with the local archived time",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      target = Scope.for_user(user) |> complete_target(user, column) |> archive!()

      conn =
        Plug.Test.init_test_session(conn, %{"timezone" => "Pacific/Kiritimati", "locale" => "de"})

      {:ok, live, _html} = live(conn, ~p"/targets/#{target}")

      # The relative age stays the text; the absolute local time, in the
      # viewer's zone and language, is the title.
      assert live |> element("[data-target-archived-indicator]") |> render() =~
               ~r/title="[^"]+, \d{2}:\d{2} \+14"/
    end

    test "does not render the archived indicator for an active target",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      target = complete_target(Scope.for_user(user), user, column)

      {:ok, live, _html} = live(conn, ~p"/targets/#{target}")

      refute has_element?(live, "[data-target-archived-indicator]")
    end

    test "does not render the Archive button for an already-archived target",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      # Built :complete THEN archived, so the pre-existing :complete conjunct is
      # satisfied and only the new archived conjunct can be suppressing it.
      target = Scope.for_user(user) |> complete_target(user, column) |> archive!()

      {:ok, live, html} = live(conn, ~p"/targets/#{target}")

      refute has_element?(live, "[data-archive-target]")
      refute html =~ "Archive target"
    end

    test "the header back-link points at the archived listing", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      target = Scope.for_user(user) |> complete_target(user, column) |> archive!()

      {:ok, live, html} = live(conn, ~p"/targets/#{target}")

      assert has_element?(live, "[data-target-show] header a[href='#{~p"/targets/archived"}']")
      assert html =~ "Back to archived targets"
    end

    test "the header back-link still points at /boards for an active target",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      target = complete_target(Scope.for_user(user), user, column)

      {:ok, live, html} = live(conn, ~p"/targets/#{target}")

      # Exact href: ~p"/boards" is a prefix of the goal-row hrefs, so a bare
      # `html =~` substring check would pass vacuously.
      assert has_element?(live, "[data-target-show] header a[href='#{~p"/boards"}']")
      refute has_element?(live, "[data-target-show] header a[href='#{~p"/targets/archived"}']")
      assert html =~ "Back to boards"
    end
  end

  describe "dependencies" do
    setup [:register_and_log_in_user]

    setup %{user: user} do
      board = board_fixture(user)
      %{column: column_fixture(board)}
    end

    # A target owned by `user` with one open goal, so the page can open for a
    # viewer of `column`'s board.
    defp target_with_goal(user, column, attrs) do
      goal = goal_fixture(column, %{title: "Goal #{System.unique_integer([:positive])}"})
      task_fixture(column, %{parent_id: goal.id})
      target = delivery_target_fixture(user, attrs)
      scope = Scope.for_user(user)
      assert {:ok, _} = Targets.assign_goal(scope, goal, target)
      target
    end

    test "Target show page lists Depends on and Blocks for a user with no flag gates",
         %{conn: conn, user: user, column: column} do
      target = target_with_goal(user, column, %{name: "Launch"})
      predecessor = target_with_goal(user, column, %{name: "Platform"})
      dependent = target_with_goal(user, column, %{name: "Rollout"})
      hidden = delivery_target_fixture(user_fixture(), %{name: "Secret Project"})
      target_dependency_fixture(target, predecessor)
      target_dependency_fixture(target, hidden)
      target_dependency_fixture(dependent, target)

      {:ok, view, html} = live(conn, ~p"/targets/#{target}")

      assert has_element?(view, "[data-predecessors] [data-target-id='#{predecessor.id}']")
      assert has_element?(view, "[data-predecessors] [data-target-status]")
      assert has_element?(view, "[data-dependents] [data-target-id='#{dependent.id}']")
      assert has_element?(view, "[data-hidden-predecessors]", "1 target you cannot see")
      refute has_element?(view, "[data-hidden-dependents]")
      refute html =~ "Secret Project"
      refute has_element?(view, "[data-target-id='#{hidden.id}']")
    end

    test "a date before a predecessor's estimate shows a warning",
         %{conn: conn, user: user, column: column} do
      target = target_with_goal(user, column, %{target_date: ~D[2027-01-31]})
      late = target_with_goal(user, column, %{name: "Platform", target_date: ~D[2027-06-30]})
      Kanban.ForecastsFixtures.target_forecast_fixture(late, ~D[2027-03-01])
      target_dependency_fixture(target, late)

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")

      assert has_element?(view, "[data-dependency-warning] [data-late-predecessor='#{late.id}']")
    end

    test "an archived target shows its predecessor but no warning, on its page and its form",
         %{conn: conn, user: user, column: column} do
      target = target_with_goal(user, column, %{target_date: ~D[2027-01-31]})
      late = target_with_goal(user, column, %{name: "Platform", target_date: ~D[2027-06-30]})
      Kanban.ForecastsFixtures.target_forecast_fixture(late, ~D[2027-03-01])
      target_dependency_fixture(target, late)

      target
      |> Ecto.Changeset.change(archived_at: DateTime.utc_now())
      |> Kanban.Repo.update!()

      for path <- [~p"/targets/#{target}", ~p"/targets/#{target}/edit"] do
        {:ok, view, html} = live(conn, path)
        assert html =~ "Platform"
        refute has_element?(view, "[data-dependency-warning]")
      end
    end

    test "a non-owner sees the lists but no controls",
         %{conn: conn, user: viewer} do
      owner = user_fixture()
      board = board_fixture(owner)
      assert {:ok, _} = Kanban.Boards.add_user_to_board(board, viewer, :read_only, owner)
      column = column_fixture(board)
      target = target_with_goal(owner, column, %{name: "Launch"})
      predecessor = target_with_goal(owner, column, %{name: "Platform"})
      target_dependency_fixture(target, predecessor)

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")

      assert has_element?(view, "[data-predecessors] [data-target-id='#{predecessor.id}']")
      refute has_element?(view, "[data-target-dependencies] button")
    end

    test "a target with no dependencies says so in both lists",
         %{conn: conn, user: user, column: column} do
      target = target_with_goal(user, column, %{})

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")

      section = "[data-target-dependencies]"
      assert has_element?(view, section, "This target does not depend on any other target.")
      assert has_element?(view, section, "No target depends on this one.")
      refute has_element?(view, "[data-predecessors]")
      refute has_element?(view, "[data-dependents]")
      refute has_element?(view, "[data-target-waiting-on]")
    end

    test "the header says which predecessor moved the estimate (W3164)",
         %{conn: conn, user: user, column: column} do
      target = target_with_goal(user, column, %{name: "Launch"})
      predecessor = target_with_goal(user, column, %{name: "Platform"})
      Kanban.ForecastsFixtures.target_forecast_fixture(predecessor, ~D[2027-03-01])
      target_dependency_fixture(target, predecessor)

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")

      assert has_element?(
               view,
               "[data-target-progress-header] [data-target-waiting-on]",
               "Waits on Platform (est. Mar 1, 2027)"
             )
    end

    test "the header never names a predecessor the viewer cannot see (W3164)",
         %{conn: conn, user: user, column: column} do
      target = target_with_goal(user, column, %{name: "Launch"})
      # Work left on a board the viewer cannot reach, so it is not complete.
      stranger = user_fixture()

      hidden =
        target_with_goal(stranger, column_fixture(board_fixture(stranger)), %{
          name: "Secret Project"
        })

      Kanban.ForecastsFixtures.target_forecast_fixture(hidden, ~D[2027-03-01])
      target_dependency_fixture(target, hidden)

      {:ok, view, html} = live(conn, ~p"/targets/#{target}")

      assert has_element?(
               view,
               "[data-target-waiting-on]",
               "Waits on another target (est. Mar 1, 2027)"
             )

      refute html =~ "Secret Project"
    end
  end

  describe "why this target is at risk" do
    setup [:register_and_log_in_user]

    # A target_date close enough that, with a long-ago inserted_at, the elapsed
    # calendar share outruns the (zero) work share -> :at_risk.
    defp soon_target_date, do: Date.add(Date.utc_today(), 20)

    defp backdate_inserted(%DeliveryTarget{id: id}) do
      from(t in DeliveryTarget, where: t.id == ^id)
      |> Repo.update_all(set: [inserted_at: ~N[2020-01-01 00:00:00]])
    end

    # An at-risk target of `user` (created long ago, due soon) whose goal
    # "Ship the API", on `board_owner`'s board, has one child; `child_attrs`
    # sets the child's state.
    defp at_risk_target(user, child_attrs, board_owner \\ nil) do
      doing = (board_owner || user) |> board_fixture() |> column_fixture(%{name: "Doing"})
      target = delivery_target_fixture(user, %{name: "Launch", target_date: soon_target_date()})
      backdate_inserted(target)
      goal = goal_fixture(doing, %{title: "Ship the API"})
      {:ok, goal} = Kanban.Tasks.update_task(goal, %{target_id: target.id})

      {:ok, _} =
        doing
        |> task_fixture()
        |> Kanban.Tasks.update_task(Map.put(child_attrs, :parent_id, goal.id))

      %{target: target, goal: goal}
    end

    # The reason markers the explainer renders (goal, agent, slip, lag,
    # predecessor), in render order, so two pages can be compared.
    defp risk_reasons(html) do
      ~r/data-target-risk-(goal|agent|slip|lag|predecessor)="([^"]*)"/
      |> Regex.scan(html, capture: :all_but_first)
      |> Enum.map(fn [kind, value] -> "#{kind}=#{value}" end)
    end

    defp stuck_agent_attrs(name \\ "Ada") do
      %{
        created_by_agent: name,
        status: :in_progress,
        claimed_at: DateTime.add(DateTime.utc_now(), -90 * 60, :second)
      }
    end

    # The heartbeat `update_task/2` cannot write: the agent's task last signalled
    # 45 minutes ago, three hours into its claim.
    defp heartbeat_silent!(name) do
      now = DateTime.utc_now()

      {1, _} =
        from(t in Kanban.Tasks.Task, where: t.created_by_agent == ^name)
        |> Repo.update_all(
          set: [
            claimed_at: now |> DateTime.add(-180, :minute) |> DateTime.truncate(:second),
            last_signal_at: DateTime.add(now, -45, :minute)
          ]
        )
    end

    # A target of `owner` with an open goal on `owner`'s own board and a stored
    # estimate `days` from today.
    defp open_target(owner, attrs, days) do
      column = owner |> board_fixture() |> column_fixture(%{name: "Doing"})
      target = delivery_target_fixture(owner, attrs)
      goal = goal_fixture(column, %{})
      {:ok, _} = Kanban.Tasks.update_task(goal, %{target_id: target.id})
      task_fixture(column, %{parent_id: goal.id})
      Kanban.ForecastsFixtures.target_forecast_fixture(target, Date.add(Date.utc_today(), days))
      target
    end

    # A dependent estimated past its date, waiting on a later predecessor.
    defp predecessor_late(user, predecessor_owner) do
      dependent = open_target(user, %{name: "Launch", target_date: soon_target_date()}, 90)
      predecessor = open_target(predecessor_owner, %{name: "Platform"}, 60)
      target_dependency_fixture(dependent, predecessor)
      dependent
    end

    test "Target page shows stalled goals and stalling agents for an at-risk target",
         %{conn: conn, user: user} do
      %{target: target, goal: goal} = at_risk_target(user, stuck_agent_attrs())

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")

      assert has_element?(view, "[data-target-risk-explainer] h2", "Why this target is at risk")
      refute has_element?(view, "[data-target-risk-explainer] h2", "Why targets are at risk")
      assert has_element?(view, "[data-target-risk-card='#{target.id}']")
      assert has_element?(view, "[data-target-risk-goal='#{goal.id}']", "Ship the API")
      assert has_element?(view, "[data-target-risk-agent='Ada']")
      assert has_element?(view, "[data-target-risk-reason='stuck']", "Stuck")
      refute has_element?(view, "[data-target-risk-reason='silent']")
    end

    test "Target page names a heartbeating stuck agent Silent, not Stuck",
         %{conn: conn, user: user} do
      %{target: target} = at_risk_target(user, stuck_agent_attrs())
      heartbeat_silent!("Ada")

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")

      assert has_element?(view, "[data-target-risk-agent='Ada']")
      assert has_element?(view, "[data-target-risk-reason='silent']", "Silent")
      refute has_element?(view, "[data-target-risk-reason='stuck']")
      refute render(view) =~ "Stuck"
    end

    test "Target page shows the section under the progress header", %{conn: conn, user: user} do
      %{target: target} = at_risk_target(user, stuck_agent_attrs())

      {:ok, _view, html} = live(conn, ~p"/targets/#{target}")

      [before_section | _] = String.split(html, "data-target-risk-explainer")
      assert before_section =~ "data-target-progress-header"
    end

    test "Target page shows the estimate past the date", %{conn: conn, user: user} do
      target = open_target(user, %{name: "Launch", target_date: soon_target_date()}, 90)

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")

      assert has_element?(view, "[data-target-risk-slip='#{target.id}']")
      refute has_element?(view, "[data-target-risk-lag='#{target.id}']")
    end

    test "Target page shows the calendar-lag reason with no estimate",
         %{conn: conn, user: user} do
      %{target: target} = at_risk_target(user, %{})

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")

      assert has_element?(view, "[data-target-risk-lag='#{target.id}']")
      refute has_element?(view, "[data-target-risk-slip='#{target.id}']")
    end

    test "Target page names the predecessor the target waits on",
         %{conn: conn, user: user} do
      dependent = predecessor_late(user, user)

      {:ok, view, _html} = live(conn, ~p"/targets/#{dependent}")

      assert has_element?(view, "[data-target-risk-predecessor='#{dependent.id}']", "Platform")
    end

    test "Target page never names a predecessor the viewer cannot see",
         %{conn: conn, user: user} do
      dependent = predecessor_late(user, user_fixture())

      {:ok, view, _html} = live(conn, ~p"/targets/#{dependent}")

      assert has_element?(view, "[data-target-risk-predecessor='#{dependent.id}']")
      refute has_element?(view, "[data-target-risk-predecessor='#{dependent.id}']", "Platform")
    end

    test "Target page shows no section for an on-track target", %{conn: conn, user: user} do
      doing = user |> board_fixture() |> column_fixture(%{name: "Doing"})
      # A date far ahead, so the target stays on track rather than reading
      # :missed (which the explainer also hides) once a fixed default passes.
      target =
        delivery_target_fixture(user, %{target_date: Date.add(Date.utc_today(), 365)})

      goal = goal_fixture(doing, %{})
      {:ok, _} = Kanban.Tasks.update_task(goal, %{target_id: target.id})

      {:ok, _} =
        doing
        |> task_fixture()
        |> Kanban.Tasks.update_task(%{
          created_by_agent: "Ada",
          parent_id: goal.id,
          status: :in_progress
        })

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")

      refute has_element?(view, "[data-target-risk-explainer]")
    end

    test "Target page shows no section for an archived target", %{conn: conn, user: user} do
      %{target: target} = at_risk_target(user, stuck_agent_attrs())
      archive!(target)

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")

      assert has_element?(view, "[data-target-archived-indicator]")
      refute has_element?(view, "[data-target-risk-explainer]")
    end

    test "Target page shows no section when no member goal is visible to the viewer",
         %{conn: conn, user: user} do
      # The viewer owns the target, but its only goal is on a board they cannot see.
      %{target: target} = at_risk_target(user, stuck_agent_attrs(), user_fixture())

      {:ok, view, html} = live(conn, ~p"/targets/#{target}")

      refute has_element?(view, "[data-target-risk-explainer]")
      refute html =~ "Ship the API"
    end

    # W3183: the reasons are on the target page alone; /agents shows none.
    test "Target page gives the reasons for one target, which /agents no longer shows",
         %{conn: conn, user: user} do
      %{target: target} = at_risk_target(user, stuck_agent_attrs())

      {:ok, _view, target_html} = live(conn, ~p"/targets/#{target}")
      {:ok, _view, agents_html} = live(conn, ~p"/agents")

      reasons = risk_reasons(target_html)
      assert Enum.any?(reasons, &String.starts_with?(&1, "agent="))
      assert risk_reasons(agents_html) == []
    end

    test "Target page shows a stalled subagent, which /agents no longer lists as a reason",
         %{conn: conn, user: user} do
      %{target: target, goal: goal} =
        at_risk_target(user, stuck_agent_attrs("Claude (stride:task-runner)"))

      {:ok, view, target_html} = live(conn, ~p"/targets/#{target}")
      {:ok, _view, agents_html} = live(conn, ~p"/agents")

      assert has_element?(view, "[data-target-risk-goal='#{goal.id}'] [data-target-risk-agent]")
      assert "agent=Claude (stride:task-runner)" in risk_reasons(target_html)
      assert risk_reasons(agents_html) == []
    end

    test "Target page archived while open keeps rendering and drops the section on reload",
         %{conn: conn, user: user} do
      %{target: target} = at_risk_target(user, stuck_agent_attrs())
      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")
      assert has_element?(view, "[data-target-risk-explainer]")

      archive!(target)

      # The page subscribes to nothing, so the open page is not refreshed (as
      # the moduledoc says of a second tab); it must still render, and a reload
      # shows the archived target with no section.
      assert render(view) =~ "data-target-progress-header"
      {:ok, reloaded, _html} = live(conn, ~p"/targets/#{target}")
      assert has_element?(reloaded, "[data-target-archived-indicator]")
      refute has_element?(reloaded, "[data-target-risk-explainer]")
    end

    test "Target page in another locale shows the translated heading",
         %{conn: conn, user: user} do
      %{target: target} = at_risk_target(user, stuck_agent_attrs())
      conn = Plug.Test.init_test_session(conn, %{"locale" => "de"})

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")

      assert has_element?(
               view,
               "[data-target-risk-explainer] h2",
               "Warum diese Zielvorgabe gefährdet ist"
             )
    end
  end

  describe "interventions on the target page" do
    setup [:register_and_log_in_user]

    # An at-risk target of `target_owner` whose goal "Ship the API", on
    # `board_owner`'s board, is stalled by a stuck agent. The board has Backlog
    # and Ready columns so a test can add not-started children.
    defp stalled_goal(board_owner, target_owner) do
      board = board_fixture(board_owner)
      doing = column_fixture(board, %{name: "Doing"})
      ready = column_fixture(board, %{name: "Ready"})

      target =
        delivery_target_fixture(target_owner, %{name: "Launch", target_date: soon_target_date()})

      backdate_inserted(target)
      goal = goal_fixture(doing, %{title: "Ship the API"})
      {:ok, goal} = Kanban.Tasks.update_task(goal, %{target_id: target.id})

      {:ok, _} =
        doing
        |> task_fixture()
        |> Kanban.Tasks.update_task(Map.put(stuck_agent_attrs(), :parent_id, goal.id))

      %{board: board, ready: ready, target: target, goal: goal}
    end

    # A board member who can be offered as the goal's new owner.
    defp board_member(board, board_owner, access \\ :modify) do
      member = user_fixture()
      {:ok, _} = Kanban.Boards.add_user_to_board(board, member, access, board_owner)
      member
    end

    defp open_reassign(view, goal) do
      view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()
    end

    # Another person's change, of which the page does not hear.
    defp set(task, changes), do: task |> Ecto.Changeset.change(changes) |> Repo.update!()

    defp submit_reassign(view, user) do
      view
      |> form("#reassign-form", %{"assigned_to_id" => to_string(user.id)})
      |> render_submit()
    end

    # Polls until the undo affordance's timed clear has rendered, up to 5 s;
    # refutes on the last try so a clear that never comes still fails.
    defp assert_undo_cleared(view, attempts \\ 250)
    defp assert_undo_cleared(view, 0), do: refute(render(view) =~ "data-undo-affordance")

    defp assert_undo_cleared(view, attempts) do
      if render(view) =~ "data-undo-affordance" do
        Process.sleep(20)
        assert_undo_cleared(view, attempts - 1)
      else
        :ok
      end
    end

    test "Target page reassigns a stalled goal for a permitted viewer",
         %{conn: conn, user: user} do
      %{board: board, ready: ready, target: target, goal: goal} = stalled_goal(user, user)
      other = board_member(board, user)
      ready_child = task_fixture(ready, %{parent_id: goal.id})

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")
      assert has_element?(view, ~s([data-reassign-trigger="#{goal.id}"]))

      open_reassign(view, goal)
      # D498: the dialog renders in the layout's :modals slot, outside <main>.
      assert has_element?(view, "#app-shell > #reassign-goal-modal")

      html = submit_reassign(view, other)

      assert html =~ "Reassigned 2 tasks."
      assert Repo.get!(Task, goal.id).assigned_to_id == other.id
      assert Repo.get!(Task, ready_child.id).assigned_to_id == other.id
      refute has_element?(view, "#reassign-goal-modal")
      assert has_element?(view, "[data-undo-trigger]")
      # The section is reloaded and still shows the stalled goal.
      assert has_element?(view, "[data-target-risk-goal='#{goal.id}']")
    end

    test "Target page confirm after the goal moved off the target reloads without it",
         %{conn: conn, user: user} do
      %{board: board, target: target, goal: goal} = stalled_goal(user, user)
      other = board_member(board, user)

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")
      open_reassign(view, goal)

      # Pull the Rug: the goal leaves the target while its dialog is open.
      {:ok, _} = Task |> Repo.get!(goal.id) |> Kanban.Tasks.update_task(%{target_id: nil})
      submit_reassign(view, other)

      # The write is still authorized on the goal's own board, exactly as on
      # /agents; the page reloads and the goal is no longer on this target.
      refute has_element?(view, "#reassign-goal-modal")
      refute has_element?(view, "[data-target-risk-goal='#{goal.id}']")
      refute has_element?(view, ~s([data-reassign-trigger="#{goal.id}"]))
      refute has_element?(view, "[data-target-goal-row]", "Ship the API")
    end

    test "Target page reprioritizes a stalled goal for a permitted viewer",
         %{conn: conn, user: user} do
      %{ready: ready, target: target, goal: goal} = stalled_goal(user, user)
      ready_child = task_fixture(ready, %{parent_id: goal.id, priority: :low})

      critical_dot = "background: #{KanbanWeb.TaskTokens.priority_color(:critical)}"
      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")
      refute view |> element("[data-target-goal-row]") |> render() =~ critical_dot

      view |> element(~s([data-reprioritize-trigger="#{goal.id}"])) |> render_click()
      assert has_element?(view, "#app-shell > #reprioritize-goal-modal")

      html = view |> form("#reprioritize-form", %{"priority" => "critical"}) |> render_submit()

      assert html =~ "Reprioritized 2 tasks."
      assert Repo.get!(Task, goal.id).priority == :critical
      assert Repo.get!(Task, ready_child.id).priority == :critical
      refute has_element?(view, "#reprioritize-goal-modal")
      # The goal table is reloaded too, so the goal's priority dot is critical.
      assert view |> element("[data-target-goal-row]") |> render() =~ critical_dot
    end

    test "Target page cancel closes the dialog without changing owners",
         %{conn: conn, user: user} do
      %{target: target, goal: goal} = stalled_goal(user, user)

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")
      open_reassign(view, goal)
      render_click(view, "cancel_reassign", %{})

      refute has_element?(view, "#reassign-goal-modal")
      assert Repo.get!(Task, goal.id).assigned_to_id == nil
    end

    test "Target page undo reverts a reassign within the window", %{conn: conn, user: user} do
      %{board: board, ready: ready, target: target, goal: goal} = stalled_goal(user, user)
      other = board_member(board, user)
      ready_child = task_fixture(ready, %{parent_id: goal.id})

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")
      open_reassign(view, goal)
      submit_reassign(view, other)

      html = view |> element("[data-undo-trigger]") |> render_click()

      assert html =~ "Undone: restored 2 tasks."
      assert Repo.get!(Task, goal.id).assigned_to_id == nil
      assert Repo.get!(Task, ready_child.id).assigned_to_id == nil
      refute has_element?(view, "[data-undo-affordance]")
    end

    test "undo of a reassign restores the owners tasks had when it was confirmed, not when its dialog opened",
         %{conn: conn, user: user} do
      %{board: board, ready: ready, target: target, goal: goal} = stalled_goal(user, user)
      [other, between] = for _ <- 1..2, do: board_member(board, user)
      changed = task_fixture(ready, %{parent_id: goal.id})

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")
      open_reassign(view, goal)

      # While the dialog is open the goal and a task get an owner and a task is added.
      for task <- [goal, changed],
          do: Task |> Repo.get!(task.id) |> set(assigned_to_id: between.id)

      added = task_fixture(ready, %{parent_id: goal.id, assigned_to_id: between.id})

      submit_reassign(view, other)
      assert Repo.get!(Task, added.id).assigned_to_id == other.id

      html = view |> element("[data-undo-trigger]") |> render_click()

      assert html =~ "Undone: restored 3 tasks."

      for task <- [goal, changed, added],
          do: assert(Repo.get!(Task, task.id).assigned_to_id == between.id)
    end

    test "undo of a reprioritize restores the priority of a task added while its dialog was open",
         %{conn: conn, user: user} do
      %{ready: ready, target: target, goal: goal} = stalled_goal(user, user)

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")
      view |> element(~s([data-reprioritize-trigger="#{goal.id}"])) |> render_click()

      Task |> Repo.get!(goal.id) |> set(priority: :high)
      added = task_fixture(ready, %{parent_id: goal.id, priority: :low})

      view |> form("#reprioritize-form", %{"priority" => "critical"}) |> render_submit()
      html = view |> element("[data-undo-trigger]") |> render_click()

      assert html =~ "Undone: restored 2 tasks."
      assert Repo.get!(Task, goal.id).priority == :high
      assert Repo.get!(Task, added.id).priority == :low
    end

    test "a goal set to the chosen value and back while its dialog was open still gets it",
         %{conn: conn, user: user} do
      %{board: board, target: target, goal: goal} = stalled_goal(user, user)
      other = board_member(board, user)
      Task |> Repo.get!(goal.id) |> set(assigned_to_id: other.id, priority: :critical)

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")
      open_reassign(view, goal)
      Task |> Repo.get!(goal.id) |> set(assigned_to_id: nil)
      submit_reassign(view, other)
      assert Repo.get!(Task, goal.id).assigned_to_id == other.id

      view |> element(~s([data-reprioritize-trigger="#{goal.id}"])) |> render_click()
      Task |> Repo.get!(goal.id) |> set(priority: :low)
      view |> form("#reprioritize-form", %{"priority" => "critical"}) |> render_submit()
      assert Repo.get!(Task, goal.id).priority == :critical
    end

    test "Target page undo is gone after the window", %{conn: conn, user: user} do
      Application.put_env(:kanban, :undo_window_ms, 40)
      on_exit(fn -> Application.delete_env(:kanban, :undo_window_ms) end)

      %{board: board, target: target, goal: goal} = stalled_goal(user, user)
      other = board_member(board, user)

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")
      open_reassign(view, goal)

      # The submit's own render is built before the 40 ms clear can fire.
      assert submit_reassign(view, other) =~ "data-undo-affordance"

      assert_undo_cleared(view)

      # A forged undo after the window is a no-op: the goal keeps its new owner.
      render_click(view, "undo_intervention", %{})
      assert Repo.get!(Task, goal.id).assigned_to_id == other.id
    end

    test "Target page hides the controls from a viewer without permission",
         %{conn: conn, user: member} do
      board_owner = user_fixture()
      %{board: board, target: target, goal: goal} = stalled_goal(board_owner, board_owner)
      {:ok, _} = Kanban.Boards.add_user_to_board(board, member, :modify, board_owner)

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")

      # The member can read the section, but can_intervene?/2 is false.
      assert has_element?(view, "[data-target-risk-goal='#{goal.id}']")
      refute has_element?(view, ~s([data-reassign-trigger="#{goal.id}"]))
      refute has_element?(view, ~s([data-reprioritize-trigger="#{goal.id}"]))
    end

    test "Target page refuses a forged open_reassign event", %{conn: conn, user: member} do
      board_owner = user_fixture()
      %{board: board, target: target, goal: goal} = stalled_goal(board_owner, board_owner)
      {:ok, _} = Kanban.Boards.add_user_to_board(board, member, :modify, board_owner)

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")

      html = render_click(view, "open_reassign", %{"goal-id" => to_string(goal.id)})
      assert html =~ "You are not allowed to reassign this goal."
      refute has_element?(view, "#reassign-goal-modal")

      html = render_click(view, "open_reprioritize", %{"goal-id" => to_string(goal.id)})
      assert html =~ "You are not allowed to reprioritize this goal."
      refute has_element?(view, "#reprioritize-goal-modal")

      # A confirm with no open dialog changes nothing.
      render_click(view, "confirm_reassign", %{"assigned_to_id" => to_string(member.id)})
      assert Repo.get!(Task, goal.id).assigned_to_id == nil
    end

    test "Target page refuses a goal that is not stalled on this target",
         %{conn: conn, user: user} do
      %{target: target} = stalled_goal(user, user)
      %{goal: elsewhere} = stalled_goal(user, user)

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")

      # The viewer may intervene on the other target's goal, but this page only
      # resolves ids against its own stalled goals.
      for goal_id <- [to_string(elsewhere.id), "not-an-id", "#{elsewhere.id}abc"] do
        html = render_click(view, "open_reassign", %{"goal-id" => goal_id})
        assert html =~ "You are not allowed to reassign this goal."
        refute has_element?(view, "#reassign-goal-modal")
      end
    end

    test "Target page refuses a confirm after the viewer's board access was revoked",
         %{conn: conn, user: target_owner} do
      board_owner = user_fixture()
      %{board: board, target: target, goal: goal} = stalled_goal(board_owner, target_owner)
      {:ok, _} = Kanban.Boards.add_user_to_board(board, target_owner, :modify, board_owner)
      other = board_member(board, board_owner)

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")
      open_reassign(view, goal)

      {:ok, _} = Kanban.Boards.remove_user_from_board(board, target_owner, board_owner)

      assert submit_reassign(view, other) =~ "You are not allowed to reassign this goal."
      refute has_element?(view, "#reassign-goal-modal")
      assert Repo.get!(Task, goal.id).assigned_to_id == nil
    end

    # Ported from /agents in W3183, when its interventions left that page.
    test "Target page refuses an undo after the viewer's board access was revoked",
         %{conn: conn, user: target_owner} do
      board_owner = user_fixture()
      %{board: board, target: target, goal: goal} = stalled_goal(board_owner, target_owner)
      {:ok, _} = Kanban.Boards.add_user_to_board(board, target_owner, :modify, board_owner)
      other = board_member(board, board_owner)

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")
      open_reassign(view, goal)
      assert submit_reassign(view, other) =~ "data-undo-affordance"

      {:ok, _} = Kanban.Boards.remove_user_from_board(board, target_owner, board_owner)

      html = view |> element("[data-undo-trigger]") |> render_click()

      assert html =~ "You are no longer allowed to undo this change."
      assert Repo.get!(Task, goal.id).assigned_to_id == other.id
    end

    test "Two viewers reassigning one goal leave the second with the existing refusal",
         %{conn: conn, user: board_owner} do
      target_owner = user_fixture()

      %{board: board, ready: ready, target: target, goal: goal} =
        stalled_goal(board_owner, target_owner)

      {:ok, _} = Kanban.Boards.add_user_to_board(board, target_owner, :modify, board_owner)
      first_pick = board_member(board, board_owner)
      second_pick = board_member(board, board_owner)
      child = task_fixture(ready, %{parent_id: goal.id})

      {:ok, first, _html} = live(conn, ~p"/targets/#{target}")
      second_conn = log_in_user(Phoenix.ConnTest.build_conn(), target_owner)
      {:ok, second, _html} = live(second_conn, ~p"/targets/#{target}")

      open_reassign(first, goal)
      open_reassign(second, goal)

      assert submit_reassign(first, first_pick) =~ "Reassigned 2 tasks."

      # The first owner starts the child before the second viewer confirms; the
      # second write skips it by name rather than taking it away.
      child |> Ecto.Changeset.change(status: :in_progress) |> Repo.update!()

      html = submit_reassign(second, second_pick)

      assert html =~ "Skipped 1 task already claimed: #{child.identifier}."
      assert Repo.get!(Task, child.id).assigned_to_id == first_pick.id
    end
  end

  # The shared KanbanWeb.AgentsLive.Interventions branches these cover were
  # tested through /agents until W3183 took the interventions off that page;
  # the target page is now their only caller.
  describe "intervention refusals and prompts on the target page (W3183)" do
    setup [:register_and_log_in_user]

    test "Target page prompts for an owner when none or a non-integer id is chosen",
         %{conn: conn, user: user} do
      %{target: target, goal: goal} = stalled_goal(user, user)
      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")
      open_reassign(view, goal)

      for assigned_to_id <- ["", "abc"] do
        html = render_submit(view, "confirm_reassign", %{"assigned_to_id" => assigned_to_id})
        assert html =~ "Choose a new owner first."
      end

      assert Repo.get!(Task, goal.id).assigned_to_id == nil
    end

    test "Target page refuses a reassign to a user who is not on the board",
         %{conn: conn, user: user} do
      %{target: target, goal: goal} = stalled_goal(user, user)
      outsider = user_fixture()
      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")
      open_reassign(view, goal)

      html =
        render_submit(view, "confirm_reassign", %{"assigned_to_id" => to_string(outsider.id)})

      assert html =~ "That user is not a member of this board."
      assert Repo.get!(Task, goal.id).assigned_to_id == nil
    end

    test "Target page prompts for a priority when none is chosen and refuses an invalid one",
         %{conn: conn, user: user} do
      %{target: target, goal: goal} = stalled_goal(user, user)
      original = Repo.get!(Task, goal.id).priority
      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")
      view |> element(~s([data-reprioritize-trigger="#{goal.id}"])) |> render_click()

      assert render_submit(view, "confirm_reprioritize", %{"priority" => ""}) =~
               "Choose a new priority first."

      assert render_submit(view, "confirm_reprioritize", %{"priority" => "bogus"}) =~
               "That is not a valid priority."

      assert Repo.get!(Task, goal.id).priority == original
    end

    test "Target page reprioritize names a child claimed since the dialog opened",
         %{conn: conn, user: user} do
      %{target: target, goal: goal, ready: ready} = stalled_goal(user, user)
      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")
      view |> element(~s([data-reprioritize-trigger="#{goal.id}"])) |> render_click()

      claimed = task_fixture(ready, %{parent_id: goal.id, status: :in_progress, priority: :low})

      html = view |> form("#reprioritize-form", %{"priority" => "critical"}) |> render_submit()

      assert html =~ "Skipped"
      assert html =~ claimed.identifier
      assert Repo.get!(Task, claimed.id).priority == :low
    end

    test "Target page ignores a forged confirm_reprioritize with no open dialog",
         %{conn: conn, user: member} do
      board_owner = user_fixture()
      %{board: board, target: target, goal: goal} = stalled_goal(board_owner, board_owner)
      {:ok, _} = Kanban.Boards.add_user_to_board(board, member, :modify, board_owner)
      original = Repo.get!(Task, goal.id).priority
      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")

      render_click(view, "confirm_reprioritize", %{"priority" => "critical"})

      assert Repo.get!(Task, goal.id).priority == original
    end

    test "Target page refuses a reprioritize confirm after board access was revoked",
         %{conn: conn, user: target_owner} do
      board_owner = user_fixture()
      %{board: board, target: target, goal: goal} = stalled_goal(board_owner, target_owner)
      {:ok, _} = Kanban.Boards.add_user_to_board(board, target_owner, :modify, board_owner)
      original = Repo.get!(Task, goal.id).priority
      {:ok, view, _html} = live(conn, ~p"/targets/#{target}")
      view |> element(~s([data-reprioritize-trigger="#{goal.id}"])) |> render_click()

      {:ok, _} = Kanban.Boards.remove_user_from_board(board, target_owner, board_owner)

      html = view |> form("#reprioritize-form", %{"priority" => "critical"}) |> render_submit()

      assert html =~ "You are not allowed to reprioritize this goal."
      assert Repo.get!(Task, goal.id).priority == original
    end
  end

  describe "mount/3 — anonymous" do
    test "redirects to the login page", %{conn: conn} do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      goal = goal_fixture(column, %{title: "Some Goal"})
      target = delivery_target_fixture(user)
      scope = Scope.for_user(user)
      assert {:ok, _} = Targets.assign_goal(scope, goal, target)

      assert {:error, {:redirect, %{to: redirect_to}}} = live(conn, ~p"/targets/#{target}")
      assert redirect_to =~ "/users/log-in"
    end
  end
end
