defmodule KanbanWeb.AgentsLiveTest do
  @moduledoc """
  Integration tests for `KanbanWeb.AgentsLive` — the workspace-level
  Agents view at `/agents`.
  """
  use KanbanWeb.ConnCase

  import Ecto.Query, only: [from: 2]
  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Agents
  alias Kanban.Boards
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.AgentWorkflow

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

      assert has_element?(view, "[data-agents-header] #agents-filter-form select[name=board_id]")
      assert html =~ "All boards"
      assert html =~ board.name

      # W3180: the time-range menu left the page.
      refute has_element?(view, "select[name=time_range]")
      refute has_element?(view, "#agents-filter-days")
      refute html =~ "All time"
    end

    test "selecting a board narrows the roster to that board's agents",
         %{conn: conn, user: user} do
      board_a = board_fixture(user)
      board_a |> column_fixture() |> agent_on("Alpha")
      board_b = board_fixture(user)
      board_b |> column_fixture() |> agent_on("Bravo")

      {:ok, view, html} = live(conn, ~p"/agents")
      assert html =~ "Alpha"
      assert html =~ "Bravo"
      # Each board's task was created today, so the tile counts both.
      assert marked_value(html, ~s(data-agents-header-kv="created-today")) == "2"

      filtered =
        view |> form("#agents-filter-form", %{"board_id" => board_a.id}) |> render_change()

      assert filtered =~ "Alpha"
      refute filtered =~ "Bravo"
      # Today's tiles narrow to the selected board too.
      assert marked_value(filtered, ~s(data-agents-header-kv="created-today")) == "1"

      # Selecting "All boards" (value "") restores the full cross-board view.
      restored = view |> form("#agents-filter-form", %{"board_id" => ""}) |> render_change()
      assert restored =~ "Alpha"
      assert restored =~ "Bravo"
      assert marked_value(restored, ~s(data-agents-header-kv="created-today")) == "2"
    end

    # W3180: an old bookmark carrying ?time_range= still loads and the parameter
    # is ignored — the roster is the default (All time) roster.
    test "/agents with a time_range parameter loads and shows the default roster",
         %{conn: conn, user: user} do
      column = user |> board_fixture() |> column_fixture()
      agent_on(column, "Recent")
      {:ok, stale} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Stale"})
      backdate_updated_at(stale, ~N[2020-01-01 00:00:00])

      {:ok, view, html} = live(conn, ~p"/agents?time_range=today")

      assert html =~ "Recent"
      assert html =~ "Stale"
      assert has_element?(view, ~s([data-agent-roster-card][data-agent-name="Stale"]))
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

    test "authenticated user gets 200 and the page renders header + roster + feed markers",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, _task} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          status: :in_progress
        })

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert html =~ "data-agents-header"
      assert html =~ "data-agent-roster-card"
      assert html =~ "data-agent-feed"
      assert html =~ "Workspace"
      assert html =~ "Agents"
    end

    test "renders the empty-state copy when no agents and no events exist",
         %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/agents")

      assert html =~ "data-agents-roster-empty"
      assert html =~ "data-agent-feed-empty"
    end

    test "uses :agents as the active side-nav item", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      assert render(view) =~ "Agents"
    end
  end

  describe "roster ordering" do
    setup [:register_and_log_in_user]

    test "renders the most recently active agent first in the roster",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      recent = DateTime.utc_now() |> DateTime.truncate(:second)
      older = DateTime.add(recent, -3600, :second)

      # "Zoe" is alphabetically last but most recently active, so the roster
      # must render her card above "Adam".
      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Adam", claimed_at: older})

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Zoe", claimed_at: recent})

      {:ok, _view, html} = live(conn, ~p"/agents")

      roster = roster_html(html)
      assert {zoe, _} = :binary.match(roster, "Zoe")
      assert {adam, _} = :binary.match(roster, "Adam")
      assert zoe < adam
    end
  end

  describe "column-aware roster status" do
    setup [:register_and_log_in_user]

    test "shows the current-task pill for Doing work and waiting-for-review for Review-only work",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})
      review = column_fixture(board, %{name: "Review"})

      {:ok, doing_task} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Worker", status: :in_progress})

      {:ok, review_task} =
        review
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Reviewer", status: :in_progress})

      {:ok, _view, html} = live(conn, ~p"/agents")
      roster = roster_html(html)

      # The Doing agent surfaces its task as the active-work pill.
      assert roster =~ doing_task.identifier
      # The Review-only agent is shown as waiting for review, with no pill for
      # its parked review task.
      assert roster =~ "Waiting for review"
      refute roster =~ review_task.identifier
    end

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

      assert has_element?(view, ~s([data-agent-name="Archiver"] [data-agent-status="idle"]))
      refute has_element?(view, ~s([data-agent-name="Archiver"] [data-agent-current-task]))
      refute roster_html(html) =~ archived.identifier
      assert fleet_count(html, "working") == 0
      assert fleet_count(html, "stuck") == 0
      assert fleet_count(html, "idle") == 1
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

      assert has_element?(view, ~s([data-agent-name="Mixed"] [data-agent-status="working"]))

      pill = view |> element(~s([data-agent-name="Mixed"] [data-agent-current-task])) |> render()
      assert pill =~ live_task.identifier
      refute pill =~ archived.identifier
      assert fleet_count(html, "working") == 1
      assert fleet_count(html, "stuck") == 0
    end

    test "an archived completed task still counts toward the agent's completed counts",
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

      {:ok, view, _html} = live(conn, ~p"/agents")

      stats =
        view |> element(~s([data-agent-name="Finisher"] [data-agent-stats-grid])) |> render()

      # Today, then 7d: both count the archived completed task.
      assert [["1"], ["1"] | _] =
               Regex.scan(~r/<dd[^>]*>\s*(\d+)\s*<\/dd>/, stats, capture: :all_but_first)
    end
  end

  defp agent_doing_task(column, attrs) do
    {:ok, task} =
      column |> task_fixture() |> Tasks.update_task(Map.merge(%{status: :in_progress}, attrs))

    task
  end

  defp archive_task!(task) do
    task |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second)) |> Repo.update!()
  end

  # Slices the rendered page down to the roster region (between the roster
  # container marker and the activity feed) so ordering assertions are not
  # confused by agent names that also appear in the feed.
  defp roster_html(html) do
    [_, rest] = String.split(html, "data-agents-roster", parts: 2)
    [roster, _] = String.split(rest, "data-agent-feed", parts: 2)
    roster
  end

  # Pulls the integer count rendered in the fleet-health rollup chip for a
  # given status marker (working/waiting/stuck/idle).
  defp fleet_count(html, marker) do
    case Regex.run(
           ~r/data-agents-fleet-health-stat="#{marker}".*?<dd[^>]*>\s*(\d+)\s*<\/dd>/s,
           html
         ) do
      [_, n] -> String.to_integer(n)
      _ -> nil
    end
  end

  describe "unauthenticated access" do
    test "redirects to the log-in page when the user is not signed in", %{conn: conn} do
      assert {:error, {:redirect, %{to: redirect_to}}} = live(conn, ~p"/agents")
      assert redirect_to =~ "/users/log-in"
    end
  end

  describe "filter-tab interaction" do
    setup [:register_and_log_in_user]

    test "clicking a filter tab updates the rendered events without a full reload",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      # A claim event for Claude
      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          claimed_at: now,
          status: :in_progress
        })

      # A completion event for Codex
      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Codex",
          completed_by_agent: "Codex",
          completed_at: now,
          status: :completed
        })

      {:ok, view, _html} = live(conn, ~p"/agents")

      all_html = render(view)
      assert all_html =~ ~s(data-agent-feed-kind="claim")
      assert all_html =~ ~s(data-agent-feed-kind="complete")

      claims_html =
        view
        |> element(~s([data-agent-feed-tab="claims"]))
        |> render_click()

      assert claims_html =~ ~s(data-agent-feed-kind="claim")
      refute claims_html =~ ~s(data-agent-feed-kind="complete")

      completions_html =
        view
        |> element(~s([data-agent-feed-tab="completions"]))
        |> render_click()

      assert completions_html =~ ~s(data-agent-feed-kind="complete")
      refute completions_html =~ ~s(data-agent-feed-kind="claim")
    end

    test "clicking the All tab after narrowing restores every event kind",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Claude", claimed_at: now, status: :in_progress})

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          completed_by_agent: "Codex",
          completed_at: now,
          status: :completed
        })

      {:ok, view, _html} = live(conn, ~p"/agents")

      view |> element(~s([data-agent-feed-tab="claims"])) |> render_click()

      all_html =
        view
        |> element(~s([data-agent-feed-tab="all"]))
        |> render_click()

      assert all_html =~ ~s(data-agent-feed-kind="claim")
      assert all_html =~ ~s(data-agent-feed-kind="complete")
    end

    test "an unrecognized filter value falls back to showing all events",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)

      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Claude", claimed_at: now, status: :in_progress})

      {:ok, view, _html} = live(conn, ~p"/agents")

      # A value none of the explicit tab clauses match exercises the
      # parse_filter/1 catch-all, which defaults to :all.
      html = render_click(view, "filter_events", %{"filter" => "bogus-filter"})

      assert html =~ ~s(data-agent-feed-kind="claim")
    end

    test "filtering to reviewed renders the empty-state copy when no review events exist",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Claude", status: :in_progress})

      {:ok, view, _html} = live(conn, ~p"/agents")

      reviewed_html =
        view
        |> element(~s([data-agent-feed-tab="reviewed"]))
        |> render_click()

      assert reviewed_html =~ "data-agent-feed-empty"
    end

    test "filtering to reviewed shows only review events",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      # A claim event (should be hidden under the Reviewed filter)
      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Claude", claimed_at: now, status: :in_progress})

      # A review event (should be the only one shown)
      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          completed_by_agent: "Codex",
          completed_at: now,
          reviewed_at: now,
          status: :completed
        })

      {:ok, view, _html} = live(conn, ~p"/agents")

      reviewed_html =
        view
        |> element(~s([data-agent-feed-tab="reviewed"]))
        |> render_click()

      assert reviewed_html =~ ~s(data-agent-feed-kind="review")
      refute reviewed_html =~ ~s(data-agent-feed-kind="claim")
    end
  end

  describe "agent selection" do
    setup [:register_and_log_in_user]

    test "selecting an agent filters the feed to only that agent's events",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      # A claim by Claude and a completion by Codex.
      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Claude", claimed_at: now, status: :in_progress})

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          completed_by_agent: "Codex",
          completed_at: now,
          status: :completed
        })

      {:ok, view, _html} = live(conn, ~p"/agents")

      all_html = render(view)
      assert all_html =~ ~s(data-agent-feed-kind="claim")
      assert all_html =~ ~s(data-agent-feed-kind="complete")

      claude_html =
        view
        |> element(~s([data-agent-roster-card][data-agent-name="Claude"]))
        |> render_click()

      # Claude's claim survives; Codex's completion is filtered out.
      assert claude_html =~ ~s(data-agent-feed-kind="claim")
      refute claude_html =~ ~s(data-agent-feed-kind="complete")
      assert claude_html =~ "data-agent-filter-indicator"
    end

    test "the kind filter and the agent filter compose",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      # Claude is actively working (a claim) and also has a completion.
      {:ok, _claude_claim} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Claude", claimed_at: now, status: :in_progress})

      {:ok, claude_done} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          completed_by_agent: "Claude",
          completed_at: now,
          status: :completed
        })

      # Codex only has a completion.
      {:ok, codex_done} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          completed_by_agent: "Codex",
          completed_at: now,
          status: :completed
        })

      {:ok, view, _html} = live(conn, ~p"/agents")

      view
      |> element(~s([data-agent-roster-card][data-agent-name="Claude"]))
      |> render_click()

      view
      |> element(~s([data-agent-feed-tab="completions"]))
      |> render_click()

      # Only Claude's completion remains: the kind filter drops the claim and
      # the agent filter drops Codex's completion. Scope the identifier checks to
      # the feed — short identifiers collide with random substrings in the full
      # page (CSRF token, data-URIs), making a whole-page match flaky.
      composed_html = view |> element(~s([data-agent-feed])) |> render()
      assert composed_html =~ claude_done.identifier
      refute composed_html =~ codex_done.identifier
      refute composed_html =~ ~s(data-agent-feed-kind="claim")
    end

    test "same-named agents under different humans are separate, independently selectable rows (W1244)",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      alice = user_fixture(%{email: "alice-w1244@example.com"})
      bob = user_fixture(%{email: "bob-w1244@example.com"})

      {:ok, alice_done} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          completed_by_agent: "Claude",
          completed_by_id: alice.id,
          completed_at: now,
          status: :completed
        })

      {:ok, bob_done} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          completed_by_agent: "Claude",
          completed_by_id: bob.id,
          completed_at: now,
          status: :completed
        })

      {:ok, view, html} = live(conn, ~p"/agents")

      # Two distinct "Claude" rows, keyed by their human owner.
      assert html =~ ~s(data-agent-name="Claude")
      assert html =~ ~s(data-agent-key="#{alice.id}")
      assert html =~ ~s(data-agent-key="#{bob.id}")

      # Selecting Alice's Claude filters the feed to only her completion.
      alice_html =
        view
        |> element(~s([data-agent-roster-card][data-agent-key="#{alice.id}"]))
        |> render_click()

      assert alice_html =~ "data-agent-filter-indicator"
      assert alice_html =~ ~s(data-selected-agent="Claude")

      # Scope the identifier assertions to the feed section. Short identifiers
      # (e.g. "W2") collide with random substrings elsewhere in the full page
      # (CSRF token, SVG data-URIs, generated ids), making a whole-page match
      # flaky; the feed is where the filtered events actually render.
      feed_html = view |> element(~s([data-agent-feed])) |> render()
      assert feed_html =~ alice_done.identifier
      refute feed_html =~ bob_done.identifier
    end

    test "clicking the already-selected agent toggles the filter off",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Claude", claimed_at: now, status: :in_progress})

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          completed_by_agent: "Codex",
          completed_at: now,
          status: :completed
        })

      {:ok, view, _html} = live(conn, ~p"/agents")

      selector = ~s([data-agent-roster-card][data-agent-name="Claude"])

      narrowed_html = view |> element(selector) |> render_click()
      refute narrowed_html =~ ~s(data-agent-feed-kind="complete")

      restored_html = view |> element(selector) |> render_click()
      assert restored_html =~ ~s(data-agent-feed-kind="claim")
      assert restored_html =~ ~s(data-agent-feed-kind="complete")
      refute restored_html =~ "data-agent-filter-indicator"
    end

    test "clear_agent_filter resets the selection and restores the full feed",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Claude", claimed_at: now, status: :in_progress})

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          completed_by_agent: "Codex",
          completed_at: now,
          status: :completed
        })

      {:ok, view, _html} = live(conn, ~p"/agents")

      narrowed_html =
        view
        |> element(~s([data-agent-roster-card][data-agent-name="Claude"]))
        |> render_click()

      assert narrowed_html =~ "data-agent-filter-indicator"
      refute narrowed_html =~ ~s(data-agent-feed-kind="complete")

      cleared_html =
        view
        |> element(~s([data-clear-agent-filter]))
        |> render_click()

      refute cleared_html =~ "data-agent-filter-indicator"
      assert cleared_html =~ ~s(data-agent-feed-kind="claim")
      assert cleared_html =~ ~s(data-agent-feed-kind="complete")
    end

    test "the selected agent survives a real-time refresh",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Claude", claimed_at: now, status: :in_progress})

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          completed_by_agent: "Codex",
          completed_at: now,
          status: :completed
        })

      {:ok, view, _html} = live(conn, ~p"/agents")

      view
      |> element(~s([data-agent-roster-card][data-agent-name="Claude"]))
      |> render_click()

      # Drive the debounced reload path directly; the selection lives in the
      # socket assigns and must be re-applied by load_agents_data/1.
      send(view.pid, :refresh_agents_data)

      refreshed_html = render(view)
      assert refreshed_html =~ "data-agent-filter-indicator"
      assert refreshed_html =~ ~s(data-agent-feed-kind="claim")
      refute refreshed_html =~ ~s(data-agent-feed-kind="complete")
    end

    test "end-to-end: clicking a card shows the labeled indicator; Clear restores the feed",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Claude", claimed_at: now, status: :in_progress})

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          completed_by_agent: "Codex",
          completed_at: now,
          status: :completed
        })

      {:ok, view, html} = live(conn, ~p"/agents")

      # No agent selected yet: the indicator is absent and both kinds show.
      refute html =~ "data-agent-filter-indicator"
      assert html =~ ~s(data-agent-feed-kind="claim")
      assert html =~ ~s(data-agent-feed-kind="complete")

      # Click the Claude card: feed narrows and a discoverable, labeled
      # indicator appears (name + visible "Clear" affordance).
      filtered_html =
        view
        |> element(~s([data-agent-roster-card][data-agent-name="Claude"]))
        |> render_click()

      assert filtered_html =~ "data-agent-filter-indicator"
      assert filtered_html =~ "Filtering by Claude"
      assert filtered_html =~ "data-clear-agent-filter"
      assert filtered_html =~ "Clear"
      assert filtered_html =~ ~s(data-agent-feed-kind="claim")
      refute filtered_html =~ ~s(data-agent-feed-kind="complete")

      # Activate Clear: indicator disappears and the full feed returns.
      restored_html =
        view
        |> element(~s([data-clear-agent-filter]))
        |> render_click()

      refute restored_html =~ "data-agent-filter-indicator"
      assert restored_html =~ ~s(data-agent-feed-kind="claim")
      assert restored_html =~ ~s(data-agent-feed-kind="complete")
    end
  end

  describe "real-time updates via PubSub" do
    setup [:register_and_log_in_user]

    test "renders the live indicator", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/agents")
      assert html =~ "data-agents-live-indicator"
      assert html =~ "live"
    end

    test "completing a task in another process updates the rendered feed without reload",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, view, _html} = live(conn, ~p"/agents")

      initial = render(view)
      refute initial =~ "data-agent-feed-kind=\"complete\""

      {:ok, _} =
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

      assert updated =~ ~s(data-agent-feed-kind="complete")
    end

    test "completing via the real complete_task path updates the feed without reload (D86)",
         %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      ready = Enum.find(columns, &(&1.name == "Ready"))

      {:ok, task} =
        Tasks.create_task(ready, %{
          "title" => "Live completion task",
          "status" => "open",
          "human_task" => false,
          "created_by_id" => user.id,
          "needs_review" => false
        })

      {:ok, claimed, _hook} =
        AgentWorkflow.claim_next_task([], user, board.id, task.identifier, "Codex")

      {:ok, view, _html} = live(conn, ~p"/agents")
      refute render(view) =~ ~s(data-agent-feed-kind="complete")

      {:ok, _final, _hooks} =
        AgentWorkflow.complete_task(
          claimed,
          user,
          %{
            "completion_summary" => "Did the work",
            "actual_complexity" => "small",
            "actual_files_changed" => "lib/foo.ex",
            "time_spent_minutes" => 30
          },
          "Codex"
        )

      # The LiveView debounces refreshes by 250ms, so wait briefly then re-render.
      Process.sleep(400)

      assert render(view) =~ ~s(data-agent-feed-kind="complete")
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
      assert render(view) =~ "data-agent-feed"
    end

    test "presence count reflects in the live indicator", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/agents")
      assert html =~ ~r/\d+\s*connected/
    end

    test "the fleet-health rollup refreshes on a broadcast", %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})

      {:ok, view, html} = live(conn, ~p"/agents")
      assert fleet_count(html, "stuck") == 0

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

      assert fleet_count(render(view), "stuck") == 1
    end

    test "two-pane layout renders with mobile stack + md side-by-side responsive classes", %{
      conn: conn
    } do
      {:ok, _view, html} = live(conn, ~p"/agents")

      # Outer wrapper: flex-col on mobile, flex-row at md+.
      assert html =~ "flex-col md:flex-row"

      # Roster: full width on mobile (flows + scrolls with the page), independent
      # scroll restored only at md+ (no mobile max-height clamp).
      assert html =~ "w-full md:w-[380px]"
      assert html =~ "md:flex-shrink-0 md:overflow-y-auto"
      refute html =~ "max-h-[40vh]"

      # Detail panel: flex-1 fills remaining space at md+.
      assert html =~ "flex-1 min-w-0"

      # No inline width: 380px or flex: 1 style attributes remain.
      refute html =~ "width: 380px"
      refute html =~ "flex: 1; min-width: 0;"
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

    test "mobile scroll: roster and feed own-scroll only at md+", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/agents")

      # Roster scrolls with the page on mobile; independent scroll only at md+.
      assert html =~ "md:flex-shrink-0 md:overflow-y-auto"
      # Activity feed list scrolls with the page on mobile; own-scroll only at md+.
      assert html =~ "md:overflow-y-auto"
      # The unconditional mobile scroll traps are gone.
      refute html =~ "max-h-[40vh]"
    end

    test "desktop two-pane classes still present", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/agents")

      assert html =~ "md:flex-row"
      assert html =~ "md:w-[380px]"
      assert html =~ "flex-1 min-w-0"
    end
  end

  describe "fleet-health rollup" do
    setup [:register_and_log_in_user]

    test "renders the rollup with the four status counts", %{conn: conn, user: user} do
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

      assert html =~ "data-agents-fleet-health"
      assert fleet_count(html, "working") == 1
      assert fleet_count(html, "waiting") == 0
      assert fleet_count(html, "stuck") == 0
      assert fleet_count(html, "idle") == 0
    end

    test "emphasizes stuck and idle with soft-background pills", %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})
      done = column_fixture(board, %{name: "Done"})

      stale =
        DateTime.utc_now() |> DateTime.add(-90 * 60, :second) |> DateTime.truncate(:second)

      recent = DateTime.utc_now() |> DateTime.truncate(:second)

      # stalled working agent -> counted as stuck
      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Stalled",
          status: :in_progress,
          claimed_at: stale
        })

      # idle agent (only a done task)
      {:ok, _} =
        done
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Idler",
          completed_by_agent: "Idler",
          status: :completed,
          completed_at: recent
        })

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert fleet_count(html, "stuck") == 1
      assert fleet_count(html, "idle") == 1
      # emphasis pills use the soft-background design tokens, not hardcoded colors
      assert html =~ "var(--st-blocked-soft)"
      assert html =~ "var(--stride-orange-soft)"
    end

    test "shows all zeros when there are no agents", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/agents")

      assert html =~ "data-agents-fleet-health"
      assert fleet_count(html, "working") == 0
      assert fleet_count(html, "waiting") == 0
      assert fleet_count(html, "stuck") == 0
      assert fleet_count(html, "idle") == 0
    end

    test "renders working/waiting/idle as a partition and stuck as a separated overlay",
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

      # The partition, divider, and overlay structure is present.
      assert html =~ "data-agents-fleet-health-partition"
      assert html =~ "data-agents-fleet-health-divider"
      assert html =~ "data-agents-fleet-health-overlay"
      assert html =~ "of which"

      # working + waiting + idle partition the 2 live agents; stuck (1) overlaps
      # one of them rather than adding a fourth bucket.
      assert fleet_count(html, "working") + fleet_count(html, "waiting") +
               fleet_count(html, "idle") == 2

      assert fleet_count(html, "stuck") == 1

      # Stuck renders inside the overlay (after the partition), not among the
      # partition chips.
      {working_pos, _} = :binary.match(html, ~s(data-agents-fleet-health-stat="working"))
      {overlay_pos, _} = :binary.match(html, "data-agents-fleet-health-overlay")
      {stuck_pos, _} = :binary.match(html, ~s(data-agents-fleet-health-stat="stuck"))
      assert working_pos < overlay_pos
      assert overlay_pos < stuck_pos
    end
  end

  # W3180: the page answers what the agents are doing now. The delivery
  # trends band, the success rate, the cycle-time card and the time-range menu
  # left it; the header keeps today's four tiles.
  describe "header without the delivery trends band (W3180)" do
    setup [:register_and_log_in_user]

    test "/agents renders no delivery trends band or success rate",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      seed_completed_at(board, "Claude", now)

      {:ok, view, html} = live(conn, ~p"/agents")

      refute has_element?(view, "[data-agents-pm-trends]")
      refute has_element?(view, ~s([data-agents-header-kv="cycle-time"]))
      refute html =~ "agents-trends-band"
      refute html =~ "Delivery trends"
      refute html =~ "Success rate"
      refute html =~ "Cycle time"
      # The tiles the page keeps still render.
      assert has_element?(view, ~s([data-agents-header-kv="completed-today"]))
    end

    test "/agents renders today's tiles with today's counts", %{conn: conn, user: user} do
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

      for marker <- ~w(created-today claimed-today completed-today approved-today) do
        assert marked_value(html, ~s(data-agents-header-kv="#{marker}")) == "1",
               "expected the #{marker} tile to count today's task"
      end
    end

    test "A live claim refreshes today's tiles on an open /agents", %{conn: conn, user: user} do
      board = board_fixture(user)
      ready = column_fixture(board, %{name: "Ready"})
      _doing = column_fixture(board, %{name: "Doing"})
      task = task_fixture(ready, %{created_by_agent: "Writer"})

      {:ok, view, html} = live(conn, ~p"/agents")
      assert marked_value(html, ~s(data-agents-header-kv="claimed-today")) == "0"

      {:ok, _claimed, _hook} =
        Tasks.claim_next_task([], user, board.id, task.identifier, "Runner")

      # The claim broadcasts on the board's agent topic; the view debounces
      # the reload by 250 ms.
      Process.sleep(400)

      assert marked_value(render(view), ~s(data-agents-header-kv="claimed-today")) == "1"
    end
  end

  describe "dormant agents and rolled-up subagents (W3171)" do
    setup [:register_and_log_in_user]

    test "a dormant agent is not on the page, and there is no Dormant group",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      seed_live_agent(column, "LiveBot")
      seed_dormant_agent(column, "GhostBot")

      {:ok, view, html} = live(conn, ~p"/agents")
      roster = roster_html(html)

      assert has_element?(view, ~s([data-agent-roster-card][data-agent-name="LiveBot"]))
      refute has_element?(view, ~s([data-agent-roster-card][data-agent-name="GhostBot"]))
      refute roster =~ "GhostBot"
      refute roster =~ "data-agents-dormant-group"
      refute roster =~ "data-agents-dormant-toggle"
      refute roster =~ "Dormant ("
    end

    test "/agents shows the parent working when only its subagent holds a claim",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})

      doing
      |> task_fixture(%{created_by_agent: "Writer"})
      |> claim_task_fixture("Claude Opus 5.5 (stride:task-runner)", user)

      {:ok, view, html} = live(conn, ~p"/agents")
      parent = ~s([data-agent-roster-card][data-agent-name="Claude Opus 5.5"])

      assert has_element?(view, parent)
      assert has_element?(view, parent <> " [data-agent-via]", "via stride:task-runner")
      refute has_element?(view, ~s{[data-agent-name="Claude Opus 5.5 (stride:task-runner)"]})
      assert fleet_count(html, "working") == 1
    end

    test "Two subagents of one parent claiming at once count once each under the parent",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})

      [task_fixture(doing), task_fixture(doing)]
      |> Enum.zip(["Claude (a)", "Claude (b)"])
      |> Task.async_stream(fn {task, name} -> claim_task_fixture(task, name, user) end)
      |> Stream.run()

      {:ok, view, html} = live(conn, ~p"/agents")

      assert view |> element("[data-agent-roster-card]") |> has_element?()
      refute has_element?(view, ~s{[data-agent-name="Claude (a)"]})
      assert has_element?(view, ~s([data-agent-name="Claude"] [data-agent-via]), "via a, b")
      assert fleet_count(html, "working") == 1
    end

    test "/agents header count equals the roster's working agents (W3172)",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})

      doing |> task_fixture() |> claim_task_fixture("Claude (a)", user)
      doing |> task_fixture() |> claim_task_fixture("Claude (b)", user)
      doing |> task_fixture() |> claim_task_fixture("Codex", user)

      {:ok, view, html} = live(conn, ~p"/agents")

      working_cards =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(~s([data-agent-roster-card] [data-agent-status="working"]))
        |> Enum.count()

      assert working_cards == 2
      assert fleet_count(html, "working") == working_cards

      assert fleet_count(html, "working") ==
               user |> Scope.for_user() |> Agents.working_count_for_app()
    end

    test "fleet health counts a parent and its subagent once", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      seed_live_agent(column, "LiveBot")
      seed_live_agent(column, "LiveBot (helper)")
      seed_dormant_agent(column, "GhostBot")

      {:ok, view, html} = live(conn, ~p"/agents")

      assert fleet_count(html, "idle") == 1
      assert fleet_count(html, "working") == 0
      assert has_element?(view, ~s([data-agent-name="LiveBot"] [data-agent-via]), "via helper")
    end

    test "shows the empty line when every agent is dormant", %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      seed_dormant_agent(column, "GhostBot")
      seed_dormant_agent(column, "GhostBot (helper)")

      {:ok, view, _html} = live(conn, ~p"/agents")

      assert has_element?(view, "[data-agents-roster-empty]")
      refute has_element?(view, "[data-agent-roster-card]")
    end

    test "a select_agent for a dormant agent or a rolled-up subagent is ignored",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      seed_live_agent(column, "LiveBot")
      seed_live_agent(column, "LiveBot (helper)")
      seed_dormant_agent(column, "GhostBot")

      {:ok, view, html} = live(conn, ~p"/agents")
      # Every seeded task has the same creator, so they share one owner key.
      [_, owner] = Regex.run(~r/phx-value-owner="([^"]*)"/, html)

      for name <- ["GhostBot", "LiveBot (helper)"] do
        html = render_click(view, "select_agent", %{"agent" => name, "owner" => owner})
        refute html =~ "data-agent-detail-panel"
        refute html =~ "data-agent-filter-indicator"
      end
    end

    test "selecting a parent only its subagent worked opens its detail and keeps the subagent's events",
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

      assert html =~ "data-agent-detail-panel"
      assert has_element?(view, "[data-agent-filter-indicator]")
      assert has_element?(view, "[data-agent-detail]", task.identifier)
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

  describe "agent detail drill-down" do
    setup [:register_and_log_in_user]

    @roster_card_for ~s([data-agent-roster-card][data-agent-name="Claude"])

    test "selecting an agent opens the populated detail panel", %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_working_agent(board, "Claude")

      {:ok, view, html} = live(conn, ~p"/agents")
      refute html =~ "data-agent-detail-panel"

      selected = view |> element(@roster_card_for) |> render_click()

      assert selected =~ "data-agent-detail-panel"
      assert selected =~ "data-agent-detail-name"
      assert selected =~ "Current work"
    end

    test "clearing the filter closes the detail panel", %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_working_agent(board, "Claude")

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(@roster_card_for) |> render_click()
      assert render(view) =~ "data-agent-detail-panel"

      cleared = view |> element(~s([data-clear-agent-filter])) |> render_click()
      refute cleared =~ "data-agent-detail-panel"
    end

    test "selecting the same agent again closes the panel", %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_working_agent(board, "Claude")

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(@roster_card_for) |> render_click()
      assert render(view) =~ "data-agent-detail-panel"

      toggled_off = view |> element(@roster_card_for) |> render_click()
      refute toggled_off =~ "data-agent-detail-panel"
    end

    test "an unrecognized detail-section toggle payload is ignored", %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_working_agent(board, "Claude")

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(@roster_card_for) |> render_click()
      assert render(view) =~ "Current work"

      # A client-forged section key outside the allow-list must not mutate the
      # expanded-sections state (or crash) — the panel renders unchanged.
      html = render_click(view, "toggle_detail_section", %{"section" => "forged"})

      assert html =~ "data-agent-detail-panel"
      assert html =~ "Current work"
    end

    test "the detail panel refreshes on a broadcast while an agent is selected",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      seed_working_agent(board, "Claude")

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(@roster_card_for) |> render_click()

      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, new_task} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          status: :completed,
          completed_at: now
        })

      # The just-created completion is not in the panel until the debounced
      # refresh re-runs load_agents_data.
      refute detail_html(render(view)) =~ new_task.identifier

      send(view.pid, :refresh_agents_data)

      # After the refresh it surfaces inside the detail panel region (not just the feed).
      assert detail_html(render(view)) =~ new_task.identifier
    end

    test "shows No active task for a selected agent without a Doing task",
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
      selected = view |> element(@roster_card_for) |> render_click()

      assert selected =~ "data-agent-detail-panel"
      assert selected =~ "No active task"
    end

    test "clicking a category toggle collapses then expands that category",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_working_agent(board, "Claude")

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(@roster_card_for) |> render_click()

      # Recent activity is expanded by default, so its event rows render.
      assert detail_html(render(view)) =~ "data-agent-detail-event"

      collapsed =
        view
        |> element(~s([data-agent-detail-section-toggle="activity"]))
        |> render_click()

      # Collapsing hides only the activity body; the panel and other sections stay.
      refute detail_html(collapsed) =~ "data-agent-detail-event"
      assert detail_html(collapsed) =~ "data-agent-detail-panel"
      assert detail_html(collapsed) =~ "Current work"

      expanded =
        view
        |> element(~s([data-agent-detail-section-toggle="activity"]))
        |> render_click()

      assert detail_html(expanded) =~ "data-agent-detail-event"
    end

    test "collapsing one category leaves the others expanded",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_working_agent(board, "Claude")

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(@roster_card_for) |> render_click()

      view
      |> element(~s([data-agent-detail-section-toggle="activity"]))
      |> render_click()

      # The toggled category reflects the collapsed state...
      activity_toggle =
        view |> element(~s([data-agent-detail-section-toggle="activity"])) |> render()

      assert activity_toggle =~ ~s(aria-expanded="false")
      assert activity_toggle =~ "hero-chevron-right"

      # ...while an untouched category stays expanded.
      current_toggle =
        view |> element(~s([data-agent-detail-section-toggle="current"])) |> render()

      assert current_toggle =~ ~s(aria-expanded="true")
      assert current_toggle =~ "hero-chevron-down"
    end
  end

  describe "activity feed timezone and date grouping" do
    setup [:register_and_log_in_user]

    test "the feed groups events under date-header rows", %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_working_agent(board, "Claude")

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert html =~ "data-agent-feed-date-header"
    end

    test "a connect-param timezone threads into the header counters without error",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_working_agent(board, "Claude")

      conn = put_connect_params(conn, %{"timezone" => "America/New_York"})
      {:ok, _view, html} = live(conn, ~p"/agents")

      # The header renders its today counters under the supplied zone (the
      # boundary math is covered by the context tests).
      assert html =~ "Approved today"
    end

    test "a connect-param timezone renders feed times in that zone",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_claim_at(board, "Claude", ~U[2026-06-20 18:30:00Z])

      conn = put_connect_params(conn, %{"timezone" => "America/New_York"})
      {:ok, _view, html} = live(conn, ~p"/agents")

      # 18:30 UTC is 2:30 PM in America/New_York (EDT, UTC-4), on the en
      # 12-hour clock, with the full local time and zone as the title.
      assert html =~ ">2:30 PM</time>"
      assert html =~ ~s(title="June 20, 2026 at 2:30 PM EDT")
      assert html =~ ~s(datetime="2026-06-20T18:30:00Z")
      # The UTC wall-clock time is not shown as the row's visible time.
      refute html =~ ">6:30 PM</time>"
    end

    test "an unknown connect-param timezone falls back to UTC without crashing",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_claim_at(board, "Claude", ~U[2026-06-20 18:30:00Z])

      conn = put_connect_params(conn, %{"timezone" => "Not/AZone"})
      {:ok, _view, html} = live(conn, ~p"/agents")

      assert html =~ "data-agent-feed"
      assert html =~ ">6:30 PM</time>"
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

  # Seeds a single in-progress task claimed by `name` at a fixed UTC instant, so
  # the activity feed surfaces a claim event with a deterministic timestamp the
  # timezone tests can convert and assert against.
  defp seed_claim_at(board, name, %DateTime{} = at) do
    doing = column_fixture(board, %{name: "Doing"})

    {:ok, _} =
      doing
      |> task_fixture()
      |> Tasks.update_task(%{
        created_by_agent: name,
        status: :in_progress,
        claimed_at: at
      })
  end

  # Seeds a single completed task for `name` at a fixed UTC instant so the
  # header's "Completed today" stat has a deterministic completion to count.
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

  # Reads the trimmed text of the first `<dd>` that follows a given marker
  # attribute in the rendered HTML — used to pull a single stat's value out of a
  # marked card without a full HTML parser.
  defp marked_value(html, marker_attr) do
    [_, after_marker] = String.split(html, marker_attr, parts: 2)
    [_, after_dd_open] = String.split(after_marker, "<dd", parts: 2)
    [_, dd_inner] = String.split(after_dd_open, ">", parts: 2)

    dd_inner
    |> String.split("</dd>", parts: 2)
    |> hd()
    |> String.trim()
  end

  # Slices the rendered page down to the detail-panel region (between the panel
  # wrapper and the activity feed) so assertions are not confused by content
  # that also appears in the feed.
  defp detail_html(html) do
    case String.split(html, "data-agent-detail", parts: 2) do
      [_, rest] -> rest |> String.split("data-agent-feed", parts: 2) |> hd()
      _ -> ""
    end
  end

  describe "delivery health band" do
    setup [:register_and_log_in_user]

    test "renders the band populated from the scoped delivery rollup", %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})
      target_date = soon_target_date()
      target = delivery_target_fixture(user, %{target_date: target_date})

      goal = task_fixture(doing, %{type: :goal})
      {:ok, _} = Tasks.update_task(goal, %{target_id: target.id})

      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Ada",
          parent_id: goal.id,
          status: :in_progress
        })

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert html =~ "data-delivery-health-band"
      # A freshly-created target with incomplete work reads :on_track.
      assert band_count(html, "on-track") == 1
      assert html =~ Calendar.strftime(target_date, "%b %-d, %Y")

      # The band sits at the top of the page — above the roster.
      band_pos = :binary.match(html, "data-delivery-health-band") |> elem(0)
      roster_pos = :binary.match(html, "data-agents-roster") |> elem(0)
      assert band_pos < roster_pos
    end

    test "mounts without raising on a large task history (D122 regression)",
         %{conn: conn, user: user} do
      # D122: at production row counts the old unbounded DeliveryRollup fetch
      # (entire board-scoped history) exceeded the DB statement timeout and
      # crashed this mount. With the relevance-bounded fetch, a large body of
      # non-target work is never scanned into the rollup, so the page loads.
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})
      target = delivery_target_fixture(user, %{target_date: soon_target_date()})
      goal = task_fixture(doing, %{type: :goal})
      {:ok, _} = Tasks.update_task(goal, %{target_id: target.id})

      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Bridged",
          parent_id: goal.id,
          status: :in_progress
        })

      # A large volume of orphan work the old fetch would have scanned.
      for n <- 1..80 do
        {:ok, _} =
          doing
          |> task_fixture()
          |> Tasks.update_task(%{created_by_agent: "Orphan#{n}", status: :in_progress})
      end

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert html =~ "data-delivery-health-band"
      assert html =~ "Bridged"
      # The delivery rollup counts the one on-track target, unaffected by the
      # 80 orphan tasks that are no longer fetched into it.
      assert band_count(html, "on-track") == 1
    end

    test "renders the empty state when the user has no targets", %{conn: conn, user: user} do
      board = board_fixture(user)
      board |> column_fixture() |> then(&task_fixture(&1))

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert html =~ "data-delivery-health-band"
      assert html =~ "data-delivery-health-empty"
      assert html =~ "No delivery targets yet."
    end

    test "excludes targets on boards the user cannot access", %{conn: conn, user: user} do
      # The signed-in user's own on-track target.
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})
      target = delivery_target_fixture(user, %{target_date: soon_target_date()})
      goal = task_fixture(doing, %{type: :goal})
      {:ok, _} = Tasks.update_task(goal, %{target_id: target.id})

      # A foreign user's target on an inaccessible board.
      other = user_fixture()
      other_doing = other |> board_fixture() |> column_fixture(%{name: "Doing"})
      foreign = delivery_target_fixture(other, %{target_date: ~D[2026-07-10]})
      foreign_goal = task_fixture(other_doing, %{type: :goal})
      {:ok, _} = Tasks.update_task(foreign_goal, %{target_id: foreign.id})

      {:ok, _view, html} = live(conn, ~p"/agents")

      # Only the user's own target is counted; the foreign one is excluded.
      assert band_count(html, "on-track") == 1
      refute html =~ "Jul 10, 2026"
    end
  end

  # The <dd> count for a delivery-health bucket marker, as an integer.
  defp band_count(html, marker) do
    [_, count] =
      Regex.run(
        ~r/data-delivery-health-stat="#{marker}".*?<dd[^>]*>\s*(\d+)\s*<\/dd>/s,
        html
      )

    String.to_integer(count)
  end

  describe "at-risk target explainer" do
    setup [:register_and_log_in_user]

    test "names the stalled agent and its at-risk target", %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})

      # An at-risk target (created long ago, due soon) with a stuck agent.
      target = delivery_target_fixture(user, %{name: "Launch", target_date: soon_target_date()})
      backdate_target_inserted(target, ~N[2020-01-01 00:00:00])
      goal = task_fixture(doing, %{type: :goal, title: "Ship the API"})
      {:ok, _} = Tasks.update_task(goal, %{target_id: target.id})

      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Ada",
          parent_id: goal.id,
          status: :in_progress,
          claimed_at: DateTime.add(DateTime.utc_now(), -90 * 60, :second)
        })

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert html =~ "data-target-risk-explainer"
      assert html =~ ~s(data-target-risk-card="#{target.id}")
      assert html =~ "Launch"
      assert html =~ "Ship the API"
      assert html =~ ~s(data-target-risk-agent="Ada")
      assert html =~ "Stuck"
    end

    test "renders nothing when no target is at risk with stalled work",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})
      # An on-track target with a healthy agent — no at-risk explainer.
      target = delivery_target_fixture(user)
      goal = task_fixture(doing, %{type: :goal})
      {:ok, _} = Tasks.update_task(goal, %{target_id: target.id})

      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Ada", parent_id: goal.id, status: :in_progress})

      {:ok, _view, html} = live(conn, ~p"/agents")

      refute html =~ "data-target-risk-explainer"
    end

    # W3164: a dependent whose stored estimate is past its target date, waiting
    # on a predecessor with open work and a stored estimate of its own.
    defp predecessor_late(user, predecessor_owner \\ nil) do
      dependent =
        open_target(user, %{name: "Launch", target_date: soon_target_date()}, 90)

      predecessor = open_target(predecessor_owner || user, %{name: "Platform"}, 60)
      target_dependency_fixture(dependent, predecessor)
      dependent
    end

    # A target of `owner` with an open goal on `owner`'s own board and a stored
    # estimate `days` from today.
    defp open_target(owner, attrs, days) do
      column = owner |> board_fixture() |> column_fixture(%{name: "Doing"})
      target = delivery_target_fixture(owner, attrs)
      goal = task_fixture(column, %{type: :goal})
      {:ok, _} = Tasks.update_task(goal, %{target_id: target.id})
      task_fixture(column, %{parent_id: goal.id})
      Kanban.ForecastsFixtures.target_forecast_fixture(target, Date.add(Date.utc_today(), days))
      target
    end

    test "lists the predecessor-late reason behind the flag",
         %{conn: conn, user: user} do
      :ok = Kanban.FeatureFlags.enable_for_user(:target_dependencies, user)
      dependent = predecessor_late(user)

      {:ok, view, _html} = live(conn, ~p"/agents")

      assert has_element?(
               view,
               "[data-target-risk-predecessor='#{dependent.id}']",
               "It waits on Platform"
             )
    end

    test "never names a predecessor the viewer cannot see", %{conn: conn, user: user} do
      :ok = Kanban.FeatureFlags.enable_for_user(:target_dependencies, user)
      dependent = predecessor_late(user, user_fixture())

      {:ok, view, html} = live(conn, ~p"/agents")

      assert has_element?(
               view,
               "[data-target-risk-predecessor='#{dependent.id}']",
               "It waits on another target"
             )

      refute html =~ "Platform"
    end

    test "gives no predecessor-late reason with the flag off", %{conn: conn, user: user} do
      :ok = Kanban.FeatureFlags.disable_for_user(:target_dependencies, user)
      dependent = predecessor_late(user)

      {:ok, view, _html} = live(conn, ~p"/agents")

      assert has_element?(view, "[data-target-risk-slip='#{dependent.id}']")
      refute has_element?(view, "[data-target-risk-predecessor]")
    end
  end

  describe "live roster ordering (W3182)" do
    setup [:register_and_log_in_user]

    defp seed_agent_task(column, name, attrs) do
      {:ok, task} =
        column
        |> task_fixture()
        |> Tasks.update_task(Map.merge(%{created_by_agent: name}, attrs))

      task
    end

    defp ago(seconds),
      do: DateTime.utc_now() |> DateTime.add(-seconds, :second) |> DateTime.truncate(:second)

    defp roster_order(roster, names) do
      names
      |> Enum.map(fn name ->
        {pos, _} = :binary.match(roster, name)
        {pos, name}
      end)
      |> Enum.sort()
      |> Enum.map(&elem(&1, 1))
    end

    test "/agents renders the roster in the live ordering", %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})
      review = column_fixture(board, %{name: "Review"})
      backlog = column_fixture(board, %{name: "Backlog"})

      seed_agent_task(backlog, "Idlebot", %{completed_at: ago(30), status: :completed})
      seed_agent_task(review, "Waitbot", %{status: :in_progress, claimed_at: ago(20)})
      seed_agent_task(doing, "Shortbot", %{status: :in_progress, claimed_at: ago(300)})
      seed_agent_task(doing, "Longbot", %{status: :in_progress, claimed_at: ago(3000)})
      seed_agent_task(doing, "Stuckbot", %{status: :in_progress, claimed_at: ago(7200)})

      {:ok, _view, html} = live(conn, ~p"/agents")
      names = ["Idlebot", "Waitbot", "Shortbot", "Longbot", "Stuckbot"]

      assert roster_order(roster_html(html), names) ==
               ["Stuckbot", "Longbot", "Shortbot", "Waitbot", "Idlebot"]
    end

    test "/agents re-orders the roster after a live claim", %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})
      backlog = column_fixture(board, %{name: "Backlog"})

      seed_agent_task(backlog, "Recentbot", %{completed_at: ago(60), status: :completed})
      seed_agent_task(backlog, "Claimerbot", %{completed_at: ago(3600), status: :completed})

      {:ok, view, html} = live(conn, ~p"/agents")
      names = ["Recentbot", "Claimerbot"]
      assert roster_order(roster_html(html), names) == ["Recentbot", "Claimerbot"]

      # Claimed before Recentbot's last activity, so recency alone would keep
      # Recentbot first: only the live ordering moves the working Claimerbot up.
      seed_agent_task(doing, "Claimerbot", %{status: :in_progress, claimed_at: ago(120)})

      # The LiveView debounces refreshes by 250ms.
      Process.sleep(400)

      assert roster_order(roster_html(render(view)), names) == ["Claimerbot", "Recentbot"]
    end

    test "/agents no longer floats an agent on an at-risk target and still annotates its card",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})

      # At-risk target (created long ago, due soon) whose agent claimed its task
      # only a minute ago, so the live ordering puts it after the agent that has
      # been on its task longer.
      at_risk = delivery_target_fixture(user, %{name: "Launch", target_date: soon_target_date()})
      backdate_target_inserted(at_risk, ~N[2020-01-01 00:00:00])
      risky_goal = task_fixture(doing, %{type: :goal, title: "Ship the API"})
      {:ok, _} = Tasks.update_task(risky_goal, %{target_id: at_risk.id})

      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Risky",
          parent_id: risky_goal.id,
          status: :in_progress,
          claimed_at: DateTime.add(DateTime.utc_now(), -60, :second)
        })

      # On-track target with an agent on its task for longer.
      on_track = delivery_target_fixture(user, %{name: "Steady"})
      calm_goal = task_fixture(doing, %{type: :goal})
      {:ok, _} = Tasks.update_task(calm_goal, %{target_id: on_track.id})

      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Calm",
          parent_id: calm_goal.id,
          status: :in_progress,
          claimed_at: DateTime.add(DateTime.utc_now(), -1800, :second)
        })

      {:ok, _view, html} = live(conn, ~p"/agents")
      roster = roster_html(html)

      # Being on an at-risk target no longer moves an agent: Calm, longer on
      # its task, stays above Risky.
      assert {risky_pos, _} = :binary.match(roster, "Risky")
      assert {calm_pos, _} = :binary.match(roster, "Calm")
      assert calm_pos < risky_pos

      # Risky's card carries the target + goal annotation.
      assert roster =~ "data-agent-target-annotation"
      assert roster =~ "Launch"
      assert roster =~ "Ship the API"
    end

    test "an agent with no target renders without the annotation",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      {:ok, _} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Lonely"})

      {:ok, _view, html} = live(conn, ~p"/agents")
      roster = roster_html(html)

      assert roster =~ "Lonely"
      refute roster =~ "data-agent-target-annotation"
    end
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

    defp card_annotation(view, agent) do
      selector =
        ~s([data-agent-roster-card][data-agent-name="#{agent}"] [data-agent-target-annotation])

      case has_element?(view, selector) do
        true ->
          view |> element(selector) |> render() |> LazyHTML.from_fragment() |> LazyHTML.text()

        false ->
          nil
      end
    end

    defp feed_tethers(view) do
      view
      |> render()
      |> LazyHTML.from_document()
      |> LazyHTML.query("[data-agent-feed-tether]")
      |> Enum.map(&LazyHTML.text/1)
    end

    test "/agents roster card names the target of its current task's goal, as its feed row does",
         %{conn: conn, user: user, doing: doing} do
      {_target, goal} = targeted_goal(doing, user, "Launch", "Ship the API")
      agent_task(doing, "Ada", %{parent_id: goal.id})

      {:ok, view, _html} = live(conn, ~p"/agents")

      annotation = card_annotation(view, "Ada")
      assert annotation =~ "Launch"
      assert annotation =~ "Ship the API"

      # Every row of the task (its creation and its claim) names the same pair.
      assert [_ | _] = tethers = feed_tethers(view)
      assert Enum.all?(tethers, &(&1 =~ "Launch" and &1 =~ "Ship the API"))
      refute render(view) =~ "data-agent-feed-tether-status"
      refute render(view) =~ "data-agent-target-status"
    end

    test "an idle agent, a task with no goal and a goal with no target show no target line",
         %{conn: conn, user: user, doing: doing} do
      {_target, goal} = targeted_goal(doing, user, "Launch", "Ship the API")
      done = column_fixture(doing |> Repo.preload(:board) |> Map.fetch!(:board), %{name: "Done"})

      agent_task(done, "Idle", %{
        parent_id: goal.id,
        status: :completed,
        completed_by_agent: "Idle",
        completed_at: DateTime.utc_now(:second)
      })

      agent_task(doing, "Loose", %{})
      untargeted = task_fixture(doing, %{type: :goal, title: "No target"})
      agent_task(doing, "Drifter", %{parent_id: untargeted.id})

      {:ok, view, _html} = live(conn, ~p"/agents")

      for agent <- ~w(Idle Loose Drifter) do
        assert has_element?(view, ~s([data-agent-roster-card][data-agent-name="#{agent}"]))
        assert card_annotation(view, agent) == nil
      end
    end

    # The card, meanwhile, names only its current task's goal's target.
    test "/agents feed rows of one agent across two goals name each goal's target",
         %{conn: conn, user: user, doing: doing} do
      {_launch, api_goal} = targeted_goal(doing, user, "Launch", "Ship the API")
      {_polish, ui_goal} = targeted_goal(doing, user, "Polish", "Refine the UI")

      agent_task(doing, "Ada", %{
        parent_id: api_goal.id,
        claimed_at: DateTime.add(DateTime.utc_now(), -600, :second)
      })

      agent_task(doing, "Ada", %{
        parent_id: ui_goal.id,
        claimed_at: DateTime.add(DateTime.utc_now(), -60, :second)
      })

      {:ok, view, _html} = live(conn, ~p"/agents")

      tethers = feed_tethers(view)
      assert Enum.any?(tethers, &(&1 =~ "Launch" and &1 =~ "Ship the API"))
      assert Enum.any?(tethers, &(&1 =~ "Polish" and &1 =~ "Refine the UI"))

      # The card names one goal only: the goal of the agent's current task.
      [%{current_task: %{parent_id: current_goal_id}}] =
        Agents.list_agents(scope: Scope.for_user(user))

      {expected_target, other_target} =
        if current_goal_id == api_goal.id, do: {"Launch", "Polish"}, else: {"Polish", "Launch"}

      annotation = card_annotation(view, "Ada")
      assert annotation =~ expected_target
      refute annotation =~ other_target
    end

    test "an archived target is not named after the next refresh",
         %{conn: conn, user: user, doing: doing} do
      {target, goal} = targeted_goal(doing, user, "Launch", "Ship the API")
      agent_task(doing, "Ada", %{parent_id: goal.id})

      {:ok, view, _html} = live(conn, ~p"/agents")
      assert card_annotation(view, "Ada") =~ "Launch"

      from(t in Kanban.Targets.DeliveryTarget, where: t.id == ^target.id)
      |> Repo.update_all(set: [archived_at: DateTime.utc_now()])

      send(view.pid, :refresh_agents_data)

      assert card_annotation(view, "Ada") == nil
      assert feed_tethers(view) == []
    end

    test "A goal given a target in another tab shows its name after the next refresh",
         %{conn: conn, user: user, doing: doing} do
      goal = task_fixture(doing, %{type: :goal, title: "Ship the API"})
      agent_task(doing, "Ada", %{parent_id: goal.id})

      {:ok, view, _html} = live(conn, ~p"/agents")
      assert card_annotation(view, "Ada") == nil

      target = delivery_target_fixture(user, %{name: "Launch"})
      {:ok, _} = Tasks.update_task(goal, %{target_id: target.id})
      send(view.pid, :refresh_agents_data)

      assert card_annotation(view, "Ada") =~ "Launch"
      assert [_ | _] = tethers = feed_tethers(view)
      assert Enum.all?(tethers, &(&1 =~ "Launch"))
    end

    test "a goal on a board the viewer cannot see is never named",
         %{conn: conn, doing: doing} do
      other = user_fixture()
      other_doing = other |> board_fixture() |> column_fixture(%{name: "Doing"})
      {_target, foreign_goal} = targeted_goal(other_doing, other, "Secret", "Hidden goal")

      # A task the viewer sees whose goal sits on the other user's board.
      task = agent_task(doing, "Ada", %{})

      from(t in Tasks.Task, where: t.id == ^task.id)
      |> Repo.update_all(set: [parent_id: foreign_goal.id])

      {:ok, view, html} = live(conn, ~p"/agents")

      assert has_element?(view, ~s([data-agent-roster-card][data-agent-name="Ada"]))
      assert card_annotation(view, "Ada") == nil
      refute html =~ "Secret"
      refute render(view) =~ "Hidden goal"
    end

    test "escapes HTML in the target name and goal title",
         %{conn: conn, user: user, doing: doing} do
      {_target, goal} = targeted_goal(doing, user, "<b>Launch</b>", "<i>Goal</i>")
      agent_task(doing, "Ada", %{parent_id: goal.id})

      {:ok, view, _html} = live(conn, ~p"/agents")
      html = render(view)

      assert html =~ "&lt;b&gt;Launch&lt;/b&gt;"
      refute html =~ "<b>Launch</b>"
    end
  end

  describe "delivery-first layout" do
    setup [:register_and_log_in_user]

    test "renders the delivery tier before the second tier", %{conn: conn, user: user} do
      board = board_fixture(user)
      board |> column_fixture() |> then(&task_fixture(&1))

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert {delivery_pos, _} = :binary.match(html, "data-agents-delivery-tier")
      assert {second_pos, _} = :binary.match(html, "data-agents-second-tier")
      assert delivery_pos < second_pos

      # The delivery band + explainer live in the delivery tier, above the roster.
      assert {band_pos, _} = :binary.match(html, "data-delivery-health-band")
      assert {roster_pos, _} = :binary.match(html, "data-agents-roster")
      assert band_pos < second_pos
      assert delivery_pos < band_pos and band_pos < roster_pos
    end

    test "keeps the second-tier components (roster, feed) present",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      {:ok, _} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Claude"})

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert html =~ "data-agents-roster"
      assert html =~ "data-agent-feed"
    end

    test "wraps the roster and feed in the floored panes row inside the second tier",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      # app.css gives [data-agents-panes] a min-height floor while pinned, so a
      # tall risk explainer cannot squeeze the roster and feed to nothing.
      assert has_element?(view, "[data-agents-second-tier] > [data-agents-panes]")
      assert has_element?(view, "[data-agents-panes] > [data-agents-roster]")
      assert has_element?(view, "[data-agents-panes] [data-agent-feed]")
    end

    test "tethers a feed entry to the target and goal its agent serves",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})
      target = delivery_target_fixture(user, %{name: "Launch"})
      goal = task_fixture(doing, %{type: :goal, title: "Ship the API"})
      {:ok, _} = Tasks.update_task(goal, %{target_id: target.id})

      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Ada",
          parent_id: goal.id,
          status: :in_progress,
          claimed_at: DateTime.add(DateTime.utc_now(), -300, :second)
        })

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert html =~ "data-agent-feed-tether"
      # The feed row for Ada's claim is tethered to its target and goal.
      feed = feed_html(html)
      assert feed =~ "Launch"
      assert feed =~ "Ship the API"
    end

    test "resolves each feed row's goal from its own task for a multi-goal agent",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})

      launch = delivery_target_fixture(user, %{name: "Launch"})
      polish = delivery_target_fixture(user, %{name: "Polish"})

      api_goal = task_fixture(doing, %{type: :goal, title: "Ship the API"})
      {:ok, _} = Tasks.update_task(api_goal, %{target_id: launch.id})

      ui_goal = task_fixture(doing, %{type: :goal, title: "Refine the UI"})
      {:ok, _} = Tasks.update_task(ui_goal, %{target_id: polish.id})

      # One agent, "Ada", advances BOTH goals: a claimed task under each.
      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Ada",
          parent_id: api_goal.id,
          status: :in_progress,
          claimed_at: DateTime.add(DateTime.utc_now(), -600, :second)
        })

      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Ada",
          parent_id: ui_goal.id,
          status: :in_progress,
          claimed_at: DateTime.add(DateTime.utc_now(), -300, :second)
        })

      {:ok, _view, html} = live(conn, ~p"/agents")

      tether_texts =
        html
        |> LazyHTML.from_document()
        |> LazyHTML.query("[data-agent-feed-tether]")
        |> Enum.map(&LazyHTML.text/1)

      # Each row tethers to the goal ITS OWN task belongs to, paired with that
      # goal's target — not one collapsed agent-level goal. Before the fix every
      # row showed the same picked goal, so one of these pairs was absent.
      assert Enum.any?(tether_texts, &(&1 =~ "Launch" and &1 =~ "Ship the API"))
      assert Enum.any?(tether_texts, &(&1 =~ "Polish" and &1 =~ "Refine the UI"))
    end
  end

  describe "reassign action" do
    setup [:register_and_log_in_user]

    test "shows a Reassign control and dialog listing the goal + not-started children",
         %{conn: conn, user: user} do
      %{goal: goal, backlog: backlog} = at_risk_goal_with_children(user)
      backlog_child = task_fixture(backlog, %{parent_id: goal.id, title: "Wire it up"})

      {:ok, view, _html} = live(conn, ~p"/agents")

      assert has_element?(view, ~s([data-reassign-trigger="#{goal.id}"]))

      html = view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      assert html =~ "reassign-goal-modal"
      # D498: the dialog renders in the layout's :modals slot, outside <main>.
      assert has_element?(view, "#app-shell > #reassign-goal-modal")
      refute has_element?(view, "main #reassign-goal-modal")
      # Goal + the one not-started child = 2 affected tasks, both listed.
      assert html =~ goal.identifier
      assert html =~ backlog_child.identifier
      assert html =~ "Wire it up"
      assert html =~ "2 tasks"

      # Secondary text uses the --ink-2 token, never an opacity (D214).
      dialog = view |> element("#reassign-goal-modal") |> render()
      assert dialog =~ "color: var(--ink-2);"
      refute dialog =~ "opacity-70"
    end

    test "confirming reassigns the goal and its not-started children, leaving Doing untouched",
         %{conn: conn, user: user} do
      %{goal: goal, board: board, ready: ready, doing: doing} = at_risk_goal_with_children(user)
      other = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, other, :modify, user)
      ready_child = task_fixture(ready, %{parent_id: goal.id})
      doing_child = task_fixture(doing, %{parent_id: goal.id, status: :in_progress})

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      html =
        view
        |> form("#reassign-form", %{"assigned_to_id" => to_string(other.id)})
        |> render_submit()

      # The goal and its Ready child move; the Doing child does not.
      assert html =~ "Reassigned 2 tasks."
      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == other.id
      assert Repo.get!(Kanban.Tasks.Task, ready_child.id).assigned_to_id == other.id
      # The in-progress Doing child keeps its (nil) assignee.
      assert Repo.get!(Kanban.Tasks.Task, doing_child.id).assigned_to_id == nil
      # Dialog closed after a successful write.
      refute has_element?(view, "#reassign-goal-modal")
    end

    test "surfaces tasks skipped because they were claimed since the dialog opened",
         %{conn: conn, user: user} do
      %{goal: goal, board: board, ready: ready, backlog: backlog} =
        at_risk_goal_with_children(user)

      other = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, other, :modify, user)
      _open_child = task_fixture(ready, %{parent_id: goal.id})
      claimed = task_fixture(backlog, %{parent_id: goal.id, status: :in_progress})

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      html =
        view
        |> form("#reassign-form", %{"assigned_to_id" => to_string(other.id)})
        |> render_submit()

      # The goal and the open child move; the claimed child is skipped by name.
      assert html =~ "Reassigned 2 tasks."
      assert html =~ "Skipped 1 task already claimed: #{claimed.identifier}."
      assert Repo.get!(Kanban.Tasks.Task, claimed.id).assigned_to_id == nil
    end

    test "does not render the Reassign control for a user who cannot intervene",
         %{conn: conn, user: viewer} do
      # The goal lives on another owner's board; the viewer is only a read-only
      # member, so can_intervene?/2 is false and no control renders.
      owner = user_fixture()
      %{goal: goal, board: board} = at_risk_goal_with_children(owner)
      {:ok, _} = Boards.add_user_to_board(board, viewer, :read_only, owner)

      {:ok, view, _html} = live(conn, ~p"/agents")

      refute has_element?(view, ~s([data-reassign-trigger="#{goal.id}"]))
    end

    test "cancelling closes the reassign dialog without changing owners",
         %{conn: conn, user: user} do
      %{goal: goal} = at_risk_goal_with_children(user)

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()
      assert has_element?(view, "#reassign-goal-modal")

      render_click(view, "cancel_reassign")

      refute has_element?(view, "#reassign-goal-modal")
      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == nil
    end

    test "submitting without choosing an owner prompts for a selection",
         %{conn: conn, user: user} do
      %{goal: goal} = at_risk_goal_with_children(user)

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      # The select's prompt submits "" — no owner chosen yet.
      html = render_submit(view, "confirm_reassign", %{"assigned_to_id" => ""})

      assert html =~ "Choose a new owner first."
      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == nil
    end

    test "a non-integer owner id is treated as no selection",
         %{conn: conn, user: user} do
      %{goal: goal} = at_risk_goal_with_children(user)

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      html = render_submit(view, "confirm_reassign", %{"assigned_to_id" => "abc"})

      assert html =~ "Choose a new owner first."
      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == nil
    end

    test "reassigning to a user who is not a board member is refused",
         %{conn: conn, user: user} do
      %{goal: goal} = at_risk_goal_with_children(user)
      outsider = user_fixture()

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      # A forged id bypassing the member-constrained selector is re-validated
      # server-side by the context op.
      html =
        render_submit(view, "confirm_reassign", %{"assigned_to_id" => to_string(outsider.id)})

      assert html =~ "That user is not a member of this board."
      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == nil
    end

    test "the owner selector lists a member by name when the member has one",
         %{conn: conn, user: user} do
      %{goal: goal, board: board} = at_risk_goal_with_children(user)
      other = user_fixture()

      {:ok, other} =
        other
        |> Ecto.Changeset.change(%{name: "Grace Hopper"})
        |> Repo.update()

      {:ok, _} = Boards.add_user_to_board(board, other, :modify, user)

      {:ok, view, _html} = live(conn, ~p"/agents")
      html = view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      assert html =~ "Grace Hopper"
      refute html =~ other.email
    end
  end

  describe "reprioritize action" do
    setup [:register_and_log_in_user]

    test "shows a Reprioritize control and dialog listing the goal + not-started children",
         %{conn: conn, user: user} do
      %{goal: goal, backlog: backlog} = at_risk_goal_with_children(user)
      backlog_child = task_fixture(backlog, %{parent_id: goal.id, title: "Tune it up"})

      {:ok, view, _html} = live(conn, ~p"/agents")

      assert has_element?(view, ~s([data-reprioritize-trigger="#{goal.id}"]))

      html = view |> element(~s([data-reprioritize-trigger="#{goal.id}"])) |> render_click()

      assert html =~ "reprioritize-goal-modal"
      # Goal + the one not-started child = 2 affected tasks, both listed.
      assert html =~ goal.identifier
      assert html =~ backlog_child.identifier
      assert html =~ "Tune it up"
      assert html =~ "2 tasks"
    end

    test "confirming reprioritizes the goal and its not-started children, leaving Doing untouched",
         %{conn: conn, user: user} do
      %{goal: goal, ready: ready, doing: doing} = at_risk_goal_with_children(user)
      ready_child = task_fixture(ready, %{parent_id: goal.id, priority: :low})

      doing_child =
        task_fixture(doing, %{parent_id: goal.id, status: :in_progress, priority: :low})

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reprioritize-trigger="#{goal.id}"])) |> render_click()

      html =
        view
        |> form("#reprioritize-form", %{"priority" => "critical"})
        |> render_submit()

      assert html =~ "Reprioritized"
      assert Repo.get!(Kanban.Tasks.Task, goal.id).priority == :critical
      assert Repo.get!(Kanban.Tasks.Task, ready_child.id).priority == :critical
      # The in-progress Doing child keeps its original priority.
      assert Repo.get!(Kanban.Tasks.Task, doing_child.id).priority == :low
      # Dialog closed after a successful write.
      refute has_element?(view, "#reprioritize-goal-modal")
    end

    test "surfaces tasks skipped because they were claimed since the dialog opened",
         %{conn: conn, user: user} do
      %{goal: goal, ready: ready, backlog: backlog} = at_risk_goal_with_children(user)
      _open_child = task_fixture(ready, %{parent_id: goal.id, priority: :low})
      claimed = task_fixture(backlog, %{parent_id: goal.id, status: :in_progress, priority: :low})

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reprioritize-trigger="#{goal.id}"])) |> render_click()

      html =
        view
        |> form("#reprioritize-form", %{"priority" => "critical"})
        |> render_submit()

      assert html =~ "Skipped"
      assert html =~ claimed.identifier
      assert Repo.get!(Kanban.Tasks.Task, claimed.id).priority == :low
    end

    test "surfaces an error flash when the submitted priority is not a valid value",
         %{conn: conn, user: user} do
      %{goal: goal} = at_risk_goal_with_children(user)

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reprioritize-trigger="#{goal.id}"])) |> render_click()

      # A value outside the allowed enum (a forged submit bypassing the
      # constrained selector) is rejected by the context op, surfacing the
      # invalid-priority flash.
      html = render_submit(view, "confirm_reprioritize", %{"priority" => "bogus"})

      assert html =~ "not a valid priority"
      assert Repo.get!(Kanban.Tasks.Task, goal.id).priority == :medium
    end

    test "cancelling closes the dialog without changing priorities",
         %{conn: conn, user: user} do
      %{goal: goal} = at_risk_goal_with_children(user)

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reprioritize-trigger="#{goal.id}"])) |> render_click()
      assert has_element?(view, "#reprioritize-goal-modal")

      render_click(view, "cancel_reprioritize")

      refute has_element?(view, "#reprioritize-goal-modal")
      assert Repo.get!(Kanban.Tasks.Task, goal.id).priority == :medium
    end

    test "does not render the Reprioritize control for a user who cannot intervene",
         %{conn: conn, user: viewer} do
      owner = user_fixture()
      %{goal: goal, board: board} = at_risk_goal_with_children(owner)
      {:ok, _} = Boards.add_user_to_board(board, viewer, :read_only, owner)

      {:ok, view, _html} = live(conn, ~p"/agents")

      refute has_element?(view, ~s([data-reprioritize-trigger="#{goal.id}"]))
    end

    test "submitting without choosing a priority prompts for a selection",
         %{conn: conn, user: user} do
      %{goal: goal} = at_risk_goal_with_children(user)

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reprioritize-trigger="#{goal.id}"])) |> render_click()

      # The select's prompt submits "" — no priority chosen yet.
      html = render_submit(view, "confirm_reprioritize", %{"priority" => ""})

      assert html =~ "Choose a new priority first."
      assert Repo.get!(Kanban.Tasks.Task, goal.id).priority == :medium
    end
  end

  describe "undo window" do
    setup [:register_and_log_in_user]

    test "a successful reassign arms the Undo affordance",
         %{conn: conn, user: user} do
      %{goal: goal, board: board, ready: ready} = at_risk_goal_with_children(user)
      other = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, other, :modify, user)
      _ready_child = task_fixture(ready, %{parent_id: goal.id})

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      html =
        view
        |> form("#reassign-form", %{"assigned_to_id" => to_string(other.id)})
        |> render_submit()

      assert html =~ "data-undo-affordance"
      assert has_element?(view, "[data-undo-trigger]")
    end

    test "undo restores the prior owner for the moved set via the context op",
         %{conn: conn, user: user} do
      %{goal: goal, board: board, ready: ready} = at_risk_goal_with_children(user)
      other = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, other, :modify, user)
      ready_child = task_fixture(ready, %{parent_id: goal.id})

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      view
      |> form("#reassign-form", %{"assigned_to_id" => to_string(other.id)})
      |> render_submit()

      # Reassigned to `other`; now undo returns them to the prior (nil) owner.
      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == other.id

      html = view |> element("[data-undo-trigger]") |> render_click()

      assert html =~ "Undone"
      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == nil
      assert Repo.get!(Kanban.Tasks.Task, ready_child.id).assigned_to_id == nil
      # Affordance is gone after the undo.
      refute has_element?(view, "[data-undo-affordance]")
    end

    test "undo restores each moved task's own prior priority, not a flattened value",
         %{conn: conn, user: user} do
      # Goal defaults to :medium; the child starts at :low — distinct priors so a
      # per-task restore is observably different from a goal-level flatten.
      %{goal: goal, ready: ready} = at_risk_goal_with_children(user)
      ready_child = task_fixture(ready, %{parent_id: goal.id, priority: :low})

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reprioritize-trigger="#{goal.id}"])) |> render_click()

      view
      |> form("#reprioritize-form", %{"priority" => "critical"})
      |> render_submit()

      assert Repo.get!(Kanban.Tasks.Task, goal.id).priority == :critical
      assert Repo.get!(Kanban.Tasks.Task, ready_child.id).priority == :critical

      html = view |> element("[data-undo-trigger]") |> render_click()

      assert html =~ "Undone"
      # Each task returns to ITS OWN prior: goal :medium, child :low.
      assert Repo.get!(Kanban.Tasks.Task, goal.id).priority == :medium
      assert Repo.get!(Kanban.Tasks.Task, ready_child.id).priority == :low
    end

    test "undo surfaces a moved task that was claimed since and cannot be restored",
         %{conn: conn, user: user} do
      %{goal: goal, board: board, ready: ready, backlog: backlog} =
        at_risk_goal_with_children(user)

      other = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, other, :modify, user)
      _ready_child = task_fixture(ready, %{parent_id: goal.id})
      claimed_child = task_fixture(backlog, %{parent_id: goal.id})

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      view
      |> form("#reassign-form", %{"assigned_to_id" => to_string(other.id)})
      |> render_submit()

      # After the reassign, one moved child is claimed (status :in_progress), so
      # the undo op re-reads it as no longer eligible and cannot restore it.
      {1, _} =
        from(t in Kanban.Tasks.Task, where: t.id == ^claimed_child.id)
        |> Repo.update_all(set: [status: :in_progress])

      html = view |> element("[data-undo-trigger]") |> render_click()

      assert html =~ "Could not restore"
      assert html =~ claimed_child.identifier
      # The claimed task keeps its reassigned owner (not force-reverted).
      assert Repo.get!(Kanban.Tasks.Task, claimed_child.id).assigned_to_id == other.id
    end

    test "the Undo affordance disappears after the bounded window elapses",
         %{conn: conn, user: user} do
      # Shrink the window so the scheduled clear fires within the test.
      Application.put_env(:kanban, :undo_window_ms, 40)
      on_exit(fn -> Application.delete_env(:kanban, :undo_window_ms) end)

      %{goal: goal, board: board} = at_risk_goal_with_children(user)
      other = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, other, :modify, user)

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      # Assert on the submit's own render: it is built before the 40 ms clear
      # can fire, whereas a later has_element?/2 races the timer on a slow
      # machine.
      html =
        view
        |> form("#reassign-form", %{"assigned_to_id" => to_string(other.id)})
        |> render_submit()

      assert html =~ "data-undo-affordance"

      # A later render reflects the timed clear; poll for it rather than
      # sleeping a fixed time, so a delayed timer does not fail the test.
      assert_undo_cleared(view)
    end

    test "a stale clear_undo token leaves the armed affordance in place",
         %{conn: conn, user: user} do
      %{goal: goal, board: board} = at_risk_goal_with_children(user)
      other = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, other, :modify, user)

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      view
      |> form("#reassign-form", %{"assigned_to_id" => to_string(other.id)})
      |> render_submit()

      assert has_element?(view, "[data-undo-affordance]")

      # A timer from an earlier, superseded intervention carries a different
      # token — it must not clear the current snapshot.
      send(view.pid, {:clear_undo, make_ref()})

      assert render(view) =~ "data-undo-affordance"
    end

    test "clicking undo again after it was applied is a harmless no-op",
         %{conn: conn, user: user} do
      %{goal: goal, board: board} = at_risk_goal_with_children(user)
      other = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, other, :modify, user)

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      view
      |> form("#reassign-form", %{"assigned_to_id" => to_string(other.id)})
      |> render_submit()

      view |> element("[data-undo-trigger]") |> render_click()
      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == nil

      # Snapshot cleared — a stale/forged second undo does nothing and does not crash.
      render_click(view, "undo_intervention")
      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == nil
      refute has_element?(view, "[data-undo-affordance]")
    end
  end

  describe "intervention authorization (end-to-end)" do
    setup [:register_and_log_in_user]

    test "a target owner who is a board member (not board owner) can reassign",
         %{conn: conn, user: target_owner} do
      board_owner = user_fixture()
      %{goal: goal, board: board, ready: ready} = at_risk_goal(board_owner, target_owner)
      {:ok, _} = Boards.add_user_to_board(board, target_owner, :modify, board_owner)
      other = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, other, :modify, board_owner)
      _child = task_fixture(ready, %{parent_id: goal.id})

      {:ok, view, _html} = live(conn, ~p"/agents")
      assert has_element?(view, ~s([data-reassign-trigger="#{goal.id}"]))
      view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      html =
        view
        |> form("#reassign-form", %{"assigned_to_id" => to_string(other.id)})
        |> render_submit()

      assert html =~ "Reassigned"
      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == other.id
    end

    test "a target owner who is a board member can reprioritize",
         %{conn: conn, user: target_owner} do
      board_owner = user_fixture()
      %{goal: goal, board: board, ready: ready} = at_risk_goal(board_owner, target_owner)
      {:ok, _} = Boards.add_user_to_board(board, target_owner, :modify, board_owner)
      _child = task_fixture(ready, %{parent_id: goal.id, priority: :low})

      {:ok, view, _html} = live(conn, ~p"/agents")
      assert has_element?(view, ~s([data-reprioritize-trigger="#{goal.id}"]))
      view |> element(~s([data-reprioritize-trigger="#{goal.id}"])) |> render_click()

      html =
        view
        |> form("#reprioritize-form", %{"priority" => "critical"})
        |> render_submit()

      assert html =~ "Reprioritized"
      assert Repo.get!(Kanban.Tasks.Task, goal.id).priority == :critical
    end

    test "the board owner can reassign even when the target is owned by someone else",
         %{conn: conn, user: board_owner} do
      target_owner = user_fixture()
      %{goal: goal, board: board, ready: ready} = at_risk_goal(board_owner, target_owner)
      other = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, other, :modify, board_owner)
      _child = task_fixture(ready, %{parent_id: goal.id})

      {:ok, view, _html} = live(conn, ~p"/agents")
      assert has_element?(view, ~s([data-reassign-trigger="#{goal.id}"]))
      view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      html =
        view
        |> form("#reassign-form", %{"assigned_to_id" => to_string(other.id)})
        |> render_submit()

      assert html =~ "Reassigned"
      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == other.id
    end

    test "a forged open_reassign from a board member who is neither owner is refused server-side",
         %{conn: conn, user: member} do
      board_owner = user_fixture()
      %{goal: goal, board: board} = at_risk_goal(board_owner, board_owner)
      {:ok, _} = Boards.add_user_to_board(board, member, :modify, board_owner)

      {:ok, view, _html} = live(conn, ~p"/agents")
      # The control is not even rendered for this member (hidden in the UI)...
      refute has_element?(view, ~s([data-reassign-trigger="#{goal.id}"]))
      # ...and forging the event directly is refused by the server gate, not opened.
      html = render_click(view, "open_reassign", %{"goal-id" => to_string(goal.id)})

      assert html =~ "not allowed to reassign"
      refute has_element?(view, "#reassign-goal-modal")
      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == nil
    end

    test "a forged open_reprioritize from a non-owner board member is refused server-side",
         %{conn: conn, user: member} do
      board_owner = user_fixture()
      %{goal: goal, board: board} = at_risk_goal(board_owner, board_owner)
      {:ok, _} = Boards.add_user_to_board(board, member, :modify, board_owner)

      {:ok, view, _html} = live(conn, ~p"/agents")
      refute has_element?(view, ~s([data-reprioritize-trigger="#{goal.id}"]))
      html = render_click(view, "open_reprioritize", %{"goal-id" => to_string(goal.id)})

      assert html =~ "not allowed to reprioritize"
      refute has_element?(view, "#reprioritize-goal-modal")
      assert Repo.get!(Kanban.Tasks.Task, goal.id).priority == :medium
    end

    test "a forged confirm_reassign from a non-owner with no open dialog changes nothing",
         %{conn: conn, user: member} do
      board_owner = user_fixture()
      %{goal: goal, board: board} = at_risk_goal(board_owner, board_owner)
      {:ok, _} = Boards.add_user_to_board(board, member, :modify, board_owner)

      {:ok, view, _html} = live(conn, ~p"/agents")

      # No dialog was opened (can_intervene?/2 hid the control), so the confirm
      # handler has no reassign snapshot to act on — a forged submit is a no-op.
      render_click(view, "confirm_reassign", %{"assigned_to_id" => to_string(member.id)})

      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == nil
    end

    test "a forged confirm_reprioritize from a non-owner with no open dialog changes nothing",
         %{conn: conn, user: member} do
      board_owner = user_fixture()
      %{goal: goal, board: board} = at_risk_goal(board_owner, board_owner)
      {:ok, _} = Boards.add_user_to_board(board, member, :modify, board_owner)

      {:ok, view, _html} = live(conn, ~p"/agents")

      render_click(view, "confirm_reprioritize", %{"priority" => "critical"})

      assert Repo.get!(Kanban.Tasks.Task, goal.id).priority == :medium
    end

    test "a reassign confirm after the user's board access was revoked is refused",
         %{conn: conn, user: target_owner} do
      board_owner = user_fixture()
      %{goal: goal, board: board, ready: ready} = at_risk_goal(board_owner, target_owner)
      {:ok, _} = Boards.add_user_to_board(board, target_owner, :modify, board_owner)
      other = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, other, :modify, board_owner)
      _child = task_fixture(ready, %{parent_id: goal.id})

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      # Access is revoked between opening the dialog and confirming; the
      # context op re-checks can_intervene?/2 and refuses the write.
      {:ok, _} = Boards.remove_user_from_board(board, target_owner, board_owner)

      html =
        view
        |> form("#reassign-form", %{"assigned_to_id" => to_string(other.id)})
        |> render_submit()

      assert html =~ "not allowed to reassign"
      refute has_element?(view, "#reassign-goal-modal")
      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == nil
    end

    test "a reprioritize confirm after the user's board access was revoked is refused",
         %{conn: conn, user: target_owner} do
      board_owner = user_fixture()
      %{goal: goal, board: board, ready: ready} = at_risk_goal(board_owner, target_owner)
      {:ok, _} = Boards.add_user_to_board(board, target_owner, :modify, board_owner)
      _child = task_fixture(ready, %{parent_id: goal.id, priority: :low})

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reprioritize-trigger="#{goal.id}"])) |> render_click()

      {:ok, _} = Boards.remove_user_from_board(board, target_owner, board_owner)

      html =
        view
        |> form("#reprioritize-form", %{"priority" => "critical"})
        |> render_submit()

      assert html =~ "not allowed to reprioritize"
      refute has_element?(view, "#reprioritize-goal-modal")
      assert Repo.get!(Kanban.Tasks.Task, goal.id).priority == :medium
    end

    test "an undo after the user's board access was revoked is refused",
         %{conn: conn, user: target_owner} do
      board_owner = user_fixture()
      %{goal: goal, board: board} = at_risk_goal(board_owner, target_owner)
      {:ok, _} = Boards.add_user_to_board(board, target_owner, :modify, board_owner)
      other = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, other, :modify, board_owner)

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      view
      |> form("#reassign-form", %{"assigned_to_id" => to_string(other.id)})
      |> render_submit()

      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == other.id

      # Access is revoked while the Undo affordance is still armed.
      {:ok, _} = Boards.remove_user_from_board(board, target_owner, board_owner)

      html = view |> element("[data-undo-trigger]") |> render_click()

      assert html =~ "You are no longer allowed to undo this change."
      # The reassignment stays in place and the affordance is cleared.
      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == other.id
      refute has_element?(view, "[data-undo-affordance]")
    end
  end

  describe "intervention safeguards (end-to-end)" do
    setup [:register_and_log_in_user]

    test "when every not-started child is claimed mid-flow, all are skipped and none reassigned",
         %{conn: conn, user: user} do
      %{goal: goal, board: board, ready: ready, backlog: backlog} =
        at_risk_goal_with_children(user)

      other = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, other, :modify, user)
      child_a = task_fixture(ready, %{parent_id: goal.id})
      child_b = task_fixture(backlog, %{parent_id: goal.id})

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      # Both children are claimed after the dialog opened but before confirm.
      {2, _} =
        from(t in Kanban.Tasks.Task, where: t.id in ^[child_a.id, child_b.id])
        |> Repo.update_all(set: [status: :in_progress])

      html =
        view
        |> form("#reassign-form", %{"assigned_to_id" => to_string(other.id)})
        |> render_submit()

      assert html =~ "Skipped"
      assert html =~ child_a.identifier
      assert html =~ child_b.identifier
      # Neither child was reassigned; only the goal moved.
      assert Repo.get!(Kanban.Tasks.Task, child_a.id).assigned_to_id == nil
      assert Repo.get!(Kanban.Tasks.Task, child_b.id).assigned_to_id == nil
      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == other.id
    end

    test "a forged undo click after the window elapses is a no-op",
         %{conn: conn, user: user} do
      Application.put_env(:kanban, :undo_window_ms, 40)
      on_exit(fn -> Application.delete_env(:kanban, :undo_window_ms) end)

      %{goal: goal, board: board} = at_risk_goal_with_children(user)
      other = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, other, :modify, user)

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      view
      |> form("#reassign-form", %{"assigned_to_id" => to_string(other.id)})
      |> render_submit()

      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == other.id

      Process.sleep(80)
      refute render(view) =~ "data-undo-affordance"

      # Forging the undo after the window is a no-op — the goal stays reassigned.
      render_click(view, "undo_intervention")
      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == other.id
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
    # PubSub broadcast fires. The new name only surfaces in the roster if the
    # LiveView reloads — the exact signal these tests need to attribute a reload
    # to the manual broadcast (and not to a create/update broadcast side effect).
    defp rename_agent_in_db(task_id, new_name) do
      from(t in Kanban.Tasks.Task, where: t.id == ^task_id)
      |> Repo.update_all(set: [created_by_agent: new_name])
    end

    test "a task event on an accessible board refreshes the roster", %{conn: conn, user: user} do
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

    test "a DB failure during a refresh degrades gracefully instead of crashing the LV",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      column = column_fixture(board)
      {:ok, _} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Ada"})

      {:ok, view, html} = live(conn, ~p"/agents")
      assert html =~ "Ada"

      # Poison the shared sandbox transaction so the LiveView's next query (the
      # refresh load, which shares this transaction in non-async/shared mode)
      # raises a Postgrex.Error — a stand-in for the production statement-timeout
      # on a large history that caused the crash → "Something went wrong" →
      # remount → reload loop.
      try do
        Repo.query!(~s|SELECT * FROM "table_that_does_not_exist_d125"|)
      rescue
        Postgrex.Error -> :ok
      end

      Phoenix.PubSub.broadcast(Kanban.PubSub, "agents:#{board.id}", agent_event(board.id))
      Process.sleep(400)

      # The load path rescued the DB error: the LiveView is still alive and still
      # shows the last-good roster instead of crashing.
      assert Process.alive?(view.pid)
      assert render(view) =~ "Ada"
    end
  end

  # Builds an at-risk target with a stalled agent on a fresh goal, plus Backlog
  # and Ready columns for not-started children, all owned by `owner`. Returns the
  # goal and the columns so a test can attach children in specific states.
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

  describe "interventions shared with the target page (W3178)" do
    setup [:register_and_log_in_user]

    test "/agents reassign and undo still work", %{conn: conn, user: user} do
      %{goal: goal, board: board, ready: ready} = at_risk_goal_with_children(user)
      other = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, other, :modify, user)
      ready_child = task_fixture(ready, %{parent_id: goal.id})

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-reassign-trigger="#{goal.id}"])) |> render_click()

      html =
        view
        |> form("#reassign-form", %{"assigned_to_id" => to_string(other.id)})
        |> render_submit()

      assert html =~ "Reassigned 2 tasks."
      assert Repo.get!(Kanban.Tasks.Task, ready_child.id).assigned_to_id == other.id
      # The page is refreshed through its own loader: the delivery tier and the
      # stalled goal are still on screen.
      assert has_element?(view, ~s([data-reassign-trigger="#{goal.id}"]))

      html = view |> element("[data-undo-trigger]") |> render_click()

      assert html =~ "Undone: restored 2 tasks."
      assert Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id == nil
      assert Repo.get!(Kanban.Tasks.Task, ready_child.id).assigned_to_id == nil
    end
  end

  describe "API-created task attribution (D137)" do
    setup [:register_and_log_in_user]

    test "a task created via the API with only a top-level agent_name shows that agent on /agents",
         %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)
      column_fixture(board)

      # Token with no agent_model — before D137 this create was unattributable
      # and the feed's created row rendered the "?" fallback.
      {:ok, {_token_struct, plain_token}} =
        Kanban.ApiTokens.create_api_token(user, board, %{"name" => "Plain Token"})

      api_conn =
        Phoenix.ConnTest.build_conn()
        |> put_req_header("accept", "application/json")
        |> put_req_header("authorization", "Bearer #{plain_token}")
        |> post(~p"/api/tasks", task: %{"title" => "Agent made this"}, agent_name: "Feed Agent")

      assert json_response(api_conn, 201)

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert feed_html(html) =~ "Feed Agent"
      assert html =~ "Agent made this"
    end
  end

  # The activity-feed region of the page (from its section marker onward).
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

    defp card_status(view, name, status) do
      has_element?(
        view,
        ~s([data-agent-roster-card][data-agent-name="#{name}"] [data-agent-status="#{status}"])
      )
    end

    defp card_task(view, name, identifier) do
      has_element?(
        view,
        ~s([data-agent-roster-card][data-agent-name="#{name}"] [data-agent-current-task]),
        identifier
      )
    end

    test "/agents shows the claiming agent as working on another agent's task", ctx do
      task =
        ctx.doing
        |> task_fixture(%{created_by_agent: "Writer"})
        |> claim_task_fixture("Runner", ctx.user)

      {:ok, view, _html} = live(ctx.conn, ~p"/agents")

      assert card_status(view, "Runner", "working")
      assert card_task(view, "Runner", task.identifier)
      assert card_status(view, "Writer", "idle")
      refute card_task(view, "Writer", task.identifier)
    end

    test "/agents shows an agent working on a task last updated long ago", ctx do
      task = ctx.doing |> task_fixture() |> claim_task_fixture("Runner", ctx.user)
      old = NaiveDateTime.utc_now() |> NaiveDateTime.add(-10, :day)

      from(t in Tasks.Task, where: t.id == ^task.id)
      |> Repo.update_all(set: [updated_at: old])

      {:ok, view, _html} = live(ctx.conn, ~p"/agents")

      assert card_status(view, "Runner", "working")
      assert card_task(view, "Runner", task.identifier)
    end

    test "the header rollup counts the claimer, not the creator, as working and stuck", ctx do
      stale = DateTime.utc_now() |> DateTime.add(-90, :minute) |> DateTime.truncate(:second)

      ctx.doing
      |> task_fixture(%{created_by_agent: "Writer"})
      |> claim_task_fixture("Runner", ctx.user, %{claimed_at: stale, last_signal_at: stale})

      {:ok, view, html} = live(ctx.conn, ~p"/agents")

      assert fleet_count(html, "working") == 1
      assert fleet_count(html, "idle") == 1
      assert fleet_count(html, "stuck") == 1
      assert card_status(view, "Runner", "working")
      assert card_status(view, "Writer", "idle")
    end

    test "a claim made after the page loaded moves the task to the claimer live", ctx do
      task = task_fixture(ctx.ready, %{created_by_agent: "Writer"})

      {:ok, view, _html} = live(ctx.conn, ~p"/agents")
      refute card_task(view, "Runner", task.identifier)

      {:ok, _claimed, _hook} =
        Tasks.claim_next_task([], ctx.user, ctx.board.id, task.identifier, "Runner")

      # The claim broadcasts on the board's agent topic; the view debounces
      # the reload by 250 ms.
      Process.sleep(400)

      assert card_status(view, "Runner", "working")
      assert card_task(view, "Runner", task.identifier)
      refute card_task(view, "Writer", task.identifier)
    end

    test "Roster after an unclaim no longer lists the task as current", ctx do
      task = ctx.doing |> task_fixture() |> claim_task_fixture("Runner", ctx.user)

      {:ok, view, _html} = live(ctx.conn, ~p"/agents")
      assert card_task(view, "Runner", task.identifier)

      {:ok, _} = task |> Repo.reload!() |> Tasks.unclaim_task(ctx.user)
      send(view.pid, :refresh_agents_data)

      refute card_task(view, "Runner", task.identifier)
      refute card_status(view, "Runner", "working")
    end
  end

  defp feed_html(html) do
    [_, feed] = String.split(html, "data-agent-feed", parts: 2)
    feed
  end

  # A target_date far enough ahead that, paired with a long-ago inserted_at,
  # the elapsed calendar share outruns the (zero) work share -> :at_risk.
  defp soon_target_date, do: Date.add(Date.utc_today(), 20)

  defp backdate_target_inserted(%{id: id}, %NaiveDateTime{} = at) do
    from(t in Kanban.Targets.DeliveryTarget, where: t.id == ^id)
    |> Repo.update_all(set: [inserted_at: at])
  end

  # Polls the view until the undo affordance's timed clear has rendered, up to
  # 5 s; refutes on the last try so a clear that never comes still fails.
  defp assert_undo_cleared(view, attempts \\ 250)
  defp assert_undo_cleared(view, 0), do: refute(render(view) =~ "data-undo-affordance")

  defp assert_undo_cleared(view, attempts) do
    if render(view) =~ "data-undo-affordance" do
      Process.sleep(20)
      assert_undo_cleared(view, attempts - 1)
    else
      :ok
    end
  end

  describe "the apps' view of the selected agent (W3175)" do
    setup [:register_and_log_in_user]

    @claude_card ~s([data-agent-roster-card][data-agent-name="Claude"])

    defp apps_view(view), do: :sys.get_state(view.pid).socket.assigns.apps_view

    defp toggle_apps(view),
      do: render_click(view, "toggle_detail_section", %{"section" => "apps"})

    # Polls the view's apps_view assign until `fun` accepts it, up to 2 s; the
    # refresh after a broadcast is debounced, so it is not synchronous.
    defp apps_view_eventually(view, fun, attempts \\ 100)
    defp apps_view_eventually(view, _fun, 0), do: apps_view(view)

    defp apps_view_eventually(view, fun, attempts) do
      _ = render(view)
      value = apps_view(view)

      if fun.(value) do
        value
      else
        Process.sleep(20)
        apps_view_eventually(view, fun, attempts - 1)
      end
    end

    defp current_identifiers({:ok, %{entry: %{current_tasks: tasks}}}),
      do: Enum.map(tasks, & &1.identifier)

    defp current_identifiers(_apps_view), do: []

    test "/agents loads the apps view only when the section is expanded",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_working_agent(board, "Claude")

      {:ok, view, _html} = live(conn, ~p"/agents")
      assert apps_view(view) == nil

      # Selected with the section collapsed (its default): nothing is loaded.
      view |> element(@claude_card) |> render_click()
      assert apps_view(view) == nil
      assert render(view) =~ "Current work"

      toggle_apps(view)
      assert {:ok, %{entry: %{name: "Claude"}, agents_working: 1}} = apps_view(view)

      toggle_apps(view)
      assert apps_view(view) == nil

      # Open again, then clear the selection: the view is dropped.
      toggle_apps(view)
      assert {:ok, _loaded} = apps_view(view)
      render_click(view, "clear_agent_filter", %{})
      assert apps_view(view) == nil

      # Selecting while the section is open loads it for the selection.
      view |> element(@claude_card) |> render_click()
      assert {:ok, %{entry: %{name: "Claude"}}} = apps_view(view)

      # Deselecting by clicking the card again drops it.
      view |> element(@claude_card) |> render_click()
      assert apps_view(view) == nil
    end

    test "A claim while the section is open refreshes the entry", %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_working_agent(board, "Claude")
      [doing | _] = board |> Kanban.Columns.list_columns() |> Enum.filter(&(&1.name == "Doing"))

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(@claude_card) |> render_click()
      toggle_apps(view)
      assert {:ok, _loaded} = apps_view(view)

      # Another tab claims a task for Claude; the board's agent event reaches
      # this view, whose debounced refresh reloads the open section.
      new_task = doing |> task_fixture() |> claim_task_fixture("Claude", nil)

      Phoenix.PubSub.broadcast(
        Kanban.PubSub,
        "agents:#{board.id}",
        {:agent_event, %{kind: :claim, task_id: new_task.id, board_id: board.id}}
      )

      refreshed =
        apps_view_eventually(view, &(new_task.identifier in current_identifiers(&1)))

      assert new_task.identifier in current_identifiers(refreshed)
    end
  end

  describe "the As the apps see it section (W3176)" do
    setup [:register_and_log_in_user]

    @apps_entry "[data-agent-detail-apps] [data-apps-view-entry]"
    @apps_toggle ~s([data-agent-detail-section-toggle="apps"])

    test "/agents expands the apps section and shows the entry", %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_working_agent(board, "Claude")

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(@claude_card) |> render_click()

      assert render(element(view, @apps_toggle)) =~ ~s(aria-expanded="false")
      refute has_element?(view, @apps_entry)

      view |> element(@apps_toggle) |> render_click()

      assert render(element(view, @apps_toggle)) =~ ~s(aria-expanded="true")
      entry = render(element(view, @apps_entry))
      assert entry =~ "Claude"
      assert entry =~ "Working"
      assert entry =~ "Agents working"
      assert has_element?(view, ~s([data-apps-view-field="agents_working"]), "1")
    end

    test "/agents collapses the section again and stops loading it", %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_working_agent(board, "Claude")

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(@claude_card) |> render_click()
      toggle_apps(view)
      assert has_element?(view, @apps_entry)

      toggle_apps(view)
      refute has_element?(view, @apps_entry)
      assert render(element(view, @apps_toggle)) =~ ~s(aria-expanded="false")
      assert apps_view(view) == nil
    end

    test "/agents renders the section in another locale", %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_working_agent(board, "Claude")

      {:ok, view, _html} =
        conn
        |> Plug.Test.init_test_session(%{"locale" => "fr"})
        |> live(~p"/agents")

      view |> element(@claude_card) |> render_click()
      assert render(element(view, @apps_toggle)) =~ "Tel que les applications le voient"

      toggle_apps(view)
      entry = render(element(view, @apps_entry))
      assert entry =~ "Agents au travail"
      assert entry =~ "Tâches en cours"
    end

    test "A live claim updates the expanded section", %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_working_agent(board, "Claude")
      [doing | _] = board |> Kanban.Columns.list_columns() |> Enum.filter(&(&1.name == "Doing"))

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(@claude_card) |> render_click()
      toggle_apps(view)

      new_task = doing |> task_fixture() |> claim_task_fixture("Claude", nil)
      refute render(element(view, @apps_entry)) =~ new_task.identifier

      Phoenix.PubSub.broadcast(
        Kanban.PubSub,
        "agents:#{board.id}",
        {:agent_event, %{kind: :claim, task_id: new_task.id, board_id: board.id}}
      )

      apps_view_eventually(view, &(new_task.identifier in current_identifiers(&1)))

      assert view
             |> element(~s([data-apps-view-field="current_tasks"]))
             |> render() =~ new_task.identifier
    end

    test "The open section shows no_entry once its agent goes dormant", %{conn: conn, user: user} do
      board = board_fixture(user)
      {:ok, task} = seed_working_agent(board, "Claude")

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(@claude_card) |> render_click()
      toggle_apps(view)
      assert has_element?(view, @apps_entry)

      # Pull the rug: the agent's only activity now lies 15 days back, so the
      # apps no longer list it, and the open section must say so on refresh.
      stale = :second |> DateTime.utc_now() |> DateTime.add(-15, :day)
      {:ok, _stale} = Tasks.update_task(task, %{claimed_at: stale})

      Phoenix.PubSub.broadcast(
        Kanban.PubSub,
        "agents:#{board.id}",
        {:agent_event, %{kind: :claim, task_id: task.id, board_id: board.id}}
      )

      assert apps_view_eventually(view, &(&1 == :no_entry)) == :no_entry
      refute has_element?(view, @apps_entry)
      assert has_element?(view, "[data-agent-detail-apps] [data-apps-view-no-entry]")
    end
  end
end
