defmodule KanbanWeb.AgentsLive.WallGroupsTest do
  @moduledoc """
  The two groups of the wall's tiles, Needs you and Working (W3360): their headings,
  the count in the first card, a tile that moves from one to the other, and the button
  of a tile that needs the user.

  A page with two elements of one id fails in `Phoenix.LiveViewTest`, so every render
  here also checks that no tile is in both groups.
  """
  # Not async: the LiveViews read the test's database connection, and a query counter
  # and a telemetry handler are global.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.AgentSessionsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias Kanban.TelemetryHelpers
  alias KanbanWeb.AgentsLive.Filters

  @agent "Claude Opus 5.6"
  @wall "/agents"
  @needs_you "#wall-needs-you"
  @working "#wall-working"
  @panel "[data-wall-panel]"

  setup :register_and_log_in_user

  setup %{user: user} do
    %{team: team(user)}
  end

  defp team(owner) do
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    %{owner: owner, board: board, cols: cols}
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

  # A task that has waited for review for `seconds`.
  defp waiting(team, agent, seconds \\ 60) do
    task = claim(team, agent)

    set(task,
      column_id: team.cols["Review"].id,
      position: task.id,
      needs_review: true,
      review_requested_at: DateTime.add(DateTime.utc_now(), -seconds)
    )

    task
  end

  defp set(task, changes),
    do: Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: changes)

  defp report(team, task, agent, state, attempt \\ 1) do
    params = %{
      "claim_id" => task.claim_id,
      "agent_name" => agent,
      "events" => [%{"step" => "after_doing", "state" => state, "attempt" => attempt}]
    }

    held = Task |> Repo.get!(task.id) |> Repo.preload(:column)
    {:ok, _} = team.owner |> Scope.for_user() |> AgentActivity.record_events(held, params)
  end

  defp wall(conn, path \\ @wall) do
    {:ok, view, _html} = live(conn, path)
    view
  end

  defp all(view, selector),
    do: view |> render() |> LazyHTML.from_document() |> LazyHTML.query(selector)

  # The DOM ids of a group's tiles, in order.
  defp group(view, group),
    do: view |> all("#{group}-tiles > [data-wall-tile]") |> LazyHTML.attribute("id")

  defp groups(view), do: {group(view, @needs_you), group(view, @working)}

  defp headings(view),
    do: for(title <- all(view, "[data-wall-group-title]"), do: squish(LazyHTML.text(title)))

  defp squish(text), do: text |> String.split() |> Enum.join(" ")

  defp needs_you(view) do
    view
    |> all("[data-wall-stat=needs_you] [data-wall-stat-value]")
    |> LazyHTML.text()
    |> String.trim()
    |> String.to_integer()
  end

  defp id(task), do: "wall-tile-#{task.id}"
  defp press(view, selector), do: view |> element(selector) |> render_click()

  # `task`'s last signal is now 40 minutes old on the page, with no message to it.
  defp silence(view, task) do
    old = fn
      %{id: id} = held when id == task.id ->
        %{held | last_signal_at: DateTime.add(DateTime.utc_now(), -40, :minute)}

      other ->
        other
    end

    :sys.replace_state(view.pid, fn state ->
      update_in(state.socket.assigns.task_sets, fn sets ->
        %{sets | tasks: Enum.map(sets.tasks, old), roster_tasks: Enum.map(sets.roster_tasks, old)}
      end)
    end)
  end

  defp count_queries(view, fun) do
    pid = view.pid
    seen = :counters.new(1, [])
    id = "w3360-#{System.unique_integer([:positive])}"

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

  describe "the groups" do
    test "hold what needs the user, in order, and the other tiles", ctx do
      failed = claim(ctx.team, "Failed")
      report(ctx.team, failed, "Failed", "failed")
      silent = claim(ctx.team, "Silent")
      set(silent, last_signal_at: DateTime.add(DateTime.utc_now(), -40, :minute))
      recent = waiting(ctx.team, "Recent", 60)
      longest = waiting(ctx.team, "Longest", 600)
      working = claim(ctx.team)
      ctx.user |> session_token_fixture(ctx.team.board) |> live_session_fixture()

      view = wall(ctx.conn)
      {needs_you, [first, session]} = groups(view)

      assert needs_you == Enum.map([failed, silent, longest, recent], &id/1)
      assert first == id(working)
      assert has_element?(view, "##{session}[data-wall-session]")
      assert headings(view) == ["Needs you", "Working"]
      assert needs_you(view) == 4

      # Each group is named by its heading.
      for group <- [@needs_you, @working] do
        assert has_element?(view, "section#{group}[aria-labelledby=#{bare(group)}-title]")
        assert has_element?(view, "#{group} > h2#{group}-title")
      end
    end

    defp bare("#" <> id), do: id

    # Edge case: an empty Needs you group.
    test "With nothing in Needs you the group has no heading and the count is 0", ctx do
      task = claim(ctx.team)
      view = wall(ctx.conn)

      assert headings(view) == ["Working"]
      assert groups(view) == {[], [id(task)]}
      assert needs_you(view) == 0
      refute has_element?(view, "#{@needs_you}[aria-labelledby]")
    end

    # Edge case: an empty Working group.
    test "With nothing in Working the group has no heading", ctx do
      task = waiting(ctx.team, @agent)
      view = wall(ctx.conn)

      assert headings(view) == ["Needs you"]
      assert groups(view) == {[id(task)], []}
      assert needs_you(view) == 1
      refute has_element?(view, "#{@working}[aria-labelledby]")
    end

    test "A wall with no tile has neither heading", ctx do
      view = wall(ctx.conn)
      assert headings(view) == []
      assert groups(view) == {[], []}
      assert has_element?(view, "#wall-empty")
    end

    # Edge case: one agent with tiles in both groups.
    test "One agent with tiles in both groups has only the selected one marked", ctx do
      failed = claim(ctx.team)
      report(ctx.team, failed, @agent, "failed")
      working = claim(ctx.team)
      view = wall(ctx.conn)
      assert groups(view) == {[id(failed)], [id(working)]}

      for task <- [failed, working] do
        press(view, "##{id(task)} > [data-wall-open-panel]")
        assert has_element?(view, @panel)
        assert view |> all("[data-selected=true]") |> LazyHTML.attribute("id") == [id(task)]

        press(view, "[data-wall-panel-close]")
        refute has_element?(view, @panel)
        assert view |> all("[data-selected=true]") |> Enum.empty?()
        assert groups(view) == {[id(failed)], [id(working)]}
      end
    end

    # Request changes leaves the task in Review until its agent moves it.
    test "A task whose reviewer asked for changes no longer needs the user", ctx do
      task = waiting(ctx.team, @agent)
      view = wall(ctx.conn)
      assert group(view, @needs_you) == [id(task)]

      set(task, review_status: :changes_requested)
      send(view.pid, :refresh_agents_data)

      assert groups(view) == {[], [id(task)]}
      assert needs_you(view) == 0
      refute has_element?(view, "[data-wall-action]")
    end
  end

  describe "the Needs you count" do
    test "The Needs you count does not change with the status filter", ctx do
      failed = claim(ctx.team, "Failed")
      report(ctx.team, failed, "Failed", "failed")
      waiting(ctx.team, "Waiting")
      claim(ctx.team)
      view = wall(ctx.conn)
      assert needs_you(view) == 2

      shown =
        for status <- Filters.statuses() do
          press(view, "#agents-status-#{status}")
          assert {status, needs_you(view)} == {status, 2}

          # Nor when the counts are worked out again, on the tick and on a load.
          for message <- [:tick, :refresh_agents_data] do
            send(view.pid, message)
            assert {status, message, needs_you(view)} == {status, message, 2}
          end

          view |> group(@needs_you) |> length()
        end

      # The tiles do follow the status.
      assert 0 in shown
      assert 1 in shown
    end

    test "is of the chosen board", ctx do
      other = team(ctx.user)
      waiting(ctx.team, "Here")
      waiting(other, "There")

      assert ctx.conn |> wall() |> needs_you() == 2
      assert ctx.conn |> wall("#{@wall}?board_id=#{other.board.id}") |> needs_you() == 1
    end
  end

  describe "a tile that changes its state" do
    test "A tile that moves between groups is shown once, in its new group", ctx do
      moving = claim(ctx.team, "Codex")
      staying = claim(ctx.team)
      view = wall(ctx.conn)
      assert group(view, @needs_you) == []

      queries = count_queries(view, fn -> report(ctx.team, moving, "Codex", "failed") end)
      assert queries == 0
      assert groups(view) == {[id(moving)], [id(staying)]}
      assert headings(view) == ["Needs you", "Working"]
      assert needs_you(view) == 1

      # A tick between the two changes nothing of where it is.
      send(view.pid, :tick)
      assert groups(view) == {[id(moving)], [id(staying)]}

      report(ctx.team, moving, "Codex", "finished", 2)
      {[], working} = groups(view)
      assert Enum.sort(working) == Enum.sort([id(moving), id(staying)])
      assert headings(view) == ["Working"]
      assert needs_you(view) == 0
    end

    test "two that change together each arrive once, in order", ctx do
      [one, two] = for agent <- ["Abe", "Zed"], do: claim(ctx.team, agent)
      # The one claimed first comes first, whatever its agent's name.
      set(two, claimed_at: DateTime.utc_now(:second) |> DateTime.add(-2, :hour))
      view = wall(ctx.conn)

      # Both wait in the page's mailbox before it handles the first.
      :sys.suspend(view.pid)
      report(ctx.team, two, "Zed", "failed")
      report(ctx.team, one, "Abe", "failed")
      :sys.resume(view.pid)

      assert groups(view) == {[id(two), id(one)], []}
      assert headings(view) == ["Needs you"]
    end

    test "The tick moves a task that has gone silent to Needs you without a reload", ctx do
      quiet = claim(ctx.team, "Codex")
      staying = claim(ctx.team)
      view = wall(ctx.conn)
      silence(view, quiet)
      assert group(view, @needs_you) == []

      assert count_queries(view, fn -> send(view.pid, :tick) end) == 0

      assert groups(view) == {[id(quiet)], [id(staying)]}
      assert has_element?(view, "##{id(quiet)} [data-wall-action=panel]", "Check on it")
      assert needs_you(view) == 1
    end

    test "the order inside a group holds when only its times change", ctx do
      for {agent, seconds} <- [{"One", 60}, {"Two", 600}, {"Three", 6_000}],
          do: waiting(ctx.team, agent, seconds)

      for agent <- ["Four", "Five"], do: claim(ctx.team, agent)
      view = wall(ctx.conn)
      before = groups(view)

      for _ <- 1..3, do: send(view.pid, :tick)
      assert groups(view) == before
    end
  end

  describe "the button of a tile" do
    test "See the failure opens the panel, and a second press leaves it open", ctx do
      opened = [:kanban, :agents_live, :panel_opened]
      TelemetryHelpers.attach_telemetry(opened)
      task = claim(ctx.team)
      report(ctx.team, task, @agent, "failed")
      view = wall(ctx.conn)
      button = "##{id(task)} [data-wall-action=panel]"
      assert has_element?(view, button, "See the failure")

      # A double click sends the event of the closed panel's button twice.
      event = %{"agent" => @agent, "owner" => to_string(ctx.user.id), "open" => true}
      press(view, button)
      render_click(view, "select_agent", event)

      assert has_element?(view, @panel, @agent)
      assert has_element?(view, "##{id(task)}[data-selected=true]")
      assert_received {:telemetry_event, ^opened, _, %{view: :inline}}
      refute_received {:telemetry_event, ^opened, _, _}

      # Without `open` the same event closes it, as a tile does.
      render_click(view, "select_agent", Map.delete(event, "open"))
      refute has_element?(view, @panel)
    end

    test "opens the panel of its agent in place of another agent's", ctx do
      silent = claim(ctx.team, "Codex")
      set(silent, last_signal_at: DateTime.add(DateTime.utc_now(), -40, :minute))
      working = claim(ctx.team)
      view = wall(ctx.conn)

      press(view, "##{id(working)} > [data-wall-open-panel]")
      press(view, "##{id(silent)} [data-wall-action=panel]")

      assert has_element?(view, @panel, "Codex")
      assert view |> all("[data-selected=true]") |> LazyHTML.attribute("id") == [id(silent)]
    end

    test "The Review button opens /review with the tile's task selected", ctx do
      _oldest = waiting(ctx.team, "Older", 6_000)
      task = waiting(ctx.team, @agent)
      view = wall(ctx.conn)

      link = element(view, "##{id(task)} [data-wall-action=review]", "Review")
      assert {:error, {:live_redirect, %{to: to}}} = result = render_click(link)
      assert to == "/review?task=#{task.id}"

      # Without the task's id the page selects the oldest one.
      {:ok, review, _html} = follow_redirect(result, ctx.conn)
      ident = "[data-review-detail-header-ident]"
      assert has_element?(review, ident, Repo.get!(Task, task.id).identifier)
    end

    test "A viewer who may not review sees the tile without a Review button", ctx do
      theirs = team(user_fixture())
      task = waiting(theirs, "Codex")

      {:ok, _} = Boards.add_user_to_board(theirs.board, ctx.user, :read_only, theirs.owner)
      view = wall(ctx.conn)
      assert group(view, @needs_you) == [id(task)]
      refute has_element?(view, "[data-wall-action]")
      assert needs_you(view) == 1

      colleague = user_fixture()
      {:ok, _} = Boards.add_user_to_board(theirs.board, colleague, :modify, theirs.owner)
      view = build_conn() |> log_in_user(colleague) |> wall()
      assert group(view, @needs_you) == [id(task)]
      assert has_element?(view, "##{id(task)} [data-wall-action=review]")
    end
  end
end
