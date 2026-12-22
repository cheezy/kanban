defmodule KanbanWeb.AgentsLive.WallStateTest do
  @moduledoc """
  What the wall sends of its tiles when they change (W3301): only the tiles that
  changed, a moved tile at its new place, and the whole wall when the tiles that
  did not change moved too. And which tiles it holds when a tile's signal changes
  while a status is chosen (W3338), without a page.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.Agents.LiveRoster
  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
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
