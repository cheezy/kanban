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

      {:ok, view, html} = live(conn, ~p"/agents")
      roster = roster_html(html)

      # The Doing agent surfaces its task as the active-work pill.
      assert roster =~ doing_task.identifier
      # The Review-only agent is shown as waiting for review, with no pill for
      # its parked review task; since W3271 the task shows as a step chip.
      assert roster =~ "Waiting for review"
      refute has_element?(view, ~s([data-agent-name="Reviewer"] [data-agent-current-task]))

      assert has_element?(
               view,
               ~s([data-agent-name="Reviewer"] [data-agent-step-chip][data-column="review"]),
               review_task.identifier
             )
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
      refute fleet_tile?(html, "stuck")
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
      refute fleet_tile?(html, "stuck")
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

  # Whether the fleet-health overlay renders the tile for `marker`.
  defp fleet_tile?(html, marker),
    do: html =~ ~s(data-agents-fleet-health-stat="#{marker}")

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
      refute fleet_tile?(html, "stuck")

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

  describe "signal lights and the header's Silent, Failed hook and Stuck counts (W3296)" do
    setup [:register_and_log_in_user]

    # The roster card of one agent, cut out of the page.
    defp card_html(html, name) do
      [_, rest] = String.split(html, ~s(data-agent-name="#{name}"), parts: 2)
      rest |> String.split("data-agent-roster-card", parts: 2) |> hd()
    end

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

    test "an Active claim shows its light on the card and counts in no overlay tile",
         %{conn: conn, user: user} do
      beating_claim(user, 1)

      {:ok, _view, html} = live(conn, ~p"/agents")

      card = card_html(html, "Runner")
      assert card =~ ~s(data-signal="active")
      assert card =~ "last signal 1m ago"
      refute card =~ "data-agent-stuck"
      assert fleet_count(html, "silent") == 0
      assert fleet_count(html, "failed_hook") == 0
      refute fleet_tile?(html, "stuck")
    end

    test "a Quiet claim shows the Quiet light", %{conn: conn, user: user} do
      beating_claim(user, 10)

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert card_html(html, "Runner") =~ ~s(data-signal="quiet")
      assert fleet_count(html, "silent") == 0
    end

    test "a Silent claim shows Silent, never Stuck, and counts in the Silent tile",
         %{conn: conn, user: user} do
      beating_claim(user, 45)

      {:ok, _view, html} = live(conn, ~p"/agents")

      card = card_html(html, "Runner")
      assert card =~ ~s(data-signal="silent")
      assert card =~ "last signal 45m ago"
      refute card =~ "data-agent-stuck"
      refute card =~ "No live reporting"
      assert fleet_count(html, "silent") == 1
      refute fleet_tile?(html, "stuck")
    end

    test "a failed hook on a heartbeating claim shows Failed once and counts as Failed hook",
         %{conn: conn, user: user} do
      claimed = beating_claim(user, 1)
      fail_hook!(claimed)

      {:ok, _view, html} = live(conn, ~p"/agents")

      card = card_html(html, "Runner")
      assert card =~ ~s(data-signal="failed")
      refute card =~ "data-agent-failed"
      assert length(Regex.scan(~r/>Failed</, card)) == 1
      assert fleet_count(html, "failed_hook") == 1
      assert fleet_count(html, "silent") == 0
    end

    test "a failed hook on a claim with no heartbeat keeps the Failed marker and no light",
         %{conn: conn, user: user} do
      %{claimed: claimed} = heartbeating_claim(user)
      fail_hook!(claimed)

      {:ok, _view, html} = live(conn, ~p"/agents")

      card = card_html(html, "Runner")
      assert card =~ "data-agent-failed"
      refute card =~ "data-signal-light"
      assert fleet_count(html, "failed_hook") == 0
    end

    test "a legacy stuck agent shows Stuck and No live reporting and counts in the Stuck tile",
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

      card = card_html(html, "Legacy")
      assert card =~ "data-agent-stuck"
      refute card =~ "data-signal-light"
      assert fleet_count(html, "stuck") == 1
      assert fleet_count(html, "silent") == 0
      assert fleet_count(html, "failed_hook") == 0
    end

    test "the header shows Silent and Failed hook at zero with no agents",
         %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/agents")

      assert fleet_count(html, "silent") == 0
      assert fleet_count(html, "failed_hook") == 0
      refute fleet_tile?(html, "stuck")
    end

    test "a heartbeat turns the card's light from Silent to Active on the next refresh",
         %{conn: conn, user: user} do
      claimed = beating_claim(user, 45)

      {:ok, view, html} = live(conn, ~p"/agents")
      assert card_html(html, "Runner") =~ ~s(data-signal="silent")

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

      assert card_html(html, "Runner") =~ ~s(data-signal="active")
      assert fleet_count(html, "silent") == 0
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
      refute fleet_tile?(html, "stuck")
      assert fleet_count(html, "idle") == 0
    end

    test "The /agents header counts a silent heartbeating agent as working, not in the Stuck tile",
         %{conn: conn, user: user} do
      %{claimed: claimed} = heartbeating_claim(user)
      backdate_claim!(claimed, claimed_minutes_ago: 180, signal_minutes_ago: 45)

      {:ok, _view, html} = live(conn, ~p"/agents")

      # Stuck counts only agents with no heartbeat, and shows only above 0; the
      # silent one is counted in the Silent tile (W3295, shown from W3296).
      assert fleet_count(html, "working") == 1
      refute fleet_tile?(html, "stuck")
      assert fleet_count(html, "silent") == 1
      assert fleet_count(html, "failed_hook") == 0
      assert Agents.fleet_health(scope: Scope.for_user(user)).silent == 1
    end

    test "A heartbeat clears silent on the next /agents refresh", %{conn: conn, user: user} do
      %{claimed: claimed} = heartbeating_claim(user)
      backdate_claim!(claimed, claimed_minutes_ago: 120, signal_minutes_ago: 45)
      scope = Scope.for_user(user)

      {:ok, view, html} = live(conn, ~p"/agents")
      assert fleet_count(html, "working") == 1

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

      refute fleet_tile?(render(view), "stuck")

      assert Agents.fleet_health(scope: scope) |> Map.take([:silent, :stuck]) == %{
               silent: 0,
               stuck: 0
             }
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
      refute fleet_tile?(html, "stuck")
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

    test "Two subagents of one parent roll up to one card and Working counts both tasks",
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
      assert fleet_count(html, "working") == 2
    end

    test "/agents header counts each Doing task, the same as the app counts (W3172)",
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

      # Two cards (Claude and its two subagents' tasks, Codex), three claims.
      assert working_cards == 2
      assert fleet_count(html, "working") == 3

      assert fleet_count(html, "working") ==
               user |> Scope.for_user() |> Agents.working_count_for_app()
    end

    test "the header, the app's count and the decisions summary agree on two held tasks (W3172)",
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

      {:ok, view, html} = live(conn, ~p"/agents")
      scope = Scope.for_user(user)

      assert fleet_count(html, "working") == 2
      assert Agents.working_count_for_app(scope) == 2
      assert Decisions.agents_working(scope) == 2
      assert has_element?(view, ~s([data-agent-roster-card][data-agent-name="Claude"]))
    end

    test "/agents header counts a live session between tasks with the claims (W3257)",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})

      doing |> task_fixture() |> claim_task_fixture("Claude", user)
      user |> session_token_fixture(board) |> live_session_fixture(%{agent_name: "Codex"})

      {:ok, _view, html} = live(conn, ~p"/agents")

      assert fleet_count(html, "working") == 2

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
        refute html =~ "data-live-agent-panel"
        refute html =~ "data-agent-filter-indicator"
      end
    end

    test "selecting a parent only its subagent worked opens its panel and keeps the subagent's events",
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
      assert has_element?(view, "[data-agent-filter-indicator]")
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

  describe "the inline live agent panel (W3291)" do
    setup [:register_and_log_in_user]

    @roster_card_for ~s([data-agent-roster-card][data-agent-name="Claude"])

    test "Selecting a roster card renders the live agent panel inline",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_working_agent(board, "Claude")

      {:ok, view, html} = live(conn, ~p"/agents")
      refute html =~ "data-live-agent-panel"

      view |> element(@roster_card_for) |> render_click()

      assert has_element?(view, "[data-live-agent-panel]", "Claude")
      assert has_element?(view, "[data-live-agent-panel] [data-live-panel-task]")
      assert has_element?(view, "[data-agent-filter-indicator]")
    end

    test "clearing the filter closes the panel", %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_working_agent(board, "Claude")

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(@roster_card_for) |> render_click()
      assert render(view) =~ "data-live-agent-panel"

      cleared = view |> element(~s([data-clear-agent-filter])) |> render_click()
      refute cleared =~ "data-live-agent-panel"
    end

    test "selecting the same agent again closes the panel", %{conn: conn, user: user} do
      board = board_fixture(user)
      seed_working_agent(board, "Claude")

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(@roster_card_for) |> render_click()
      assert render(view) =~ "data-live-agent-panel"

      toggled_off = view |> element(@roster_card_for) |> render_click()
      refute toggled_off =~ "data-live-agent-panel"
    end

    test "the panel refreshes on a broadcast while an agent is selected",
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
      refute has_element?(view, "[data-live-agent-panel]", new_task.identifier)

      send(view.pid, :refresh_agents_data)

      # After the refresh it surfaces inside the panel (not just the feed).
      assert has_element?(view, "[data-live-agent-panel]", new_task.identifier)
    end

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
      view |> element(@roster_card_for) |> render_click()

      assert has_element?(view, "[data-live-panel-no-task]", "Not working on a task")
      refute has_element?(view, "[data-live-panel-task]")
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

    test "renders the header straight above the second tier, with no delivery tier",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      board |> column_fixture() |> then(&task_fixture(&1))

      {:ok, _view, html} = live(conn, ~p"/agents")

      # The delivery tier left /agents in W3183: the header is followed by the
      # second tier (live indicator, roster and feed).
      refute html =~ "data-agents-delivery-tier"
      assert {header_pos, _} = :binary.match(html, "data-agents-header")
      assert {second_pos, _} = :binary.match(html, "data-agents-second-tier")
      assert {roster_pos, _} = :binary.match(html, "data-agents-roster")
      assert header_pos < second_pos and second_pos < roster_pos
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

    test "a session that appears or is swept refreshes the roster (W3255)",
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
      # shows the last-good roster instead of crashing.
      assert Process.alive?(view.pid)
      html = render(view)
      assert html =~ "Ada"
      assert html =~ "Agent data could not be refreshed just now."
    end

    # A reassign moves only not-started, unclaimed children, so it changes
    # nothing the roster or the feed shows, and it broadcasts :task_updated,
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

      # The stalled agent on the at-risk goal is still on the roster.
      assert has_element?(view, "[data-agents-roster]", "Ada")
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

    test "/agents with no targets in the workspace renders the roster and feed",
         %{conn: conn, user: user} do
      column = user |> board_fixture() |> column_fixture()
      {:ok, _} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Ada"})

      {:ok, view, _html} = live(conn, ~p"/agents")

      assert has_element?(view, "[data-agents-roster]", "Ada")
      assert has_element?(view, "[data-agent-feed]")
      refute has_element?(view, "[data-agents-delivery-tier]")
    end

    # Pull the Rug: the stalled goal and its work vanish under an open page.
    test "a stalled goal deleted while /agents is open drops its work on the next refresh",
         %{conn: conn, user: user} do
      %{goal: goal, board: board} = at_risk_goal_with_children(user)
      child = Repo.get_by!(Kanban.Tasks.Task, parent_id: goal.id)

      {:ok, view, _html} = live(conn, ~p"/agents")
      assert has_element?(view, "[data-agents-roster]", "Ada")

      # Deleting the goal's last child deletes the goal too.
      {:ok, _} = Tasks.delete_task(child, user)
      refute Repo.get(Kanban.Tasks.Task, goal.id)
      Phoenix.PubSub.broadcast(Kanban.PubSub, "agents:#{board.id}", agent_event(board.id))

      assert eventually_gone?(view, "[data-agents-roster]", "Ada")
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
      assert has_element?(view, "[data-agents-roster]", "Ada")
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
      assert has_element?(view, "[data-live-agent-panel]")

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

    @apps_entry "[data-live-panel-apps] [data-apps-view-entry]"
    @apps_toggle ~s([data-live-panel-section-toggle="apps"])

    test "Expanding As the apps see it in the live panel loads the apps' view",
         %{conn: conn, user: user} do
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

    test "The open section closes with the panel once its agent goes dormant",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      {:ok, task} = seed_working_agent(board, "Claude")

      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(@claude_card) |> render_click()
      toggle_apps(view)
      assert has_element?(view, @apps_entry)

      # Pull the rug: the agent's only activity now lies 15 days back, so the
      # roster and the apps no longer list it, and the panel closes on refresh.
      stale = :second |> DateTime.utc_now() |> DateTime.add(-15, :day)
      {:ok, _stale} = Tasks.update_task(task, %{claimed_at: stale})

      Phoenix.PubSub.broadcast(
        Kanban.PubSub,
        "agents:#{board.id}",
        {:agent_event, %{kind: :claim, task_id: task.id, board_id: board.id}}
      )

      assert apps_view_eventually(view, &is_nil/1) == nil
      refute has_element?(view, "[data-live-agent-panel]")
    end
  end

  describe "sessions between tasks (W3259)" do
    setup [:register_and_log_in_user]

    @between_card "[data-agent-between-tasks]"

    defp codex_card(name \\ "Codex"), do: ~s([data-agent-roster-card][data-agent-name="#{name}"])

    defp between_card_count(html) do
      html |> LazyHTML.from_fragment() |> LazyHTML.query(@between_card) |> Enum.count()
    end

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

    test "AgentsLive shows a session's card on its agent's row", %{conn: conn, user: user} do
      board = board_fixture(user)

      user
      |> session_token_fixture(board)
      |> live_session_fixture(%{agent_name: "Codex", activity: "after_goal"})

      {:ok, view, html} = live(conn, ~p"/agents")

      assert has_element?(view, "#{codex_card()} #{@between_card}[data-activity=\"after_goal\"]")
      assert view |> element("#{codex_card()} #{@between_card}") |> render() =~ "After goal"
      assert has_element?(view, "#{codex_card()} #{@between_card} time[datetime]")

      # Every Surface: the header note, the cards and the app's count agree.
      assert fleet_count(html, "between_tasks") == 1
      assert between_card_count(html) == 1

      assert fleet_count(html, "working") ==
               user |> Scope.for_user() |> Agents.working_count_for_app()
    end

    test "an agent with a claim card and a between-tasks card on one row",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})
      doing |> task_fixture() |> claim_task_fixture("Codex", user)
      user |> session_token_fixture(board) |> live_session_fixture(%{agent_name: "Codex"})

      {:ok, view, html} = live(conn, ~p"/agents")

      assert has_element?(view, "#{codex_card()} [data-agent-current-task]")
      assert has_element?(view, "#{codex_card()} #{@between_card}[data-activity=\"none\"]")
      assert fleet_count(html, "between_tasks") == 1
      assert fleet_count(html, "working") == 2
    end

    test "the header shows no between-tasks note with no session", %{conn: conn, user: user} do
      board = board_fixture(user)
      doing = column_fixture(board, %{name: "Doing"})
      doing |> task_fixture() |> claim_task_fixture("Codex", user)

      {:ok, view, html} = live(conn, ~p"/agents")

      assert fleet_count(html, "between_tasks") == nil
      refute has_element?(view, @between_card)
    end

    test "AgentsLive refreshes when a session signal inserts a row", %{conn: conn, user: user} do
      board = board_fixture(user)
      token = session_token_fixture(user, board)

      {:ok, view, html} = live(conn, ~p"/agents")
      # Who Else Is Watching: a second viewer of the same page.
      {:ok, other_view, _} = live(conn, ~p"/agents")
      assert between_card_count(html) == 0

      live_session_fixture(token, %{agent_name: "Codex", activity: "after_review"})

      for v <- [view, other_view] do
        assert eventually(
                 v,
                 &(between_card_count(&1) == 1 and fleet_count(&1, "between_tasks") == 1)
               )

        assert v |> element("#{codex_card()} #{@between_card}") |> render() =~ "After review"
      end
    end

    test "AgentsLive removes the card when the token claims a task", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)
      ready = board |> Kanban.Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))

      {:ok, task} =
        Tasks.create_task(ready, %{"title" => "W3259 ready task", "created_by_id" => user.id})

      {:ok, {token, plain}} = Kanban.ApiTokens.create_api_token(user, board, %{"name" => "W3259"})
      live_session_fixture(token, %{agent_name: "Codex", activity: "after_goal"})

      {:ok, view, html} = live(conn, ~p"/agents")
      assert between_card_count(html) == 1

      build_conn()
      |> put_req_header("accept", "application/json")
      |> put_req_header("authorization", "Bearer #{plain}")
      |> post(~p"/api/tasks/claim", %{
        "identifier" => task.identifier,
        "agent_name" => "Codex",
        "before_doing_result" => %{"exit_code" => 0, "output" => "ok", "duration_ms" => 1}
      })
      |> json_response(200)

      assert eventually(view, &(between_card_count(&1) == 0))
      html = render(view)
      assert fleet_count(html, "between_tasks") == nil
      assert has_element?(view, "#{codex_card()} [data-agent-current-task]")
      assert fleet_count(html, "working") == 1
    end

    test "a swept session's card goes away", %{conn: conn, user: user} do
      board = board_fixture(user)
      user |> session_token_fixture(board) |> live_session_fixture(%{agent_name: "Codex"})

      {:ok, view, html} = live(conn, ~p"/agents")
      assert between_card_count(html) == 1

      later = DateTime.add(DateTime.utc_now(), 2, :hour)
      assert {:ok, 1} = Kanban.AgentActivity.Sessions.sweep_stale(now: later)

      assert eventually(view, &(between_card_count(&1) == 0))
      assert fleet_count(render(view), "between_tasks") == nil
    end

    test "AgentsLive renders the between-tasks strings in every locale",
         %{conn: conn, user: user} do
      board = board_fixture(user)
      token = session_token_fixture(user, board)
      live_session_fixture(token, %{agent_name: "Codex", activity: "after_goal"})
      live_session_fixture(token, %{agent_name: "Review", activity: "after_review"})

      expected = %{
        "en" => {"Between tasks", "After goal", "After review", "Last signal"},
        "de" => {"Zwischen Aufgaben", "Nach dem Ziel", "Nach dem Review", "Letztes Signal"},
        "es" => {"Entre tareas", "Tras el objetivo", "Tras la revisión", "Última señal"},
        "fr" =>
          {"Entre deux tâches", "Après l&#39;objectif", "Après la relecture", "Dernier signal"},
        "ja" => {"タスク間", "ゴール後", "レビュー後", "最終シグナル"},
        "pt" => {"Entre tarefas", "Após a meta", "Após a revisão", "Último sinal"},
        "zh" => {"任务间隙", "目标后", "审核后", "最后信号"}
      }

      for {locale, {between, after_goal, after_review, last_signal}} <- expected do
        {:ok, view, _html} =
          conn
          |> Plug.Test.init_test_session(%{"locale" => locale})
          |> live(~p"/agents")

        goal_card = view |> element("#{codex_card()} #{@between_card}") |> render()
        review_card = view |> element("#{codex_card("Review")} #{@between_card}") |> render()
        header = view |> element(~s([data-agents-fleet-health-stat="between_tasks"])) |> render()

        assert goal_card =~ between, locale
        assert goal_card =~ after_goal, locale
        assert goal_card =~ last_signal, locale
        assert review_card =~ after_review, locale
        assert header =~ between, locale
      end
    end

    test "AgentsLive shows a read-only member the between-tasks card",
         %{conn: conn, user: user} do
      owner = user_fixture()
      board = board_fixture(owner)
      {:ok, _} = Boards.add_user_to_board(board, user, :read_only, owner)
      owner |> session_token_fixture(board) |> live_session_fixture(%{agent_name: "Codex"})

      {:ok, view, html} = live(conn, ~p"/agents")

      assert has_element?(view, "#{codex_card()} #{@between_card}")
      assert fleet_count(html, "between_tasks") == 1
    end

    test "a session on a board the viewer cannot see shows no card", %{conn: conn} do
      stranger = user_fixture()
      board = board_fixture(stranger)
      stranger |> session_token_fixture(board) |> live_session_fixture(%{agent_name: "Codex"})

      {:ok, view, html} = live(conn, ~p"/agents")

      refute has_element?(view, @between_card)
      assert fleet_count(html, "between_tasks") == nil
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

  describe "step chips on the roster (W3271)" do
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

    defp count_refreshes(acc \\ 0) do
      receive do
        {:trace, _pid, :receive, :refresh_agents_data} -> count_refreshes(acc + 1)
      after
        0 -> acc
      end
    end

    test "AgentsLive refreshes a card after a step report on its board",
         %{conn: conn, user: user, task: task} do
      {:ok, view, html} = live(conn, ~p"/agents")
      refute html =~ "Implementing"

      report_step(user, task, "implementation")

      assert render_eventually(view, "Implementing")
      assert has_element?(view, "[data-agent-step-chip][data-step='implementation']")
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

    test "AgentsLive applies two step reports to the card without any reload",
         %{conn: conn, user: user, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      :erlang.trace(view.pid, true, [:receive])

      report_step(user, task, "explorer")
      report_step(user, task, "planner")

      assert render_eventually(view, "Planning")
      Process.sleep(400)
      :erlang.trace(view.pid, false, [:receive])

      assert count_refreshes() == 0
    end

    test "two viewers of one board both refresh", %{conn: conn, user: user, task: task} do
      {:ok, first, _html} = live(conn, ~p"/agents")
      {:ok, second, _html} = live(conn, ~p"/agents")

      report_step(user, task, "implementation")

      assert render_eventually(first, "Implementing")
      assert render_eventually(second, "Implementing")
    end
  end

  describe "hook outcomes on the roster (W3279)" do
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

    test "AgentsLive shows the last hook outcome on each held task's card",
         %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)
      claimed = claim_ready(user, board, "Ada")
      report_hook(user, claimed, "Ada", @failed)

      {:ok, view, _html} = live(conn, ~p"/agents")

      card = ~s([data-agent-name="Ada"])
      assert has_element?(view, "#{card} [data-agent-hook-outcome][data-state='failed']")
      assert has_element?(view, "#{card} [data-agent-hook-command]", "mix credo --strict")

      assert has_element?(
               view,
               "#{card} [data-agent-hook-outcome-label]",
               "after_doing #1 failed:"
             )

      assert has_element?(view, "#{card} #{@failed_light}", "Failed")
    end

    test "AgentsLive shows a Failed agent first in the roster", %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)
      claim_ready(user, board, "Ada")
      bea = claim_ready(user, board, "Bea")

      {:ok, view, html} = live(conn, ~p"/agents")
      assert roster_order(roster_html(html), ["Ada", "Bea"]) == ["Ada", "Bea"]

      report_hook(user, bea, "Bea", @failed)

      assert render_eventually(view, "after_doing #1 failed:")
      assert has_element?(view, ~s([data-agent-name="Bea"] #{@failed_light}))
      assert roster_order(roster_html(render(view)), ["Ada", "Bea"]) == ["Bea", "Ada"]
    end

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
      refute has_element?(view, ~s([data-agent-name="Ada"]))

      {:ok, _} = Boards.add_user_to_board(board, user, :read_only, owner)

      assert render_eventually(view, ~s(data-agent-name="Ada"))
    end

    test "AgentsLive updates the card when an outcome arrives during a refresh",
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

    test "AgentsLive shows the same outcome in the selected agent's panel",
         %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)
      claimed = claim_ready(user, board, "Ada")
      report_hook(user, claimed, "Ada", @failed)

      {:ok, view, _html} = live(conn, ~p"/agents")

      render_click(view, "select_agent", %{
        "agent" => "Ada",
        "owner" => Integer.to_string(user.id)
      })

      panel = "[data-live-agent-panel]"
      assert has_element?(view, "#{panel} [data-hook-run='after_doing'][data-state='failed']")
      assert has_element?(view, "#{panel} [data-failing-command]", "mix credo --strict")

      report_hook(user, claimed, "Ada", %{"state" => "started", "attempt" => 2})

      assert render_eventually(view, "after_doing #2 running")
      assert has_element?(view, "#{panel} [data-hook-run='after_doing'][data-state='running']")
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
