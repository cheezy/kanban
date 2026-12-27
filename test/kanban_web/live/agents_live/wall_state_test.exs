defmodule KanbanWeb.AgentsLive.WallStateTest do
  @moduledoc """
  What the wall sends of its tiles when they change (W3301): only the tiles that
  changed, a moved tile at its new place, and the whole wall when the tiles that
  did not change moved too. And which tiles it holds when a tile's signal changes
  while a status is chosen (W3338), without a page. And the counts of its stat
  cards (W3339), for the viewer's boards and day. And the
  entries of its Latest activity panel (W3341). And the cards of sessions between
  tasks (W3342). And the agents of its idle strip (W3343). And the goal and target
  its tiles name (W3344). And which edits of a task make the page read again (D538).
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.AgentActivityFixtures
  import Kanban.AgentSessionsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.AgentActivity.Sessions
  alias Kanban.Agents.Agent
  alias Kanban.Agents.FinishedToday
  alias Kanban.Agents.LivePanel
  alias Kanban.Agents.LiveRoster
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Schemas.Task.KeyFile
  alias Kanban.Targets
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias Kanban.Timezone
  alias KanbanWeb.AgentsLive.Activity
  alias KanbanWeb.AgentsLive.Components.LatestActivity
  alias KanbanWeb.AgentsLive.DataLoader
  alias KanbanWeb.AgentsLive.Filters
  alias KanbanWeb.AgentsLive.WallState
  alias Phoenix.LiveView.Socket

  defp tile(id, step \\ "claim", group \\ :working), do: %{id: id, step: step, group: group}

  # One broadcast on the wall alone, and on the page, which checks its board first.
  defp broadcast(socket, payload), do: WallState.apply_payloads(socket, [payload])
  defp page_broadcast(socket, payload), do: Activity.apply_payloads(socket, [payload])

  describe "a tile's signal changes while a status is chosen" do
    # One claimed task whose last signal, 10 minutes ago, makes its agent Quiet.
    setup do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)
      ready = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
      %{identifier: identifier} = task_fixture(ready)
      {:ok, task, _} = Tasks.claim_next_task([], owner, board.id, identifier, "Runner")

      Task
      |> where([t], t.id == ^task.id)
      |> Repo.update_all(set: [claimed_at: ago(3600), last_signal_at: ago(600)])

      %{task: task, sets: owner |> Scope.for_user() |> LiveRoster.fetch()}
    end

    defp ago(seconds), do: DateTime.add(DateTime.utc_now(), -seconds)

    # A mounted socket carries a lifecycle, which a stream hooks into.
    defp wall(sets, status) do
      %Socket{private: %{live_temp: %{}, lifecycle: %Phoenix.LiveView.Lifecycle{}}}
      |> Phoenix.Component.assign(
        timezone: "Etc/UTC",
        status: status,
        current_scope: %Scope{},
        board_id: nil,
        selected_agent: nil,
        agent_panel: nil
      )
      |> WallState.configure()
      |> WallState.load(sets)
    end

    defp shown(socket), do: Enum.map(socket.assigns.wall_tiles, & &1.id)

    defp signal(task) do
      now = DateTime.utc_now()

      ActivityPayload.build(
        %ActivityEvent{
          id: 1,
          task_id: task.id,
          step: "implementation",
          state: "started",
          source: "live",
          occurred_at: now
        },
        task,
        %{last_signal_at: now, claim_expires_at: DateTime.add(now, 3600), user_wait: nil}
      )
    end

    test "refresh_tiles/2 sends the tiles of the named agents again, and no other",
         %{task: task, sets: sets} do
      wall = sets |> wall(nil) |> settled()
      [tile] = wall.assigns.wall_tiles

      sent = WallState.refresh_tiles(wall, [nil, {tile.name, tile.owner_key}])
      assert [{"wall-tile-" <> id, _at, ^tile, _limit, _update}] = inserts(sent)
      assert id == to_string(task.id)

      assert wall |> WallState.refresh_tiles([nil, {"Nobody", tile.owner_key}]) |> inserts() == []
    end

    # As after a render, which empties what a stream has to send.
    defp settled(socket),
      do: update_in(socket.assigns.streams.working_tiles.inserts, fn _ -> [] end)

    defp inserts(socket), do: socket.assigns.streams.working_tiles.inserts

    test "a broadcast takes the tile out of the status it leaves", %{task: task, sets: sets} do
      wall = wall(sets, :quiet)
      assert shown(wall) == [task.id]

      moved = broadcast(wall, signal(task))

      assert shown(moved) == []
      assert moved.assigns.status == :quiet
    end

    test "a broadcast brings the tile into the status it enters", %{task: task, sets: sets} do
      wall = wall(sets, :active)
      assert shown(wall) == []

      assert wall |> broadcast(signal(task)) |> shown() == [task.id]
    end

    test "the tick takes the tile out once its signal is too old", %{task: task, sets: sets} do
      wall = wall(sets, :quiet)
      old = Enum.map(sets.roster_tasks, &%{&1 | last_signal_at: ago(1900)})
      aged = Phoenix.Component.assign(wall, :task_sets, %{sets | roster_tasks: old})

      assert shown(wall) == [task.id]
      assert aged |> WallState.refresh() |> shown() == []
    end
  end

  # The counts of the stat cards (W3339), as function-level tests: the sockets
  # are built here, with no page.
  describe "the counts" do
    setup do
      owner = user_fixture()
      %{owner: owner, board: ai_optimized_board_fixture(owner)}
    end

    # A task `agent` claimed an hour ago and signalled just now.
    defp held(owner, board, agent) do
      ready = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
      %{identifier: identifier} = task_fixture(ready)
      {:ok, task, _} = Tasks.claim_next_task([], owner, board.id, identifier, agent)

      Task
      |> where([t], t.id == ^task.id)
      |> Repo.update_all(set: [claimed_at: ago(3600), last_signal_at: ago(1)])

      task
    end

    # The page of `viewer`, loaded as its LiveView loads it.
    defp page(viewer) do
      %Socket{private: %{live_temp: %{}, lifecycle: %Phoenix.LiveView.Lifecycle{}}}
      |> Phoenix.Component.assign(
        current_scope: Scope.for_user(viewer),
        boards: Boards.list_boards(viewer),
        board_id: nil,
        timezone: "Etc/UTC",
        status: nil,
        selected_agent: nil
      )
      |> DataLoader.assign_placeholder_data()
      |> DataLoader.load_agents_data()
    end

    defp counts(socket),
      do: Map.take(socket.assigns, [:fleet_health, :between_tasks_count, :stats])

    defp alter(socket, set, change) do
      sets = Map.update!(socket.assigns.task_sets, set, &Enum.map(&1, change))
      Phoenix.Component.assign(socket, :task_sets, sets)
    end

    # `task`'s last signal is now past the Silent threshold.
    defp silence(socket, task) do
      at = ago(1900)
      Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: [last_signal_at: at])

      alter(socket, :roster_tasks, fn
        %{id: id} = held when id == task.id -> %{held | last_signal_at: at}
        other -> other
      end)
    end

    defp failed_hook(task) do
      now = DateTime.utc_now()

      ActivityPayload.build(
        %ActivityEvent{
          id: 2,
          task_id: task.id,
          step: "after_doing",
          state: "failed",
          source: "live",
          occurred_at: now
        },
        task,
        %{last_signal_at: now, claim_expires_at: DateTime.add(now, 3600), user_wait: nil}
      )
    end

    test "a broadcast and a tick count again, also what was created today",
         %{owner: owner, board: board} do
      runner = held(owner, board, "Runner")
      held(owner, board, "Codex")
      wall = page(owner)

      assert wall.assigns.fleet_health.working == 2
      assert wall.assigns.stats.created_today == 2

      # The day turns while the page is open: what was created today is not now.
      yesterday = fn task -> %{task | inserted_at: ago(2 * 86_400)} end

      for step <- [
            &page_broadcast(&1, %{failed_hook(runner) | board_id: board.id}),
            &(&1 |> silence(runner) |> Activity.recompute())
          ] do
        moved = wall |> alter(:tasks, yesterday) |> then(step)

        assert moved.assigns.stats.created_today == 0
        assert moved.assigns.fleet_health.failed_hook + moved.assigns.fleet_health.silent == 1
      end
    end

    # A tile renders its ages and its mark when it is sent, and the panel beside it
    # renders them at each event of its agent.
    test "a broadcast sends every tile of the agent that reported, and no other agent's",
         %{owner: owner, board: board} do
      [reporting, other] = for _ <- 1..2, do: held(owner, board, "Runner")
      held(owner, board, "Codex")
      wall = owner |> page() |> settled()
      payload = %{signal(reporting) | board_id: board.id}

      sent = wall |> Activity.apply_payloads([payload]) |> inserts()

      assert sent |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort() ==
               Enum.sort(["wall-tile-#{reporting.id}", "wall-tile-#{other.id}"])
    end

    # Codex went past the Silent threshold since the last tick. A broadcast moves
    # only the agent that reported.
    test "another agent's broadcast leaves an agent that just went Silent to the tick",
         %{owner: owner, board: board} do
      runner = held(owner, board, "Runner")
      codex = held(owner, board, "Codex")
      payload = %{failed_hook(runner) | board_id: board.id}

      wall = owner |> page() |> silence(codex) |> page_broadcast(payload)
      assert %{failed_hook: 1, silent: 0} = wall.assigns.fleet_health

      wall = Activity.recompute(wall)
      assert %{failed_hook: 1, silent: 1} = wall.assigns.fleet_health
    end

    test "a broadcast moves the tile's eight-step strip at once, not at the next tick",
         %{owner: owner, board: board} do
      task = held(owner, board, "Runner")
      strips = &Enum.map(&1.assigns.wall_tiles, fn tile -> tile.steps end)

      wall = page(owner)
      moved = broadcast(wall, failed_hook(task))

      assert strips.(moved) != strips.(wall)
      assert strips.(moved) == moved |> WallState.refresh() |> strips.()
    end

    test "a board the viewer loses leaves the counts after a reload", %{owner: owner} do
      viewer = user_fixture()

      [lost, _kept] =
        for agent <- ["Runner", "Codex"] do
          board = ai_optimized_board_fixture(owner)
          {:ok, _} = Boards.add_user_to_board(board, viewer, :read_only, owner)
          held(owner, board, agent)
          board
        end

      wall = page(viewer)
      assert wall.assigns.fleet_health.working == 2
      assert wall.assigns.stats.created_today == 2

      {:ok, _} = Boards.remove_user_from_board(lost, viewer, owner)
      reloaded = DataLoader.load_agents_data(wall)

      assert reloaded.assigns.fleet_health.working == 1
      assert reloaded.assigns.stats.created_today == 1
    end

    test "a tick and a failed hook that change the same agent's signal count it once, in either order",
         %{owner: owner, board: board} do
      task = held(owner, board, "Runner")
      wall = page(owner)
      signals = &Map.take(&1.assigns.fleet_health, [:working, :silent, :failed_hook])
      assert signals.(wall) == %{working: 1, silent: 0, failed_hook: 0}

      ticked = wall |> silence(task) |> WallState.refresh()
      assert signals.(ticked) == %{working: 1, silent: 1, failed_hook: 0}

      assert ticked |> broadcast(failed_hook(task)) |> signals.() ==
               %{working: 1, silent: 0, failed_hook: 1}

      failed = broadcast(wall, failed_hook(task))
      assert signals.(failed) == %{working: 1, silent: 0, failed_hook: 1}

      assert failed |> silence(task) |> WallState.refresh() |> signals.() ==
               %{working: 1, silent: 0, failed_hook: 1}
    end

    test "Today is the viewer's own day, on both sides of UTC's" do
      # Neither zone's midnight is UTC's, so a count by UTC's day finds both
      # tasks or neither, whatever the time is now.
      for zone <- ["Pacific/Kiritimati", "Etc/GMT+12"] do
        midnight = zone |> Timezone.local_today() |> Timezone.start_of_local_day(zone)

        tasks =
          for at <- [midnight, DateTime.add(midnight, -1)] do
            %{
              inserted_at: DateTime.to_naive(at),
              claimed_at: at,
              completed_at: at,
              reviewed_at: at,
              review_status: :approved
            }
          end

        sets = %{LiveRoster.empty() | tasks: tasks}

        assert {zone, DataLoader.count_assigns([], %{task_sets: sets, timezone: zone}).stats} ==
                 {zone,
                  %{created_today: 1, claimed_today: 1, completed_today: 1, approved_today: 1}}
      end
    end
  end

  # The cards of sessions between tasks (W3342), as function-level tests on the
  # sockets of "the counts".
  describe "the sessions between tasks" do
    setup do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)
      token = session_token_fixture(owner, board)
      live_session_fixture(token, %{agent_name: "Codex", activity: "after_goal"})
      %{owner: owner, board: board, token: token}
    end

    defp shown_kinds(socket), do: Enum.map(socket.assigns.wall_tiles, &{&1.kind, &1.name})

    # Every session's last signal is now past the Silent threshold.
    defp silence_sessions(socket),
      do: alter(socket, :sessions, &%{&1 | last_signal_at: ago(silent_seconds() + 5)})

    # Edge case: who else is watching.
    test "two walls during the change from session to task",
         %{owner: owner, board: board, token: token} do
      [reloaded, late] = [page(owner), page(owner)]
      assert shown_kinds(reloaded) == [session: "Codex"]
      assert reloaded.assigns.wall_tiles == late.assigns.wall_tiles

      task = held(owner, board, "Codex")
      {:ok, 1} = Sessions.end_for_token(token)
      reloaded = DataLoader.load_agents_data(reloaded)

      # The one that has not reloaded still shows the agent, once, and an event of
      # the new task neither hides it nor adds a second card.
      assert shown_kinds(reloaded) == [task: "Codex"]
      late = broadcast(late, failed_hook(task))
      assert shown_kinds(late) == [session: "Codex"]

      # Both show the same once both have read the change.
      late = DataLoader.load_agents_data(late)
      assert Enum.map(late.assigns.wall_tiles, & &1.id) == [task.id]
      assert shown(late) == shown(reloaded)
    end

    test "a tick drops a session past the Silent threshold from the cards and the counts",
         %{owner: owner} do
      wall = page(owner)
      assert wall.assigns.between_tasks_count == 1

      ticked = wall |> silence_sessions() |> WallState.refresh()

      assert shown(ticked) == []
      assert ticked.assigns.between_tasks_count == 0
      assert wall |> WallState.refresh() |> shown() == shown(wall)
    end

    test "a broadcast for a task of the same agent does not keep a silent session",
         %{owner: owner, board: board} do
      task = held(owner, board, "Codex")
      wall = page(owner)
      assert shown_kinds(wall) == [task: "Codex", session: "Codex"]

      moved = wall |> silence_sessions() |> broadcast(failed_hook(task))
      assert shown_kinds(moved) == [task: "Codex"]
    end

    test "Between tasks shows the session cards alone, as many as the count beside Working says",
         %{owner: owner, board: board} do
      held(owner, board, "Codex")
      held(owner, board, "Runner")
      wall = page(owner)
      narrowed = wall |> Phoenix.Component.assign(:status, :between_tasks)

      assert length(shown(wall)) == 3
      assert narrowed |> WallState.stream_tiles() |> shown_kinds() == [session: "Codex"]
      assert wall.assigns.between_tasks_count == 1
    end
  end

  # The agents of the idle strip (W3343), as function-level tests on the sockets of
  # "the counts".
  describe "the idle agents" do
    setup do
      owner = user_fixture()
      %{owner: owner, board: ai_optimized_board_fixture(owner)}
    end

    # `agent` finished a task `days` ago and holds none.
    defp finished(owner, board, agent, days \\ 0) do
      task = held(owner, board, agent)
      done = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Done"))
      at = days |> Kernel.*(86_400) |> round() |> ago() |> DateTime.truncate(:second)

      Task
      |> where([t], t.id == ^task.id)
      |> Repo.update_all(
        set: [
          column_id: done.id,
          status: :completed,
          claimed_at: at,
          last_signal_at: at,
          completed_at: at,
          completed_by_agent: agent,
          completed_by_id: owner.id,
          # Unique in its column.
          position: task.id
        ]
      )

      task
    end

    defp idle(socket), do: socket.assigns.idle_agents |> Enum.map(& &1.name) |> Enum.sort()

    defp older(socket), do: Enum.map(socket.assigns.older_idle_agents, & &1.name)

    test "a page holds no idle agent before its first load" do
      socket = WallState.configure(%Socket{})
      assert socket.assigns.idle_agents == []
      assert socket.assigns.older_idle_agents == []
      refute socket.assigns.older_idle_open?
    end

    test "WallState.idle_agents/1 keeps an idle agent active within the limit",
         %{owner: owner, board: board} do
      # An hour ago.
      finished(owner, board, "Codex", 1 / 24)

      wall = page(owner)
      assert wall.assigns.agents |> WallState.idle_agents() |> Enum.map(& &1.name) == ["Codex"]
      assert {idle(wall), older(wall), wall.assigns.fleet_health.idle} == {["Codex"], [], 1}
    end

    # Edge case: only older agents and no recent one.
    test "With only older agents Idle is 0, and the page lists none",
         %{owner: owner, board: board} do
      for name <- ["Codex", "Cursor"], do: finished(owner, board, name, 3)
      wall = page(owner)

      assert idle(wall) == []
      assert wall |> older() |> Enum.sort() == ["Codex", "Cursor"]
      assert wall.assigns.fleet_health.idle == 0
      assert wall.assigns.agents == []
    end

    # Edge case: a task waiting for review for days.
    test "An agent holding a task in Review for 3 days stays on the page",
         %{owner: owner, board: board} do
      review = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Review"))
      task = held(owner, board, "Reviewer")
      at = 259_200 |> ago() |> DateTime.truncate(:second)

      Task
      |> where([t], t.id == ^task.id)
      |> Repo.update_all(
        set: [column_id: review.id, claimed_at: at, last_signal_at: at, review_requested_at: at]
      )

      wall = page(owner)
      assert [%Agent{name: "Reviewer", status: :waiting}] = wall.assigns.agents
      assert wall.assigns.fleet_health.waiting == 1
      assert {shown(wall), older(wall)} == {[task.id], []}
      assert wall |> WallState.refresh() |> shown() == [task.id]
    end

    test "The page's agents leave out the older idle ones, also after a tick",
         %{owner: owner, board: board} do
      finished(owner, board, "Codex")
      finished(owner, board, "Cursor", 3)
      held(owner, board, "Runner")
      wall = page(owner)

      for page <- [wall, Activity.recompute(wall)] do
        assert page.assigns.agents |> Enum.map(& &1.name) |> Enum.sort() == ["Codex", "Runner"]
        assert older(page) == ["Cursor"]
      end
    end

    # The page still holds the task under the agent that had it at the load.
    test "a folded agent that reports on a task the page holds under another name stays folded until the reload",
         %{owner: owner, board: board} do
      finished(owner, board, "Cursor", 3)
      runner = held(owner, board, "Runner")
      wall = page(owner)
      report = failed_hook(%{runner | claimed_by_agent: "Cursor"})
      payload = %{report | board_id: board.id}
      assert payload.name == "Cursor"

      wall = page_broadcast(wall, payload)

      assert Enum.map(wall.assigns.agents, & &1.name) == ["Runner"]
      assert {idle(wall), older(wall)} == {[], ["Cursor"]}
      assert wall.assigns.fleet_health.idle == 0
    end

    test "toggle_older_idle/1 opens and closes the list, which a load, a broadcast and a tick leave as it is",
         %{owner: owner, board: board} do
      finished(owner, board, "Cursor", 3)
      runner = held(owner, board, "Runner")
      open = owner |> page() |> WallState.toggle_older_idle()
      assert open.assigns.older_idle_open?

      for move <- [
            &DataLoader.load_agents_data/1,
            &broadcast(&1, failed_hook(runner)),
            &WallState.refresh/1
          ] do
        moved = move.(open)
        assert {moved.assigns.older_idle_open?, older(moved)} == {true, ["Cursor"]}
      end

      refute WallState.toggle_older_idle(open).assigns.older_idle_open?
    end

    # Edge case: what one viewer may not see.
    test "the older ones are only of boards the viewer can see", %{owner: owner, board: board} do
      finished(owner, board, "Cursor", 3)
      stranger = user_fixture()
      finished(stranger, ai_optimized_board_fixture(stranger), "Stranger", 3)

      assert owner |> page() |> older() == ["Cursor"]
    end

    test "are the ones the fleet card counts as Idle, with no working, waiting or dormant agent",
         %{owner: owner, board: board} do
      finished(owner, board, "Codex")
      finished(owner, board, "Cursor", 3)
      finished(owner, board, "Dormant", 20)
      held(owner, board, "Runner")
      token = session_token_fixture(owner, board)
      finished(owner, board, "Between")
      live_session_fixture(token, %{agent_name: "Between"})

      wall = page(owner)
      assert idle(wall) == ["Codex"]
      assert older(wall) == ["Cursor"]
      assert wall.assigns.fleet_health.idle == 1
    end

    # A page holds no dormant agent, but the flag is checked here too.
    test "idle_agents/1 takes an agent with no task, no session and no dormant flag" do
      session = %{activity: nil, last_signal_at: DateTime.utc_now()}

      agents =
        for {name, attrs} <- [
              {"idle", []},
              {"dormant", [dormant: true]},
              {"between", [between_tasks: [session]]},
              {"working", [status: :working]},
              {"waiting", [status: :waiting]}
            ],
            do: struct!(Agent, [name: name, status: :idle] |> Keyword.merge(attrs))

      assert agents |> WallState.idle_agents() |> Enum.map(& &1.name) == ["idle"]
      assert WallState.idle_agents([]) == []
    end

    test "are the agents the Idle filter keeps", %{owner: owner, board: board} do
      for name <- ["Codex", "Cursor"], do: finished(owner, board, name)
      held(owner, board, "Runner")
      wall = page(owner)

      listed = Filters.filter_agents(wall.assigns.agents, :idle)
      assert length(listed) == 2
      assert wall.assigns.idle_agents == listed
    end

    # Edge case: change the rights.
    test "of a board the viewer loses go at the reload", %{owner: owner} do
      viewer = user_fixture()

      [lost, _kept] =
        for agent <- ["Codex", "Cursor"] do
          board = ai_optimized_board_fixture(owner)
          {:ok, _} = Boards.add_user_to_board(board, viewer, :read_only, owner)
          finished(owner, board, agent)
          board
        end

      wall = page(viewer)
      assert idle(wall) == ["Codex", "Cursor"]

      {:ok, _} = Boards.remove_user_from_board(lost, viewer, owner)
      assert wall |> DataLoader.load_agents_data() |> idle() == ["Cursor"]
    end

    test "stay through a status, a broadcast and a tick", %{owner: owner, board: board} do
      finished(owner, board, "Codex")
      runner = held(owner, board, "Runner")
      wall = page(owner)

      silent = wall |> Phoenix.Component.assign(:status, :silent) |> WallState.stream_tiles()
      assert idle(silent) == ["Codex"]
      assert wall |> broadcast(failed_hook(runner)) |> idle() == ["Codex"]
      assert wall |> WallState.refresh() |> idle() == ["Codex"]
    end

    test "gain an agent whose session between tasks goes Silent on a tick",
         %{owner: owner, board: board} do
      finished(owner, board, "Codex")
      token = session_token_fixture(owner, board)
      live_session_fixture(token, %{agent_name: "Codex"})

      wall = page(owner)
      assert idle(wall) == []
      assert wall |> silence_sessions() |> WallState.refresh() |> idle() == ["Codex"]
    end
  end

  # The goal and target each tile names (W3344), as function-level tests on the
  # sockets of "the counts".
  describe "the goals and targets" do
    setup do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)
      task = held(owner, board, "Runner")
      {goal, target} = targeted(owner, board, task, "Q4 Launch")
      %{owner: owner, board: board, task: task, goal: goal, target: target}
    end

    # Puts `task` under a new goal that belongs to a new target.
    defp targeted(owner, board, task, name) do
      backlog = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Backlog"))
      goal = task_fixture(backlog, %{type: :goal})
      target = delivery_target_fixture(owner, %{name: name})
      {:ok, _} = owner |> Scope.for_user() |> Targets.assign_goal(goal, target)
      Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: [parent_id: goal.id])
      {goal, target}
    end

    # What the tiles name, by task: the goal's identifier and the target's name.
    defp named(socket) do
      Map.new(socket.assigns.wall_tiles, fn
        %{goal_target: nil, id: id} ->
          {id, nil}

        %{goal_target: %{goal: goal, target: target}, id: id} ->
          {id, {goal.identifier, target.name}}
      end)
    end

    # The queries this process runs in `fun`.
    defp queries(fun) do
      test = self()
      ref = make_ref()
      id = "w3344-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        id,
        [:kanban, :repo, :query],
        fn _event, _measurements, metadata, _config ->
          if self() == test, do: send(test, {ref, metadata.query})
        end,
        nil
      )

      result = fun.()
      :telemetry.detach(id)
      {result, drain(ref, [])}
    end

    defp drain(ref, queries) do
      receive do
        {^ref, query} -> drain(ref, [query | queries])
      after
        0 -> queries
      end
    end

    defp lookups(queries), do: Enum.count(queries, &(&1 =~ ~s(JOIN "delivery_targets")))

    test "every task of an agent names its own, read in one lookup", ctx do
      second = held(ctx.owner, ctx.board, "Runner")
      {other, _target} = targeted(ctx.owner, ctx.board, second, "Q1 Retention")
      plain = held(ctx.owner, ctx.board, "Codex")

      {wall, queries} = queries(fn -> page(ctx.owner) end)

      assert named(wall) == %{
               ctx.task.id => {ctx.goal.identifier, "Q4 Launch"},
               second.id => {other.identifier, "Q1 Retention"},
               plain.id => nil
             }

      assert lookups(queries) == 1
    end

    test "a load with no task under a goal runs no lookup", %{owner: owner, task: task} do
      Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: [parent_id: nil])
      {wall, queries} = queries(fn -> page(owner) end)

      assert named(wall) == %{task.id => nil}
      assert lookups(queries) == 0
      # The counter does count.
      refute queries == []
    end

    test "a broadcast, the tick and a change of status keep them with no query", ctx do
      wall = page(ctx.owner)
      expected = %{ctx.task.id => {ctx.goal.identifier, "Q4 Launch"}}

      {moved, queries} =
        queries(fn ->
          failed = broadcast(wall, failed_hook(ctx.task))
          ticked = WallState.refresh(failed)

          chosen =
            ticked |> Phoenix.Component.assign(:status, :failed_hook) |> WallState.stream_tiles()

          [failed, ticked, chosen]
        end)

      assert queries == []
      assert Enum.map(moved, &named/1) == [expected, expected, expected]
      # The broadcast did move the tile.
      assert [%{failed: true}] = hd(moved).assigns.wall_tiles
    end

    # A status leaves tiles out at the load; choosing another shows them with no
    # lookup of their own.
    test "a load with a status chosen reads the targets of the tiles it leaves out", ctx do
      wall =
        ctx.owner
        |> page()
        |> Phoenix.Component.assign(:status, :silent)
        |> DataLoader.load_agents_data()

      assert named(wall) == %{}

      assert wall |> Phoenix.Component.assign(:status, nil) |> WallState.stream_tiles() |> named() ==
               %{ctx.task.id => {ctx.goal.identifier, "Q4 Launch"}}
    end

    # Edge case: pull the rug.
    test "a target archived while the wall is open stays until the reload and then goes", ctx do
      wall = page(ctx.owner)
      # Set here, as a target can be archived only once its goals are complete.
      ctx.target |> Ecto.Changeset.change(archived_at: DateTime.utc_now()) |> Repo.update!()

      assert wall |> WallState.refresh() |> named() ==
               %{ctx.task.id => {ctx.goal.identifier, "Q4 Launch"}}

      assert wall |> DataLoader.load_agents_data() |> named() == %{ctx.task.id => nil}
    end

    # Edge case: pull the rug.
    test "a goal deleted while the wall is open goes at the reload, and its task's tile stays",
         ctx do
      wall = page(ctx.owner)
      {:ok, _} = Tasks.delete_task(ctx.goal, ctx.owner)

      assert wall |> broadcast(failed_hook(ctx.task)) |> named() ==
               %{ctx.task.id => {ctx.goal.identifier, "Q4 Launch"}}

      assert wall |> DataLoader.load_agents_data() |> named() == %{ctx.task.id => nil}
    end

    test "come from the page's one goal_targets/2 map", ctx do
      wall = page(ctx.owner)

      assert %{goal: %{identifier: identifier}, target: %{name: "Q4 Launch"}} =
               wall.assigns.goal_targets[ctx.goal.id]

      assert identifier == ctx.goal.identifier
      assert [%{goal_target: goal_target}] = wall.assigns.wall_tiles
      assert goal_target == wall.assigns.goal_targets[ctx.goal.id]
    end
  end

  # The entries of the Latest activity panel (W3341), as function-level tests on
  # the sockets of "the counts".
  describe "the latest activity" do
    setup do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)
      %{owner: owner, board: board, task: held(owner, board, "Runner")}
    end

    # The payload of a stored event of `task`, `seconds` ago.
    defp payload(task, seconds, step, state) do
      attrs = %{
        step: step,
        state: state,
        occurred_at: ago(seconds),
        reason: nil,
        reason_code: nil
      }

      task
      |> activity_event_fixture(attrs)
      |> ActivityPayload.build(Task |> Repo.get!(task.id) |> Repo.preload(:column))
    end

    defp entries(socket), do: socket.assigns.latest_activity
    # By id: the first task of every board is W1.
    defp happened(socket),
      do: socket |> entries() |> Enum.map(&{&1.task_id, &1.kind, &1.step})

    test "a page holds no activity before its first load" do
      socket = %Socket{private: %{live_temp: %{}, lifecycle: %Phoenix.LiveView.Lifecycle{}}}

      assert socket |> WallState.configure() |> entries() == []
    end

    test "a load reads the stored events and the claims, and a broadcast joins them",
         %{owner: owner, task: task} do
      payload(task, 60, "explorer", "finished")
      wall = page(owner)

      assert happened(wall) ==
               [{task.id, :event, "explorer"}, {task.id, :claim, nil}]

      moved = broadcast(wall, payload(task, 5, "planner", "started"))
      assert hd(happened(moved)) == {task.id, :event, "planner"}
      assert tl(entries(moved)) == entries(wall)
    end

    # A task claimed since the load, as one that has left the wall, has no tile.
    test "a broadcast for a task the wall does not hold joins the entries and moves no tile",
         %{owner: owner, board: board, task: task} do
      wall = page(owner)
      other = held(owner, board, "Codex")
      moved = broadcast(wall, payload(other, 5, "planner", "started"))

      assert hd(happened(moved)) == {other.id, :event, "planner"}
      assert shown(moved) == [task.id]
      assert counts(moved) == counts(wall)
    end

    test "with a board chosen, an event of another board of the viewer adds no entry",
         %{owner: owner, board: board, task: task} do
      other = held(owner, ai_optimized_board_fixture(owner), "Codex")
      event = payload(other, 5, "planner", "started")
      all = page(owner)
      one = all |> Phoenix.Component.assign(:board_id, board.id) |> DataLoader.load_agents_data()
      assert length(entries(all)) == 3
      assert happened(one) == [{task.id, :claim, nil}]

      assert one |> page_broadcast(event) |> entries() == entries(one)

      mine = payload(task, 4, "planner", "started")
      assert one |> page_broadcast(mine) |> entries() |> length() == 2
    end

    test "a tick and a change of status leave the entries as they were",
         %{owner: owner, task: task} do
      payload(task, 60, "explorer", "finished")
      wall = page(owner)
      assert length(entries(wall)) == 2

      ticked = wall |> silence(task) |> WallState.refresh()
      hidden = wall |> Phoenix.Component.assign(:status, :silent) |> WallState.stream_tiles()

      assert shown(hidden) == []
      assert entries(ticked) == entries(wall)
      assert entries(hidden) == entries(wall)
    end

    test "two walls given the same broadcasts in either order hold the same entries",
         %{owner: owner, task: task} do
      [one, two] = [page(owner), page(owner)]
      assert entries(one) == entries(two)

      payloads = [
        payload(task, 30, "planner", "started"),
        payload(task, 20, "planner", "finished"),
        payload(task, 10, "after_doing", "failed")
      ]

      apply_all = fn wall, payloads ->
        Enum.reduce(payloads, wall, &page_broadcast(&2, &1))
      end

      one = apply_all.(one, payloads)
      two = apply_all.(two, Enum.reverse(payloads))

      assert length(entries(one)) == 4
      assert entries(one) == entries(two)

      # And the ones a tab opened now reads.
      assert entries(page(owner)) == entries(one)
    end

    test "entries of a board the viewer loses go at the reload", %{owner: owner} do
      viewer = user_fixture()

      [{lost, gone}, {_kept, stays}] =
        for agent <- ["Runner", "Codex"] do
          board = ai_optimized_board_fixture(owner)
          {:ok, _} = Boards.add_user_to_board(board, viewer, :read_only, owner)
          task = held(owner, board, agent)
          payload(task, 5, "planner", "started")
          {board, task}
        end

      tasks = fn wall -> wall |> entries() |> Enum.map(& &1.task_id) |> Enum.uniq() end

      wall = page(viewer)
      assert wall |> tasks.() |> Enum.sort() == Enum.sort([gone.id, stays.id])

      {:ok, _} = Boards.remove_user_from_board(lost, viewer, owner)
      reloaded = DataLoader.load_agents_data(wall)
      assert tasks.(reloaded) == [stays.id]

      # Nor does a late broadcast of that board bring one back.
      boards = Boards.list_boards(viewer)
      late = payload(gone, 1, "planner", "finished")
      after_loss = Phoenix.Component.assign(reloaded, :boards, boards)
      assert after_loss |> page_broadcast(late) |> tasks.() == [stays.id]
    end

    test "a deleted task's entries stay until the reload and then go",
         %{owner: owner, board: board, task: task} do
      kept = held(owner, board, "Codex")
      payload(task, 5, "planner", "started")
      wall = page(owner)
      assert {task.id, :event, "planner"} in happened(wall)

      {:ok, _} = Task |> Repo.get!(task.id) |> Tasks.delete_task(owner)

      # What the panel holds needs no read of the task, so it still renders.
      html = render_component(&LatestActivity.latest_activity/1, entries: entries(wall))
      assert html =~ "Plan started on #{task.identifier}"

      assert wall |> DataLoader.load_agents_data() |> happened() ==
               [{kept.id, :claim, nil}]
    end
  end

  describe "diff/2" do
    test "sends nothing for tiles that did not change" do
      assert WallState.diff([], []) == []
      assert WallState.diff([tile(1), tile(2)], [tile(1), tile(2)]) == []
    end

    test "sends a changed tile where it is, and only it" do
      old = [tile(1), tile(2), tile(3)]
      new = [tile(1), tile(2, "plan"), tile(3)]

      assert WallState.diff(old, new) == [{:insert, tile(2, "plan")}]
    end

    test "sends every tile that changed in the same places" do
      assert WallState.diff([tile(1), tile(2)], [tile(1, "plan"), tile(2, "plan")]) ==
               [{:insert, tile(1, "plan")}, {:insert, tile(2, "plan")}]
    end

    test "moves a tile that changed its place, deleting it and inserting it at the new place" do
      old = [tile(1), tile(2), tile(3)]
      new = [tile(2), tile(3), tile(1, "failed")]

      assert WallState.diff(old, new) == [{:delete, tile(1)}, {:insert, tile(1, "failed"), 2}]
    end

    test "moves a tile to the front" do
      old = [tile(1), tile(2), tile(3)]
      new = [tile(3, "failed"), tile(1), tile(2)]

      assert WallState.diff(old, new) == [{:delete, tile(3)}, {:insert, tile(3, "failed"), 0}]
    end

    test "inserts a tile that is new at its place" do
      assert WallState.diff([tile(1), tile(3)], [tile(1), tile(2), tile(3)]) ==
               [{:insert, tile(2), 1}]

      assert WallState.diff([], [tile(1)]) == [{:insert, tile(1), 0}]
    end

    test "deletes a tile that is gone" do
      assert WallState.diff([tile(1), tile(2), tile(3)], [tile(1), tile(3)]) ==
               [{:delete, tile(2)}]

      assert WallState.diff([tile(1)], []) == [{:delete, tile(1)}]
    end

    test "deletes a tile that is gone and inserts one that changed in the same send" do
      old = [tile(1), tile(2), tile(3)]
      new = [tile(3, "plan"), tile(1)]

      assert WallState.diff(old, new) ==
               [{:delete, tile(2)}, {:delete, tile(3)}, {:insert, tile(3, "plan"), 0}]
    end

    test "sends both cards of one agent's sessions when they change places" do
      # The place is the id, so the two cards stay where they are and change.
      card = fn position, activity ->
        %{id: {"Codex", "1", position}, activity: activity, group: :working}
      end

      old = [card.(0, "after_goal"), card.(1, nil)]
      new = [card.(0, nil), card.(1, "after_goal")]

      assert WallState.diff(old, new) == Enum.map(new, &{:insert, &1})
    end

    test "sends the whole wall again when tiles that did not change changed places" do
      assert WallState.diff([tile(1), tile(2), tile(3)], [tile(3), tile(2), tile(1)]) ==
               [{:reset, :working, [tile(3), tile(2), tile(1)]}]

      assert WallState.diff([tile(1), tile(2)], [tile(2), tile(1)]) ==
               [{:reset, :working, [tile(2), tile(1)]}]
    end

    test "WallState.diff/2 across two groups sends only the tiles that changed" do
      old = [tile(1, "a", :needs_you), tile(2, "a", :needs_you), tile(3), tile(4), tile(5)]
      moved = tile(4, "failed", :needs_you)
      new = [tile(1, "a", :needs_you), moved, tile(2, "a", :needs_you), tile(3), tile(5)]

      # Its place is counted in the group it joins.
      assert WallState.diff(old, new) == [{:insert, moved, 1}, {:delete, tile(4)}]
      assert WallState.diff(new, old) == [{:delete, moved}, {:insert, tile(4), 1}]
      assert WallState.diff(old, old) == []
    end

    test "a group that is sent whole leaves the other group's tiles alone" do
      old = [tile(1, "a", :needs_you), tile(2, "a", :needs_you), tile(3), tile(4)]
      swapped = [tile(2, "a", :needs_you), tile(1, "a", :needs_you)]

      assert WallState.diff(old, swapped ++ [tile(3, "plan"), tile(4)]) ==
               [{:reset, :needs_you, swapped}, {:insert, tile(3, "plan")}]
    end

    test "groups/1 names each group with a tile once, in the wall's order" do
      assert WallState.groups([]) == []
      assert WallState.groups([tile(1), tile(2)]) == [:working]

      assert WallState.groups([tile(1, "a", :needs_you), tile(2), tile(3)]) ==
               [:needs_you, :working]
    end
  end

  # D538. Nothing is in Ready, so the Up next card watches no task.
  describe "changed_by?/2 of an edited task" do
    setup do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)
      task = owner |> held(board, "Runner") |> as_sent()
      assigns = page(owner).assigns
      assert MapSet.size(assigns.up_next.task_ids) == 0
      cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})

      %{owner: owner, cols: cols, task: task, assigns: assigns}
    end

    # As a broadcast carries a task: read again, with its column.
    defp as_sent(task), do: Task |> Repo.get!(task.id) |> Repo.preload(:column)

    defp edit(task, attrs) do
      {:ok, _task} = task |> as_sent() |> Tasks.update_task(attrs)
      as_sent(task)
    end

    defp with_panel(assigns, owner, name \\ "Runner") do
      identity = {name, to_string(owner.id)}
      {:ok, panel} = owner |> Scope.for_user() |> LivePanel.build(identity)
      %{assigns | agent_panel: panel}
    end

    test "changed_by?: an edited held task counts when Ready is empty", ctx do
      renamed = edit(ctx.task, %{title: "Another title"})

      assert WallState.changed_by?(ctx.assigns, renamed)
      # A bulk action sends its tasks together.
      assert WallState.changed_by?(ctx.assigns, [ctx.task, renamed])
    end

    test "changed_by?: an edited task that is not on the page does not count", ctx do
      other = task_fixture(ctx.cols["Backlog"])

      refute WallState.changed_by?(ctx.assigns, edit(other, %{title: "Another title"}))
      refute WallState.changed_by?(ctx.assigns, [ctx.task, as_sent(other)])
    end

    test "changed_by?: any field the tile shows counts", ctx do
      shown = [
        title: "Another title",
        identifier: "W999999",
        type: :goal,
        status: :blocked,
        parent_id: -1,
        needs_review: not ctx.task.needs_review,
        review_status: :changes_requested,
        archived_at: DateTime.utc_now(:second),
        created_by_agent: "Another agent",
        completed_by_agent: "Another agent",
        assigned_to_id: nil,
        column: ctx.cols["Review"]
      ]

      for {field, value} <- shown do
        assert WallState.changed_by?(ctx.assigns, Map.put(ctx.task, field, value)),
               "a new #{field} is not counted"
      end

      assert WallState.changed_by?(ctx.assigns, Ecto.put_meta(ctx.task, state: :deleted))
    end

    test "changed_by?: an unassigned held task that gets an assignee counts", ctx do
      %{owner: owner, task: task} = ctx
      free = %{task | assigned_to_id: nil}

      rows =
        for row <- ctx.assigns.task_sets.roster_tasks, do: %{row | assigned_to: nil}

      %{assigns: assigns} = put_in(ctx.assigns.task_sets.roster_tasks, rows)

      refute WallState.changed_by?(assigns, free)
      assert WallState.changed_by?(assigns, %{free | assigned_to_id: owner.id})
    end

    # Edge case: the task's priority changes instead.
    test "changed_by?: an edit of what the page does not show does not count", ctx do
      assigns = with_panel(ctx.assigns, ctx.owner)
      refute WallState.changed_by?(assigns, ctx.task)

      edited = edit(ctx.task, %{priority: :critical, description: "More to read"})
      refute WallState.changed_by?(assigns, edited)
    end

    # Edge case: the task's goal changes instead.
    test "changed_by?: a held task given another goal counts", ctx do
      goal = task_fixture(ctx.cols["Backlog"], %{type: :goal})
      assert WallState.changed_by?(ctx.assigns, edit(ctx.task, %{parent_id: goal.id}))
    end

    test "changed_by?: a task sent without its column goes by its other fields", ctx do
      bare = Repo.get!(Task, ctx.task.id)

      refute WallState.changed_by?(ctx.assigns, bare)
      assert WallState.changed_by?(ctx.assigns, %{bare | title: "Another title"})
    end

    # Edge case: the edit arrives just after the task left Doing.
    test "changed_by?: an edit to a task no longer held does not put the tile back", ctx do
      {:ok, moved} = Tasks.move_task(ctx.task, ctx.cols["Backlog"], 0)
      assert WallState.changed_by?(ctx.assigns, as_sent(moved))

      page = page(ctx.owner)
      assert page.assigns.wall_tiles == []

      renamed = edit(moved, %{title: "Another title"})
      refute WallState.changed_by?(page.assigns, renamed)

      # The page that had not read the move yet reads both together.
      assert WallState.changed_by?(ctx.assigns, renamed)
      assert page(ctx.owner).assigns.wall_tiles == []
    end

    test "changed_by?: what only the panel shows of a task counts while it is open", ctx do
      edits = [
        %{ctx.task | complexity: :large},
        %{ctx.task | key_files: [%KeyFile{file_path: "lib/a.ex", position: 0}]}
      ]

      open = with_panel(ctx.assigns, ctx.owner)

      for edited <- edits do
        refute WallState.changed_by?(ctx.assigns, edited)
        assert WallState.changed_by?(open, edited)
      end
    end

    test "changed_by?: a renamed goal counts while the open panel names it", ctx do
      goal = task_fixture(ctx.cols["Backlog"], %{type: :goal})
      edit(ctx.task, %{parent_id: goal.id})
      assigns = page(ctx.owner).assigns
      open = with_panel(assigns, ctx.owner)
      refute WallState.changed_by?(open, as_sent(goal))

      renamed = edit(goal, %{title: "Another goal"})
      assert WallState.changed_by?(open, renamed)
      refute WallState.changed_by?(assigns, renamed)
    end

    test "changed_by?: a renamed task the open panel lists as finished counts", ctx do
      # It is on the panel alone, as the last one completed.
      finished_yesterday(ctx)
      assigns = page(ctx.owner).assigns
      assert assigns.finished_today == []
      open = with_panel(assigns, ctx.owner)
      refute WallState.changed_by?(open, as_sent(ctx.task))

      renamed = edit(ctx.task, %{title: "Another title"})
      assert WallState.changed_by?(open, renamed)
      refute WallState.changed_by?(assigns, renamed)

      # Its time spent shows beside it.
      spent = %{as_sent(ctx.task) | title: ctx.task.title, time_spent_minutes: 77}
      assert WallState.changed_by?(open, spent)
      refute WallState.changed_by?(assigns, spent)
    end

    test "changed_by?: an edited task in Finished today counts", ctx do
      task = task_fixture(ctx.cols["Done"])
      finish(task, DateTime.utc_now(:second))
      assigns = page(ctx.owner).assigns
      assert Enum.map(assigns.finished_today, & &1.id) == [task.id]

      refute WallState.changed_by?(assigns, as_sent(task))
      refute WallState.changed_by?(assigns, edit(task, %{description: "Not on its row"}))
      assert WallState.changed_by?(assigns, edit(task, %{title: "Another title"}))
    end

    test "changed_by?: another agent named on a task in Finished today counts", ctx do
      task = task_fixture(ctx.cols["Done"])
      finish(task, DateTime.utc_now(:second))
      Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: [completed_by_agent: "Runner"])
      assigns = page(ctx.owner).assigns
      assert [%{agent: {"Runner", _owner_key}}] = assigns.finished_today

      for agent <- ["Another agent", nil],
          do: assert(WallState.changed_by?(assigns, edit(task, %{completed_by_agent: agent})))
    end

    test "changed_by?: an edited older finished task does not", ctx do
      [today, older] = for _ <- 1..2, do: task_fixture(ctx.cols["Done"])
      now = DateTime.utc_now(:second)
      finish(today, now)
      finish(older, DateTime.add(now, -2, :day))
      assigns = page(ctx.owner).assigns
      assert Enum.map(assigns.finished_today, & &1.id) == [today.id]

      refute WallState.changed_by?(assigns, edit(older, %{title: "Another title"}))
    end

    test "changed_by?: with nothing finished today no finished task counts", ctx do
      older = task_fixture(ctx.cols["Done"])
      finish(older, DateTime.utc_now(:second) |> DateTime.add(-2, :day))
      assigns = page(ctx.owner).assigns
      assert assigns.finished_today == []

      refute WallState.changed_by?(assigns, edit(older, %{title: "Another title"}))
    end

    # Opening the list reads nothing, so its folded rows must be up to date as well.
    test "changed_by?: a task folded below the shown rows counts", ctx do
      [first | _rest] =
        tasks = for _ <- 0..FinishedToday.limit(), do: task_fixture(ctx.cols["Done"])

      now = DateTime.utc_now(:second)

      for {task, age} <- Enum.zip(tasks, length(tasks)..1//-1),
          do: finish(task, DateTime.add(now, -age))

      assigns = page(ctx.owner).assigns
      assert List.last(assigns.finished_today).id == first.id
      assert length(assigns.finished_today) == FinishedToday.limit() + 1

      assert WallState.changed_by?(assigns, edit(first, %{title: "Another title"}))
    end

    defp finish(task, completed_at) do
      Task
      |> where([t], t.id == ^task.id)
      |> Repo.update_all(set: [status: :completed, completed_at: completed_at])
    end

    # The agent's totals and the latest activity count it, however long ago it was.
    test "changed_by?: an agent's finished task counts when it is reopened or needs a review",
         ctx do
      finished_yesterday(ctx)
      assigns = page(ctx.owner).assigns
      finished = as_sent(ctx.task)
      refute WallState.changed_by?(assigns, finished)

      for change <- [%{status: :open}, %{needs_review: true}],
          do: assert(WallState.changed_by?(assigns, Map.merge(finished, change)))

      reopened = edit(ctx.task, %{status: :open})
      after_it = page(ctx.owner).assigns
      refute WallState.changed_by?(after_it, reopened)
    end

    test "changed_by?: a task no agent worked on does not count when it is reopened", ctx do
      finished_yesterday(ctx, completed_by_agent: nil, claimed_by_agent: nil)
      assigns = page(ctx.owner).assigns

      refute WallState.changed_by?(assigns, %{as_sent(ctx.task) | status: :open})
    end

    test "changed_by?: a deleted goal counts while a tile names it", ctx do
      goal = task_fixture(ctx.cols["Backlog"], %{type: :goal})
      scope = Scope.for_user(ctx.owner)
      {:ok, _} = Targets.assign_goal(scope, goal, delivery_target_fixture(ctx.owner))
      edit(ctx.task, %{parent_id: goal.id})
      assigns = page(ctx.owner).assigns
      goal = as_sent(goal)

      refute WallState.changed_by?(assigns, %{goal | title: "Another goal"})
      assert WallState.changed_by?(assigns, Ecto.put_meta(goal, state: :deleted))
    end

    test "changed_by?: a claimed task the open panel has no card for counts", ctx do
      open = with_panel(ctx.assigns, ctx.owner)
      # The panel of an agent that holds nothing any more.
      bare = %{ctx.assigns | agents: [], agent_panel: LivePanel.not_working(open.agent_panel)}

      assert WallState.changed_by?(bare, ctx.task)
      # Another person's agent of the same name, and nobody's.
      refute WallState.changed_by?(bare, %{ctx.task | assigned_to_id: user_fixture().id})
      refute WallState.changed_by?(bare, %{ctx.task | assigned_to_id: nil})
      refute WallState.changed_by?(bare, Ecto.put_meta(ctx.task, state: :deleted))
      refute WallState.changed_by?(bare, Repo.get!(Task, ctx.task.id))
    end

    # The panel has no card for it, and no load would bring one.
    test "changed_by?: a task the panel's agent holds on another board than the chosen one does not count",
         ctx do
      open = with_panel(ctx.assigns, ctx.owner)
      bare = %{open | agents: [], agent_panel: LivePanel.not_working(open.agent_panel)}
      board_id = ctx.task.column.board_id

      refute WallState.changed_by?(%{bare | board_id: board_id + 1}, ctx.task)
      assert WallState.changed_by?(%{bare | board_id: board_id}, ctx.task)
    end

    defp finished_yesterday(%{owner: owner, cols: cols, task: task}, changes \\ []) do
      done = [
        column_id: cols["Done"].id,
        status: :completed,
        completed_at: :second |> DateTime.utc_now() |> DateTime.add(-1, :day),
        completed_by_agent: "Runner",
        completed_by_id: owner.id
      ]

      Task
      |> where([t], t.id == ^task.id)
      |> Repo.update_all(set: Keyword.merge(done, changes))
    end
  end
end
