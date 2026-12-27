defmodule Kanban.Tasks.DoneCreationTest do
  use Kanban.DataCase
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TargetsFixtures

  alias Kanban.Tasks
  alias Kanban.Tasks.DoneCreation
  alias Kanban.Tasks.Task

  @refused %{
    column_id: [
      "cannot be the Done column; send the column_id of an earlier column, then claim and complete the work"
    ]
  }

  setup do
    user = user_fixture()
    board = board_fixture(user)
    doing = column_fixture(board, %{name: "Doing", position: 0})
    done = column_fixture(board, %{name: "Done", position: 1})
    %{user: user, board: board, doing: doing, done: done}
  end

  defp create!(column, attrs) do
    {:ok, task} = Tasks.create_task(column, Map.put_new(attrs, "title", "A task"))
    task
  end

  defp completed_now?(task) do
    task = Repo.reload!(task)

    task.status == :completed and
      DateTime.diff(DateTime.utc_now(), task.completed_at, :second) in 0..5
  end

  defp status(task), do: Repo.reload!(task).status

  describe "create_task/2 in a Done column (D523)" do
    test "stores a task or goal completed with a completion time", %{done: done} do
      for type <- ["work", "defect", "goal"] do
        task = create!(done, %{"type" => type})
        assert task.status == :completed, type
        assert completed_now?(task), type
      end
    end

    test "completes it whatever status was sent", %{done: done} do
      for status <- ["open", "in_progress", "blocked"] do
        assert done |> create!(%{"status" => status}) |> completed_now?(), status
      end
    end

    test "completes it when the column's name is padded or in capitals", %{board: board} do
      column = column_fixture(board, %{name: " DONE ", position: 2})
      assert column |> create!(%{}) |> completed_now?()
    end

    test "keeps a completion time that was given", %{done: done} do
      at = :second |> DateTime.utc_now() |> DateTime.add(-3, :day)
      task = create!(done, %{"status" => "completed", "completed_at" => at})
      assert Repo.reload!(task).completed_at == at
    end

    test "completes it even when it names an unfinished dependency", %{doing: doing, done: done} do
      first = create!(doing, %{})
      task = create!(done, %{"dependencies" => [first.identifier]})
      assert completed_now?(task)
      assert status(first) == :open
    end

    test "leaves a new task in any other column open", %{doing: doing} do
      assert %{status: :open, completed_at: nil} = doing |> create!(%{}) |> Repo.reload!()
    end

    test "returns the errors of an invalid task and creates nothing", %{done: done} do
      assert {:error, changeset} = Tasks.create_task(done, %{"title" => ""})
      assert %{title: ["can't be blank"]} = errors_on(changeset)
      refute Map.has_key?(changeset.changes, :status)
      assert Repo.aggregate(Task, :count) == 0
    end

    test "the only child of a goal completes the goal and unblocks its dependents",
         %{doing: doing, done: done} do
      goal = create!(doing, %{"type" => "goal"})
      waiting = create!(doing, %{"dependencies" => [goal.identifier]})
      assert status(waiting) == :blocked

      child = create!(done, %{"parent_id" => goal.id})

      assert completed_now?(child)
      assert completed_now?(goal)
      assert Repo.reload!(goal).column_id == done.id
      refute status(waiting) == :blocked
    end

    test "a completed only child in another column does the same for its goal", %{doing: doing} do
      goal = create!(doing, %{"type" => "goal"})
      waiting = create!(doing, %{"dependencies" => [goal.identifier]})
      now = DateTime.utc_now(:second)

      create!(doing, %{"parent_id" => goal.id, "status" => "completed", "completed_at" => now})

      assert completed_now?(goal)
      refute status(waiting) == :blocked
    end

    test "a goal with an open child stays open", %{doing: doing, done: done} do
      goal = create!(doing, %{"type" => "goal"})
      _open = create!(doing, %{"parent_id" => goal.id})
      waiting = create!(doing, %{"dependencies" => [goal.identifier]})

      _done = create!(done, %{"parent_id" => goal.id})

      refute status(goal) == :completed
      assert status(waiting) == :blocked
    end
  end

  describe "create_goal_with_tasks/3 in a Done column (D523)" do
    test "stores the goal and every child completed", %{done: done} do
      children = [
        %{"title" => "One", "type" => "work"},
        %{"title" => "Two", "type" => "defect", "dependencies" => [0]}
      ]

      assert {:ok, %{goal: goal, child_tasks: tasks}} =
               Tasks.create_goal_with_tasks(done, %{"title" => "Goal"}, children)

      assert length(tasks) == 2
      assert Enum.all?([goal | tasks], &completed_now?/1)
    end
  end

  describe "the API create functions in a Done column (D523)" do
    test "api_create_task/3 refuses and creates nothing", %{done: done} do
      for type <- ["work", "defect", "goal"] do
        assert {:error, changeset} =
                 Tasks.api_create_task(done, %{"title" => "Sent", "type" => type})

        assert errors_on(changeset) == @refused
      end

      assert Repo.aggregate(Task, :count) == 0
    end

    test "api_create_goal_with_tasks/4 refuses and creates nothing", %{done: done} do
      assert {:error, :column, changeset} =
               Tasks.api_create_goal_with_tasks(done, %{"title" => "Goal"}, [
                 %{"title" => "Child", "type" => "work"}
               ])

      assert errors_on(changeset) == @refused
      assert Repo.aggregate(Task, :count) == 0
    end
  end

  describe "check_api/1 and check_batch/1" do
    test "refuse only a Done column, in words of their own", %{doing: doing, done: done} do
      assert DoneCreation.check_api(doing) == :ok
      assert DoneCreation.check_batch(doing) == :ok

      assert {:error, single} = DoneCreation.check_api(done)
      assert {:error, batch} = DoneCreation.check_batch(done)
      assert errors_on(single) == @refused
      assert %{column_id: [message]} = errors_on(batch)
      assert message =~ "add a Backlog column to the board"
    end
  end

  describe "done_column_ids/2" do
    test "names the board's Done column only for a completed status",
         %{board: board, done: done} do
      for attrs <- [%{status: :completed}, %{"status" => "completed"}] do
        assert DoneCreation.done_column_ids(attrs, board.id) == [done.id]
      end

      for attrs <- [%{status: :open}, %{"status" => "open"}, %{}] do
        assert DoneCreation.done_column_ids(attrs, board.id) == []
      end
    end
  end

  describe "settle/2" do
    test "recomputes the forecast of the task's target only for a completed task",
         %{user: user, board: board, doing: doing} do
      target = delivery_target_fixture(user)
      goal = create!(doing, %{"type" => "goal"})
      {:ok, _goal} = Tasks.update_task(goal, %{target_id: target.id})
      child = create!(doing, %{"parent_id" => goal.id})
      Repo.delete_all(Oban.Job)

      assert DoneCreation.settle(child, board.id) == :ok
      refute_enqueued(worker: Kanban.Forecasts.Worker)

      assert DoneCreation.settle(%{child | status: :completed}, board.id) == :ok

      assert_enqueued(
        worker: Kanban.Forecasts.Worker,
        args: %{"kind" => "target", "id" => target.id}
      )
    end
  end
end
