defmodule KanbanWeb.AgentsLive.WallPanelTest do
  @moduledoc """
  An agent's live panel beside the tiles of the wall (W3359): what opens it, what
  it shows and leaves out, what it survives and what closes it. Its three actions
  are in `ActionsTest`, `CommentActionTest` and `FollowActionTest`.
  """
  # Not async: the LiveViews read the test's database connection, and a query
  # counter and a telemetry handler are global.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.AgentSessionsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.Sessions
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias Kanban.TelemetryHelpers
  alias KanbanWeb.AgentKey

  @agent "Claude Opus 5.5"
  @side "#wall-side"
  @panel "#{@side} > [data-wall-panel]"
  @latest "#{@side} > [data-wall-latest-activity]"
  @close "#{@panel} > [data-wall-panel-close]"
  @no_task "#{@panel} [data-live-panel-no-task]"
  @release "#{@panel} [data-live-panel-release]"
  @wall "/agents?view=wall"

  setup :register_and_log_in_user

  setup %{user: user} do
    %{team: team(user)}
  end

  defp team(owner) do
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    %{owner: owner, board: board, cols: cols}
  end

  # A board someone else owns, with `user` on it.
  defp shared_team(user) do
    theirs = team(user_fixture())
    {:ok, _} = Boards.add_user_to_board(theirs.board, user, :modify, theirs.owner)
    theirs
  end

  # Claimed an hour ago and signalled just now, so its light is Active.
  defp claim(team, agent \\ @agent) do
    task = task_fixture(team.cols["Ready"])

    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], team.owner, team.board.id, task.identifier, agent)

    now = DateTime.add(DateTime.utc_now(), -2)
    claimed_at = now |> DateTime.add(-1, :hour) |> DateTime.truncate(:second)
    set(claimed, claimed_at: claimed_at, last_signal_at: now)
    claimed
  end

  # `agent` finished a task `seconds` ago and holds none.
  defp finish(team, agent, seconds \\ 0) do
    at = :second |> DateTime.utc_now() |> DateTime.add(-seconds)

    task = claim(team, agent)

    set(task,
      column_id: team.cols["Done"].id,
      position: task.id,
      status: :completed,
      claimed_at: at,
      last_signal_at: at,
      completed_at: at,
      completed_by_agent: agent,
      completed_by_id: team.owner.id,
      # Or the row's own times would keep an old agent recent.
      inserted_at: DateTime.to_naive(at),
      updated_at: DateTime.to_naive(at)
    )
  end

  defp set(task, changes),
    do: Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: changes)

  defp report(team, task, step, state) do
    params = %{
      "claim_id" => task.claim_id,
      "agent_name" => @agent,
      "events" => [%{"step" => step, "state" => state}]
    }

    held = Task |> Repo.get!(task.id) |> Repo.preload(:column)
    {:ok, _} = team.owner |> Scope.for_user() |> AgentActivity.record_events(held, params)
  end

  defp wall(conn, path \\ @wall) do
    {:ok, view, _html} = live(conn, path)
    view
  end

  defp tile(task), do: "#wall-tile-#{task.id}"
  defp key(team, agent \\ @agent), do: AgentKey.encode({agent, to_string(team.owner.id)})
  defp press(view, selector), do: view |> element(selector) |> render_click()

  defp open(view, task) do
    press(view, "#{tile(task)} > [data-wall-open-panel]")
    view
  end

  # The section of one task, found by its id: two boards can use one identifier.
  defp panel_task(task),
    do: "#{@panel} [data-live-panel-task]:has(#comment-task-button-#{task.id})"

  defp selected(view) do
    view
    |> all("[data-wall-tile][data-selected=true], [data-wall-idle-agent][data-selected=true]")
    |> LazyHTML.attribute("id")
    |> Enum.sort()
  end

  defp all(view, selector),
    do: view |> render() |> LazyHTML.from_document() |> LazyHTML.query(selector)

  defp reload(view) do
    send(view.pid, :refresh_agents_data)
    render(view)
  end

  defp count_queries(view, fun) do
    pid = view.pid
    seen = :counters.new(1, [])
    id = "w3359-#{System.unique_integer([:positive])}"

    handler = fn _event, _measurements, _metadata, _config ->
      if self() == pid, do: :counters.add(seen, 1, 1)
    end

    :telemetry.attach(id, [:kanban, :repo, :query], handler, nil)

    try do
      fun.()
      render(view)
      :counters.get(seen, 1)
    after
      :telemetry.detach(id)
    end
  end

  describe "opening and closing" do
    test "Selecting a tile opens the panel in place of Latest activity", ctx do
      task = claim(ctx.team)
      view = wall(ctx.conn)
      assert has_element?(view, @latest)
      refute has_element?(view, @panel)

      open(view, task)

      assert has_element?(view, @panel, @agent)
      assert has_element?(view, panel_task(task))
      refute has_element?(view, @latest)
      assert selected(view) == ["wall-tile-#{task.id}"]
      # The agent's own page is one link away, and the apps' view is only there.
      assert has_element?(view, ~s(#{@panel} a[href="/agents/live/#{key(ctx.team)}"]))
      refute has_element?(view, "[data-live-panel-apps]")
    end

    test "its button says which panel it opens and whether it is open", ctx do
      task = claim(ctx.team)
      view = wall(ctx.conn)
      button = "#{tile(task)} > button[data-wall-open-panel]"
      assert has_element?(view, "#{button}[aria-expanded=false]", "Show live panel of #{@agent}")

      open(view, task)

      assert has_element?(view, "#{button}[aria-expanded=true]")
      [controls] = view |> all(button) |> LazyHTML.attribute("aria-controls")
      assert has_element?(view, "#{@side} > ##{controls}[data-wall-panel]")
    end

    test "Closing the panel shows Latest activity again and returns focus to what opened it",
         ctx do
      task = claim(ctx.team)
      view = wall(ctx.conn)

      # Opening remembers the control, and the panel takes the focus.
      opener = "#{tile(task)} > [data-wall-open-panel]"
      assert view |> commands(opener, "phx-click") |> Enum.map(&hd/1) == ["push_focus", "push"]
      open(view, task)
      assert [["focus", _panel]] = commands(view, @panel, "phx-mounted")

      # Closing tries the column, then a control of the agent, then the opener.
      assert [
               ["focus", %{"to" => @side}],
               ["focus", %{"to" => fallback}],
               ["pop_focus", _],
               ["push", %{"event" => "clear_agent_filter"}]
             ] = commands(view, @close, "phx-click")

      assert fallback == ~s([data-wall-opener="#{key(ctx.team)}"])
      assert has_element?(view, fallback)
      assert has_element?(view, "#{@side}[tabindex='-1']")

      press(view, @close)

      refute has_element?(view, @panel)
      assert has_element?(view, @latest)
      assert selected(view) == []
      assert has_element?(view, "#{opener}[aria-expanded=false]")
    end

    defp commands(view, selector, attribute) do
      [json] = view |> all(selector) |> LazyHTML.attribute(attribute)
      Jason.decode!(json)
    end

    test "Selecting either tile of an agent with two tasks opens one panel and marks both tiles",
         ctx do
      tasks = [claim(ctx.team), claim(ctx.team)]
      other = claim(ctx.team, "Codex")
      marked = tasks |> Enum.map(&"wall-tile-#{&1.id}") |> Enum.sort()

      for task <- tasks do
        view = ctx.conn |> wall() |> open(task)

        assert view |> all(@panel) |> Enum.count() == 1
        for held <- tasks, do: assert(has_element?(view, panel_task(held)))
        assert selected(view) == marked

        # Another agent's tile moves the mark and the panel.
        open(view, other)
        assert selected(view) == ["wall-tile-#{other.id}"]
        assert view |> all(@panel) |> Enum.count() == 1
        assert has_element?(view, panel_task(other))
      end
    end

    test "selecting the open agent again closes its panel", ctx do
      task = claim(ctx.team)
      view = ctx.conn |> wall() |> open(task) |> open(task)

      refute has_element?(view, @panel)
      assert has_element?(view, @latest)
      assert selected(view) == []
    end

    test "a card between tasks, an idle agent and a folded one open their panels", ctx do
      token = session_token_fixture(ctx.team.owner, ctx.team.board)
      live_session_fixture(token, %{agent_name: "Between", activity: "after_goal"})
      finish(ctx.team, "Recent")
      finish(ctx.team, "Folded", 3 * 86_400)
      view = wall(ctx.conn)
      press(view, "#wall-idle-older-toggle")

      for {agent, id} <- [
            {"Between", "wall-session-#{key(ctx.team, "Between")}-0"},
            {"Recent", "wall-idle-#{key(ctx.team, "Recent")}"},
            {"Folded", "wall-idle-#{key(ctx.team, "Folded")}"}
          ] do
        press(view, "##{id} > [data-wall-open-panel]")

        assert has_element?(view, "#{@panel} [data-live-agent-panel]", agent)
        assert selected(view) == [id]
      end
    end

    test "A forged or unknown agent key opens no panel and changes nothing", ctx do
      task = claim(ctx.team)
      hidden = team(user_fixture())
      claim(hidden, "Hidden")
      view = wall(ctx.conn)

      forged = [
        %{"agent" => "Nobody", "owner" => to_string(ctx.user.id)},
        %{"agent" => @agent, "owner" => to_string(hidden.owner.id)},
        %{"agent" => "Hidden", "owner" => to_string(hidden.owner.id)},
        %{"agent" => [@agent], "owner" => %{"x" => 1}},
        %{"agent" => @agent},
        %{}
      ]

      for params <- forged do
        render_hook(view, "select_agent", params)
        refute has_element?(view, @panel)
        assert has_element?(view, @latest)
        assert selected(view) == []
      end

      # Nor does one move a panel that is open.
      open(view, task)
      for params <- forged, do: render_hook(view, "select_agent", params)
      assert has_element?(view, panel_task(task))
      assert selected(view) == ["wall-tile-#{task.id}"]
    end

    test "an agent in the address opens nothing", ctx do
      claim(ctx.team)
      view = wall(ctx.conn, "#{@wall}&agent=#{key(ctx.team)}")

      refute has_element?(view, @panel)
    end

    test "opening emits panel_opened once, and closing and a reload emit nothing", ctx do
      task = claim(ctx.team)
      view = wall(ctx.conn)
      opened = [:kanban, :agents_live, :panel_opened]
      TelemetryHelpers.attach_telemetry(opened)

      open(view, task)
      assert_receive {:telemetry_event, ^opened, %{count: 1}, %{view: :inline}}

      reload(view)
      press(view, @close)
      refute_receive {:telemetry_event, ^opened, _, _}
    end

    test "a member who does not own the board sees no Release task in the side panel", ctx do
      theirs = shared_team(ctx.user)
      task = claim(theirs)
      mine = claim(ctx.team, "Mine")
      view = ctx.conn |> wall() |> open(task)

      assert has_element?(view, "#{@panel} [data-live-panel-comment]")
      assert has_element?(view, "#{@panel} [data-live-panel-follow]")
      refute has_element?(view, @release)

      open(view, mine)
      assert has_element?(view, @release)
    end
  end

  describe "the room for it" do
    # The controls of a tile change where the row has room for both columns, so
    # the three numbers have to stay together.
    test "the controls change at the width where the right column fits beside the tiles", ctx do
      task = claim(ctx.team)
      view = wall(ctx.conn)

      assert has_element?(view, ~S(.\@container\/wall > [data-wall-main]))
      flex = &(view |> all(&1) |> LazyHTML.attribute("style") |> hd())
      assert [_, cards] = Regex.run(~r/flex: 999 1 (\d+)px/, flex.("[data-wall-cards]"))
      assert [_, side] = Regex.run(~r/flex: 1 1 (\d+)px/, flex.(@side))
      assert [_, gap] = Regex.run(~r/gap: (\d+)px/, flex.("[data-wall-main]"))
      width = [cards, side, gap] |> Enum.map(&String.to_integer/1) |> Enum.sum()

      assert has_element?(view, ~s(#{tile(task)} > a[class~="@min-[#{width}px]/wall:hidden"]))
      button = "#{tile(task)} > button.hidden"
      assert has_element?(view, ~s(#{button}[class~="@min-[#{width}px]/wall:block"]))
    end
  end

  describe "while it is open" do
    test "A step event updates the tile and the open panel once each", ctx do
      task = claim(ctx.team)
      view = ctx.conn |> wall() |> open(task)
      log = "#{panel_task(task)} [data-live-panel-part=log] li"
      before = view |> all(log) |> Enum.count()

      queries = count_queries(view, fn -> report(ctx.team, task, "planner", "started") end)

      assert queries == 0
      assert has_element?(view, "#{tile(task)} [data-agent-step-chip][data-step=planner]")
      assert view |> all(log) |> Enum.count() == before + 1
      assert selected(view) == ["wall-tile-#{task.id}"]
    end

    test "a failed hook shows on the tile and in the panel", ctx do
      task = claim(ctx.team)
      view = ctx.conn |> wall() |> open(task)
      report(ctx.team, task, "after_doing", "failed")

      assert has_element?(view, "#{tile(task)}[data-signal=failed]")
      assert has_element?(view, "#{panel_task(task)} [data-live-panel-part=hooks]", "after_doing")
    end

    test "it stays through a tick, a reload and a failed reload", ctx do
      task = claim(ctx.team)
      view = ctx.conn |> wall() |> open(task)
      open? = fn -> has_element?(view, panel_task(task)) and selected(view) != [] end

      assert count_queries(view, fn -> send(view.pid, :tick) end) == 0
      assert open?.()

      reload(view)
      assert open?.()

      # As in wall_test's "a failed reload keeps the last counts".
      Repo.query!("CREATE TEMPORARY TABLE tasks (shadow integer)")
      log = ExUnit.CaptureLog.capture_log(fn -> reload(view) end)
      assert log =~ "keeping last-good data"
      assert open?.()
      Repo.query!("DROP TABLE pg_temp.tasks")
    end

    test "a reload shows the agent's next task in the panel", ctx do
      task = claim(ctx.team)
      view = ctx.conn |> wall() |> open(task)
      next = claim(ctx.team)

      reload(view)

      assert has_element?(view, panel_task(next))
      assert next.id in for("wall-tile-" <> id <- selected(view), do: String.to_integer(id))
    end

    # Edge case: the chosen status hides the tile of the open panel.
    test "The status filter hides the selected tile", ctx do
      task = claim(ctx.team)
      view = ctx.conn |> wall() |> open(task)

      press(view, "#agents-status-failed_hook")
      refute has_element?(view, tile(task))
      assert has_element?(view, panel_task(task))

      # What opened it is gone, so closing leaves the focus on the column.
      reload(view)
      assert has_element?(view, panel_task(task))

      # The tile is still marked when it comes back.
      render_patch(view, @wall)
      assert selected(view) == ["wall-tile-#{task.id}"]
    end

    test "A task released elsewhere leaves the open panel without an error", ctx do
      [gone, kept] = [claim(ctx.team), claim(ctx.team)]
      view = ctx.conn |> wall() |> open(gone)

      {:ok, _} = Task |> Repo.get!(gone.id) |> Tasks.unclaim_task(ctx.user, nil)
      reload(view)

      refute has_element?(view, panel_task(gone))
      assert has_element?(view, panel_task(kept))
      assert selected(view) == ["wall-tile-#{kept.id}"]
    end

    # Edge case: the agent leaves the page with its only task.
    test "The agent's only task is released while its panel is open", ctx do
      task = claim(ctx.team)
      view = ctx.conn |> wall() |> open(task)

      {:ok, _} = Task |> Repo.get!(task.id) |> Tasks.unclaim_task(ctx.user, nil)

      for _ <- 1..2 do
        reload(view)
        refute has_element?(view, tile(task))
        assert has_element?(view, @no_task, "Not working on a task")
        refute has_element?(view, panel_task(task))
      end

      # Its next claim is in the same panel.
      next = claim(ctx.team)
      reload(view)
      assert has_element?(view, panel_task(next))

      press(view, @close)
      assert has_element?(view, @latest)
    end
  end

  describe "an agent known only by its session between tasks" do
    setup ctx do
      token = session_token_fixture(ctx.team.owner, ctx.team.board)
      live_session_fixture(token, %{agent_name: "Between", activity: "after_goal"})
      view = wall(ctx.conn)
      press(view, "#wall-session-#{key(ctx.team, "Between")}-0 > [data-wall-open-panel]")
      {:ok, _ended} = Sessions.end_for_token(token)
      reload(view)

      %{view: view}
    end

    test "keeps its panel when the session ends", %{view: view, team: team} do
      assert has_element?(view, "#{@panel} [data-live-agent-panel]", "Between")
      assert has_element?(view, @no_task)
      refute has_element?(view, "[data-wall-session]")

      next = claim(team, "Between")
      reload(view)
      assert has_element?(view, panel_task(next))
    end

    test "loses its panel when another board is chosen", %{view: view, user: user} do
      render_patch(view, ~p"/agents?view=wall&board_id=#{team(user).board.id}")

      refute has_element?(view, @panel)
      assert has_element?(view, @latest)
    end
  end

  describe "a change of what the wall shows" do
    test "an idle agent's panel closes when its board is lost", ctx do
      theirs = shared_team(ctx.user)
      finish(theirs, "Recent")
      view = wall(ctx.conn)
      press(view, "#wall-idle-#{key(theirs, "Recent")} > [data-wall-open-panel]")
      assert has_element?(view, @panel, "Recent")

      lose(view, theirs, ctx.user)

      refute has_element?(view, @panel)
      assert has_element?(view, @latest)
    end

    # Edge case: the viewer is taken off the one board the agent works on.
    test "The agent's board is lost while its panel is open", ctx do
      theirs = shared_team(ctx.user)
      task = claim(theirs)
      view = ctx.conn |> wall() |> open(task)

      lose(view, theirs, ctx.user)

      refute has_element?(view, @panel)
      assert has_element?(view, @latest)
      refute render(view) =~ task.title
    end

    test "Losing a board also closes a panel its last task had already left", ctx do
      theirs = shared_team(ctx.user)
      task = claim(theirs)
      view = ctx.conn |> wall() |> open(task)
      {:ok, _} = Task |> Repo.get!(task.id) |> Tasks.unclaim_task(theirs.owner, nil)
      reload(view)
      assert has_element?(view, @no_task)

      lose(view, theirs, ctx.user)

      refute has_element?(view, @panel)
    end

    test "a member added to another board leaves an emptied panel open", ctx do
      task = claim(ctx.team)
      other = team(ctx.user)
      view = ctx.conn |> wall() |> open(task)
      {:ok, _} = Task |> Repo.get!(task.id) |> Tasks.unclaim_task(ctx.user, nil)
      reload(view)
      assert has_element?(view, @no_task)

      {:ok, _} = Boards.add_user_to_board(other.board, user_fixture(), :modify, ctx.user)
      send(view.pid, {Kanban.Boards, :members_changed, other.board.id})
      reload(view)
      assert has_element?(view, @no_task)

      next = claim(ctx.team)
      reload(view)
      assert has_element?(view, panel_task(next))
    end

    test "Losing access to a board removes its tasks from the open panel", ctx do
      theirs = shared_team(ctx.user)
      # One member's agent, with a task on each of two boards the viewer sees.
      second = team(theirs.owner)
      {:ok, _} = Boards.add_user_to_board(second.board, ctx.user, :modify, theirs.owner)
      [lost, kept] = [claim(theirs), claim(second)]
      view = ctx.conn |> wall() |> open(lost)
      assert has_element?(view, panel_task(lost))
      assert has_element?(view, panel_task(kept))

      lose(view, theirs, ctx.user)

      refute has_element?(view, panel_task(lost))
      assert has_element?(view, panel_task(kept))
      refute render(view) =~ lost.title
    end

    defp lose(view, team, user) do
      {:ok, _} = Boards.remove_user_from_board(team.board, user, team.owner)
      send(view.pid, {Kanban.Boards, :members_changed, team.board.id})
      reload(view)
    end

    test "A board change closes the panel of an agent not on that board", ctx do
      task = claim(ctx.team)
      other = team(ctx.user)
      claim(other, "Codex")
      view = ctx.conn |> wall() |> open(task)

      # The agent is on this board, so its panel stays.
      render_patch(view, "#{@wall}&board_id=#{ctx.team.board.id}")
      assert has_element?(view, panel_task(task))
      assert selected(view) == ["wall-tile-#{task.id}"]

      render_patch(view, "#{@wall}&board_id=#{other.board.id}")
      refute has_element?(view, @panel)
      assert has_element?(view, @latest)

      # And it does not come back by itself.
      render_patch(view, @wall)
      refute has_element?(view, @panel)
      assert selected(view) == []
    end

    test "a change of view closes the panel, both ways", ctx do
      task = claim(ctx.team)
      view = ctx.conn |> wall() |> open(task)

      render_patch(view, ~p"/agents")
      refute has_element?(view, "[data-live-agent-panel]")

      view |> element("[data-agent-roster-card]") |> render_click()
      assert has_element?(view, "[data-live-agent-panel]")

      render_patch(view, @wall)
      refute has_element?(view, "[data-live-agent-panel]")
      assert selected(view) == []
    end
  end

  # Edge case: an agent known only by a task it created.
  test "An agent that has completed nothing opens a panel with zero totals", ctx do
    {:ok, _} =
      ctx.team.cols["Ready"] |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Writer"})

    view = wall(ctx.conn)
    press(view, "[data-wall-idle-agent] > [data-wall-open-panel]")

    assert has_element?(view, "#{@panel} [data-live-agent-panel]", "Writer")
    [totals] = view |> all("#{@panel} [data-live-panel-totals]") |> Enum.map(&LazyHTML.text/1)
    assert String.trim(totals) == "Completed today: 0 · Last 7 days: 0"
  end
end
