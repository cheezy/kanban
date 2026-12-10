defmodule KanbanWeb.TargetLive.FormTest do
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

  @create_attrs %{name: "Q3 Launch", target_date: "2026-09-30", description: "ship it"}
  @update_attrs %{name: "Renamed Launch", target_date: "2026-12-31", description: "revised scope"}
  @invalid_attrs %{name: nil, target_date: nil, description: nil}

  defp goal_fixture(column, attrs) do
    task_fixture(column, Map.merge(%{type: :goal}, attrs))
  end

  describe "new" do
    setup [:register_and_log_in_user]

    test "renders the current user's email as read-only owner", %{conn: conn, user: user} do
      {:ok, _live, html} = live(conn, ~p"/targets/new")
      assert html =~ user.email
      refute html =~ "Assigned Goals"
    end

    test "renders changeset errors on invalid input", %{conn: conn} do
      {:ok, form_live, _html} = live(conn, ~p"/targets/new")

      assert form_live
             |> form("#target-form", delivery_target: @invalid_attrs)
             |> render_change() =~ "can&#39;t be blank"
    end

    test "creates a target and redirects to its edit page with a flash", %{conn: conn} do
      {:ok, form_live, _html} = live(conn, ~p"/targets/new")

      {:ok, edit_live, html} =
        form_live
        |> form("#target-form", delivery_target: @create_attrs)
        |> render_submit()
        |> follow_redirect(conn)

      assert edit_live.module == KanbanWeb.TargetLive.Form
      assert html =~ "Target created successfully"
      assert html =~ "Assigned Goals"
    end

    test "submitting invalid input re-renders the form and creates no target",
         %{conn: conn} do
      {:ok, form_live, _html} = live(conn, ~p"/targets/new")

      html =
        form_live
        |> form("#target-form", delivery_target: @invalid_attrs)
        |> render_submit()

      assert html =~ "can&#39;t be blank"
      # Still on the form (no redirect happened) and nothing was persisted.
      assert form_live.module == KanbanWeb.TargetLive.Form
      assert Repo.aggregate(DeliveryTarget, :count) == 0
    end
  end

  describe "edit" do
    setup [:register_and_log_in_user]

    test "the owner loads the edit form", %{conn: conn, user: user} do
      target = delivery_target_fixture(user)
      {:ok, _live, html} = live(conn, ~p"/targets/#{target}/edit")

      assert html =~ target.name
      assert html =~ user.email
      assert html =~ "Available Goals"
    end

    test "the hide-archived checkbox defaults to checked, hiding archived goals, and toggles them",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      live_goal = goal_fixture(column, %{title: "Live goal"})
      archived_goal = goal_fixture(column, %{title: "Archived goal"})
      {:ok, _} = Kanban.Tasks.archive_task(archived_goal)
      target = delivery_target_fixture(user)

      {:ok, form_live, _html} = live(conn, ~p"/targets/#{target}/edit")

      live_row = "[data-assignable-goals] #target-goal-manage-row-#{live_goal.id}"
      archived_row = "[data-assignable-goals] #target-goal-manage-row-#{archived_goal.id}"

      # Default: the checkbox is checked, so archived goals are hidden.
      assert has_element?(form_live, "[data-hide-archived-toggle][checked]")
      assert has_element?(form_live, live_row)
      refute has_element?(form_live, archived_row)

      # Unchecking the box reveals the archived goal alongside the live one.
      form_live |> element("[data-hide-archived-toggle]") |> render_click()
      assert has_element?(form_live, live_row)
      assert has_element?(form_live, archived_row)

      # Re-checking hides it again.
      form_live |> element("[data-hide-archived-toggle]") |> render_click()
      refute has_element?(form_live, archived_row)
    end

    test "the owner edits the scalar fields, persisting them and redirecting to /boards",
         %{conn: conn, user: user} do
      target = delivery_target_fixture(user, %{name: "Original"})
      {:ok, form_live, _html} = live(conn, ~p"/targets/#{target}/edit")

      {:ok, _boards_live, html} =
        form_live
        |> form("#target-form", delivery_target: @update_attrs)
        |> render_submit()
        |> follow_redirect(conn, ~p"/boards")

      assert html =~ "Target updated successfully"

      scope = Scope.for_user(user)
      {:ok, updated} = Targets.get_owned_target(scope, target.id)
      assert updated.name == "Renamed Launch"
      assert updated.target_date == ~D[2026-12-31]
      assert updated.description == "revised scope"
    end

    test "submitting invalid edits re-renders the form and leaves the target unchanged",
         %{conn: conn, user: user} do
      target = delivery_target_fixture(user, %{name: "Keep Me"})
      {:ok, form_live, _html} = live(conn, ~p"/targets/#{target}/edit")

      html =
        form_live
        |> form("#target-form", delivery_target: @invalid_attrs)
        |> render_submit()

      assert html =~ "can&#39;t be blank"
      assert form_live.module == KanbanWeb.TargetLive.Form

      scope = Scope.for_user(user)
      {:ok, reloaded} = Targets.get_owned_target(scope, target.id)
      assert reloaded.name == "Keep Me"
    end

    test "flashes an error when assigning a goal on an inaccessible board",
         %{conn: conn, user: user} do
      target = delivery_target_fixture(user)

      other = user_fixture()
      other_board = board_fixture(other)
      other_column = column_fixture(other_board)
      other_goal = goal_fixture(other_column, %{title: "Off-limits"})

      {:ok, form_live, _html} = live(conn, ~p"/targets/#{target}/edit")

      html = render_hook(form_live, "assign_goal", %{"goal_id" => to_string(other_goal.id)})

      assert html =~ "Could not assign goal"
      scope = Scope.for_user(user)
      assert Targets.list_member_goals(scope, target) == []
    end

    test "flashes an error when unassigning a goal on an inaccessible board",
         %{conn: conn, user: user} do
      target = delivery_target_fixture(user)

      other = user_fixture()
      other_board = board_fixture(other)
      other_column = column_fixture(other_board)
      other_goal = goal_fixture(other_column, %{title: "Off-limits"})

      {:ok, form_live, _html} = live(conn, ~p"/targets/#{target}/edit")

      html = render_hook(form_live, "unassign_goal", %{"goal_id" => to_string(other_goal.id)})

      assert html =~ "Could not unassign goal"
    end

    test "a malformed or oversized goal id flashes an error instead of crashing",
         %{conn: conn, user: user} do
      target = delivery_target_fixture(user)
      {:ok, form_live, _html} = live(conn, ~p"/targets/#{target}/edit")

      for goal_id <- ["abc", "99999999999999999999", "-1"] do
        assert render_hook(form_live, "assign_goal", %{"goal_id" => goal_id}) =~
                 "Could not assign goal"

        assert render_hook(form_live, "unassign_goal", %{"goal_id" => goal_id}) =~
                 "Could not unassign goal"
      end
    end

    test "a non-owner is redirected to /boards with an error flash", %{conn: conn} do
      other = user_fixture()
      target = delivery_target_fixture(other)

      assert {:error, {:live_redirect, %{to: "/boards", flash: flash}}} =
               live(conn, ~p"/targets/#{target}/edit")

      assert flash["error"] =~ "Only the target owner can edit this target"
    end

    test "a viewer opening /targets/:id/edit is still redirected", %{conn: conn, user: user} do
      owner = user_fixture()
      board = board_fixture(owner)
      goal = board |> column_fixture() |> goal_fixture(%{title: "Shared Goal"})
      target = delivery_target_fixture(owner)
      assert {:ok, _} = owner |> Scope.for_user() |> Targets.assign_goal(goal, target)
      assert {:ok, _} = Kanban.Boards.add_user_to_board(board, user, :modify, owner)

      # The viewer can open the read-only show page...
      assert {:ok, _live, _html} = live(conn, ~p"/targets/#{target}")

      # ...but the edit page, where goals are added and removed, stays owner-only.
      assert {:error, {:live_redirect, %{to: "/boards", flash: flash}}} =
               live(conn, ~p"/targets/#{target}/edit")

      assert flash["error"] =~ "Only the target owner can edit this target"
    end

    test "assigns an available goal, moving it to the assigned list", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      goal = goal_fixture(column, %{title: "Ship API"})
      target = delivery_target_fixture(user)

      {:ok, form_live, _html} = live(conn, ~p"/targets/#{target}/edit")

      assert has_element?(
               form_live,
               "[data-assignable-goals] #target-goal-manage-row-#{goal.id}"
             )

      form_live
      |> element("[data-assignable-goals] #target-goal-manage-row-#{goal.id} button", "Assign")
      |> render_click()

      assert has_element?(form_live, "[data-member-goals] #target-goal-manage-row-#{goal.id}")

      refute has_element?(
               form_live,
               "[data-assignable-goals] #target-goal-manage-row-#{goal.id}"
             )

      scope = Scope.for_user(user)
      assert [assigned] = Targets.list_member_goals(scope, target)
      assert assigned.id == goal.id
    end

    test "unassigns an assigned goal, moving it back to available", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      goal = goal_fixture(column, %{title: "Ship API"})
      target = delivery_target_fixture(user)
      scope = Scope.for_user(user)
      assert {:ok, _} = Targets.assign_goal(scope, goal, target)

      {:ok, form_live, _html} = live(conn, ~p"/targets/#{target}/edit")

      assert has_element?(form_live, "[data-member-goals] #target-goal-manage-row-#{goal.id}")

      form_live
      |> element("[data-member-goals] #target-goal-manage-row-#{goal.id} button", "Unassign")
      |> render_click()

      assert has_element?(
               form_live,
               "[data-assignable-goals] #target-goal-manage-row-#{goal.id}"
             )

      refute has_element?(form_live, "[data-member-goals] #target-goal-manage-row-#{goal.id}")
      assert Targets.list_member_goals(scope, target) == []
    end

    test "renders each goal row with a progress count and owner cell", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      goal = goal_fixture(column, %{title: "Ship API"})
      # one incomplete + one complete child => 1 of 2 (50%)
      task_fixture(column, %{parent_id: goal.id})
      complete_task(task_fixture(column, %{parent_id: goal.id}))
      target = delivery_target_fixture(user)
      scope = Scope.for_user(user)
      assert {:ok, _} = Targets.assign_goal(scope, goal, target)

      {:ok, form_live, html} = live(conn, ~p"/targets/#{target}/edit")

      # Progress count cell rendered by TargetGoalManageRow.
      assert html =~ "1 of 2 (50%)"

      assert has_element?(
               form_live,
               "[data-member-goals] #target-goal-manage-row-#{goal.id} [data-goal-col='progress']"
             )

      # Owner cell rendered; this goal has no assignee, so it reads "unassigned".
      assert has_element?(
               form_live,
               "[data-member-goals] #target-goal-manage-row-#{goal.id} [data-goal-col='owner']"
             )

      assert html =~ "unassigned"
    end

    test "renders the member goals table in ascending numeric identifier order",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      g131 = goal_with_identifier(column, "G131", %{title: "Goal 131"})
      g18 = goal_with_identifier(column, "G18", %{title: "Goal 18"})
      g9 = goal_with_identifier(column, "G9", %{title: "Goal 9"})

      target = delivery_target_fixture(user)
      scope = Scope.for_user(user)
      for goal <- [g131, g18, g9], do: assert({:ok, _} = Targets.assign_goal(scope, goal, target))

      {:ok, _form_live, html} = live(conn, ~p"/targets/#{target}/edit")

      assert goal_identifiers(html, "[data-member-goals]") == ["G9", "G18", "G131"]
    end

    test "renders the assignable goals table in ascending numeric identifier order, including after toggling hide-archived",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      goal_with_identifier(column, "G131", %{title: "Goal 131"})
      goal_with_identifier(column, "G18", %{title: "Goal 18"})
      goal_with_identifier(column, "G9", %{title: "Goal 9"})

      target = delivery_target_fixture(user)

      {:ok, form_live, html} = live(conn, ~p"/targets/#{target}/edit")

      assert goal_identifiers(html, "[data-assignable-goals]") == ["G9", "G18", "G131"]

      # Toggling the hide-archived checkbox re-runs the query; order must hold.
      toggled_html =
        form_live
        |> element("[data-hide-archived-toggle]")
        |> render_click()

      assert goal_identifiers(toggled_html, "[data-assignable-goals]") == ["G9", "G18", "G131"]
    end
  end

  describe "dependencies" do
    setup [:register_and_log_in_user]

    setup %{user: user} do
      :ok = Kanban.FeatureFlags.enable_for_user(:target_dependencies, user)
      %{target: delivery_target_fixture(user, %{name: "Launch", target_date: ~D[2027-01-31]})}
    end

    defp edges do
      Kanban.Targets.TargetDependency
      |> Repo.all()
      |> Enum.map(&{&1.dependent_id, &1.predecessor_id})
      |> Enum.sort()
    end

    defp archive!(target) do
      target
      |> DeliveryTarget.archive_changeset(%{archived_at: DateTime.utc_now()})
      |> Repo.update!()
    end

    defp available_row(id),
      do: "[data-available-targets] [data-dependency-row][data-target-id='#{id}']"

    defp predecessor_row(id),
      do: "[data-predecessors] [data-dependency-row][data-target-id='#{id}']"

    test "the owner adds a predecessor from the form",
         %{conn: conn, user: user, target: target} do
      other = delivery_target_fixture(user, %{name: "Platform"})
      {:ok, view, _html} = live(conn, ~p"/targets/#{target}/edit")

      assert has_element?(view, available_row(other.id))
      refute has_element?(view, predecessor_row(other.id))

      view |> element(available_row(other.id) <> " button", "Add") |> render_click()

      assert has_element?(view, predecessor_row(other.id))
      refute has_element?(view, available_row(other.id))
      assert edges() == [{target.id, other.id}]
    end

    test "the owner removes a predecessor from the form",
         %{conn: conn, user: user, target: target} do
      other = delivery_target_fixture(user)
      target_dependency_fixture(target, other)
      {:ok, view, _html} = live(conn, ~p"/targets/#{target}/edit")

      view |> element(predecessor_row(other.id) <> " button", "Remove") |> render_click()

      refute has_element?(view, predecessor_row(other.id))
      assert has_element?(view, available_row(other.id))
      assert edges() == []
    end

    test "the available list excludes self, archived and existing predecessors",
         %{conn: conn, user: user, target: target} do
      existing = delivery_target_fixture(user)
      archived = delivery_target_fixture(user)
      free = delivery_target_fixture(user)
      target_dependency_fixture(target, existing)
      archive!(archived)

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}/edit")

      assert has_element?(view, available_row(free.id))
      refute has_element?(view, available_row(target.id))
      refute has_element?(view, available_row(archived.id))
      refute has_element?(view, available_row(existing.id))
    end

    test "a cycle shows a flash and writes nothing",
         %{conn: conn, user: user, target: target} do
      other = delivery_target_fixture(user)
      target_dependency_fixture(other, target)
      {:ok, view, _html} = live(conn, ~p"/targets/#{target}/edit")

      html = view |> element(available_row(other.id) <> " button", "Add") |> render_click()

      assert html =~ "Adding this dependency would create a cycle"
      assert edges() == [{other.id, target.id}]
    end

    test "a 21st predecessor shows a flash and writes nothing",
         %{conn: conn, user: user, target: target} do
      for _ <- 1..20, do: target_dependency_fixture(target, delivery_target_fixture(user))
      extra = delivery_target_fixture(user)
      {:ok, view, _html} = live(conn, ~p"/targets/#{target}/edit")

      html = view |> element(available_row(extra.id) <> " button", "Add") |> render_click()

      assert html =~ "A target can depend on at most 20 targets"
      assert length(edges()) == 20
    end

    test "a predecessor archived after the form loads shows a flash and leaves the list",
         %{conn: conn, user: user, target: target} do
      other = delivery_target_fixture(user)
      {:ok, view, _html} = live(conn, ~p"/targets/#{target}/edit")
      archive!(other)

      html = view |> element(available_row(other.id) <> " button", "Add") |> render_click()

      assert html =~ "An archived target cannot be a dependency"
      refute has_element?(view, available_row(other.id))
      assert edges() == []
    end

    test "a date before a predecessor's estimate shows a warning",
         %{conn: conn, user: user, target: target} do
      column = user |> board_fixture() |> column_fixture()
      goal = goal_fixture(column, %{title: "Platform goal"})
      task_fixture(column, %{parent_id: goal.id})
      late = delivery_target_fixture(user, %{name: "Platform", target_date: ~D[2027-06-30]})
      scope = Scope.for_user(user)
      assert {:ok, _} = Targets.assign_goal(scope, goal, late)
      Kanban.ForecastsFixtures.target_forecast_fixture(late, ~D[2027-03-01])
      target_dependency_fixture(target, late)

      {:ok, view, _html} = live(conn, ~p"/targets/#{target}/edit")

      assert has_element?(view, "[data-dependency-warning] [data-late-predecessor='#{late.id}']")
      assert render(view) =~ "is estimated to finish"
    end

    test "a forged add_dependency for a target the owner cannot view is refused",
         %{conn: conn, target: target} do
      stranger_target = delivery_target_fixture(user_fixture())
      {:ok, view, _html} = live(conn, ~p"/targets/#{target}/edit")

      assert render_hook(view, "add_dependency", %{"target_id" => stranger_target.id}) =~
               "Could not add dependency"

      assert render_hook(view, "add_dependency", %{"target_id" => "abc"}) =~
               "Could not add dependency"

      assert render_hook(view, "remove_dependency", %{"target_id" => "abc"}) =~
               "Could not remove dependency"

      assert edges() == []
    end

    test "a non-owner gets no controls and a forged add_dependency is refused",
         %{conn: conn, user: user} do
      owner = user_fixture()
      owners_target = delivery_target_fixture(owner)
      mine = delivery_target_fixture(user)

      assert {:error, {:live_redirect, %{to: "/boards"}}} =
               live(conn, ~p"/targets/#{owners_target}/edit")

      scope = Scope.for_user(user)
      assert {:error, :not_found} = Targets.add_dependency(scope, owners_target, mine.id)

      assert edges() == []
    end

    test "with the flag off nothing new renders and the events are refused",
         %{conn: conn, user: user, target: target} do
      :ok = Kanban.FeatureFlags.disable_for_user(:target_dependencies, user)
      other = delivery_target_fixture(user)
      target_dependency_fixture(target, other)

      {:ok, view, html} = live(conn, ~p"/targets/#{target}/edit")

      refute has_element?(view, "[data-target-dependencies]")
      refute html =~ "Depends on"

      assert render_hook(view, "add_dependency", %{"target_id" => other.id}) =~
               "Could not add dependency"

      assert render_hook(view, "remove_dependency", %{"target_id" => other.id}) =~
               "Could not remove dependency"

      assert edges() == [{target.id, other.id}]
    end

    test "the new target page shows no dependency section and refuses the events",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/targets/new")

      refute has_element?(view, "[data-target-dependencies]")

      assert render_hook(view, "add_dependency", %{"target_id" => "1"}) =~
               "Could not add dependency"
    end
  end

  defp complete_task(task) do
    {:ok, done} =
      task
      |> Kanban.Tasks.Task.changeset(%{status: :completed, completed_at: DateTime.utc_now()})
      |> Repo.update()

    done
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

  # The identifiers in one goals table, in row order. Searching the whole page
  # for "G18" could match a random token (the CSRF token, the LiveView
  # session) before the table, so the order check would fail at random.
  defp goal_identifiers(html, container) do
    html
    |> LazyHTML.from_document()
    |> LazyHTML.query(~s(#{container} [data-goal-col="identifier"]))
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
  end

  describe "anonymous" do
    test "the new form redirects to the login page", %{conn: conn} do
      assert {:error, {:redirect, %{to: to}}} = live(conn, ~p"/targets/new")
      assert to =~ "/users/log-in"
    end

    test "the edit form redirects to the login page", %{conn: conn} do
      user = user_fixture()
      target = delivery_target_fixture(user)

      assert {:error, {:redirect, %{to: to}}} = live(conn, ~p"/targets/#{target}/edit")
      assert to =~ "/users/log-in"
    end
  end
end
