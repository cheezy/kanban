defmodule KanbanWeb.TargetLive.ShowTest do
  @moduledoc """
  Mount + scoping contract tests for `KanbanWeb.TargetLive.Show` — the
  `/targets/:id` member-goals drill-down.
  """
  use KanbanWeb.ConnCase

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
      :ok = Kanban.FeatureFlags.enable_for_user(:target_dependencies, user)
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

    test "the target page lists predecessors and dependents with a hidden count",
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

    test "with the flag off nothing new renders",
         %{conn: conn, user: user, column: column} do
      :ok = Kanban.FeatureFlags.disable_for_user(:target_dependencies, user)
      target = target_with_goal(user, column, %{})
      predecessor = target_with_goal(user, column, %{name: "Platform"})
      Kanban.ForecastsFixtures.target_forecast_fixture(predecessor, ~D[2027-03-01])
      target_dependency_fixture(target, predecessor)

      {:ok, view, html} = live(conn, ~p"/targets/#{target}")

      refute has_element?(view, "[data-target-dependencies]")
      refute has_element?(view, "[data-target-waiting-on]")
      refute html =~ "Depends on"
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
