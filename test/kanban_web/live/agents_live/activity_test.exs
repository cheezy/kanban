defmodule KanbanWeb.AgentsLive.ActivityTest do
  @moduledoc """
  What `/agents` and `/agents/live/:agent_key` do with a broadcast activity
  event (W3292): the tile, the open panel and the full page follow it
  without a query.
  """
  # Not async: the query counter is a global telemetry handler.
  use KanbanWeb.ConnCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.AgentActivityFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import KanbanWeb.AgentsLiveHelpers, only: [count_calls: 2, show_events: 1]
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.Agents
  alias Kanban.Agents.LivePanel
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.Task
  alias KanbanWeb.AgentKey
  alias KanbanWeb.AgentsLive.WaitingEvents
  alias KanbanWeb.AgentsLive.WallState

  @agent "Claude Opus 5.5"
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
    view |> element("[data-wall-tile] > [data-wall-open-panel]", @agent) |> render_click()
    view
  end

  defp tile(task), do: "#wall-tile-#{task.id}"

  defp open_page(conn, owner) do
    key = AgentKey.encode({@agent, to_string(owner.id)})
    {:ok, view, _html} = live(conn, ~p"/agents/live/#{key}")
    view
  end

  # The queries `view` itself runs while `fun` does and it applies the events of `fun`.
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

  # The panel's log once the events sent so far are applied.
  defp log(view) do
    for row <- view |> show_events() |> LazyHTML.from_document() |> LazyHTML.query(@log_row) do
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

  describe "the tile" do
    test "An agent_activity broadcast updates one tile with no Repo query",
         %{conn: conn, team: team, task: task} do
      other = team |> claim("Codex") |> tile()
      {:ok, view, _html} = live(conn, ~p"/agents")
      before = view |> element(other) |> render()

      sources =
        queries_of(view, fn -> report(team, task, [step("implementation", "started")]) end)

      assert sources == []
      assert has_element?(view, "#{tile(task)} [data-agent-step-chip][data-step=implementation]")
      assert view |> element(other) |> render() == before
    end

    test "keeps the open panel's tile selected",
         %{conn: conn, team: team, task: task} do
      view = open_panel(conn)
      report(team, task, [step("planner", "started")])
      show_events(view)

      assert has_element?(view, "#{tile(task)}[data-selected=true]")
    end

    test "An agent_event broadcast still schedules the debounced reload",
         %{conn: conn, team: team} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      added = claim(team, "Codex")
      refute has_element?(view, tile(added))
      assert :sys.get_state(view.pid).socket.assigns.refresh_scheduled?

      send(view.pid, :refresh_agents_data)
      assert has_element?(view, tile(added))
    end

    test "the counts are of the tiles as shown, also one not replaced since it went quiet",
         %{conn: conn, team: team, task: task} do
      quiet = claim(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents")
      before = :sys.get_state(view.pid).socket.assigns.fleet_health

      # Codex goes quiet in the sets the page holds, with no reload to show it.
      :sys.replace_state(view.pid, &go_quiet(&1, quiet.id))
      report(team, task, [step("planner", "started")])
      show_events(view)

      assert has_element?(view, "[data-agent-step-chip][data-step=planner]")
      assert :sys.get_state(view.pid).socket.assigns.fleet_health == before
    end

    test "a step report schedules no reload",
         %{conn: conn, team: team, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      report(team, task, [step("planner", "started")])
      show_events(view)

      refute :sys.get_state(view.pid).socket.assigns.refresh_scheduled?
    end

    test "an agent heard from again reloads neither the page nor the agent's own page",
         %{conn: conn, user: user, team: team} do
      {:ok, wall, _html} = live(conn, ~p"/agents")

      for view <- [wall, open_page(conn, user)] do
        heard = {:agent_event, %{kind: :heard, board_id: team.board.id}}
        assert queries_of(view, fn -> send(view.pid, heard) end) == []
        refute :sys.get_state(view.pid).socket.assigns.refresh_scheduled?
      end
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

    test "the agent's panel marks the step the agent is on",
         %{conn: conn, user: user, team: team, task: task} do
      steps = "#{@panel} [data-live-panel-part=steps]"
      highlighted = ~s|#{steps} li[style*="var(--st-doing-soft)"]|

      for {view, name} <- [{open_panel(conn), "planner"}, {open_page(conn, user), "reviewer"}] do
        report(team, task, [step(name, "started")])
        show_events(view)

        assert has_element?(view, "#{highlighted} [data-step-state]", "Running")
        html = view |> render() |> LazyHTML.from_document()

        for selector <- [highlighted, "#{steps} [aria-current=step]"] do
          assert html |> LazyHTML.query(selector) |> LazyHTML.attribute("data-step") == [name]
        end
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
        refute show_events(view) =~ "<script>alert(1)"
        assert has_element?(view, "#{@panel} [data-failing-command]", command)
      end
    end
  end

  describe "a failing command that holds a password" do
    test "an activity report with a password flag stores, broadcasts and shows only the redacted command",
         %{conn: conn, user: user, team: team, task: task} do
      views = [open_panel(conn), open_page(conn, user)]
      Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{team.board.id}")
      command = "dump --password hunter2 db"
      clean = "dump --password [redacted: password_flag] db"

      report(team, task, [
        step("after_doing", "failed", %{"attempt" => 1, "failed_command" => command})
      ])

      assert Repo.get_by!(ActivityEvent, task_id: task.id).failed_command == clean
      assert_receive {:agent_activity, %{failed_command: ^clean}}

      for view <- views do
        refute show_events(view) =~ "hunter2"
        assert has_element?(view, "#{@panel} [data-failing-command]", clean)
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
      gemini = tile(task)
      assert has_element?(view, gemini)

      {:ok, _} = Boards.remove_user_from_board(other.board, user, other.owner)
      report(other, task, [step("planner", "started")])
      show_events(view)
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
      show_events(view)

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

    test "an event arriving after the page reloaded without the task moves no tile or count",
         %{conn: conn, team: team, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      payload = stored(team, task, 1, "planner", "started")
      task |> fresh() |> Repo.delete!()
      send(view.pid, :refresh_agents_data)

      shown = fn ->
        for id <- ["#wall-grid", "[data-wall-stats]"], do: view |> element(id) |> render()
      end

      before = shown.()

      broadcast([payload])
      show_events(view)
      assert shown.() == before
    end

    test "an event for a task the page never loaded waits for the claim's reload",
         %{conn: conn, team: team} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      task = claim(team, "Codex")
      report(team, task, [step("planner", "started")])
      show_events(view)
      refute has_element?(view, tile(task))

      send(view.pid, :refresh_agents_data)
      assert has_element?(view, "#{tile(task)} [data-step=planner]")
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

  # The events that arrive close together are applied in one update (D526).
  describe "gathered events" do
    @updates {WallState, :apply_payloads, 2}
    @derived {Agents, :list_rolled_up_agents_from, 4}
    @panel_updates {LivePanel, :apply_events, 2}

    # What a page holds, without its own timer and the streams, which hold only the
    # changes of the last render.
    defp held(view) do
      view.pid
      |> :sys.get_state()
      |> then(& &1.socket.assigns)
      |> Map.drop([:streams, :tick_timer, :__changed__])
    end

    # The assigns that are not the same in both, by name.
    defp differing(one, other), do: for({key, value} <- one, other[key] != value, do: key)

    defp waiting(view), do: length(held(view)[:waiting_events] || [])

    # Runs `fun` while `view` takes no message, so all it sends waits in one mailbox.
    defp while_busy(view, fun) do
      :sys.suspend(view.pid)
      fun.()
      :sys.resume(view.pid)
    end

    # Waits, without applying the events itself, until the page shows `selector`.
    defp await_element(view, selector, tries \\ 500) do
      cond do
        has_element?(view, selector) -> :ok
        tries == 0 -> flunk("the page never showed #{selector}")
        true -> Process.sleep(10) && await_element(view, selector, tries - 1)
      end
    end

    # Adds an event every 10 ms until the timer fires, and gives how many joined.
    defp add_until_due(socket, joined \\ 0) do
      receive do
        :apply_events -> {socket, joined}
      after
        10 ->
          if joined == 200, do: flunk("later events put the update off")
          add_until_due(WaitingEvents.add(socket, {:later, joined}), joined + 1)
      end
    end

    test "activity: events that arrive together give one update",
         %{conn: conn, team: team, task: task} do
      view = open_panel(conn)
      payloads = for n <- 1..20, do: stored(team, task, n, "planner", "finished")

      {_html, calls} =
        count_calls([@updates, @derived, @panel_updates], fn ->
          while_busy(view, fn ->
            broadcast(payloads)
            send(view.pid, :apply_events)
          end)

          render(view)
        end)

      # One for the tile and one for the panel.
      assert calls == %{@updates => 1, @derived => 2, @panel_updates => 1}
      assert length(log(view)) == 20
    end

    # Each once worked out all the tasks of the name again, so one update took longer the
    # more people there were.
    test "people whose agents share a name are worked out together, once",
         %{conn: conn, team: team, task: task} do
      others =
        for _ <- 1..3 do
          member = user_fixture()
          {:ok, _} = Boards.add_user_to_board(team.board, member, :modify, team.owner)
          theirs = %{team | owner: member}
          {theirs, claim(theirs)}
        end

      held = [{team, task} | others]
      {:ok, view, _html} = live(conn, ~p"/agents")
      payloads = for {team, task} <- held, do: stored(team, task, 1, "planner", "started")
      assert payloads |> Enum.uniq_by(& &1.owner_key) |> length() == 4

      {_html, calls} =
        count_calls([@derived], fn ->
          while_busy(view, fn ->
            broadcast(payloads)
            send(view.pid, :apply_events)
          end)

          render(view)
        end)

      assert calls == %{@derived => 1}

      for {_team, task} <- held,
          do:
            assert(has_element?(view, "#{tile(task)} [data-agent-step-chip][data-step=planner]"))
    end

    test "activity: a single event is shown within the gathering time",
         %{conn: conn, user: user, team: team, task: task} do
      wall = open_panel(conn)
      page = open_page(conn, user)
      report(team, task, [step("planner", "started")])

      # Nothing but the page's own timer applies it here.
      await_element(wall, "#{tile(task)} [data-agent-step-chip][data-step=planner]")
      await_element(wall, "#{@panel} [data-activity-event=planner]")
      await_element(page, "#{@panel} [data-activity-event=planner]")
    end

    test "the timer of a lone event fires within half a second, once" do
      socket = WaitingEvents.add(%Phoenix.LiveView.Socket{}, :one)

      assert_receive :apply_events, 500
      assert {[:one], socket} = WaitingEvents.take(socket)
      assert {[], _socket} = WaitingEvents.take(socket)
      refute_receive :apply_events, 300
    end

    test "a steady stream shares the first event's timer and keeps its order" do
      socket = WaitingEvents.add(%Phoenix.LiveView.Socket{}, :first)
      {socket, joined} = add_until_due(socket)

      assert joined > 0
      assert {[:first | later], socket} = WaitingEvents.take(socket)
      assert later == for(n <- 0..(joined - 1), do: {:later, n})
      refute_receive :apply_events, 300

      # The next event to wait sets a timer again.
      WaitingEvents.add(socket, :next)
      assert_receive :apply_events, 500
    end

    test "activity: a late started event does not undo a finished one",
         %{conn: conn, user: user, team: team, task: task} do
      wall = open_panel(conn)
      page = open_page(conn, user)

      update = fn payloads ->
        broadcast(payloads)
        for view <- [wall, page], do: show_events(view)
      end

      check = fn step ->
        refute has_element?(wall, "#{tile(task)} [data-agent-step-chip][data-step=#{step}]")

        for view <- [wall, page] do
          assert [{^step, started}, {^step, finished}] = view |> log() |> Enum.take(-2)
          assert started == "running"
          refute finished == "running"
          refute has_element?(view, "#{@panel} [data-step=#{step}] [data-state-icon=running]")
        end
      end

      # Both in one update.
      update.([
        stored(team, task, 2, "planner", "finished"),
        stored(team, task, 1, "planner", "started")
      ])

      check.("planner")

      # The started one in a later update than the finished one.
      update.([stored(team, task, 4, "reviewer", "finished")])
      update.([stored(team, task, 3, "reviewer", "started")])
      check.("reviewer")
    end

    test "activity: waiting events for a lost board are dropped", %{conn: conn, user: user} do
      other = team(user_fixture())
      lost = team(other.owner)

      for %{board: board} <- [other, lost],
          do: {:ok, _} = Boards.add_user_to_board(board, user, :read_only, other.owner)

      [lost_task, kept_task] = for team <- [lost, other], do: claim(team)
      {:ok, wall, _html} = live(conn, ~p"/agents")
      page = open_page(conn, other.owner)

      failed = fn team, task, command ->
        extra = %{attempt: 1, failed_command: command}
        stored(team, task, 1, "after_doing", "failed", extra)
      end

      # Stored after the pages loaded, so only a broadcast can show them.
      payloads = [
        failed.(lost, lost_task, "mix lost.board"),
        failed.(other, kept_task, "mix kept.board")
      ]

      # Both pages take the events, then lose the board, then apply what waits.
      :sys.suspend(page.pid)

      while_busy(wall, fn ->
        broadcast(payloads)
        {:ok, _} = Boards.remove_user_from_board(lost.board, user, other.owner)
        send(wall.pid, :apply_events)
      end)

      :sys.resume(page.pid)

      for view <- [wall, page] do
        html = show_events(view)
        assert html =~ "mix kept.board"
        refute html =~ "mix lost.board"
        assert waiting(view) == 0
      end
    end

    test "activity: gathered events give the same result as one at a time",
         %{conn: conn, user: user, team: team, task: task} do
      codex = claim(team, "Codex (stride:task-runner)")
      deleted = claim(team, "Gemini")
      views = [open_panel(conn), open_panel(conn)]
      pages = [open_page(conn, user), open_page(conn, user)]

      retry = stored(team, task, 6, "after_doing", "started", %{attempt: 2})

      payloads = [
        stored(team, task, 1, "explorer", "started"),
        stored(team, codex, 3, "implementation", "finished"),
        stored(team, task, 4, "after_doing", "started", %{attempt: 1}),
        stored(team, codex, 2, "implementation", "started"),
        retry,
        stored(team, task, 5, "after_doing", "failed", %{attempt: 1, failed_command: "mix t"}),
        retry,
        stored(team, codex, 4, "before_review", "failed", %{attempt: 1, failed_command: "mix c"}),
        %{stored(team, deleted, 1, "planner", "started") | task_id: -1},
        stored(team, task, 2, "explorer", "finished")
      ]

      for [gathered, one_at_a_time] <- [views, pages] do
        start = held(gathered)

        for payload <- payloads do
          send(one_at_a_time.pid, {:agent_activity, payload})
          show_events(one_at_a_time)
        end

        while_busy(gathered, fn ->
          for payload <- payloads, do: send(gathered.pid, {:agent_activity, payload})
        end)

        show_events(gathered)

        refute held(gathered) == start
        assert differing(held(gathered), held(one_at_a_time)) == []
      end

      # The tiles are in a stream, so their order is read from the page.
      [first, second] =
        for view <- views do
          view
          |> render()
          |> LazyHTML.from_document()
          |> LazyHTML.query("[data-wall-tile]")
          |> LazyHTML.attribute("id")
        end

      assert length(first) == 3
      assert first == second
    end

    test "an event a reload has already read is shown once when it is applied",
         %{conn: conn, user: user, team: team, task: task} do
      wall = open_panel(conn)
      page = open_page(conn, user)

      :sys.suspend(page.pid)

      # The event waits, the page reads it with its data, and then it is applied.
      while_busy(wall, fn ->
        report(team, task, [step("planner", "started")])
        send(wall.pid, :refresh_agents_data)
        send(page.pid, :refresh)
      end)

      :sys.resume(page.pid)

      for view <- [wall, page] do
        assert log(view) == [{"planner", "running"}]
        assert waiting(view) == 0
      end

      # The latest activity is behind the panel.
      html = wall |> element("[data-wall-panel-close]") |> render_click()
      latest = LazyHTML.from_document(html)
      assert latest |> LazyHTML.query("[data-latest-entry=running]") |> Enum.count() == 1
      assert has_element?(wall, "#{tile(task)} [data-agent-step-chip][data-step=planner]")
    end

    test "events keep waiting through a tick and a closed panel",
         %{conn: conn, team: team, task: task} do
      view = open_panel(conn)

      while_busy(view, fn ->
        report(team, task, [step("planner", "started")])
        send(view.pid, :tick)
      end)

      view |> element("[data-wall-panel-close]") |> render_click()
      refute has_element?(view, @panel)
      show_events(view)
      assert has_element?(view, "#{tile(task)} [data-agent-step-chip][data-step=planner]")
    end
  end
end
