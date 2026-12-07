defmodule Kanban.Tasks.PromoteGoalsTest do
  @moduledoc """
  `Kanban.Tasks.promote_to_ready/4` with `goal_ids:` (W3032): a goal stands
  for its live work and defect children in Backlog on the same board, under
  the same guards as a task promote.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Task

  setup do
    user = user_fixture()
    board = board_fixture(user)

    %{
      user: user,
      scope: user_scope_fixture(user),
      board: board,
      backlog: column_fixture(board, %{name: "Backlog", position: 1}),
      ready: column_fixture(board, %{name: "Ready", position: 2}),
      doing: column_fixture(board, %{name: "Doing", position: 3}),
      done: column_fixture(board, %{name: "Done", position: 4})
    }
  end

  defp goal_fixture(column), do: task_fixture(column, %{type: :goal})

  defp child_fixture(column, goal, attrs \\ %{}),
    do: task_fixture(column, Map.put(attrs, :parent_id, goal.id))

  defp archive!(task) do
    task
    |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second))
    |> Repo.update!()
  end

  defp column_of(task), do: Repo.reload!(task).column_id

  defp ready_ids(ready) do
    from(t in Task,
      where: t.column_id == ^ready.id and is_nil(t.archived_at) and t.type != :goal,
      order_by: t.position,
      select: t.id
    )
    |> Repo.all()
  end

  defp children_of(goal) do
    from(t in Task, where: t.parent_id == ^goal.id, order_by: t.id, select: t.id)
    |> Repo.all()
  end

  # Children inserted directly, so the ceiling tests do not run the full
  # create path a hundred times.
  defp insert_children!(column, goal, count, offset \\ 0) do
    now = NaiveDateTime.utc_now(:second)

    rows =
      for i <- 1..count do
        %{
          title: "Bulk child #{i}",
          identifier: "GC#{System.unique_integer([:positive])}",
          type: :work,
          status: :open,
          priority: :medium,
          position: 100 + offset + i,
          column_id: column.id,
          parent_id: goal.id,
          inserted_at: now,
          updated_at: now
        }
      end

    {^count, _} = Repo.insert_all(Task, rows)
    :ok
  end

  describe "goal_ids" do
    test "promote_to_ready with goal_ids moves the goal's Backlog children to Ready", ctx do
      goal = goal_fixture(ctx.backlog)
      work = child_fixture(ctx.backlog, goal)
      defect = child_fixture(ctx.backlog, goal, %{type: :defect})
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")
      attach_telemetry([:kanban, :task, :moved])

      assert {:ok, %{promoted: promoted, already_ready: []}} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [], goal_ids: [goal.id])

      # The tasks, in their Backlog order, never the goal.
      assert Enum.map(promoted, & &1.id) == [work.id, defect.id]
      assert ready_ids(ctx.ready) == [work.id, defect.id]

      # Each moved task is broadcast and counted, as a task promote does.
      for task <- [work, defect] do
        task_id = task.id
        assert_receive {Kanban.Tasks, :task_moved, %{id: ^task_id}}

        assert_receive {:telemetry_event, [:kanban, :task, :moved], %{count: 1},
                        %{task_id: ^task_id, to_column_id: to_column_id}}

        assert to_column_id == ctx.ready.id
      end

      refute_receive {:telemetry_event, [:kanban, :task, :moved], _, _}

      # The goal row was never moved itself: its placement followed its
      # children through the move path, to the column they now share.
      assert column_of(goal) == ctx.ready.id
    end

    test "promote_to_ready with goal_ids leaves the goal's Doing and Done children in place",
         ctx do
      goal = goal_fixture(ctx.backlog)
      backlog = child_fixture(ctx.backlog, goal)
      doing = child_fixture(ctx.doing, goal)
      done = child_fixture(ctx.done, goal)
      archived = ctx.backlog |> child_fixture(goal) |> archive!()

      assert {:ok, %{promoted: [moved], already_ready: []}} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [], goal_ids: [goal.id])

      assert moved.id == backlog.id
      assert column_of(doing) == ctx.doing.id
      assert column_of(done) == ctx.done.id
      assert column_of(archived) == ctx.backlog.id
    end

    test "promote_to_ready dedupes a task named directly and through its goal", ctx do
      goal = goal_fixture(ctx.backlog)
      [a, b] = for _ <- 1..2, do: child_fixture(ctx.backlog, goal)
      attach_telemetry([:kanban, :task, :moved])

      assert {:ok, %{promoted: promoted}} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [b.id, a.id], goal_ids: [goal.id])

      assert Enum.map(promoted, & &1.id) == [a.id, b.id]
      assert ready_ids(ctx.ready) == [a.id, b.id]

      for task <- [a, b] do
        task_id = task.id
        assert_receive {:telemetry_event, [:kanban, :task, :moved], _, %{task_id: ^task_id}}
      end

      refute_receive {:telemetry_event, [:kanban, :task, :moved], _, _}
    end

    test "promote_to_ready counts a goal named twice once", ctx do
      goal = goal_fixture(ctx.backlog)
      child = child_fixture(ctx.backlog, goal)

      assert {:ok, %{promoted: [%{id: child_id}]}} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [], goal_ids: [goal.id, goal.id])

      assert child_id == child.id
      assert column_of(child) == ctx.ready.id
    end

    test "promote_to_ready refuses a goal id from another board", ctx do
      own_goal = goal_fixture(ctx.backlog)
      own_child = child_fixture(ctx.backlog, own_goal)

      other_board = board_fixture(ctx.user)
      other_backlog = column_fixture(other_board, %{name: "Backlog"})
      _other_ready = column_fixture(other_board, %{name: "Ready", position: 1})
      other_goal = goal_fixture(other_backlog)
      other_child = child_fixture(other_backlog, other_goal)

      assert {:error, :not_found} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [],
                 goal_ids: [own_goal.id, other_goal.id]
               )

      # Nothing moves on either board.
      assert column_of(own_child) == ctx.backlog.id
      assert column_of(other_child) == other_backlog.id

      # The same refusal for a goal archived since the app read it, a work
      # task sent as a goal, and an id that names nothing. Each is sent beside
      # a good goal, so the refusal comes from the goal lookup and not from
      # an expansion that found no task.
      archived_goal = ctx.backlog |> goal_fixture() |> archive!()
      _archived_child = child_fixture(ctx.backlog, archived_goal)

      for goal_id <- [archived_goal.id, own_child.id, own_goal.id + 1_000_000] do
        assert {:error, :not_found} =
                 Tasks.promote_to_ready(ctx.scope, ctx.board, [],
                   goal_ids: [own_goal.id, goal_id]
                 ),
               inspect(goal_id)
      end

      assert column_of(own_child) == ctx.backlog.id
    end

    test "promote_to_ready refuses when the expanded set breaks the WIP limit and moves nothing",
         ctx do
      ready = ctx.ready |> Ecto.Changeset.change(wip_limit: 2) |> Repo.update!()
      _in_ready = task_fixture(ready)
      goal = goal_fixture(ctx.backlog)
      children = for _ <- 1..2, do: child_fixture(ctx.backlog, goal)

      assert {:error, :wip_limit_reached} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [], goal_ids: [goal.id])

      for child <- children, do: assert(column_of(child) == ctx.backlog.id)
    end

    test "promote_to_ready with only task_ids is unchanged", ctx do
      task = task_fixture(ctx.backlog)
      goal = goal_fixture(ctx.backlog)
      child = child_fixture(ctx.backlog, goal)

      # A goal named as a task is still refused, and nothing moves.
      assert {:error, {:not_promotable, [goal_id]}} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [task.id, goal.id])

      assert goal_id == goal.id
      assert column_of(task) == ctx.backlog.id
      assert column_of(child) == ctx.backlog.id

      assert {:ok, %{promoted: [moved], already_ready: []}} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [task.id])

      assert moved.id == task.id
      assert column_of(child) == ctx.backlog.id
    end

    test "a goal with no Backlog children refuses alone and adds nothing beside tasks", ctx do
      goal = goal_fixture(ctx.backlog)
      doing = child_fixture(ctx.doing, goal)
      task = task_fixture(ctx.backlog)

      assert {:error, :not_found} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [], goal_ids: [goal.id])

      assert {:ok, %{promoted: [moved]}} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [task.id], goal_ids: [goal.id])

      assert moved.id == task.id
      assert column_of(doing) == ctx.doing.id
    end

    test "a goal whose Backlog children were already promoted refuses on a retry", ctx do
      goal = goal_fixture(ctx.backlog)
      child = child_fixture(ctx.backlog, goal)

      assert {:ok, %{promoted: [_]}} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [], goal_ids: [goal.id])

      assert {:error, :not_found} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [], goal_ids: [goal.id])

      assert column_of(child) == ctx.ready.id
    end

    test "needs_review is set on every task a goal expands to", ctx do
      goal = goal_fixture(ctx.backlog)
      children = for _ <- 1..2, do: child_fixture(ctx.backlog, goal)

      assert {:ok, %{promoted: promoted}} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [],
                 goal_ids: [goal.id],
                 needs_review: true
               )

      assert Enum.all?(promoted, & &1.needs_review)
      for child <- children, do: assert(Repo.reload!(child).needs_review)
      refute Repo.reload!(goal).needs_review
    end

    test "a read-only member cannot promote a goal", ctx do
      goal = goal_fixture(ctx.backlog)
      child = child_fixture(ctx.backlog, goal)
      reader = user_fixture()
      {:ok, _} = Kanban.Boards.add_user_to_board(ctx.board, reader, :read_only, ctx.user)

      assert {:error, :forbidden} =
               reader
               |> user_scope_fixture()
               |> Tasks.promote_to_ready(ctx.board, [], goal_ids: [goal.id])

      assert column_of(child) == ctx.backlog.id
    end

    # Decided (testing_strategy edge case): the expanded set may not pass 100.
    # Each move renumbers its columns under the board's column locks, so a
    # goal of 150 children would hold them for seconds (Step 5.5 measured
    # 7.5 s for 150 and a 15 s timeout for 300); the same 100 bounds a goal
    # promote that bounds a task_ids promote. The WIP limit still applies.
    test "a goal with 150 Backlog children refuses as too many and moves nothing", ctx do
      goal = goal_fixture(ctx.backlog)
      :ok = insert_children!(ctx.backlog, goal, 150)

      assert {:error, :too_many_goal_tasks} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [], goal_ids: [goal.id])

      assert ready_ids(ctx.ready) == []
      assert column_of(goal) == ctx.backlog.id
    end

    test "goals and named tasks coming to exactly 100 tasks pass the ceiling", ctx do
      assert Kanban.Tasks.Promote.max_goal_tasks() == 100

      [first, second] = for _ <- 1..2, do: goal_fixture(ctx.backlog)
      :ok = insert_children!(ctx.backlog, first, 60)
      :ok = insert_children!(ctx.backlog, second, 39, 100)
      named = task_fixture(ctx.backlog)
      # A child named directly is counted once.
      [first_child | _] = children_of(first)

      # A WIP limit one short stops the 100 after the ceiling has let them
      # through, so the boundary shows without moving 100 tasks.
      ctx.ready |> Ecto.Changeset.change(wip_limit: 99) |> Repo.update!()

      assert {:error, :wip_limit_reached} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [named.id, first_child],
                 goal_ids: [first.id, second.id]
               )
    end

    test "goals and named tasks coming to 101 tasks refuse and move nothing", ctx do
      goal = goal_fixture(ctx.backlog)
      :ok = insert_children!(ctx.backlog, goal, 100)
      named = task_fixture(ctx.backlog)

      assert {:error, :too_many_goal_tasks} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [named.id], goal_ids: [goal.id])

      assert ready_ids(ctx.ready) == []
    end

    # A board may hold two columns named Backlog; a goal promote reads only
    # the leftmost, as the web's goal promote does (Step 5.5).
    test "a goal promote moves only the children in the leftmost Backlog column", ctx do
      second_backlog = column_fixture(ctx.board, %{name: " backlog ", position: 5})
      goal = goal_fixture(ctx.backlog)
      left = child_fixture(ctx.backlog, goal)
      right = child_fixture(second_backlog, goal)

      assert {:ok, %{promoted: [%{id: left_id}]}} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [], goal_ids: [goal.id])

      assert left_id == left.id
      assert column_of(right) == second_backlog.id

      # A goal whose only Backlog children sit in the second Backlog has
      # nothing to move.
      other = goal_fixture(ctx.backlog)
      _stray = child_fixture(second_backlog, other)

      assert {:error, :not_found} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [], goal_ids: [other.id])
    end

    # The goal row lands in Ready beside its children and renumbers them, so
    # the answer carries the positions read after every move (Step 5.5).
    test "promoted carries the positions written, with the goal in Ready", ctx do
      _waiting = task_fixture(ctx.ready)
      goal = goal_fixture(ctx.backlog)
      a = child_fixture(ctx.backlog, goal)
      b = child_fixture(ctx.backlog, goal)
      loose = task_fixture(ctx.backlog)

      assert {:ok, %{promoted: promoted}} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [loose.id], goal_ids: [goal.id])

      assert Enum.map(promoted, & &1.id) |> Enum.sort() == Enum.sort([a.id, b.id, loose.id])
      assert column_of(goal) == ctx.ready.id

      for task <- promoted do
        assert task.position == Repo.reload!(task).position, inspect(task.id)
      end
    end

    test "a member removed since the board was read gets not found, not forbidden", ctx do
      goal = goal_fixture(ctx.backlog)
      child = child_fixture(ctx.backlog, goal)
      member = user_fixture()
      {:ok, _} = Kanban.Boards.add_user_to_board(ctx.board, member, :modify, ctx.user)
      scope = user_scope_fixture(member)
      {:ok, _} = Kanban.Boards.remove_user_from_board(ctx.board, member, ctx.user)

      assert {:error, :not_found} =
               Tasks.promote_to_ready(scope, ctx.board, [], goal_ids: [goal.id])

      assert column_of(child) == ctx.backlog.id
    end

    test "the cap counts task_ids and goal_ids together, and the selection checks keep their order",
         ctx do
      task_ids = Enum.to_list(1..60)
      goal_ids = Enum.to_list(1_001..1_041)

      assert {:error, :too_many_tasks} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, task_ids, goal_ids: goal_ids)

      assert {:error, :empty_selection} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [], goal_ids: [])

      assert {:error, :not_found} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [], goal_ids: ["1"])

      assert {:error, :not_found} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, [], goal_ids: "1")

      # A malformed id is reported before the cap, as for task_ids alone.
      assert {:error, :not_found} =
               Tasks.promote_to_ready(ctx.scope, ctx.board, task_ids, goal_ids: [0 | goal_ids])
    end
  end
end
