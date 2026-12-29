defmodule Kanban.Tasks.GoalTargetColumnTest do
  use Kanban.DataCase

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Repo
  alias Kanban.Tasks.Goals
  alias Kanban.Tasks.GoalTargetColumn
  alias Kanban.Tasks.Task

  # Creating or moving a child re-places its goal, so tests put rows exactly
  # where they need them with a direct write.
  defp put!(task, fields) do
    from(t in Task, where: t.id == ^task.id) |> Repo.update_all(set: fields)
    Repo.reload!(task)
  end

  defp board_with_columns(names) do
    board = board_fixture(user_fixture())
    columns = Enum.map(names, &column_fixture(board, %{name: &1}))
    {board, columns}
  end

  describe "resolve/1" do
    test "returns the Done column when every child is done" do
      {_board, [ready, doing, done]} = board_with_columns(["Ready", "Doing", "Done"])

      goal = task_fixture(ready, %{title: "Goal", type: :goal})
      in_done = task_fixture(ready, %{title: "In Done", parent_id: goal.id})
      completed = task_fixture(ready, %{title: "Completed", parent_id: goal.id})
      put!(in_done, column_id: done.id)
      # A :completed child counts as done wherever it sits.
      put!(completed, column_id: doing.id, status: :completed)
      goal = put!(goal, column_id: ready.id)

      assert {:ok, %Task{id: goal_id}, target} = GoalTargetColumn.resolve(in_done)
      assert goal_id == goal.id
      assert target.id == done.id
    end

    test "holds the goal in its current column while after_goal is pending" do
      {_board, [ready, doing, done]} = board_with_columns(["Ready", "Doing", "Done"])

      goal = task_fixture(ready, %{title: "Goal", type: :goal})
      child = task_fixture(ready, %{title: "Child", parent_id: goal.id})
      child = put!(child, column_id: done.id)
      put!(goal, column_id: doing.id, after_goal_status: :pending)

      assert {:ok, _goal, target} = GoalTargetColumn.resolve(child)
      assert target.id == doing.id
    end

    test "picks the leftmost child column when children are spread across columns" do
      {_board, [backlog, ready, doing, done]} =
        board_with_columns(["Backlog", "Ready", "Doing", "Done"])

      goal = task_fixture(backlog, %{title: "Goal", type: :goal})
      left = task_fixture(backlog, %{title: "Left", parent_id: goal.id})
      right = task_fixture(backlog, %{title: "Right", parent_id: goal.id})
      finished = task_fixture(backlog, %{title: "Finished", parent_id: goal.id})
      put!(left, column_id: ready.id)
      right = put!(right, column_id: doing.id)
      put!(finished, column_id: done.id)
      put!(goal, column_id: backlog.id)

      assert {:ok, _goal, target} = GoalTargetColumn.resolve(right)
      assert target.id == ready.id
    end

    test "never targets Done on a board without a Done column" do
      {_board, [ready, doing]} = board_with_columns(["Ready", "Doing"])

      goal = task_fixture(ready, %{title: "Goal", type: :goal})
      child = task_fixture(ready, %{title: "Child", parent_id: goal.id})
      child = put!(child, column_id: doing.id, status: :completed)
      put!(goal, column_id: ready.id)

      assert {:ok, _goal, target} = GoalTargetColumn.resolve(child)
      assert target.id == doing.id
    end

    test "returns :error for a task without a goal parent" do
      {_board, [ready]} = board_with_columns(["Ready"])

      orphan = task_fixture(ready, %{title: "Orphan"})
      work_parent = task_fixture(ready, %{title: "Work parent"})
      child = task_fixture(ready, %{title: "Child of work"})
      child = put!(child, parent_id: work_parent.id)

      assert GoalTargetColumn.resolve(orphan) == :error
      assert GoalTargetColumn.resolve(child) == :error
    end

    test "returns :error when the goal has no live children" do
      {_board, [ready, done]} = board_with_columns(["Ready", "Done"])

      goal = task_fixture(ready, %{title: "Goal", type: :goal})
      child = task_fixture(ready, %{title: "Archived child", parent_id: goal.id})
      child = put!(child, column_id: done.id, archived_at: DateTime.utc_now(:second))
      put!(goal, column_id: ready.id)

      assert GoalTargetColumn.resolve(child) == :error
    end

    test "ignores a child on another board that names the goal as its parent" do
      {_board, [ready, doing, done]} = board_with_columns(["Ready", "Doing", "Done"])
      {_other, [other_backlog]} = board_with_columns(["Backlog"])

      goal = task_fixture(ready, %{title: "Goal", type: :goal})
      child = task_fixture(ready, %{title: "Done child", parent_id: goal.id})
      put!(child, column_id: done.id)
      stray = task_fixture(other_backlog, %{title: "Stray"})
      stray = put!(stray, parent_id: goal.id)
      put!(goal, column_id: doing.id, after_goal_status: :pending)

      # Its own child is done and after_goal is pending, so the goal holds in
      # Doing; the open task on the other board must not pull it to Done.
      assert {:ok, _goal, target} = GoalTargetColumn.resolve(stray)
      assert target.id == doing.id
    end

    test "returns :error when the goal's only child is on another board" do
      {_board, [ready]} = board_with_columns(["Ready"])
      {_other, [other_backlog]} = board_with_columns(["Backlog"])

      goal = task_fixture(ready, %{title: "Goal", type: :goal})
      stray = task_fixture(other_backlog, %{title: "Stray"})
      stray = put!(stray, parent_id: goal.id)

      assert GoalTargetColumn.resolve(stray) == :error
    end
  end

  describe "work_in_doing?/1 (D532)" do
    setup do
      {_board, [ready, doing, review]} = board_with_columns(["Ready", " doing", "Review"])
      goal = task_fixture(ready, %{title: "Goal", type: :goal})
      child = task_fixture(ready, %{title: "Child", parent_id: goal.id})
      %{doing: doing, review: review, goal: goal, child: child}
    end

    test "is true for a child in progress in Doing, claimed or dragged there", ctx do
      now = DateTime.utc_now(:second)

      for claimed_at <- [now, nil] do
        put!(ctx.child, column_id: ctx.doing.id, status: :in_progress, claimed_at: claimed_at)
        assert GoalTargetColumn.work_in_doing?(ctx.goal.id)
      end
    end

    test "is true for a child held in Doing that somebody set to Blocked or Open", ctx do
      now = DateTime.utc_now(:second)

      for status <- [:blocked, :open] do
        put!(ctx.child, column_id: ctx.doing.id, status: status, claimed_at: now)
        assert GoalTargetColumn.work_in_doing?(ctx.goal.id)
      end
    end

    test "is false for a child in Doing that nobody works on, or that is completed", ctx do
      refute GoalTargetColumn.work_in_doing?(ctx.goal.id)

      put!(ctx.child, column_id: ctx.doing.id, status: :blocked)
      refute GoalTargetColumn.work_in_doing?(ctx.goal.id)

      now = DateTime.utc_now(:second)
      put!(ctx.child, status: :completed, claimed_at: now, completed_at: now)
      refute GoalTargetColumn.work_in_doing?(ctx.goal.id)
    end

    test "ignores a child in Review, an archived one and one on another board", ctx do
      now = DateTime.utc_now(:second)
      put!(ctx.child, column_id: ctx.review.id, status: :in_progress, claimed_at: now)
      refute GoalTargetColumn.work_in_doing?(ctx.goal.id)

      put!(ctx.child, column_id: ctx.doing.id, archived_at: now)
      refute GoalTargetColumn.work_in_doing?(ctx.goal.id)

      {_other, [other_doing]} = board_with_columns(["Doing"])
      stray = task_fixture(other_doing, %{title: "Stray"})
      put!(stray, parent_id: ctx.goal.id, status: :in_progress, claimed_at: now)
      refute GoalTargetColumn.work_in_doing?(ctx.goal.id)
    end
  end

  describe "find_done_column/1" do
    test "matches Done case-insensitively" do
      {_board, [ready, done]} = board_with_columns(["Ready", "DONE"])

      assert GoalTargetColumn.find_done_column([ready, done]).id == done.id
    end

    test "ignores whitespace around the name, as Columns.named?/2 does (D585)" do
      {_board, [ready, done]} = board_with_columns(["Ready", "Done"])

      assert GoalTargetColumn.find_done_column([ready, %{done | name: " Done "}]).id == done.id
    end

    test "returns nil when no column is named Done" do
      {_board, columns} = board_with_columns(["Ready", "Doing"])

      assert GoalTargetColumn.find_done_column(columns) == nil
      assert GoalTargetColumn.find_done_column([]) == nil
    end
  end

  describe "Goals.update_parent_goal_position/4 wiring" do
    test "moves the goal to the resolved column" do
      {_board, [ready, done]} = board_with_columns(["Ready", "Done"])

      goal = task_fixture(ready, %{title: "Goal", type: :goal})
      child = task_fixture(ready, %{title: "Child", parent_id: goal.id})
      child = put!(child, column_id: done.id)
      put!(goal, column_id: ready.id)

      assert Goals.update_parent_goal_position(child, ready.id, done.id) == :ok
      assert Repo.reload!(goal).column_id == done.id
    end

    test "returns :ok and moves nothing when resolve/1 returns :error" do
      {_board, [ready, done]} = board_with_columns(["Ready", "Done"])

      goal = task_fixture(ready, %{title: "Goal", type: :goal})
      child = task_fixture(ready, %{title: "Archived child", parent_id: goal.id})
      child = put!(child, column_id: done.id, archived_at: DateTime.utc_now(:second))
      put!(goal, column_id: ready.id)

      assert Goals.update_parent_goal_position(child, ready.id, done.id) == :ok
      assert Repo.reload!(goal).column_id == ready.id
    end
  end
end
