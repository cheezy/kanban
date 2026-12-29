defmodule Kanban.Tasks.DependenciesTest do
  @moduledoc """
  Direct unit tests for the dependency logic module (W1448): multi-hop circular
  detection, blocking-status recomputation, and the dependency/dependent trees.
  Dependency *format* and *self-reference* validation live in Kanban.Tasks.Task's
  changeset, not here, and are covered by the task-schema tests; the check that
  each dependency names a task on the same board is here.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Repo
  alias Kanban.Tasks.Dependencies
  alias Kanban.Tasks.Task

  setup do
    user = user_fixture()
    board = board_fixture(user)
    column = column_fixture(board)
    %{board: board, column: column}
  end

  defp set_deps(task, deps),
    do: task |> Ecto.Changeset.change(%{dependencies: deps}) |> Repo.update!()

  defp set_status(task, status),
    do: task |> Ecto.Changeset.change(%{status: status}) |> Repo.update!()

  describe "validate_circular_dependencies/1" do
    test "flags a multi-hop cycle (A -> B -> A)", %{column: column} do
      task_a = task_fixture(column)
      task_b = task_fixture(column)
      # Persist B depends on A (no cycle yet), then try to make A depend on B.
      set_deps(task_b, [task_a.identifier])

      changeset =
        task_a
        |> Task.changeset(%{dependencies: [task_b.identifier]})
        |> Dependencies.validate_circular_dependencies()

      assert "creates a circular dependency" in errors_on(changeset).dependencies
    end

    test "allows a non-cyclic dependency", %{column: column} do
      task_a = task_fixture(column)
      task_b = task_fixture(column)

      changeset =
        task_b
        |> Task.changeset(%{dependencies: [task_a.identifier]})
        |> Dependencies.validate_circular_dependencies()

      errors = errors_on(changeset)
      refute Map.has_key?(errors, :dependencies)
    end

    test "skips the check when :dependencies is not in the changeset changes", %{column: column} do
      task_a = task_fixture(column)

      changeset =
        task_a
        |> Task.changeset(%{title: "A renamed title"})
        |> Dependencies.validate_circular_dependencies()

      errors = errors_on(changeset)
      refute Map.has_key?(errors, :dependencies)
    end

    test "skips the check when dependencies are explicitly cleared to []", %{column: column} do
      task_a = task_fixture(column)
      task_b = task_fixture(column)
      set_deps(task_b, [task_a.identifier])

      changeset =
        task_b
        |> Task.changeset(%{dependencies: []})
        |> Dependencies.validate_circular_dependencies()

      errors = errors_on(changeset)
      refute Map.has_key?(errors, :dependencies)
    end

    test "does not run the DB cycle check for an unpersisted task (no id)" do
      changeset =
        %Task{}
        |> Task.changeset(%{dependencies: ["W999"]})
        |> Dependencies.validate_circular_dependencies()

      errors = errors_on(changeset)
      refute Map.has_key?(errors, :dependencies)
    end
  end

  describe "validate_dependencies_exist/2" do
    defp deps_errors(changeset), do: changeset |> errors_on() |> Map.get(:dependencies, [])

    test "accepts identifiers of tasks on the same board, archived ones included", %{
      column: column
    } do
      open = task_fixture(column)
      archived = task_fixture(column, %{archived_at: DateTime.utc_now(:second)})

      changeset =
        column
        |> task_fixture()
        |> Task.changeset(%{dependencies: [open.identifier, archived.identifier]})
        |> Dependencies.validate_dependencies_exist()

      assert deps_errors(changeset) == []
    end

    test "names every identifier with no task on the board, once each", %{column: column} do
      changeset =
        column
        |> task_fixture()
        |> Task.changeset(%{dependencies: ["W900", "W901", "W900"]})
        |> Dependencies.validate_dependencies_exist()

      assert deps_errors(changeset) == ["lists tasks that are not on this board: W900, W901"]
    end

    test "refuses an identifier that exists only on another board", %{column: column} do
      other_column = column_fixture(board_fixture(user_fixture()))
      task_fixture(other_column)
      only_elsewhere = task_fixture(other_column)
      task = task_fixture(column)
      refute only_elsewhere.identifier == task.identifier

      changeset =
        task
        |> Task.changeset(%{dependencies: [only_elsewhere.identifier]})
        |> Dependencies.validate_dependencies_exist()

      assert deps_errors(changeset) == [
               "lists tasks that are not on this board: #{only_elsewhere.identifier}"
             ]
    end

    test "counts `known` identifiers as present", %{column: column} do
      changeset =
        column
        |> task_fixture()
        |> Task.changeset(%{dependencies: ["W900"]})
        |> Dependencies.validate_dependencies_exist(["W900"])

      assert deps_errors(changeset) == []
    end

    test "skips the check when :dependencies is not among the changes", %{column: column} do
      task = column |> task_fixture() |> set_deps(["W900"])

      changeset =
        task
        |> Task.changeset(%{title: "Renamed with a dangling dependency"})
        |> Dependencies.validate_dependencies_exist()

      assert deps_errors(changeset) == []
    end

    test "adds nothing to a self-dependency or a list that failed its format check", %{
      column: column
    } do
      task = task_fixture(column)

      self_dep =
        task
        |> Task.changeset(%{dependencies: [task.identifier]})
        |> Dependencies.validate_dependencies_exist()

      assert deps_errors(self_dep) == ["cannot depend on itself"]

      bad_format =
        task
        |> Ecto.Changeset.change(%{dependencies: ["W900"]})
        |> Ecto.Changeset.add_error(:dependencies, "must be a list of task identifiers (strings)")
        |> Dependencies.validate_dependencies_exist()

      assert deps_errors(bad_format) == ["must be a list of task identifiers (strings)"]
    end
  end

  describe "update_task_blocking_status/1" do
    test "leaves a task with no dependencies unchanged", %{column: column} do
      task = task_fixture(column)
      assert {:ok, result} = Dependencies.update_task_blocking_status(task)
      assert result.status == task.status
    end

    test "marks a task :blocked when a dependency is incomplete", %{column: column} do
      dep = task_fixture(column)
      main = set_deps(task_fixture(column), [dep.identifier])

      assert {:ok, updated} = Dependencies.update_task_blocking_status(main)
      assert updated.status == :blocked
    end

    test "marks a blocked task :open once every dependency is completed", %{column: column} do
      dep = set_status(task_fixture(column), :completed)

      main =
        task_fixture(column)
        |> set_deps([dep.identifier])
        |> set_status(:blocked)

      assert {:ok, updated} = Dependencies.update_task_blocking_status(main)
      assert updated.status == :open
    end
  end

  describe "status_when_released/2 (D530)" do
    setup %{board: board} do
      ready = column_fixture(board, %{name: "Ready"})
      %{ready: ready, doing: column_fixture(board, %{name: "Doing"})}
    end

    test "is :blocked while a dependency is unfinished, and :open once all are done", ctx do
      done = set_status(task_fixture(ctx.ready), :completed)
      dep = task_fixture(ctx.ready)
      task = set_deps(task_fixture(ctx.doing), [done.identifier, dep.identifier])

      for {dep_status, released} <- [open: :blocked, completed: :open],
          status <- [:in_progress, :blocked] do
        Task |> Repo.get!(dep.id) |> set_status(dep_status)
        assert Dependencies.status_when_released(%{task | status: status}, ctx.ready) == released
      end

      # It only reads: the row keeps the status it had.
      assert Repo.get!(Task, task.id).status == task.status
    end

    test "keeps a task with no dependencies :blocked when somebody set that by hand", ctx do
      task = task_fixture(ctx.doing)

      for {status, released} <- [in_progress: :open, blocked: :blocked],
          dependencies <- [nil, []] do
        task = %{task | status: status, dependencies: dependencies}
        assert Dependencies.status_when_released(task, ctx.ready) == released
      end
    end
  end

  describe "waits_for?/3 (W3311)" do
    setup %{column: column} do
      %{awaited: task_fixture(column, %{type: :goal})}
    end

    test "is true for the task itself, alone or among others", ctx do
      other = task_fixture(ctx.column)
      assert waits_for?([ctx.awaited], ctx)
      assert waits_for?([other, ctx.awaited], ctx)
    end

    test "is false for no dependencies, unknown ones and unrelated tasks", ctx do
      refute waits_for?([], ctx)
      refute Dependencies.waits_for?(["W999"], ctx.awaited.identifier, ctx.board.id)
      refute waits_for?([task_fixture(ctx.column)], ctx)
    end

    test "follows dependencies over several hops", ctx do
      near = set_deps(task_fixture(ctx.column), [ctx.awaited.identifier])
      middle = set_deps(task_fixture(ctx.column), [near.identifier])
      far = set_deps(task_fixture(ctx.column), [middle.identifier])

      assert waits_for?([far], ctx)
    end

    test "follows a goal to its unfinished children", ctx do
      goal = task_fixture(ctx.column, %{type: :goal})
      child = task_fixture(ctx.column, %{parent_id: goal.id})
      refute waits_for?([goal], ctx)

      set_deps(child, [ctx.awaited.identifier])
      assert waits_for?([goal], ctx)
    end

    test "ignores an archived child, which holds no goal up", ctx do
      goal = task_fixture(ctx.column, %{type: :goal})

      ctx.column
      |> task_fixture(%{parent_id: goal.id})
      |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second))
      |> Repo.update!()
      |> set_deps([ctx.awaited.identifier])

      refute waits_for?([goal], ctx)
    end

    test "stops at a completed task and a completed goal", ctx do
      task = set_deps(task_fixture(ctx.column), [ctx.awaited.identifier])
      goal = task_fixture(ctx.column, %{type: :goal})
      child = task_fixture(ctx.column, %{parent_id: goal.id})
      set_deps(child, [ctx.awaited.identifier])

      set_status(task, :completed)
      set_status(goal, :completed)

      refute waits_for?([task], ctx)
      refute waits_for?([goal], ctx)
    end

    test "ends on a cycle that does not hold the task", ctx do
      first = task_fixture(ctx.column)
      second = set_deps(task_fixture(ctx.column), [first.identifier])
      set_deps(first, [second.identifier])

      refute waits_for?([first], ctx)
    end

    test "reads only the given board", ctx do
      other_column = board_fixture(user_fixture()) |> column_fixture()
      # The same identifier on another board waits for one of the same name.
      twin = task_fixture(other_column)

      twin
      |> Ecto.Changeset.change(identifier: "W500", dependencies: [ctx.awaited.identifier])
      |> Repo.update!()

      ctx.column
      |> task_fixture()
      |> Ecto.Changeset.change(identifier: "W500")
      |> Repo.update!()

      refute Dependencies.waits_for?(["W500"], ctx.awaited.identifier, ctx.board.id)
    end

    defp waits_for?(tasks, ctx) do
      tasks
      |> Enum.map(& &1.identifier)
      |> Dependencies.waits_for?(ctx.awaited.identifier, ctx.board.id)
    end
  end

  describe "get_dependency_tree/1 and get_dependent_tasks/1" do
    test "a task with no dependencies has an empty dependency tree", %{column: column} do
      task = task_fixture(column)
      assert %{task: _, dependencies: []} = Dependencies.get_dependency_tree(task)
    end

    test "get_dependent_tasks returns tasks that depend on the given task", %{column: column} do
      dep = task_fixture(column)
      dependent = set_deps(task_fixture(column), [dep.identifier])

      result = Dependencies.get_dependent_tasks(dep)

      assert Enum.any?(result, &(&1.id == dependent.id))
    end
  end

  describe "unblock_dependent_tasks/2" do
    test "returns :ok even when nothing depends on the identifier", %{board: board} do
      assert Dependencies.unblock_dependent_tasks("W-nonexistent", board.id) == :ok
    end

    test "unblocking two dependents emits task.unblocked twice", %{board: board, column: column} do
      dep = task_fixture(column)
      first = column |> task_fixture() |> set_deps([dep.identifier]) |> set_status(:blocked)
      second = column |> task_fixture() |> set_deps([dep.identifier]) |> set_status(:blocked)
      set_status(dep, :completed)
      attach_telemetry([:kanban, :task, :unblocked])

      assert Dependencies.unblock_dependent_tasks(dep.identifier, board.id) == :ok

      assert_receive {:telemetry_event, [:kanban, :task, :unblocked], %{count: 1}, md1}
      assert_receive {:telemetry_event, [:kanban, :task, :unblocked], %{count: 1}, md2}
      refute_receive {:telemetry_event, [:kanban, :task, :unblocked], _, _}

      assert Enum.sort([md1, md2]) ==
               Enum.sort([
                 %{task_id: first.id, board_id: board.id},
                 %{task_id: second.id, board_id: board.id}
               ])
    end

    test "still blocked emits nothing", %{board: board, column: column} do
      dep_a = task_fixture(column)
      dep_b = task_fixture(column)

      dependent =
        column
        |> task_fixture()
        |> set_deps([dep_a.identifier, dep_b.identifier])
        |> set_status(:blocked)

      set_status(dep_a, :completed)
      attach_telemetry([:kanban, :task, :unblocked])

      assert Dependencies.unblock_dependent_tasks(dep_a.identifier, board.id) == :ok

      assert Repo.get!(Task, dependent.id).status == :blocked
      refute_receive {:telemetry_event, [:kanban, :task, :unblocked], _, _}
    end
  end

  defp blocked_on(column, identifiers),
    do: column |> task_fixture() |> set_deps(identifiers) |> set_status(:blocked)

  describe "unblock_after_move/2 (D499)" do
    test "a completed task unblocks its dependent and emits task.unblocked",
         %{board: board, column: column} do
      dep = column |> task_fixture() |> set_status(:completed)
      dependent = blocked_on(column, [dep.identifier])
      attach_telemetry([:kanban, :task, :unblocked])

      assert Dependencies.unblock_after_move(dep, board.id) == :ok

      assert Repo.get!(Task, dependent.id).status == :open
      assert_receive {:telemetry_event, [:kanban, :task, :unblocked], _, %{task_id: id}}
      assert id == dependent.id
    end

    test "a task that is not completed unblocks nothing", %{board: board, column: column} do
      dep = task_fixture(column)
      dependent = blocked_on(column, [dep.identifier])

      assert Dependencies.unblock_after_move(dep, board.id) == :ok
      assert Repo.get!(Task, dependent.id).status == :blocked
    end

    test "a dependent still waiting on another task stays blocked",
         %{board: board, column: column} do
      dep = column |> task_fixture() |> set_status(:completed)
      other = task_fixture(column)
      dependent = blocked_on(column, [dep.identifier, other.identifier])

      assert Dependencies.unblock_after_move(dep, board.id) == :ok
      assert Repo.get!(Task, dependent.id).status == :blocked
    end

    test "a completed parent goal unblocks the goal's dependents too",
         %{board: board, column: column} do
      goal = task_fixture(column, %{type: :goal, title: "Goal"})
      child = column |> task_fixture(%{parent_id: goal.id}) |> set_status(:completed)
      set_status(Repo.get!(Task, goal.id), :completed)
      on_goal = blocked_on(column, [goal.identifier])

      assert Dependencies.unblock_after_move(child, board.id) == :ok
      assert Repo.get!(Task, on_goal.id).status == :open
    end

    test "a parent goal that is not completed keeps its dependents blocked",
         %{board: board, column: column} do
      goal = task_fixture(column, %{type: :goal, title: "Goal"})
      child = column |> task_fixture(%{parent_id: goal.id}) |> set_status(:completed)
      on_goal = blocked_on(column, [goal.identifier])

      assert Dependencies.unblock_after_move(child, board.id) == :ok
      assert Repo.get!(Task, on_goal.id).status == :blocked
    end
  end

  describe "unblock_completed_goal/1 (D585)" do
    # Boards number their tasks apart, so both hold a dependent on one identifier.
    setup %{column: column} do
      elsewhere = column_fixture(board_fixture(user_fixture()))
      goal = task_fixture(column, %{type: :goal})

      %{
        goal: goal,
        own: blocked_on(column, [goal.identifier]),
        other: blocked_on(elsewhere, [goal.identifier]),
        elsewhere: elsewhere
      }
    end

    test "a completed goal unblocks its dependents on its own board only", ctx do
      set_status(ctx.goal, :completed)
      same_name = task_fixture(ctx.elsewhere, %{type: :goal})

      same_name
      |> Ecto.Changeset.change(identifier: ctx.goal.identifier, status: :completed)
      |> Repo.update!()

      assert Dependencies.unblock_completed_goal(ctx.goal.id) == :ok
      assert Repo.get!(Task, ctx.own.id).status == :open
      assert Repo.get!(Task, ctx.other.id).status == :blocked
    end

    test "an unfinished goal, a completed task and no goal unblock nothing", ctx do
      assert Dependencies.unblock_completed_goal(ctx.goal.id) == :ok

      ctx.goal |> Ecto.Changeset.change(type: :work, status: :completed) |> Repo.update!()
      assert Dependencies.unblock_completed_goal(ctx.goal.id) == :ok
      assert Dependencies.unblock_completed_goal(nil) == :ok

      assert Repo.get!(Task, ctx.own.id).status == :blocked
    end
  end
end
