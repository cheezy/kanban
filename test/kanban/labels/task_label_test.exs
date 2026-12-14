defmodule Kanban.Labels.TaskLabelTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Labels.Label
  alias Kanban.Labels.TaskLabel

  setup do
    board = board_fixture(user_fixture())
    task = task_fixture(column_fixture(board))

    label =
      %Label{board_id: board.id}
      |> Label.changeset(%{name: "Backend", color: "blue"})
      |> Repo.insert!()

    %{task: task, label: label}
  end

  defp insert(attrs), do: %TaskLabel{} |> TaskLabel.changeset(attrs) |> Repo.insert()

  describe "changeset/2" do
    test "inserts a new pair", %{task: task, label: label} do
      assert {:ok, %TaskLabel{}} = insert(%{task_id: task.id, label_id: label.id})
    end

    test "requires both ids" do
      changeset = TaskLabel.changeset(%TaskLabel{}, %{})
      assert %{task_id: ["can't be blank"], label_id: ["can't be blank"]} = errors_on(changeset)
    end

    test "refuses a label that does not exist", %{task: task} do
      assert {:error, changeset} = insert(%{task_id: task.id, label_id: -1})
      assert %{label_id: ["does not exist"]} = errors_on(changeset)
    end

    test "refuses a task that does not exist", %{label: label} do
      assert {:error, changeset} = insert(%{task_id: -1, label_id: label.id})
      assert %{task_id: ["does not exist"]} = errors_on(changeset)
    end

    test "refuses the same pair twice", %{task: task, label: label} do
      assert {:ok, _} = insert(%{task_id: task.id, label_id: label.id})
      assert {:error, changeset} = insert(%{task_id: task.id, label_id: label.id})
      assert %{task_id: ["has already been taken"]} = errors_on(changeset)
    end
  end
end
