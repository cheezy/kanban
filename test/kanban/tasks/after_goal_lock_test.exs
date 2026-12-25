defmodule Kanban.Tasks.AfterGoalLockTest do
  @moduledoc """
  Tests for `Kanban.Tasks.AfterGoalLock`, and that every write to a goal's
  `after_goal` lifecycle takes its locks in the one safe order: the board's
  columns, then the goal's row.
  """

  use Kanban.DataCase

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnLockHelpers, only: [held_column_locks: 0]
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Tasks.AfterGoalLock
  alias Kanban.Tasks.Goals

  @failure %{"exit_code" => 1, "output" => "", "duration_ms" => 5}
  @success %{"exit_code" => 0, "output" => "", "duration_ms" => 5}

  setup do
    board = board_fixture(user_fixture())
    column = column_fixture(board, %{name: "Doing"})
    done = column_fixture(board, %{name: "Done"})

    goal =
      column
      |> task_fixture(%{type: :goal})
      |> Ecto.Changeset.change(after_goal_status: :pending)
      |> Repo.update!()

    %{goal: goal, column: column, done: done}
  end

  # The advisory and goal row locks `fun` takes and its writes to a task, in
  # order.
  defp lock_steps(fun) do
    attach_telemetry([:kanban, :repo, :query])
    fun.()
    collect_steps([])
  end

  defp collect_steps(steps) do
    receive do
      {:telemetry_event, [:kanban, :repo, :query], _measurements, metadata} ->
        collect_steps([step(metadata.query, metadata.params) | steps])
    after
      0 -> steps |> Enum.reject(&is_nil/1) |> Enum.reverse()
    end
  end

  defp step("SELECT pg_advisory_xact_lock($1)", [column_id]), do: {:column, column_id}
  defp step("UPDATE \"tasks\"" <> _rest, _params), do: :write

  defp step(query, params),
    do: if(String.ends_with?(query, "FOR NO KEY UPDATE"), do: {:goal, hd(params)})

  describe "lock_columns/1" do
    test "locks every column of the goal's board", %{goal: goal, column: column, done: done} do
      other_board_column = column_fixture(board_fixture(user_fixture()))

      [first, second] = Enum.sort([column.id, done.id])

      assert lock_steps(fn -> assert :ok = AfterGoalLock.lock_columns(goal.id) end) ==
               [{:column, first}, {:column, second}]

      refute other_board_column.id in held_column_locks()
    end

    test "locks nothing for a goal that is gone" do
      assert lock_steps(fn -> assert :ok = AfterGoalLock.lock_columns(-1) end) == []
    end
  end

  describe "lock_goal/1 and lock_goal!/1" do
    test "return the goal as it stands now, not as the caller read it", %{goal: goal} do
      goal |> Ecto.Changeset.change(after_goal_result: @failure) |> Repo.update!()

      assert AfterGoalLock.lock_goal(goal.id).after_goal_result == @failure
      assert AfterGoalLock.lock_goal!(goal.id).after_goal_result == @failure
    end

    test "answer nil, or raise, for a goal that is gone" do
      assert AfterGoalLock.lock_goal(-1) == nil
      assert_raise Ecto.NoResultsError, fn -> AfterGoalLock.lock_goal!(-1) end
    end
  end

  describe "lock order" do
    test "a success locks the columns, then the goal, before it writes", ctx do
      steps =
        lock_steps(fn -> Goals.mark_after_goal_succeeded_and_promote(ctx.goal, @success) end)

      assert_columns_then_goal(steps, ctx)
    end

    test "the grace window's promotion locks the columns, then the goal, before it writes", ctx do
      steps = lock_steps(fn -> Goals.promote_after_grace_window(ctx.goal.id, @success) end)

      assert_columns_then_goal(steps, ctx)
    end

    test "a failure locks only the goal", %{goal: goal} do
      goal_id = goal.id

      assert [{:goal, ^goal_id}, :write] =
               lock_steps(fn -> Goals.record_after_goal_failure(goal, @failure) end)
    end
  end

  defp assert_columns_then_goal(steps, %{goal: goal, column: column, done: done}) do
    [first, second] = Enum.sort([column.id, done.id])

    assert [{:column, ^first}, {:column, ^second}, {:goal, goal_id}, :write | _rest] = steps
    assert goal_id == goal.id
  end
end
