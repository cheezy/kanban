defmodule Kanban.Agents.IdleTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.AgentSessionsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Agents
  alias Kanban.Agents.Idle
  alias Kanban.Columns
  alias Kanban.Tasks

  setup do
    owner = user_fixture()
    board = ai_optimized_board_fixture(owner)
    other = ai_optimized_board_fixture(owner)
    %{scope: Scope.for_user(owner), board: board, other: other, cols: columns(board)}
  end

  defp columns(board), do: board |> Columns.list_columns() |> Map.new(&{&1.name, &1})

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)

  # Runs `fun` and counts the Repo queries this process issued meanwhile.
  defp count_queries(fun) do
    test_pid = self()
    ref = :counters.new(1, [])
    handler_id = {__MODULE__, make_ref()}

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, _metadata, _config ->
        if self() == test_pid, do: :counters.add(ref, 1, 1)
      end,
      nil
    )

    try do
      {fun.(), :counters.get(ref, 1)}
    after
      :telemetry.detach(handler_id)
    end
  end

  # A task `agent` completed an hour ago, owned by `user`, so its identity is
  # the one a session of `user`'s token counts under.
  defp owned_task!(column, agent, user) do
    column
    |> agent_task!(DateTime.add(now(), -3600), agent)
    |> Ecto.Changeset.change(created_by_id: user.id, completed_by_id: user.id)
    |> Kanban.Repo.update!()
  end

  defp agent_task!(column, completed_at, agent) do
    {:ok, task} =
      column
      |> task_fixture()
      |> Tasks.update_task(%{
        created_by_agent: agent,
        completed_by_agent: agent,
        completed_at: completed_at,
        status: :completed
      })

    task
  end

  describe "count_by_board/3" do
    test "counts agents active on the board in the last 24 hours that are idle now", ctx do
      agent_task!(ctx.cols["Done"], DateTime.add(now(), -3600), "Recent")
      agent_task!(ctx.cols["Done"], DateTime.add(now(), -25 * 3600), "Stale")
      agent_task!(ctx.cols["Done"], DateTime.add(now(), -3600), "Busy")

      {:ok, _} =
        ctx.other
        |> columns()
        |> Map.fetch!("Doing")
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Busy", status: :in_progress})

      assert Idle.count_by_board(ctx.scope, [ctx.board.id, ctx.other.id], now()) ==
               %{ctx.board.id => 1, ctx.other.id => 0}
    end

    test "an archived task left in Doing does not keep its agent from being idle", ctx do
      agent_task!(ctx.cols["Done"], DateTime.add(now(), -3600), "Archiver")

      {:ok, doing} =
        ctx.other
        |> columns()
        |> Map.fetch!("Doing")
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Archiver", status: :in_progress})

      doing |> Ecto.Changeset.change(archived_at: now()) |> Kanban.Repo.update!()

      assert Idle.count_by_board(ctx.scope, [ctx.board.id, ctx.other.id], now()) ==
               %{ctx.board.id => 1, ctx.other.id => 1}

      assert ctx.scope |> Idle.idle_keys() |> MapSet.member?({"Archiver", "none"})
    end

    test "agrees with the per-board roster the decision list reads", ctx do
      agent_task!(ctx.cols["Done"], DateTime.add(now(), -600), "A")
      agent_task!(ctx.cols["Done"], DateTime.add(now(), -1200), "B")
      # Work on the other board counts there, never on this one.
      ctx.other |> columns() |> Map.fetch!("Done") |> agent_task!(DateTime.add(now(), -600), "C")

      idle = Idle.idle_keys(ctx.scope)
      cutoff = Idle.cutoff(now())

      per_board =
        Map.new([ctx.board, ctx.other], fn board ->
          count =
            [scope: ctx.scope, board_id: board.id]
            |> Agents.list_agents()
            |> Idle.recent_idle(idle, cutoff)
            |> length()

          {board.id, count}
        end)

      assert per_board == %{ctx.board.id => 2, ctx.other.id => 1}
      assert Idle.count_by_board(ctx.scope, [ctx.board.id, ctx.other.id], now()) == per_board
    end

    test "Idle.idle_keys leaves out an agent between tasks", ctx do
      owner_key = Integer.to_string(ctx.scope.user.id)
      owned_task!(ctx.cols["Done"], "Owned", ctx.scope.user)
      owned_task!(ctx.cols["Done"], "Owned (stride:task-runner)", ctx.scope.user)
      agent_task!(ctx.cols["Done"], DateTime.add(now(), -3600), "Other")

      idle = Idle.idle_keys(ctx.scope)
      assert MapSet.member?(idle, {"Owned", owner_key})
      assert MapSet.member?(idle, {"Owned (stride:task-runner)", owner_key})

      # A subagent's session counts under its parent, so neither entry is idle.
      ctx.scope.user
      |> session_token_fixture(ctx.board)
      |> live_session_fixture(%{agent_name: "Owned (stride:task-runner)"})

      idle = Idle.idle_keys(ctx.scope)
      refute MapSet.member?(idle, {"Owned", owner_key})
      refute MapSet.member?(idle, {"Owned (stride:task-runner)", owner_key})
      assert MapSet.member?(idle, {"Other", "none"})
    end

    test "count_by_board leaves out an agent between tasks", ctx do
      owned_task!(ctx.cols["Done"], "Owned", ctx.scope.user)

      assert Idle.count_by_board(ctx.scope, [ctx.board.id], now()) == %{ctx.board.id => 1}

      ctx.scope.user
      |> session_token_fixture(ctx.other)
      |> live_session_fixture(%{agent_name: "Owned"})

      assert Idle.count_by_board(ctx.scope, [ctx.board.id], now()) == %{ctx.board.id => 0}
    end

    test "a session on a board the viewer cannot see keeps its agent idle", ctx do
      # The stranger's agent worked on the viewer's board, so it is on the
      # viewer's roster under the stranger's key; only the board filter keeps
      # its session on the stranger's own board from reaching the viewer.
      stranger = user_fixture()
      owned_task!(ctx.cols["Done"], "Bot", stranger)
      theirs = ai_optimized_board_fixture(stranger)
      stranger |> session_token_fixture(theirs) |> live_session_fixture(%{agent_name: "Bot"})

      assert ctx.scope
             |> Idle.idle_keys()
             |> MapSet.member?({"Bot", Integer.to_string(stranger.id)})

      assert Idle.count_by_board(ctx.scope, [ctx.board.id], now()) == %{ctx.board.id => 1}
    end

    test "an empty board list reads nothing", ctx do
      assert {result, 0} = count_queries(fn -> Idle.count_by_board(ctx.scope, [], now()) end)
      assert result == %{}
    end

    test "cutoff is 24 hours before now" do
      at = ~U[2026-11-19 12:00:00Z]
      assert Idle.cutoff(at) == ~N[2026-11-18 12:00:00]
      assert Idle.recent_seconds() == 86_400
    end
  end
end
