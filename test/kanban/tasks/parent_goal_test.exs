defmodule Kanban.Tasks.ParentGoalTest do
  @moduledoc """
  Tests for `Kanban.Tasks.ParentGoal` (W3311): which identifiers name an open
  goal on a board, and the words each refusal uses.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures

  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.ParentGoal
  alias Kanban.Tasks.Task

  @shape "must be a goal identifier given as a string, for example \"G344\""
  @not_found "does not match a goal on this board; use the goal's exact identifier, for example \"G344\""
  @not_a_goal "names a task that is not a goal"
  @archived "names an archived goal; choose an open goal"
  @done "names a goal that is already Done; choose an open goal"
  @awaiting "names a goal that is waiting for its after_goal result and then moves to Done; choose another open goal"
  @into_done "cannot be used to create a task in the Done column; send the column_id of an earlier column"
  @circular "names a goal that this task's dependencies wait for, so neither could ever finish; remove that dependency"

  setup do
    board = ai_optimized_board_fixture(user_fixture())
    columns = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    goal = create!(columns["Backlog"], "goal")

    %{board: board, columns: columns, goal: goal}
  end

  describe "resolve/2" do
    test "finds a goal by its exact identifier", %{board: board, goal: goal} do
      assert {:ok, %Task{id: id}} = ParentGoal.resolve(goal.identifier, board.id)
      assert id == goal.id
    end

    test "accepts an open goal in every column but Done", %{board: board, columns: columns} do
      for name <- ["Backlog", "Ready", "Doing", "Review"] do
        goal = create!(columns[name], "goal")
        assert {:ok, %Task{id: id}} = ParentGoal.resolve(goal.identifier, board.id)
        assert id == goal.id, name
      end
    end

    test "refuses values that are not a string", %{board: board, goal: goal} do
      for value <- [nil, 1, goal.id, 1.5, true, %{"id" => goal.identifier}, [goal.identifier]] do
        assert refusal(ParentGoal.resolve(value, board.id)) == @shape, inspect(value)
      end
    end

    test "refuses blank strings and text PostgreSQL cannot hold", %{board: board} do
      for value <- ["", "   ", "\n\t", "G1" <> <<0>>, <<"G1", 255>>] do
        assert refusal(ParentGoal.resolve(value, board.id)) == @shape, inspect(value)
      end
    end

    test "refuses an unknown identifier", %{board: board} do
      for value <- ["G999", "W999", "nonsense", String.duplicate("G", 5_000)] do
        assert refusal(ParentGoal.resolve(value, board.id)) == @not_found
      end
    end

    test "refuses a lower-case identifier", %{board: board, goal: goal} do
      lower = String.downcase(goal.identifier)
      assert refusal(ParentGoal.resolve(lower, board.id)) == @not_found
    end

    test "refuses a padded identifier, on either side", %{board: board, goal: goal} do
      for value <- [" #{goal.identifier}", "#{goal.identifier} ", " #{goal.identifier} "] do
        assert refusal(ParentGoal.resolve(value, board.id)) == @not_found, inspect(value)
      end
    end

    test "refuses an identifier padded with a newline or a tab", %{board: board, goal: goal} do
      for value <- ["#{goal.identifier}\n", "\t#{goal.identifier}"] do
        assert refusal(ParentGoal.resolve(value, board.id)) == @not_found, inspect(value)
      end
    end

    test "refuses the goal's numeric id sent as a string", %{board: board, goal: goal} do
      id = to_string(goal.id)
      assert refusal(ParentGoal.resolve(id, board.id)) == @not_found
    end

    test "reports another board's goal as it reports an unknown one", %{board: board} do
      other = ai_optimized_board_fixture(user_fixture())
      column = other |> Columns.list_columns() |> hd()
      create!(column, "goal")
      # G2 exists on the other board only.
      elsewhere = create!(column, "goal")

      assert {:ok, _} = ParentGoal.resolve(elsewhere.identifier, other.id)
      assert refusal(ParentGoal.resolve(elsewhere.identifier, board.id)) == @not_found
    end

    test "refuses a work task and a defect", %{board: board, columns: columns} do
      for type <- ["work", "defect"] do
        task = create!(columns["Backlog"], type)
        assert refusal(ParentGoal.resolve(task.identifier, board.id)) == @not_a_goal, type
      end
    end

    test "refuses an archived goal, and accepts it again once restored", %{
      board: board,
      goal: goal
    } do
      {:ok, archived} = Tasks.archive_task(goal)
      assert refusal(ParentGoal.resolve(goal.identifier, board.id)) == @archived

      {:ok, _} = Tasks.unarchive_task(archived)
      assert {:ok, _} = ParentGoal.resolve(goal.identifier, board.id)
    end

    test "calls a Done goal that is also archived archived", %{board: board, goal: goal} do
      set_fields!(goal, status: :completed)
      {:ok, _} = goal.id |> Tasks.get_task!() |> Tasks.archive_task()

      assert refusal(ParentGoal.resolve(goal.identifier, board.id)) == @archived
    end

    test "refuses a goal whose status is completed, whatever its column", %{
      board: board,
      goal: goal
    } do
      set_fields!(goal, status: :completed)
      assert refusal(ParentGoal.resolve(goal.identifier, board.id)) == @done
    end

    test "refuses a goal in the Done column, whatever its status", %{
      board: board,
      columns: columns,
      goal: goal
    } do
      set_fields!(goal, column_id: columns["Done"].id, status: :open)
      assert refusal(ParentGoal.resolve(goal.identifier, board.id)) == @done
    end

    test "knows a Done column named with other case and padding", %{
      board: board,
      columns: columns,
      goal: goal
    } do
      Columns.Column
      |> where([c], c.id == ^columns["Done"].id)
      |> Repo.update_all(set: [name: " done "])

      set_fields!(goal, column_id: columns["Done"].id)
      assert refusal(ParentGoal.resolve(goal.identifier, board.id)) == @done
    end

    test "refuses a goal waiting for its after_goal result", %{board: board, goal: goal} do
      set_fields!(goal, after_goal_status: :pending)
      assert refusal(ParentGoal.resolve(goal.identifier, board.id)) == @awaiting
    end

    # Its after_goal result closes it without another look at its tasks.
    test "refuses a waiting goal that has open work again, without calling its tasks finished", %{
      board: board,
      columns: columns,
      goal: goal
    } do
      {:ok, _} =
        Tasks.create_task(columns["Ready"], %{"title" => "Added late", "parent_id" => goal.id})

      set_fields!(goal, after_goal_status: :pending)

      message = refusal(ParentGoal.resolve(goal.identifier, board.id))
      assert message == @awaiting
      refute message =~ "finished"
    end

    test "accepts a goal whose after_goal succeeded and that was reopened", %{
      board: board,
      goal: goal
    } do
      set_fields!(goal, after_goal_status: :succeeded)
      assert {:ok, _} = ParentGoal.resolve(goal.identifier, board.id)
    end
  end

  describe "check_placement/3" do
    test "accepts every column but Done", %{columns: columns, goal: goal} do
      for name <- ["Backlog", "Ready", "Doing", "Review"] do
        assert ParentGoal.check_placement(goal, columns[name], nil) == {:ok, goal}, name
      end
    end

    test "refuses the Done column, whatever its case and padding", %{columns: columns, goal: goal} do
      for name <- ["Done", "done", " DONE "] do
        column = %{columns["Done"] | name: name}
        assert refusal(ParentGoal.check_placement(goal, column, nil)) == @into_done, name
      end
    end

    test "refuses the Done column even when the goal has open work", %{
      columns: columns,
      goal: goal
    } do
      {:ok, _} =
        Tasks.create_task(columns["Doing"], %{"title" => "Open", "parent_id" => goal.id})

      assert refusal(ParentGoal.check_placement(goal, columns["Done"], [])) == @into_done
    end

    test "refuses a dependency on the goal itself", %{columns: columns, goal: goal} do
      other = create!(columns["Backlog"], "work")

      for dependencies <- [[goal.identifier], [other.identifier, goal.identifier]] do
        assert refusal(ParentGoal.check_placement(goal, columns["Backlog"], dependencies)) ==
                 @circular
      end
    end

    test "refuses a dependency on a task that waits for the goal", %{columns: columns, goal: goal} do
      waiting = create!(columns["Backlog"], "work")
      set_fields!(waiting, dependencies: [goal.identifier])

      assert refusal(ParentGoal.check_placement(goal, columns["Backlog"], [waiting.identifier])) ==
               @circular
    end

    test "accepts a dependency on another goal or on the goal's own child", %{
      columns: columns,
      goal: goal
    } do
      other_goal = create!(columns["Backlog"], "goal")

      {:ok, child} =
        Tasks.create_task(columns["Ready"], %{"title" => "C", "parent_id" => goal.id})

      dependencies = [other_goal.identifier, child.identifier]
      assert {:ok, _} = ParentGoal.check_placement(goal, columns["Backlog"], dependencies)
    end

    test "leaves dependencies that are not a list of text to the changeset", %{
      columns: columns,
      goal: goal
    } do
      for value <- [nil, [], "", goal.identifier, 1, %{"0" => goal.identifier}] do
        assert {:ok, _} = ParentGoal.check_placement(goal, columns["Backlog"], value)
      end

      for entry <- [0, nil, %{}, [goal.identifier], "", "G1" <> <<0>>, <<255>>] do
        assert {:ok, _} = ParentGoal.check_placement(goal, columns["Backlog"], [entry])
      end
    end

    test "still sees the goal beside an entry that is not text", %{columns: columns, goal: goal} do
      assert refusal(ParentGoal.check_placement(goal, columns["Backlog"], [1, goal.identifier])) ==
               @circular
    end
  end

  describe "lock_open/2" do
    test "returns the open goal", %{board: board, goal: goal} do
      assert {:ok, %Task{id: id}} = locked(goal.id, board.id)
      assert id == goal.id
    end

    test "refuses the goal once it is archived, Done or waiting", %{board: board, goal: goal} do
      for {fields, message} <- [
            {[archived_at: DateTime.utc_now(:second)], @archived},
            {[archived_at: nil, status: :completed], @done},
            {[status: :open, after_goal_status: :pending], @awaiting}
          ] do
        set_fields!(goal, fields)
        assert refusal(locked(goal.id, board.id)) == message
      end
    end

    test "refuses a goal that was deleted, or is on another board", %{board: board, goal: goal} do
      other = ai_optimized_board_fixture(user_fixture())
      assert refusal(locked(goal.id, other.id)) == @not_found

      Repo.delete!(goal)
      assert refusal(locked(goal.id, board.id)) == @not_found
    end

    test "refuses a task that is not a goal", %{board: board, columns: columns} do
      task = create!(columns["Backlog"], "work")
      assert refusal(locked(task.id, board.id)) == @not_a_goal
    end
  end

  test "goal_create_error/0 says a goal cannot be inside another goal" do
    assert refusal({:error, ParentGoal.goal_create_error()}) ==
             "cannot be set when creating a goal; a goal cannot be inside another goal"
  end

  defp locked(goal_id, board_id) do
    {:ok, result} = Repo.transaction(fn -> ParentGoal.lock_open(goal_id, board_id) end)
    result
  end

  defp refusal({:error, changeset}) do
    assert %{parent_goal: [message]} = errors_on(changeset)
    message
  end

  defp create!(column, type) do
    {:ok, task} = Tasks.create_task(column, %{"title" => "A #{type}", "type" => type})
    task
  end

  defp set_fields!(task, fields) do
    {1, _} = Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: fields)
    task
  end
end
