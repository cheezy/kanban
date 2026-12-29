defmodule KanbanWeb.AgentsLive.WallTest do
  @moduledoc """
  The wall, which is the page at `/agents` (W3301): a tile per claimed task in the
  wall's order, and live tiles that follow a broadcast with no query, the tick
  with at most the last signals, and a claim with a reload. And its stat cards (W3339). And its Latest activity
  panel (W3341). And a card per session between tasks (W3342). And the goal and
  target of each tile (W3344). An old address with a `view`, and an event of the
  removed Roster, are in `KanbanWeb.AgentsLiveTest`.
  """
  # Not async: the query counter is a global telemetry handler.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.AgentActivityFixtures
  import Kanban.AgentSessionsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures
  import KanbanWeb.AgentsLiveHelpers, only: [show_events: 1]
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.AgentActivity.AgentSession
  alias Kanban.AgentActivity.Sessions
  alias Kanban.Agents.LiveRoster
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Targets
  alias Kanban.Tasks
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim
  alias KanbanWeb.AgentKey
  alias KanbanWeb.AgentsLive.Components.Wall
  alias KanbanWeb.AgentsLive.DataLoader

  @agent "Claude Opus 5.5"
  @tiles "#wall-grid [data-wall-tile]"

  setup :register_and_log_in_user

  setup %{user: user} do
    team = team(user)
    %{team: team, task: claim(team)}
  end

  defp team(owner) do
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    %{owner: owner, board: board, cols: cols}
  end

  # A claim made 3 hours ago and signalled 2 seconds ago, so its light is Active.
  defp claim(team, agent \\ @agent) do
    task = task_fixture(team.cols["Ready"])

    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], team.owner, team.board.id, task.identifier, agent)

    now = DateTime.add(DateTime.utc_now(), -2)
    claimed_at = now |> DateTime.add(-3, :hour) |> DateTime.truncate(:second)

    Task
    |> where([t], t.id == ^claimed.id)
    |> Repo.update_all(set: [claimed_at: claimed_at, last_signal_at: now])

    %{claimed | claimed_at: claimed_at, last_signal_at: now}
  end

  defp fresh(task), do: Task |> Repo.get!(task.id) |> Repo.preload(:column)

  defp report(team, task, events, agent \\ @agent) do
    params = %{"claim_id" => task.claim_id, "agent_name" => agent, "events" => events}

    {:ok, _} =
      team.owner |> Scope.for_user() |> AgentActivity.record_events(fresh(task), params)
  end

  defp step(name, state, extra \\ %{}), do: Map.merge(%{"step" => name, "state" => state}, extra)

  # An event `seconds` after now: the claim's own event is from just now, and a
  # page drops an event older than it.
  defp stored(team, task, seconds, step, state) do
    at = DateTime.add(DateTime.utc_now(), seconds)
    attrs = %{step: step, state: state, occurred_at: at, reason: nil, reason_code: nil}

    task
    |> activity_event_fixture(attrs, team.owner)
    |> ActivityPayload.build(fresh(task))
  end

  defp assigns(view), do: :sys.get_state(view.pid).socket.assigns

  # The tiles, as `all/2` reads the page: once the events sent so far are applied.
  defp tile_ids(view) do
    view
    |> show_events()
    |> LazyHTML.from_document()
    |> LazyHTML.query(@tiles)
    |> Enum.map(&(&1 |> LazyHTML.attribute("id") |> List.first()))
  end

  defp tile(task), do: "#wall-tile-#{task.id}"

  # The ids of the status pills that say they are pressed.
  defp pressed(view) do
    view
    |> render()
    |> LazyHTML.from_document()
    |> LazyHTML.query(~s(#agents-status-pills button[aria-pressed="true"]))
    |> LazyHTML.attribute("id")
  end

  defp press(view, status), do: view |> element("#agents-status-#{status}") |> render_click()

  defp fail_hook(team, task, agent) do
    report(team, task, [step("after_doing", "failed", %{"attempt" => 1})], agent)
  end

  # `minutes` pass with no signal and no message to the page: in what it holds, and in
  # the tasks, whose last signals it reads before a light turns.
  defp pass(view, minutes) do
    from(t in Task, where: not is_nil(t.last_signal_at))
    |> update([t], set: [last_signal_at: datetime_add(t.last_signal_at, ^(-minutes), "minute")])
    |> Repo.update_all([])

    :sys.replace_state(view.pid, fn state ->
      update_in(state.socket.assigns.task_sets, fn sets ->
        age = fn tasks -> Enum.map(tasks, &age_task(&1, minutes)) end
        %{sets | tasks: age.(sets.tasks), roster_tasks: age.(sets.roster_tasks)}
      end)
    end)
  end

  defp age_task(%{last_signal_at: %DateTime{} = at} = task, minutes),
    do: %{task | last_signal_at: DateTime.add(at, -minutes, :minute)}

  defp age_task(task, _minutes), do: task

  @clocks [:last_signal_at, :claimed_at, :review_requested_at, :waiting_since, :step_started_at] ++
            [:claim_at, :occurred_at]

  # A minute passes on the page, with the tiles it shows no different from the
  # ones it works out next: only what a tile renders from the clock is behind.
  # `pass/2` ages the sets alone, so there the tile itself differs.
  defp pass_a_minute(view) do
    :sys.replace_state(view.pid, fn state ->
      update_in(state.socket.assigns, fn assigns ->
        # A broadcast works out only the agents that reported and keeps the others.
        agents = Enum.map(assigns.agents, &%{&1 | current_tasks: back(&1.current_tasks)})
        sets = back_sets(assigns.task_sets)
        %{assigns | task_sets: sets, agents: agents, wall_tiles: back(assigns.wall_tiles)}
      end)
    end)
  end

  defp back_sets(sets) do
    claims = Map.new(sets.claims, fn {id, claim} -> {id, back_claim(claim)} end)
    %{sets | tasks: back(sets.tasks), roster_tasks: back(sets.roster_tasks), claims: claims}
  end

  # A running step's start is the time of its event.
  defp back_claim(claim) do
    [claim] = back([%{claim | events: back(claim.events)}])
    claim
  end

  defp back(items), do: Enum.map(items, &Enum.reduce(@clocks, &1, fn key, i -> back(i, key) end))

  defp back(item, key) do
    case item do
      %{^key => %DateTime{} = at} -> Map.put(item, key, DateTime.add(at, -60))
      _no_time -> item
    end
  end

  # Moves the claimed `task` to Review, where it started waiting just now.
  defp send_to_review(team, task) do
    Task
    |> where([t], t.id == ^task.id)
    |> Repo.update_all(
      set: [
        column_id: team.cols["Review"].id,
        needs_review: true,
        review_requested_at: DateTime.utc_now()
      ]
    )
  end

  # The queries `view` itself runs while `fun` does and it applies the events of `fun`.
  defp queries_of(view, fun) do
    test = self()
    ref = make_ref()
    id = "w3301-#{System.unique_integer([:positive])}"
    pid = view.pid

    :telemetry.attach(
      id,
      [:kanban, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if self() == pid, do: send(test, {ref, metadata.source})
      end,
      nil
    )

    fun.()
    show_events(view)
    :telemetry.detach(id)
    drain(ref, [])
  end

  defp drain(ref, sources) do
    receive do
      {^ref, source} -> drain(ref, [source | sources])
    after
      0 -> sources
    end
  end

  # What `view` sends its browser while `fun` runs and it applies the events of `fun`.
  defp sent_by(%{pid: pid} = view, fun) do
    :erlang.trace(pid, true, [:send])
    fun.()
    show_events(view)
    :erlang.trace(pid, false, [:send])
    ref = :erlang.trace_delivered(pid)
    assert_receive {:trace_delivered, ^pid, ^ref}
    diffs(pid, [])
  end

  defp diffs(pid, payloads) do
    receive do
      {:trace, ^pid, :send, %{event: "diff", payload: payload}, _to} ->
        diffs(pid, [payload | payloads])
    after
      0 -> payloads
    end
  end

  # The ids of the tasks whose tile is in what was sent.
  defp tiles_in(payloads) do
    ~r/wall-tile-(\d+)/
    |> Regex.scan(inspect(payloads, limit: :infinity, printable_limit: :infinity))
    |> Enum.map(fn [_match, id] -> String.to_integer(id) end)
    |> Enum.uniq()
    |> Enum.sort()
  end

  # A goal whose tasks are done and whose after-goal step has not been reported.
  defp waiting_goal(team) do
    team.cols["Doing"]
    |> task_fixture(%{type: :goal})
    |> Ecto.Changeset.change(after_goal_status: :pending)
    |> Repo.update!()
  end

  defp attempt, do: %{"exit_code" => 0, "reported_at" => DateTime.to_iso8601(DateTime.utc_now())}

  # A failed after-goal step on the board of `task`: the page reads its step and its board.
  defp after_goal(team, task),
    do: %{stored(team, task, 1, "after_doing", "failed") | step: "after_goal"}

  # Claims of `count` agents of their own, each with a running step unless `events` say
  # otherwise.
  defp others(team, count, events \\ [step("implementation", "started")]) do
    for n <- 1..count do
      agent = "Agent #{n}"
      held = claim(team, agent)
      if events != [], do: report(team, held, events, agent)
      held
    end
  end

  # The page, a minute after it was opened, so a value that follows the clock differs.
  defp open_a_minute_ago(conn) do
    {:ok, view, _html} = live(conn, ~p"/agents")
    pass_a_minute(view)
    view
  end

  # What the wall component takes for a viewer with no boards.
  defp empty_wall(assigns) do
    []
    |> DataLoader.count_assigns(%{task_sets: LiveRoster.empty(), timezone: "Etc/UTC"})
    |> Map.merge(%{needs_you_tiles: [], working_tiles: [], groups: [], needs_you_count: 0})
    |> Map.merge(%{reviewable_task_ids: MapSet.new(), idle_agents: []})
    |> Map.merge(%{boards: [], latest_activity: []})
    |> Map.merge(Map.new(assigns))
  end

  # The numbers of the stat cards, by marker.
  defp counts(view) do
    for stat <- all(view, "[data-wall-stats] [data-wall-stat]"), into: %{} do
      {marker(stat, "data-wall-stat"), number(stat, "[data-wall-stat-value]")}
    end
  end

  defp all(view, selector),
    do: view |> show_events() |> LazyHTML.from_document() |> LazyHTML.query(selector)

  defp marker(node, name), do: node |> LazyHTML.attribute(name) |> List.first()

  defp number(node, selector),
    do:
      node |> LazyHTML.query(selector) |> LazyHTML.text() |> String.trim() |> String.to_integer()

  defp set(task, changes),
    do: Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: changes)

  @indicator "[data-agents-wall-toolbar] [data-agents-live-indicator]"

  # Whether the title row comes to show `count` viewers. Presence tells the page
  # about a viewer who joins or leaves in a message of its own.
  defp counts?(view, count, tries \\ 100)
  defp counts?(_view, _count, 0), do: false

  defp counts?(view, count, tries) do
    if has_element?(view, @indicator, "#{count} connected") do
      true
    else
      Process.sleep(20)
      counts?(view, count, tries - 1)
    end
  end

  describe "the title row" do
    # The heading, then the indicator, then the block with the filters: `+` is
    # the next sibling, so any other order matches nothing.
    @row "[data-agents-wall-toolbar] > h1 + [data-agents-live-indicator] + div"

    test "the wall's title row holds the heading and the live indicator before the filters",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      assert has_element?(view, "[data-agents-wall-toolbar] > h1", "Agents")
      assert has_element?(view, "#{@row} #agents-filter-form #agents-filter-board")
      assert has_element?(view, ~s(#{@row}[style*="margin-left: auto"]))
    end

    test "the wall shows the live indicator once", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      indicators =
        view
        |> render()
        |> LazyHTML.from_document()
        |> LazyHTML.query("[data-agents-live-indicator]")

      assert Enum.count(indicators) == 1
      assert has_element?(view, @indicator)
    end

    test "an unknown board_id still renders the title row with All boards", %{conn: conn} do
      for board_id <- ["0", "999999999", "nonsense", ""] do
        {:ok, view, _html} = live(conn, ~p"/agents?#{[board_id: board_id]}")

        assert has_element?(view, "#{@row} #agents-filter-board option[selected]", "All boards")
        assert assigns(view).board_id == nil
      end
    end

    test "never lists a board the viewer cannot see", %{conn: conn, team: team} do
      other = team(user_fixture())
      {:ok, view, _html} = live(conn, ~p"/agents?board_id=#{other.board.id}")

      assert has_element?(view, "#{@row} #agents-filter-board option[value='#{team.board.id}']")
      refute has_element?(view, "#agents-filter-board option[value='#{other.board.id}']")
      assert has_element?(view, "#{@row} #agents-filter-board option[selected]", "All boards")
    end

    test "a wall for a viewer with no boards still shows the title row" do
      conn = log_in_user(build_conn(), user_fixture())
      {:ok, view, _html} = live(conn, ~p"/agents")

      assert assigns(view).boards == []
      assert has_element?(view, "[data-agents-wall-toolbar] > h1", "Agents")
      assert has_element?(view, @indicator)
      assert has_element?(view, "#{@row} #agents-filter-board option", "All boards")
    end

    test "a long board name cannot make the board filter wider than the page",
         %{conn: conn, user: user} do
      board = board_fixture(user, %{name: String.duplicate("W", 50)})

      {:ok, view, _html} = live(conn, ~p"/agents")

      assert has_element?(view, "#agents-filter-board option[value='#{board.id}']")

      # Each level needs it: a level without one grows to the longest option.
      capped = ~s([style*="max-width: 100%"])
      form = "div#{capped} > #agents-filter-form#{capped}"
      assert has_element?(view, "#{form} > #agents-filter-board#{capped}")
    end

    test "the title row speaks every locale and wraps when the words are longer" do
      for {locale, heading, connected} <- [
            {"en", "Agents", "2 connected"},
            {"de", "Agenten", "2 verbunden"},
            {"es", "Agentes", "2 conectados"},
            {"fr", "Agents", "2 connectés"},
            {"ja", "エージェント", "2件接続中"},
            {"pt", "Agentes", "2 conectados"},
            {"zh", "智能体", "2 个已连接"}
          ] do
        html =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            render_component(&Wall.wall/1, empty_wall(connected_count: 2))
          end)

        row = html |> LazyHTML.from_fragment() |> LazyHTML.query("[data-agents-wall-toolbar]")

        assert row |> LazyHTML.query("h1") |> LazyHTML.text() |> String.trim() == heading

        assert row |> LazyHTML.query("[data-agents-live-indicator]") |> LazyHTML.text() =~
                 connected

        assert [style] = LazyHTML.attribute(row, "style")
        assert style =~ "flex-wrap: wrap;"
      end
    end

    test "the wall's viewer count follows a second viewer joining", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      assert counts?(view, 1)

      {:ok, second, _html} = live(conn, ~p"/agents")
      assert counts?(view, 2)

      GenServer.stop(second.pid)
      assert counts?(view, 1)
    end
  end

  describe "the wall" do
    test "shows a tile per claimed task in the wall's order",
         %{conn: conn, team: team, task: task} do
      codex = claim(team, "Codex")
      report(team, codex, [step("after_doing", "failed", %{"attempt" => 1})], "Codex")

      {:ok, view, _html} = live(conn, ~p"/agents")

      assert tile_ids(view) ==
               [tile(codex), tile(task)] |> Enum.map(&String.trim_leading(&1, "#"))

      assert tile_ids(view) == Enum.map(assigns(view).wall_tiles, &"wall-tile-#{&1.id}")
      assert has_element?(view, "[data-agents-wall-toolbar] #agents-filter-board")
      assert has_element?(view, "[data-wall-latest-activity]")
      refute has_element?(view, "[data-live-agent-panel]")
    end

    test "is one column at phone width", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      for id <- ["wall-needs-you-tiles", "wall-working-tiles"] do
        [grid] = view |> all("#wall-grid ##{id}") |> Enum.to_list()
        [class] = LazyHTML.attribute(grid, "class")

        # As many columns of 270 pixels as fit, which on a phone is one, and none
        # wider than the grid itself.
        assert class =~ "grid-cols-[repeat(auto-fill,minmax(min(100%,270px),1fr))]"
        refute class =~ ~r/(^|\s|:)grid-cols-[1-9]/
      end
    end

    test "shows the empty state when no task is claimed", %{conn: conn, team: team, task: task} do
      task |> fresh() |> Tasks.unclaim_task(team.owner)
      {:ok, view, _html} = live(conn, ~p"/agents")

      assert has_element?(view, "#wall-empty", "No task is claimed right now.")
      assert tile_ids(view) == []
    end

    test "names the status when it hides every tile", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents?status=silent")

      assert has_element?(view, "#wall-empty", "No agent matches the status")
      assert tile_ids(view) == []
    end

    test "narrows the tiles to the chosen status", %{conn: conn, team: team, task: task} do
      codex = claim(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents")
      pass(view, 5)
      send(view.pid, :tick)
      render(view)
      assert length(tile_ids(view)) == 2

      view |> element("#agents-status-active") |> render_click()
      assert_patch(view, ~p"/agents?status=active")
      assert tile_ids(view) == []

      assert has_element?(view, "#wall-empty")
      refute has_element?(view, tile(task))
      refute has_element?(view, tile(codex))
    end

    test "ignores a board the viewer cannot see", %{conn: conn, task: task} do
      other = team(user_fixture())
      {:ok, view, _html} = live(conn, ~p"/agents?board_id=#{other.board.id}")

      assert assigns(view).board_id == nil
      assert has_element?(view, tile(task))
    end

    test "shows a read-only member the same tiles", %{conn: conn, user: user} do
      other = team(user_fixture())
      {:ok, _} = Boards.add_user_to_board(other.board, user, :read_only, other.owner)
      gemini = claim(other, "Gemini")

      {:ok, view, _html} = live(conn, ~p"/agents")

      assert has_element?(view, tile(gemini))
    end

    test "drops a board the viewer loses while it is open",
         %{conn: conn, user: user} do
      other = team(user_fixture())
      {:ok, _} = Boards.add_user_to_board(other.board, user, :read_only, other.owner)
      gemini = claim(other, "Gemini")
      {:ok, view, _html} = live(conn, ~p"/agents")
      assert has_element?(view, tile(gemini))

      {:ok, _} = Boards.remove_user_from_board(other.board, user, other.owner)
      send(view.pid, {Kanban.Boards, :members_changed, other.board.id})
      send(view.pid, :refresh_agents_data)

      refute has_element?(view, tile(gemini))
      assert has_element?(view, "[data-agents-wall]")
    end

    test "shows a step reported before the page opened on its tile",
         %{conn: conn, team: team, task: task} do
      report(team, task, [step("implementation", "started")])

      {:ok, view, _html} = live(conn, ~p"/agents")

      assert has_element?(view, "#{tile(task)}[data-signal=active]")
      assert has_element?(view, "#{tile(task)} [data-agent-step-chip][data-step=implementation]")
    end
  end

  describe "the status pills" do
    test "choosing a pill narrows the tiles and patches the URL with the board",
         %{conn: conn, team: team, task: task} do
      codex = claim(team, "Codex")
      fail_hook(team, codex, "Codex")
      board = team.board.id

      {:ok, view, _html} = live(conn, ~p"/agents?board_id=#{board}")
      assert length(tile_ids(view)) == 2

      press(view, :failed_hook)
      url = ~p"/agents?board_id=#{board}&status=failed_hook"
      assert_patch(view, url)
      assert tile_ids(view) == ["wall-tile-#{codex.id}"]
      assert pressed(view) == ["agents-status-failed_hook"]

      {:ok, reloaded, _html} = live(conn, url)
      assert tile_ids(reloaded) == ["wall-tile-#{codex.id}"]
      assert pressed(reloaded) == ["agents-status-failed_hook"]

      press(view, :all)
      assert_patch(view, ~p"/agents?board_id=#{board}")
      assert has_element?(view, tile(task))
      assert has_element?(view, tile(codex))
      assert pressed(view) == ["agents-status-all"]
    end

    test "changing the board on the wall keeps the chosen status", %{conn: conn, user: user} do
      other = team(user)
      {:ok, view, _html} = live(conn, ~p"/agents")
      press(view, :active)

      # Only the board is given, so the status comes from the form itself.
      view |> form("#agents-filter-form", %{board_id: other.board.id}) |> render_change()

      assert_patch(view, ~p"/agents?board_id=#{other.board.id}&status=active")
      assert pressed(view) == ["agents-status-active"]
    end

    test "an unknown status on the wall selects All", %{conn: conn, team: team, task: task} do
      for status <- ["stuck", "ACTIVE", "zz-unknown-zz", "", ["active"]] do
        {:ok, view, html} = live(conn, ~p"/agents?#{[status: status]}")

        assert pressed(view) == ["agents-status-all"]
        assert has_element?(view, tile(task))
        refute html =~ "zz-unknown-zz"

        view |> form("#agents-filter-form", %{board_id: team.board.id}) |> render_change()
        assert_patch(view, ~p"/agents?board_id=#{team.board.id}")
      end
    end

    test "a wall opened without a status has All pressed", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      assert pressed(view) == ["agents-status-all"]
      refute has_element?(view, "#agents-filter-status")
      refute has_element?(view, "select[name=status]")
    end

    test "choosing a pill runs no query", %{conn: conn, team: team} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      assert queries_of(view, fn -> press(view, :quiet) end) == []
      assert_patch(view, ~p"/agents?status=quiet")
      assert pressed(view) == ["agents-status-quiet"]
      assert tile_ids(view) == []

      # The counter does count: a change of board loads.
      change = fn ->
        view |> form("#agents-filter-form", %{board_id: team.board.id}) |> render_change()
      end

      refute queries_of(view, change) == []
    end

    test "a tile that leaves the chosen status on a broadcast leaves the wall",
         %{conn: conn, team: team, task: task} do
      codex = claim(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents")
      press(view, :active)
      assert length(tile_ids(view)) == 2

      fail_hook(team, codex, "Codex")

      assert tile_ids(view) == ["wall-tile-#{task.id}"]
      assert pressed(view) == ["agents-status-active"]
    end
  end

  describe "the empty wall" do
    test "says the wall is empty in every locale" do
      for {locale, text} <- [
            {"en", "No task is claimed right now."},
            {"de", "Gerade ist keine Aufgabe übernommen."},
            {"es", "Ahora mismo no hay ninguna tarea reclamada."},
            {"fr", "Aucune tâche n’est réservée pour le moment."},
            {"ja", "現在、取得されているタスクはありません。"},
            {"pt", "Nenhuma tarefa está reivindicada no momento."},
            {"zh", "目前没有已认领的任务。"}
          ] do
        html =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            render_component(&Wall.wall/1, empty_wall(connected_count: 1))
          end)

        assert html =~ text
      end
    end
  end

  # D537: a tile held the seconds its step had run, so each event sent every tile with a
  # running step again.
  describe "what one update sends" do
    test "a step event sends the tile of the agent that reported and no other",
         %{conn: conn, team: team, task: task} do
      others(team, 3)
      view = open_a_minute_ago(conn)

      sent = sent_by(view, fn -> report(team, task, [step("planner", "started")]) end)

      assert tiles_in(sent) == [task.id]
      assert has_element?(view, "#{tile(task)} [data-agent-step-chip][data-step=planner]")
    end

    # Edge case: an agent has no running step.
    test "a step event sends no tile of an agent with no running step",
         %{conn: conn, team: team, task: task} do
      others(team, 2, [])
      others(team, 1, [step("explorer", "started"), step("explorer", "finished")])
      view = open_a_minute_ago(conn)

      sent = sent_by(view, fn -> report(team, task, [step("planner", "started")]) end)

      assert tiles_in(sent) == [task.id]
    end

    # Edge case: two agents change together.
    test "both changed tiles are sent and no others",
         %{conn: conn, team: team, task: task} do
      [first | _rest] = others(team, 3)
      view = open_a_minute_ago(conn)

      sent =
        sent_by(view, fn ->
          report(team, task, [step("planner", "started")])
          report(team, first, [step("implementation", "finished")], "Agent 1")
        end)

      assert tiles_in(sent) == Enum.sort([task.id, first.id])
      assert has_element?(view, "#{tile(task)} [data-agent-step-chip][data-step=planner]")
      assert has_element?(view, "#{tile(first)} li[data-step=implement][data-status=done]")
    end

    test "Agents page: the message for one step event does not grow with the number of tiles",
         %{conn: conn, team: team, task: task} do
      # Enough claims to fill the latest activity, so both pages show as many entries.
      others(team, 10)
      few = open_a_minute_ago(conn)
      small = size(sent_by(few, fn -> report(team, task, [step("planner", "started")]) end))

      others(team, 10)
      many = open_a_minute_ago(conn)
      large = size(sent_by(many, fn -> report(team, task, [step("planner", "finished")]) end))

      assert length(assigns(many).wall_tiles) == length(assigns(few).wall_tiles) + 10
      # Ten more tiles would more than double it.
      assert_in_delta large, small, small / 4
    end

    test "an event sends nothing until the page applies it",
         %{conn: conn, team: team, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      sent = sent_by(view, fn -> report(team, task, [step("planner", "started")]) end)

      assert [_the_update] = sent
      assert tiles_in(sent) == [task.id]
    end

    # Found by the exploratory session of D537: each of these read everything again and
    # sent every tile of the board shown.
    test "with a board chosen, what agents do on another board sends and reads nothing",
         %{conn: conn, team: team, task: task} do
      other = team(team.owner)
      held = claim(other, "Codex")
      token = session_token_fixture(other.owner, other.board)
      after_goal = after_goal(other, held)
      goal = waiting_goal(other)
      {:ok, view, _html} = live(conn, ~p"/agents?#{[board_id: team.board.id]}")

      changes = [
        fn -> claim(other, "Another") end,
        fn -> signal_session(token) end,
        fn -> Broadcaster.broadcast_agent_activity(after_goal) end,
        fn -> {:ok, _goal} = Tasks.report_after_goal(goal, attempt()) end,
        fn -> send(view.pid, {Kanban.Columns, :columns_changed, other.board.id}) end,
        fn -> send(view.pid, {Tasks, :tasks_bulk_archived, other.board.id}) end
      ]

      for change <- changes do
        assert sent_by(view, change) == []
        refute assigns(view).refresh_scheduled?
      end

      assert tile_ids(view) == ["wall-tile-#{task.id}"]
    end

    test "with a board chosen, each of those on that board reads the page again",
         %{conn: conn, team: team, task: task} do
      token = session_token_fixture(team.owner, team.board)
      after_goal = after_goal(team, task)
      goal = waiting_goal(team)

      for change <- [
            fn _view -> claim(team, "Another") end,
            fn _view -> signal_session(token) end,
            fn _view -> Broadcaster.broadcast_agent_activity(after_goal) end,
            fn _view -> {:ok, _goal} = Tasks.report_after_goal(goal, attempt()) end,
            &send(&1.pid, {Kanban.Columns, :columns_changed, team.board.id}),
            &send(&1.pid, {Tasks, :tasks_bulk_archived, team.board.id})
          ] do
        {:ok, view, _html} = live(conn, ~p"/agents?#{[board_id: team.board.id]}")
        change.(view)
        assert assigns(view).refresh_scheduled?
      end
    end

    # Edge case: the regular refresh passes a minute.
    test "tick: shown times still move on", %{conn: conn, team: team, task: task} do
      [other] = others(team, 1)
      report(team, task, [step("planner", "started")])
      {:ok, view, _html} = live(conn, ~p"/agents")

      times = for held <- [task, other], do: "#{tile(held)} [data-agent-step-time]"
      for time <- times, do: refute(has_element?(view, time, "1m"))

      pass_a_minute(view)
      sent = sent_by(view, fn -> send(view.pid, :tick) end)

      assert tiles_in(sent) == Enum.sort([task.id, other.id])
      for time <- times, do: assert(has_element?(view, time, "1m"))
    end
  end

  defp size(payloads), do: payloads |> Jason.encode!() |> byte_size()

  describe "live tiles" do
    test "an agent_activity broadcast updates one tile with no query",
         %{conn: conn, team: team, task: task} do
      codex = claim(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents")
      before = view |> element(tile(codex)) |> render()

      sources =
        queries_of(view, fn -> report(team, task, [step("implementation", "started")]) end)

      assert sources == []
      assert has_element?(view, "#{tile(task)} [data-agent-step-chip][data-step=implementation]")
      assert view |> element(tile(codex)) |> render() == before
    end

    test "moves a tile ahead when its hook fails", %{conn: conn, team: team, task: task} do
      codex = claim(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents")
      assert tile_ids(view) |> Enum.count() == 2

      failed = step("after_doing", "failed", %{"attempt" => 1, "failed_command" => "mix test"})
      assert queries_of(view, fn -> report(team, codex, [failed], "Codex") end) == []

      assert tile_ids(view) == ["wall-tile-#{codex.id}", "wall-tile-#{task.id}"]
      assert has_element?(view, "#{tile(codex)}[data-signal=failed]")
    end

    test "two broadcasts for the same task arriving together end in occurred_at order",
         %{conn: conn, team: team, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      for payload <- [
            stored(team, task, 2, "planner", "finished"),
            stored(team, task, 1, "planner", "started")
          ],
          do: Broadcaster.broadcast_agent_activity(payload)

      show_events(view)
      assert has_element?(view, ~s(#{tile(task)} li[data-step=plan][data-status=done]))
      refute has_element?(view, "#{tile(task)} [data-state-icon=running]")
    end

    test "a payload for another board changes nothing", %{conn: conn, team: team, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      payload = stored(team, task, 1, "planner", "started")
      before = render(view)

      send(view.pid, {:agent_activity, %{payload | board_id: -1}})

      assert show_events(view) == before
    end

    test "two tabs both follow one broadcast", %{conn: conn, team: team, task: task} do
      {:ok, first, _html} = live(conn, ~p"/agents")
      {:ok, second, _html} = live(conn, ~p"/agents")

      report(team, task, [step("planner", "started")])

      for view <- [first, second] do
        show_events(view)
        assert has_element?(view, "#{tile(task)} [data-agent-step-chip][data-step=planner]")
      end
    end

    test "the tick moves a tile's light from Active to Quiet and reads only the last signals",
         %{conn: conn, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      assert has_element?(view, "#{tile(task)}[data-signal=active]")

      pass(view, 2)
      assert queries_of(view, fn -> send(view.pid, :tick) end) == ["tasks"]

      assert has_element?(view, "#{tile(task)}[data-signal=quiet]")
    end

    test "the tick moves the last signal of a Doing tile with no running step",
         %{conn: conn, team: team, task: task} do
      codex = claim(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents")
      assert Enum.all?(assigns(view).wall_tiles, &(&1.step_started_at == nil))
      order = tile_ids(view)
      age = "#{tile(task)} [data-signal-light-age]"
      refute has_element?(view, age, "1m ago")

      pass_a_minute(view)
      assert queries_of(view, fn -> send(view.pid, :tick) end) == []

      assert has_element?(view, age, "1m ago")
      assert has_element?(view, "#{tile(codex)} [data-signal-light-age]", "1m ago")
      assert has_element?(view, "#{tile(task)}[data-signal=active]")
      assert tile_ids(view) == order
    end

    test "the tick moves the wait and the last signal of a Review tile",
         %{conn: conn, team: team, task: task} do
      send_to_review(team, task)
      {:ok, view, _html} = live(conn, ~p"/agents")
      time = "#{tile(task)}[data-column=review] [data-agent-step-time]"
      assert has_element?(view, time)
      refute has_element?(view, time, "1m")

      pass_a_minute(view)
      assert queries_of(view, fn -> send(view.pid, :tick) end) == []

      assert has_element?(view, time, "1m")
      assert has_element?(view, "#{tile(task)} [data-signal-light-age]", "1m ago")
    end

    test "the tick moves the times of the tiles that stay when another tile moves",
         %{conn: conn, team: team, task: task} do
      codex = claim(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents")

      # Codex's signal is long gone at the next tick, so its tile goes first.
      set(codex, last_signal_at: DateTime.add(DateTime.utc_now(), -41, :minute))
      pass_a_minute(view)

      :sys.replace_state(view.pid, fn state ->
        update_in(state.socket.assigns.task_sets, fn sets ->
          age = fn tasks ->
            Enum.map(tasks, &if(&1.id == codex.id, do: age_task(&1, 40), else: &1))
          end

          %{sets | tasks: age.(sets.tasks), roster_tasks: age.(sets.roster_tasks)}
        end)
      end)

      send(view.pid, :tick)

      assert has_element?(view, "#{tile(codex)}[data-signal=silent]")
      assert has_element?(view, "#{tile(task)} [data-signal-light-age]", "1m ago")
      assert tile_ids(view) == ["wall-tile-#{codex.id}", "wall-tile-#{task.id}"]
    end

    test "a tick and a broadcast in either order leave the broadcast's step and the clock's light",
         %{conn: conn, team: team, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      step_chip = "#{tile(task)} [data-agent-step-chip][data-step=implementation]"

      # The tick first: the light is Quiet until the broadcast, which is a signal.
      pass(view, 2)
      send(view.pid, :tick)
      assert has_element?(view, "#{tile(task)}[data-signal=quiet]")
      refute has_element?(view, step_chip)

      report(team, task, [step("implementation", "started")])
      show_events(view)
      assert has_element?(view, "#{tile(task)}[data-signal=active]")
      assert has_element?(view, step_chip)

      # The broadcast first: the next tick keeps both, as little time has passed.
      send(view.pid, :tick)
      assert has_element?(view, "#{tile(task)}[data-signal=active]")
      assert has_element?(view, step_chip)
    end

    test "a claim adds a tile and an unclaim removes it after the debounced reload",
         %{conn: conn, team: team} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      codex = claim(team, "Codex")
      refute has_element?(view, tile(codex))
      assert assigns(view).refresh_scheduled?

      send(view.pid, :refresh_agents_data)
      assert has_element?(view, tile(codex))

      codex |> fresh() |> Tasks.unclaim_task(team.owner)
      send(view.pid, :refresh_agents_data)
      refute has_element?(view, tile(codex))
    end
  end

  # Archived, deleted or moved from the board or the task page (D507).
  describe "a held task changed by hand" do
    # The page must have asked for the reload itself, which then runs now
    # instead of after the debounce.
    defp follow(view) do
      assert assigns(view).refresh_scheduled?
      send(view.pid, :refresh_agents_data)
      render(view)
    end

    defp counts_of_a_new_page(conn) do
      {:ok, wall, _html} = live(conn, ~p"/agents")
      counts(wall)
    end

    test "an open wall drops the tile and lowers Working when its held task is archived",
         %{conn: conn, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      assert has_element?(view, tile(task))
      assert counts(view)["working"] == 1

      {:ok, archived} = task |> fresh() |> Tasks.archive_task()
      follow(view)
      refute has_element?(view, tile(task))
      assert counts(view)["working"] == 0
      assert counts(view) == counts_of_a_new_page(conn)

      {:ok, _} = Tasks.unarchive_task(archived)
      follow(view)
      assert has_element?(view, tile(task))
      assert counts(view) == counts_of_a_new_page(conn)
    end

    test "the wall follows an archive made on the open board page, with its own timer",
         %{conn: conn, team: team, task: task} do
      {:ok, wall, _html} = live(conn, ~p"/agents")
      {:ok, board, _html} = live(conn, ~p"/boards/#{team.board}")
      :erlang.trace(wall.pid, true, [:receive])

      render_hook(board, "archive_task", %{"id" => to_string(task.id)})

      pid = wall.pid
      assert_receive {:trace, ^pid, :receive, :refresh_agents_data}, 1_000
      refute has_element?(wall, tile(task))
      assert counts(wall)["working"] == 0
    end

    test "an open wall shows the counts of a page opened later",
         %{conn: conn, team: team} do
      changes = [
        &Tasks.delete_task(&1, team.owner),
        &Tasks.move_task(&1, team.cols["Done"], 0),
        &Tasks.move_task(&1, team.cols["Ready"], 0)
      ]

      for change <- changes do
        held = claim(team, "Codex")
        {:ok, wall, _html} = live(conn, ~p"/agents")
        assert has_element?(wall, tile(held))
        assert counts(wall)["working"] == 2

        {:ok, _} = held |> fresh() |> change.()
        follow(wall)

        refute has_element?(wall, tile(held))
        assert counts(wall)["working"] == 1
        assert counts(wall) == counts_of_a_new_page(conn)
      end
    end

    test "many claimed tasks changed together cause one debounced reload",
         %{conn: conn, team: team, task: task} do
      others = for n <- 1..4, do: claim(team, "Agent #{n}")
      {:ok, view, _html} = live(conn, ~p"/agents")

      :erlang.trace(view.pid, true, [:receive])
      for held <- [task | others], do: {:ok, _} = held |> fresh() |> Tasks.archive_task()

      pid = view.pid
      assert_receive {:trace, ^pid, :receive, :refresh_agents_data}, 2_000
      refute_receive {:trace, ^pid, :receive, :refresh_agents_data}, 600
      assert tile_ids(view) == []
    end

    test "a viewer who can see another board but not this one hears nothing",
         %{conn: conn} do
      stranger = team(user_fixture())
      hidden = claim(stranger, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents")

      {:ok, _} = hidden |> fresh() |> Tasks.archive_task()
      refute assigns(view).refresh_scheduled?
    end
  end

  describe "sessions between tasks" do
    @cards "#wall-grid [data-wall-session]"

    setup %{team: team} do
      token = session_token_fixture(team.owner, team.board)
      %{token: token, session: signal_session(token)}
    end

    defp signal_session(token, agent \\ "Codex"),
      do: live_session_fixture(token, %{agent_name: agent, activity: "after_goal"})

    defp card(agent, owner, position \\ 0),
      do: "wall-session-#{AgentKey.encode({agent, to_string(owner.id)})}-#{position}"

    test "a session between tasks shows a card on the wall",
         %{conn: conn, team: team, task: task, session: session} do
      User |> where([u], u.id == ^team.owner.id) |> Repo.update_all(set: [name: "Dana"])
      waiting = claim(team, "Reviewer")
      send_to_review(team, waiting)
      # The agent that holds the task has another session between tasks too, on
      # another board: on the task's board its signal is ignored.
      other = ai_optimized_board_fixture(team.owner)
      team.owner |> session_token_fixture(other) |> signal_session(@agent)

      {:ok, view, html} = live(conn, ~p"/agents")

      assert [first, second | cards] = tile_ids(view)
      assert first == "wall-tile-#{waiting.id}"
      assert second == "wall-tile-#{task.id}"

      assert Enum.sort(cards) ==
               Enum.sort([card("Codex", team.owner), card(@agent, team.owner)])

      card = "##{card("Codex", team.owner)}[data-wall-session]"
      assert has_element?(view, "#{card} [data-wall-tile-name]", "Codex")
      assert has_element?(view, "#{card} [data-agent-owner]", "Dana")
      assert has_element?(view, "#{card} [data-wall-session-label]", "Between tasks")
      assert has_element?(view, "#{card} [data-wall-session-activity]", "After goal")
      assert has_element?(view, "#{card} [data-wall-session-signal]", "last signal")

      refute html =~ session.session_key

      # Without room beside the tiles, it opens the agent's live page in the same tab.
      key = AgentKey.encode({"Codex", to_string(team.owner.id)})
      view |> element("#{card} > [data-wall-open-page]") |> render_click()
      assert_redirect(view, "/agents/live/#{key}")
    end

    test "the between_tasks status shows only the session cards",
         %{conn: conn, team: team, task: task} do
      claim(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents")
      assert length(tile_ids(view)) == 3

      press(view, "between_tasks")
      assert tile_ids(view) == [card("Codex", team.owner)]
      cards = all(view, @cards)
      assert Enum.count(cards) == assigns(view).between_tasks_count

      press(view, "active")
      assert length(tile_ids(view)) == 3

      press(view, "waiting")
      assert tile_ids(view) == []
      refute has_element?(view, tile(task))
    end

    test "a session that claims a task becomes a tile after the reload",
         %{conn: conn, team: team, token: token} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      assert card("Codex", team.owner) in tile_ids(view)

      codex = claim(team, "Codex")
      {:ok, 1} = Sessions.end_for_token(token)
      assert assigns(view).refresh_scheduled?
      send(view.pid, :refresh_agents_data)

      refute card("Codex", team.owner) in tile_ids(view)
      assert "wall-tile-#{codex.id}" in tile_ids(view)
    end

    test "a session that ends leaves the wall after the reload",
         %{conn: conn, task: task, token: token} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      assert has_element?(view, @cards)

      {:ok, 1} = Sessions.end_for_token(token)
      send(view.pid, :refresh_agents_data)
      assert tile_ids(view) == ["wall-tile-#{task.id}"]
    end

    test "the tick removes a session past the Silent threshold and reads only the sessions",
         %{conn: conn, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      # The sessions are 31 minutes older, on the page and in the database.
      from(s in AgentSession)
      |> update([s], set: [last_signal_at: datetime_add(s.last_signal_at, -31, "minute")])
      |> Repo.update_all([])

      :sys.replace_state(view.pid, fn state ->
        update_in(state.socket.assigns.task_sets.sessions, fn sessions ->
          Enum.map(sessions, &age_task(&1, 31))
        end)
      end)

      assert has_element?(view, @cards)
      assert queries_of(view, fn -> send(view.pid, :tick) end) == ["agent_sessions"]

      assert tile_ids(view) == ["wall-tile-#{task.id}"]
      assert has_element?(view, "[data-wall-stats]")
      assert assigns(view).between_tasks_count == 0
    end

    test "the tick moves a card's last signal with no query", %{conn: conn, team: team} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      :sys.replace_state(view.pid, fn state ->
        update_in(state.socket.assigns.task_sets.sessions, fn sessions ->
          Enum.map(sessions, &age_task(&1, 4))
        end)
      end)

      assert queries_of(view, fn -> send(view.pid, :tick) end) == []

      assert has_element?(
               view,
               "##{card("Codex", team.owner)} [data-wall-session-signal]",
               "last signal 4m ago"
             )
    end

    test "a session signal and a claim arriving together leave one card for the agent",
         %{conn: conn, team: team, token: token} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      # The claim ends the session, and a signal that was on its way is ignored.
      codex = claim(team, "Codex")
      {:ok, 1} = Sessions.end_for_token(token)
      late = %{session_key: session_key(), agent_name: "Codex", activity: "after_goal"}
      assert {:ok, :ignored, nil} = Sessions.record_signal(token, late)

      send(view.pid, :refresh_agents_data)

      assert Enum.filter(assigns(view).wall_tiles, &(&1.name == "Codex")) |> length() == 1
      assert "wall-tile-#{codex.id}" in tile_ids(view)
      refute has_element?(view, @cards)
    end

    test "an open Agents wall shows one tile, and no Between tasks card, after the claim and the late signal",
         %{conn: conn, team: team, token: token} do
      name = "Claude Opus 5.6"
      # The first signal comes before the claim is made under the runner's name.
      session = signal_session(token, name)
      claimed = claim(team, name <> " (stride:task-runner)")
      {:ok, view, _html} = live(conn, ~p"/agents")
      assert card(name, team.owner) in tile_ids(view)

      late = %{session_key: session.session_key, agent_name: name}
      assert {:ok, :ignored, nil} = Sessions.record_signal(token, late)
      assert assigns(view).refresh_scheduled?
      send(view.pid, :refresh_agents_data)

      refute card(name, team.owner) in tile_ids(view)
      assert "wall-tile-#{claimed.id}" in tile_ids(view)
      assert [_one] = Enum.filter(assigns(view).wall_tiles, &(&1.name == name))
    end

    test "a card adds no query to a reload of the wall", %{conn: conn, token: token} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      reload = fn -> send(view.pid, :refresh_agents_data) end
      with_card = queries_of(view, reload)
      assert has_element?(view, @cards)

      {:ok, 1} = Sessions.end_for_token(token)
      without = queries_of(view, reload)
      refute has_element?(view, @cards)

      # The owners of the sessions are read with them, in the one query.
      assert Enum.sort(with_card) == Enum.sort(without)
    end

    test "a viewer sees no session of a board that is not theirs", %{conn: conn, team: team} do
      stranger = team(user_fixture())
      stranger.owner |> session_token_fixture(stranger.board) |> signal_session("Stranger")

      {:ok, view, _html} = live(conn, ~p"/agents?status=between_tasks")
      assert tile_ids(view) == [card("Codex", team.owner)]
    end
  end

  describe "the idle strip" do
    @strip "[data-wall-idle]"

    # `agent` finished its task `seconds` ago and holds none.
    defp finish(team, agent, seconds \\ 0), do: team |> claim(agent) |> complete(team, seconds)

    defp complete(task, team, seconds \\ 0) do
      at = :second |> DateTime.utc_now() |> DateTime.add(-seconds)

      set(task,
        column_id: team.cols["Done"].id,
        status: :completed,
        claimed_at: at,
        last_signal_at: at,
        completed_at: at,
        completed_by_agent: task.claimed_by_agent,
        completed_by_id: team.owner.id,
        # Unique in its column.
        position: task.id
      )

      task
    end

    defp idle_names(view) do
      for name <- all(view, "#{@strip} [data-wall-idle-name]"),
          do: name |> LazyHTML.text() |> String.trim()
    end

    defp reload(view), do: send(view.pid, :refresh_agents_data)

    test "the wall lists idle agents below the cards",
         %{conn: conn, team: team, task: task, user: user} do
      finish(team, "Cursor", 7200)
      finish(team, "Codex", 60)
      {:ok, view, _html} = live(conn, ~p"/agents")

      assert has_element?(view, "[data-wall-cards] > #wall-grid + div > #{@strip}")
      assert idle_names(view) == ["Codex", "Cursor"]
      assert has_element?(view, "#{@strip} h2", "Idle · 2")
      assert has_element?(view, "#{@strip} [data-agent-owner]", user.name || user.email)
      assert counts(view)["idle"] == 2
      assert tile_ids(view) == ["wall-tile-#{task.id}"]
    end

    # `seconds` pass on the page since anything its agents did.
    defp age_all(view, seconds) do
      age = fn tasks ->
        for task <- tasks,
            do: Enum.reduce(@clocks ++ [:completed_at], task, &earlier(&2, &1, seconds))
      end

      :sys.replace_state(view.pid, fn state ->
        update_in(state.socket.assigns.task_sets, fn sets ->
          %{sets | tasks: age.(sets.tasks), roster_tasks: age.(sets.roster_tasks)}
        end)
      end)
    end

    defp earlier(task, key, seconds) do
      case task do
        %{^key => %DateTime{} = at} -> Map.put(task, key, DateTime.add(at, -seconds))
        _no_time -> task
      end
    end

    @folded "#wall-idle-older-toggle"

    test "An agent that passes the limit folds on the tick and returns when it reports again",
         %{conn: conn, team: team} do
      finish(team, "Codex", 86_000)
      {:ok, view, _html} = live(conn, ~p"/agents")
      assert idle_names(view) == ["Codex"]
      refute has_element?(view, @folded)

      # The one read is the last signal of the agent at work, which looks Quiet.
      age_all(view, 1000)
      assert queries_of(view, fn -> send(view.pid, :tick) end) == ["tasks"]
      assert idle_names(view) == []
      assert counts(view)["idle"] == 0
      assert has_element?(view, @folded, "Show 1 not seen in 24 hours")

      # Its claim brings it back to the tiles, and its completion to the strip.
      codex = claim(team, "Codex")
      reload(view)
      assert "wall-tile-#{codex.id}" in tile_ids(view)
      refute has_element?(view, @folded)

      complete(codex, team)
      reload(view)
      assert idle_names(view) == ["Codex"]
      assert counts(view)["idle"] == 1
      refute has_element?(view, @folded)
    end

    test "The folded line opens and closes the list of older agents",
         %{conn: conn, team: team, task: task, user: user} do
      finish(team, "Codex")
      finish(team, "Cursor", 3 * 86_400)
      {:ok, view, _html} = live(conn, ~p"/agents")
      assert idle_names(view) == ["Codex"]

      view |> element(@folded) |> render_click()
      list = "#wall-idle-older-list"
      assert has_element?(view, "#{@folded}[aria-expanded=true]")
      assert has_element?(view, "#{list} [data-wall-idle-name]", "Cursor")
      assert has_element?(view, "#{list} [data-agent-owner]", user.name || user.email)
      assert has_element?(view, "#{list} time")
      assert counts(view)["idle"] == 1

      # It stays open through a tick, a broadcast, a reload and a status.
      send(view.pid, :tick)
      report(team, task, [step("implementation", "started")])
      reload(view)
      press(view, :idle)
      assert has_element?(view, "#{list} [data-wall-idle-name]", "Cursor")

      view |> element(@folded) |> render_click()
      assert has_element?(view, "#{@folded}[aria-expanded=false]")
      refute has_element?(view, list)
    end

    test "a folded agent's entry opens its own page, which still shows it",
         %{conn: conn, team: team} do
      finish(team, "Cursor", 3 * 86_400)
      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(@folded) |> render_click()

      view |> element("#wall-idle-older-list a") |> render_click()
      path = ~p"/agents/live/#{AgentKey.encode({"Cursor", to_string(team.owner.id)})}"
      assert_redirect(view, path)

      {:ok, page, _html} = live(conn, path)
      assert has_element?(page, "[data-live-agent-panel]", "Cursor")
    end

    test "an idle agent's link opens its own page in the same tab",
         %{conn: conn, team: team} do
      finish(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents")

      view |> element("#{@strip} a") |> render_click()
      key = AgentKey.encode({"Codex", to_string(team.owner.id)})
      assert_redirect(view, ~p"/agents/live/#{key}")
    end

    test "a dormant agent is not in the strip", %{conn: conn, team: team} do
      finish(team, "Codex")
      finish(team, "Dormant", 20 * 86_400)
      {:ok, view, _html} = live(conn, ~p"/agents")

      assert idle_names(view) == ["Codex"]
    end

    test "the idle status shows the strip and no empty message", %{conn: conn, team: team} do
      codex = finish(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents?status=idle")

      assert idle_names(view) == ["Codex"]
      assert tile_ids(view) == []
      refute has_element?(view, "#wall-empty")

      # With no idle agent the message is back and the strip is gone.
      codex |> fresh() |> Repo.delete!()
      reload(view)
      assert has_element?(view, "#wall-empty", "No agent matches the status “Idle”.")
      refute has_element?(view, @strip)
    end

    test "every pill but All and Idle hides the strip", %{conn: conn, team: team} do
      finish(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents")

      for status <- [:all | KanbanWeb.AgentsLive.Filters.statuses()] do
        press(view, status)
        assert {status, has_element?(view, @strip)} == {status, status in [:all, :idle]}
      end
    end

    test "an agent that claims a task leaves the strip after the reload",
         %{conn: conn, team: team} do
      finish(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents")
      assert idle_names(view) == ["Codex"]

      codex = claim(team, "Codex")
      reload(view)
      assert idle_names(view) == []
      assert "wall-tile-#{codex.id}" in tile_ids(view)

      # And is back in it when the task is done.
      complete(codex, team)
      reload(view)
      assert idle_names(view) == ["Codex"]
      refute "wall-tile-#{codex.id}" in tile_ids(view)
    end

    test "a claim and an unclaim close together leave the agent in one place",
         %{conn: conn, team: team} do
      finish(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents")

      # Both wait in the page's mailbox before it handles the first.
      :sys.suspend(view.pid)
      codex = claim(team, "Codex")
      {:ok, _task} = codex |> fresh() |> Tasks.unclaim_task(team.owner)
      reload(view)
      :sys.resume(view.pid)

      assert idle_names(view) == ["Codex"]
      refute "wall-tile-#{codex.id}" in tile_ids(view)
    end

    test "an agent of a board the viewer cannot see is not in the strip",
         %{conn: conn, team: team} do
      finish(team, "Codex")
      finish(team(user_fixture()), "Stranger")
      {:ok, view, _html} = live(conn, ~p"/agents")

      assert idle_names(view) == ["Codex"]
    end

    test "the board filter narrows the strip", %{conn: conn, team: team, user: user} do
      other = team(user)
      finish(team, "Codex")
      finish(other, "Cursor")
      {:ok, view, _html} = live(conn, ~p"/agents?board_id=#{other.board.id}")

      assert idle_names(view) == ["Cursor"]
      assert counts(view)["idle"] == 1
    end
  end

  describe "the stat cards" do
    # An agent of every kind the fleet card counts, over two boards.
    defp seed_every_count(team, user) do
      other = team(user)

      # Idle: it finished and has nothing now. Its task was approved today.
      done = claim(other, "Finisher")
      now = DateTime.utc_now(:second)

      set(done,
        column_id: other.cols["Done"].id,
        status: :completed,
        completed_at: now,
        completed_by_agent: "Finisher",
        review_status: :approved,
        reviewed_at: now
      )

      send_to_review(other, claim(other, "Reviewer"))
      set(claim(team, "Sleeper"), last_signal_at: DateTime.add(now, -40, :minute))
      set(claim(other, "Legacy"), last_signal_at: nil)
      fail_hook(team, claim(team, "Breaker"), "Breaker")
      user |> session_token_fixture(team.board) |> live_session_fixture(%{agent_name: "Between"})
      set(claim(team, "Fresh"), claimed_at: now)

      other
    end

    test "the counts are of the chosen board, or of all of them",
         %{conn: conn, team: team, user: user} do
      other = seed_every_count(team, user)

      [all, one, two] =
        for query <- [[], [board_id: team.board.id], [board_id: other.board.id]] do
          {:ok, wall, _html} = live(conn, ~p"/agents?#{query}")
          wall |> counts() |> Map.put("between_tasks", assigns(wall).between_tasks_count)
        end

      # Four hold a task, and the one between tasks works too.
      assert %{"working" => 5, "silent" => 1, "failed_hook" => 1, "waiting" => 0} = one
      assert %{"idle" => 0, "needs_you" => 2, "between_tasks" => 1, "created_today" => 4} = one
      assert %{"working" => 1, "silent" => 0, "failed_hook" => 0, "waiting" => 1} = two
      # Legacy reports nothing and is stuck, so it needs someone, as the review does.
      assert %{"idle" => 1, "needs_you" => 2, "between_tasks" => 0, "stuck" => 1} = two
      assert %{"completed_today" => 1, "approved_today" => 1} = two

      # No agent is on both boards here, so together they are the page's own counts.
      assert all == Map.merge(one, two, fn _stat, a, b -> a + b end)

      # Every count is above 0 on all boards, so none agrees by being empty.
      assert map_size(all) == 12
      assert Enum.all?(all, fn {_marker, number} -> number > 0 end)
    end

    test "sit between the title row and the status pills", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      assert has_element?(
               view,
               "[data-agents-wall-toolbar] + div > [data-wall-stats] + div > #agents-status-pills"
             )
    end

    test "a failed hook broadcast raises Failed hook with no query",
         %{conn: conn, team: team, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      before = counts(view)
      assert before["failed_hook"] == 0

      assert queries_of(view, fn -> fail_hook(team, task, @agent) end) == []

      assert counts(view) == %{before | "failed_hook" => 1, "needs_you" => 1}
    end

    test "the tick raises Silent and reads only the last signals", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      before = counts(view)

      pass(view, 31)
      assert counts(view) == before
      assert before["silent"] == 0

      assert queries_of(view, fn -> send(view.pid, :tick) end) == ["tasks"]

      assert counts(view) == %{before | "silent" => 1, "needs_you" => 1}
    end

    test "two broadcasts together count each failed agent once",
         %{conn: conn, team: team, task: task} do
      codex = claim(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents")

      payloads = [
        stored(team, task, 1, "after_doing", "failed"),
        stored(team, codex, 1, "after_doing", "failed"),
        stored(team, task, 2, "before_review", "failed")
      ]

      # All three wait in the page's mailbox before it handles the first.
      :sys.suspend(view.pid)
      Enum.each(payloads, &Broadcaster.broadcast_agent_activity/1)
      :sys.resume(view.pid)

      assert %{"failed_hook" => 2, "working" => 2} = counts(view)
    end

    test "a failed reload keeps the last counts", %{conn: conn, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      before = counts(view)
      assert %{"working" => 1, "silent" => 0, "created_today" => 1} = before

      # What a reload that worked would show: see the end.
      set(task, last_signal_at: DateTime.add(DateTime.utc_now(), -40, :minute))

      # A temporary table shadows the real one, so the load's fetch fails, as in
      # agents_live_test's "keeps the last good data when the load raises".
      Repo.query!("CREATE TEMPORARY TABLE tasks (shadow integer)")

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          send(view.pid, :refresh_agents_data)
          render(view)
        end)

      assert log =~ "load failed, keeping last-good data"
      assert render(view) =~ "Agent data could not be refreshed just now."
      assert counts(view) == before

      Repo.query!("DROP TABLE pg_temp.tasks")
      send(view.pid, :refresh_agents_data)
      assert counts(view) == %{before | "silent" => 1, "needs_you" => 1}
    end

    # The agent of the setup is someone else's, on a board this viewer cannot see.
    test "a viewer with no agents sees zeros" do
      conn = log_in_user(build_conn(), user_fixture())
      {:ok, view, _html} = live(conn, ~p"/agents")

      markers =
        ~w(needs_you working waiting idle silent failed_hook) ++
          ~w(created_today claimed_today completed_today approved_today)

      assert counts(view) == Map.new(markers, &{&1, 0})
      refute has_element?(view, "[data-wall-stat=working] [data-wall-stat-caption]")
    end

    test "choosing a status leaves the counts as they were, and the board filter changes them",
         %{conn: conn, team: team, user: user} do
      seed_every_count(team, user)
      {:ok, view, _html} = live(conn, ~p"/agents")
      before = counts(view)

      tiles =
        for status <- [:all | KanbanWeb.AgentsLive.Filters.statuses()] do
          press(view, status)
          assert {status, counts(view)} == {status, before}

          # Nor when the page works them out again with the status chosen.
          for message <- [:tick, :refresh_agents_data] do
            send(view.pid, message)
            assert {status, message, counts(view)} == {status, message, before}
          end

          tile_ids(view)
        end

      # The pills did narrow the tiles.
      assert tiles |> Enum.uniq() |> length() > 3

      view |> element("#agents-filter-form") |> render_change(%{"board_id" => team.board.id})
      assert counts(view)["working"] < before["working"]
      assert counts(view)["created_today"] < before["created_today"]
    end
  end

  describe "the Latest activity panel" do
    @panel "[data-wall-latest-activity]"

    # What each entry says, newest first.
    defp activity(view) do
      for entry <- all(view, "#{@panel} [data-entry-text]"),
          do: entry |> LazyHTML.text() |> String.trim()
    end

    test "the wall shows the latest activity of the viewer's agents newest first",
         %{conn: conn, team: team, task: task} do
      codex = claim(team, "Codex")
      stored(team, task, -60, "explorer", "finished")
      stored(team, codex, -30, "planner", "started")

      stranger = team(user_fixture())
      stored(stranger, claim(stranger, "Stranger"), -10, "planner", "started")

      {:ok, view, _html} = live(conn, ~p"/agents")

      assert ["Plan started on " <> first, "Explore finished on " <> second | claims] =
               activity(view)

      assert {first, second} == {codex.identifier, task.identifier}
      assert Enum.sort(claims) == Enum.sort(for t <- [task, codex], do: "Claimed #{t.identifier}")

      agents = view |> all("#{@panel} [data-entry-agent]") |> Enum.map(&LazyHTML.text/1)
      assert agents |> Enum.map(&String.trim/1) |> Enum.take(2) == ["Codex", @agent]
      assert view |> all("#{@panel} [data-entry-time] time") |> Enum.count() == 4
    end

    test "sits after the cards, in a row that wraps when there is no room for both",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      assert has_element?(view, "[data-wall-main] > [data-wall-cards] + div > #{@panel}")
      assert has_element?(view, "[data-wall-cards] > #wall-grid")
      assert has_element?(view, ~s([data-wall-main][style*="flex-wrap: wrap"]))

      # Both may be narrower than their share, so a phone does not scroll sideways.
      assert has_element?(view, ~s([data-wall-main] > [data-wall-cards][style*="min-width: 0"]))
      assert has_element?(view, "[data-wall-main] > #wall-side.min-w-0")
    end

    test "a step broadcast adds an entry at the top with no query",
         %{conn: conn, team: team, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      before = activity(view)

      assert queries_of(view, fn -> report(team, task, [step("planner", "started")]) end) == []
      assert activity(view) == ["Plan started on #{task.identifier}" | before]

      failed = step("after_doing", "failed", %{"attempt" => 1, "failed_command" => "mix credo"})
      assert queries_of(view, fn -> report(team, task, [failed]) end) == []
      assert hd(activity(view)) == "after_doing #1 failed on #{task.identifier}"
      assert has_element?(view, "#{@panel} li:first-child code", "mix credo")
    end

    test "two broadcasts arriving out of order end in occurred_at order",
         %{conn: conn, team: team, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      for payload <- [
            stored(team, task, 2, "planner", "finished"),
            stored(team, task, 1, "planner", "started")
          ],
          do: Broadcaster.broadcast_agent_activity(payload)

      assert ["Plan finished on " <> _, "Plan started on " <> _, "Claimed " <> _] = activity(view)
    end

    test "a broadcast for a board outside the filter adds no entry",
         %{conn: conn, team: team, task: task, user: user} do
      other = team(user)
      theirs = claim(other, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents?board_id=#{team.board.id}")
      before = activity(view)
      assert before == ["Claimed #{task.identifier}"]

      # A step of its own, as the first task of each board has the same identifier.
      report(other, theirs, [step("reviewer", "started")], "Codex")
      assert activity(view) == before

      report(team, task, [step("planner", "started")])
      assert activity(view) == ["Plan started on #{task.identifier}" | before]

      # The other board's step was there to be shown.
      view |> element("#agents-filter-form") |> render_change(%{"board_id" => ""})
      assert "Review started on #{theirs.identifier}" in activity(view)
    end

    test "an eleventh entry drops the oldest", %{conn: conn, team: team, task: task} do
      stored(team, task, -500, "explorer", "started")
      for n <- 1..9, do: stored(team, task, -n, "planner", "started")
      {:ok, view, _html} = live(conn, ~p"/agents")

      assert length(activity(view)) == 10
      assert view |> activity() |> List.last() == "Explore started on #{task.identifier}"

      report(team, task, [step("reviewer", "started")])

      assert length(activity(view)) == 10
      assert hd(activity(view)) == "Review started on #{task.identifier}"
      refute "Explore started on #{task.identifier}" in activity(view)
    end

    test "a claim, a move to Review and a completion appear after the debounced reload",
         %{conn: conn, team: team, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      codex = claim(team, "Codex")
      refute "Claimed #{codex.identifier}" in activity(view)
      assert assigns(view).refresh_scheduled?

      send(view.pid, :refresh_agents_data)
      assert "Claimed #{codex.identifier}" in activity(view)

      set(task, needs_review: true)
      send_to_review(team, task)
      send(view.pid, :refresh_agents_data)
      assert hd(activity(view)) == "Moved #{task.identifier} to Review"

      set(codex,
        column_id: team.cols["Done"].id,
        status: :completed,
        completed_at: :second |> DateTime.utc_now() |> DateTime.add(5),
        completed_by_agent: "Codex"
      )

      send(view.pid, :refresh_agents_data)
      assert hd(activity(view)) == "Completed #{codex.identifier}"
    end

    # Completes `task` as the API does: the completion, then its payload's outcome.
    # The claim is put at the task's own time: an outcome of an earlier claim is
    # not stored.
    defp complete_by_api(team, task) do
      claimed_at = DateTime.add(task.claimed_at, 0, :microsecond)

      TaskClaim
      |> where([c], c.task_id == ^task.id)
      |> Repo.update_all(set: [claimed_at: claimed_at])

      params = %{
        "completion_summary" => "Done",
        "actual_complexity" => "small",
        "actual_files_changed" => "a.ex",
        "time_spent_minutes" => 5
      }

      {:ok, completed, _hooks} =
        task |> fresh() |> Tasks.complete_task(team.owner, params, @agent)

      AgentActivity.record_result_outcome(completed, "after_doing", %{"exit_code" => 0})
    end

    test "the wall lists a completion above the after_doing payload outcome that ran before it",
         %{conn: conn, team: team, task: task} do
      set(task, needs_review: false)
      assert {:ok, :recorded} = complete_by_api(team, task)

      {:ok, view, _html} = live(conn, ~p"/agents")

      assert activity(view) == [
               "Completed #{task.identifier}",
               "after_doing passed on #{task.identifier}",
               "Claimed #{task.identifier}"
             ]
    end

    test "a live after_doing outcome and the completion keep that order after the debounced reload",
         %{conn: conn, team: team, task: task} do
      set(task, needs_review: false)
      {:ok, view, _html} = live(conn, ~p"/agents")

      report(team, task, [step("after_doing", "finished", %{"attempt" => 1})])
      passed = "after_doing #1 passed on #{task.identifier}"
      assert activity(view) == [passed, "Claimed #{task.identifier}"]

      # The live outcome is kept, so the payload's is not stored beside it.
      assert {:ok, :skipped} = complete_by_api(team, task)

      # In the second of the outcome, whichever second the completion fell in.
      [%{at: at} | _] = assigns(view).latest_activity
      set(task, completed_at: DateTime.truncate(at, :second))
      send(view.pid, :refresh_agents_data)

      expected = ["Completed #{task.identifier}", passed, "Claimed #{task.identifier}"]
      assert activity(view) == expected

      # A page opened later reads the same order.
      {:ok, later, _html} = live(conn, ~p"/agents")
      assert activity(later) == expected
    end

    test "a failed reload keeps the last entries", %{conn: conn, team: team, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      report(team, task, [step("planner", "started")])
      before = activity(view)
      assert ["Plan started on " <> _, "Claimed " <> _] = before

      # What a reload that worked would show: see the end.
      stored(team, task, 1, "planner", "finished")

      # Shadows the events alone, so the fetch of the tasks works and the panel's
      # own read is the one that fails.
      Repo.query!("CREATE TEMPORARY TABLE agent_activity_events (shadow integer)")

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          send(view.pid, :refresh_agents_data)
          render(view)
        end)

      assert log =~ "load failed, keeping last-good data"
      assert activity(view) == before

      Repo.query!("DROP TABLE pg_temp.agent_activity_events")
      send(view.pid, :refresh_agents_data)
      assert activity(view) == ["Plan finished on #{task.identifier}" | before]
    end

    test "choosing a status leaves the panel as it was", %{conn: conn, team: team, task: task} do
      stored(team, task, -60, "explorer", "finished")
      {:ok, view, _html} = live(conn, ~p"/agents")
      before = activity(view)
      assert length(before) == 2

      for status <- [:silent, :idle, :all] do
        press(view, status)
        assert {status, activity(view)} == {status, before}

        send(view.pid, :refresh_agents_data)
        assert {status, activity(view)} == {status, before}
      end

      # Nor does the chosen status keep a new entry out.
      press(view, :silent)
      assert tile_ids(view) == []
      report(team, task, [step("planner", "started")])
      assert activity(view) == ["Plan started on #{task.identifier}" | before]
    end

    test "says so when there is nothing to show" do
      conn = log_in_user(build_conn(), user_fixture())
      {:ok, view, _html} = live(conn, ~p"/agents")

      assert has_element?(view, "#{@panel} [data-latest-activity-empty]", "No activity yet.")
      assert activity(view) == []
    end
  end

  describe "the goal and target of a tile" do
    # Puts `task` under a new goal of `team`, with a target of the team's owner.
    defp under_goal(team, task, target_name) do
      goal = task_fixture(team.cols["Backlog"], %{type: :goal})
      target = delivery_target_fixture(team.owner, %{name: target_name})
      {:ok, _} = team.owner |> Scope.for_user() |> Targets.assign_goal(goal, target)
      Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: [parent_id: goal.id])
      goal
    end

    defp context(task), do: tile(task) <> " [data-wall-tile-context]"

    test "a broadcast keeps the tile's goal and target with no query",
         %{conn: conn, team: team, task: task} do
      goal = under_goal(team, task, "Q4 Launch")
      {:ok, view, _html} = live(conn, ~p"/agents")

      for part <- ["Goal #{goal.identifier}", "Target Q4 Launch"],
          do: assert(has_element?(view, context(task), part))

      report = fn -> report(team, task, [step("implementation", "started")]) end

      assert queries_of(view, report) == []
      assert has_element?(view, "#{tile(task)} [data-agent-step-chip][data-step=implementation]")

      for part <- ["Goal #{goal.identifier}", "Target Q4 Launch"],
          do: assert(has_element?(view, context(task), part))

      assert queries_of(view, fn -> send(view.pid, :tick) end) == []
      assert has_element?(view, context(task), "Target Q4 Launch")
    end

    test "a target on a board the viewer cannot see is not named", %{conn: conn, task: task} do
      other = team(user_fixture())
      hidden = under_goal(other, claim(other, "Codex"), "Hidden Launch")
      # No page of the app makes this link: a goal's tasks are on its own board.
      Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: [parent_id: hidden.id])

      {:ok, view, html} = live(conn, ~p"/agents")

      assert has_element?(view, tile(task))
      refute has_element?(view, "[data-wall-tile-context]")
      refute html =~ "Hidden Launch"

      # Its own board's member does see it.
      own = log_in_user(build_conn(), other.owner)
      {:ok, view, _html} = live(own, ~p"/agents")
      assert has_element?(view, "[data-wall-tile-target]", "Hidden Launch")
    end
  end

  describe "what the wall loads" do
    # No task here has a goal, so the wall names no target either.
    test "derives the counts, the agents and the latest activity",
         %{conn: conn, team: team} do
      claim(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents")

      assigns = assigns(view)
      assert assigns.goal_targets == %{}
      assert assigns.fleet_health.working == 2
      assert assigns.between_tasks_count == 0
      assert assigns.stats.created_today == 2
      assert length(assigns.wall_tiles) == 2
      assert length(assigns.agents) == 2
      assert Enum.map(assigns.latest_activity, & &1.kind) == [:claim, :claim]
    end

    test "reads the shared fetch, the latest activity, the failed goals and Up next once each",
         %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      scope = Scope.for_user(user)

      sources = queries_of(view, fn -> send(view.pid, :refresh_agents_data) end)

      # The fetch of the page and of the apps' API, run here, the panel's query, the
      # one of the goals whose after-goal step failed (W3369) and Up next's two (W3372).
      fetch = queries_here(fn -> LiveRoster.fetch(scope) end)
      assert length(sources) == length(fetch) + 4
    end

    defp queries_here(fun) do
      ref = make_ref()
      test = self()

      count = fn _event, _measurements, metadata, _config ->
        send(test, {ref, metadata.source})
      end

      :telemetry.attach("wall-fetch", [:kanban, :repo, :query], count, nil)
      fun.()
      :telemetry.detach("wall-fetch")
      drain(ref, [])
    end
  end
end
