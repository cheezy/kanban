defmodule Kanban.Tasks.ColumnGoalsTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.ColumnGoals
  alias Kanban.Tasks.Task

  setup do
    user = user_fixture()
    board = board_fixture(user)
    backlog = column_fixture(board, %{name: "Backlog", position: 0})
    done = column_fixture(board, %{name: "Done", position: 1})
    %{scope: user_scope_fixture(user), board: board, backlog: backlog, done: done}
  end

  defp set!(task, fields) do
    from(t in Task, where: t.id == ^task.id) |> Repo.update_all(set: fields)
    Repo.reload!(task)
  end

  defp archive!(task), do: set!(task, archived_at: DateTime.utc_now(:second))

  defp child!(column, goal, attrs \\ %{}) do
    column |> task_fixture(attrs) |> set!(parent_id: goal.id)
  end

  defp page!(scope, column, opts \\ []) do
    {:ok, page} = Tasks.list_column_page(scope, column, opts)
    page
  end

  # Counts the Repo queries this test process issues while `fun` runs. The
  # handler is global, so it keeps only this process's queries (telemetry runs
  # in the querying process), which keeps the module async-safe.
  defp count_queries(fun) do
    ref = :counters.new(1, [])
    test_pid = self()
    handler_id = "column-goals-qc-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, _metadata, _config ->
        if self() == test_pid, do: :counters.add(ref, 1, 1)
      end,
      nil
    )

    try do
      fun.()
      :counters.get(ref, 1)
    after
      :telemetry.detach(handler_id)
    end
  end

  describe "list_column_page/3 goals (W3031)" do
    test "returns parent_id for a goal's task and nil for a loose task", ctx do
      goal = task_fixture(ctx.backlog, %{type: :goal})
      child = child!(ctx.backlog, goal)
      loose = task_fixture(ctx.backlog)

      page = page!(ctx.scope, ctx.backlog)
      parents = Map.new(page.tasks, &{&1.id, &1.parent_id})

      assert parents[child.id] == goal.id
      assert parents[loose.id] == nil
    end

    test "lists each goal of the page once with done and total", ctx do
      goal = task_fixture(ctx.backlog, %{type: :goal, title: "Ship the app"})
      child!(ctx.backlog, goal)
      child!(ctx.backlog, goal, %{type: :defect})
      ctx.done |> child!(goal) |> set!(status: :completed)

      page = page!(ctx.scope, ctx.backlog)

      assert page.goals == [
               %{
                 id: goal.id,
                 identifier: goal.identifier,
                 title: "Ship the app",
                 done: 1,
                 total: 3
               }
             ]
    end

    test "never counts goals in total, per_page or next_page", ctx do
      goal = task_fixture(ctx.backlog, %{type: :goal})
      for _ <- 1..3, do: child!(ctx.backlog, goal)

      page = page!(ctx.scope, ctx.backlog)

      assert page.total == 3
      assert length(page.tasks) == 3
      assert page.per_page == 100
      assert page.next_page == nil
      assert [%{id: id}] = page.goals
      assert id == goal.id
    end

    test "lists goals in the order their first task appears on the page", ctx do
      first = task_fixture(ctx.backlog, %{type: :goal})
      second = task_fixture(ctx.backlog, %{type: :goal})
      child!(ctx.backlog, second)
      child!(ctx.backlog, first)
      child!(ctx.backlog, second)

      assert Enum.map(page!(ctx.scope, ctx.backlog).goals, & &1.id) == [second.id, first.id]
    end

    test "leaves out goals whose tasks are all on other pages", ctx do
      early = task_fixture(ctx.backlog, %{type: :goal})
      late = task_fixture(ctx.backlog, %{type: :goal})
      child!(ctx.backlog, early)
      for _ <- 1..99, do: task_fixture(ctx.backlog)
      child!(ctx.backlog, late)

      assert Enum.map(page!(ctx.scope, ctx.backlog).goals, & &1.id) == [early.id]
      assert Enum.map(page!(ctx.scope, ctx.backlog, page: 2).goals, & &1.id) == [late.id]
    end

    test "counts an archived child in neither done nor total", ctx do
      goal = task_fixture(ctx.backlog, %{type: :goal})
      child!(ctx.backlog, goal)
      ctx.done |> child!(goal) |> set!(status: :completed) |> archive!()
      ctx.done |> child!(goal) |> archive!()

      assert [%{done: 0, total: 1}] = page!(ctx.scope, ctx.backlog).goals
    end

    test "returns an empty goals list for a column with no goal tasks", ctx do
      assert page!(ctx.scope, ctx.backlog).goals == []

      task_fixture(ctx.backlog)
      assert page!(ctx.scope, ctx.backlog).goals == []
    end

    test "leaves out an archived goal while its task keeps parent_id", ctx do
      goal = task_fixture(ctx.backlog, %{type: :goal})
      child = child!(ctx.backlog, goal)
      archive!(goal)

      page = page!(ctx.scope, ctx.backlog)

      assert page.goals == []
      assert [%{id: child_id, parent_id: parent_id}] = page.tasks
      assert {child_id, parent_id} == {child.id, goal.id}
    end

    test "never lists a goal on another board, nor counts its other children", ctx do
      other_board = board_fixture(user_fixture())
      other_column = column_fixture(other_board)
      foreign = task_fixture(other_column, %{type: :goal, title: "Secret plan"})
      child!(other_column, foreign)
      child!(ctx.backlog, foreign)

      assert page!(ctx.scope, ctx.backlog).goals == []

      local = task_fixture(ctx.backlog, %{type: :goal})
      child!(ctx.backlog, local)
      child!(other_column, local)

      assert [%{id: id, total: 1}] = page!(ctx.scope, ctx.backlog).goals
      assert id == local.id
    end

    test "agrees with the web board's goal card on done and total", ctx do
      other_column = column_fixture(board_fixture(user_fixture()))
      goal = task_fixture(ctx.backlog, %{type: :goal})
      child!(ctx.backlog, goal)
      child!(ctx.backlog, goal, %{type: :defect})
      ctx.done |> child!(goal) |> set!(status: :completed)
      ctx.done |> child!(goal) |> set!(status: :completed) |> archive!()
      ctx.backlog |> child!(goal) |> archive!()
      child!(other_column, goal)

      web =
        KanbanWeb.BoardLive.Goals.compute_goal_progress(%{ctx.backlog.id => [goal]}, ctx.board.id)

      assert [%{done: done, total: total}] = page!(ctx.scope, ctx.backlog).goals
      assert {done, total} == {web[goal.id].completed, web[goal.id].total}
      assert {done, total} == {1, 3}
    end

    test "lists a goal whose tasks span two pages on both, with its board-wide counts", ctx do
      goal = task_fixture(ctx.backlog, %{type: :goal})
      for _ <- 1..150, do: child!(ctx.backlog, goal)

      first = page!(ctx.scope, ctx.backlog)
      second = page!(ctx.scope, ctx.backlog, page: 2)

      assert {length(first.tasks), length(second.tasks)} == {100, 50}
      assert {first.total, first.next_page, second.next_page} == {150, 2, nil}
      assert [%{id: id, done: 0, total: 150}] = first.goals
      assert id == goal.id
      assert second.goals == first.goals
    end

    test "returns no goal data for a column the person cannot see", ctx do
      goal = task_fixture(ctx.backlog, %{type: :goal})
      child!(ctx.backlog, goal)
      stranger = user_scope_fixture(user_fixture())

      assert Tasks.list_column_page(stranger, ctx.backlog) == {:error, :not_found}
    end
  end

  describe "for_page/2" do
    test "issues no query when no task has a goal", ctx do
      tasks = [task_fixture(ctx.backlog), task_fixture(ctx.backlog)]

      assert count_queries(fn -> assert ColumnGoals.for_page(tasks, ctx.board.id) == [] end) ==
               0
    end

    test "loads any number of goals with the same fixed number of queries", ctx do
      one = for goal <- goals!(ctx.backlog, 1), do: child!(ctx.backlog, goal)
      five = for goal <- goals!(ctx.backlog, 5), do: child!(ctx.backlog, goal)

      one_count =
        count_queries(fn -> assert length(ColumnGoals.for_page(one, ctx.board.id)) == 1 end)

      five_count =
        count_queries(fn -> assert length(ColumnGoals.for_page(five, ctx.board.id)) == 5 end)

      assert one_count == 1
      assert five_count == one_count
    end
  end

  defp goals!(column, n), do: for(_ <- 1..n, do: task_fixture(column, %{type: :goal}))
end
