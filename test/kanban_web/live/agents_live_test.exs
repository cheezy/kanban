defmodule KanbanWeb.AgentsLiveTest do
  @moduledoc """
  Integration tests for `KanbanWeb.AgentsLive` — the workspace-level
  Agents view at `/agents`.
  """
  use KanbanWeb.ConnCase

  import Ecto.Query, only: [from: 2]
  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.AgentActivityFixtures
  import Kanban.AgentSessionsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.Agents
  alias Kanban.Boards
  alias Kanban.Decisions
  alias Kanban.Repo
  alias Kanban.Tasks
  alias KanbanWeb.AgentKey

  describe "board filter" do
    setup [:register_and_log_in_user]

    defp agent_on(column, name) do
      {:ok, _} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: name})
      :ok
    end

    defp backdate_updated_at(%{id: id}, at) do
      from(t in Tasks.Task, where: t.id == ^id)
      |> Repo.update_all(set: [updated_at: at])
    end

    test "renders the board selector inside the header and no time-range selector",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      board |> column_fixture() |> agent_on("Claude")

      {:ok, view, html} = live(conn, ~p"/agents")

      assert has_element?(
               view,
               "[data-agents-wall-toolbar] #agents-filter-form select[name=board_id]"
             )

      assert html =~ "All boards"
      assert html =~ board.name

      # W3180: the time-range menu left the page.
      refute has_element?(view, "select[name=time_range]")
      refute has_element?(view, "#agents-filter-days")
      refute html =~ "All time"
    end

    test "selecting a board narrows the wall to that board's agents",
         %{conn: conn, user: user} do
      board_a = board_fixture(user)
      board_a |> column_fixture() |> agent_on("Alpha")
      board_b = board_fixture(user)
      board_b |> column_fixture() |> agent_on("Bravo")

      {:ok, view, html} = live(conn, ~p"/agents")
      assert html =~ "Alpha"
      assert html =~ "Bravo"
      # Each board's task was created today, so the tile counts both.
      assert wall_count(html, "created_today") == 2

      filtered =
        view |> form("#agents-filter-form", %{"board_id" => board_a.id}) |> render_change()

      assert filtered =~ "Alpha"
      refute filtered =~ "Bravo"
      # Today's tiles narrow to the selected board too.
      assert wall_count(filtered, "created_today") == 1

      # Selecting "All boards" (value "") restores the full cross-board view.
      restored = view |> form("#agents-filter-form", %{"board_id" => ""}) |> render_change()
      assert restored =~ "Alpha"
      assert restored =~ "Bravo"
      assert wall_count(restored, "created_today") == 2
    end

    # W3180: an old bookmark carrying ?time_range= still loads and the parameter
    # is ignored.
    test "/agents with a time_range parameter loads and shows every agent",
         %{conn: conn, user: user} do
      column = user |> board_fixture() |> column_fixture()
      agent_on(column, "Recent")
      {:ok, stale} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Stale"})
      backdate_updated_at(stale, ~N[2020-01-01 00:00:00])

      {:ok, view, html} = live(conn, ~p"/agents?time_range=today")

      assert html =~ "Recent"
      assert html =~ "Stale"
      refute has_element?(view, "select[name=time_range]")
    end

    test "a time_range field in a filter change is ignored", %{conn: conn, user: user} do
      column = user |> board_fixture() |> column_fixture()
      agent_on(column, "Recent")
      {:ok, stale} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Stale"})
      backdate_updated_at(stale, ~N[2020-01-01 00:00:00])

      {:ok, view, _html} = live(conn, ~p"/agents")

      html = render_change(view, "filter_change", %{"board_id" => "", "time_range" => "today"})

      assert html =~ "Recent"
      assert html =~ "Stale"
    end

    test "an unparseable board_id falls back to all boards", %{conn: conn, user: user} do
      board_a = board_fixture(user)
      board_a |> column_fixture() |> agent_on("Alpha")
      board_b = board_fixture(user)
      board_b |> column_fixture() |> agent_on("Bravo")

      {:ok, view, _html} = live(conn, ~p"/agents")

      # "12abc" fails Integer.parse's exact match, so the filter resets to nil
      # (all boards) instead of crashing or narrowing to a phantom board. The
      # select constrains real submits, so push the forged payload directly.
      html = render_change(view, "filter_change", %{"board_id" => "12abc"})

      assert html =~ "Alpha"
      assert html =~ "Bravo"
    end
  end

  describe "mount and route" do
    setup [:register_and_log_in_user]

    test "/agents opens the Wall", %{conn: conn, user: user} do
      doing = user |> board_fixture() |> column_fixture(%{name: "Doing"})
      task = agent_doing_task(doing, %{created_by_agent: "Claude"})

      {:ok, view, html} = live(conn, ~p"/agents")

      assert has_element?(view, "[data-agents-wall]")
      assert has_element?(view, "#wall-tile-#{task.id}")
      assert has_element?(view, "[data-wall-stats]")
      assert has_element?(view, "[data-wall-latest-activity]")
      assert html =~ "Workspace"
      assert html =~ "Agents"
    end

    test "The Agents page has no view toggle", %{conn: conn} do
      for path <- [~p"/agents", ~p"/agents?view=wall"] do
        {:ok, view, html} = live(conn, path)

        refute html =~ "agents-view-toggle"
        refute has_element?(view, "#agents-filter-form input[name=view]")
        refute has_element?(view, "[data-agents-wall-toolbar] button", "Roster")
        refute has_element?(view, "[data-agents-wall-toolbar] a", "Roster")
      end
    end

    test "/agents?view=roster and ?view=wall open the Wall and keep the board and the status",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})
      review = column_fixture(board, %{name: "Review"})
      working = agent_doing_task(doing, %{created_by_agent: "Worker"})
      waiting = agent_doing_task(review, %{created_by_agent: "Reviewer"})
      other_board = board_fixture(user)
      other_review = column_fixture(other_board, %{name: "Review"})
      other = agent_doing_task(other_review, %{created_by_agent: "Elsewhere"})

      for old <- ["roster", "wall"] do
        {:ok, view, _html} =
          live(conn, "/agents?view=#{old}&board_id=#{board.id}&status=waiting")

        assert has_element?(view, "[data-agents-wall]")
        assert has_element?(view, "#agents-filter-board option[selected][value='#{board.id}']")
        assert has_element?(view, "#agents-status-waiting[aria-pressed='true']")
        assert has_element?(view, "#wall-tile-#{waiting.id}")
        refute has_element?(view, "#wall-tile-#{working.id}")
        refute has_element?(view, "#wall-tile-#{other.id}")

        # The next choice writes an address without the old view.
        view |> element("#agents-status-idle") |> render_click()
        assert_patch(view, "/agents?board_id=#{board.id}&status=idle")
      end
    end

    test "An unknown view opens the Wall", %{conn: conn, user: user} do
      doing = user |> board_fixture() |> column_fixture(%{name: "Doing"})
      task = agent_doing_task(doing, %{created_by_agent: "Claude"})

      for query <- ["view=nonsense", "view=", "view[]=wall"] do
        {:ok, view, _html} = live(conn, "/agents?" <> query)

        assert has_element?(view, "[data-agents-wall]")
        assert has_element?(view, "#wall-tile-#{task.id}")
      end
    end

    test "An event of the removed Roster is ignored and the page stays up",
         %{conn: conn, user: user} do
      doing = user |> board_fixture() |> column_fixture(%{name: "Doing"})
      agent_doing_task(doing, %{created_by_agent: "Claude"})
      {:ok, view, _html} = live(conn, ~p"/agents")
      before = :sys.get_state(view.pid).socket.assigns

      for {event, params} <- [
            {"filter_events", %{"filter" => "claims"}},
            {"filter_events", %{}},
            {"toggle_detail_section", %{"section" => "apps"}},
            {"toggle_detail_section", %{"section" => ["forged"]}}
          ] do
        render_hook(view, event, params)
        assert :sys.get_state(view.pid).socket.assigns == before, event
      end

      # A form from before the change still sends its view, which is dropped.
      render_change(view, "filter_change", %{"view" => "roster", "status" => "idle"})
      assert_patch(view, "/agents?status=idle")
      assert has_element?(view, "[data-agents-wall]")
    end

    test "A viewer with no board sees the Wall's empty text", %{conn: conn} do
      {:ok, view, html} = live(conn, ~p"/agents")

      assert has_element?(view, "#wall-empty", "No task is claimed right now.")
      refute has_element?(view, "[data-wall-tile]")
      refute has_element?(view, "[data-wall-idle]")
      assert wall_count(html, "working") == 0
      assert has_element?(view, "[data-latest-activity-empty]")
    end

    test "The disconnected render shows the empty Wall, with no Roster in it",
         %{conn: conn, user: user} do
      doing = user |> board_fixture() |> column_fixture(%{name: "Doing"})
      agent_doing_task(doing, %{created_by_agent: "Claude"})

      for path <- [~p"/agents", "/agents?view=roster"] do
        html = conn |> get(path) |> html_response(200)

        assert [_wall] = all(html, "[data-agents-wall]")
        assert [_empty] = all(html, "#wall-empty")
        assert all(html, "[data-wall-tile]") == []
        assert wall_count(html, "working") == 0
        refute html =~ "data-agents-roster"
        refute html =~ "data-agent-feed"
      end
    end

    test "uses :agents as the active side-nav item", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      # The side nav marks the active item by its weight alone.
      assert has_element?(view, ~s(a[href="/agents"][style*="font-weight: 600"]), "Agents")
      refute has_element?(view, ~s(a[href="/boards"][style*="font-weight: 600"]))
    end
  end

  describe "archived tasks" do
    setup [:register_and_log_in_user]

    test "an archived task left in Doing makes its agent neither working nor stuck",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})
      stale = DateTime.utc_now() |> DateTime.add(-90 * 60, :second) |> DateTime.truncate(:second)

      archived =
        doing
        |> agent_doing_task(%{created_by_agent: "Archiver", claimed_at: stale})
        |> archive_task!()

      {:ok, view, html} = live(conn, ~p"/agents")

      assert idle_names(html) == ["Archiver"]
      refute has_element?(view, "#wall-tile-#{archived.id}")
      assert wall_count(html, "working") == 0
      refute wall_count?(html, "stuck")
      assert wall_count(html, "idle") == 1
    end

    test "an agent with an archived stuck task is working on its live task",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})
      stale = DateTime.utc_now() |> DateTime.add(-90 * 60, :second) |> DateTime.truncate(:second)

      live_task = agent_doing_task(doing, %{created_by_agent: "Mixed"})

      archived =
        doing
        |> agent_doing_task(%{created_by_agent: "Mixed", claimed_at: stale})
        |> archive_task!()

      # Older than the archived task, so the archived one is read first.
      from(t in Kanban.Tasks.Task, where: t.id == ^live_task.id)
      |> Repo.update_all(set: [updated_at: ~N[2026-01-01 00:00:00]])

      {:ok, view, html} = live(conn, ~p"/agents")

      assert has_element?(view, "#wall-tile-#{live_task.id}", "Mixed")
      refute has_element?(view, "#wall-tile-#{archived.id}")
      assert wall_count(html, "working") == 1
      refute wall_count?(html, "stuck")
    end

    test "an archived completed task still counts as completed today",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      done = column_fixture(board, %{name: "Done"})

      done
      |> agent_doing_task(%{
        created_by_agent: "Finisher",
        completed_by_agent: "Finisher",
        status: :completed,
        completed_at: DateTime.utc_now() |> DateTime.truncate(:second)
      })
      |> archive_task!()

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert idle_names(html) == ["Finisher"]
      assert wall_count(html, "completed_today") == 1
    end
  end

  defp agent_doing_task(column, attrs) do
    {:ok, task} =
      column |> task_fixture() |> Tasks.update_task(Map.merge(%{status: :in_progress}, attrs))

    task
  end

  # A real claim by "Runner" on a fresh AI-optimized board.
  defp heartbeating_claim(user) do
    board = ai_optimized_board_fixture(user)
    ready = board |> Kanban.Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
    task = task_fixture(ready, %{created_by_agent: "Writer"})
    {:ok, claimed, _hook} = Tasks.claim_next_task([], user, board.id, task.identifier, "Runner")
    %{claimed: claimed}
  end

  # Moves the claim and its last heartbeat into the past, leaving the claim's
  # expiry alone so the claimer still holds it.
  defp backdate_claim!(task, claimed_minutes_ago: claimed, signal_minutes_ago: signal) do
    now = DateTime.utc_now()

    {1, _} =
      from(t in Tasks.Task, where: t.id == ^task.id)
      |> Repo.update_all(
        set: [
          claimed_at: now |> DateTime.add(-claimed, :minute) |> DateTime.truncate(:second),
          last_signal_at: DateTime.add(now, -signal, :minute)
        ]
      )

    :ok
  end

  defp archive_task!(task) do
    task |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second)) |> Repo.update!()
  end

  # The number of a stat card, nil when the page has no such card.
  defp wall_count(html, marker) do
    case all(html, ~s([data-wall-stat="#{marker}"] [data-wall-stat-value])) do
      [value] -> value |> String.trim() |> String.to_integer()
      [] -> nil
    end
  end

  defp wall_count?(html, marker), do: wall_count(html, marker) != nil

  # The texts of the nodes `selector` finds.
  defp all(html, selector) do
    html |> LazyHTML.from_document() |> LazyHTML.query(selector) |> Enum.map(&LazyHTML.text/1)
  end

  # The markup of the tiles and the between-tasks cards of the agent `name`.
  defp tiles_of(html, name) do
    html
    |> LazyHTML.from_document()
    |> LazyHTML.query("[data-wall-tile]")
    |> Enum.filter(&(&1 |> LazyHTML.query("[data-wall-tile-name]") |> named?(name)))
    |> Enum.map_join(&LazyHTML.to_html/1)
  end

  defp named?(node, name), do: node |> LazyHTML.text() |> String.trim() == name

  # The names in the idle strip.
  defp idle_names(html), do: html |> all("[data-wall-idle-name]") |> Enum.map(&String.trim/1)

  describe "unauthenticated access" do
    test "redirects to the log-in page when the user is not signed in", %{conn: conn} do
      assert {:error, {:redirect, %{to: redirect_to}}} = live(conn, ~p"/agents")
      assert redirect_to =~ "/users/log-in"
    end
  end

  describe "agent selection" do
    setup [:register_and_log_in_user]

    test "same-named agents under different humans are separate, independently selectable (W1244)",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      alice = user_fixture(%{email: "alice-w1244@example.com"})
      bob = user_fixture(%{email: "bob-w1244@example.com"})

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          completed_by_agent: "Claude",
          completed_by_id: alice.id,
          completed_at: now,
          status: :completed
        })

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          completed_by_agent: "Claude",
          completed_by_id: bob.id,
          completed_at: now,
          status: :completed
        })

      {:ok, view, html} = live(conn, ~p"/agents")

      # Two distinct "Claude" entries, keyed by their human owner.
      assert idle_names(html) == ["Claude", "Claude"]
      alice_key = AgentKey.encode({"Claude", to_string(alice.id)})
      bob_key = AgentKey.encode({"Claude", to_string(bob.id)})

      # Selecting Alice's opens her agent's panel, not Bob's.
      view |> element("#wall-idle-#{alice_key} button") |> render_click()

      assert has_element?(view, "#wall-idle-#{alice_key}[data-selected='true']")
      assert has_element?(view, "#wall-idle-#{bob_key}[data-selected='false']")
      assert has_element?(view, "[data-wall-panel]", "Claude")
    end
  end

  describe "real-time updates via PubSub" do
    setup [:register_and_log_in_user]

    test "renders the live indicator", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/agents")
      assert html =~ "data-agents-live-indicator"
      assert html =~ "live"
    end

    test "completing a task in another process shows it on the wall without reload",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, view, _html} = live(conn, ~p"/agents")

      initial = render(view)
      refute initial =~ "data-finished-task"

      {:ok, done} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          completed_by_agent: "Codex",
          completed_at: DateTime.utc_now() |> DateTime.truncate(:second),
          status: :completed
        })

      # The LiveView debounces refreshes by 250ms, so wait briefly then re-render
      Process.sleep(400)
      updated = render(view)
      entries = all(updated, "[data-latest-entry]")

      assert [row] = all(updated, ~s([data-finished-task="#{done.identifier}"]))
      assert row =~ "Codex"
      assert Enum.any?(entries, &(&1 =~ done.identifier))
    end

    test "rapid agent events coalesce into a single debounced refresh", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      # The first event schedules a refresh; the second arrives while one is
      # already pending and must be a no-op (the debounce guard), not a second
      # timer. Both are handled without crashing the LiveView.
      send(view.pid, {:agent_event, %{}})
      send(view.pid, {:agent_event, %{}})

      # A render round-trips through the LiveView process, proving it stayed
      # alive after handling both messages.
      assert has_element?(view, "[data-agents-wall]")
    end

    test "presence count reflects in the live indicator", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/agents")
      assert html =~ ~r/\d+\s*connected/
    end

    test "the counts refresh on a reload", %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})

      {:ok, view, html} = live(conn, ~p"/agents")
      refute wall_count?(html, "stuck")

      stale =
        DateTime.utc_now() |> DateTime.add(-90 * 60, :second) |> DateTime.truncate(:second)

      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Stalled",
          status: :in_progress,
          claimed_at: stale
        })

      send(view.pid, :refresh_agents_data)

      assert wall_count(render(view), "stuck") == 1
    end

    test "mobile scroll: outer wrapper has no height:100% lock and re-locks only when tall enough",
         %{
           conn: conn
         } do
      {:ok, _view, html} = live(conn, ~p"/agents")

      # The /agents content must not clamp itself to viewport height on mobile,
      # so <main> (the one true scroll container) can scroll the whole page.
      refute html =~ "height: 100%; min-height: 0;"
      # Height is re-locked via a utility gated on BOTH width and height, so a
      # wide-but-short viewport keeps the scrolling fallback.
      assert html =~ "stride-screen stride-pin-when-tall"
      # md:h-full would re-pin on width alone and reintroduce the bug.
      refute html =~ "md:h-full"
    end
  end

  describe "signal lights and the Silent, Failed hook and Stuck counts (W3296)" do
    setup [:register_and_log_in_user]

    defp beating_claim(user, minutes) do
      %{claimed: claimed} = heartbeating_claim(user)
      backdate_claim!(claimed, claimed_minutes_ago: 180, signal_minutes_ago: minutes)
      claimed
    end

    defp fail_hook!(task) do
      activity_event_fixture(task, %{
        step: "after_doing",
        state: "failed",
        attempt: 1,
        reason: "exit 1",
        reason_code: nil,
        failed_command: "mix test",
        occurred_at: DateTime.utc_now()
      })
    end

    test "an Active claim shows its light on the tile and counts in neither Silent nor Stuck",
         %{conn: conn, user: user} do
      beating_claim(user, 1)

      {:ok, _view, html} = live(conn, ~p"/agents")

      card = tiles_of(html, "Runner")
      assert card =~ ~s(data-signal="active")
      assert card =~ "last signal 1m ago"
      assert wall_count(html, "silent") == 0
      assert wall_count(html, "failed_hook") == 0
      refute wall_count?(html, "stuck")
    end

    test "a Quiet claim shows the Quiet light", %{conn: conn, user: user} do
      beating_claim(user, 10)

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert tiles_of(html, "Runner") =~ ~s(data-signal="quiet")
      assert wall_count(html, "silent") == 0
    end

    test "a Silent claim shows Silent, never Stuck, and counts as Silent",
         %{conn: conn, user: user} do
      beating_claim(user, 45)

      {:ok, _view, html} = live(conn, ~p"/agents")

      card = tiles_of(html, "Runner")
      assert card =~ ~s(data-signal="silent")
      assert card =~ "last signal 45m ago"
      refute card =~ "No live reporting"
      assert wall_count(html, "silent") == 1
      refute wall_count?(html, "stuck")
    end

    test "a failed hook on a heartbeating claim shows Failed once and counts as Failed hook",
         %{conn: conn, user: user} do
      claimed = beating_claim(user, 1)
      fail_hook!(claimed)

      {:ok, _view, html} = live(conn, ~p"/agents")

      card = tiles_of(html, "Runner")
      assert card =~ ~s(data-signal="failed")
      assert length(Regex.scan(~r/>Failed</, card)) == 1
      assert wall_count(html, "failed_hook") == 1
      assert wall_count(html, "silent") == 0
    end

    test "a failed hook on a claim with no heartbeat shows its outcome and no light",
         %{conn: conn, user: user} do
      %{claimed: claimed} = heartbeating_claim(user)
      fail_hook!(claimed)

      {:ok, _view, html} = live(conn, ~p"/agents")

      card = tiles_of(html, "Runner")
      assert card =~ "after_doing #1 failed"
      refute card =~ "data-signal-light"
      assert wall_count(html, "failed_hook") == 0
    end

    test "a legacy stuck agent shows No live reporting and counts as Stuck",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})

      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Legacy",
          status: :in_progress,
          claimed_at: DateTime.utc_now() |> DateTime.add(-90 * 60) |> DateTime.truncate(:second)
        })

      {:ok, _view, html} = live(conn, ~p"/agents")

      card = tiles_of(html, "Legacy")
      assert card =~ "No live reporting"
      refute card =~ "data-signal-light"
      assert wall_count(html, "stuck") == 1
      assert wall_count(html, "silent") == 0
      assert wall_count(html, "failed_hook") == 0
    end

    test "a heartbeat turns the tile's light from Silent to Active on the next refresh",
         %{conn: conn, user: user} do
      claimed = beating_claim(user, 45)

      {:ok, view, html} = live(conn, ~p"/agents")
      assert tiles_of(html, "Runner") =~ ~s(data-signal="silent")

      task = from(t in Tasks.Task, where: t.id == ^claimed.id, preload: :column) |> Repo.one!()

      assert {:ok, %{accepted: 1}} =
               user
               |> Scope.for_user()
               |> AgentActivity.record_events(task, %{
                 "claim_id" => claimed.claim_id,
                 "events" => [%{"step" => "heartbeat"}]
               })

      send(view.pid, :refresh_agents_data)
      html = render(view)

      assert tiles_of(html, "Runner") =~ ~s(data-signal="active")
      assert wall_count(html, "silent") == 0
    end
  end

  describe "the fleet counts" do
    setup [:register_and_log_in_user]

    test "a working agent counts as Working alone", %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})

      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          status: :in_progress,
          claimed_at: DateTime.utc_now() |> DateTime.truncate(:second)
        })

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert wall_count(html, "working") == 1
      assert wall_count(html, "waiting") == 0
      refute wall_count?(html, "stuck")
      assert wall_count(html, "idle") == 0
    end

    test "/agents counts a silent heartbeating agent as working, not as Stuck",
         %{conn: conn, user: user} do
      %{claimed: claimed} = heartbeating_claim(user)
      backdate_claim!(claimed, claimed_minutes_ago: 180, signal_minutes_ago: 45)

      {:ok, _view, html} = live(conn, ~p"/agents")

      # Stuck counts only agents with no heartbeat, and shows only above 0; the
      # silent one is counted as Silent (W3295, shown from W3296).
      assert wall_count(html, "working") == 1
      refute wall_count?(html, "stuck")
      assert wall_count(html, "silent") == 1
      assert wall_count(html, "failed_hook") == 0
      assert Agents.fleet_health(scope: Scope.for_user(user)).silent == 1
    end

    test "A heartbeat clears silent on the next /agents refresh", %{conn: conn, user: user} do
      %{claimed: claimed} = heartbeating_claim(user)
      backdate_claim!(claimed, claimed_minutes_ago: 120, signal_minutes_ago: 45)
      scope = Scope.for_user(user)

      {:ok, view, html} = live(conn, ~p"/agents")
      assert wall_count(html, "working") == 1

      assert Agents.fleet_health(scope: scope) |> Map.take([:silent, :stuck]) == %{
               silent: 1,
               stuck: 0
             }

      task =
        from(t in Tasks.Task, where: t.id == ^claimed.id, preload: :column)
        |> Repo.one!()

      assert {:ok, %{accepted: 1}} =
               user
               |> Scope.for_user()
               |> AgentActivity.record_events(task, %{
                 "claim_id" => claimed.claim_id,
                 "events" => [%{"step" => "heartbeat"}]
               })

      # No broadcast per heartbeat: the page shows it on its next refresh.
      send(view.pid, :refresh_agents_data)

      refute wall_count?(render(view), "stuck")

      assert Agents.fleet_health(scope: scope) |> Map.take([:silent, :stuck]) == %{
               silent: 0,
               stuck: 0
             }
    end

    test "Working, Waiting and Idle share out the agents and Stuck overlaps them",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})
      review = column_fixture(board, %{name: "Review"})
      stale = DateTime.utc_now() |> DateTime.add(-90 * 60, :second) |> DateTime.truncate(:second)

      # Working agent that is also stuck (stalled in Doing past the threshold).
      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Worker",
          status: :in_progress,
          claimed_at: stale
        })

      # Waiting agent parked in review past the threshold: never stuck (W3170).
      {:ok, _} =
        review
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Reviewer",
          completed_by_agent: "Reviewer",
          status: :in_progress,
          completed_at: stale
        })

      {:ok, _view, html} = live(conn, ~p"/agents")

      # working + waiting + idle partition the 2 live agents; stuck (1) overlaps
      # one of them rather than adding a fourth bucket.
      assert wall_count(html, "working") + wall_count(html, "waiting") +
               wall_count(html, "idle") == 2

      assert wall_count(html, "stuck") == 1
    end
  end

  # W3180: the page answers what the agents are doing now. The delivery
  # trends band, the success rate, the cycle-time card and the time-range menu
  # left it; the wall keeps today's four counts.
  describe "without the delivery trends band (W3180)" do
    setup [:register_and_log_in_user]

    test "/agents renders no delivery trends band or success rate",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      seed_completed_at(board, "Claude", now)

      {:ok, view, html} = live(conn, ~p"/agents")

      refute has_element?(view, "[data-agents-pm-trends]")
      refute html =~ "agents-trends-band"
      refute html =~ "Delivery trends"
      refute html =~ "Success rate"
      refute html =~ "Cycle time"
      # The counts the page keeps still render.
      assert wall_count(html, "completed_today") == 1
    end

    test "/agents renders today's counts", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board, %{name: "Doing"})
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          status: :completed,
          claimed_at: now,
          completed_at: now,
          review_status: :approved,
          reviewed_at: now,
          reviewed_by_id: user.id
        })

      {:ok, _view, html} = live(conn, ~p"/agents")

      for marker <- ~w(created_today claimed_today completed_today approved_today) do
        assert wall_count(html, marker) == 1, "expected #{marker} to count today's task"
      end
    end

    test "A live claim refreshes today's counts on an open /agents", %{conn: conn, user: user} do
      board = board_fixture(user)
      ready = column_fixture(board, %{name: "Ready"})
      _doing = column_fixture(board, %{name: "Doing"})
      task = task_fixture(ready, %{created_by_agent: "Writer"})

      {:ok, view, html} = live(conn, ~p"/agents")
      assert wall_count(html, "claimed_today") == 0

      {:ok, _claimed, _hook} =
        Tasks.claim_next_task([], user, board.id, task.identifier, "Runner")

      # The claim broadcasts on the board's agent topic; the view debounces
      # the reload by 250 ms.
      Process.sleep(400)

      assert wall_count(render(view), "claimed_today") == 1
    end
  end

  describe "dormant agents and rolled-up subagents (W3171)" do
    setup [:register_and_log_in_user]

    test "a dormant agent is not on the page", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      seed_live_agent(column, "LiveBot")
      seed_dormant_agent(column, "GhostBot")

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert idle_names(html) == ["LiveBot"]
      refute html =~ "GhostBot"
    end

    test "/agents shows the parent working when only its subagent holds a claim",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})

      doing
      |> task_fixture(%{created_by_agent: "Writer"})
      |> claim_task_fixture("Claude Opus 5.5 (stride:task-runner)", user)

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert tiles_of(html, "Claude Opus 5.5") =~ "via stride:task-runner"
      assert tiles_of(html, "Claude Opus 5.5 (stride:task-runner)") == ""
      assert wall_count(html, "working") == 1
    end

    test "Two subagents of one parent show as that parent and Working counts both tasks",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})

      [task_fixture(doing), task_fixture(doing)]
      |> Enum.zip(["Claude (a)", "Claude (b)"])
      |> Task.async_stream(fn {task, name} -> claim_task_fixture(task, name, user) end)
      |> Stream.run()

      {:ok, _view, html} = live(conn, ~p"/agents")

      names = html |> all("[data-wall-tile-name]") |> Enum.map(&String.trim/1)
      assert names == ["Claude", "Claude"]
      card = tiles_of(html, "Claude")
      assert card =~ "via a"
      assert card =~ "via b"
      assert wall_count(html, "working") == 2
    end

    test "/agents counts each Doing task, the same as the app counts (W3172)",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})

      doing |> task_fixture() |> claim_task_fixture("Claude (a)", user)
      doing |> task_fixture() |> claim_task_fixture("Claude (b)", user)
      doing |> task_fixture() |> claim_task_fixture("Codex", user)

      {:ok, _view, html} = live(conn, ~p"/agents")

      # Two agents (Claude with its two subagents' tasks, Codex), three claims.
      assert wall_count(html, "working") == 3

      assert wall_count(html, "working") ==
               user |> Scope.for_user() |> Agents.working_count_for_app()
    end

    test "the wall, the app's count and the decisions summary agree on two held tasks (W3172)",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})
      review = column_fixture(board, %{name: "Review"})

      doing |> task_fixture() |> claim_task_fixture("Claude", user)
      doing |> task_fixture() |> claim_task_fixture("Claude", user)
      review |> task_fixture() |> claim_task_fixture("Claude", user)

      # A Doing claim on a board this user cannot see is not theirs to count.
      stranger = user_fixture()
      theirs = stranger |> board_fixture() |> column_fixture(%{name: "Doing"})
      theirs |> task_fixture() |> claim_task_fixture("Claude", stranger)

      {:ok, _view, html} = live(conn, ~p"/agents")
      scope = Scope.for_user(user)

      assert wall_count(html, "working") == 2
      assert Agents.working_count_for_app(scope) == 2
      assert Decisions.agents_working(scope) == 2
    end

    test "/agents counts a live session between tasks with the claims (W3257)",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})

      doing |> task_fixture() |> claim_task_fixture("Claude", user)
      user |> session_token_fixture(board) |> live_session_fixture(%{agent_name: "Codex"})

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert wall_count(html, "working") == 2

      assert wall_count(html, "working") ==
               user |> Scope.for_user() |> Agents.working_count_for_app()
    end

    test "the Idle count holds a parent and its subagent once", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      seed_live_agent(column, "LiveBot")
      seed_live_agent(column, "LiveBot (helper)")
      seed_dormant_agent(column, "GhostBot")

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert wall_count(html, "idle") == 1
      assert wall_count(html, "working") == 0
      assert idle_names(html) == ["LiveBot"]
    end

    test "shows the empty text when every agent is dormant", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      seed_dormant_agent(column, "GhostBot")
      seed_dormant_agent(column, "GhostBot (helper)")

      {:ok, view, _html} = live(conn, ~p"/agents")

      assert has_element?(view, "#wall-empty")
      refute has_element?(view, "[data-wall-idle]")
    end

    test "a select_agent for a dormant agent or a rolled-up subagent is ignored",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      seed_live_agent(column, "LiveBot")
      seed_live_agent(column, "LiveBot (helper)")
      seed_dormant_agent(column, "GhostBot")

      {:ok, view, _html} = live(conn, ~p"/agents")
      # Every seeded task has the same creator, so they share one owner key.
      [%{name: "LiveBot", owner_key: owner}] = :sys.get_state(view.pid).socket.assigns.agents

      for name <- ["GhostBot", "LiveBot (helper)"] do
        html = render_click(view, "select_agent", %{"agent" => name, "owner" => owner})
        refute html =~ "data-live-agent-panel"
      end
    end

    test "selecting a parent only its subagent worked opens its panel with the subagent's task",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})

      task =
        doing
        |> task_fixture(%{created_by_agent: "Writer"})
        |> claim_task_fixture("Claude (stride:task-runner)", user)

      {:ok, view, _html} = live(conn, ~p"/agents")

      html =
        render_click(view, "select_agent", %{
          "agent" => "Claude",
          "owner" => Integer.to_string(user.id)
        })

      assert html =~ "data-live-agent-panel"
      assert has_element?(view, "[data-live-agent-panel]", task.identifier)
    end
  end

  defp seed_live_agent(column, name) do
    recent = DateTime.utc_now() |> DateTime.truncate(:second)

    {:ok, _} =
      column
      |> task_fixture()
      |> Tasks.update_task(%{created_by_agent: name, claimed_at: recent, status: :in_progress})
  end

  defp seed_dormant_agent(column, name) do
    stale =
      DateTime.utc_now()
      |> DateTime.add(-15 * 24 * 60 * 60, :second)
      |> DateTime.truncate(:second)

    {:ok, _} =
      column
      |> task_fixture()
      |> Tasks.update_task(%{created_by_agent: name, claimed_at: stale, status: :in_progress})
  end

  describe "the live agent panel (W3291)" do
    setup [:register_and_log_in_user]

    test "An agent selected with no current task shows Not working on a task",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          status: :completed,
          completed_at: now
        })

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element("[data-wall-idle-agent] button") |> render_click()

      assert has_element?(view, "[data-live-panel-no-task]", "Not working on a task")
      refute has_element?(view, "[data-live-panel-task]")
    end
  end

  describe "the timezone of the counts" do
    setup [:register_and_log_in_user]

    test "a connect-param timezone reaches the Today counts without error",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_working_agent(board, "Claude")

      conn = put_connect_params(conn, %{"timezone" => "America/New_York"})
      {:ok, _view, html} = live(conn, ~p"/agents")

      # The boundary math is covered by the context tests.
      assert wall_count(html, "claimed_today") == 1
    end

    test "an unknown connect-param timezone falls back to UTC without crashing",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_completed_at(board, "Claude", DateTime.utc_now(:second))

      conn = put_connect_params(conn, %{"timezone" => "Not/AZone"})
      {:ok, _view, html} = live(conn, ~p"/agents")

      assert wall_count(html, "completed_today") == 1
    end
  end

  defp seed_working_agent(board, name) do
    doing = column_fixture(board, %{name: "Doing"})
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    {:ok, _} =
      doing
      |> task_fixture()
      |> Tasks.update_task(%{
        created_by_agent: name,
        completed_by_agent: name,
        status: :in_progress,
        claimed_at: now
      })
  end

  # Seeds a single completed task for `name` at a fixed UTC instant so the
  # wall's Completed count has a deterministic completion to count.
  defp seed_completed_at(board, name, %DateTime{} = at) do
    doing = column_fixture(board, %{name: "Doing"})

    {:ok, _} =
      doing
      |> task_fixture()
      |> Tasks.update_task(%{
        created_by_agent: name,
        completed_by_agent: name,
        status: :completed,
        completed_at: at
      })
  end

  describe "target names from the task's goal (W3181)" do
    setup [:register_and_log_in_user]

    setup %{user: user} do
      board = board_fixture(user)
      %{board: board, doing: column_fixture(board, %{name: "Doing"})}
    end

    defp targeted_goal(doing, owner, target_name, goal_title) do
      target = delivery_target_fixture(owner, %{name: target_name})
      goal = task_fixture(doing, %{type: :goal, title: goal_title})
      {:ok, goal} = Tasks.update_task(goal, %{target_id: target.id})
      {target, goal}
    end

    defp agent_task(column, agent, attrs) do
      {:ok, task} =
        column
        |> task_fixture()
        |> Tasks.update_task(
          Map.merge(
            %{
              created_by_agent: agent,
              status: :in_progress,
              claimed_at: DateTime.add(DateTime.utc_now(), -300, :second)
            },
            attrs
          )
        )

      task
    end

    defp target_named(view, agent) do
      view
      |> render()
      |> tiles_of(agent)
      |> all("[data-wall-tile-target]")
      |> List.first()
    end

    test "an archived target is not named after the next refresh",
         %{conn: conn, user: user, doing: doing} do
      {target, goal} = targeted_goal(doing, user, "Launch", "Ship the API")
      agent_task(doing, "Ada", %{parent_id: goal.id})

      {:ok, view, _html} = live(conn, ~p"/agents")
      assert target_named(view, "Ada") =~ "Launch"

      from(t in Kanban.Targets.DeliveryTarget, where: t.id == ^target.id)
      |> Repo.update_all(set: [archived_at: DateTime.utc_now()])

      send(view.pid, :refresh_agents_data)

      assert target_named(view, "Ada") == nil
    end

    test "A goal given a target in another tab shows its name after the next refresh",
         %{conn: conn, user: user, doing: doing} do
      goal = task_fixture(doing, %{type: :goal, title: "Ship the API"})
      agent_task(doing, "Ada", %{parent_id: goal.id})

      {:ok, view, _html} = live(conn, ~p"/agents")
      assert target_named(view, "Ada") == nil

      target = delivery_target_fixture(user, %{name: "Launch"})
      {:ok, _} = Tasks.update_task(goal, %{target_id: target.id})
      send(view.pid, :refresh_agents_data)

      assert target_named(view, "Ada") =~ "Launch"
    end

    test "escapes HTML in the target name",
         %{conn: conn, user: user, doing: doing} do
      {_target, goal} = targeted_goal(doing, user, "<b>Launch</b>", "<i>Goal</i>")
      agent_task(doing, "Ada", %{parent_id: goal.id})

      {:ok, view, _html} = live(conn, ~p"/agents")
      html = render(view)

      assert html =~ "&lt;b&gt;Launch&lt;/b&gt;"
      refute html =~ "<b>Launch</b>"
    end
  end

  describe "board-scoped refresh and crash tolerance (D125)" do
    setup [:register_and_log_in_user]

    # Any map works — handle_info({:agent_event, _payload}) ignores the payload
    # and only schedules a refresh; the topic it arrives on is what matters.
    defp agent_event(board_id) do
      {:agent_event,
       %{kind: :claim, task_id: 0, board_id: board_id, agent_name: "x", at: DateTime.utc_now()}}
    end

    # Polls render/1 until it contains `needle` or the deadline passes. The
    # refresh is debounced (@refresh_debounce_ms = 250) and fires via
    # Process.send_after, so the reload is not synchronous with the broadcast.
    defp render_eventually(view, needle, timeout \\ 2_000) do
      deadline = System.monotonic_time(:millisecond) + timeout
      do_render_eventually(view, needle, deadline)
    end

    defp do_render_eventually(view, needle, deadline) do
      if render(view) =~ needle do
        true
      else
        if System.monotonic_time(:millisecond) >= deadline do
          false
        else
          Process.sleep(50)
          do_render_eventually(view, needle, deadline)
        end
      end
    end

    # Rename a task's agent directly in the DB, bypassing Tasks.update_task so no
    # PubSub broadcast fires. The new name only surfaces on the wall if the
    # LiveView reloads — the exact signal these tests need to attribute a reload
    # to the manual broadcast (and not to a create/update broadcast side effect).
    defp rename_agent_in_db(task_id, new_name) do
      from(t in Kanban.Tasks.Task, where: t.id == ^task_id)
      |> Repo.update_all(set: [created_by_agent: new_name])
    end

    test "a task event on an accessible board refreshes the wall", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      {:ok, _} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Ada"})

      {:ok, marker} =
        column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Marker0"})

      {:ok, view, html} = live(conn, ~p"/agents")
      assert html =~ "Marker0"

      # Rename the marker agent in the DB (no broadcast), then fire a board-scoped
      # agent event on the topic the viewer subscribes to for this accessible
      # board. Only a reload can surface the new name.
      rename_agent_in_db(marker.id, "Marker1")
      Phoenix.PubSub.broadcast(Kanban.PubSub, "agents:#{board.id}", agent_event(board.id))

      assert render_eventually(view, "Marker1")
    end

    test "a session that appears or is swept refreshes the wall (W3255)",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, marker} =
        column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Marker0"})

      {:ok, {token, _plain}} = Kanban.ApiTokens.create_api_token(user, board, %{name: "s"})
      key = :sha256 |> :crypto.hash("live") |> Base.encode16(case: :lower)
      {:ok, view, html} = live(conn, ~p"/agents")
      assert html =~ "Marker0"

      rename_agent_in_db(marker.id, "Marker1")

      {:ok, :inserted, _} =
        Kanban.AgentActivity.Sessions.record_signal(token, %{session_key: key})

      assert render_eventually(view, "Marker1")

      rename_agent_in_db(marker.id, "Marker2")
      later = DateTime.add(DateTime.utc_now(), 2, :hour)
      assert {:ok, 1} = Kanban.AgentActivity.Sessions.sweep_stale(now: later)

      assert render_eventually(view, "Marker2")
    end

    test "a task event on a board the viewer cannot access does NOT reload",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      {:ok, _} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Ada"})

      {:ok, marker} =
        column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Marker0"})

      {:ok, view, html} = live(conn, ~p"/agents")
      assert html =~ "Marker0"

      # Rename the marker agent in the DB (no broadcast — would show up only on a
      # reload), then broadcast the agent event on an unrelated board's topic the
      # viewer never subscribed to. The message never reaches the LiveView, so no
      # reload happens and the rename stays invisible.
      rename_agent_in_db(marker.id, "Marker1")
      other_board = user_fixture() |> board_fixture()

      Phoenix.PubSub.broadcast(
        Kanban.PubSub,
        "agents:#{other_board.id}",
        agent_event(other_board.id)
      )

      # Wait well past the debounce window; an erroneous reload would have landed.
      Process.sleep(400)
      html = render(view)
      assert html =~ "Marker0"
      refute html =~ "Marker1"
    end

    test "/agents keeps the last good data when the load raises a database error",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      {:ok, _} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Ada"})

      {:ok, view, html} = live(conn, ~p"/agents")
      assert html =~ "Ada"

      # Make the LiveView's next load raise a Postgrex.Error — a stand-in for the
      # production statement timeout on a large history that caused the crash →
      # "Something went wrong" → remount → reload loop. The LiveView shares this
      # test's sandbox transaction (shared mode), and a temporary table named
      # tasks shadows the real one inside it, so the load's task fetch fails on
      # a missing column. The sandbox rollback drops the table; it takes no lock
      # on the real tasks table, so no other test waits on it. (A failing query
      # alone does not do it: the sandbox recovers from it, so no later query
      # fails.)
      Repo.query!("CREATE TEMPORARY TABLE tasks (shadow integer)")

      {_, log} =
        ExUnit.CaptureLog.with_log(fn ->
          Phoenix.PubSub.broadcast(Kanban.PubSub, "agents:#{board.id}", agent_event(board.id))
          Process.sleep(400)
        end)

      assert log =~ "load failed, keeping last-good data"

      # The load path rescued the DB error: the LiveView is still alive and still
      # shows the last-good wall instead of crashing.
      assert Process.alive?(view.pid)
      html = render(view)
      assert html =~ "Ada"
      assert html =~ "Agent data could not be refreshed just now."
    end

    # A reassign moves only not-started, unclaimed children, so it changes
    # nothing the wall shows, and it broadcasts :task_updated,
    # which is not an agent event. An open /agents therefore stays as it was
    # (no crash, no controls) and refreshes on the next board-scoped agent event.
    test "A reassign on the target page leaves an open /agents alive without controls, and it refreshes on the next agent event",
         %{conn: conn, user: user} do
      %{goal: goal, board: board, doing: doing, ready: ready, target: target} =
        at_risk_goal_with_children(user)

      member = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, member, :modify, user)
      ready_child = task_fixture(ready, %{parent_id: goal.id})

      {:ok, marker} =
        doing |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Marker0"})

      {:ok, agents_view, html} = live(conn, ~p"/agents")
      assert html =~ "Marker0"

      {:ok, target_view, _html} = live(conn, ~p"/targets/#{target}")
      target_view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      assert target_view
             |> form("#reassign-form", %{"assigned_to_id" => to_string(member.id)})
             |> render_submit() =~ "Reassigned"

      assert Repo.get!(Kanban.Tasks.Task, ready_child.id).assigned_to_id == member.id

      assert Process.alive?(agents_view.pid)
      refute has_element?(agents_view, "[data-reassign-trigger]")
      refute has_element?(agents_view, "[data-undo-affordance]")

      rename_agent_in_db(marker.id, "Marker1")
      Phoenix.PubSub.broadcast(Kanban.PubSub, "agents:#{board.id}", agent_event(board.id))

      assert render_eventually(agents_view, "Marker1")
    end
  end

  describe "without the delivery tier or the interventions (W3183)" do
    setup [:register_and_log_in_user]

    test "/agents renders no delivery-health band or at-risk explainer",
         %{conn: conn, user: user} do
      %{goal: goal} = at_risk_goal_with_children(user)

      {:ok, view, html} = live(conn, ~p"/agents")

      # The stalled agent on the at-risk goal is still on the wall.
      assert has_element?(view, "[data-wall-cards]", "Ada")
      refute html =~ "data-agents-delivery-tier"
      refute html =~ "data-delivery-health-band"
      refute html =~ "data-target-risk-explainer"
      refute html =~ "Delivery health"
      refute html =~ "Soonest target date"
      refute has_element?(view, ~s([data-reassign-trigger="#{goal.id}"]))
    end

    test "/agents renders no Reassign, Reprioritize or Undo for a stalled goal",
         %{conn: conn, user: user} do
      %{goal: goal} = at_risk_goal_with_children(user)

      {:ok, view, _html} = live(conn, ~p"/agents")

      refute has_element?(view, "[data-reassign-trigger]")
      refute has_element?(view, "[data-reprioritize-trigger]")
      refute has_element?(view, "[data-undo-affordance]")
      refute has_element?(view, "#reassign-goal-modal")
      refute has_element?(view, "#reprioritize-goal-modal")
      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == nil
    end

    test "/agents with no targets in the workspace renders the wall",
         %{conn: conn, user: user} do
      column = user |> board_fixture() |> column_fixture()
      {:ok, _} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Ada"})

      {:ok, view, _html} = live(conn, ~p"/agents")

      assert has_element?(view, "[data-wall-cards]", "Ada")
      refute has_element?(view, "[data-agents-delivery-tier]")
    end

    # Pull the Rug: the stalled goal and its work vanish under an open page.
    test "a stalled goal deleted while /agents is open drops its work on the next refresh",
         %{conn: conn, user: user} do
      %{goal: goal, board: board} = at_risk_goal_with_children(user)
      child = Repo.get_by!(Kanban.Tasks.Task, parent_id: goal.id)

      {:ok, view, _html} = live(conn, ~p"/agents")
      assert has_element?(view, "[data-wall-cards]", "Ada")

      # Deleting the goal's last child deletes the goal too.
      {:ok, _} = Tasks.delete_task(child, user)
      refute Repo.get(Kanban.Tasks.Task, goal.id)
      Phoenix.PubSub.broadcast(Kanban.PubSub, "agents:#{board.id}", agent_event(board.id))

      assert eventually_gone?(view, "[data-wall-cards]", "Ada")
      assert Process.alive?(view.pid)
      refute has_element?(view, "[data-reassign-trigger]")
    end

    test "an intervention event from a tab opened before the change is ignored",
         %{conn: conn, user: user} do
      %{goal: goal, board: board, ready: ready} = at_risk_goal_with_children(user)
      member = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, member, :modify, user)
      ready_child = task_fixture(ready, %{parent_id: goal.id})

      {:ok, view, _html} = live(conn, ~p"/agents")

      render_hook(view, "open_reassign", %{"goal-id" => to_string(goal.id)})

      render_hook(view, "confirm_reassign", %{
        "goal-id" => to_string(goal.id),
        "assigned_to_id" => to_string(member.id)
      })

      render_hook(view, "undo_intervention", %{})

      assert Process.alive?(view.pid)
      refute has_element?(view, "#reassign-goal-modal")
      assert has_element?(view, "[data-wall-cards]", "Ada")
      # Nothing was written: the child is still unassigned.
      assert Repo.get!(Kanban.Tasks.Task, ready_child.id).assigned_to_id == nil
    end
  end

  # Builds an at-risk target with a stalled agent on a fresh goal, plus Backlog
  # and Ready columns for not-started children, all owned by `owner`. Returns the
  # goal and the columns so a test can attach children in specific states.
  # Polls until `selector` no longer contains `text`, past the debounced
  # refresh; false if it is still there after `attempts` tries.
  defp eventually_gone?(view, selector, text, attempts \\ 40)
  defp eventually_gone?(view, selector, text, 0), do: not has_element?(view, selector, text)

  defp eventually_gone?(view, selector, text, attempts) do
    if has_element?(view, selector, text) do
      Process.sleep(50)
      eventually_gone?(view, selector, text, attempts - 1)
    else
      true
    end
  end

  defp at_risk_goal_with_children(owner), do: at_risk_goal(owner, owner)

  # Like at_risk_goal_with_children/1 but with the board and the delivery target
  # owned by (possibly) different users, so a test can exercise the board-owner
  # vs target-owner branches of can_intervene?/2 independently.
  defp at_risk_goal(board_owner, target_owner) do
    board = board_fixture(board_owner)
    doing = column_fixture(board, %{name: "Doing"})
    backlog = column_fixture(board, %{name: "Backlog"})
    ready = column_fixture(board, %{name: "Ready"})

    target =
      delivery_target_fixture(target_owner, %{name: "Launch", target_date: soon_target_date()})

    backdate_target_inserted(target, ~N[2020-01-01 00:00:00])
    goal = task_fixture(doing, %{type: :goal, title: "Ship the API"})
    {:ok, goal} = Tasks.update_task(goal, %{target_id: target.id})

    # A stalled (stuck) agent on the goal makes it surface in the at-risk explainer.
    {:ok, _} =
      doing
      |> task_fixture()
      |> Tasks.update_task(%{
        created_by_agent: "Ada",
        parent_id: goal.id,
        status: :in_progress,
        claimed_at: DateTime.add(DateTime.utc_now(), -90 * 60, :second)
      })

    %{goal: goal, board: board, doing: doing, backlog: backlog, ready: ready, target: target}
  end

  describe "API-created task attribution (D137)" do
    setup [:register_and_log_in_user]

    test "a task created via the API with only a top-level agent_name shows that agent on /agents",
         %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)
      column_fixture(board)

      # Token with no agent_model — before D137 this create was unattributable
      # and the page did not show the agent.
      {:ok, {_token_struct, plain_token}} =
        Kanban.ApiTokens.create_api_token(user, board, %{"name" => "Plain Token"})

      api_conn =
        Phoenix.ConnTest.build_conn()
        |> put_req_header("accept", "application/json")
        |> put_req_header("authorization", "Bearer #{plain_token}")
        |> post(~p"/api/tasks", task: %{"title" => "Agent made this"}, agent_name: "API Agent")

      assert json_response(api_conn, 201)

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert idle_names(html) == ["API Agent"]
    end
  end

  describe "claimer attribution (W3170)" do
    setup [:register_and_log_in_user]

    setup %{user: user} do
      board = board_fixture(user)

      %{
        board: board,
        ready: column_fixture(board, %{name: "Ready"}),
        doing: column_fixture(board, %{name: "Doing"})
      }
    end

    defp working?(view, name), do: view |> render() |> tiles_of(name) =~ ~s(data-column="doing")
    defp idle?(view, name), do: name in (view |> render() |> idle_names())
    defp holds?(view, name, task), do: view |> render() |> tiles_of(name) =~ task.identifier

    test "/agents shows the claiming agent as working on another agent's task", ctx do
      task =
        ctx.doing
        |> task_fixture(%{created_by_agent: "Writer"})
        |> claim_task_fixture("Runner", ctx.user)

      {:ok, view, _html} = live(ctx.conn, ~p"/agents")

      assert working?(view, "Runner")
      assert holds?(view, "Runner", task)
      assert idle?(view, "Writer")
      refute holds?(view, "Writer", task)
    end

    test "/agents shows an agent working on a task last updated long ago", ctx do
      task = ctx.doing |> task_fixture() |> claim_task_fixture("Runner", ctx.user)
      old = NaiveDateTime.utc_now() |> NaiveDateTime.add(-10, :day)

      from(t in Tasks.Task, where: t.id == ^task.id)
      |> Repo.update_all(set: [updated_at: old])

      {:ok, view, _html} = live(ctx.conn, ~p"/agents")

      assert working?(view, "Runner")
      assert holds?(view, "Runner", task)
    end

    test "the counts hold the claimer, not the creator, as working and stuck", ctx do
      stale = DateTime.utc_now() |> DateTime.add(-90, :minute) |> DateTime.truncate(:second)

      ctx.doing
      |> task_fixture(%{created_by_agent: "Writer"})
      |> claim_task_fixture("Runner", ctx.user, %{claimed_at: stale, last_signal_at: stale})

      {:ok, view, html} = live(ctx.conn, ~p"/agents")

      assert wall_count(html, "working") == 1
      assert wall_count(html, "idle") == 1
      assert wall_count(html, "stuck") == 1
      assert working?(view, "Runner")
      assert idle?(view, "Writer")
    end

    test "a claim made after the page loaded moves the task to the claimer live", ctx do
      task = task_fixture(ctx.ready, %{created_by_agent: "Writer"})

      {:ok, view, _html} = live(ctx.conn, ~p"/agents")
      refute holds?(view, "Runner", task)

      {:ok, _claimed, _hook} =
        Tasks.claim_next_task([], ctx.user, ctx.board.id, task.identifier, "Runner")

      # The claim broadcasts on the board's agent topic; the view debounces
      # the reload by 250 ms.
      Process.sleep(400)

      assert working?(view, "Runner")
      assert holds?(view, "Runner", task)
      refute holds?(view, "Writer", task)
    end

    test "The wall after an unclaim no longer shows the task as held", ctx do
      task = ctx.doing |> task_fixture() |> claim_task_fixture("Runner", ctx.user)

      {:ok, view, _html} = live(ctx.conn, ~p"/agents")
      assert holds?(view, "Runner", task)

      {:ok, _} = task |> Repo.reload!() |> Tasks.unclaim_task(ctx.user)
      send(view.pid, :refresh_agents_data)

      refute holds?(view, "Runner", task)
      refute working?(view, "Runner")
    end
  end

  # A target_date far enough ahead that, paired with a long-ago inserted_at,
  # the elapsed calendar share outruns the (zero) work share -> :at_risk.
  defp soon_target_date, do: Date.add(Date.utc_today(), 20)

  defp backdate_target_inserted(%{id: id}, %NaiveDateTime{} = at) do
    from(t in Kanban.Targets.DeliveryTarget, where: t.id == ^id)
    |> Repo.update_all(set: [inserted_at: at])
  end

  describe "sessions between tasks (W3259)" do
    setup [:register_and_log_in_user]

    defp session_count(html), do: html |> all("[data-wall-session]") |> length()

    # Polls render/1 until `check` holds or the deadline passes; the refresh is
    # debounced 250 ms behind the broadcast.
    defp eventually(view, check, timeout \\ 2_000) do
      deadline = System.monotonic_time(:millisecond) + timeout
      do_eventually(view, check, deadline)
    end

    defp do_eventually(view, check, deadline) do
      html = render(view)

      cond do
        check.(html) ->
          true

        System.monotonic_time(:millisecond) >= deadline ->
          false

        true ->
          Process.sleep(50)
          do_eventually(view, check, deadline)
      end
    end

    test "AgentsLive refreshes when a session signal inserts a row", %{conn: conn, user: user} do
      board = board_fixture(user)
      token = session_token_fixture(user, board)

      {:ok, view, html} = live(conn, ~p"/agents")
      # Who Else Is Watching: a second viewer of the same page.
      {:ok, other_view, _} = live(conn, ~p"/agents")
      assert session_count(html) == 0

      live_session_fixture(token, %{agent_name: "Codex", activity: "after_review"})

      for v <- [view, other_view] do
        assert eventually(v, &(session_count(&1) == 1 and wall_count(&1, "working") == 1))
        assert v |> render() |> tiles_of("Codex") =~ "After review"
      end
    end

    test "AgentsLive renders the between-tasks strings in every locale",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      token = session_token_fixture(user, board)
      live_session_fixture(token, %{agent_name: "Codex", activity: "after_goal"})
      live_session_fixture(token, %{agent_name: "Review", activity: "after_review"})

      expected = %{
        "en" => {"Between tasks", "After goal", "After review", "last signal"},
        "de" => {"Zwischen Aufgaben", "Nach dem Ziel", "Nach dem Review", "letztes Signal"},
        "es" => {"Entre tareas", "Tras el objetivo", "Tras la revisión", "última señal"},
        "fr" => {"Entre deux tâches", "objectif", "Après la relecture", "dernier signal"},
        "ja" => {"タスク間", "ゴール後", "レビュー後", "最終シグナル"},
        "pt" => {"Entre tarefas", "Após a meta", "Após a revisão", "último sinal"},
        "zh" => {"任务间隙", "目标后", "审核后", "最后信号"}
      }

      for {locale, {between, after_goal, after_review, last_signal}} <- expected do
        {:ok, view, _html} =
          conn
          |> Plug.Test.init_test_session(%{"locale" => locale})
          |> live(~p"/agents")

        html = render(view)
        goal_card = tiles_of(html, "Codex")
        review_card = tiles_of(html, "Review")

        assert goal_card =~ between, locale
        assert goal_card =~ after_goal, locale
        assert goal_card =~ last_signal, locale
        assert review_card =~ after_review, locale
      end
    end

    test "AgentsLive shows a read-only member the between-tasks card",
         %{conn: conn, user: user} do
      owner = user_fixture()
      board = board_fixture(owner)
      {:ok, _} = Boards.add_user_to_board(board, user, :read_only, owner)
      owner |> session_token_fixture(board) |> live_session_fixture(%{agent_name: "Codex"})

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert tiles_of(html, "Codex") =~ "data-wall-session"
      assert wall_count(html, "working") == 1
    end

    test "escapes a session's agent name", %{conn: conn, user: user} do
      board = board_fixture(user)

      user
      |> session_token_fixture(board)
      |> live_session_fixture(%{agent_name: "<b>Codex</b>"})

      {:ok, _view, html} = live(conn, ~p"/agents")

      refute html =~ "<b>Codex</b>"
      assert html =~ "&lt;b&gt;Codex&lt;/b&gt;"
    end
  end

  describe "step chips on the wall (W3271)" do
    setup [:register_and_log_in_user]

    setup %{user: user} do
      board = ai_optimized_board_fixture(user)
      ready = board |> Kanban.Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
      task = task_fixture(ready)
      {:ok, claimed, _hook} = Tasks.claim_next_task([], user, board.id, task.identifier, "Ada")

      %{board: board, task: claimed}
    end

    # The claim id is a field of the claim's result only, so read it before
    # the task is read again with its column.
    defp report_step(user, claimed, step) do
      task = claimed |> Repo.reload!() |> Repo.preload(:column)

      params = %{
        "claim_id" => claimed.claim_id,
        "agent_name" => "Ada",
        "events" => [%{"step" => step, "state" => "started"}]
      }

      {:ok, _} = user |> Scope.for_user() |> AgentActivity.record_events(task, params)
    end

    test "AgentsLive chip carries an accessible name with step and time",
         %{conn: conn, user: user, task: task} do
      report_step(user, task, "explorer")
      {:ok, view, _html} = live(conn, ~p"/agents")

      assert has_element?(
               view,
               "[data-agent-step-chip][aria-label^='#{task.identifier}: Exploring, ']"
             )
    end

    test "two viewers of one board both refresh", %{conn: conn, user: user, task: task} do
      {:ok, first, _html} = live(conn, ~p"/agents")
      {:ok, second, _html} = live(conn, ~p"/agents")

      report_step(user, task, "implementation")

      assert render_eventually(first, "Implementing")
      assert render_eventually(second, "Implementing")
    end
  end

  describe "hook outcomes on the wall (W3279)" do
    setup [:register_and_log_in_user]

    # A hook report is a heartbeat only in a later second than the claim, and
    # Failed is the signal light with a heartbeat but the marker without one
    # (W3296). The claim is backdated so a report always lands in a later
    # second: without it, which of the two showed depended on the clock.
    defp claim_ready(user, board, agent_name) do
      ready = board |> Kanban.Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
      task = task_fixture(ready)

      {:ok, claimed, _hook} =
        Tasks.claim_next_task([], user, board.id, task.identifier, agent_name)

      backdate_claim!(claimed, claimed_minutes_ago: 2, signal_minutes_ago: 1)
      claimed
    end

    @failed_light "[data-signal-light][data-signal='failed']"

    # The claim id is a field of the claim's result only, so read it before
    # the task is read again with its column.
    defp report_hook(user, claimed, agent_name, event) do
      task = claimed |> Repo.reload!() |> Repo.preload(:column)

      params = %{
        "claim_id" => claimed.claim_id,
        "agent_name" => agent_name,
        "events" => [Map.merge(%{"step" => "after_doing", "attempt" => 1}, event)]
      }

      {:ok, _} = user |> Scope.for_user() |> AgentActivity.record_events(task, params)
    end

    @failed %{"state" => "failed", "failed_command" => "mix credo --strict"}

    test "AgentsLive shows the outcome to a read-only board member",
         %{conn: conn, user: user} do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)
      {:ok, _} = Boards.add_user_to_board(board, user, :read_only, owner)
      claimed = claim_ready(owner, board, "Ada")
      report_hook(owner, claimed, "Ada", @failed)

      {:ok, view, _html} = live(conn, ~p"/agents")

      assert has_element?(view, "[data-agent-hook-command]", "mix credo --strict")
      assert has_element?(view, @failed_light)
    end

    test "AgentsLive shows the agents of a board the viewer is added to while it is open",
         %{conn: conn, user: user} do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)
      claim_ready(owner, board, "Ada")
      {:ok, view, _html} = live(conn, ~p"/agents")
      assert tiles_of(render(view), "Ada") == ""

      {:ok, _} = Boards.add_user_to_board(board, user, :read_only, owner)

      assert render_eventually(view, "Ada")
      assert tiles_of(render(view), "Ada") != ""
    end

    test "AgentsLive updates the tile when an outcome arrives during a refresh",
         %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)
      claimed = claim_ready(user, board, "Ada")

      {:ok, first, html} = live(conn, ~p"/agents")
      {:ok, second, _html} = live(conn, ~p"/agents")
      refute html =~ "data-agent-hook-outcome"

      report_hook(user, claimed, "Ada", %{"state" => "started"})
      assert render_eventually(first, "after_doing #1 running")

      report_hook(user, claimed, "Ada", %{
        "state" => "failed",
        "failed_command" => "mix test",
        "reason_code" => "timed_out"
      })

      assert render_eventually(first, "after_doing #1 timed out:")
      assert render_eventually(second, "after_doing #1 timed out:")
      assert has_element?(first, @failed_light)

      report_hook(user, claimed, "Ada", %{"state" => "started", "attempt" => 2})
      assert render_eventually(first, "after_doing #2 running")
      assert has_element?(first, "[data-signal-light][data-signal='active']")
      refute has_element?(first, @failed_light)
    end

    test "AgentsLive renders the outcome labels in every shipped locale",
         %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)
      claimed = claim_ready(user, board, "Ada")
      report_hook(user, claimed, "Ada", @failed)

      expected = %{
        "en" => "after_doing #1 failed:",
        "de" => "after_doing #1 fehlgeschlagen:",
        "es" => "after_doing #1 falló:",
        "fr" => "after_doing #1 a échoué :",
        "ja" => "after_doing #1 失敗：",
        "pt" => "after_doing #1 falhou:",
        "zh" => "after_doing #1 失败："
      }

      for {locale, label} <- expected do
        {:ok, view, _html} =
          conn
          |> Plug.Test.init_test_session(%{"locale" => locale})
          |> live(~p"/agents")

        assert has_element?(view, "[data-agent-hook-outcome-label]", label), locale
        assert has_element?(view, "[data-agent-hook-command]", "mix credo --strict"), locale
      end
    end
  end
end
