defmodule KanbanWeb.AgentsLive.StatusFilterTest do
  @moduledoc """
  The status filter of `/agents` (W3297): the selector, the URL that keeps it
  beside the board, and the cards it leaves out as loads and events arrive.
  """
  # Not async: the query counter is a global telemetry handler.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias KanbanWeb.AgentsLive.Components.StatusFilter
  alias KanbanWeb.AgentsLive.Filters

  @select "#agents-filter-form select#agents-filter-status[name=status]"
  @no_match "[data-agents-roster-no-match]"
  @no_agents "[data-agents-roster-empty]"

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

  defp choose(view, params),
    do: view |> form("#agents-filter-form", params) |> render_change()

  # The names on the cards, in order.
  defp cards(view) do
    view
    |> render()
    |> LazyHTML.from_document()
    |> LazyHTML.query("[data-agent-roster-card]")
    |> LazyHTML.attribute("data-agent-name")
  end

  defp header(view) do
    for tile <- ~w(silent failed_hook) do
      view |> element(~s([data-agents-fleet-health-stat="#{tile}"])) |> render()
    end
  end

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

  describe "the selector" do
    test "sits beside the board selector with a label, and offers every status",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      assert has_element?(
               view,
               "#agents-filter-board + #{@select |> String.split() |> List.last()}"
             )

      assert has_element?(view, ~s(#{@select}[aria-label="Status"]))

      options =
        view |> render() |> LazyHTML.from_document() |> LazyHTML.query("#{@select} option")

      assert Enum.map(options, &(&1 |> LazyHTML.text() |> String.trim())) ==
               ["All statuses", "Active", "Quiet", "Silent", "Failed hook"] ++
                 ["Between tasks", "Waiting", "Idle"]

      assert LazyHTML.attribute(options, "value") ==
               ["" | Enum.map(Filters.statuses(), &Atom.to_string/1)]
    end

    test "names every status in every language" do
      for locale <- Gettext.known_locales(KanbanWeb.Gettext) do
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          labels = Enum.map(Filters.statuses(), &StatusFilter.label/1)

          assert Enum.all?(labels, &(&1 != ""))
          assert labels == Enum.uniq(labels)
        end)
      end
    end

    test "has a translated label in the viewer's language", %{conn: conn} do
      {:ok, view, _html} =
        conn |> Plug.Conn.put_session(:locale, "fr") |> live(~p"/agents?status=idle")

      refute has_element?(view, "#{@select} option", "All statuses")
      assert has_element?(view, "#{@select}[aria-label]")
    end
  end

  describe "choosing a status" do
    setup %{team: team} do
      claim(team, "Busy", 0)
      claim(team, "Slow", 10)
      claim(team, "Gone", 45)
      :ok
    end

    test "AgentsLive status filter shows only Silent agents and survives a refresh",
         %{conn: conn, team: team} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      assert view |> cards() |> Enum.sort() == ~w(Busy Gone Slow)

      choose(view, %{"status" => "silent"})
      assert_patch(view, ~p"/agents?status=silent")
      assert cards(view) == ["Gone"]

      claim(team, "Lost", 50)
      claim(team, "Fresh", 0)
      send(view.pid, :refresh_agents_data)
      assert view |> cards() |> Enum.sort() == ~w(Gone Lost)
      assert has_element?(view, "#{@select} option[value=silent][selected]")
    end

    test "is read from the URL", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents?status=quiet")

      assert cards(view) == ["Slow"]
      assert has_element?(view, "#{@select} option[value=quiet][selected]")
    end

    test "every status again shows every agent and leaves the URL", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents?status=quiet")

      choose(view, %{"status" => ""})

      assert_patch(view, ~p"/agents")
      assert view |> cards() |> Enum.sort() == ~w(Busy Gone Slow)
    end

    test "leaves the header counts as they were", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      before = header(view)
      stats = assigns(view).stats

      for status <- Filters.statuses() do
        choose(view, %{"status" => Atom.to_string(status)})
        assert header(view) == before
        assert assigns(view).stats == stats
      end
    end

    test "runs no query, and one load only for a board", %{conn: conn, team: team} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      assert queries_of(view, fn -> choose(view, %{"status" => "active"}) end) == []
      assert queries_of(view, fn -> choose(view, %{"status" => "active"}) end) == []
      refute queries_of(view, fn -> choose(view, %{"board_id" => team.board.id}) end) == []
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
        assert view |> cards() |> Enum.sort() == ~w(Busy Slow)
        refute has_element?(view, @no_match)
      end
    end

    test "a status that is not a string is ignored", %{conn: conn} do
      for url <- ["/agents?status[]=active", "/agents?status[a]=active"] do
        {:ok, view, _html} = live(conn, url)
        assert view |> cards() |> Enum.sort() == ~w(Busy Slow)
      end
    end

    test "an unknown status from the form is not written to the URL", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents?status=quiet")

      render_change(view, "filter_change", %{"board_id" => "", "status" => "<script>"})

      assert_patch(view, ~p"/agents")
      assert view |> cards() |> Enum.sort() == ~w(Busy Slow)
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

      choose(view, %{"status" => "quiet"})
      assert view |> cards() |> Enum.sort() == ~w(Away Slow)

      choose(view, %{"board_id" => other.board.id})
      assert_patch(view, ~p"/agents?#{[board_id: other.board.id, status: "quiet"]}")
      assert cards(view) == ["Away"]

      choose(view, %{"board_id" => team.board.id, "status" => "active"})
      assert cards(view) == ["Busy"]
    end

    test "both are read from the URL", %{conn: conn, other: other} do
      {:ok, view, _html} = live(conn, ~p"/agents?#{[board_id: other.board.id, status: "quiet"]}")

      assert cards(view) == ["Away"]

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
      assert view |> cards() |> Enum.sort() == ~w(Away Slow)

      render_patch(view, ~p"/agents?#{[board_id: stranger.board.id]}")
      assert view |> cards() |> Enum.sort() == ~w(Away Busy Slow)
    end
  end

  describe "a status nobody is in" do
    test "shows a line that names it, for each status", %{conn: conn, team: team} do
      claim(team, "Plain", nil)
      {:ok, view, _html} = live(conn, ~p"/agents")

      for status <- Filters.statuses() do
        choose(view, %{"status" => Atom.to_string(status)})
        assert cards(view) == []
        assert has_element?(view, "[data-agents-roster-no-match=#{status}]")
        assert has_element?(view, @no_match, StatusFilter.label(status))
        refute has_element?(view, @no_agents)
      end

      choose(view, %{"status" => ""})
      refute has_element?(view, @no_match)
      assert cards(view) == ["Plain"]
    end

    test "an empty page keeps its own line", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents?status=silent")

      assert has_element?(view, @no_agents, "No agents have activity yet.")
      refute has_element?(view, @no_match)
    end

    test "the line goes once an agent is in it", %{conn: conn, team: team} do
      task = claim(team, "Busy", 0)
      {:ok, view, _html} = live(conn, ~p"/agents?status=failed_hook")
      assert has_element?(view, @no_match, "Failed hook")

      report(team, task, "Busy", [failed_hook()])

      assert cards(view) == ["Busy"]
      refute has_element?(view, @no_match)
    end
  end

  describe "an activity event" do
    setup %{team: team} do
      %{busy: claim(team, "Busy", 0), idle: claim(team, "Other", 0)}
    end

    test "takes a card out of the status its agent leaves", %{conn: conn, team: team, busy: busy} do
      {:ok, view, _html} = live(conn, ~p"/agents?status=active")
      assert view |> cards() |> Enum.sort() == ~w(Busy Other)

      report(team, busy, "Busy", [failed_hook()])

      assert cards(view) == ["Other"]
    end

    test "of a hidden agent brings no card", %{conn: conn, team: team, busy: busy} do
      claim(team, "Slow", 10)
      {:ok, view, _html} = live(conn, ~p"/agents?status=quiet")

      report(team, busy, "Busy", [%{"step" => "planner", "state" => "started"}])

      assert cards(view) == ["Slow"]
    end

    test "of a shown agent updates its card in place", %{conn: conn, team: team, busy: busy} do
      claim(team, "Slow", 10)
      {:ok, view, _html} = live(conn, ~p"/agents?status=active")

      report(team, busy, "Busy", [%{"step" => "planner", "state" => "started"}])

      assert view |> cards() |> Enum.sort() == ~w(Busy Other)
      assert has_element?(view, ~s([data-agent-name="Busy"] [data-agent-step-chip]))
    end
  end

  describe "the selected agent" do
    test "keeps its panel when the status hides its card, and gets its card back selected",
         %{conn: conn, team: team} do
      claim(team, "Busy", 0)
      claim(team, "Slow", 10)
      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-agent-name="Busy"])) |> render_click()

      choose(view, %{"status" => "quiet"})
      assert cards(view) == ["Slow"]
      assert has_element?(view, "[data-live-agent-panel]", "Busy")

      choose(view, %{"status" => ""})
      assert has_element?(view, ~s([data-agent-name="Busy"][data-agent-selected=true]))
    end

    test "choosing another does not bring back the hidden card", %{conn: conn, team: team} do
      claim(team, "Busy", 0)
      claim(team, "Slow", 10)
      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(~s([data-agent-name="Busy"])) |> render_click()
      choose(view, %{"status" => "quiet"})

      view |> element(~s([data-agent-name="Slow"])) |> render_click()

      assert cards(view) == ["Slow"]
      assert has_element?(view, "[data-live-agent-panel]", "Slow")
    end
  end
end
