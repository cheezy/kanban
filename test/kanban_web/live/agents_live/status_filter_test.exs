defmodule KanbanWeb.AgentsLive.StatusFilterTest do
  @moduledoc """
  The status filter of `/agents` (W3297): the URL that keeps it beside the board,
  and the agents it leaves out as loads and events arrive. The buttons themselves
  are in `StatusPillsTest`.
  """
  # Not async: the query counter is a global telemetry handler.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import KanbanWeb.AgentsLiveHelpers, only: [show_events: 1]
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias KanbanWeb.AgentsLive.Components.StatusPills
  alias KanbanWeb.AgentsLive.Filters

  @empty "#wall-empty"
  @no_match "No agent matches the status"
  @no_agents "No task is claimed right now."

  setup :register_and_log_in_user

  setup %{user: user} do
    %{team: team(user)}
  end

  defp team(owner) do
    board = ai_optimized_board_fixture(owner)
    ready = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
    %{owner: owner, board: board, ready: ready}
  end

  # A task `name` holds, whose last signal came `minutes` ago (nil: none did).
  defp claim(team, name, minutes) do
    task = task_fixture(team.ready)
    {:ok, task, _} = Tasks.claim_next_task([], team.owner, team.board.id, task.identifier, name)
    signal(task, minutes)
    task
  end

  defp signal(task, minutes) do
    at = minutes && DateTime.add(DateTime.utc_now(), -minutes, :minute)
    # Claimed before any of its signals: an older signal gives no light.
    claimed = :second |> DateTime.utc_now() |> DateTime.add(-3, :hour)

    Task
    |> where([t], t.id == ^task.id)
    |> Repo.update_all(set: [claimed_at: claimed, last_signal_at: at])
  end

  defp report(team, task, name, events) do
    params = %{"claim_id" => task.claim_id, "agent_name" => name, "events" => events}
    task = Task |> Repo.get!(task.id) |> Repo.preload(:column)
    {:ok, _} = team.owner |> Scope.for_user() |> AgentActivity.record_events(task, params)
  end

  defp failed_hook do
    %{
      "step" => "after_doing",
      "state" => "failed",
      "attempt" => 1,
      "failed_command" => "mix test"
    }
  end

  defp choose_board(view, board),
    do: view |> form("#agents-filter-form", %{"board_id" => board.id}) |> render_change()

  defp choose_status(view, status),
    do: view |> element("#agents-status-#{status}") |> render_click()

  defp chosen?(view, status),
    do: has_element?(view, ~s(#agents-status-#{status}[aria-pressed="true"]))

  # The names on the tiles and in the idle strip, sorted.
  # The agents the page shows once the events sent so far are applied.
  defp names(view) do
    view
    |> show_events()
    |> LazyHTML.from_document()
    |> LazyHTML.query("[data-wall-tile-name], [data-wall-idle-name]")
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
    |> Enum.sort()
  end

  defp open_panel(view, name),
    do: view |> element("[data-wall-tile] > [data-wall-open-panel]", name) |> render_click()

  defp counts(view), do: view |> element("[data-wall-stats]") |> render()

  defp assigns(view), do: :sys.get_state(view.pid).socket.assigns

  # The queries `view` itself runs while `fun` does, up to its next render.
  defp queries_of(view, fun) do
    test = self()
    ref = make_ref()
    id = "w3297-status-#{System.unique_integer([:positive])}"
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

  describe "choosing a status" do
    setup %{team: team} do
      claim(team, "Busy", 0)
      claim(team, "Slow", 10)
      claim(team, "Gone", 45)
      :ok
    end

    # One agent waits for its user, and another's task waits for a review.
    test "Waiting for you shows only the agents that wait for their user",
         %{conn: conn, team: team} do
      asks = claim(team, "Asks", 45)
      now = DateTime.utc_now()

      Task
      |> where([t], t.id == ^asks.id)
      |> Repo.update_all(
        set: [
          user_wait_kind: :question,
          user_wait_started_at: DateTime.add(now, -45, :minute),
          claim_expires_at: now |> DateTime.add(1, :hour) |> DateTime.truncate(:second)
        ]
      )

      {:ok, view, _html} = live(conn, ~p"/agents")
      choose_status(view, :waiting_for_you)
      assert_patch(view, ~p"/agents?status=waiting_for_you")
      assert chosen?(view, :waiting_for_you)
      assert names(view) == ~w(Asks)

      for status <- [:silent, :waiting] do
        choose_status(view, status)
        refute "Asks" in names(view)
      end

      {:ok, view, _html} = live(conn, ~p"/agents?status=waiting_for_you")
      assert names(view) == ~w(Asks)
    end

    test "AgentsLive status filter shows only Silent agents and survives a refresh",
         %{conn: conn, team: team} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      assert names(view) == ~w(Busy Gone Slow)

      choose_status(view, :silent)
      assert_patch(view, ~p"/agents?status=silent")
      assert names(view) == ["Gone"]

      claim(team, "Lost", 50)
      claim(team, "Fresh", 0)
      send(view.pid, :refresh_agents_data)
      assert names(view) == ~w(Gone Lost)
      assert chosen?(view, :silent)
    end

    test "is read from the URL", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents?status=quiet")

      assert names(view) == ["Slow"]
      assert chosen?(view, :quiet)
    end

    test "every status again shows every agent and leaves the URL", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents?status=quiet")

      choose_status(view, :all)

      assert_patch(view, ~p"/agents")
      assert names(view) == ~w(Busy Gone Slow)
    end

    test "leaves the counts as they were", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      before = counts(view)
      stats = assigns(view).stats

      for status <- Filters.statuses() do
        choose_status(view, status)
        assert counts(view) == before
        assert assigns(view).stats == stats
      end
    end

    test "runs no query, and one load only for a board", %{conn: conn, team: team} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      assert queries_of(view, fn -> choose_status(view, :active) end) == []
      assert queries_of(view, fn -> choose_status(view, :active) end) == []
      refute queries_of(view, fn -> choose_board(view, team.board) end) == []
    end

    test "a URL with filters loads the page once", %{conn: conn, team: team} do
      filtered = ~p"/agents?#{[board_id: team.board.id, status: "active"]}"

      assert open_queries(conn, filtered) == open_queries(conn, ~p"/agents")
    end

    # The number of queries it takes to open the page.
    defp open_queries(conn, path) do
      ref = :counters.new(1, [])
      id = "w3297-open-#{System.unique_integer([:positive])}"
      count = fn _event, _measurements, _metadata, _config -> :counters.add(ref, 1, 1) end
      :telemetry.attach(id, [:kanban, :repo, :query], count, nil)
      {:ok, _view, _html} = live(conn, path)
      :telemetry.detach(id)
      :counters.get(ref, 1)
    end
  end

  describe "an unknown value" do
    setup %{team: team} do
      claim(team, "Busy", 0)
      claim(team, "Slow", 10)
      :ok
    end

    test "AgentsLive ignores an unknown status value", %{conn: conn} do
      for value <- ["stuck", "working", "ACTIVE", "active;drop", ""] do
        {:ok, view, _html} = live(conn, ~p"/agents?#{%{status: value}}")

        assert assigns(view).status == nil
        assert names(view) == ~w(Busy Slow)
        refute has_element?(view, @empty)
      end
    end

    test "a status that is not a string is ignored", %{conn: conn} do
      for url <- ["/agents?status[]=active", "/agents?status[a]=active"] do
        {:ok, view, _html} = live(conn, url)
        assert names(view) == ~w(Busy Slow)
      end
    end

    test "an unknown status from the form is not written to the URL", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents?status=quiet")

      render_change(view, "filter_change", %{"board_id" => "", "status" => "<script>"})

      assert_patch(view, ~p"/agents")
      assert names(view) == ~w(Busy Slow)
    end
  end

  describe "the board beside it" do
    setup %{user: user, team: team} do
      other = team(user)
      claim(team, "Busy", 0)
      claim(team, "Slow", 10)
      claim(other, "Away", 10)
      %{other: other}
    end

    test "both are kept in the URL, and each change keeps the other",
         %{conn: conn, team: team, other: other} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      choose_status(view, :quiet)
      assert names(view) == ~w(Away Slow)

      choose_board(view, other.board)
      assert_patch(view, ~p"/agents?#{[board_id: other.board.id, status: "quiet"]}")
      assert names(view) == ["Away"]

      choose_board(view, team.board)
      choose_status(view, :active)
      assert_patch(view, ~p"/agents?#{[board_id: team.board.id, status: "active"]}")
      assert names(view) == ["Busy"]
    end

    test "both are read from the URL", %{conn: conn, other: other} do
      {:ok, view, _html} = live(conn, ~p"/agents?#{[board_id: other.board.id, status: "quiet"]}")

      assert names(view) == ["Away"]

      assert has_element?(
               view,
               "#agents-filter-board option[value='#{other.board.id}'][selected]"
             )
    end

    test "a board of somebody else is ignored and shows nothing of it", %{conn: conn} do
      stranger = team(Kanban.AccountsFixtures.user_fixture())
      claim(stranger, "Secret", 10)

      {:ok, view, _html} =
        live(conn, ~p"/agents?#{[board_id: stranger.board.id, status: "quiet"]}")

      assert assigns(view).board_id == nil
      assert names(view) == ~w(Away Slow)

      render_patch(view, ~p"/agents?#{[board_id: stranger.board.id]}")
      assert names(view) == ~w(Away Busy Slow)
    end
  end

  describe "a status nobody is in" do
    test "shows a line that names it, for each status", %{conn: conn, team: team} do
      claim(team, "Plain", nil)
      {:ok, view, _html} = live(conn, ~p"/agents")

      for status <- Filters.statuses() do
        choose_status(view, status)
        assert names(view) == []
        assert has_element?(view, @empty, "#{@no_match} “#{StatusPills.label(status)}”.")
        refute has_element?(view, @empty, @no_agents)
      end

      choose_status(view, :all)
      refute has_element?(view, @empty)
      assert names(view) == ["Plain"]
    end

    test "the line goes once an agent is in it", %{conn: conn, team: team} do
      task = claim(team, "Busy", 0)
      {:ok, view, _html} = live(conn, ~p"/agents?status=failed_hook")
      assert has_element?(view, @empty, "Failed hook")

      report(team, task, "Busy", [failed_hook()])

      assert names(view) == ["Busy"]
      refute has_element?(view, @empty)
    end
  end

  describe "an activity event" do
    setup %{team: team} do
      %{busy: claim(team, "Busy", 0), idle: claim(team, "Other", 0)}
    end

    test "takes a card out of the status its agent leaves", %{conn: conn, team: team, busy: busy} do
      {:ok, view, _html} = live(conn, ~p"/agents?status=active")
      assert names(view) == ~w(Busy Other)

      report(team, busy, "Busy", [failed_hook()])

      assert names(view) == ["Other"]
    end

    test "of a hidden agent brings no card", %{conn: conn, team: team, busy: busy} do
      claim(team, "Slow", 10)
      {:ok, view, _html} = live(conn, ~p"/agents?status=quiet")

      report(team, busy, "Busy", [%{"step" => "planner", "state" => "started"}])

      assert names(view) == ["Slow"]
    end

    test "of a shown agent updates its card in place", %{conn: conn, team: team, busy: busy} do
      claim(team, "Slow", 10)
      {:ok, view, _html} = live(conn, ~p"/agents?status=active")

      report(team, busy, "Busy", [%{"step" => "planner", "state" => "started"}])

      assert names(view) == ~w(Busy Other)
      assert has_element?(view, "#wall-tile-#{busy.id} [data-agent-step-chip]")
    end
  end

  # That its panel stays while its tile is hidden is in `WallPanelTest`.
  describe "the selected agent" do
    test "choosing another does not bring back the hidden tile", %{conn: conn, team: team} do
      claim(team, "Busy", 0)
      claim(team, "Slow", 10)
      {:ok, view, _html} = live(conn, ~p"/agents")
      open_panel(view, "Busy")
      choose_status(view, :quiet)

      open_panel(view, "Slow")

      assert names(view) == ["Slow"]
      assert has_element?(view, "[data-live-agent-panel]", "Slow")
    end
  end
end
