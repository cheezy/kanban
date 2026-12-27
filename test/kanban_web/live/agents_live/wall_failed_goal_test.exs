defmodule KanbanWeb.AgentsLive.WallFailedGoalTest do
  @moduledoc """
  The tile of a goal whose after-goal step failed, under Needs you on `/agents`
  (W3369): which goals have one, the statuses it shows with, and that it comes and
  goes by itself.

  The changes are made through `Kanban.Tasks`, and the page is never told to reload,
  so each test also shows that the change's own broadcast reaches it.
  """
  # Not async: the LiveViews read the test's database connection.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query, only: [where: 3]
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  alias Kanban.ApiTokens
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias KanbanWeb.AgentsLive.Filters

  @agent "Claude Opus 5.6"
  @wall "/agents"

  setup :register_and_log_in_user

  setup %{user: user} do
    %{team: team(user)}
  end

  defp team(owner) do
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    %{owner: owner, board: board, cols: cols}
  end

  # A goal whose one task `@agent` finished and which waits for its hook.
  defp waiting_goal(team, attrs \\ %{completed_by_agent: @agent}) do
    goal =
      team.cols["Doing"]
      |> task_fixture(%{type: :goal, title: "Ship the wall"})
      |> Ecto.Changeset.change(after_goal_status: :pending)
      |> Repo.update!()

    team.cols["Done"]
    |> task_fixture(%{parent_id: goal.id})
    |> Ecto.Changeset.change(
      Map.merge(%{status: :completed, completed_at: DateTime.utc_now(:second)}, attrs)
    )
    |> Repo.update!()

    goal
  end

  defp report(goal, exit_code, attrs \\ %{}) do
    now = DateTime.to_iso8601(DateTime.utc_now())
    attempt = Map.merge(%{"exit_code" => exit_code, "reported_at" => now}, attrs)
    {:ok, goal} = goal.id |> Tasks.get_task!() |> Tasks.report_after_goal(attempt)
    goal
  end

  defp claim(team) do
    task = task_fixture(team.cols["Ready"])

    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], team.owner, team.board.id, task.identifier, @agent)

    claimed
  end

  defp wall(conn, path \\ @wall) do
    {:ok, view, _html} = live(conn, path)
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

  defp all(view, selector),
    do: view |> render() |> LazyHTML.from_document() |> LazyHTML.query(selector)

  defp needs_you(view),
    do: view |> all("#wall-needs-you-tiles > [data-wall-tile]") |> LazyHTML.attribute("id")

  defp stat(view, name) do
    view
    |> all("[data-wall-stat=#{name}] [data-wall-stat-value]")
    |> LazyHTML.text()
    |> String.trim()
    |> String.to_integer()
  end

  defp id(goal), do: "wall-goal-#{goal.id}"
  defp finisher(goal), do: "##{id(goal)} [data-wall-goal-finisher]"

  describe "which goals have a tile" do
    test "a goal with a failed after-goal attempt is under Needs you", ctx do
      goal = ctx.team |> waiting_goal() |> report(1, %{"failed_command" => "git push"})
      view = wall(ctx.conn)

      assert needs_you(view) == [id(goal)]
      assert stat(view, "needs_you") == 1
      assert has_element?(view, "##{id(goal)} [data-wall-goal-finisher]", @agent)
      assert has_element?(view, "##{id(goal)} [data-agent-hook-command]", "git push")

      # It is no agent's work: no other number of the card moves.
      for name <- ~w(working waiting failed_hook silent),
          do: assert({name, stat(view, name)} == {name, 0})
    end

    test "Open goal opens the goal's page", ctx do
      goal = ctx.team |> waiting_goal() |> report(1)
      view = wall(ctx.conn)

      result = view |> element("##{id(goal)} a", "Open goal") |> render_click()
      path = "/boards/#{ctx.team.board.id}/goals/#{goal.id}"
      assert {:error, {:live_redirect, %{to: ^path}}} = result

      {:ok, page, _html} = follow_redirect(result, ctx.conn)
      assert render(page) =~ "Ship the wall"
    end

    test "a page with no failed goal is unchanged", ctx do
      waiting_goal(ctx.team)
      ctx.team |> waiting_goal() |> report(0)
      view = wall(ctx.conn)

      assert needs_you(view) == []
      assert stat(view, "needs_you") == 0
      assert has_element?(view, "#wall-empty", "No task is claimed right now.")
      refute has_element?(view, "[data-wall-group-title]")
      refute has_element?(view, "[data-wall-goal]")
    end

    # Edge case: only failed goals and no agents.
    test "a page with a failed goal and no agent shows the tile and not the empty line", ctx do
      goal = ctx.team |> waiting_goal(%{}) |> report(1)
      view = wall(ctx.conn)

      assert needs_you(view) == [id(goal)]
      refute has_element?(view, "#wall-empty")
      refute has_element?(view, "[data-wall-goal-finisher]")
    end

    # Edge case: a person finished the goal.
    test "a goal finished by a person names the person and no agent", ctx do
      person = user_fixture(%{name: "Robin"})
      goal = ctx.team |> waiting_goal(%{completed_by_id: person.id}) |> report(1)
      view = wall(ctx.conn)

      assert has_element?(view, "##{id(goal)} [data-wall-goal-finisher]", "Robin")
      refute has_element?(view, "##{id(goal)} [data-agent-owner]")
    end

    # Edge case: an archived goal.
    test "an archived goal has no tile, and its tile goes when it is archived", ctx do
      goal = ctx.team |> waiting_goal() |> report(1)
      view = wall(ctx.conn)
      assert needs_you(view) == [id(goal)]

      {:ok, _} = goal.id |> Tasks.get_task!() |> Tasks.archive_task()
      assert view |> settle() |> needs_you() == []
      assert ctx.conn |> wall() |> needs_you() == []
    end

    test "the tile of a goal goes when the goal is deleted", ctx do
      goal = ctx.team |> waiting_goal() |> report(1)
      Tasks.Task |> where([t], t.parent_id == ^goal.id) |> Repo.delete_all()
      view = wall(ctx.conn)
      assert needs_you(view) == [id(goal)]

      {:ok, _} = goal.id |> Tasks.get_task!() |> Tasks.delete_task(ctx.user)
      assert view |> settle() |> needs_you() == []
      assert stat(view, "needs_you") == 0
    end

    test "the tile of a goal goes when the goal is made a task", ctx do
      goal = ctx.team |> waiting_goal() |> report(1)
      view = wall(ctx.conn)
      assert needs_you(view) == [id(goal)]

      {:ok, _} = goal.id |> Tasks.get_task!() |> Tasks.update_task(%{type: :work})
      assert view |> settle() |> needs_you() == []
      assert stat(view, "needs_you") == 0
    end

    test "the tile keeps its attempt's agent, and is read again when the last task is taken off",
         ctx do
      goal = ctx.team |> waiting_goal() |> report(1)

      later =
        ctx.team.cols["Done"]
        |> task_fixture(%{parent_id: goal.id})
        |> Ecto.Changeset.change(
          status: :completed,
          completed_at: :second |> DateTime.utc_now() |> DateTime.add(60),
          completed_by_agent: "Codex"
        )
        |> Repo.update!()

      view = wall(ctx.conn)
      assert has_element?(view, finisher(goal), "Last attempt by #{@agent}")
      refute has_element?(view, "##{id(goal)}", "Codex")

      {:ok, _} = later.id |> Tasks.get_task!() |> Tasks.update_task(%{parent_id: nil})
      settle(view)
      assert has_element?(view, finisher(goal), "Last task finished by #{@agent}")
    end

    test "the tile of a goal goes when old completed tasks are archived together", ctx do
      goal = ctx.team |> waiting_goal() |> report(1)
      old = :second |> DateTime.utc_now() |> DateTime.add(-40, :day)

      goal.id
      |> Tasks.get_task!()
      |> Ecto.Changeset.change(status: :completed, completed_at: old)
      |> Repo.update!()

      view = wall(ctx.conn)
      assert needs_you(view) == [id(goal)]

      Tasks.bulk_archive_completed_tasks_older_than(ctx.team.board.id)
      assert view |> settle() |> needs_you() == []
      assert stat(view, "needs_you") == 0
    end

    # Edge case: a goal on a board the viewer cannot see.
    test "a goal on another board is never read", ctx do
      theirs = team(user_fixture())
      hidden = waiting_goal(theirs)
      view = wall(ctx.conn)
      report(hidden, 1)

      assert view |> settle() |> needs_you() == []
      assert ctx.conn |> wall() |> needs_you() == []
      assert ctx.conn |> wall("#{@wall}?board_id=#{theirs.board.id}") |> needs_you() == []
    end

    # Edge case: the board filter hides the goal's board.
    test "the board filter leaves out another board's goal", ctx do
      other = team(ctx.user)
      here = ctx.team |> waiting_goal() |> report(1)
      there = other |> waiting_goal() |> report(1)

      assert ctx.conn |> wall() |> needs_you() |> Enum.sort() == Enum.sort([id(here), id(there)])

      view = wall(ctx.conn, "#{@wall}?board_id=#{ctx.team.board.id}")
      assert needs_you(view) == [id(here)]
      assert stat(view, "needs_you") == 1

      # Nor does a new attempt on the hidden board bring its goal.
      report(there, 1)
      assert view |> settle() |> needs_you() == [id(here)]
    end
  end

  describe "with an agent and a status" do
    test "it shows with All and with Failed hook, and with no other status", ctx do
      goal = ctx.team |> waiting_goal() |> report(1)
      claim(ctx.team)

      for status <- [nil | Filters.statuses()] do
        path = if status, do: "#{@wall}?status=#{status}", else: @wall
        view = wall(ctx.conn, path)
        shown = if status in [nil, :failed_hook], do: [id(goal)], else: []

        assert {status, needs_you(view)} == {status, shown}
        assert {status, stat(view, "needs_you")} == {status, 1}
      end
    end

    test "it is never the selected tile and its agent's panel stays another's", ctx do
      goal = ctx.team |> waiting_goal() |> report(1)
      task = claim(ctx.team)
      view = wall(ctx.conn)

      view |> element("#wall-tile-#{task.id} > [data-wall-open-panel]") |> render_click()
      assert has_element?(view, "[data-wall-panel]", @agent)

      selected = view |> all("[data-selected=true]") |> LazyHTML.attribute("id")
      assert selected == ["wall-tile-#{task.id}"]
      refute has_element?(view, "##{id(goal)} [data-wall-opener]")
      refute has_element?(view, "##{id(goal)} [phx-click]:not([data-wall-action=finish])")
      refute has_element?(view, "##{id(goal)}[phx-click]")

      # A tick and a new attempt leave it so.
      send(view.pid, :tick)
      report(goal, 1)
      settle(view)
      assert view |> all("[data-selected=true]") |> LazyHTML.attribute("id") == selected
      assert has_element?(view, "##{id(goal)}[data-selected=false]", "2 attempts")
    end
  end

  describe "the agent of the last attempt (D551)" do
    test "API: a failed after_goal report shows its agent in Latest activity and on the tile",
         ctx do
      goal = waiting_goal(ctx.team)
      view = wall(ctx.conn)

      api_report(ctx, goal, %{})
      settle(view)
      assert has_element?(view, finisher(goal), "Last task finished by #{@agent}")
      assert latest_names(view) == [@agent]

      api_report(ctx, goal, %{"agent_name" => "Codex"})
      settle(view)
      assert has_element?(view, finisher(goal), "Last attempt by Codex")
      assert latest_names(view) == ["Codex", @agent]
    end

    defp latest_names(view) do
      view
      |> all("[data-latest-entry=failed] [data-entry-agent]")
      |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
    end

    defp api_report(ctx, goal, attrs) do
      {:ok, {_token, plain}} =
        ApiTokens.create_api_token(ctx.team.owner, ctx.team.board, %{"name" => "Agent"})

      body = Map.merge(%{"exit_code" => 1, "output" => "refused", "duration_ms" => 5}, attrs)

      build_conn()
      |> put_req_header("authorization", "Bearer #{plain}")
      |> patch(~p"/api/tasks/#{goal.id}/after_goal", body)
      |> json_response(200)
    end
  end

  describe "without a reload of the page" do
    test "the tile appears on a failed attempt and goes on a success", ctx do
      goal = waiting_goal(ctx.team)
      view = wall(ctx.conn)
      assert needs_you(view) == []

      report(goal, 1)
      assert view |> settle() |> needs_you() == [id(goal)]
      assert stat(view, "needs_you") == 1
      assert has_element?(view, "##{id(goal)} [data-wall-goal-attempts]", "1 attempt")

      report(goal, 1)
      assert view |> settle() |> needs_you() == [id(goal)]
      assert has_element?(view, "##{id(goal)} [data-wall-goal-attempts]", "2 attempts")

      report(goal, 0)
      assert view |> settle() |> needs_you() == []
      assert stat(view, "needs_you") == 0
    end

    test "a failure followed at once by a success leaves no tile", ctx do
      goal = waiting_goal(ctx.team)
      view = wall(ctx.conn)

      report(goal, 1)
      report(goal, 0)

      assert view |> settle() |> needs_you() == []
      assert stat(view, "needs_you") == 0
      assert has_element?(view, "#wall-latest-activity-title")
      refute has_element?(view, "[data-wall-goal]")
    end
  end
end
