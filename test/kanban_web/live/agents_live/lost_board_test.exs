defmodule KanbanWeb.AgentsLive.LostBoardTest do
  @moduledoc """
  What an open Agents page keeps when the viewer loses a board and the reload that
  follows fails with a database error (D521): nothing of the lost board, and
  everything of the boards still allowed that says which board it is of.

  The order is forced. The page is suspended while the access goes and the database
  is broken, so it hears of the loss and then runs the reload that fails.
  """
  # Not async: the LiveViews read the test's database connection.
  use KanbanWeb.ConnCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.AgentSessionsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias KanbanWeb.AgentKey

  @both "Both Boards"
  @only "Lost Only"
  @panel "[data-wall-panel]"

  setup :register_and_log_in_user

  setup %{user: user} do
    owner = user_fixture()

    %{kept: shared_team(owner, user, "Kept"), lost: shared_team(owner, user, "Lost")}
  end

  defp shared_team(owner, user, name) do
    board = ai_optimized_board_fixture(owner)
    {:ok, _} = Boards.add_user_to_board(board, user, :modify, owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    %{owner: owner, board: board, cols: cols, name: name}
  end

  # Every title starts with the name of its team, so a page that holds nothing of the
  # lost board never says "Lost".
  defp claim(team, agent \\ @both) do
    task = task_fixture(team.cols["Ready"], %{title: "#{team.name} task"})

    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], team.owner, team.board.id, task.identifier, agent)

    claimed
  end

  defp finish(team, agent) do
    team
    |> claim(agent)
    |> Ecto.Changeset.change(
      title: "#{team.name} finished",
      column_id: team.cols["Done"].id,
      status: :completed,
      completed_at: DateTime.utc_now(:second),
      completed_by_agent: agent,
      completed_by_id: team.owner.id
    )
    |> Repo.update!()
  end

  defp failed_goal(team) do
    goal =
      team.cols["Doing"]
      |> task_fixture(%{type: :goal, title: "#{team.name} goal"})
      |> Ecto.Changeset.change(after_goal_status: :pending)
      |> Repo.update!()

    team |> finish("Finisher") |> Ecto.Changeset.change(parent_id: goal.id) |> Repo.update!()

    attempt = %{"exit_code" => 1, "reported_at" => DateTime.to_iso8601(DateTime.utc_now())}
    {:ok, goal} = goal.id |> Tasks.get_task!() |> Tasks.report_after_goal(attempt)
    goal
  end

  defp report_failure(team, task, command) do
    event = %{
      "step" => "after_doing",
      "state" => "failed",
      "attempt" => 1,
      "failed_command" => command
    }

    params = %{"claim_id" => task.claim_id, "agent_name" => @both, "events" => [event]}
    task = Task |> Repo.get!(task.id) |> Repo.preload(:column)
    {:ok, _} = team.owner |> Scope.for_user() |> AgentActivity.record_events(task, params)
  end

  defp wall(conn, path \\ "/agents") do
    {:ok, view, _html} = live(conn, path)
    view
  end

  defp remove(team, user),
    do: {:ok, _} = Boards.remove_user_from_board(team.board, user, team.owner)

  # A temporary table shadows the real one, so the read of the tasks fails and the
  # read of the viewer's boards does not.
  defp break_reads, do: Repo.query!("CREATE TEMPORARY TABLE tasks (shadow integer)")
  defp mend_reads, do: Repo.query!("DROP TABLE pg_temp.tasks")

  # The page hears of `change` and then has its reload fail. Gives the page's HTML.
  defp fail_reload_after(view, change) do
    :sys.suspend(view.pid)
    change.()
    break_reads()
    send(view.pid, :refresh_agents_data)
    :sys.resume(view.pid)

    log = ExUnit.CaptureLog.capture_log(fn -> render(view) end)
    assert log =~ "load failed, keeping last-good data"
    html = render(view)
    assert html =~ "Agent data could not be refreshed just now."
    html
  end

  defp lose(view, %{lost: lost, user: user}),
    do: fail_reload_after(view, fn -> remove(lost, user) end)

  defp tile?(view, task), do: has_element?(view, "#wall-tile-#{task.id}")

  defp open_panel(view, task) do
    view |> element("#wall-tile-#{task.id} > [data-wall-open-panel]") |> render_click()
    assert has_element?(view, @panel)
  end

  defp stat(view, name) do
    view
    |> render()
    |> LazyHTML.from_document()
    |> LazyHTML.query("[data-wall-stat=#{name}] [data-wall-stat-value]")
    |> LazyHTML.text()
    |> String.trim()
    |> String.to_integer()
  end

  describe "/agents, when the reload after a loss fails" do
    test "the lost board's tile goes, and the tile of a board still allowed stays", ctx do
      kept_task = claim(ctx.kept)
      lost_task = claim(ctx.lost)
      view = wall(ctx.conn)
      assert tile?(view, lost_task)

      refute lose(view, ctx) =~ "Lost"
      refute tile?(view, lost_task)
      assert tile?(view, kept_task)

      # Nor does a tick bring it back from what the page still holds.
      send(view.pid, :tick)
      refute render(view) =~ "Lost"
      assert tile?(view, kept_task)
    end

    test "losing the only board leaves an empty wall", ctx do
      remove(ctx.kept, ctx.user)
      claim(ctx.lost)
      finish(ctx.lost, @only)
      failed_goal(ctx.lost)
      task_fixture(ctx.lost.cols["Ready"], %{title: "Lost ready"})
      view = wall(ctx.conn)
      assert has_element?(view, "[data-wall-up-next]")

      refute lose(view, ctx) =~ "Lost"
      refute has_element?(view, "[data-wall-tile]")
      refute has_element?(view, "[data-wall-idle-agent]")
      refute has_element?(view, "[data-wall-up-next]")
      assert has_element?(view, "[data-latest-activity-empty]")
      assert has_element?(view, "[data-finished-today-empty]")

      for name <- ~w(needs_you working idle created_today completed_today),
          do: assert({name, stat(view, name)} == {name, 0})
    end

    test "a page that shows only the lost board is emptied", ctx do
      claim(ctx.lost)
      view = wall(ctx.conn, ~p"/agents?board_id=#{ctx.lost.board.id}")

      refute lose(view, ctx) =~ "Lost"
      refute has_element?(view, "[data-wall-tile]")
    end

    test "the counts are of the boards still allowed", ctx do
      claim(ctx.kept, "Keeper")
      claim(ctx.lost, @only)
      failed_goal(ctx.lost)
      view = wall(ctx.conn)
      assert {stat(view, "working"), stat(view, "needs_you")} == {2, 1}
      assert {stat(view, "created_today"), stat(view, "completed_today")} == {3, 1}

      lose(view, ctx)
      assert {stat(view, "working"), stat(view, "needs_you")} == {1, 0}
      assert {stat(view, "created_today"), stat(view, "completed_today")} == {1, 0}
    end

    test "Latest activity drops the lost board's entries and its failed command", ctx do
      kept_task = claim(ctx.kept)
      lost_task = claim(ctx.lost)
      report_failure(ctx.kept, kept_task, "mix credo --strict")
      report_failure(ctx.lost, lost_task, "mix secret.task")
      view = wall(ctx.conn)
      assert has_element?(view, "[data-latest-entry]", "mix secret.task")

      refute lose(view, ctx) =~ "mix secret.task"
      assert has_element?(view, "[data-latest-entry]", "mix credo --strict")
    end

    test "Finished today and the idle strip keep only the boards still allowed", ctx do
      finish(ctx.kept, "Idle Keeper")
      finish(ctx.lost, @only)
      view = wall(ctx.conn)
      assert has_element?(view, "[data-wall-idle-agent]", @only)

      refute lose(view, ctx) =~ "Lost"
      assert has_element?(view, "[data-finished-task]", "Kept finished")
      assert has_element?(view, "[data-wall-idle-agent]", "Idle Keeper")
      assert stat(view, "idle") == 1
    end

    test "the tile of a lost board's failed goal goes, and a kept board's stays", ctx do
      kept_goal = failed_goal(ctx.kept)
      lost_goal = failed_goal(ctx.lost)
      view = wall(ctx.conn)
      assert has_element?(view, "#wall-goal-#{lost_goal.id}")

      refute lose(view, ctx) =~ "Lost"
      refute has_element?(view, "#wall-goal-#{lost_goal.id}")
      assert has_element?(view, "#wall-goal-#{kept_goal.id}")
      assert stat(view, "needs_you") == 1
    end

    test "a session between tasks on the lost board goes", ctx do
      for {team, name} <- [{ctx.kept, "Kept Session"}, {ctx.lost, "Lost Session"}] do
        team.owner
        |> session_token_fixture(team.board)
        |> live_session_fixture(%{agent_name: name})
      end

      view = wall(ctx.conn)
      assert render(view) =~ "Lost Session"

      html = lose(view, ctx)
      refute html =~ "Lost Session"
      assert html =~ "Kept Session"
    end

    # Its counts do not say which boards they are of, so the card goes until a load.
    test "Up next over several boards goes, and comes back with the next load", ctx do
      task_fixture(ctx.kept.cols["Ready"], %{title: "Kept ready"})
      task_fixture(ctx.lost.cols["Ready"], %{title: "Lost ready"})
      view = wall(ctx.conn)
      assert has_element?(view, "[data-wall-up-next]", "Lost ready")

      refute lose(view, ctx) =~ "Lost"
      refute has_element?(view, "[data-wall-up-next]")

      mend_reads()
      send(view.pid, :refresh_agents_data)
      assert has_element?(view, "[data-wall-up-next]", "Kept ready")
      refute render(view) =~ "Lost"
    end

    test "Up next of the one board chosen stays when another board is lost", ctx do
      task_fixture(ctx.kept.cols["Ready"], %{title: "Kept ready"})
      view = wall(ctx.conn, ~p"/agents?board_id=#{ctx.kept.board.id}")

      lose(view, ctx)
      assert has_element?(view, "[data-wall-up-next]", "Kept ready")
    end

    test "the open panel of an agent on the lost board alone closes", ctx do
      task = claim(ctx.lost, @only)
      view = wall(ctx.conn)
      open_panel(view, task)

      refute lose(view, ctx) =~ "Lost"
      refute has_element?(view, @panel)
      assert has_element?(view, "[data-latest-activity-empty]")
    end

    test "the open panel of an agent on both boards keeps the allowed board's task", ctx do
      kept_task = claim(ctx.kept)
      lost_task = claim(ctx.lost)
      finish(ctx.lost, @both)
      view = wall(ctx.conn)
      open_panel(view, kept_task)
      assert has_element?(view, @panel, "Lost task")
      assert has_element?(view, "#{@panel} [title='Lost finished']")

      refute lose(view, ctx) =~ "Lost"
      assert has_element?(view, @panel, "Kept task")

      # What the panel is derived from holds nothing of the board either.
      send(view.pid, :tick)
      refute render(view) =~ "Lost"
      refute has_element?(view, "#comment-task-button-#{lost_task.id}")
    end

    # A task can have a goal of another board, as rows written before 2026-10-20 do.
    test "a kept task no longer names its goal or target of the lost board", ctx do
      target = delivery_target_fixture(ctx.user, %{name: "Lost target"})

      in_goal = fn task, goal ->
        task |> Ecto.Changeset.change(parent_id: goal.id) |> Repo.update!()
      end

      [lost_goal, kept_goal] =
        for team <- [ctx.lost, ctx.kept] do
          team.cols["Doing"]
          |> task_fixture(%{type: :goal, title: "#{team.name} goal"})
          |> Ecto.Changeset.change(target_id: target.id)
          |> Repo.update!()
        end

      kept_task = ctx.kept |> claim() |> in_goal.(lost_goal)
      ctx.kept |> claim() |> in_goal.(kept_goal)
      view = wall(ctx.conn)
      open_panel(view, kept_task)
      assert has_element?(view, "#wall-tile-#{kept_task.id}", "Lost target")
      assert has_element?(view, "[data-live-panel-goal][title='Lost goal']")

      refute lose(view, ctx) =~ "Lost goal"
      refute has_element?(view, "#wall-tile-#{kept_task.id}", "Lost target")
      assert has_element?(view, "[data-live-panel-goal][title='Kept goal']")

      send(view.pid, :tick)
      refute render(view) =~ "Lost goal"
    end

    test "an open comment dialog on the lost board's task closes", ctx do
      task = claim(ctx.lost)
      view = wall(ctx.conn)
      open_panel(view, task)
      assert render_click(view, "open_comment", %{"id" => to_string(task.id)}) =~ "comment-thread"

      html = lose(view, ctx)
      refute html =~ "comment-thread"
      refute html =~ "Lost"
    end

    test "an open Mark as finished dialog on the lost board's goal closes", ctx do
      goal = failed_goal(ctx.lost)
      view = wall(ctx.conn)
      render_click(view, "open_finish_goal", %{"id" => to_string(goal.id)})
      assert has_element?(view, "[data-finish-goal-title]", "Lost goal")

      refute lose(view, ctx) =~ "Lost"
      refute has_element?(view, "[data-finish-goal-title]")
    end

    test "a second failed reload changes nothing more", ctx do
      kept_task = claim(ctx.kept)
      report_failure(ctx.kept, kept_task, "mix credo --strict")
      claim(ctx.lost)
      view = wall(ctx.conn)
      lose(view, ctx)

      send(view.pid, :refresh_agents_data)
      refute render(view) =~ "Lost"
      assert tile?(view, kept_task)
      assert has_element?(view, "[data-latest-entry]", "mix credo --strict")
    end
  end

  test "/agents: a failed reload with no board lost keeps the whole page", ctx do
    kept_task = claim(ctx.kept)
    lost_task = claim(ctx.lost)
    task_fixture(ctx.kept.cols["Ready"], %{title: "Kept ready"})
    view = wall(ctx.conn)
    open_panel(view, kept_task)

    html = fail_reload_after(view, fn -> :ok end)
    assert html =~ "Lost task"
    assert tile?(view, lost_task)
    assert has_element?(view, @panel, "Kept task")
    assert has_element?(view, "[data-wall-up-next]", "Kept ready")
  end

  # The agent's own page reads itself again as it hears of the loss, and does not
  # rescue that read: the page ends and the browser opens it afresh, so it never
  # keeps what it had.
  test "/agents/live/:agent_key: a failed read after a loss ends the page", ctx do
    claim(ctx.kept)
    claim(ctx.lost)
    path = ~p"/agents/live/#{AgentKey.encode({@both, to_string(ctx.lost.owner.id)})}"
    view = wall(ctx.conn, path)
    assert render(view) =~ "Lost task"

    Process.flag(:trap_exit, true)
    ref = Process.monitor(view.pid)

    ExUnit.CaptureLog.capture_log(fn ->
      :sys.suspend(view.pid)
      remove(ctx.lost, ctx.user)
      break_reads()
      :sys.resume(view.pid)
      assert_receive {:DOWN, ^ref, :process, _pid, {%Postgrex.Error{}, _stack}}, 2_000
    end)

    # The first render of the page opened again reads nothing.
    static = ctx.conn |> get(path) |> html_response(200)
    assert static =~ "data-agent-live-loading"
    refute static =~ "Lost task"

    mend_reads()
    html = ctx.conn |> wall(path) |> render()
    assert html =~ "Kept task"
    refute html =~ "Lost task"
  end
end
