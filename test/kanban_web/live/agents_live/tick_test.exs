defmodule KanbanWeb.AgentsLive.TickTest do
  @moduledoc """
  The 15-second tick of `/agents` and `/agents/live/:agent_key` (W3297): the
  signal lights move on with the time, from what the page has already read.

  Time passes here by moving the last signals the page holds into the past.
  """
  # Not async: the query counter is a global telemetry handler.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias KanbanWeb.AgentKey
  alias KanbanWeb.AgentsLive.Tick
  alias Phoenix.LiveView.Socket

  @agent "Claude Opus 5.5"
  @card ~s([data-agent-roster-card][data-agent-name="#{@agent}"])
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

    # `minutes` pass on the page with no message to it.
    defp pass(view, minutes) do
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

    defp age_task(%{last_signal_at: %DateTime{} = at} = task, minutes),
      do: %{task | last_signal_at: DateTime.add(at, -minutes, :minute)}

    defp age_task(task, _minutes), do: task

    defp silent_count(view),
      do: view |> element(~s([data-agents-fleet-health-stat="silent"])) |> render()

    defp panel_light?(view, state), do: has_element?(view, "#{@panel} [data-signal=#{state}]")
    defp card_light?(view, state), do: has_element?(view, "#{@card} [data-signal=#{state}]")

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

    test "AgentsLive tick turns an Active card Quiet after 2 minutes with no new message",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents")

      pass(view, 1)
      tick(view)
      assert card_light?(view, "active")

      pass(view, 1)
      tick(view)
      assert card_light?(view, "quiet")
      assert has_element?(view, @card, "last signal 2m ago")

      pass(view, 28)
      tick(view)
      assert card_light?(view, "silent")
    end

    test "AgentsLive tick runs no database query", %{conn: conn, user: user, team: team} do
      claim(team, "Codex")
      {:ok, view, _html} = live(conn, ~p"/agents?status=quiet")
      pass(view, 5)
      assert queries_of(view, fn -> send(view.pid, :tick) end) == []

      view |> element(@card) |> render_click()
      pass(view, 40)
      assert queries_of(view, fn -> send(view.pid, :tick) end) == []

      page = open_live(conn, user)
      pass(page, 5)
      assert queries_of(page, fn -> send(page.pid, :tick) end) == []
    end

    test "the card, the header counts, the filtered roster and the open panel move on one tick",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(@card) |> render_click()
      assert panel_light?(view, "active")
      before = silent_count(view)
      pass(view, 45)

      tick(view)

      assert card_light?(view, "silent")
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
      assert has_element?(view, @card)

      pass(view, 3)
      tick(view)

      refute has_element?(view, @card)
      assert has_element?(view, "[data-agents-roster-no-match=active]", "Active")
      assert assigns(view).status == :active
    end

    test "a card of an idle agent goes when it passes 24 hours, with no query",
         %{conn: conn, team: team, task: task} do
      done = team.board |> Columns.list_columns() |> Enum.find(&(&1.name == "Done"))
      at = :second |> DateTime.utc_now() |> DateTime.add(-86_000)
      times = [claimed_at: at, last_signal_at: at, completed_at: at]

      Task
      |> where([t], t.id == ^task.id)
      |> Repo.update_all(
        set:
          [
            column_id: done.id,
            status: :completed,
            completed_by_agent: @agent,
            completed_by_id: team.owner.id
          ] ++ times
      )

      {:ok, view, _html} = live(conn, ~p"/agents?status=idle")
      assert has_element?(view, @card)
      assert assigns(view).fleet_health.idle == 1

      # More than the limit has now passed since anything the agent did.
      :sys.replace_state(view.pid, fn state ->
        update_in(state.socket.assigns.task_sets.roster_tasks, fn tasks ->
          for task <- tasks,
              do:
                Map.merge(
                  task,
                  Map.new(times, fn {key, at} -> {key, DateTime.add(at, -1000)} end)
                )
        end)
      end)

      assert queries_of(view, fn -> send(view.pid, :tick) end) == []
      refute has_element?(view, @card)
      assert has_element?(view, "[data-agents-roster-empty]")
      assert assigns(view).fleet_health.idle == 0
    end

    test "a card comes in when its agent reaches the status", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents?status=silent")
      refute has_element?(view, @card)

      pass(view, 31)
      tick(view)

      assert card_light?(view, "silent")
      refute has_element?(view, "[data-agents-roster-no-match]")
    end

    test "the selected agent and its open section stay when it leaves the status",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents?status=active")
      view |> element(@card) |> render_click()
      render_click(view, "toggle_detail_section", %{"section" => "apps"})
      before = assigns(view)

      pass(view, 3)
      tick(view)

      refute has_element?(view, @card)
      assert panel_light?(view, "quiet")
      assert assigns(view).selected_agent == before.selected_agent
      assert assigns(view).expanded_detail_sections == before.expanded_detail_sections
      assert assigns(view).apps_view == before.apps_view
    end

    test "the selected card stays selected across a tick", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agents")
      view |> element(@card) |> render_click()

      tick(view)

      assert has_element?(view, "#{@card}[data-agent-selected=true]")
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

      assert card_light?(view, "active")
      assert has_element?(view, ~s([data-agent-name="Codex"] [data-signal=active]))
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

      assert has_element?(view, "[data-agents-roster-empty]")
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

    test "a replay has no timer", %{conn: conn, user: user, task: task} do
      key = AgentKey.encode({@agent, to_string(user.id)})
      {:ok, view, _html} = live(conn, ~p"/agents/live/#{key}/tasks/#{task.id}")

      refute view |> assigns() |> Map.has_key?(:tick_timer)
    end
  end
end
