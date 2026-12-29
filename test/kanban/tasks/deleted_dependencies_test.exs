defmodule Kanban.Tasks.DeletedDependenciesTest do
  @moduledoc """
  Tests for `Kanban.Tasks.DeletedDependencies` (D586) through the deletes and the
  restore that call it.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures

  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Task

  setup do
    user = user_fixture()
    board = ai_optimized_board_fixture(user)
    columns = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    %{user: user, board: board, ready: columns["Ready"], doing: columns["Doing"]}
  end

  defp create!(column, attrs) do
    {:ok, task} = Tasks.create_task(column, Enum.into(attrs, %{"title" => "Task"}))
    task
  end

  defp waiting_for!(column, targets),
    do: create!(column, %{"dependencies" => Enum.map(targets, & &1.identifier)})

  defp archive!(task) do
    {:ok, archived} = Tasks.archive_task(task)
    archived
  end

  defp stored(task), do: task |> Repo.reload!() |> Map.take([:dependencies, :status])

  # Leaves `task` naming a task that is gone, as a delete did before D586.
  defp dangle!(task, identifiers) do
    task
    |> Ecto.Changeset.change(dependencies: identifiers, status: :blocked)
    |> Repo.update!()
  end

  describe "deleting a task an archived one depends on" do
    test "a new goal's task that is given the identifier does not wait in a circle", ctx do
      gone = create!(ctx.ready, %{"type" => "defect"})
      archived = ctx.ready |> waiting_for!([gone]) |> archive!()
      {:ok, _deleted} = Tasks.delete_task(gone, ctx.user)

      child = %{"title" => "Kid", "type" => "defect", "dependencies" => [archived.identifier]}

      {:ok, %{child_tasks: [kid]}} =
        Tasks.api_create_goal_with_tasks(ctx.ready, %{"title" => "Goal"}, [child])

      assert kid.identifier == gone.identifier

      {:ok, restored} = Tasks.unarchive_task(archived)
      assert stored(restored) == %{dependencies: [], status: :open}
      assert Tasks.get_next_task([], ctx.board.id).id == archived.id
    end

    test "the archived task keeps its other dependencies and waits for those unfinished", ctx do
      [gone, kept] = for _ <- 1..2, do: create!(ctx.ready, %{})
      archived = ctx.ready |> waiting_for!([gone, kept]) |> archive!()
      {:ok, _deleted} = Tasks.delete_task(gone, ctx.user)

      assert stored(archived) == %{dependencies: [kept.identifier], status: :blocked}
    end

    test "an archived task in a Doing column is in progress again", ctx do
      gone = create!(ctx.ready, %{})
      archived = ctx.doing |> waiting_for!([gone]) |> archive!()
      {:ok, _deleted} = Tasks.delete_task(gone, ctx.user)

      assert stored(archived) == %{dependencies: [], status: :in_progress}
    end

    test "a goal deleted with its last child is dropped too", ctx do
      goal = create!(ctx.ready, %{"type" => "goal"})
      child = create!(ctx.ready, %{"parent_id" => goal.id})
      archived = ctx.ready |> waiting_for!([goal, child]) |> archive!()
      {:ok, _deleted} = Tasks.delete_task(child, ctx.user)

      assert Repo.get(Task, goal.id) == nil
      assert stored(archived) == %{dependencies: [], status: :open}
    end

    test "a task of another board that names the same identifier is left alone", ctx do
      gone = create!(ctx.ready, %{})
      other_column = ctx.user |> board_fixture() |> column_fixture()
      archived = other_column |> waiting_for!([create!(other_column, %{})]) |> archive!()
      assert archived.dependencies == [gone.identifier]
      {:ok, _deleted} = Tasks.delete_task(gone, ctx.user)

      assert stored(archived) == %{dependencies: [gone.identifier], status: :blocked}
    end
  end

  test "deleting a column drops its tasks from the archived tasks of other columns", ctx do
    gone = create!(ctx.ready, %{})
    archived = ctx.doing |> waiting_for!([gone]) |> archive!()
    assert {:ok, _column} = Columns.delete_column(ctx.ready, ctx.user)

    assert stored(archived).dependencies == []
  end

  describe "restoring a task" do
    test "drops what is no longer on the board, and unblocks it", ctx do
      archived = ctx.ready |> create!(%{}) |> archive!() |> dangle!(["W900", "W901"])
      assert {:ok, %Task{dependencies: [], status: :open}} = Tasks.unarchive_task(archived)
      assert stored(archived) == %{dependencies: [], status: :open}
    end

    test "keeps a dependency that is itself archived, and still waits for it", ctx do
      target = ctx.ready |> create!(%{}) |> archive!()
      archived = ctx.ready |> create!(%{}) |> archive!()
      archived = dangle!(archived, ["W900", target.identifier])
      {:ok, _restored} = Tasks.unarchive_task(archived)

      assert stored(archived) == %{dependencies: [target.identifier], status: :blocked}
    end

    test "leaves a task blocked by hand, and a finished one, as they are", ctx do
      by_hand = ctx.ready |> create!(%{}) |> archive!() |> dangle!([])
      {:ok, _restored} = Tasks.unarchive_task(by_hand)
      assert stored(by_hand) == %{dependencies: [], status: :blocked}

      finished = ctx.ready |> create!(%{}) |> archive!() |> dangle!(["W900"])
      finished = finished |> Ecto.Changeset.change(status: :completed) |> Repo.update!()
      {:ok, _restored} = Tasks.unarchive_task(finished)
      assert stored(finished) == %{dependencies: [], status: :completed}
    end

    test "restores a task whose dependencies are null", ctx do
      archived = ctx.ready |> create!(%{"dependencies" => nil}) |> archive!()
      assert {:ok, %Task{archived_at: nil}} = Tasks.unarchive_task(archived)
    end

    test "drops them from a goal's children restored with it", ctx do
      goal = create!(ctx.ready, %{"type" => "goal"})
      child = create!(ctx.ready, %{"parent_id" => goal.id})
      goal = archive!(goal)
      child |> Repo.reload!() |> dangle!(["W900"])
      {:ok, _restored} = Tasks.unarchive_task(goal)

      assert stored(child) == %{dependencies: [], status: :open}
    end
  end
end
