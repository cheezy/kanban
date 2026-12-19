defmodule KanbanWeb.AgentsLive.ActivityTest do
  @moduledoc """
  What `/agents` and `/agents/live/:agent_key` do with a broadcast activity
  event (W3292): the roster card, the open panel and the full page follow it
  without a query.
  """
  # Not async: the query counter is a global telemetry handler.
  use KanbanWeb.ConnCase, async: false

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
  alias KanbanWeb.AgentKey

  @agent "Claude Opus 5.5"
  @card ~s([data-agent-roster-card][data-agent-name="#{@agent}"])
  @panel "[data-live-agent-panel]"
  @log_row "[data-activity-log] [data-activity-event]"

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

  defp claim(team, agent \\ @agent) do
    task = task_fixture(team.cols["Ready"])

    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], team.owner, team.board.id, task.identifier, agent)

    claimed
  end

  defp fresh(task), do: Task |> Repo.get!(task.id) |> Repo.preload(:column)

  defp report(team, task, events) do
    params = %{"claim_id" => task.claim_id, "agent_name" => @agent, "events" => events}

    {:ok, _} =
      team.owner |> Scope.for_user() |> AgentActivity.record_events(fresh(task), params)
  end

  defp step(name, state, extra \\ %{}), do: Map.merge(%{"step" => name, "state" => state}, extra)

  # The payload of an event stored `seconds` after the claim, not broadcast.
  defp stored(team, task, seconds, step, state, extra \\ %{}) do
    at = DateTime.add(task.claimed_at, seconds)
    attrs = %{step: step, state: state, occurred_at: at, reason: nil, reason_code: nil}

    task
    |> activity_event_fixture(Map.merge(attrs, extra), team.owner)
    |> ActivityPayload.build(fresh(task))
  end

  defp broadcast(payloads), do: Enum.each(payloads, &Broadcaster.broadcast_agent_activity/1)

  # `/agents` with the agent's panel open, and the agent's own page.
  defp open_panel(conn) do
    {:ok, view, _html} = live(conn, ~p"/agents")
    view |> element(@card) |> render_click()
    view
  end

  defp open_page(conn, owner) do
    key = AgentKey.encode({@agent, to_string(owner.id)})
    {:ok, view, _html} = live(conn, ~p"/agents/live/#{key}")
    view
  end

  # The queries `view` itself runs while `fun` does, up to its next render.
  defp queries_of(view, fun) do
    test = self()
    ref = make_ref()
    id = "w3292-#{System.unique_integer([:positive])}"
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

  defp log(view) do
    for row <- view |> render() |> LazyHTML.from_document() |> LazyHTML.query(@log_row) do
      {attribute(row, "data-activity-event"), attribute(row, "data-state")}
    end
  end

  defp attribute(row, name), do: row |> LazyHTML.attribute(name) |> List.first()

  # The held sets as they look once the task's agent has been silent for days.
  defp go_quiet(state, task_id) do
    long_ago = DateTime.add(DateTime.utc_now(), -3, :day)

    update_in(state.socket.assigns.task_sets.roster_tasks, fn tasks ->
      Enum.map(tasks, fn
        %{id: ^task_id} = task -> %{task | claimed_at: long_ago, last_signal_at: long_ago}
        task -> task
      end)
    end)
  end

  defp hook_state(view, hook) do
    view
    |> render()
    |> LazyHTML.from_document()
    |> LazyHTML.query("#{@panel} [data-hook-run=#{hook}]")
    |> LazyHTML.attribute("data-state")
  end

  describe "the roster card" do
    test "An agent_activity broadcast updates one roster card with no Repo query",
         %{conn: conn, team: team, task: task} do
      claim(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents")
      other = ~s([data-agent-roster-card][data-agent-name="Codex"])
      before = view |> element(other) |> render()

      sources =
        queries_of(view, fn -> report(team, task, [step("implementation", "started")]) end)

      assert sources == []
      assert has_element?(view, "#{@card} [data-agent-step-chip][data-step=implementation]")
      assert view |> element(other) |> render() == before
    end

    test "shows a failed hook and moves ahead of the working agents, with no query",
         %{conn: conn, team: team, task: task} do
      claim(team, "Codex")
      report(team, task, [step("implementation", "started")])
      {:ok, view, _html} = live(conn, ~p"/agents")

      failed =
        step("after_doing", "failed", %{"attempt" => 1, "failed_command" => "mix test"})

      assert queries_of(view, fn -> report(team, task, [failed]) end) == []

      assert has_element?(view, "#{@card} [data-hook=after_doing][data-state=failed]")
      assert has_element?(view, "#agents-roster > :first-child#{@card}")

      assert view
             |> render()
             |> LazyHTML.from_document()
             |> LazyHTML.query("[data-agent-roster-card]")
             |> Enum.count() == 2
    end

    test "keeps the open panel's card selected",
         %{conn: conn, team: team, task: task} do
      view = open_panel(conn)
      report(team, task, [step("planner", "started")])

      assert has_element?(view, "#{@card}[data-agent-selected=true]")
    end

    test "An agent_event broadcast still schedules the debounced reload",
         %{conn: conn, team: team} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      refute has_element?(view, ~s([data-agent-name="Codex"]))

      claim(team, "Codex")
      refute has_element?(view, ~s([data-agent-name="Codex"]))
      assert :sys.get_state(view.pid).socket.assigns.refresh_scheduled?

      send(view.pid, :refresh_agents_data)
      assert has_element?(view, ~s([data-agent-name="Codex"]))
    end

    test "the header counts the cards as shown, also one not replaced since it went quiet",
         %{conn: conn, team: team, task: task} do
      quiet = claim(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents")
      before = :sys.get_state(view.pid).socket.assigns.fleet_health

      # Codex goes quiet in the sets the page holds, with no reload to show it.
      :sys.replace_state(view.pid, &go_quiet(&1, quiet.id))
      report(team, task, [step("planner", "started")])

      assert has_element?(view, "[data-agent-step-chip][data-step=planner]")
      assert :sys.get_state(view.pid).socket.assigns.fleet_health == before
    end

    test "a step report schedules no reload",
         %{conn: conn, team: team, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      report(team, task, [step("planner", "started")])

      refute :sys.get_state(view.pid).socket.assigns.refresh_scheduled?
    end
  end

  describe "the open panel and the agent's page" do
    test "append the event and update the tracker and hooks, with no query",
         %{conn: conn, user: user, team: team, task: task} do
      for view <- [open_panel(conn), open_page(conn, user)] do
        failed =
          step("after_doing", "failed", %{"attempt" => 1, "failed_command" => "mix credo"})

        before = log(view)
        events = [step("implementation", "started"), failed]

        assert queries_of(view, fn -> report(team, task, events) end) == []

        assert log(view) ==
                 before ++ [{"implementation", "running"}, {"after_doing", "failed"}]

        assert has_element?(view, "#{@panel} [data-step=implementation]")

        assert has_element?(
                 view,
                 "#{@panel} [data-hook-run=after_doing] [data-failing-command]",
                 "mix credo"
               )
      end
    end

    test "two viewers, one on each, both follow one report",
         %{conn: conn, user: user, team: team, task: task} do
      views = [open_panel(conn), open_page(conn, user)]
      report(team, task, [step("planner", "started")])

      for view <- views, do: assert(log(view) == [{"planner", "running"}])
    end

    test "Two events delivered out of order render in occurred_at order",
         %{conn: conn, user: user, team: team, task: task} do
      views = [open_panel(conn), open_page(conn, user)]

      broadcast([
        stored(team, task, 2, "planner", "finished"),
        stored(team, task, 1, "planner", "started")
      ])

      for view <- views do
        assert [{"planner", _started}, {"planner", finished}] = log(view)
        refute finished == "running"
        refute has_element?(view, "#{@panel} [data-step=planner] [data-state-icon=running]")
      end
    end

    test "a retried hook's late start does not leave it running",
         %{conn: conn, user: user, team: team, task: task} do
      views = [open_panel(conn), open_page(conn, user)]

      payloads = [
        stored(team, task, 1, "after_doing", "started", %{attempt: 1}),
        stored(team, task, 2, "after_doing", "failed", %{attempt: 1}),
        stored(team, task, 3, "after_doing", "started", %{attempt: 2}),
        stored(team, task, 4, "after_doing", "finished", %{attempt: 2})
      ]

      broadcast(Enum.reverse(payloads))

      for view <- views do
        assert length(log(view)) == 4
        refute "running" in hook_state(view, "after_doing")
        assert length(hook_state(view, "after_doing")) == 2
      end
    end

    test "an event delivered twice is shown once",
         %{conn: conn, user: user, team: team, task: task} do
      views = [open_panel(conn), open_page(conn, user)]
      payload = stored(team, task, 1, "planner", "started")
      broadcast([payload, payload])

      for view <- views, do: assert(length(log(view)) == 1)
    end

    test "a failing command is shown escaped",
         %{conn: conn, user: user, team: team, task: task} do
      views = [open_panel(conn), open_page(conn, user)]
      command = "echo <script>alert(1)</script>"

      report(team, task, [
        step("after_doing", "failed", %{"attempt" => 1, "failed_command" => command})
      ])

      for view <- views do
        refute render(view) =~ "<script>alert(1)"
        assert has_element?(view, "#{@panel} [data-failing-command]", command)
      end
    end
  end

  describe "a burst of 20 events in one report" do
    setup %{conn: conn, user: user, team: team, task: task} do
      views = [open_panel(conn), open_page(conn, user)]
      events = for _ <- 1..10, state <- ~w(started finished), do: step("planner", state)
      %{views: views, report: fn -> report(team, task, events) end}
    end

    test "is shown whole, in order", %{views: views, report: report} do
      report.()

      for view <- views do
        log = log(view)
        assert length(log) == 20
        assert log |> Enum.take_every(2) |> Enum.uniq() |> length() == 1
      end
    end

    test "runs no query on either page", %{views: views, report: report} do
      for view <- views, do: assert(queries_of(view, report) == [])
    end

    test "leaves the same panel a reload gives",
         %{conn: conn, user: user, views: [_panel, page], report: report} do
      report.()

      assert log(page) == log(open_page(conn, user))
    end
  end

  describe "a board the viewer does not see" do
    test "A payload for an unsubscribed board changes nothing",
         %{conn: conn, user: user, team: team, task: task} do
      views = [open_panel(conn), open_page(conn, user)]
      payload = stored(team, task, 1, "planner", "started")

      for view <- views do
        before = log(view)
        send(view.pid, {:agent_activity, %{payload | board_id: -1}})
        assert log(view) == before
        refute has_element?(view, "[data-agent-step-chip][data-step=planner]")
      end
    end

    test "another team's report reaches neither page", %{conn: conn, user: user} do
      other = team(user_fixture())
      task = claim(other)
      views = [open_panel(conn), open_page(conn, user)]
      report(other, task, [step("planner", "started")])

      for view <- views, do: assert(log(view) == [])
    end
  end

  describe "a viewer who loses the board while subscribed" do
    setup %{conn: conn, user: user} do
      other = team(user_fixture())
      {:ok, _} = Boards.add_user_to_board(other.board, user, :read_only, other.owner)
      %{other: other, conn: conn}
    end

    test "sees nothing of later reports on /agents", %{conn: conn, user: user, other: other} do
      task = claim(other, "Gemini")
      {:ok, view, _html} = live(conn, ~p"/agents")
      gemini = ~s([data-agent-roster-card][data-agent-name="Gemini"])
      assert has_element?(view, gemini)

      {:ok, _} = Boards.remove_user_from_board(other.board, user, other.owner)
      report(other, task, [step("planner", "started")])
      refute has_element?(view, "[data-agent-step-chip][data-step=planner]")

      send(view.pid, :refresh_agents_data)
      refute has_element?(view, gemini)
    end

    test "a payload already in the mailbox is not applied either",
         %{conn: conn, user: user, other: other} do
      task = claim(other, "Gemini")
      {:ok, view, _html} = live(conn, ~p"/agents")
      payload = stored(other, task, 1, "planner", "started")

      {:ok, _} = Boards.remove_user_from_board(other.board, user, other.owner)
      send(view.pid, {:agent_activity, payload})

      refute has_element?(view, "[data-agent-step-chip][data-step=planner]")
    end

    test "the agent's page stops following the lost board and keeps the other",
         %{conn: conn, user: user, other: other} do
      second = team(other.owner)
      {:ok, _} = Boards.add_user_to_board(second.board, user, :read_only, other.owner)
      kept = claim(other)
      lost = claim(second)
      view = open_page(conn, other.owner)

      {:ok, _} = Boards.remove_user_from_board(second.board, user, other.owner)
      report(second, lost, [step("planner", "started")])
      assert log(view) == []

      report(other, kept, [step("explorer", "started")])
      assert log(view) == [{"explorer", "running"}]
    end
  end

  describe "a task deleted after its event was broadcast" do
    test "both pages take the event and live on",
         %{conn: conn, user: user, team: team, task: task} do
      views = [open_panel(conn), open_page(conn, user)]
      payload = stored(team, task, 1, "planner", "started")
      task |> fresh() |> Repo.delete!()
      broadcast([payload])

      for view <- views, do: assert(log(view) == [{"planner", "running"}])
    end

    test "an event arriving after the page reloaded without the task changes nothing",
         %{conn: conn, team: team, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      payload = stored(team, task, 1, "planner", "started")
      task |> fresh() |> Repo.delete!()
      send(view.pid, :refresh_agents_data)
      before = render(view)

      broadcast([payload])
      assert render(view) == before
    end

    test "an event for a task the page never loaded waits for the claim's reload",
         %{conn: conn, team: team} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      task = claim(team, "Codex")
      report(team, task, [step("planner", "started")])
      refute has_element?(view, ~s([data-agent-name="Codex"]))

      send(view.pid, :refresh_agents_data)
      assert has_element?(view, ~s([data-agent-name="Codex"] [data-step=planner]))
    end
  end

  describe "the agent's page" do
    test "reloads once for a burst of agent events that are not steps",
         %{conn: conn, user: user, team: team} do
      view = open_page(conn, user)
      task = claim(team)
      claim(team)
      refute has_element?(view, "[data-live-panel-task=#{task.identifier}]")
      assert :sys.get_state(view.pid).socket.assigns.refresh_scheduled?

      send(view.pid, :refresh)
      assert has_element?(view, "[data-live-panel-task=#{task.identifier}]")
      refute :sys.get_state(view.pid).socket.assigns.refresh_scheduled?
    end

    test "keeps what it shows when a reload fails in the database",
         %{conn: conn, user: user, team: team, task: task} do
      view = open_page(conn, user)
      report(team, task, [step("planner", "started")])
      assert log(view) == [{"planner", "running"}]

      # Shadows the real table in this test's transaction, so the read fails.
      Repo.query!("CREATE TEMPORARY TABLE tasks (shadow integer)")

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          send(view.pid, :refresh)
          render(view)
        end)

      assert log =~ "keeping last-good data"
      assert log(view) == [{"planner", "running"}]
      assert render(view) =~ "Agent data could not be refreshed just now."
      refute :sys.get_state(view.pid).socket.assigns.refresh_scheduled?
    end

    test "reads again on a step while the apps section is open, not otherwise",
         %{conn: conn, user: user, team: team, task: task} do
      view = open_page(conn, user)
      report(team, task, [step("explorer", "started")])
      refute :sys.get_state(view.pid).socket.assigns.refresh_scheduled?

      view |> element("[data-live-panel-section-toggle=apps]") |> render_click()
      report(team, task, [step("planner", "started")])
      assert :sys.get_state(view.pid).socket.assigns.refresh_scheduled?
    end

    test "an earlier task's replay does not follow live events",
         %{conn: conn, user: user, team: team, task: task} do
      report(team, task, [step("explorer", "started")])

      task
      |> fresh()
      |> Ecto.Changeset.change(
        column_id: team.cols["Done"].id,
        status: :completed,
        completed_at: DateTime.utc_now(:second),
        completed_by_agent: @agent,
        completed_by_id: user.id
      )
      |> Repo.update!()

      key = AgentKey.encode({@agent, to_string(user.id)})
      {:ok, view, _html} = live(conn, ~p"/agents/live/#{key}/tasks/#{task.id}")
      before = log(view)
      broadcast([stored(team, task, 1, "planner", "started")])

      assert length(before) == 1
      assert log(view) == before
    end
  end
end
