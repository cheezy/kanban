defmodule KanbanWeb.AgentsLive.TickTest do
  @moduledoc """
  The 15-second tick of `/agents` and `/agents/live/:agent_key` (W3297): the
  signal lights move on with the time, from what the page has already read and the last
  signals of the agents about to look Quiet or Silent (D541).

  Time passes here by moving the last signals the page holds into the past.
  """
  # Not async: the query counter is a global telemetry handler.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import ExUnit.CaptureLog
  import Kanban.AgentSessionsFixtures
  import Kanban.BoardsFixtures
  import Kanban.DevicesFixtures
  import Kanban.TasksFixtures
  import KanbanWeb.AgentsLiveHelpers, only: [show_events: 1]
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.AgentSession
  alias Kanban.Columns
  alias Kanban.Devices
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias KanbanWeb.AgentKey
  alias KanbanWeb.AgentsLive.AppsView
  alias KanbanWeb.AgentsLive.Tick
  alias Phoenix.LiveView.Socket

  @agent "Claude Opus 5.5"
  @tile "[data-wall-tile]"
  @panel "[data-live-agent-panel]"

  describe "Tick.schedule/1" do
    test "sends a tick in 15 seconds to a connected page" do
      %{assigns: %{tick_timer: timer}} = Tick.schedule(%Socket{transport_pid: self()})

      assert Process.read_timer(timer) in 14_000..15_000
      Process.cancel_timer(timer)
    end

    test "starts no timer on the static render" do
      assert Tick.schedule(%Socket{}).assigns.tick_timer == nil
    end

    test "replaces a tick still waiting" do
      first = Tick.schedule(%Socket{transport_pid: self()})
      second = Tick.schedule(first)

      assert Process.read_timer(first.assigns.tick_timer) == false
      assert is_integer(Process.read_timer(second.assigns.tick_timer))
      Process.cancel_timer(second.assigns.tick_timer)
    end
  end

  describe "the pages" do
    setup :register_and_log_in_user

    setup %{user: user} do
      board = ai_optimized_board_fixture(user)
      ready = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
      team = %{owner: user, board: board, ready: ready}
      %{team: team, task: claim(team, @agent)}
    end

    defp claim(team, name) do
      task = task_fixture(team.ready)
      {:ok, task, _} = Tasks.claim_next_task([], team.owner, team.board.id, task.identifier, name)
      signal(task)
      task
    end

    # A signal 2 seconds ago, as the roster's clock is cut to the second, on a
    # claim made before it: a signal older than its claim gives no light.
    defp signal(task) do
      now = DateTime.add(DateTime.utc_now(), -2)
      claimed = now |> DateTime.add(-3, :hour) |> DateTime.truncate(:second)

      Task
      |> where([t], t.id == ^task.id)
      |> Repo.update_all(set: [claimed_at: claimed, last_signal_at: now])
    end

    defp open_live(conn, owner) do
      key = AgentKey.encode({@agent, to_string(owner.id)})
      {:ok, view, _html} = live(conn, ~p"/agents/live/#{key}")
      view
    end

    defp assigns(view), do: :sys.get_state(view.pid).socket.assigns

    defp tick(view) do
      send(view.pid, :tick)
      render(view)
    end

    # `minutes` pass with no signal and no message to the page: in what the page holds
    # and in the tasks themselves, which it reads before a light turns.
    defp pass(view, minutes) do
      from(t in Task, where: not is_nil(t.last_signal_at))
      |> update([t],
        set: [
          last_signal_at: datetime_add(t.last_signal_at, ^(-minutes), "minute"),
          user_wait_started_at: datetime_add(t.user_wait_started_at, ^(-minutes), "minute")
        ]
      )
      |> Repo.update_all([])

      pass_on_page(view, minutes)
    end

    # `minutes` pass on the page alone: the agents went on sending heartbeats.
    defp pass_on_page(view, minutes) do
      :sys.replace_state(view.pid, fn state ->
        update_in(state.socket.assigns, &age_assigns(&1, minutes))
      end)
    end

    defp age_assigns(assigns, minutes) do
      Map.new(assigns, fn
        {:task_sets, sets} -> {:task_sets, age(sets, minutes)}
        {key, %{source: _} = panel} -> {key, update_in(panel.source.sets, &age(&1, minutes))}
        other -> other
      end)
    end

    defp age(sets, minutes) do
      aged = fn tasks -> Enum.map(tasks, &age_task(&1, minutes)) end
      %{sets | tasks: aged.(sets.tasks), roster_tasks: aged.(sets.roster_tasks)}
    end

    defp age_task(task, minutes) do
      earlier = &(&1 && DateTime.add(&1, -minutes, :minute))

      %{
        task
        | last_signal_at: earlier.(task.last_signal_at),
          user_wait_started_at: earlier.(task.user_wait_started_at)
      }
    end

    defp silent_count(view), do: view |> element("[data-wall-stat=silent]") |> render()

    defp open_panel(view),
      do: view |> element("#{@tile} > [data-wall-open-panel]", @agent) |> render_click()

    defp panel_light?(view, state), do: has_element?(view, "#{@panel} [data-signal=#{state}]")
    defp tile?(view), do: has_element?(view, @tile, @agent)

    defp tile_light?(view, state, agent \\ @agent),
      do: has_element?(view, "#{@tile}[data-signal=#{state}]", agent)

    # The queries `view` itself runs while `fun` does, up to its next render.
    defp queries_of(view, fun) do
      test = self()
      ref = make_ref()
      id = "w3297-tick-#{System.unique_integer([:positive])}"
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

    test "AgentsLive tick turns an Active tile Quiet after 2 minutes with no new message",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      pass(view, 1)
      tick(view)
      assert tile_light?(view, "active")

      pass(view, 1)
      tick(view)
      assert tile_light?(view, "quiet")
      assert has_element?(view, @tile, "last signal 2m ago")

      pass(view, 28)
      tick(view)
      assert tile_light?(view, "silent")
    end

    test "AgentsLive tick runs no database query while every agent is Active",
         %{conn: conn, user: user, team: team} do
      claim(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents")
      open_panel(view)
      page = open_live(conn, user)

      for view <- [view, page] do
        pass(view, 1)
        assert queries_of(view, fn -> send(view.pid, :tick) end) == []
      end
    end

    test "tick: several agents are read with one query",
         %{conn: conn, user: user, team: team} do
      for name <- ["Codex", "Gemini"], do: claim(team, name)
      {:ok, view, _html} = live(conn, ~p"/agents")
      open_panel(view)
      page = open_live(conn, user)

      for minutes <- [5, 40], view <- [view, page] do
        pass(view, minutes)
        assert queries_of(view, fn -> send(view.pid, :tick) end) == ["tasks"]
      end
    end

    test "tick: a heartbeating agent stays Active", %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      open_panel(view)
      page = open_live(conn, user)

      for minutes <- [2, 31] do
        for view <- [view, page] do
          pass_on_page(view, minutes)
          tick(view)
          assert panel_light?(view, "active")
        end

        assert tile_light?(view, "active")
        assert assigns(view).fleet_health.silent == 0
        refute has_element?(view, "#wall-needs-you #{@tile}")
      end
    end

    test "tick: an agent that is Quiet or Silent is Active again after a heartbeat",
         %{conn: conn, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      for {minutes, state} <- [{5, "quiet"}, {40, "silent"}] do
        pass(view, minutes)
        tick(view)
        assert tile_light?(view, state)

        heartbeat(task)
        tick(view)
        assert tile_light?(view, "active")
      end
    end

    test "tick: only the agent with a heartbeat stays Active", %{conn: conn, team: team} do
      other = claim(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents")

      pass(view, 40)
      heartbeat(other)
      tick(view)

      assert tile_light?(view, "silent")
      assert tile_light?(view, "active", "Codex")
    end

    test "tick: an agent with no signal turns Silent", %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      page = open_live(conn, user)

      pass(view, 31)
      pass_on_page(page, 31)
      tick(view)
      tick(page)

      assert tile_light?(view, "silent")
      assert has_element?(view, "#wall-needs-you #{@tile}")
      assert panel_light?(page, "silent")
    end

    # A claim that has sent nothing has no light. The page counts it as stuck after an
    # hour, whether it heard of the heartbeats since or not.
    test "tick: an agent whose heartbeats all came after the page opened is not Stuck",
         %{conn: conn, task: task} do
      set_times(task, claimed: 70, signal: 70)
      {:ok, view, _html} = live(conn, ~p"/agents")
      tick(view)
      assert Enum.map(assigns(view).agents, & &1.stuck) == [true]

      heartbeat(task)
      tick(view)

      assert Enum.map(assigns(view).agents, & &1.stuck) == [false]
      assert tile_light?(view, "active")
    end

    # One event works all the lights of its agent out again, between two ticks.
    test "tick: an event on one task leaves the agent's other, heartbeating task Active",
         %{conn: conn, team: team, task: task} do
      other = claim(team, @agent)
      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element("#wall-tile-#{task.id} > [data-wall-open-panel]") |> render_click()

      # The tick comes 10 seconds before the light would turn, and the event 20 later.
      seconds_pass_on_page(view, 110)
      heartbeat(other)
      tick(view)
      seconds_pass_on_page(view, 20)
      report(team, task)
      show_events(view)

      assert has_element?(view, "#wall-tile-#{task.id}[data-signal=active]")
      assert has_element?(view, "#wall-tile-#{other.id}[data-signal=active]")
      refute panel_light?(view, "quiet")
    end

    test "tick: the first heartbeat gives an agent its light, and its silence shows",
         %{conn: conn, user: user, task: task} do
      set_times(task, claimed: 40, signal: 40)
      {:ok, view, _html} = live(conn, ~p"/agents")
      page = open_live(conn, user)
      refute tile_light?(view, "active")

      set_times(task, claimed: 40, signal: 35)
      for view <- [view, page], do: tick(view)
      assert tile_light?(view, "silent")
      assert panel_light?(page, "silent")

      heartbeat(task)
      for view <- [view, page], do: tick(view)
      assert tile_light?(view, "active")
      assert panel_light?(page, "active")
    end

    test "tick: the last signal follows the heartbeats during a wait for the user",
         %{conn: conn, user: user, task: task} do
      Task
      |> where([t], t.id == ^task.id)
      |> Repo.update_all(
        set: [user_wait_kind: :question, user_wait_started_at: DateTime.utc_now(:second)]
      )

      page = open_live(conn, user)
      pass_on_page(page, 10)
      heartbeat(task)
      tick(page)

      assert panel_light?(page, "waiting_for_you")
      assert DateTime.diff(DateTime.utc_now(), assigns(page).content.header.last_signal_at) < 60
    end

    test "tick: a session between tasks stays while it reports and goes when it stops",
         %{conn: conn, user: user, team: team} do
      token = session_token_fixture(user, team.board)
      session = live_session_fixture(token, %{agent_name: "Solo"})
      # Another agent's session stays live, on the page and in the database.
      other = live_session_fixture(token, %{agent_name: "Other"})

      key = AgentKey.encode({"Solo", to_string(user.id)})
      {:ok, page, _html} = live(conn, ~p"/agents/live/#{key}")
      age_session = &DateTime.add(&1.last_signal_at, -31, :minute)

      age_page = fn ->
        :sys.replace_state(page.pid, fn state ->
          update_in(state.socket.assigns.content.source.sets.sessions, fn sessions ->
            Enum.map(
              sessions,
              &if(&1.id == session.id, do: %{&1 | last_signal_at: age_session.(&1)}, else: &1)
            )
          end)
        end)
      end

      age_page.()
      tick(page)
      assert [%{last_signal_at: at}] = assigns(page).content.header.between_tasks
      assert at == session.last_signal_at

      age_page.()

      AgentSession
      |> where([s], s.id == ^session.id)
      |> Repo.update_all(set: [last_signal_at: age_session.(session)])

      tick(page)
      assert Repo.get!(AgentSession, other.id).last_signal_at == other.last_signal_at
      assert assigns(page).content.header.between_tasks == []
      assert assigns(page).content.released
    end

    test "tick: what the apps see follows a light that turned", %{conn: conn, user: user} do
      page = open_live(conn, user)
      render_click(page, "toggle_section", %{"section" => AppsView.section()})
      assert {:ok, %{entry: %{stuck: false}}} = assigns(page).apps_view

      before = assigns(page).apps_view
      tick(page)
      assert assigns(page).apps_view == before

      pass(page, 40)
      tick(page)
      assert {:ok, %{entry: %{stuck: true}}} = assigns(page).apps_view
    end

    test "tick: what the apps see is not read while the section is closed",
         %{conn: conn, user: user} do
      page = open_live(conn, user)

      assert queries_of(page, fn -> send(page.pid, :tick) end) == []
      assert assigns(page).apps_view == nil
    end

    test "tick: what the apps see follows the viewer's devices",
         %{conn: conn, user: user} do
      page = open_live(conn, user)
      render_click(page, "toggle_section", %{"section" => AppsView.section()})
      assert has_element?(page, "[data-apps-view-version]", "released Stride app, version 1.0.0")

      scope = Scope.for_user(user)
      device = device_fixture(scope, %{app_version: "1.1.0"})
      tick(page)
      assert has_element?(page, "[data-apps-view-version]", "What version 1.1.0")

      {:ok, _} = Devices.revoke_device(scope, device)
      tick(page)
      assert has_element?(page, "[data-apps-view-version]", "released Stride app, version 1.0.0")
    end

    test "tick: what the apps see follows a session to its next hook and into silence",
         %{conn: conn, user: user, team: team} do
      token = session_token_fixture(user, team.board)
      between = %{agent_name: "Solo", session_key: session_key()}
      session = live_session_fixture(token, Map.put(between, :activity, "after_review"))
      key = AgentKey.encode({"Solo", to_string(user.id)})
      {:ok, page, _html} = live(conn, ~p"/agents/live/#{key}")
      render_click(page, "toggle_section", %{"section" => AppsView.section()})
      assert has_element?(page, "[data-apps-view-field=current_task]", "Running after_review")

      live_session_fixture(token, Map.put(between, :activity, "after_goal"))
      tick(page)
      assert has_element?(page, "[data-apps-view-field=current_task]", "Running after_goal")

      silent_at = DateTime.add(DateTime.utc_now(), -silent_seconds() - 60)

      AgentSession
      |> where([s], s.id == ^session.id)
      |> Repo.update_all(set: [last_signal_at: silent_at])

      tick(page)
      refute has_element?(page, "[data-apps-view-field=current_task]", "Running")
    end

    test "tick: what the apps see leads with the task that time makes the most urgent",
         %{conn: conn, user: user, team: team, task: early} do
      late = claim(team, @agent)
      silent_at = DateTime.add(DateTime.utc_now(), -40, :minute)

      silence = fn task ->
        Task |> where(id: ^task.id) |> Repo.update_all(set: [last_signal_at: silent_at])
      end

      earlier = :second |> DateTime.utc_now() |> DateTime.add(-4, :hour)
      Task |> where(id: ^early.id) |> Repo.update_all(set: [claimed_at: earlier])

      silence.(late)
      page = open_live(conn, user)
      render_click(page, "toggle_section", %{"section" => AppsView.section()})
      assert has_element?(page, "[data-apps-view-field=current_task]", late.identifier)

      silence.(early)
      tick(page)
      assert has_element?(page, "[data-apps-view-field=current_task]", early.identifier)
    end

    test "tick: a failed read keeps what is shown and tries again",
         %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      page = open_live(conn, user)
      pass(view, 40)
      pass_on_page(page, 40)

      log =
        capture_log(fn ->
          without_signals(fn ->
            for view <- [view, page] do
              tick(view)
              assert is_integer(Process.read_timer(assigns(view).tick_timer))
            end

            assert tile_light?(view, "active")
            assert panel_light?(page, "active")
          end)
        end)

      assert log =~ "[AgentsLive] load failed"

      tick(view)
      tick(page)
      assert tile_light?(view, "silent")
      assert panel_light?(page, "silent")
    end

    test "Agents page: the open page and a fresh one agree after 31 minutes of heartbeats",
         %{conn: conn, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      pass(view, 31)
      heartbeat(task)
      tick(view)
      {:ok, fresh, _html} = live(conn, ~p"/agents")

      for view <- [view, fresh] do
        assert tile_light?(view, "active")
        assert has_element?(view, @tile, "last signal just now")
      end

      assert assigns(view).fleet_health == assigns(fresh).fleet_health
      assert assigns(view).needs_you_count == assigns(fresh).needs_you_count
    end

    # A report of the claim's agent with nothing but a heartbeat, which no page hears of.
    defp heartbeat(task) do
      Task
      |> where([t], t.id == ^task.id)
      |> Repo.update_all(set: [last_signal_at: DateTime.utc_now()])
    end

    defp report(team, task) do
      params = %{
        "claim_id" => task.claim_id,
        "agent_name" => @agent,
        "events" => [%{"step" => "implementation", "state" => "started"}]
      }

      task = Task |> Repo.get!(task.id) |> Repo.preload(:column)
      {:ok, _} = team.owner |> Scope.for_user() |> AgentActivity.record_events(task, params)
    end

    defp seconds_pass_on_page(view, seconds) do
      earlier = &%{&1 | last_signal_at: DateTime.add(&1.last_signal_at, -seconds)}

      :sys.replace_state(view.pid, fn state ->
        update_in(state.socket.assigns, fn assigns ->
          assigns
          |> update_in([:task_sets, :roster_tasks], &Enum.map(&1, earlier))
          |> update_in([:agent_panel, :source, :sets, :roster_tasks], &Enum.map(&1, earlier))
        end)
      end)
    end

    defp set_times(task, claimed: claimed, signal: signal) do
      now = DateTime.utc_now()
      ago = &DateTime.add(now, -&1, :minute)

      Task
      |> where([t], t.id == ^task.id)
      |> Repo.update_all(
        set: [
          claimed_at: claimed |> ago.() |> DateTime.truncate(:second),
          last_signal_at: ago.(signal)
        ]
      )
    end

    # Runs `fun` while the last signals cannot be read.
    defp without_signals(fun) do
      Repo.query!("ALTER TABLE tasks RENAME COLUMN last_signal_at TO last_signal_gone")
      fun.()
    after
      Repo.query!("ALTER TABLE tasks RENAME COLUMN last_signal_gone TO last_signal_at")
    end

    test "the tile, the counts and the open panel move on one tick", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      open_panel(view)
      assert panel_light?(view, "active")
      before = silent_count(view)
      pass(view, 45)

      tick(view)

      assert tile_light?(view, "silent")
      assert panel_light?(view, "silent")
      refute silent_count(view) == before
      assert assigns(view).fleet_health.silent == 1
    end

    test "a load shows the same lights as the tick before it", %{conn: conn, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      for minutes <- [5, 40] do
        pass(view, minutes)
        tick(view)
        ticked = assigns(view)

        at = Enum.find(ticked.task_sets.roster_tasks, &(&1.id == task.id)).last_signal_at

        Task
        |> where([t], t.id == ^task.id)
        |> Repo.update_all(set: [last_signal_at: at])

        send(view.pid, :refresh_agents_data)
        render(view)
        loaded = assigns(view)

        assert loaded.fleet_health == ticked.fleet_health

        assert Enum.map(loaded.agents, &{&1.name, &1.signal, &1.status}) ==
                 Enum.map(ticked.agents, &{&1.name, &1.signal, &1.status})
      end
    end

    test "the status filter follows the tick, and its line names the status left empty",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents?status=active")
      assert tile?(view)

      pass(view, 3)
      tick(view)

      refute tile?(view)
      assert has_element?(view, "#wall-empty", "Active")
      assert assigns(view).status == :active
    end

    test "a tile comes in when its agent reaches the status", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents?status=silent")
      refute tile?(view)

      pass(view, 31)
      tick(view)

      assert tile_light?(view, "silent")
      refute has_element?(view, "#wall-empty")
    end

    test "the selected agent stays when it leaves the status", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents?status=active")
      open_panel(view)
      before = assigns(view)

      pass(view, 3)
      tick(view)

      refute tile?(view)
      assert panel_light?(view, "quiet")
      assert assigns(view).selected_agent == before.selected_agent
    end

    test "A tick racing an agent_event refresh leaves the newer data on the page",
         %{conn: conn, team: team, task: task} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      pass(view, 45)
      signal(task)
      claim(team, "Codex")

      # The refresh is served between two ticks.
      send(view.pid, :tick)
      send(view.pid, :refresh_agents_data)
      tick(view)

      assert tile_light?(view, "active")
      assert tile_light?(view, "active", "Codex")
    end

    test "a tick keeps a refresh that is still waiting", %{conn: conn, team: team} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      send(
        view.pid,
        {:agent_event,
         %{
           kind: :claim,
           task_id: 0,
           board_id: team.board.id,
           agent_name: "x",
           at: DateTime.utc_now()
         }}
      )

      tick(view)

      assert assigns(view).refresh_scheduled?
    end

    test "each tick sets the next one", %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      for view <- [view, open_live(conn, user)] do
        first = assigns(view).tick_timer
        assert is_reference(first)

        tick(view)

        second = assigns(view).tick_timer
        assert is_reference(second)
        refute second == first
      end
    end

    test "the static render starts no timer", %{user: user} do
      params = %{"agent_key" => AgentKey.encode({@agent, to_string(user.id)})}

      for {page, action} <- [{KanbanWeb.AgentsLive, :index}, {KanbanWeb.AgentsLive.Live, :show}] do
        assigns = %{
          __changed__: %{},
          current_scope: Scope.for_user(user),
          timezone: "Etc/UTC",
          live_action: action
        }

        socket = %Socket{
          assigns: assigns,
          private: %{live_temp: %{}, lifecycle: %Phoenix.LiveView.Lifecycle{}}
        }

        {:ok, socket} = page.mount(params, %{}, socket)

        assert socket.assigns[:tick_timer] == nil
      end
    end

    test "a page with no agents ticks on", %{conn: conn, task: task} do
      Task |> Repo.get!(task.id) |> Repo.delete!()
      {:ok, view, _html} = live(conn, ~p"/agents")

      tick(view)

      assert has_element?(view, "#wall-empty")
      assert is_reference(assigns(view).tick_timer)
    end

    test "the live agent page's light moves on the tick", %{conn: conn, user: user} do
      view = open_live(conn, user)
      assert panel_light?(view, "active")

      pass(view, 3)
      tick(view)
      assert panel_light?(view, "quiet")

      pass(view, 30)
      tick(view)
      assert panel_light?(view, "silent")
    end

    # The time passes in what the page holds, so only the page's own tick can move the
    # text: the panel's map is the same before and after it.
    test "the time of a wait moves on by itself, on the tile and in the panel",
         %{conn: conn, user: user, task: task} do
      wait_for_user(task)
      {:ok, view, _html} = live(conn, ~p"/agents")
      open_panel(view)
      page = open_live(conn, user)

      for {view, places} <- [{view, [@tile, @panel]}, {page, [@panel]}] do
        for place <- places, do: assert(wait_age?(view, place, "just now"))

        pass_unseen(view, 3)
        tick(view)

        for place <- places do
          assert wait_age?(view, place, "3m ago"), "#{place} did not move on"
          assert has_element?(view, "#{place} [data-signal=waiting_for_you]")
        end
      end
    end

    # Edge case: the claim ran out while the agent waited.
    test "a wait whose claim runs out leaves the tile and the panel on the tick",
         %{conn: conn, task: task} do
      wait_for_user(task)
      {:ok, view, _html} = live(conn, ~p"/agents")
      open_panel(view)
      assert has_element?(view, "#wall-needs-you #{@tile} [data-user-wait]")

      update_held(view, &%{&1 | claim_expires_at: ~U[2026-01-01 00:00:00Z]})
      tick(view)

      refute has_element?(view, "[data-user-wait]")
      refute has_element?(view, "[data-signal=waiting_for_you]")
      assert has_element?(view, "#wall-working #{@tile}")
    end

    defp wait_for_user(task) do
      set = [
        user_wait_kind: :question,
        user_wait_started_at: DateTime.utc_now(),
        claim_expires_at: :second |> DateTime.utc_now() |> DateTime.add(4, :hour)
      ]

      Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: set)
    end

    defp wait_age?(view, place, age),
      do: has_element?(view, "#{place} [data-user-wait-age]", age)

    # `minutes` pass, and the panel is what a refresh after them gives: equal to what
    # the next tick works out, as it is when only the clock has moved.
    defp pass_unseen(view, minutes) do
      pass(view, minutes)

      :sys.replace_state(view.pid, fn state ->
        update_in(state.socket.assigns, fn assigns ->
          Map.new(assigns, fn
            {key, %{source: _} = panel} -> {key, Kanban.Agents.LivePanel.refresh(panel)}
            other -> other
          end)
        end)
      end)
    end

    defp update_held(view, fun) do
      change = fn sets ->
        %{sets | tasks: Enum.map(sets.tasks, fun), roster_tasks: Enum.map(sets.roster_tasks, fun)}
      end

      :sys.replace_state(view.pid, fn state ->
        update_in(state.socket.assigns, fn assigns ->
          Map.new(assigns, fn
            {:task_sets, sets} -> {:task_sets, change.(sets)}
            {key, %{source: _} = panel} -> {key, update_in(panel.source.sets, change)}
            other -> other
          end)
        end)
      end)
    end

    test "a replay has no timer", %{conn: conn, user: user, task: task} do
      key = AgentKey.encode({@agent, to_string(user.id)})
      {:ok, view, _html} = live(conn, ~p"/agents/live/#{key}/tasks/#{task.id}")

      refute view |> assigns() |> Map.has_key?(:tick_timer)
    end
  end
end
