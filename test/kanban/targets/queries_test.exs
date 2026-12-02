defmodule Kanban.Targets.QueriesTest do
  @moduledoc """
  Tests for the batched lead-time sample behind the delivery-target estimate.

  `list_completed_lead_times_by_board/2` replaced the per-target
  `list_completed_lead_times/1` in W1951: one query serves a whole set of
  boards, and the caller re-pools each target from only that target's own
  boards. These tests pin the grouping (the property that makes re-pooling
  possible), the filters, the inclusive `since` window (W2977), and the
  no-query empty case.

  `viewable_target_ids/2` (W2975) is the batched form of `viewable_target/2`
  behind the app's `can_open`; its test pins that the two never disagree.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Boards
  alias Kanban.Targets.Queries

  @day_seconds 86_400

  # Well before the helper's default completed_at, so every default fixture is
  # inside the window and only the window tests move a fixture out of it.
  @since ~U[2026-06-01 00:00:00Z]

  setup do
    user = user_fixture()
    board = board_fixture(user)
    column = column_fixture(board)

    other_board = board_fixture(user)
    other_column = column_fixture(other_board)

    %{
      board: board,
      column: column,
      other_board: other_board,
      other_column: other_column
    }
  end

  # A completed non-goal task with an EXACT lead time of `days`, both
  # timestamps pinned so assertions never depend on the wall clock.
  # inserted_at is not castable to the past through the changeset, so this
  # bypasses the cast allow-list the same way the targets tests do.
  defp completed_with_lead(column, days, completed_at \\ ~U[2026-07-01 12:00:00Z]) do
    column
    |> task_fixture()
    |> Ecto.Changeset.change(
      status: :completed,
      completed_at: completed_at,
      inserted_at: completed_at |> DateTime.to_naive() |> NaiveDateTime.add(-days * @day_seconds)
    )
    |> Repo.update!()
  end

  describe "list_completed_lead_times_by_board/2" do
    test "list_completed_lead_times_by_board/2 leaves out tasks completed before since", ctx do
      completed_with_lead(ctx.column, 1)
      completed_with_lead(ctx.column, 7, DateTime.add(@since, -1, :second))
      completed_with_lead(ctx.other_column, 3, ~U[2025-01-01 12:00:00Z])

      assert Queries.list_completed_lead_times_by_board(
               [ctx.board.id, ctx.other_board.id],
               @since
             ) == %{ctx.board.id => [1.0 * @day_seconds]}
    end

    test "list_completed_lead_times_by_board/2 includes a task completed exactly at since",
         ctx do
      completed_with_lead(ctx.column, 2, @since)

      assert Queries.list_completed_lead_times_by_board([ctx.board.id], @since) ==
               %{ctx.board.id => [2.0 * @day_seconds]}
    end

    test "list_completed_lead_times_by_board/2 returns float seconds keyed by board id", ctx do
      completed_with_lead(ctx.column, 1)
      completed_with_lead(ctx.other_column, 3)

      sample =
        Queries.list_completed_lead_times_by_board([ctx.board.id, ctx.other_board.id], @since)

      assert Map.keys(sample) |> Enum.sort() == Enum.sort([ctx.board.id, ctx.other_board.id])
      assert sample |> Map.values() |> List.flatten() |> Enum.all?(&is_float/1)
      assert sample[ctx.other_board.id] == [3.0 * @day_seconds]
    end

    test "groups completed non-goal lead times by board id", ctx do
      completed_with_lead(ctx.column, 1)
      completed_with_lead(ctx.other_column, 3)

      sample =
        Queries.list_completed_lead_times_by_board([ctx.board.id, ctx.other_board.id], @since)

      assert sample == %{
               ctx.board.id => [1.0 * @day_seconds],
               ctx.other_board.id => [3.0 * @day_seconds]
             }
    end

    test "returns the same pooled sample the per-target fetch produced", ctx do
      # The replacement contract: flat-mapping one board's entry back out
      # yields exactly the list the old flat query returned for that board.
      for days <- [1, 2, 4], do: completed_with_lead(ctx.column, days)

      pooled =
        [ctx.board.id]
        |> Queries.list_completed_lead_times_by_board(@since)
        |> Enum.flat_map(fn {_board_id, leads} -> leads end)
        |> Enum.sort()

      assert pooled == [1.0 * @day_seconds, 2.0 * @day_seconds, 4.0 * @day_seconds]
    end

    test "omits a board with no completed non-goal history", ctx do
      # An open task and a completed GOAL are both excluded, so the board has
      # no key at all rather than an empty list.
      task_fixture(ctx.column)
      ctx.column |> task_fixture(%{type: :goal}) |> complete_task()
      completed_with_lead(ctx.other_column, 2)

      sample =
        Queries.list_completed_lead_times_by_board([ctx.board.id, ctx.other_board.id], @since)

      refute Map.has_key?(sample, ctx.board.id)
      assert sample == %{ctx.other_board.id => [2.0 * @day_seconds]}
    end

    test "ignores boards that were not asked for", ctx do
      completed_with_lead(ctx.column, 1)
      completed_with_lead(ctx.other_column, 3)

      assert Queries.list_completed_lead_times_by_board([ctx.board.id], @since) ==
               %{ctx.board.id => [1.0 * @day_seconds]}
    end

    test "returns an empty map for an empty board list without querying", ctx do
      completed_with_lead(ctx.column, 1)

      assert Queries.list_completed_lead_times_by_board([], @since) == %{}
    end
  end

  describe "viewable_target_ids/2" do
    test "agrees with viewable_target/2" do
      viewer = user_fixture()
      owner = user_fixture()
      shared = board_fixture(owner)
      hidden = board_fixture(owner)
      {:ok, _} = Boards.add_user_to_board(shared, viewer, :read_only, owner)

      [owned, viewable, _partial, _hidden, _empty] =
        targets = [
          delivery_target_fixture(viewer),
          target_with_goals(owner, [shared]),
          target_with_goals(owner, [shared, hidden]),
          target_with_goals(owner, [hidden]),
          delivery_target_fixture(owner)
        ]

      ids = Enum.map(targets, & &1.id)
      one_by_one = ids |> Enum.filter(&Queries.viewable_target(viewer.id, &1)) |> MapSet.new()

      assert Queries.viewable_target_ids(viewer.id, ids) == one_by_one
      assert one_by_one == MapSet.new([owned.id, viewable.id])
      assert Queries.viewable_target_ids(viewer.id, []) == MapSet.new()
    end
  end

  # A target `owner` owns with one member goal on each of `boards`.
  defp target_with_goals(owner, boards) do
    target = delivery_target_fixture(owner)

    for board <- boards do
      board
      |> column_fixture()
      |> task_fixture(%{type: :goal})
      |> Ecto.Changeset.change(target_id: target.id)
      |> Repo.update!()
    end

    target
  end

  defp complete_task(task) do
    task
    |> Ecto.Changeset.change(status: :completed, completed_at: ~U[2026-07-01 12:00:00Z])
    |> Repo.update!()
  end
end
