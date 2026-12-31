defmodule Kanban.ColumnsTest do
  use Kanban.DataCase

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.ColumnLockHelpers
  alias Kanban.Columns
  alias Kanban.Columns.Column
  alias Kanban.Tasks
  alias Kanban.Tasks.Task

  describe "list_columns/1" do
    test "returns all columns for a board ordered by position" do
      user = user_fixture()
      board = board_fixture(user)

      column1 = column_fixture(board, %{name: "First"})
      column2 = column_fixture(board, %{name: "Second"})
      column3 = column_fixture(board, %{name: "Third"})

      columns = Columns.list_columns(board)

      assert length(columns) == 3
      assert Enum.map(columns, & &1.id) == [column1.id, column2.id, column3.id]
      assert Enum.map(columns, & &1.position) == [0, 1, 2]
    end

    test "returns empty list when board has no columns" do
      user = user_fixture()
      board = board_fixture(user)

      assert Columns.list_columns(board) == []
    end

    test "only returns columns for the specified board" do
      user = user_fixture()
      board1 = board_fixture(user)
      board2 = board_fixture(user)

      column_fixture(board1)
      column_fixture(board2)

      assert length(Columns.list_columns(board1)) == 1
      assert length(Columns.list_columns(board2)) == 1
    end
  end

  describe "get_column!/1" do
    test "returns the column with given id" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      assert Columns.get_column!(column.id).id == column.id
    end

    test "raises error when column does not exist" do
      assert_raise Ecto.NoResultsError, fn ->
        Columns.get_column!(999_999)
      end
    end
  end

  describe "get_column_by_name/2" do
    test "get_column_by_name/2 matches case-insensitively and only on the given board" do
      user = user_fixture()
      board = board_fixture(user)
      other_board = board_fixture(user)

      _backlog = column_fixture(board, %{name: "Backlog"})
      ready = column_fixture(board, %{name: "  Ready "})
      _other_ready = column_fixture(other_board, %{name: "Ready"})

      assert %Column{id: id} = Columns.get_column_by_name(board.id, "ready")
      assert id == ready.id
      assert %Column{id: ^id} = Columns.get_column_by_name(board.id, " READY ")
    end

    test "returns nil when the board has no column with that name" do
      user = user_fixture()
      board = board_fixture(user)
      other_board = board_fixture(user)
      column_fixture(other_board, %{name: "Ready"})
      column_fixture(board, %{name: "Ready soon"})

      assert Columns.get_column_by_name(board.id, "Ready") == nil
    end

    test "returns the lowest-positioned match when names repeat" do
      user = user_fixture()
      board = board_fixture(user)
      first = column_fixture(board, %{name: "Ready"})
      _second = column_fixture(board, %{name: "ready"})

      assert Columns.get_column_by_name(board.id, "Ready").id == first.id
    end

    test "matches a name padded with tabs or newlines, agreeing with named?/2" do
      user = user_fixture()
      board = board_fixture(user)
      ready = column_fixture(board, %{name: "\tReady\n"})

      assert Columns.named?(ready, "Ready")
      assert Columns.get_column_by_name(board.id, "Ready").id == ready.id
    end

    test "returns nil for a non-binary name" do
      user = user_fixture()
      board = board_fixture(user)
      column_fixture(board, %{name: "Ready"})

      assert Columns.get_column_by_name(board.id, nil) == nil
    end
  end

  describe "first_named/2" do
    test "returns the first column in the order given whose name matches" do
      columns = [%{id: 1, name: "Doing"}, %{id: 2, name: " READY "}, %{id: 3, name: "Ready"}]

      assert Columns.first_named(columns, "ready") == %{id: 2, name: " READY "}
      assert columns |> Enum.reverse() |> Columns.first_named("ready") == %{id: 3, name: "Ready"}
    end

    test "returns nil when no column matches, or for no columns" do
      assert Columns.first_named([%{id: 1, name: "Doing"}], "Ready") == nil
      assert Columns.first_named([], "Ready") == nil
    end
  end

  describe "named?/2" do
    test "matches ignoring case and surrounding whitespace" do
      assert Columns.named?(%Column{name: " backlog "}, "Backlog")
      assert Columns.named?(%Column{name: "READY"}, "ready")
      assert Columns.named?(%{name: "Ready"}, "  Ready\t")
    end

    test "does not match a different name" do
      refute Columns.named?(%Column{name: "To Do"}, "Backlog")
      refute Columns.named?(%Column{name: "Ready soon"}, "Ready")
    end

    test "is false for a nil column, a nil column name or a non-binary name" do
      refute Columns.named?(nil, "Backlog")
      refute Columns.named?(%Column{name: nil}, "Backlog")
      refute Columns.named?(%Column{name: "Backlog"}, nil)
    end
  end

  describe "name_matches/2" do
    defp matching_names(board, names) do
      from(c in Column, as: :column, where: c.board_id == ^board.id)
      |> where(^Columns.name_matches(:column, names))
      |> select([c], c.name)
      |> Repo.all()
      |> Enum.sort()
    end

    test "matches in SQL ignoring case and surrounding whitespace" do
      board = board_fixture(user_fixture())

      for name <- [" doing ", "READY", "\tReview\n", "Doing soon", "To Do"],
          do: column_fixture(board, %{name: name})

      assert matching_names(board, "Doing") == [" doing "]
      assert matching_names(board, "ready") == ["READY"]
      assert matching_names(board, ["Doing", " review "]) == ["\tReview\n", " doing "]
      assert matching_names(board, "Backlog") == []
    end

    test "trims every whitespace String.trim/1 trims, as named?/2 does" do
      board = board_fixture(user_fixture())
      padded = "\u3000\u00A0\v Done\u2028\u0085"
      column_fixture(board, %{name: padded})
      column_fixture(board, %{name: "\u200BDone"})

      assert Columns.named?(%{name: padded}, "Done")
      refute Columns.named?(%{name: "\u200BDone"}, "Done")
      assert matching_names(board, "Done") == [padded]
    end

    test "trims each code point String.trim/1 trims, and no other" do
      board = board_fixture(user_fixture())

      trimmed =
        for cp <- 0..0x3000,
            cp not in 0xD800..0xDFFF,
            String.trim(<<cp::utf8>>) == "",
            do: <<cp::utf8>>

      assert length(trimmed) == 25
      for ch <- trimmed, do: column_fixture(board, %{name: ch <> "Done" <> ch})

      assert length(matching_names(board, "Done")) == 25
    end

    test "agrees with named?/2 on every column of a board" do
      board = board_fixture(user_fixture())
      names = ["Backlog", " backlog", "BACKLOG\r", "Back log", "Backlogs", "\fbackLog\u2003"]
      for name <- names, do: column_fixture(board, %{name: name})

      expected = names |> Enum.filter(&Columns.named?(%{name: &1}, "Backlog")) |> Enum.sort()

      assert matching_names(board, "Backlog") == expected
      assert length(expected) == 4
    end
  end

  describe "trimmed_whitespace/0" do
    test "is exactly the set String.trim/1 strips" do
      chars = String.graphemes(Columns.trimmed_whitespace())

      assert length(chars) == 25
      assert Enum.all?(chars, &(String.trim("a" <> &1) == "a"))
    end
  end

  describe "normalize_name/1" do
    test "trims and lower-cases" do
      assert Columns.normalize_name(" Review\n") == "review"
      assert Columns.normalize_name("\u3000DOING") == "doing"
    end
  end

  describe "create_column/3" do
    test "creates a column with valid attributes" do
      user = user_fixture()
      board = board_fixture(user)

      assert {:ok, %Column{} = column} =
               Columns.create_column(board, %{name: "To Do"}, user)

      assert column.name == "To Do"
      assert column.position == 0
      assert column.wip_limit == 0
      assert column.board_id == board.id
    end

    test "creates columns with sequential positions" do
      user = user_fixture()
      board = board_fixture(user)

      {:ok, column1} = Columns.create_column(board, %{name: "First"}, user)
      {:ok, column2} = Columns.create_column(board, %{name: "Second"}, user)
      {:ok, column3} = Columns.create_column(board, %{name: "Third"}, user)

      assert column1.position == 0
      assert column2.position == 1
      assert column3.position == 2
    end

    test "creates a column with custom wip_limit" do
      user = user_fixture()
      board = board_fixture(user)

      assert {:ok, %Column{} = column} =
               Columns.create_column(board, %{name: "In Progress", wip_limit: 5}, user)

      assert column.wip_limit == 5
    end

    test "defaults wip_limit to 0 when not provided" do
      user = user_fixture()
      board = board_fixture(user)

      assert {:ok, %Column{} = column} =
               Columns.create_column(board, %{name: "Done"}, user)

      assert column.wip_limit == 0
    end

    test "returns error when name is missing" do
      user = user_fixture()
      board = board_fixture(user)

      assert {:error, %Ecto.Changeset{}} = Columns.create_column(board, %{}, user)
    end

    test "accepts string-keyed attrs without raising on unknown keys" do
      # An unknown string key used to raise ArgumentError from
      # String.to_existing_atom/1. cast/3 silently ignores unknown
      # fields, so we should get a controlled {:ok, _} (when the
      # known string-keyed fields are valid) without a crash.
      user = user_fixture()
      board = board_fixture(user)

      assert {:ok, %Column{name: "From Strings"}} =
               Columns.create_column(
                 board,
                 %{
                   "name" => "From Strings",
                   "totally_unknown_field" => 42
                 },
                 user
               )
    end

    test "rejects negative wip_limit" do
      user = user_fixture()
      board = board_fixture(user)

      assert {:error, changeset} =
               Columns.create_column(board, %{name: "Test", wip_limit: -1}, user)

      assert "must be greater than or equal to 0" in errors_on(changeset).wip_limit
    end

    test "accepts wip_limit of 0" do
      user = user_fixture()
      board = board_fixture(user)

      assert {:ok, %Column{} = column} =
               Columns.create_column(board, %{name: "Test", wip_limit: 0}, user)

      assert column.wip_limit == 0
    end

    test "accepts positive wip_limit" do
      user = user_fixture()
      board = board_fixture(user)

      assert {:ok, %Column{} = column} =
               Columns.create_column(board, %{name: "Test", wip_limit: 10}, user)

      assert column.wip_limit == 10
    end

    test "ignores a caller-supplied board_id and uses the trusted board (D93)" do
      user = user_fixture()
      board = board_fixture(user)
      other_board = board_fixture(user)

      assert {:ok, %Column{} = column} =
               Columns.create_column(
                 board,
                 %{
                   name: "Sneaky",
                   board_id: other_board.id
                 },
                 user
               )

      assert column.board_id == board.id
      refute column.board_id == other_board.id
    end
  end

  describe "column name length" do
    test "create_column/3 and update_column/3 refuse a name over 255 characters" do
      user = user_fixture()
      board = board_fixture(user)
      too_long = String.duplicate("é", 256)

      assert {:error, changeset} = Columns.create_column(board, %{name: too_long}, user)
      assert %{name: ["should be at most 255 character(s)"]} = errors_on(changeset)

      column = column_fixture(board, %{name: "Short"})
      assert {:error, changeset} = Columns.update_column(column, %{name: too_long}, user)
      assert %{name: ["should be at most 255 character(s)"]} = errors_on(changeset)
    end

    test "a name of exactly 255 characters is kept" do
      user = user_fixture()
      board = board_fixture(user)
      name = String.duplicate("é", 255)

      assert {:ok, %Column{name: ^name}} = Columns.create_column(board, %{name: name}, user)
    end
  end

  describe "update_column/3" do
    test "updates the column with valid attributes" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "Old Name"})

      assert {:ok, %Column{} = updated_column} =
               Columns.update_column(column, %{name: "New Name"}, user)

      assert updated_column.name == "New Name"
      assert updated_column.id == column.id
    end

    test "updates wip_limit" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{wip_limit: 5})

      assert {:ok, %Column{} = updated_column} =
               Columns.update_column(column, %{wip_limit: 10}, user)

      assert updated_column.wip_limit == 10
    end

    test "rejects negative wip_limit on update" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      assert {:error, changeset} =
               Columns.update_column(column, %{wip_limit: -5}, user)

      assert "must be greater than or equal to 0" in errors_on(changeset).wip_limit
    end

    test "returns error with invalid attributes" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      assert {:error, %Ecto.Changeset{}} =
               Columns.update_column(column, %{name: nil}, user)
    end

    test "cannot reassign board_id from params (D93)" do
      user = user_fixture()
      board = board_fixture(user)
      other_board = board_fixture(user)
      column = column_fixture(board, %{name: "Stays Put"})

      assert {:ok, %Column{} = updated_column} =
               Columns.update_column(
                 column,
                 %{
                   name: "Renamed",
                   board_id: other_board.id
                 },
                 user
               )

      assert updated_column.name == "Renamed"
      assert updated_column.board_id == board.id
      refute updated_column.board_id == other_board.id
    end
  end

  describe "delete_column/2" do
    test "delete_column/2 refuses a column holding an archived task on a held board and deletes an empty one" do
      user = user_fixture()
      board = board_fixture(user)
      holding = column_fixture(board)
      empty = column_fixture(board)
      task = task_fixture(holding)
      Repo.query!("UPDATE tasks SET archived_at = now() WHERE id = $1", [task.id])
      %{hold: hold} = held_board_fixture(board, user)

      assert Columns.delete_column(holding, user) == {:error, :legal_hold}
      assert Repo.get(Column, holding.id)
      assert {:ok, %Column{}} = Columns.delete_column(empty, user)

      assert [event] = deletion_refusals()
      assert event.metadata["entity_type"] == "column"
      assert event.metadata["hold_ids"] == [hold.id]
    end

    test ":legal_hold comes before :has_dependents" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      other = column_fixture(board)
      {:ok, target} = Kanban.Tasks.create_task(column, %{"title" => "T", "identifier" => "W9102"})

      {:ok, _} =
        Kanban.Tasks.create_task(other, %{"title" => "D", "dependencies" => [target.identifier]})

      assert Columns.delete_column(column, user) == {:error, :has_dependents}
      held_board_fixture(board, user)
      assert Columns.delete_column(column, user) == {:error, :legal_hold}
    end

    test "deletes the column" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      assert {:ok, %Column{}} = Columns.delete_column(column, user)
      assert_raise Ecto.NoResultsError, fn -> Columns.get_column!(column.id) end
    end

    test "reorders remaining columns after deletion" do
      user = user_fixture()
      board = board_fixture(user)

      column1 = column_fixture(board, %{name: "First"})
      column2 = column_fixture(board, %{name: "Second"})
      column3 = column_fixture(board, %{name: "Third"})

      # Delete the middle column
      {:ok, _deleted} = Columns.delete_column(column2, user)

      # Refresh columns from database
      remaining_columns = Columns.list_columns(board)

      assert length(remaining_columns) == 2
      assert Enum.at(remaining_columns, 0).id == column1.id
      assert Enum.at(remaining_columns, 0).position == 0
      assert Enum.at(remaining_columns, 1).id == column3.id
      assert Enum.at(remaining_columns, 1).position == 1
    end

    test "reorders when deleting first column" do
      user = user_fixture()
      board = board_fixture(user)

      column1 = column_fixture(board, %{name: "First"})
      column2 = column_fixture(board, %{name: "Second"})
      column3 = column_fixture(board, %{name: "Third"})

      {:ok, _deleted} = Columns.delete_column(column1, user)

      remaining_columns = Columns.list_columns(board)

      assert length(remaining_columns) == 2
      assert Enum.at(remaining_columns, 0).id == column2.id
      assert Enum.at(remaining_columns, 0).position == 0
      assert Enum.at(remaining_columns, 1).id == column3.id
      assert Enum.at(remaining_columns, 1).position == 1
    end

    test "does not affect other board's columns" do
      user = user_fixture()
      board1 = board_fixture(user)
      board2 = board_fixture(user)

      column1 = column_fixture(board1)
      column2 = column_fixture(board2)

      {:ok, _deleted} = Columns.delete_column(column1, user)

      # Board2's column should be unaffected
      assert Columns.get_column!(column2.id).position == 0
    end
  end

  describe "count_column_tasks/1" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      %{user: user, board: board, column: column_fixture(board)}
    end

    defp archive!(task) do
      {:ok, task} =
        Kanban.Tasks.update_task(task, %{
          archived_at: DateTime.utc_now() |> DateTime.truncate(:second)
        })

      task
    end

    test "count_column_tasks/1 counts open and archived tasks separately", %{column: column} do
      for _ <- 1..3, do: task_fixture(column)
      for _ <- 1..2, do: column |> task_fixture() |> archive!()

      assert Columns.count_column_tasks(column) == %{open: 3, archived: 2}
    end

    test "count_column_tasks/1 returns zeros for an empty column", %{column: column} do
      assert Columns.count_column_tasks(column) == %{open: 0, archived: 0}
    end

    test "count_column_tasks/1 counts only the given column's tasks", %{
      board: board,
      column: column
    } do
      other_column = column_fixture(board)
      other_board_column = board_fixture(user_fixture()) |> column_fixture()

      task_fixture(column)
      for _ <- 1..2, do: task_fixture(other_column)
      other_column |> task_fixture() |> archive!()
      task_fixture(other_board_column)

      assert Columns.count_column_tasks(column) == %{open: 1, archived: 0}
      assert Columns.count_column_tasks(other_column) == %{open: 2, archived: 1}
    end

    test "count_column_tasks/1 counts a goal row in the column like any task", %{
      board: board,
      column: column
    } do
      goal = task_fixture(column, %{type: :goal, title: "Goal"})
      other_column = column_fixture(board)
      # A child of the goal in another column belongs to that column's count.
      # Creating the child moves its goal along with it, so the child is
      # placed in the other column directly afterwards.
      child = task_fixture(column, %{parent_id: goal.id})

      from(t in Kanban.Tasks.Task, where: t.id == ^child.id)
      |> Kanban.Repo.update_all(set: [column_id: other_column.id])

      column |> task_fixture(%{type: :goal, title: "Old goal"}) |> archive!()

      assert Columns.count_column_tasks(column) == %{open: 1, archived: 1}
      assert Columns.count_column_tasks(other_column) == %{open: 1, archived: 0}
    end
  end

  # A task in `column` that depends on `targets`, which must be on its board.
  defp dependent_on!(column, targets) do
    {:ok, task} =
      Tasks.create_task(column, %{
        "title" => "Dependent #{System.unique_integer([:positive])}",
        "dependencies" => Enum.map(targets, & &1.identifier)
      })

    task
  end

  defp two_columns(_context) do
    user = user_fixture()
    board = board_fixture(user)
    column = column_fixture(board)
    other = column_fixture(board)
    %{user: user, board: board, column: column, other: other, target: task_fixture(column)}
  end

  describe "count_column_dependents/1 (D456)" do
    setup :two_columns

    test "is 0 for a column whose tasks nobody depends on", %{column: column, other: other} do
      other_target = task_fixture(other)
      dependent_on!(other, [other_target])

      assert Columns.count_column_dependents(column) == 0
    end

    test "counts a task in another column that depends on a task in this one", ctx do
      dependent_on!(ctx.other, [ctx.target])

      assert Columns.count_column_dependents(ctx.column) == 1
      # The dependent's own column has no dependents
      assert Columns.count_column_dependents(ctx.other) == 0
    end

    test "counts each dependent once, however many of the column's tasks it lists", ctx do
      second = task_fixture(ctx.column)
      third_column = column_fixture(ctx.board)
      dependent_on!(ctx.other, [ctx.target, second])
      dependent_on!(third_column, [second])

      assert Columns.count_column_dependents(ctx.column) == 2
    end

    test "does not count a dependent in the same column", ctx do
      dependent_on!(ctx.column, [ctx.target])

      assert Columns.count_column_dependents(ctx.column) == 0
    end

    test "does not count an archived dependent", ctx do
      ctx.other |> dependent_on!([ctx.target]) |> archive!()

      assert Columns.count_column_dependents(ctx.column) == 0
    end

    test "counts a completed dependent, as delete_task/2 does", ctx do
      {:ok, _} =
        ctx.other
        |> dependent_on!([ctx.target])
        |> Tasks.update_task(%{
          status: :completed,
          completed_at: DateTime.utc_now() |> DateTime.truncate(:second)
        })

      assert Columns.count_column_dependents(ctx.column) == 1

      assert Tasks.delete_task(ctx.target, Kanban.AccountsFixtures.user_fixture()) ==
               {:error, :has_dependents}
    end

    test "counts a dependent of an archived task in the column", ctx do
      dependent_on!(ctx.other, [ctx.target])
      archive!(ctx.target)

      assert Columns.count_column_dependents(ctx.column) == 1
    end

    test "counts a child in another column that depends on its goal", ctx do
      goal = task_fixture(ctx.column, %{type: :goal, title: "Goal"})
      child = task_fixture(ctx.column, %{parent_id: goal.id})
      # Written directly: an update refuses it now, but older rows may hold it.
      child |> Ecto.Changeset.change(dependencies: [goal.identifier]) |> Kanban.Repo.update!()
      assert Columns.count_column_dependents(ctx.column) == 0

      ColumnLockHelpers.relocate!(child.id, ctx.other.id)

      assert Columns.count_column_dependents(ctx.column) == 1
    end

    test "does not count a task on another board that lists the same identifier", ctx do
      foreign = user_fixture() |> board_fixture() |> column_fixture() |> task_fixture()

      from(t in Task, where: t.id == ^foreign.id)
      |> Kanban.Repo.update_all(set: [dependencies: [ctx.target.identifier]])

      assert Columns.count_column_dependents(ctx.column) == 0
    end
  end

  describe "delete_column/2 with dependents in other columns (D456)" do
    setup :two_columns

    test "returns {:error, :has_dependents} and changes nothing", ctx do
      dependent = dependent_on!(ctx.other, [ctx.target])
      attach_telemetry([[:kanban, :column, :deleted]])
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")

      assert Columns.delete_column(ctx.column, ctx.user) == {:error, :has_dependents}

      positions = ctx.board |> Columns.list_columns() |> Enum.map(&{&1.id, &1.position})
      assert positions == [{ctx.column.id, 0}, {ctx.other.id, 1}]

      assert Kanban.Repo.get!(Task, ctx.target.id).column_id == ctx.column.id
      assert Kanban.Repo.get!(Task, dependent.id).dependencies == [ctx.target.identifier]
      refute_received {:telemetry_event, [:kanban, :column, :deleted], _, _}
      refute_received {Columns, :columns_changed, _board_id}
    end

    test "deletes a column whose only dependents are in it, archived or removed", ctx do
      dependent_on!(ctx.column, [ctx.target])
      ctx.other |> dependent_on!([ctx.target]) |> archive!()
      removed = dependent_on!(ctx.other, [ctx.target])
      assert Columns.delete_column(ctx.column, ctx.user) == {:error, :has_dependents}

      {:ok, _} = Tasks.update_task(removed, %{dependencies: []})

      assert {:ok, %Column{}} = Columns.delete_column(ctx.column, ctx.user)
      assert Kanban.Repo.get(Task, ctx.target.id) == nil
      assert [%Column{position: 0}] = Columns.list_columns(ctx.board)
    end

    test "deletes the dependent's column, and then its dependency's", ctx do
      dependent_on!(ctx.other, [ctx.target])

      assert {:ok, %Column{}} = Columns.delete_column(ctx.other, ctx.user)
      assert {:ok, %Column{}} = Columns.delete_column(ctx.column, ctx.user)
    end

    test "sees a dependency that lands while the board's column locks are taken", ctx do
      late = task_fixture(ctx.other)

      ColumnLockHelpers.on_column_lock(ctx.other.id, fn ->
        from(t in Task, where: t.id == ^late.id)
        |> Kanban.Repo.update_all(set: [dependencies: [ctx.target.identifier]])
      end)

      assert Columns.delete_column(ctx.column, ctx.user) == {:error, :has_dependents}
      assert Kanban.Repo.get!(Task, ctx.target.id).column_id == ctx.column.id
    end

    test "takes every column lock of the board, then the column's task rows", ctx do
      attach_lock_queries()

      assert {:ok, %Column{}} = Columns.delete_column(ctx.column, ctx.user)

      column_locks = [ctx.column.id, ctx.other.id] |> Enum.sort() |> Enum.map(&{:column, &1})
      row = [ctx.target.id, "work", ctx.target.identifier, nil]
      assert received_locks() == column_locks ++ [{:rows, [row]}]
    end

    defp received_locks do
      receive do
        {:lock_query, lock} -> [lock | received_locks()]
      after
        0 -> []
      end
    end

    # Sends `{:lock_query, lock}` for each column lock and each FOR UPDATE the
    # test process takes, in the order it takes them.
    defp attach_lock_queries do
      test_pid = self()
      handler_id = "lock-queries-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        handler_id,
        [:kanban, :repo, :query],
        fn _event, _measurements, metadata, _config ->
          if self() == test_pid, do: send_lock(metadata)
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler_id) end)
    end

    defp send_lock(%{query: "SELECT pg_advisory_xact_lock($1)", params: [column_id]}),
      do: send(self(), {:lock_query, {:column, column_id}})

    defp send_lock(%{query: query, result: {:ok, %{rows: rows}}}) do
      if String.ends_with?(query, "FOR UPDATE"), do: send(self(), {:lock_query, {:rows, rows}})
    end

    defp send_lock(_metadata), do: :ok
  end

  describe "D140: create_column/update_column owner authorization" do
    setup do
      owner = user_fixture()
      stranger = user_fixture()
      modify_user = user_fixture()
      board = board_fixture(owner)
      {:ok, _} = Kanban.Boards.add_user_to_board(board, modify_user, :modify, owner)
      column = column_fixture(board, %{name: "Guarded"})
      %{owner: owner, stranger: stranger, modify_user: modify_user, board: board, column: column}
    end

    test "create_column is rejected for a stranger", %{board: board, stranger: stranger} do
      assert {:error, :unauthorized} =
               Columns.create_column(board, %{name: "Sneaky"}, stranger)
    end

    test "create_column is rejected for a non-owner :modify collaborator", %{
      board: board,
      modify_user: modify_user
    } do
      assert {:error, :unauthorized} =
               Columns.create_column(board, %{name: "Sneaky"}, modify_user)
    end

    test "update_column is rejected for a stranger", %{column: column, stranger: stranger} do
      assert {:error, :unauthorized} =
               Columns.update_column(column, %{name: "Hacked"}, stranger)
    end

    test "update_column is rejected for a non-owner :modify collaborator", %{
      column: column,
      modify_user: modify_user
    } do
      assert {:error, :unauthorized} =
               Columns.update_column(column, %{name: "Hacked"}, modify_user)
    end

    test "both succeed for the board owner", %{board: board, column: column, owner: owner} do
      assert {:ok, %Column{}} = Columns.create_column(board, %{name: "Allowed"}, owner)
      assert {:ok, %Column{}} = Columns.update_column(column, %{name: "Renamed"}, owner)
    end
  end

  describe ":columns_changed broadcast" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{board.id}")
      %{user: user, board: board}
    end

    test "create, update, reorder and delete each broadcast the board id", %{
      user: user,
      board: board
    } do
      board_id = board.id

      {:ok, first} = Columns.create_column(board, %{name: "First"}, user)
      assert_receive {Columns, :columns_changed, ^board_id}

      {:ok, second} = Columns.create_column(board, %{name: "Second"}, user)
      assert_receive {Columns, :columns_changed, ^board_id}

      {:ok, _} = Columns.update_column(first, %{name: "Renamed"}, user)
      assert_receive {Columns, :columns_changed, ^board_id}

      :ok = Columns.reorder_columns(board, [second.id, first.id], user)
      assert_receive {Columns, :columns_changed, ^board_id}

      {:ok, _} = Columns.delete_column(second, user)
      assert_receive {Columns, :columns_changed, ^board_id}
    end

    test "a refused or invalid write broadcasts nothing", %{user: user, board: board} do
      column = column_fixture(board)
      flush_columns_changed()
      outsider = user_fixture()

      assert {:error, :unauthorized} = Columns.create_column(board, %{name: "X"}, outsider)
      assert {:error, :unauthorized} = Columns.update_column(column, %{name: "Y"}, outsider)
      assert {:error, %Ecto.Changeset{}} = Columns.update_column(column, %{name: nil}, user)

      refute_receive {Columns, :columns_changed, _}, 50
    end

    defp flush_columns_changed do
      receive do
        {Columns, :columns_changed, _} -> flush_columns_changed()
      after
        0 -> :ok
      end
    end
  end

  describe "reorder_columns/3" do
    test "reorders columns based on list of IDs" do
      user = user_fixture()
      board = board_fixture(user)

      column1 = column_fixture(board, %{name: "First"})
      column2 = column_fixture(board, %{name: "Second"})
      column3 = column_fixture(board, %{name: "Third"})

      # Reorder: Third, First, Second
      Columns.reorder_columns(board, [column3.id, column1.id, column2.id], user)

      columns = Columns.list_columns(board)

      assert Enum.at(columns, 0).id == column3.id
      assert Enum.at(columns, 0).position == 0
      assert Enum.at(columns, 1).id == column1.id
      assert Enum.at(columns, 1).position == 1
      assert Enum.at(columns, 2).id == column2.id
      assert Enum.at(columns, 2).position == 2
    end

    test "handles partial reordering" do
      user = user_fixture()
      board = board_fixture(user)

      column1 = column_fixture(board)
      column2 = column_fixture(board)

      # Swap them
      Columns.reorder_columns(board, [column2.id, column1.id], user)

      columns = Columns.list_columns(board)

      assert Enum.at(columns, 0).id == column2.id
      assert Enum.at(columns, 1).id == column1.id
    end
  end

  describe "column telemetry" do
    @created [:kanban, :column, :created]
    @updated [:kanban, :column, :updated]
    @deleted [:kanban, :column, :deleted]
    @reordered [:kanban, :column, :reordered]
    @column_events [@created, @updated, @deleted, @reordered]

    test "create_column emits column.created" do
      owner = user_fixture()
      board = board_fixture(owner)
      attach_telemetry(@column_events)

      assert {:ok, column} = Columns.create_column(board, %{name: "Private name"}, owner)

      assert_received {:telemetry_event, @created, %{count: 1}, metadata}
      assert metadata == %{board_id: board.id, column_id: column.id, actor_user_id: owner.id}
    end

    test "an invalid or refused create emits nothing" do
      owner = user_fixture()
      stranger = user_fixture()
      board = board_fixture(owner)
      attach_telemetry(@column_events)

      assert {:error, %Ecto.Changeset{}} = Columns.create_column(board, %{name: nil}, owner)
      assert {:error, :unauthorized} = Columns.create_column(board, %{name: "X"}, stranger)
      refute_received {:telemetry_event, _, _, _}
    end

    test "update_column emits the changed field names and no values" do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)
      attach_telemetry(@column_events)

      assert {:ok, _} = Columns.update_column(column, %{name: "Secret rename"}, owner)

      assert_received {:telemetry_event, @updated, %{count: 1}, metadata}

      assert metadata == %{
               board_id: board.id,
               column_id: column.id,
               actor_user_id: owner.id,
               fields: [:name]
             }

      refute inspect(metadata) =~ "Secret rename"
    end

    test "a no-op column update emits nothing" do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)
      attach_telemetry(@column_events)

      assert {:ok, _} = Columns.update_column(column, %{name: column.name}, owner)
      refute_received {:telemetry_event, _, _, _}
    end

    test "invalid column update emits nothing" do
      owner = user_fixture()
      stranger = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)
      attach_telemetry(@column_events)

      assert {:error, %Ecto.Changeset{}} = Columns.update_column(column, %{name: nil}, owner)
      assert {:error, :unauthorized} = Columns.update_column(column, %{name: "X"}, stranger)
      refute_received {:telemetry_event, _, _, _}
    end

    test "delete_column emits column.deleted with the acting user" do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)
      attach_telemetry(@column_events)

      assert {:ok, _} = Columns.delete_column(column, owner)

      assert_received {:telemetry_event, @deleted, %{count: 1}, metadata}
      assert metadata == %{board_id: board.id, column_id: column.id, actor_user_id: owner.id}
      assert Columns.list_columns(board) == []
    end

    test "deleting a column that still holds tasks emits column.deleted" do
      owner = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)
      task_fixture(column)
      attach_telemetry(@column_events)

      assert {:ok, _} = Columns.delete_column(column, owner)

      assert_received {:telemetry_event, @deleted, %{count: 1},
                       %{column_id: column_id, actor_user_id: actor_id}}

      assert column_id == column.id
      assert actor_id == owner.id
      refute_received {:telemetry_event, @deleted, _, _}
    end

    test "reorder_columns emits column.reordered with the column count and the acting user" do
      owner = user_fixture()
      board = board_fixture(owner)
      [c1, c2, c3] = for _ <- 1..3, do: column_fixture(board)
      attach_telemetry(@column_events)

      assert :ok = Columns.reorder_columns(board, [c3.id, c1.id, c2.id], owner)

      assert_received {:telemetry_event, @reordered, %{count: 1, column_count: 3}, metadata}
      assert metadata == %{board_id: board.id, actor_user_id: owner.id}
    end

    test "reorder_columns with a partial or empty id list still emits the supplied count and the actor" do
      owner = user_fixture()
      board = board_fixture(owner)
      [_c1, c2] = for _ <- 1..2, do: column_fixture(board)
      expected = %{board_id: board.id, actor_user_id: owner.id}
      attach_telemetry(@column_events)

      assert :ok = Columns.reorder_columns(board, [c2.id], owner)
      assert_received {:telemetry_event, @reordered, %{count: 1, column_count: 1}, ^expected}

      assert :ok = Columns.reorder_columns(board, [], owner)
      assert_received {:telemetry_event, @reordered, %{count: 1, column_count: 0}, ^expected}
    end

    test "the actor-less delete_column/1 and reorder_columns/2 no longer exist" do
      Code.ensure_loaded!(Columns)

      assert function_exported?(Columns, :delete_column, 2)
      assert function_exported?(Columns, :reorder_columns, 3)
      refute function_exported?(Columns, :delete_column, 1)
      refute function_exported?(Columns, :reorder_columns, 2)
    end

    test "creating an AI board emits column.created for each default column" do
      owner = user_fixture()
      attach_telemetry(@created)

      {:ok, board} = Kanban.Boards.create_ai_optimized_board(owner, %{name: "AI board"})

      for column <- board.columns do
        column_id = column.id
        assert_received {:telemetry_event, @created, %{count: 1}, %{column_id: ^column_id}}
      end

      assert length(board.columns) == 5
    end
  end
end
