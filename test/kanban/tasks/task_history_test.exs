defmodule Kanban.Tasks.TaskHistoryTest do
  use Kanban.DataCase

  import Ecto.Query

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Repo
  alias Kanban.Tasks.History
  alias Kanban.Tasks.TaskHistory

  describe "changeset/2" do
    # D525: the outcome rows a reopening writes.
    test "a completion and a review hold their own fields and no move or priority" do
      changeset = &TaskHistory.changeset(%TaskHistory{}, Map.put(&1, :task_id, 1))

      assert changeset.(%{type: :completion, agent_name: "Claude"}).valid?
      assert changeset.(%{type: :review, review_status: :approved, from_user_id: 1}).valid?

      refute changeset.(%{type: :review}).valid?
      refute changeset.(%{type: :review, review_status: :pending}).valid?
      refute changeset.(%{type: :completion, agent_name: String.duplicate("é", 256)}).valid?
      refute changeset.(%{type: :completion, from_column: "Doing"}).valid?
      refute changeset.(%{type: :completion, to_priority: "high"}).valid?
    end

    test "refuses column and priority names over 255 characters" do
      too_long = String.duplicate("é", 256)

      move =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: 1,
          type: :move,
          from_column: "Ready",
          to_column: too_long
        })

      assert %{to_column: ["should be at most 255 character(s)"]} = errors_on(move)

      priority =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: 1,
          type: :priority_change,
          from_priority: too_long,
          to_priority: "high"
        })

      assert %{from_priority: ["should be at most 255 character(s)"]} = errors_on(priority)

      at_limit =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: 1,
          type: :move,
          from_column: String.duplicate("é", 255),
          to_column: "Done"
        })

      assert at_limit.valid?
    end

    test "valid changeset for creation type" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: :creation
        })

      assert changeset.valid?
      assert get_change(changeset, :type) == :creation
      assert get_change(changeset, :task_id) == task.id
    end

    test "valid changeset for move type with column names" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: :move,
          from_column: "To Do",
          to_column: "In Progress"
        })

      assert changeset.valid?
      assert get_change(changeset, :type) == :move
      assert get_change(changeset, :from_column) == "To Do"
      assert get_change(changeset, :to_column) == "In Progress"
    end

    test "refuses a NUL byte or invalid UTF-8 in a column or priority name" do
      for {field, value} <- [
            from_column: "To\u0000Do",
            to_column: <<0xFF>>,
            from_priority: "lo\u0000w",
            to_priority: "hi\u0000gh"
          ] do
        attrs = Map.put(%{task_id: 1, type: :move}, field, value)
        changeset = TaskHistory.changeset(%TaskHistory{}, attrs)

        refute changeset.valid?
        assert "contains characters that are not allowed" in errors_on(changeset)[field]
      end
    end

    test "invalid when task_id is missing" do
      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          type: :creation
        })

      refute changeset.valid?
      assert %{task_id: ["can't be blank"]} = errors_on(changeset)
    end

    test "invalid when type is missing" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id
        })

      refute changeset.valid?
      assert %{type: ["can't be blank"]} = errors_on(changeset)
    end

    test "invalid when type is not :creation or :move" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: :invalid_type
        })

      refute changeset.valid?
      assert %{type: ["is invalid"]} = errors_on(changeset)
    end

    test "invalid when move type is missing from_column" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: :move,
          to_column: "In Progress"
        })

      refute changeset.valid?
      assert %{from_column: ["can't be blank"]} = errors_on(changeset)
    end

    test "invalid when move type is missing to_column" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: :move,
          from_column: "To Do"
        })

      refute changeset.valid?
      assert %{to_column: ["can't be blank"]} = errors_on(changeset)
    end

    test "invalid when creation type has from_column" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: :creation,
          from_column: "To Do"
        })

      refute changeset.valid?

      assert %{type: ["creation events should not have any history fields"]} =
               errors_on(changeset)
    end

    test "invalid when creation type has to_column" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: :creation,
          to_column: "In Progress"
        })

      refute changeset.valid?

      assert %{type: ["creation events should not have any history fields"]} =
               errors_on(changeset)
    end

    test "invalid when creation type has both from_column and to_column" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: :creation,
          from_column: "To Do",
          to_column: "In Progress"
        })

      refute changeset.valid?

      assert %{type: ["creation events should not have any history fields"]} =
               errors_on(changeset)
    end

    test "valid priority_change type with required fields" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: :priority_change,
          from_priority: "medium",
          to_priority: "high"
        })

      assert changeset.valid?
    end

    test "invalid when priority_change type missing from_priority" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: :priority_change,
          to_priority: "high"
        })

      refute changeset.valid?
      assert %{from_priority: ["can't be blank"]} = errors_on(changeset)
    end

    test "invalid when priority_change type missing to_priority" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: :priority_change,
          from_priority: "medium"
        })

      refute changeset.valid?
      assert %{to_priority: ["can't be blank"]} = errors_on(changeset)
    end

    test "invalid when priority_change type has column fields" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: :priority_change,
          from_priority: "medium",
          to_priority: "high",
          from_column: "To Do"
        })

      refute changeset.valid?

      assert %{type: ["priority_change events should not have column fields"]} =
               errors_on(changeset)
    end

    test "invalid when move type has priority fields" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: :move,
          from_column: "To Do",
          to_column: "In Progress",
          from_priority: "medium"
        })

      refute changeset.valid?
      assert %{type: ["move events should not have priority fields"]} = errors_on(changeset)
    end

    test "valid assignment type when assigning user (from nil to user)" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)
      assigned_user = user_fixture()

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: :assignment,
          to_user_id: assigned_user.id
        })

      assert changeset.valid?
    end

    test "valid assignment type when unassigning user (from user to nil)" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)
      assigned_user = user_fixture()

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: :assignment,
          from_user_id: assigned_user.id
        })

      assert changeset.valid?
    end

    test "valid assignment type when reassigning user (from user to another user)" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)
      user1 = user_fixture()
      user2 = user_fixture()

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: :assignment,
          from_user_id: user1.id,
          to_user_id: user2.id
        })

      assert changeset.valid?
    end

    test "invalid when assignment type has column fields" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)
      assigned_user = user_fixture()

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: :assignment,
          to_user_id: assigned_user.id,
          from_column: "To Do"
        })

      refute changeset.valid?

      assert %{type: ["priority_change events should not have column fields"]} =
               errors_on(changeset)
    end

    test "invalid when assignment type has priority fields" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)
      assigned_user = user_fixture()

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: :assignment,
          to_user_id: assigned_user.id,
          from_priority: "medium"
        })

      refute changeset.valid?
      assert %{type: ["move events should not have priority fields"]} = errors_on(changeset)
    end

    test "invalid when move type has user fields" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)
      assigned_user = user_fixture()

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: :move,
          from_column: "To Do",
          to_column: "In Progress",
          to_user_id: assigned_user.id
        })

      refute changeset.valid?

      assert %{type: ["move and priority_change events should not have user fields"]} =
               errors_on(changeset)
    end

    test "invalid when priority_change type has user fields" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)
      assigned_user = user_fixture()

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: :priority_change,
          from_priority: "medium",
          to_priority: "high",
          from_user_id: assigned_user.id
        })

      refute changeset.valid?

      assert %{type: ["move and priority_change events should not have user fields"]} =
               errors_on(changeset)
    end
  end

  describe "database constraints" do
    test "enforces foreign key constraint on task_id" do
      assert_raise Ecto.InvalidChangesetError, fn ->
        %TaskHistory{}
        |> TaskHistory.changeset(%{
          task_id: 999_999,
          type: :creation
        })
        |> Repo.insert!()
      end
    end

    test "cascades delete when task is deleted" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      # Create a history record
      history =
        %TaskHistory{}
        |> TaskHistory.changeset(%{
          task_id: task.id,
          type: :creation
        })
        |> Repo.insert!()

      # Delete the task
      Repo.delete!(task)

      # History should be deleted
      refute Repo.get(TaskHistory, history.id)
    end
  end

  describe "timestamps" do
    test "sets inserted_at on creation" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      history =
        %TaskHistory{}
        |> TaskHistory.changeset(%{
          task_id: task.id,
          type: :creation
        })
        |> Repo.insert!()

      assert history.inserted_at
      # TaskHistory should not have updated_at
      refute Map.has_key?(history, :updated_at)
    end
  end

  describe "string type values" do
    test "accepts string 'creation' for type" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: "creation"
        })

      assert changeset.valid?
    end

    test "accepts string 'move' for type" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: "move",
          from_column: "To Do",
          to_column: "Done"
        })

      assert changeset.valid?
    end

    test "rejects invalid string for type" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      changeset =
        TaskHistory.changeset(%TaskHistory{}, %{
          task_id: task.id,
          type: "invalid"
        })

      refute changeset.valid?
      assert %{type: ["is invalid"]} = errors_on(changeset)
    end
  end

  describe "Kanban.Tasks.History.latest_move_by_task/1" do
    test "returns each task's latest move time and column, and no key for a task never moved" do
      user = user_fixture()
      column = user |> board_fixture() |> column_fixture()
      moved = task_fixture(column)
      never = task_fixture(column)
      from(h in TaskHistory, where: h.task_id in ^[moved.id, never.id]) |> Repo.delete_all()

      # Inserted newest first, so the answer is the newest row, not the last one.
      times =
        for {to, seconds} <- [{"Doing", -60}, {"Ready", -600}] do
          at = :second |> NaiveDateTime.utc_now() |> NaiveDateTime.add(seconds)

          moved
          |> History.create_move_history("Backlog", to)
          |> Ecto.Changeset.change(inserted_at: at)
          |> Repo.update!()

          at
        end

      History.create_priority_change_history(:low, :high, moved.id)

      assert History.latest_move_by_task([moved.id, never.id]) == %{
               moved.id => %{at: List.first(times), to_column: "Doing"}
             }
    end

    test "breaks a tie on the insert time by the later row" do
      column = user_fixture() |> board_fixture() |> column_fixture()
      task = task_fixture(column)
      at = NaiveDateTime.utc_now(:second)

      for to <- ["Doing", "Review"] do
        task
        |> History.create_move_history("Ready", to)
        |> Ecto.Changeset.change(inserted_at: at)
        |> Repo.update!()
      end

      assert %{at: ^at, to_column: "Review"} = History.latest_move_by_task([task.id])[task.id]
    end

    test "makes no query for no ids" do
      assert History.latest_move_by_task([]) == %{}
    end
  end

  describe "Kanban.Tasks.History.record_move/3" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      from = column_fixture(board, %{name: "Doing"})
      to = column_fixture(board, %{name: "Ready"})
      task = task_fixture(from)
      from(h in TaskHistory, where: h.task_id == ^task.id) |> Repo.delete_all()
      %{task: task, from: from, to: to}
    end

    defp move_rows(task) do
      from(h in TaskHistory,
        where: h.task_id == ^task.id and h.type == :move,
        select: {h.from_column, h.to_column}
      )
      |> Repo.all()
    end

    test "records a move between two columns by their names", ctx do
      assert %TaskHistory{type: :move} = History.record_move(ctx.task, ctx.from, ctx.to)
      assert move_rows(ctx.task) == [{"Doing", "Ready"}]
    end

    test "records nothing when the task stays in its column", ctx do
      assert History.record_move(ctx.task, ctx.from, ctx.from) == nil
      assert move_rows(ctx.task) == []
    end
  end
end
