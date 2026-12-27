defmodule KanbanWeb.AgentsLive.FinishGoalActionTest do
  @moduledoc """
  Mark as finished on the tile of a goal whose after-goal step failed, on `/agents`
  (W3370). `Kanban.Tasks.FailedGoalFinishTest` has the rules of who may close which
  goal.
  """
  # Not async: the LiveViews read the test's database connection, and a
  # telemetry handler is global.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query, only: [where: 3]
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Boards
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns
  alias Kanban.Organizations
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.AfterGoalAttempt
  alias Kanban.Tasks.Task
  alias Kanban.TelemetryHelpers
  alias KanbanWeb.AgentsLive.FinishGoalActions

  @dialog "[data-finish-goal-dialog]"
  @confirm "[data-finish-goal-confirm]"
  @cancel "[data-finish-goal-cancel]"
  @taken [:kanban, :agents_live, :action_taken]
  @no_access "This goal is gone, or you may not change its board."
  @goal_changed "after-goal step was reported again or another of its tasks was finished in the meantime, so it was not marked as finished."

  setup :register_and_log_in_user

  setup %{user: user} do
    %{team: team(user)}
  end

  defp team(owner) do
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    %{owner: owner, board: board, cols: cols}
  end

  # A board someone else owns, with `user` on it under `access`.
  defp shared_team(user, access) do
    theirs = team(user_fixture())
    {:ok, _} = Boards.add_user_to_board(theirs.board, user, access, theirs.owner)
    theirs
  end

  defp waiting_goal(team) do
    goal =
      team.cols["Doing"]
      |> task_fixture(%{type: :goal, title: "Ship the wall"})
      |> Ecto.Changeset.change(after_goal_status: :pending)
      |> Repo.update!()

    done_task(team, goal)
    goal
  end

  defp done_task(team, goal) do
    team.cols["Done"]
    |> task_fixture(%{parent_id: goal.id})
    |> Ecto.Changeset.change(status: :completed, completed_at: DateTime.utc_now(:second))
    |> Repo.update!()
  end

  defp failed_goal(team), do: team |> waiting_goal() |> report(1)

  defp report(goal, exit_code) do
    now = DateTime.to_iso8601(DateTime.utc_now())
    attempt = %{"exit_code" => exit_code, "reported_at" => now}
    {:ok, goal} = goal.id |> Tasks.get_task!() |> Tasks.report_after_goal(attempt)
    goal
  end

  defp wall(conn) do
    {:ok, view, _html} = live(conn, ~p"/agents")
    view
  end

  defp tile(goal), do: "#wall-goal-#{goal.id}"
  defp button(goal), do: "#wall-goal-#{goal.id}-finish"

  defp ask(view, goal) do
    view |> element(button(goal)) |> render_click()
    view
  end

  defp confirm(view), do: view |> element(@confirm) |> render_click()

  defp stored(goal), do: Repo.get!(Task, goal.id)
  defp waits?(goal), do: goal |> stored() |> AfterGoalAttempt.failed?()

  # Changes the viewer's access with no broadcast, so the page still believes the old.
  defp set_access(team, user, access) do
    BoardUser
    |> where([bu], bu.board_id == ^team.board.id and bu.user_id == ^user.id)
    |> Repo.update_all(set: [access: access])
  end

  defp members_changed(view, team) do
    send(view.pid, {Kanban.Boards, :members_changed, team.board.id})
    render(view)
    view
  end

  # Waits until the reload the page has scheduled for itself has run.
  defp settle(view, attempts \\ 100) do
    cond do
      not :sys.get_state(view.pid).socket.assigns.refresh_scheduled? ->
        view

      attempts == 0 ->
        flunk("the page's own refresh never ran")

      true ->
        Process.sleep(20)
        settle(view, attempts - 1)
    end
  end

  describe "the button" do
    test "people with owner or modify access see it and a read-only member does not", ctx do
      owned = failed_goal(ctx.team)
      changeable = ctx.user |> shared_team(:modify) |> failed_goal()
      readable = ctx.user |> shared_team(:read_only) |> failed_goal()
      view = wall(ctx.conn)

      assert has_element?(view, button(owned), "Mark as finished")
      assert has_element?(view, button(changeable), "Mark as finished")
      assert has_element?(view, tile(readable))
      refute has_element?(view, button(readable))
    end

    test "a read-only member who becomes an organization admin gets it without a reload", ctx do
      theirs = shared_team(ctx.user, :read_only)
      goal = failed_goal(theirs)
      organization = organization_fixture()
      move_board_to_organization(theirs.board, organization)
      view = wall(ctx.conn)
      refute has_element?(view, button(goal))

      {:ok, _} = Organizations.appoint_org_admin(admin_fixture(), organization, ctx.user)

      view |> settle() |> render()
      assert has_element?(view, button(goal), "Mark as finished")
    end

    test "a goal waiting for its first attempt offers none, and a forged press does nothing",
         ctx do
      goal = waiting_goal(ctx.team)
      view = wall(ctx.conn)

      refute has_element?(view, button(goal))
      render_click(view, "open_finish_goal", %{"id" => goal.id})
      refute has_element?(view, @dialog)

      assert render_click(view, "finish_goal", %{"id" => goal.id}) =~ @no_access

      assert stored(goal).after_goal_status == :pending
    end
  end

  describe "the confirmation" do
    test "it names the goal, says nothing is pushed, and changes nothing until confirmed", ctx do
      goal = failed_goal(ctx.team)
      view = wall(ctx.conn)
      refute has_element?(view, @dialog)

      ask(view, goal)

      assert has_element?(view, @dialog, goal.identifier)
      assert has_element?(view, "#{@dialog} [data-finish-goal-title]", "Ship the wall")
      note = "#{@dialog} [data-finish-goal-note]"
      assert has_element?(view, note, "Stride will not push anything itself.")
      assert has_element?(view, "#app-shell [data-delayed-modal] #{@dialog}")
      refute has_element?(view, "main [data-delayed-modal]")
      assert waits?(goal)
    end

    test "cancel closes it and changes nothing", ctx do
      goal = failed_goal(ctx.team)
      view = ctx.conn |> wall() |> ask(goal)

      view |> element(@cancel) |> render_click()

      refute has_element?(view, @dialog)
      assert has_element?(view, button(goal))
      assert waits?(goal)
    end

    test "confirming the button removes the tile", ctx do
      goal = failed_goal(ctx.team)
      view = ctx.conn |> wall() |> ask(goal)

      html = confirm(view)

      assert html =~ "Goal #{goal.identifier} was marked as finished."
      refute has_element?(view, @dialog)
      refute has_element?(view, tile(goal))
      assert has_element?(view, "[data-wall-stat=needs_you] [data-wall-stat-value]", "0")

      stored = stored(goal)
      assert stored.column_id == ctx.team.cols["Done"].id
      assert %{"source" => "person", "user_id" => id} = stored.after_goal_result
      assert id == ctx.user.id
    end

    test "finish goal: success clears an earlier error", ctx do
      goal = failed_goal(ctx.team)
      view = wall(ctx.conn)
      render_click(view, "finish_goal", %{"id" => "none"})
      assert has_element?(view, "#flash-error")

      assert view |> ask(goal) |> confirm() =~ "Goal #{goal.identifier} was marked as finished."
      refute has_element?(view, "#flash-error")
    end

    test "a change of board closes it", ctx do
      goal = failed_goal(ctx.team)
      view = ctx.conn |> wall() |> ask(goal)

      render_patch(view, ~p"/agents?board_id=#{ctx.team.board.id}")
      refute has_element?(view, @dialog)
    end
  end

  describe "when things changed under the open page" do
    # Edge case: "Pressed twice".
    test "a second press of confirm changes nothing", ctx do
      goal = failed_goal(ctx.team)
      view = ctx.conn |> wall() |> ask(goal)
      confirm(view)
      before = stored(goal)

      assert render_click(view, "finish_goal", %{"id" => goal.id}) =~ @no_access

      assert stored(goal) == before
    end

    # Edge case: "The goal gained a new open task".
    test "a goal that gained an open task is not finished", ctx do
      goal = failed_goal(ctx.team)
      view = ctx.conn |> wall() |> ask(goal)
      task_fixture(ctx.team.cols["Ready"], %{parent_id: goal.id})

      assert confirm(view) =~ "The goal has unfinished tasks, so it was not marked as finished."
      assert waits?(goal)
      refute has_element?(view, @dialog)
    end

    test "a goal that failed again or had another task finished is not finished until asked again",
         ctx do
      for change <- [&report(&1, 2), &done_task(ctx.team, &1)] do
        goal = failed_goal(ctx.team)
        view = ctx.conn |> wall() |> ask(goal)
        change.(goal)

        assert confirm(view) =~ @goal_changed
        assert waits?(goal)
        refute has_element?(view, @dialog)

        # The page has read the goal again, so a new confirmation is for what it is now.
        assert view |> ask(goal) |> confirm() =~ "Goal #{goal.identifier} was marked as finished."
      end
    end

    test "a goal on a board that lost its Done column is not finished", ctx do
      goal = failed_goal(ctx.team)
      view = ctx.conn |> wall() |> ask(goal)
      ctx.team.cols["Done"] |> Ecto.Changeset.change(name: "Shipped") |> Repo.update!()

      assert confirm(view) =~ "The goal could not be marked as finished."
      assert waits?(goal)
    end

    # Edge case: "Access removed after the page opened".
    test "a member whose access was cut while the dialog was open is refused", ctx do
      theirs = shared_team(ctx.user, :modify)
      goal = failed_goal(theirs)
      view = ctx.conn |> wall() |> ask(goal)
      set_access(theirs, ctx.user, :read_only)

      assert confirm(view) =~ @no_access
      assert waits?(goal)

      # The access change the context would have broadcast takes the button.
      view |> members_changed(theirs) |> settle()
      assert has_element?(view, tile(goal))
      refute has_element?(view, button(goal))
    end

    test "an access change closes the dialog only of a board the viewer may not change", ctx do
      theirs = shared_team(ctx.user, :modify)
      goal = failed_goal(theirs)
      view = ctx.conn |> wall() |> ask(goal)

      view |> members_changed(theirs)
      assert has_element?(view, @dialog, goal.identifier)

      set_access(theirs, ctx.user, :read_only)
      view |> members_changed(theirs)
      refute has_element?(view, @dialog)
    end
  end

  describe "a forged event" do
    test "for a goal the viewer may only read, or not see, is refused", ctx do
      readable = ctx.user |> shared_team(:read_only) |> failed_goal()
      hidden = user_fixture() |> team() |> failed_goal()
      view = wall(ctx.conn)

      for goal <- [readable, hidden] do
        render_click(view, "open_finish_goal", %{"id" => goal.id})
        refute has_element?(view, @dialog)

        assert render_click(view, "finish_goal", %{"id" => to_string(goal.id)}) =~ @no_access
        assert waits?(goal)
      end
    end

    test "with no open dialog, or for another goal than the dialog's, is refused (D543)", ctx do
      [shown, other] = [failed_goal(ctx.team), failed_goal(ctx.team)]
      view = wall(ctx.conn)

      assert render_click(view, "finish_goal", %{"id" => other.id}) =~ @no_access

      ask(view, shown)
      assert render_click(view, "finish_goal", %{"id" => other.id}) =~ @no_access
      assert waits?(shown) and waits?(other)
    end

    test "with a missing or malformed id is refused", ctx do
      goal = failed_goal(ctx.team)
      view = wall(ctx.conn)

      for params <- [%{}, %{"id" => "abc"}, %{"id" => "99999999999999999999"}, %{"id" => [1]}] do
        render_click(view, "open_finish_goal", params)
        refute has_element?(view, @dialog)
        assert render_click(view, "finish_goal", params) =~ @no_access
      end

      assert waits?(goal)
    end
  end

  test "action_taken is emitted for a confirm only, with its result", ctx do
    goal = failed_goal(ctx.team)
    view = wall(ctx.conn)
    TelemetryHelpers.attach_telemetry(@taken)

    view |> ask(goal) |> element(@cancel) |> render_click()
    refute_receive {:telemetry_event, @taken, _, _}

    view |> ask(goal) |> confirm()
    assert_receive {:telemetry_event, @taken, %{count: 1}, metadata}
    assert metadata == %{action: :finish_goal, result: :ok}

    render_click(view, "finish_goal", %{"id" => goal.id})
    assert_receive {:telemetry_event, @taken, %{count: 1}, metadata}
    assert metadata == %{action: :finish_goal, result: :refused}
  end

  test "writable_board_ids/1 keeps the boards the viewer owns or may modify" do
    boards = [
      %{id: 1, user_access: :owner},
      %{id: 2, user_access: :modify},
      %{id: 3, user_access: :read_only},
      %{id: 4, user_access: nil}
    ]

    assert FinishGoalActions.writable_board_ids(boards) == MapSet.new([1, 2])
  end
end
