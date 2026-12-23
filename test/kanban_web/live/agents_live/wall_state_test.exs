defmodule KanbanWeb.AgentsLive.WallStateTest do
  @moduledoc """
  What the wall sends of its tiles when they change (W3301): only the tiles that
  changed, a moved tile at its new place, and the whole wall when the tiles that
  did not change moved too. And which tiles it holds when a tile's signal changes
  while a status is chosen (W3338), without a page. And the counts of its stat
  cards (W3339): the roster's own, for the viewer's boards and day.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.Agents.LiveRoster
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias Kanban.Timezone
  alias KanbanWeb.AgentsLive.Activity
  alias KanbanWeb.AgentsLive.DataLoader
  alias KanbanWeb.AgentsLive.WallState
  alias Phoenix.LiveView.Socket

  defp tile(id, step \\ "claim"), do: %{id: id, step: step}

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
      |> Phoenix.Component.assign(timezone: "Etc/UTC", status: status)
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
        %{last_signal_at: now, claim_expires_at: DateTime.add(now, 3600)}
      )
    end

    test "a broadcast takes the tile out of the status it leaves", %{task: task, sets: sets} do
      wall = wall(sets, :quiet)
      assert shown(wall) == [task.id]

      moved = WallState.apply_payload(wall, signal(task))

      assert shown(moved) == []
      assert moved.assigns.status == :quiet
    end

    test "a broadcast brings the tile into the status it enters", %{task: task, sets: sets} do
      wall = wall(sets, :active)
      assert shown(wall) == []

      assert wall |> WallState.apply_payload(signal(task)) |> shown() == [task.id]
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

    # The page of `viewer` in `view`, loaded as its LiveView loads it.
    defp page(viewer, view) do
      %Socket{private: %{live_temp: %{}, lifecycle: %Phoenix.LiveView.Lifecycle{}}}
      |> Phoenix.Component.assign(
        view: view,
        current_scope: Scope.for_user(viewer),
        boards: Boards.list_boards(viewer),
        board_id: nil,
        timezone: "Etc/UTC",
        status: nil,
        filter: :all,
        selected_agent: nil,
        expanded_detail_sections: MapSet.new()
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
      alter(socket, :roster_tasks, fn
        %{id: id} = held when id == task.id -> %{held | last_signal_at: ago(1900)}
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
        %{last_signal_at: now, claim_expires_at: DateTime.add(now, 3600)}
      )
    end

    test "the roster and the wall count the same boards the same, also after a broadcast and a tick",
         %{owner: owner, board: board} do
      runner = held(owner, board, "Runner")
      held(owner, board, "Codex")
      pages = [roster, wall] = Enum.map([:roster, :wall], &page(owner, &1))

      assert wall.assigns.fleet_health.working == 2
      assert wall.assigns.stats.created_today == 2
      assert counts(wall) == counts(roster)

      # The day turns while the pages are open: what was created today is not now.
      yesterday = fn task -> %{task | inserted_at: ago(2 * 86_400)} end

      for step <- [
            &Activity.apply_payload(&1, %{failed_hook(runner) | board_id: board.id}),
            &(&1 |> silence(runner) |> Activity.recompute())
          ] do
        [roster, wall] = Enum.map(pages, &(&1 |> alter(:tasks, yesterday) |> then(step)))

        assert wall.assigns.stats.created_today == 0
        assert wall.assigns.fleet_health.failed_hook + wall.assigns.fleet_health.silent == 1
        assert counts(wall) == counts(roster)
      end
    end

    # Codex went past the Silent threshold since the last tick. A broadcast moves
    # only the agent that reported, so the two views count Codex at the same moment.
    test "another agent's broadcast leaves an agent that just went Silent to the tick, on both",
         %{owner: owner, board: board} do
      runner = held(owner, board, "Runner")
      codex = held(owner, board, "Codex")
      payload = %{failed_hook(runner) | board_id: board.id}

      [roster, wall] =
        for view <- [:roster, :wall] do
          owner |> page(view) |> silence(codex) |> Activity.apply_payload(payload)
        end

      assert %{failed_hook: 1, silent: 0} = wall.assigns.fleet_health
      assert counts(wall) == counts(roster)

      [roster, wall] = Enum.map([roster, wall], &Activity.recompute/1)
      assert %{failed_hook: 1, silent: 1} = wall.assigns.fleet_health
      assert counts(wall) == counts(roster)
    end

    test "a broadcast moves the tile's eight-step strip at once, not at the next tick",
         %{owner: owner, board: board} do
      task = held(owner, board, "Runner")
      strips = &Enum.map(&1.assigns.wall_tiles, fn tile -> tile.steps end)

      wall = page(owner, :wall)
      moved = WallState.apply_payload(wall, failed_hook(task))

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

      wall = page(viewer, :wall)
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
      wall = page(owner, :wall)
      signals = &Map.take(&1.assigns.fleet_health, [:working, :silent, :failed_hook])
      assert signals.(wall) == %{working: 1, silent: 0, failed_hook: 0}

      ticked = wall |> silence(task) |> WallState.refresh()
      assert signals.(ticked) == %{working: 1, silent: 1, failed_hook: 0}

      assert ticked |> WallState.apply_payload(failed_hook(task)) |> signals.() ==
               %{working: 1, silent: 0, failed_hook: 1}

      failed = WallState.apply_payload(wall, failed_hook(task))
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

    test "sends the whole wall again when tiles that did not change changed places" do
      assert WallState.diff([tile(1), tile(2), tile(3)], [tile(3), tile(2), tile(1)]) == :reset
      assert WallState.diff([tile(1), tile(2)], [tile(2), tile(1)]) == :reset
    end
  end
end
