defmodule Kanban.Tasks.DependencyStatusTest do
  @moduledoc """
  The status a task is left with when its dependencies are edited, or when the
  last of them completes: never stuck on `:blocked`, and never back to `:open`
  under an agent that holds it, since only an `:in_progress` or `:blocked` task
  can be completed.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks

  setup do
    board = ai_optimized_board_fixture(user_fixture())
    columns = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    ready = columns["Ready"]

    %{
      ready: ready,
      doing: columns["Doing"],
      waited_for: task_fixture(ready),
      finished: ready |> task_fixture() |> put(finished())
    }
  end

  defp put(task, changes), do: task |> Ecto.Changeset.change(changes) |> Repo.update!()

  defp finished, do: %{status: :completed, completed_at: DateTime.utc_now(:second)}

  defp blocked_in(column, ctx) do
    column
    |> task_fixture()
    |> put(dependencies: [ctx.waited_for.identifier], status: :blocked)
  end

  defp status(task), do: Repo.reload!(task).status

  describe "clearing the dependencies" do
    test "opens a blocked task that has not started, and answers with that status", ctx do
      task = blocked_in(ctx.ready, ctx)

      assert {:ok, %{status: :open}} = Tasks.update_task(task, %{dependencies: []})
      assert status(task) == :open
    end

    test "opens it through the API update too", ctx do
      task = blocked_in(ctx.ready, ctx)

      assert {:ok, %{status: :open}} = Tasks.api_update_task(task, %{"dependencies" => []})
      assert status(task) == :open
    end

    test "returns a blocked task in Doing to in progress", ctx do
      task = blocked_in(ctx.doing, ctx)

      assert {:ok, %{status: :in_progress}} = Tasks.update_task(task, %{dependencies: []})
      assert status(task) == :in_progress
    end

    test "opens a blocked goal reassigned in the same save", ctx do
      goal = ctx.ready |> blocked_in(ctx) |> put(type: :goal)
      assignee = user_fixture()

      assert {:ok, %{status: :open}} =
               Tasks.update_task(goal, %{dependencies: [], assigned_to_id: assignee.id})

      assert status(goal) == :open
    end

    test "leaves a task in progress as it is", ctx do
      task = ctx.doing |> blocked_in(ctx) |> put(status: :in_progress)

      assert {:ok, _task} = Tasks.update_task(task, %{dependencies: []})
      assert status(task) == :in_progress
    end

    test "leaves a completed task as it is", ctx do
      task = ctx.doing |> blocked_in(ctx) |> put(finished())

      assert {:ok, _task} = Tasks.update_task(task, %{dependencies: []})
      assert status(task) == :completed
    end

    # D523: an edit form opened before another person moved the task to Done.
    test "leaves a task completed since the edit loaded it as it is", ctx do
      done = ctx.doing |> Map.fetch!(:board_id) |> Columns.get_column_by_name("Done")

      unfinished = task_fixture(ctx.ready)

      for dependencies <- [[], [ctx.finished.identifier], [unfinished.identifier]] do
        loaded = blocked_in(ctx.doing, ctx)
        assert {:ok, %{status: :completed}} = Tasks.move_task(loaded, done, 0)

        assert {:ok, saved} = Tasks.update_task(loaded, %{dependencies: dependencies})
        assert {saved.status, saved.column_id} == {:completed, done.id}
        assert %{status: :completed, dependencies: ^dependencies} = Repo.reload!(loaded)
      end
    end

    test "keeps a blocked status set in the same save", ctx do
      task = ctx.ready |> blocked_in(ctx) |> put(status: :open)

      assert {:ok, _task} = Tasks.update_task(task, %{dependencies: [], status: :blocked})
      assert status(task) == :blocked
    end
  end

  describe "swapping the dependencies" do
    test "a claimed task given only finished ones stays in progress", ctx do
      task = ctx.doing |> task_fixture() |> put(status: :in_progress)

      assert {:ok, %{status: :in_progress}} =
               Tasks.update_task(task, %{dependencies: [ctx.finished.identifier]})

      assert status(task) == :in_progress
    end

    test "answers with the blocked status an unfinished one brings", ctx do
      task = task_fixture(ctx.ready)

      assert {:ok, %{status: :blocked}} =
               Tasks.update_task(task, %{dependencies: [ctx.waited_for.identifier]})
    end
  end

  test "a blocked task in Doing goes back to in progress when its last dependency completes",
       ctx do
    task = blocked_in(ctx.doing, ctx)

    assert {:ok, _done} = Tasks.update_task(ctx.waited_for, finished())
    assert status(task) == :in_progress
  end

  test "a blocked task in Ready opens when its last dependency completes", ctx do
    task = blocked_in(ctx.ready, ctx)

    assert {:ok, _done} = Tasks.update_task(ctx.waited_for, finished())
    assert status(task) == :open
  end
end
