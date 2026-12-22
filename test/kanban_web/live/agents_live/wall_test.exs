defmodule KanbanWeb.AgentsLive.WallTest do
  @moduledoc """
  The wall at `/agents?view=wall` (W3301): a tile per claimed task in the wall's
  order, the Roster | Wall toggle, and live tiles that follow a broadcast, the
  tick and a claim with no more queries than the roster needs.
  """
  # Not async: the query counter is a global telemetry handler.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.AgentActivityFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.Task
  alias KanbanWeb.AgentsLive.Components.ViewToggle
  alias KanbanWeb.AgentsLive.Components.Wall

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

  defp tile_ids(view) do
    view
    |> render()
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

  # `minutes` pass on the page with no message to it.
  defp pass(view, minutes) do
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

  @clocks [:last_signal_at, :claimed_at, :review_requested_at, :waiting_since, :step_started_at]

  # A minute passes on the page, with the tiles it shows no different from the
  # ones it works out next: only what a tile renders from the clock is behind.
  # `pass/2` ages the sets alone, so there the tile itself differs.
  defp pass_a_minute(view) do
    :sys.replace_state(view.pid, fn state ->
      update_in(state.socket.assigns, fn assigns ->
        sets = assigns.task_sets
        sets = %{sets | tasks: back(sets.tasks), roster_tasks: back(sets.roster_tasks)}
        %{assigns | task_sets: sets, wall_tiles: back(assigns.wall_tiles)}
      end)
    end)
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
      set: [column_id: team.cols["Review"].id, review_requested_at: DateTime.utc_now()]
    )
  end

  # The queries `view` itself runs while `fun` does, up to its next render.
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
    render(view)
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
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")

      assert has_element?(view, "[data-agents-wall-toolbar] > h1", "Agents")
      assert has_element?(view, "#{@row} #agents-filter-form #agents-filter-board")
      assert has_element?(view, "#{@row} #agents-view-toggle")
      assert has_element?(view, ~s(#{@row}[style*="margin-left: auto"]))
    end

    test "the wall shows the live indicator once", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")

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
        {:ok, view, _html} = live(conn, ~p"/agents?#{[view: "wall", board_id: board_id]}")

        assert has_element?(view, "#{@row} #agents-filter-board option[selected]", "All boards")
        assert assigns(view).board_id == nil
      end
    end

    test "never lists a board the viewer cannot see", %{conn: conn, team: team} do
      other = team(user_fixture())
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall&board_id=#{other.board.id}")

      assert has_element?(view, "#{@row} #agents-filter-board option[value='#{team.board.id}']")
      refute has_element?(view, "#agents-filter-board option[value='#{other.board.id}']")
      assert has_element?(view, "#{@row} #agents-filter-board option[selected]", "All boards")
    end

    test "a wall for a viewer with no boards still shows the title row" do
      conn = log_in_user(build_conn(), user_fixture())
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")

      assert assigns(view).boards == []
      assert has_element?(view, "[data-agents-wall-toolbar] > h1", "Agents")
      assert has_element?(view, @indicator)
      assert has_element?(view, "#{@row} #agents-filter-board option", "All boards")
      assert has_element?(view, "#{@row} #agents-view-toggle")
    end

    test "a long board name cannot make the board filter wider than the page",
         %{conn: conn, user: user} do
      board = board_fixture(user, %{name: String.duplicate("W", 50)})

      for path <- [~p"/agents?view=wall", ~p"/agents"] do
        {:ok, view, _html} = live(conn, path)

        assert has_element?(view, "#agents-filter-board option[value='#{board.id}']")

        # Each level needs it: a level without one grows to the longest option.
        capped = ~s([style*="max-width: 100%"])
        form = "div#{capped} > #agents-filter-form#{capped}"
        assert has_element?(view, "#{form} > #agents-filter-board#{capped}")
      end
    end

    test "the title row speaks every locale and wraps when the words are longer" do
      for {locale, heading, connected} <- [
            {"en", "Agents", "2 connected"},
            {"de", "Agenten", "2 verbunden"},
            {"es", "Agentes", "2 conectados"},
            {"fr", "Agents", "2 connectés"},
            {"ja", "エージェント", "2件接続中"},
            {"pt", "Agentes", "2 conectados"},
            {"zh", "代理", "2 个已连接"}
          ] do
        html =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            render_component(&Wall.wall/1,
              tiles: [],
              empty?: true,
              boards: [],
              connected_count: 2
            )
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
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")
      assert counts?(view, 1)

      {:ok, second, _html} = live(conn, ~p"/agents?view=wall")
      assert counts?(view, 2)

      GenServer.stop(second.pid)
      assert counts?(view, 1)
    end

    test "switching from the wall to the roster and back keeps the controls and the URL",
         %{conn: conn, team: team} do
      query = "board_id=#{team.board.id}&status=active"
      {:ok, view, _html} = live(conn, "/agents?#{query}&view=wall")
      assert has_element?(view, "#{@row} #agents-filter-form")

      view |> element("#agents-view-roster") |> render_click()
      assert_patch(view, "/agents?#{query}")
      assert has_element?(view, "[data-agents-header] #agents-filter-form")
      assert has_element?(view, "[data-agents-header] #agents-view-toggle")
      assert has_element?(view, "[data-agents-second-tier] > [data-agents-live-indicator]")
      refute has_element?(view, "[data-agents-wall-toolbar]")

      view |> element("#agents-view-wall") |> render_click()
      assert_patch(view, "/agents?#{query}&view=wall")

      board = "#agents-filter-board option[selected][value='#{team.board.id}']"
      assert has_element?(view, "#{@row} #{board}")
      assert pressed(view) == ["agents-status-active"]
      assert has_element?(view, "#{@row} #agents-view-wall[aria-current=page]")
    end
  end

  describe "the wall" do
    test "shows a tile per claimed task in the wall's order, with no header cards, feed or panel",
         %{conn: conn, team: team, task: task} do
      codex = claim(team, "Codex")
      report(team, codex, [step("after_doing", "failed", %{"attempt" => 1})], "Codex")

      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")

      assert tile_ids(view) ==
               [tile(codex), tile(task)] |> Enum.map(&String.trim_leading(&1, "#"))

      assert tile_ids(view) == Enum.map(assigns(view).wall_tiles, &"wall-tile-#{&1.id}")
      assert has_element?(view, "[data-agents-wall-toolbar] #agents-filter-board")
      assert has_element?(view, "[data-agents-wall-toolbar] #agents-view-toggle")
      refute has_element?(view, "[data-agents-header]")
      refute has_element?(view, "[data-agents-header-kv]")
      refute has_element?(view, "[data-activity-feed]")
      refute has_element?(view, "[data-live-agent-panel]")
      refute has_element?(view, "[data-agents-roster]")
    end

    test "is one column at phone width", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")

      [grid] =
        view
        |> render()
        |> LazyHTML.from_document()
        |> LazyHTML.query("#wall-grid")
        |> Enum.to_list()

      [class] = LazyHTML.attribute(grid, "class")

      assert class =~ "grid-cols-1"
      assert class =~ "sm:grid-cols-2"
      refute class =~ ~r/(^|\s)grid-cols-[2-9]/
    end

    test "shows the empty state when no task is claimed", %{conn: conn, team: team, task: task} do
      task |> fresh() |> Tasks.unclaim_task(team.owner)
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")

      assert has_element?(view, "#wall-empty", "No task is claimed right now.")
      assert tile_ids(view) == []
    end

    test "names the status when it hides every tile", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall&status=silent")

      assert has_element?(view, "#wall-empty", "No agent matches the status")
      assert tile_ids(view) == []
    end

    test "narrows the tiles to the chosen status", %{conn: conn, team: team, task: task} do
      codex = claim(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")
      pass(view, 5)
      send(view.pid, :tick)
      render(view)
      assert length(tile_ids(view)) == 2

      view |> element("#agents-status-active") |> render_click()
      assert_patch(view, ~p"/agents?status=active&view=wall")
      assert tile_ids(view) == []

      assert has_element?(view, "#wall-empty")
      refute has_element?(view, tile(task))
      refute has_element?(view, tile(codex))
    end

    test "renders the roster for a view that is not the wall", %{conn: conn} do
      for view_param <- ["nonsense", "", "WALL", "roster", "%00"] do
        {:ok, view, _html} = live(conn, ~p"/agents?#{[view: view_param]}")

        assert has_element?(view, "[data-agents-roster]")
        assert has_element?(view, "[data-agents-header]")
        refute has_element?(view, "[data-agents-wall]")
      end
    end

    test "ignores a board the viewer cannot see", %{conn: conn, task: task} do
      other = team(user_fixture())
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall&board_id=#{other.board.id}")

      assert assigns(view).board_id == nil
      assert has_element?(view, tile(task))
    end

    test "shows a read-only member the same tiles", %{conn: conn, user: user} do
      other = team(user_fixture())
      {:ok, _} = Boards.add_user_to_board(other.board, user, :read_only, other.owner)
      gemini = claim(other, "Gemini")

      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")

      assert has_element?(view, tile(gemini))
    end

    test "drops a board the viewer loses while it is open",
         %{conn: conn, user: user} do
      other = team(user_fixture())
      {:ok, _} = Boards.add_user_to_board(other.board, user, :read_only, other.owner)
      gemini = claim(other, "Gemini")
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")
      assert has_element?(view, tile(gemini))

      {:ok, _} = Boards.remove_user_from_board(other.board, user, other.owner)
      send(view.pid, {Kanban.Boards, :members_changed, other.board.id})
      send(view.pid, :refresh_agents_data)

      refute has_element?(view, tile(gemini))
      assert has_element?(view, "[data-agents-wall]")
    end

    test "ignores the roster's events", %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")

      for {event, params} <- [
            {"select_agent", %{"agent" => @agent, "owner" => to_string(user.id)}},
            {"clear_agent_filter", %{}},
            {"toggle_detail_section", %{"section" => "apps"}},
            {"filter_events", %{"filter" => "claims"}}
          ] do
        assert render_hook(view, event, params) =~ "data-agents-wall"
      end

      assigns = assigns(view)
      assert assigns.selected_agent == nil
      assert assigns.agent_panel == nil
      assert assigns.filter == :all
      assert MapSet.size(assigns.expanded_detail_sections) == 0
    end

    test "shows the tile, the roster card and the panel one signal and step",
         %{conn: conn, team: team, task: task} do
      report(team, task, [step("implementation", "started")])

      {:ok, wall, _html} = live(conn, ~p"/agents?view=wall")
      {:ok, roster, _html} = live(conn, ~p"/agents")

      assert has_element?(wall, "#{tile(task)}[data-signal=active]")
      assert has_element?(wall, "#{tile(task)} [data-agent-step-chip][data-step=implementation]")
      assert has_element?(roster, "[data-agent-roster-card] [data-signal=active]")

      assert has_element?(
               roster,
               "[data-agent-roster-card] [data-agent-step-chip][data-step=implementation]"
             )
    end
  end

  describe "the status pills" do
    test "choosing a pill narrows the tiles and patches the URL with board and view",
         %{conn: conn, team: team, task: task} do
      codex = claim(team, "Codex")
      fail_hook(team, codex, "Codex")
      board = team.board.id

      {:ok, view, _html} = live(conn, ~p"/agents?board_id=#{board}&view=wall")
      assert length(tile_ids(view)) == 2

      press(view, :failed_hook)
      url = ~p"/agents?board_id=#{board}&status=failed_hook&view=wall"
      assert_patch(view, url)
      assert tile_ids(view) == ["wall-tile-#{codex.id}"]
      assert pressed(view) == ["agents-status-failed_hook"]

      {:ok, reloaded, _html} = live(conn, url)
      assert tile_ids(reloaded) == ["wall-tile-#{codex.id}"]
      assert pressed(reloaded) == ["agents-status-failed_hook"]

      press(view, :all)
      assert_patch(view, ~p"/agents?board_id=#{board}&view=wall")
      assert has_element?(view, tile(task))
      assert has_element?(view, tile(codex))
      assert pressed(view) == ["agents-status-all"]
    end

    test "changing the board on the wall keeps the chosen status", %{conn: conn, user: user} do
      other = team(user)
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")
      press(view, :active)

      # Only the board is given, so the status comes from the form itself.
      view |> form("#agents-filter-form", %{board_id: other.board.id}) |> render_change()

      assert_patch(view, ~p"/agents?board_id=#{other.board.id}&status=active&view=wall")
      assert pressed(view) == ["agents-status-active"]
    end

    test "an unknown status on the wall selects All", %{conn: conn, team: team, task: task} do
      for status <- ["stuck", "ACTIVE", "zz-unknown-zz", "", ["active"]] do
        {:ok, view, html} = live(conn, ~p"/agents?#{[status: status, view: "wall"]}")

        assert pressed(view) == ["agents-status-all"]
        assert has_element?(view, tile(task))
        refute html =~ "zz-unknown-zz"

        view |> form("#agents-filter-form", %{board_id: team.board.id}) |> render_change()
        assert_patch(view, ~p"/agents?board_id=#{team.board.id}&view=wall")
      end
    end

    test "a wall opened without a status has All pressed", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")

      assert pressed(view) == ["agents-status-all"]
      refute has_element?(view, "#agents-filter-status")
      refute has_element?(view, "select[name=status]")
    end

    test "choosing a pill runs no query", %{conn: conn, team: team} do
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")

      assert queries_of(view, fn -> press(view, :quiet) end) == []
      assert_patch(view, ~p"/agents?status=quiet&view=wall")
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
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")
      press(view, :active)
      assert length(tile_ids(view)) == 2

      fail_hook(team, codex, "Codex")

      assert tile_ids(view) == ["wall-tile-#{task.id}"]
      assert pressed(view) == ["agents-status-active"]
    end

    test "the roster still has the status menu", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents?status=active")

      assert has_element?(
               view,
               "#agents-filter-form select[name=status] option[selected][value=active]"
             )

      refute has_element?(view, "#agents-status-pills")
      refute has_element?(view, "#agents-filter-form input[name=status]")
    end
  end

  describe "the toggle" do
    test "patches to the other view and keeps the board and the status",
         %{conn: conn, team: team} do
      {:ok, view, _html} = live(conn, ~p"/agents?board_id=#{team.board.id}&status=active")

      assert has_element?(view, "#agents-view-roster[aria-current=page]")
      refute has_element?(view, "#agents-view-wall[aria-current]")

      view |> element("#agents-view-wall") |> render_click()
      assert_patch(view, ~p"/agents?board_id=#{team.board.id}&status=active&view=wall")
      assert has_element?(view, "#agents-view-wall[aria-current=page]")
      refute has_element?(view, "#agents-view-roster[aria-current]")
      assert has_element?(view, "[data-agents-wall]")

      view |> element("#agents-view-roster") |> render_click()
      assert_patch(view, ~p"/agents?board_id=#{team.board.id}&status=active")
      assert has_element?(view, "[data-agents-roster]")
      refute has_element?(view, "[data-agents-wall]")
    end

    test "a change of board or status keeps the view", %{conn: conn, team: team} do
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")

      assert has_element?(view, ~s(#agents-filter-form input[name=view][value=wall]))

      view |> element("#agents-filter-form") |> render_change(%{board_id: "#{team.board.id}"})
      assert_patch(view, ~p"/agents?board_id=#{team.board.id}&view=wall")

      view |> element("#agents-filter-form") |> render_change(%{board_id: "", view: "bogus"})
      assert_patch(view, ~p"/agents")
    end

    test "labels both views in every locale" do
      for {locale, roster, wall} <- [
            {"en", "Roster", "Wall"},
            {"de", "Liste", "Wand"},
            {"es", "Lista", "Panel"},
            {"fr", "Liste", "Mur"},
            {"ja", "一覧", "ウォール"},
            {"pt", "Lista", "Painel"},
            {"zh", "列表", "墙"}
          ] do
        html =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            render_component(&ViewToggle.view_toggle/1, view: :wall)
          end)

        assert html =~ ">#{roster}<" or html =~ ~r/>\s*#{roster}\s*</
        assert html =~ ~r/>\s*#{wall}\s*</
      end
    end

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
            render_component(&Wall.wall/1,
              tiles: [],
              empty?: true,
              boards: [],
              connected_count: 1
            )
          end)

        assert html =~ text
      end
    end
  end

  describe "live tiles" do
    test "an agent_activity broadcast updates one tile with no query",
         %{conn: conn, team: team, task: task} do
      codex = claim(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")
      before = view |> element(tile(codex)) |> render()

      sources =
        queries_of(view, fn -> report(team, task, [step("implementation", "started")]) end)

      assert sources == []
      assert has_element?(view, "#{tile(task)} [data-agent-step-chip][data-step=implementation]")
      assert view |> element(tile(codex)) |> render() == before
    end

    test "moves a tile ahead when its hook fails", %{conn: conn, team: team, task: task} do
      codex = claim(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")
      assert tile_ids(view) |> Enum.count() == 2

      failed = step("after_doing", "failed", %{"attempt" => 1, "failed_command" => "mix test"})
      assert queries_of(view, fn -> report(team, codex, [failed], "Codex") end) == []

      assert tile_ids(view) == ["wall-tile-#{codex.id}", "wall-tile-#{task.id}"]
      assert has_element?(view, "#{tile(codex)}[data-signal=failed]")
    end

    test "two broadcasts for the same task arriving together end in occurred_at order",
         %{conn: conn, team: team, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")

      for payload <- [
            stored(team, task, 2, "planner", "finished"),
            stored(team, task, 1, "planner", "started")
          ],
          do: Broadcaster.broadcast_agent_activity(payload)

      assert has_element?(view, ~s(#{tile(task)} li[data-step=plan][data-status=done]))
      refute has_element?(view, "#{tile(task)} [data-state-icon=running]")
    end

    test "a payload for another board changes nothing", %{conn: conn, team: team, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")
      payload = stored(team, task, 1, "planner", "started")
      before = render(view)

      send(view.pid, {:agent_activity, %{payload | board_id: -1}})

      assert render(view) == before
    end

    test "two tabs, a roster and a wall, both follow one broadcast",
         %{conn: conn, team: team, task: task} do
      {:ok, wall, _html} = live(conn, ~p"/agents?view=wall")
      {:ok, roster, _html} = live(conn, ~p"/agents")

      report(team, task, [step("planner", "started")])

      assert has_element?(wall, "#{tile(task)} [data-agent-step-chip][data-step=planner]")

      assert has_element?(
               roster,
               "[data-agent-roster-card] [data-agent-step-chip][data-step=planner]"
             )
    end

    test "the tick moves a tile's light from Active to Quiet with no query",
         %{conn: conn, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")
      assert has_element?(view, "#{tile(task)}[data-signal=active]")

      pass(view, 2)
      assert queries_of(view, fn -> send(view.pid, :tick) end) == []

      assert has_element?(view, "#{tile(task)}[data-signal=quiet]")
    end

    test "the tick moves the last signal of a Doing tile with no running step",
         %{conn: conn, team: team, task: task} do
      codex = claim(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")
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
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")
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
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")

      # Codex's signal is long gone at the next tick, so its tile goes first.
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
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")
      step_chip = "#{tile(task)} [data-agent-step-chip][data-step=implementation]"

      # The tick first: the light is Quiet until the broadcast, which is a signal.
      pass(view, 2)
      send(view.pid, :tick)
      assert has_element?(view, "#{tile(task)}[data-signal=quiet]")
      refute has_element?(view, step_chip)

      report(team, task, [step("implementation", "started")])
      assert has_element?(view, "#{tile(task)}[data-signal=active]")
      assert has_element?(view, step_chip)

      # The broadcast first: the next tick keeps both, as little time has passed.
      send(view.pid, :tick)
      assert has_element?(view, "#{tile(task)}[data-signal=active]")
      assert has_element?(view, step_chip)
    end

    test "a claim adds a tile and an unclaim removes it after the debounced reload",
         %{conn: conn, team: team} do
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")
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

  describe "what the wall loads" do
    test "derives no feed, header stats, fleet health or goal targets",
         %{conn: conn, team: team} do
      claim(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents?view=wall")

      assigns = assigns(view)
      assert assigns.all_events == []
      assert assigns.goal_targets == %{}
      assert assigns.fleet_health.working == 0
      assert length(assigns.wall_tiles) == 2
      assert length(assigns.agents) == 2
    end

    test "reads no more than the one fetch the roster reads", %{conn: conn} do
      {:ok, wall, _html} = live(conn, ~p"/agents?view=wall")
      {:ok, roster, _html} = live(conn, ~p"/agents")

      reload = fn view -> fn -> send(view.pid, :refresh_agents_data) end end

      assert length(queries_of(wall, reload.(wall))) <=
               length(queries_of(roster, reload.(roster)))
    end

    test "a roster page switched to the wall and back shows each in turn",
         %{conn: conn, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      view |> element("#agents-view-wall") |> render_click()
      assert has_element?(view, tile(task))
      assert assigns(view).selected_agent == nil

      view |> element("#agents-view-roster") |> render_click()
      assert has_element?(view, "[data-agent-roster-card]")
      refute has_element?(view, tile(task))
    end
  end
end
