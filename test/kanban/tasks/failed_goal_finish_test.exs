defmodule Kanban.Tasks.FailedGoalFinishTest do
  @moduledoc """
  Tests for `Kanban.Tasks.FailedGoalFinish` (W3370): who may close a goal whose
  after-goal step failed, which goals it closes, and what it records.
  """
  use Kanban.DataCase

  import Ecto.Query, only: [where: 2]
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Accounts.Scope
  alias Kanban.Agents
  alias Kanban.Boards
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.AfterGoalAttempt
  alias Kanban.Tasks.Task

  @failure %{"exit_code" => 1, "output" => "rejected", "duration_ms" => 5}
  @success %{"exit_code" => 0, "output" => "pushed", "duration_ms" => 5}

  setup do
    owner = user_fixture()
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    ctx = %{owner: owner, board: board, cols: cols}
    Map.put(ctx, :goal, ctx |> waiting_goal() |> report(@failure))
  end

  # A goal whose one task is done and which waits for its hook.
  defp waiting_goal(%{cols: cols}) do
    goal =
      cols["Doing"]
      |> task_fixture(%{type: :goal})
      |> Ecto.Changeset.change(after_goal_status: :pending)
      |> Repo.update!()

    done_task(cols, goal)
    goal
  end

  defp done_task(cols, goal) do
    cols["Done"]
    |> task_fixture(%{parent_id: goal.id})
    |> Ecto.Changeset.change(status: :completed, completed_at: DateTime.utc_now(:second))
    |> Repo.update!()
  end

  defp report(goal, attempt) do
    {:ok, goal} = goal.id |> Tasks.get_task!() |> Tasks.report_after_goal(attempt)
    goal
  end

  defp member(ctx, access) do
    user = user_fixture()
    {:ok, _} = Boards.add_user_to_board(ctx.board, user, access, ctx.owner)
    user
  end

  defp finish(user, goal), do: user |> Scope.for_user() |> Tasks.finish_failed_goal(goal.id)

  defp finish(user, goal, shown),
    do: user |> Scope.for_user() |> Tasks.finish_failed_goal(goal.id, shown)

  defp stored(goal), do: Repo.get!(Task, goal.id)
  defp waits?(goal), do: goal |> stored() |> AfterGoalAttempt.failed?()
  defp on_wall(user), do: user |> Scope.for_user() |> Agents.failed_goals(nil)

  defp assert_refused(user, goal, reason) do
    before = stored(goal)
    assert finish(user, goal) == {:error, reason}
    assert stored(goal) == before
  end

  describe "who may close a goal" do
    test "a member with modify access closes a failed goal", ctx do
      member = member(ctx, :modify)

      assert {:ok, %Task{}} = finish(member, ctx.goal)

      goal = stored(ctx.goal)
      assert {goal.after_goal_status, goal.status} == {:succeeded, :completed}
      assert goal.column_id == ctx.cols["Done"].id
      assert on_wall(member) == []
    end

    test "the owner closes a failed goal", ctx do
      assert {:ok, %Task{}} = finish(ctx.owner, ctx.goal)
      assert stored(ctx.goal).column_id == ctx.cols["Done"].id
    end

    test "a read-only member is refused and the goal stays open", ctx do
      assert_refused(member(ctx, :read_only), ctx.goal, :not_authorized)
      assert waits?(ctx.goal)
    end

    # Edge case: "Access removed after the page opened".
    test "a member whose access was removed is refused", ctx do
      member = member(ctx, :modify)
      {:ok, _} = Boards.remove_user_from_board(ctx.board, member, ctx.owner)

      assert_refused(member, ctx.goal, :not_found)
    end

    test "someone who cannot see the board learns nothing about the goal", ctx do
      assert_refused(user_fixture(), ctx.goal, :not_found)
    end

    test "write access to another board is no access to this goal's", ctx do
      other = user_fixture()
      ai_optimized_board_fixture(other)

      assert_refused(other, ctx.goal, :not_found)
    end

    test "a scope without a user is refused", ctx do
      assert Tasks.finish_failed_goal(nil, ctx.goal.id) == {:error, :not_authorized}
      assert Tasks.finish_failed_goal(%Scope{}, ctx.goal.id) == {:error, :not_authorized}
      assert waits?(ctx.goal)
    end
  end

  describe "which goals it closes" do
    test "a goal still waiting for its first attempt is refused", ctx do
      assert_refused(ctx.owner, waiting_goal(ctx), :not_failed)
    end

    test "a goal that no longer exists is refused", ctx do
      assert finish(ctx.owner, %{id: -1}) == {:error, :not_found}
    end

    test "closing a goal that has just succeeded changes nothing", ctx do
      report(ctx.goal, @success)
      assert_refused(ctx.owner, ctx.goal, :not_failed)
    end

    # Edge case: "Pressed twice".
    test "a second press changes nothing and records one close", ctx do
      assert {:ok, _} = finish(ctx.owner, ctx.goal)
      assert_refused(member(ctx, :modify), ctx.goal, :not_failed)

      assert [%{"exit_code" => 1}, %{"user_id" => user_id}] =
               stored(ctx.goal).after_goal_attempts

      assert user_id == ctx.owner.id
    end

    # Edge case: "The goal gained a new open task".
    test "a goal with open work is not moved to Done", ctx do
      task_fixture(ctx.cols["Ready"], %{parent_id: ctx.goal.id})
      assert_refused(ctx.owner, ctx.goal, :open_work)
    end

    test "an archived goal and a plain task are refused", ctx do
      {:ok, _} = ctx.goal.id |> Tasks.get_task!() |> Tasks.archive_task()
      assert_refused(ctx.owner, ctx.goal, :not_failed)

      assert_refused(ctx.owner, task_fixture(ctx.cols["Doing"]), :not_failed)
    end

    test "a goal on a board without a Done column is refused", ctx do
      ctx.cols["Done"] |> Ecto.Changeset.change(name: "Shipped") |> Repo.update!()
      assert_refused(ctx.owner, ctx.goal, :no_done_column)
    end

    test "a goal already moved to Done by hand stays there and no longer waits", ctx do
      ctx.goal
      |> stored()
      |> Ecto.Changeset.change(column_id: ctx.cols["Done"].id, position: 7)
      |> Repo.update!()

      assert [_tile] = on_wall(ctx.owner)
      assert {:ok, _} = finish(ctx.owner, ctx.goal)

      assert stored(ctx.goal).column_id == ctx.cols["Done"].id
      refute waits?(ctx.goal)
      assert on_wall(ctx.owner) == []
    end
  end

  describe "a goal that is not as the person saw it" do
    test "a goal nothing happened to is closed", ctx do
      assert {:ok, %Task{}} = finish(ctx.owner, ctx.goal, shown(ctx))
      refute waits?(ctx.goal)
    end

    test "another failed report is refused", ctx do
      shown = shown(ctx)
      report(ctx.goal, @failure)

      assert finish(ctx.owner, ctx.goal, shown) == {:error, :goal_changed}
      assert waits?(ctx.goal)

      # Looked at again, it closes.
      assert {:ok, %Task{}} = finish(ctx.owner, ctx.goal, shown(ctx))
    end

    test "another finished task is refused", ctx do
      shown = shown(ctx)
      done_task(ctx.cols, ctx.goal)

      assert finish(ctx.owner, ctx.goal, shown) == {:error, :goal_changed}
      assert waits?(ctx.goal)
    end

    test "a report between the first look and the lock is refused", ctx do
      shown = shown(ctx)
      at_first_lock(fn -> report(ctx.goal, @failure) end)

      assert finish(ctx.owner, ctx.goal, shown) == {:error, :goal_changed}
      assert_received :changed_at_lock
      assert waits?(ctx.goal)
    end

    test "someone without access is not told of the change", ctx do
      shown = shown(ctx)
      report(ctx.goal, @failure)

      assert finish(user_fixture(), ctx.goal, shown) == {:error, :not_found}
      assert finish(member(ctx, :read_only), ctx.goal, shown) == {:error, :not_authorized}
    end

    # What the owner's tile of the goal shows.
    defp shown(ctx) do
      assert [tile] = on_wall(ctx.owner)
      Map.take(tile, [:attempts, :last_task_id])
    end
  end

  # `finish/3` looks once before it takes its locks, so these change the goal after
  # that look: when the first lock is taken, in the transaction that then writes.
  describe "a change between the first look and the lock" do
    test "an agent's success, a new open task or a lost access is seen", ctx do
      member = member(ctx, :modify)
      access = where(BoardUser, user_id: ^member.id)
      goal = where(Task, id: ^ctx.goal.id)

      for {change, reason} <- [
            {fn -> Repo.update_all(goal, set: [after_goal_status: :succeeded]) end, :not_failed},
            {fn -> task_fixture(ctx.cols["Ready"], %{parent_id: ctx.goal.id}) end, :open_work},
            {fn -> Repo.update_all(access, set: [access: :read_only]) end, :not_authorized}
          ] do
        undone(fn ->
          at_first_lock(change)
          assert finish(member, ctx.goal) == {:error, reason}
          assert_received :changed_at_lock
          assert [%{"exit_code" => 1}] = stored(ctx.goal).after_goal_attempts
          refute stored(ctx.goal).column_id == ctx.cols["Done"].id
        end)
      end
    end

    defp undone(fun) do
      Repo.transaction(fn ->
        fun.()
        Repo.rollback(:undone)
      end)
    end

    # Runs `change` once, in this process, when its next column lock is taken.
    defp at_first_lock(change) do
      test = self()
      id = {__MODULE__, make_ref()}

      handler = fn _event, _measurements, %{query: query}, _config ->
        if self() == test and query =~ "pg_advisory_xact_lock" do
          :telemetry.detach(id)
          change.()
          send(test, :changed_at_lock)
        end
      end

      :ok = :telemetry.attach(id, [:kanban, :repo, :query], handler, nil)
      on_exit(fn -> :telemetry.detach(id) end)
    end
  end

  describe "what it records" do
    test "the stored attempt has the person as its source", ctx do
      member = member(ctx, :modify)
      assert {:ok, _} = finish(member, ctx.goal)

      goal = stored(ctx.goal)
      assert [%{"exit_code" => 1}, closed] = goal.after_goal_attempts
      assert closed == goal.after_goal_result
      assert closed["source"] == "person"
      assert closed["user_id"] == member.id
      assert {:ok, _time, 0} = DateTime.from_iso8601(closed["closed_at"])

      # Nothing a hook would have reported.
      assert closed |> Map.keys() |> Enum.sort() == ~w(closed_at source user_id)
    end

    test "telemetry says a person closed it, not that a hook succeeded", ctx do
      attach_telemetry([
        [:kanban, :goal, :manually_closed],
        [:kanban, :goal, :after_goal_succeeded]
      ])

      assert {:ok, _} = finish(ctx.owner, ctx.goal)

      assert_receive {:telemetry_event, [:kanban, :goal, :manually_closed], %{count: 1}, metadata}

      assert metadata == %{
               goal_id: ctx.goal.id,
               board_id: ctx.board.id,
               actor_user_id: ctx.owner.id
             }

      refute_receive {:telemetry_event, _event, _measurements, _metadata}
    end

    test "after goal: Mark as finished unblocks them too (D585)", ctx do
      dependent =
        ctx.cols["Ready"]
        |> task_fixture()
        |> Ecto.Changeset.change(dependencies: [ctx.goal.identifier], status: :blocked)
        |> Repo.update!()

      assert {:ok, _} = finish(ctx.owner, ctx.goal)
      assert stored(dependent).status == :open
    end

    test "a refusal emits nothing", ctx do
      attach_telemetry([:kanban, :goal, :manually_closed])
      assert {:error, _} = finish(user_fixture(), ctx.goal)
      refute_receive {:telemetry_event, _event, _measurements, _metadata}
    end
  end
end
