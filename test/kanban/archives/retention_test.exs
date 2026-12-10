defmodule Kanban.Archives.RetentionTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Archives
  alias Kanban.Archives.Retention
  alias Kanban.Tasks.Task

  @day 24 * 60 * 60

  setup do
    board = board_fixture(user_fixture())
    %{board: board, column: column_fixture(board)}
  end

  defp days_ago(days),
    do: DateTime.utc_now(:second) |> DateTime.add(-days * @day, :second)

  defp cutoff, do: days_ago(30)

  defp archive!(%Task{} = task, days_old) do
    from(t in Task, where: t.id == ^task.id)
    |> Repo.update_all(set: [archived_at: days_ago(days_old)])

    task
  end

  defp depends_on!(%Task{} = dependent, %Task{identifier: identifier}) do
    from(t in Task, where: t.id == ^dependent.id)
    |> Repo.update_all(set: [dependencies: [identifier]])

    dependent
  end

  defp exists?(task), do: Repo.get(Task, task.id) != nil

  test "removes only tasks archived strictly before the cutoff", %{board: board, column: column} do
    old = column |> task_fixture() |> archive!(31)
    newer = column |> task_fixture() |> archive!(29)
    live = task_fixture(column)

    assert Archives.purge_archived_before(cutoff(), 10, [board.id]) == {1, 1}
    refute exists?(old)
    assert exists?(newer)
    assert exists?(live)
  end

  test "works in batches and reports how many it ran", %{board: board, column: column} do
    for _ <- 1..5, do: column |> task_fixture() |> archive!(60)

    assert Archives.purge_archived_before(cutoff(), 2, [board.id]) == {5, 3}
    assert Archives.purge_archived_before(cutoff(), 2, [board.id]) == {0, 1}
  end

  test "never removes a goal while any of its children is not archived", %{
    board: board,
    column: column
  } do
    goal = column |> task_fixture(%{type: :goal}) |> archive!(60)
    old_child = column |> task_fixture(%{parent_id: goal.id}) |> archive!(60)
    live_child = task_fixture(column, %{parent_id: goal.id})

    assert {1, _} = Archives.purge_archived_before(cutoff(), 10, [board.id])
    assert exists?(goal)
    refute exists?(old_child)
    assert exists?(live_child)
  end

  test "keeps a goal whose child was archived after the cutoff", %{board: board, column: column} do
    goal = column |> task_fixture(%{type: :goal}) |> archive!(60)
    recent_child = column |> task_fixture(%{parent_id: goal.id}) |> archive!(5)

    assert {0, 1} = Archives.purge_archived_before(cutoff(), 10, [board.id])
    assert exists?(goal)
    assert exists?(recent_child)
  end

  test "removes an old archived goal together with its old archived children", %{
    board: board,
    column: column
  } do
    goal = column |> task_fixture(%{type: :goal}) |> archive!(60)
    children = for _ <- 1..2, do: column |> task_fixture(%{parent_id: goal.id}) |> archive!(45)

    assert {3, _} = Archives.purge_archived_before(cutoff(), 10, [board.id])
    refute exists?(goal)
    refute Enum.any?(children, &exists?/1)
  end

  test "keeps an archived task that a live task on the same board still depends on",
       %{board: board, column: column} do
    needed = column |> task_fixture() |> archive!(60)
    column |> task_fixture() |> depends_on!(needed)

    other_board_column = column_fixture(board_fixture(user_fixture()))
    unrelated = column |> task_fixture() |> archive!(60)
    other_board_column |> task_fixture() |> depends_on!(unrelated)

    archived_dependent_target = column |> task_fixture() |> archive!(60)
    column |> task_fixture() |> archive!(60) |> depends_on!(archived_dependent_target)

    Archives.purge_archived_before(cutoff(), 10, [board.id])

    assert exists?(needed)
    refute exists?(unrelated)
    refute exists?(archived_dependent_target)
  end

  describe "purge_archived_before/3" do
    test "purge_archived_before/3 deletes only the given boards' tasks", %{
      board: board,
      column: column
    } do
      mine = column |> task_fixture() |> archive!(60)
      other_board = board_fixture(user_fixture())
      other = other_board |> column_fixture() |> task_fixture() |> archive!(60)

      assert Archives.purge_archived_before(cutoff(), 10, [board.id]) == {1, 1}
      refute exists?(mine)
      assert exists?(other)

      assert {1, _} = Archives.purge_archived_before(cutoff(), 10, [board.id, other_board.id])
      refute exists?(other)
    end

    test "purge_archived_before/3 keeps the goal and dependency rules", %{
      board: board,
      column: column
    } do
      goal = column |> task_fixture(%{type: :goal}) |> archive!(60)
      column |> task_fixture(%{parent_id: goal.id}) |> archive!(5)
      needed = column |> task_fixture() |> archive!(60)
      column |> task_fixture() |> depends_on!(needed)

      # A goal whose kept child is on another board keeps it too.
      other_board = board_fixture(user_fixture())
      split_goal = column |> task_fixture(%{type: :goal}) |> archive!(60)

      other_board
      |> column_fixture()
      |> task_fixture(%{parent_id: split_goal.id})
      |> archive!(5)

      assert {0, 1} = Archives.purge_archived_before(cutoff(), 10, [board.id])
      assert exists?(goal)
      assert exists?(needed)
      assert exists?(split_goal)
    end

    test "a task unarchived and archived again counts from its new archived_at", %{
      board: board,
      column: column
    } do
      task = column |> task_fixture() |> archive!(60)

      from(t in Task, where: t.id == ^task.id) |> Repo.update_all(set: [archived_at: nil])
      archive!(task, 5)

      assert Archives.purge_archived_before(cutoff(), 10, [board.id]) == {0, 1}
      assert exists?(task)
    end

    test "purge_archived_before/3 with no boards deletes nothing", %{column: column} do
      task = column |> task_fixture() |> archive!(60)

      assert Archives.purge_archived_before(cutoff(), 10, []) == {0, 0}
      assert exists?(task)
    end
  end

  describe "run_batches/2" do
    # A delete function that answers each call with the next step: a row
    # count, or an exception to raise.
    defp batches(steps) do
      {:ok, agent} = Agent.start_link(fn -> steps end)

      fn ->
        case Agent.get_and_update(agent, fn [step | rest] -> {step, rest} end) do
          count when is_integer(count) -> count
          exception -> raise exception
        end
      end
    end

    defp run_in_twos(steps), do: steps |> batches() |> Retention.run_batches(2)

    test "runs until a batch comes back short" do
      assert run_in_twos([2, 2, 1]) == {5, 3}
      assert run_in_twos([0]) == {0, 1}
    end

    test "a lost connection stops the run and keeps what earlier batches removed" do
      lost = %DBConnection.ConnectionError{message: "gone"}

      assert run_in_twos([2, 2, lost]) == {:error, 4, 3, lost}
    end

    test "a lost connection on the first batch reports nothing removed" do
      lost = %DBConnection.ConnectionError{message: "gone"}

      assert run_in_twos([lost]) == {:error, 0, 1, lost}
    end

    test "a database error stops the run and a legal-hold refusal stops it as a hold" do
      failed = %Postgrex.Error{postgres: %{code: :raise_exception, pg_code: "P0001"}}
      refused = %Postgrex.Error{postgres: %{code: nil, pg_code: "KLH01"}}

      assert run_in_twos([2, failed]) == {:error, 2, 2, failed}
      assert run_in_twos([2, refused]) == {:legal_hold, 2, 2}
    end

    test "any other exception is raised" do
      assert_raise ArgumentError, fn ->
        run_in_twos([2, %ArgumentError{message: "bug"}])
      end
    end
  end

  describe "count_archived_before/2" do
    test "counts only the given boards' tasks archived before the cutoff", %{
      board: board,
      column: column
    } do
      column |> task_fixture() |> archive!(31)
      column |> task_fixture() |> archive!(45)
      column |> task_fixture() |> archive!(29)
      task_fixture(column)

      other_board = board_fixture(user_fixture())
      other_board |> column_fixture() |> task_fixture() |> archive!(60)

      assert Archives.count_archived_before(cutoff(), [board.id]) == 2
      assert Archives.count_archived_before(cutoff(), [board.id, other_board.id]) == 3
      assert Archives.count_archived_before(cutoff(), []) == 0
      assert 46 |> days_ago() |> Archives.count_archived_before([board.id]) == 0
    end

    test "leaves out kept goals and depended-on tasks", %{board: board, column: column} do
      goal = column |> task_fixture(%{type: :goal}) |> archive!(60)
      column |> task_fixture(%{parent_id: goal.id}) |> archive!(5)

      needed = column |> task_fixture() |> archive!(60)
      column |> task_fixture() |> depends_on!(needed)

      column |> task_fixture() |> archive!(60)

      assert Archives.count_archived_before(cutoff(), [board.id]) == 1

      assert {1, _} = Archives.purge_archived_before(cutoff(), 10, [board.id])
      assert Archives.count_archived_before(cutoff(), [board.id]) == 0
    end
  end
end
