defmodule Kanban.Tasks.DependencyDeadlockTest do
  @moduledoc """
  A task may not wait for the goal it belongs to: the goal finishes only when
  its children do, so neither could ever finish. Covers the paths that can
  bring that about besides `parent_goal` on the API create, which
  `Kanban.Tasks.ParentGoalTest` covers.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Repo
  alias Kanban.Tasks

  @message "creates a circular dependency"

  setup do
    column = user_fixture() |> board_fixture() |> column_fixture()
    goal = task_fixture(column, %{type: :goal})
    %{column: column, goal: goal, child: task_fixture(column, %{parent_id: goal.id})}
  end

  defp depend(task, on, via \\ &Tasks.update_task/2),
    do: via.(task, %{"dependencies" => Enum.map(on, & &1.identifier)})

  defp refused?({:error, changeset}), do: @message in errors_on(changeset).dependencies
  defp refused?({:ok, _task}), do: false

  describe "changing a child's dependencies" do
    test "refuses its own goal through the API update", %{child: child, goal: goal} do
      assert child |> depend([goal], &Tasks.api_update_task/2) |> refused?()
      assert Tasks.get_task!(child.id).dependencies == []
    end

    test "refuses its own goal through the board's update", %{child: child, goal: goal} do
      assert child |> depend([goal]) |> refused?()
    end

    test "refuses a task that waits for the goal", ctx do
      {:ok, outside} = ctx.column |> task_fixture() |> depend([ctx.goal])

      assert ctx.child |> depend([outside]) |> refused?()
    end

    test "allows a sibling, which the goal waits for but which does not wait for it", ctx do
      sibling = task_fixture(ctx.column, %{parent_id: ctx.goal.id})

      assert {:ok, _child} = depend(ctx.child, [sibling])
    end

    test "allows another goal that waits for nothing of this one", ctx do
      other = task_fixture(ctx.column, %{type: :goal})

      assert {:ok, _child} = depend(ctx.child, [other])
    end

    test "leaves a completed child alone, which holds nothing up", ctx do
      finished = %{status: :completed, completed_at: DateTime.utc_now(:second)}
      {:ok, done} = Tasks.update_task(ctx.child, finished)

      assert {:ok, _child} = depend(done, [ctx.goal])
    end
  end

  test "refuses the task outside the goal that a child already waits for", ctx do
    outside = task_fixture(ctx.column)
    {:ok, _child} = depend(ctx.child, [outside])

    assert outside |> depend([ctx.goal]) |> refused?()
  end

  test "allows a goal to depend on its own child, which does not wait for it", ctx do
    assert {:ok, _goal} = depend(ctx.goal, [ctx.child])
  end

  test "refuses a task created on the board inside the goal it depends on", ctx do
    attrs = %{
      "title" => "Waits for its own goal",
      "parent_id" => ctx.goal.id,
      "dependencies" => [ctx.goal.identifier]
    }

    assert ctx.column |> Tasks.create_task(attrs) |> refused?()
  end

  test "refuses a move into the goal the task depends on", ctx do
    {:ok, outside} = ctx.column |> task_fixture() |> depend([ctx.goal])

    assert outside |> Tasks.update_task(%{parent_id: ctx.goal.id}) |> refused?()
    assert Repo.reload!(outside).parent_id == nil
  end

  test "a task that already waits for its goal can still be edited, and freed", ctx do
    stuck =
      ctx.child |> Ecto.Changeset.change(dependencies: [ctx.goal.identifier]) |> Repo.update!()

    assert {:ok, renamed} = Tasks.update_task(stuck, %{title: "Renamed"})
    assert {:ok, %{dependencies: []}} = Tasks.update_task(renamed, %{dependencies: []})
  end
end
