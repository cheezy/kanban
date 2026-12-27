defmodule KanbanWeb.AgentsLive.HeldTaskEditTest do
  @moduledoc """
  An ordinary edit of a task an agent holds, made while an Agents page is open (D538):
  the wall, its open panel and the agent's own page show it, whatever is in Ready, and
  read nothing again for an edit that changes nothing they show. Which edits count is
  tested field by field in `KanbanWeb.AgentsLive.WallStateTest`.
  """
  # Not async: the LiveViews read the test's database connection.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Accounts
  alias Kanban.Accounts.Scope
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Targets
  alias Kanban.Tasks
  alias Kanban.Tasks.BulkActions
  alias Kanban.Tasks.Task
  alias KanbanWeb.AgentKey

  @agent "Claude Opus 5.5"
  @panel "#wall-side > [data-wall-panel]"
  @panel_task "[data-live-panel-task-link]"
  @new_title "Renamed while the page is open"

  setup :register_and_log_in_user

  # The agent holds the only task, so nothing is in Ready.
  setup %{user: user} do
    team = team(user)
    %{team: team, task: claim(team)}
  end

  defp team(owner) do
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    %{owner: owner, board: board, cols: cols}
  end

  defp claim(team, agent \\ @agent) do
    task = task_fixture(team.cols["Ready"])

    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], team.owner, team.board.id, task.identifier, agent)

    now = DateTime.utc_now()
    claimed_at = now |> DateTime.add(-1, :hour) |> DateTime.truncate(:second)

    Task
    |> where([t], t.id == ^claimed.id)
    |> Repo.update_all(set: [claimed_at: claimed_at, last_signal_at: now])

    claimed
  end

  defp edit(task, attrs) do
    {:ok, edited} =
      Task |> Repo.get!(task.id) |> Repo.preload(:column) |> Tasks.update_task(attrs)

    edited
  end

  defp open(conn, path \\ ~p"/agents") do
    {:ok, view, _html} = live(conn, path)
    view
  end

  defp own_page(team), do: ~p"/agents/live/#{AgentKey.encode({@agent, to_string(team.owner.id)})}"

  defp reads_again?(view), do: :sys.get_state(view.pid).socket.assigns.refresh_scheduled?

  # The page must have asked for the load itself, which then runs now instead of after
  # the debounce.
  defp follow(view, message \\ :refresh_agents_data) do
    assert reads_again?(view)
    send(view.pid, message)
    render(view)
  end

  defp tile(task), do: "#wall-tile-#{task.id}"
  defp title(task), do: "#{tile(task)} [data-wall-tile-title]"

  defp open_panel(view, team) do
    render_hook(view, "select_agent", %{"agent" => @agent, "owner" => to_string(team.owner.id)})
    assert has_element?(view, @panel)
  end

  describe "the wall" do
    test "Agents page: renaming a held task in another session changes the tile",
         %{conn: conn, team: team, task: task} do
      # A new member makes the page read again too, so the colleague joins before it opens.
      colleague = user_fixture()
      {:ok, _} = Boards.add_user_to_board(team.board, colleague, :modify, team.owner)

      session =
        build_conn()
        |> log_in_user(colleague)
        |> open(~p"/boards/#{team.board}/tasks/#{task}/edit")

      view = open(conn)
      assert has_element?(view, title(task), task.title)
      refute reads_again?(view)

      session |> form("#task-form", task: %{title: @new_title}) |> render_submit()

      follow(view)
      assert has_element?(view, title(task), @new_title)
    end

    test "it shows the new title when something is in Ready too",
         %{conn: conn, team: team, task: task} do
      task_fixture(team.cols["Ready"])
      view = open(conn)

      edit(task, %{title: @new_title})
      follow(view)
      assert has_element?(view, title(task), @new_title)
    end

    # Edge case: the panel is open on the task.
    test "the open panel shows the new title", %{conn: conn, team: team, task: task} do
      view = open(conn)
      open_panel(view, team)

      edit(task, %{title: @new_title})
      follow(view)
      assert has_element?(view, "#{@panel} #{@panel_task}", @new_title)
    end

    test "the open panel shows the new title while a status hides the tile",
         %{conn: conn, team: team, task: task} do
      view = open(conn, ~p"/agents?status=silent")
      refute has_element?(view, tile(task))
      open_panel(view, team)

      edit(task, %{title: @new_title})
      follow(view)
      assert has_element?(view, "#{@panel} #{@panel_task}", @new_title)

      view |> element("#agents-status-active") |> render_click()
      assert has_element?(view, title(task), @new_title)
    end

    # Edge case: the task's priority or its goal changes instead.
    test "a new goal changes the tile, and a new priority reads nothing again",
         %{conn: conn, team: team, task: task} do
      goal = task_fixture(team.cols["Backlog"], %{type: :goal})
      target = delivery_target_fixture(team.owner, %{name: "Spring release"})
      {:ok, _} = team.owner |> Scope.for_user() |> Targets.assign_goal(goal, target)
      view = open(conn)

      edit(task, %{priority: :critical, description: "More to read"})
      refute reads_again?(view)

      edit(task, %{parent_id: goal.id})
      follow(view)

      assert has_element?(
               view,
               "#{tile(task)} [data-wall-tile-goal]",
               "Goal #{goal.identifier}"
             )
    end

    # Edge case: the edit arrives just after the task left Doing.
    test "an edit just after the task left Doing does not bring its tile back",
         %{conn: conn, team: team, task: task} do
      view = open(conn)
      assert has_element?(view, tile(task))

      {:ok, _} =
        Task
        |> Repo.get!(task.id)
        |> Repo.preload(:column)
        |> Tasks.move_task(team.cols["Backlog"], 0)

      edit(task, %{title: @new_title})
      follow(view)
      refute has_element?(view, tile(task))

      edit(task, %{title: "Renamed again"})
      refute reads_again?(view)
      refute has_element?(view, tile(task))
    end

    test "an edit of a task that is not on the page reads nothing again",
         %{conn: conn, user: user, team: team, task: task} do
      waiting = task_fixture(team.cols["Backlog"])
      other = user |> team() |> claim()

      view = open(conn)
      edit(waiting, %{title: @new_title})
      refute reads_again?(view)

      # A task held on another board than the one the page shows is not on it, nor on the
      # open panel of the agent that holds both.
      view = open(conn, ~p"/agents?board_id=#{team.board.id}")
      open_panel(view, team)
      edit(other, %{title: @new_title})
      refute reads_again?(view)

      edit(task, %{title: @new_title})
      assert reads_again?(view)
    end

    test "tasks reassigned together show the new owner", %{conn: conn, team: team, task: task} do
      other = claim(team, "Codex")
      colleague = user_fixture(%{name: "Grace Hopper"})
      {:ok, _} = Boards.add_user_to_board(team.board, colleague, :modify, team.owner)
      view = open(conn)
      refute has_element?(view, tile(task), "Grace Hopper")

      scope = Scope.for_user(team.owner)
      ids = [task.id, other.id]
      {:ok, %{count: 2}} = BulkActions.assign(scope, team.board, ids, colleague.id)

      follow(view)
      for held <- [task, other], do: assert(has_element?(view, tile(held), "Grace Hopper"))
    end
  end

  describe "the agent's own page" do
    test "it shows the new title of a task the agent holds",
         %{conn: conn, team: team, task: task} do
      view = open(conn, own_page(team))
      assert has_element?(view, @panel_task, task.title)

      edit(task, %{title: @new_title})
      follow(view, :refresh)
      assert has_element?(view, @panel_task, @new_title)
    end

    test "it reads nothing again for an edit it does not show",
         %{conn: conn, team: team, task: task} do
      other = claim(team, "Codex")
      waiting = task_fixture(team.cols["Backlog"])
      view = open(conn, own_page(team))

      edit(task, %{priority: :critical, description: "More to read"})
      edit(other, %{title: @new_title})
      edit(waiting, %{title: @new_title})
      refute reads_again?(view)
    end

    # The page keeps the lost board's own topic, which tells it when access comes back.
    test "it reads nothing again for a task on a board the viewer lost",
         %{team: team, task: task} do
      lost = team(team.owner)
      other = claim(lost)
      viewer = user_fixture()

      for %{board: board} <- [team, lost],
          do: {:ok, _} = Boards.add_user_to_board(board, viewer, :read_only, team.owner)

      view = build_conn() |> log_in_user(viewer) |> open(own_page(team))
      assert has_element?(view, @panel_task, other.title)

      {:ok, _} = Boards.remove_user_from_board(lost.board, viewer, team.owner)
      refute has_element?(view, @panel_task, other.title)

      edit(other, %{title: @new_title})
      refute reads_again?(view)

      edit(task, %{title: @new_title})
      assert reads_again?(view)
    end

    # How `Kanban.Tasks.Dependencies` and a bulk action say that tasks changed.
    test "it follows every message that carries a changed task",
         %{team: team, task: task} = ctx do
      renamed = %{(Task |> Repo.get!(task.id) |> Repo.preload(:column)) | title: @new_title}

      for message <- [{:task_updated, renamed}, {:tasks_changed, [renamed]}] do
        view = open(ctx.conn, own_page(team))
        send(view.pid, message)
        assert reads_again?(view)
      end
    end

    test "a replay follows no edit", %{conn: conn, team: team, task: task} do
      view = open(conn, "#{own_page(team)}/tasks/#{task.id}")
      assert has_element?(view, "[data-agent-live-replay]", task.title)

      edit(task, %{title: @new_title})
      refute reads_again?(view)
    end
  end

  # Who holds a task, or who must act on it, changes in an ordinary edit (D540).
  describe "an edit of the assignee, the review setting, the status or the goal" do
    setup %{team: team} do
      colleague = user_fixture(%{name: "Grace Hopper"})
      {:ok, _} = Boards.add_user_to_board(team.board, colleague, :modify, team.owner)
      %{colleague: colleague}
    end

    defp in_review(team, task) do
      Task
      |> where([t], t.id == ^task.id)
      |> Repo.update_all(
        set: [column_id: team.cols["Review"].id, needs_review: true, completed_by_agent: @agent]
      )
    end

    # What the page shows of its tiles, without the times.
    defp tiles(view) do
      for tile <-
            view |> render() |> LazyHTML.from_document() |> LazyHTML.query("[data-wall-tile]"),
          do: {LazyHTML.attribute(tile, "id"), LazyHTML.attribute(tile, "aria-label")}
    end

    test "Task form: a new assignee in one session changes the open wall in another",
         %{conn: conn, team: team, task: task, colleague: colleague} do
      session =
        build_conn()
        |> log_in_user(colleague)
        |> open(~p"/boards/#{team.board}/tasks/#{task}/edit")

      wall = open(conn)
      own = open(conn, own_page(team))
      refute has_element?(wall, tile(task), "Grace Hopper")
      assert has_element?(own, @panel_task, task.title)

      session
      |> form("#task-form", task: %{assigned_to_id: colleague.id})
      |> render_submit()

      follow(wall)
      assert has_element?(wall, tile(task), "Grace Hopper")
      follow(own, :refresh)
      refute has_element?(own, @panel_task)
    end

    test "clearing Needs Review takes a task in Review out of Needs you",
         %{conn: conn, team: team, task: task} do
      in_review(team, task)
      wall = open(conn)
      own = open(conn, own_page(team))
      assert has_element?(wall, "#wall-needs-you #{tile(task)}")

      edit(task, %{needs_review: false})
      follow(wall)
      refute has_element?(wall, "#wall-needs-you #{tile(task)}")
      follow(own, :refresh)
    end

    test "a status set to Open and a new goal are followed by both pages",
         %{conn: conn, team: team, task: task} do
      goal = task_fixture(team.cols["Backlog"], %{type: :goal})

      for attrs <- [%{status: :open}, %{parent_id: goal.id}] do
        wall = open(conn)
        own = open(conn, own_page(team))
        edit(task, attrs)
        follow(wall)
        follow(own, :refresh)
        assert tiles(wall) == tiles(open(conn))
      end
    end

    # Edge case: the new assignee's agents are not visible to the viewer.
    test "a viewer sees only what a fresh page would show them",
         %{team: team, task: task, colleague: colleague} do
      hidden = colleague |> team() |> claim()
      viewer = user_fixture()
      {:ok, _} = Boards.add_user_to_board(team.board, viewer, :read_only, team.owner)
      conn = build_conn() |> log_in_user(viewer)
      wall = open(conn)

      edit(task, %{assigned_to_id: colleague.id})
      follow(wall)

      assert has_element?(wall, tile(task), "Grace Hopper")
      refute has_element?(wall, tile(hidden))
      assert tiles(wall) == tiles(open(conn))
    end
  end

  # Found by the exploratory session of D540.
  describe "a change of what is shown beside a held task" do
    defp text(view), do: view |> render() |> LazyHTML.from_document() |> LazyHTML.text()

    test "both pages show a task an agent made that is moved to Doing",
         %{conn: conn, user: user, team: team} do
      made =
        task_fixture(team.cols["Backlog"], %{created_by_agent: @agent, created_by_id: user.id})

      wall = open(conn)
      own = open(conn, own_page(team))
      refute has_element?(wall, tile(made))

      {:ok, _} = Tasks.move_task(made, team.cols["Doing"], 0)
      follow(wall)
      assert has_element?(wall, tile(made))
      follow(own, :refresh)
      assert has_element?(own, @panel_task, made.title)
    end

    test "both pages show the owner's new name", %{conn: conn, user: user, team: team} do
      # A new board makes the pages read again too, so it is there before they open.
      empty = team(user).board
      wall = open(conn)
      own = open(conn, own_page(team))
      other = open(conn, ~p"/agents?board_id=#{empty.id}")

      {:ok, _} = Accounts.update_user_name(user, %{name: "Renamed Person"})
      follow(wall)
      follow(own, :refresh)
      for view <- [wall, own], do: assert(text(view) =~ "Renamed Person")
      refute reads_again?(other)
    end

    test "both pages follow the target of the task's goal",
         %{conn: conn, team: team, task: task} do
      scope = Scope.for_user(team.owner)
      goal = task_fixture(team.cols["Backlog"], %{type: :goal})
      target = delivery_target_fixture(team.owner, %{name: "Spring release"})
      Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: [parent_id: goal.id])
      wall = open(conn)
      own = open(conn, own_page(team))
      wall_target = "#{tile(task)} [data-wall-tile-target]"
      own_target = "[data-live-panel-target]"

      both = fn check ->
        follow(wall)
        follow(own, :refresh)
        check.(wall, wall_target)
        check.(own, own_target)
      end

      {:ok, goal} = Targets.assign_goal(scope, goal, target)
      both.(&assert(has_element?(&1, &2, "Spring release")))

      {:ok, target} = Targets.update_target(scope, target, %{name: "Summer release"})
      both.(&assert(has_element?(&1, &2, "Summer release")))

      {:ok, target} = Targets.update_target(scope, target, %{target_date: ~D[2020-01-01]})
      both.(fn _view, _target -> :ok end)
      assert has_element?(own, "[data-live-panel-target-status=missed]")

      {:ok, _} = Targets.update_target(scope, target, %{description: "Not shown here"})
      refute reads_again?(wall)

      {:ok, _} = Targets.unassign_goal(scope, goal)
      both.(&refute(has_element?(&1, &2)))
    end

    test "the wall shows a board's new name", %{conn: conn, team: team} do
      wall = open(conn)
      {:ok, _} = Boards.update_board(team.board, %{name: "Renamed board"}, team.owner)
      assert text(wall) =~ "Renamed board"
      refute text(wall) =~ team.board.name
    end

    test "a board's new description reads nothing again", %{conn: conn, team: team} do
      wall = open(conn)
      {:ok, _} = Boards.update_board(team.board, %{description: "More to read"}, team.owner)
      refute reads_again?(wall)
    end
  end

  # Found by the exploratory session of D538: each of these stayed as it was until
  # something else made the page read again.
  describe "an edit that changes what is shown of other work" do
    # `task` finished `days` ago by the agent, in 30 minutes.
    defp finish(team, task, days \\ 0) do
      done = [
        column_id: team.cols["Done"].id,
        status: :completed,
        completed_at: :second |> DateTime.utc_now() |> DateTime.add(-days, :day),
        completed_by_agent: @agent,
        completed_by_id: team.owner.id,
        time_spent_minutes: 30
      ]

      Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: done)
    end

    test "the agent's own page shows a task that is assigned back to its owner",
         %{conn: conn, team: team, task: task} do
      view = open(conn, own_page(team))
      edit(task, %{assigned_to_id: nil})
      follow(view, :refresh)
      refute has_element?(view, @panel_task)

      edit(task, %{assigned_to_id: team.owner.id})
      follow(view, :refresh)
      assert has_element?(view, @panel_task, task.title)
    end

    test "the agent's own page drops a finished task that is reopened",
         %{conn: conn, team: team, task: task} do
      finish(team, task)
      claim(team)
      view = open(conn, own_page(team))
      assert has_element?(view, "[data-live-panel-earlier-task]", task.identifier)

      edit(task, %{status: :open})
      follow(view, :refresh)
      refute has_element?(view, "[data-live-panel-earlier-task]")
    end

    test "the wall drops an older completion of a task that is reopened",
         %{conn: conn, team: team, task: task} do
      finish(team, task, 3)
      view = open(conn)
      activity = "[data-wall-latest-activity]"
      assert has_element?(view, activity, "Completed #{task.identifier}")

      edit(task, %{status: :open})
      follow(view)
      refute has_element?(view, activity, "Completed #{task.identifier}")
    end

    test "a tile stops naming a goal that is deleted", %{conn: conn, team: team, task: task} do
      goal = task_fixture(team.cols["Backlog"], %{type: :goal})
      target = delivery_target_fixture(team.owner)
      {:ok, _} = team.owner |> Scope.for_user() |> Targets.assign_goal(goal, target)
      # The goal stays in Backlog. Above the task in Doing, its deletion would also move
      # the task up, which the page follows for another reason.
      Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: [parent_id: goal.id])
      view = open(conn)
      assert has_element?(view, "#{tile(task)} [data-wall-tile-goal]")

      {:ok, _} = Task |> Repo.get!(goal.id) |> Tasks.delete_task(team.owner)
      follow(view)
      assert has_element?(view, tile(task))
      refute has_element?(view, "#{tile(task)} [data-wall-tile-goal]")
    end

    test "Earlier today shows a new time spent, in the panel and on the agent's own page",
         %{conn: conn, team: team, task: task} do
      finish(team, task)
      claim(team)
      wall = open(conn)
      open_panel(wall, team)
      own = open(conn, own_page(team))
      spent = "[data-live-panel-earlier-task] [data-spent]"
      for view <- [wall, own], do: assert(has_element?(view, spent, "30m"))

      edit(task, %{time_spent_minutes: 77})
      follow(wall)
      follow(own, :refresh)
      for view <- [wall, own], do: assert(has_element?(view, spent, "1h 17m"))
    end
  end
end
