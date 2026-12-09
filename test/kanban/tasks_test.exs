defmodule Kanban.TasksTest do
  use Kanban.DataCase

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Tasks
  alias Kanban.Tasks.Task

  defp set_completed!(task, completed_at) do
    Kanban.Tasks.Task
    |> where([t], t.id == ^task.id)
    |> Kanban.Repo.update_all(set: [status: :completed, completed_at: completed_at])

    Kanban.Tasks.get_task!(task.id)
  end

  defp archive_at!(task, position) do
    Kanban.Tasks.Task
    |> where([t], t.id == ^task.id)
    |> Kanban.Repo.update_all(
      set: [
        archived_at: DateTime.utc_now() |> DateTime.truncate(:second),
        archive_reason: :completed,
        position: position
      ]
    )

    Kanban.Tasks.get_task!(task.id)
  end

  defp days_ago(days) do
    DateTime.utc_now()
    |> DateTime.truncate(:second)
    |> DateTime.add(-days * 86_400, :second)
  end

  defp set_after_goal_pending!(task) do
    Kanban.Tasks.Task
    |> where([t], t.id == ^task.id)
    |> Kanban.Repo.update_all(set: [after_goal_status: :pending])

    Kanban.Tasks.get_task!(task.id)
  end

  describe "list_tasks/1" do
    test "returns all tasks for a column ordered by position" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      task1 = task_fixture(column, %{title: "First"})
      task2 = task_fixture(column, %{title: "Second"})
      task3 = task_fixture(column, %{title: "Third"})

      tasks = Tasks.list_tasks(column)

      assert length(tasks) == 3
      assert Enum.map(tasks, & &1.id) == [task1.id, task2.id, task3.id]
      assert Enum.map(tasks, & &1.position) == [0, 1, 2]
    end

    test "returns empty list when column has no tasks" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      assert Tasks.list_tasks(column) == []
    end

    test "only returns tasks for the specified column" do
      user = user_fixture()
      board = board_fixture(user)
      column1 = column_fixture(board)
      column2 = column_fixture(board)

      task_fixture(column1)
      task_fixture(column2)

      assert length(Tasks.list_tasks(column1)) == 1
      assert length(Tasks.list_tasks(column2)) == 1
    end

    test "excludes archived tasks by default" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      task1 = task_fixture(column, %{title: "Active Task"})
      task2 = task_fixture(column, %{title: "To Be Archived"})

      {:ok, _archived} = Tasks.archive_task(task2)

      tasks = Tasks.list_tasks(column)

      assert length(tasks) == 1
      assert hd(tasks).id == task1.id
    end

    test "includes archived tasks when option is set" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      task1 = task_fixture(column, %{title: "Active Task"})
      task2 = task_fixture(column, %{title: "Archived Task"})

      {:ok, _archived} = Tasks.archive_task(task2)

      tasks = Tasks.list_tasks(column, include_archived: true)

      assert length(tasks) == 2
      assert Enum.map(tasks, & &1.id) |> Enum.sort() == [task1.id, task2.id] |> Enum.sort()
    end
  end

  describe "labels preload on board task lists (W2234)" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      scope = Kanban.Accounts.Scope.for_user(user)
      label = Kanban.LabelsFixtures.label_fixture(board, %{name: "Frontend"})
      labelled = task_fixture(column, %{title: "Labelled"})
      plain = task_fixture(column, %{title: "Plain"})
      {:ok, _} = Kanban.Labels.set_task_labels(scope, labelled, [label.id])

      %{
        board: board,
        column: column,
        scope: scope,
        label: label,
        labelled: labelled,
        plain: plain
      }
    end

    defp labels_by_title(tasks) do
      Map.new(tasks, fn t -> {t.title, Enum.map(t.labels, & &1.id)} end)
    end

    test "list_tasks/2 preloads each task's labels", ctx do
      tasks = Tasks.list_tasks(ctx.column)

      assert Enum.all?(tasks, &Ecto.assoc_loaded?(&1.labels))
      assert labels_by_title(tasks) == %{"Labelled" => [ctx.label.id], "Plain" => []}
    end

    test "list_tasks_by_columns/2 preloads each task's labels", ctx do
      tasks = [ctx.column] |> Tasks.list_tasks_by_columns() |> Map.fetch!(ctx.column.id)

      assert Enum.all?(tasks, &Ecto.assoc_loaded?(&1.labels))
      assert labels_by_title(tasks) == %{"Labelled" => [ctx.label.id], "Plain" => []}
    end

    test "a filtered list_tasks_by_columns/2 also preloads labels", ctx do
      filters = %Kanban.Tasks.BoardFilters{label_id: ctx.label.id}

      grouped = Tasks.list_tasks_by_columns([ctx.column], filters: filters)
      assert [task] = Map.fetch!(grouped, ctx.column.id)

      assert task.id == ctx.labelled.id
      assert Enum.map(task.labels, & &1.id) == [ctx.label.id]
    end

    test "the number of queries does not grow with the number of labelled cards", ctx do
      count_one = count_queries(fn -> Tasks.list_tasks_by_columns([ctx.column]) end)

      for i <- 1..5 do
        task = task_fixture(ctx.column, %{title: "More #{i}"})
        {:ok, _} = Kanban.Labels.set_task_labels(ctx.scope, task, [ctx.label.id])
      end

      assert count_queries(fn -> Tasks.list_tasks_by_columns([ctx.column]) end) == count_one
    end

    defp count_queries(fun) do
      test_pid = self()
      handler_id = "w2234-query-count-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        handler_id,
        [:kanban, :repo, :query],
        fn _event, _measurements, _metadata, _config ->
          if self() == test_pid, do: send(test_pid, :repo_query)
        end,
        nil
      )

      try do
        fun.()
      after
        :telemetry.detach(handler_id)
      end

      drain_queries(0)
    end

    defp drain_queries(n) do
      receive do
        :repo_query -> drain_queries(n + 1)
      after
        0 -> n
      end
    end
  end

  describe "list_tasks_by_columns/2" do
    test "returns empty map for empty column list" do
      assert Tasks.list_tasks_by_columns([]) == %{}
    end

    test "groups tasks by column_id from a single Repo call" do
      user = user_fixture()
      board = board_fixture(user)
      column1 = column_fixture(board)
      column2 = column_fixture(board)
      column3 = column_fixture(board)

      t1a = task_fixture(column1, %{title: "1A"})
      t1b = task_fixture(column1, %{title: "1B"})
      t2a = task_fixture(column2, %{title: "2A"})
      # column3 intentionally has no tasks

      grouped = Tasks.list_tasks_by_columns([column1, column2, column3])

      assert Map.keys(grouped) |> Enum.sort() == [column1.id, column2.id]
      assert Enum.map(grouped[column1.id], & &1.id) == [t1a.id, t1b.id]
      assert Enum.map(grouped[column2.id], & &1.id) == [t2a.id]
      refute Map.has_key?(grouped, column3.id)
    end

    test "orders tasks by position ascending within each column bucket" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      task_fixture(column, %{title: "first"})
      task_fixture(column, %{title: "second"})
      task_fixture(column, %{title: "third"})

      grouped = Tasks.list_tasks_by_columns([column])

      positions = Enum.map(grouped[column.id], & &1.position)
      assert positions == [0, 1, 2]
    end

    test "excludes archived tasks by default" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      active = task_fixture(column, %{title: "Active"})
      stale = task_fixture(column, %{title: "To archive"})

      {:ok, _} = Tasks.archive_task(stale)

      grouped = Tasks.list_tasks_by_columns([column])

      assert length(grouped[column.id]) == 1
      assert hd(grouped[column.id]).id == active.id
    end

    test "includes archived tasks when include_archived: true" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      t1 = task_fixture(column, %{title: "Active"})
      t2 = task_fixture(column, %{title: "Archived"})

      {:ok, _} = Tasks.archive_task(t2)

      grouped = Tasks.list_tasks_by_columns([column], include_archived: true)

      assert length(grouped[column.id]) == 2
      ids = Enum.map(grouped[column.id], & &1.id) |> Enum.sort()
      assert ids == Enum.sort([t1.id, t2.id])
    end

    test "preloads :assigned_to so callers do not trigger extra queries" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      task_fixture(column, %{title: "Solo", assigned_to_id: user.id})

      grouped = Tasks.list_tasks_by_columns([column])
      task = hd(grouped[column.id])

      # association resolved without raising — NotLoaded would raise on access
      assert task.assigned_to.id == user.id
    end

    test "matches single-column list_tasks/1 result set" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      task_fixture(column, %{title: "A"})
      task_fixture(column, %{title: "B"})

      list = Tasks.list_tasks(column)
      grouped = Tasks.list_tasks_by_columns([column])

      assert Enum.map(list, & &1.id) == Enum.map(grouped[column.id], & &1.id)
    end
  end

  describe "list_board_tasks_page/3" do
    defp page_set!(task, fields) do
      Kanban.Tasks.Task
      |> where([t], t.id == ^task.id)
      |> Kanban.Repo.update_all(set: fields)

      Kanban.Tasks.get_task!(task.id)
    end

    defp page_board do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      %{user: user, board: board, column: column}
    end

    defp ids({tasks, _next}), do: Enum.map(tasks, & &1.id)

    test "returns {[], nil} for an empty board" do
      %{board: board} = page_board()

      assert Tasks.list_board_tasks_page(board.id, %{}, limit: 10) == {[], nil}
    end

    test "pages in id order with next_id set to the last id until the final page" do
      %{board: board, column: column} = page_board()
      other_column = column_fixture(board)

      # Created across two columns so id order differs from column/position order.
      tasks = [
        task_fixture(column),
        task_fixture(other_column),
        task_fixture(column),
        task_fixture(other_column),
        task_fixture(column)
      ]

      all_ids = tasks |> Enum.map(& &1.id) |> Enum.sort()

      {page1, next1} = Tasks.list_board_tasks_page(board.id, %{}, limit: 2)
      assert Enum.map(page1, & &1.id) == Enum.take(all_ids, 2)
      assert next1 == Enum.at(all_ids, 1)

      {page2, next2} = Tasks.list_board_tasks_page(board.id, %{}, limit: 2, after_id: next1)
      assert Enum.map(page2, & &1.id) == Enum.slice(all_ids, 2, 2)
      assert next2 == Enum.at(all_ids, 3)

      {page3, next3} = Tasks.list_board_tasks_page(board.id, %{}, limit: 2, after_id: next2)
      assert Enum.map(page3, & &1.id) == [List.last(all_ids)]
      assert next3 == nil
    end

    test "an exactly-full last page reports no further page" do
      %{board: board, column: column} = page_board()
      task_fixture(column)
      task_fixture(column)

      assert {[_, _], nil} = Tasks.list_board_tasks_page(board.id, %{}, limit: 2)
    end

    test "preloads assigned_to" do
      %{board: board, column: column, user: user} = page_board()
      task = column |> task_fixture() |> page_set!(assigned_to_id: user.id)

      {[row], nil} = Tasks.list_board_tasks_page(board.id, %{}, limit: 5)
      assert row.id == task.id
      assert row.assigned_to.id == user.id
    end

    test "excludes archived tasks" do
      %{board: board, column: column} = page_board()
      kept = task_fixture(column)

      column
      |> task_fixture()
      |> page_set!(archived_at: DateTime.utc_now() |> DateTime.truncate(:second))

      assert ids(Tasks.list_board_tasks_page(board.id, %{}, limit: 10)) == [kept.id]
    end

    test "never returns another board's tasks, even from that board's cursor" do
      %{board: board, column: column} = page_board()
      %{board: other_board, column: other_column} = page_board()

      mine = task_fixture(column)
      theirs = task_fixture(other_column)

      assert ids(Tasks.list_board_tasks_page(board.id, %{}, limit: 10)) == [mine.id]

      # A cursor below the other board's task id still cannot reach it.
      assert {[], nil} =
               Tasks.list_board_tasks_page(board.id, %{}, limit: 10, after_id: mine.id)

      assert ids(Tasks.list_board_tasks_page(other_board.id, %{}, limit: 10)) == [theirs.id]
    end

    test "a cursor whose task was deleted still advances" do
      %{board: board, column: column} = page_board()
      first = task_fixture(column)
      second = task_fixture(column)
      third = task_fixture(column)

      {page, next} = Tasks.list_board_tasks_page(board.id, %{}, limit: 2)
      assert Enum.map(page, & &1.id) == [first.id, second.id]
      assert next == second.id

      second.id |> Tasks.get_task!() |> Kanban.Repo.delete!()

      assert ids(Tasks.list_board_tasks_page(board.id, %{}, limit: 2, after_id: next)) == [
               third.id
             ]
    end

    test "filters by status, type, priority and assigned_to_id, alone and combined" do
      %{board: board, column: column, user: user} = page_board()

      open_work = task_fixture(column, %{type: :work, priority: :high})

      blocked_defect =
        column
        |> task_fixture(%{type: :defect, priority: :high})
        |> page_set!(status: :blocked, assigned_to_id: user.id)

      low_work = column |> task_fixture(%{type: :work, priority: :low})

      page = fn filters -> ids(Tasks.list_board_tasks_page(board.id, filters, limit: 10)) end

      assert page.(%{status: :blocked}) == [blocked_defect.id]
      assert page.(%{type: :work}) == [open_work.id, low_work.id]
      assert page.(%{priority: :high}) == [open_work.id, blocked_defect.id]
      assert page.(%{assigned_to_id: user.id}) == [blocked_defect.id]
      assert page.(%{type: :work, priority: :high}) == [open_work.id]
      assert page.(%{status: :open, priority: :low}) == [low_work.id]
      assert page.(%{status: :completed}) == []
    end

    test "column_id combines with the other filters" do
      %{board: board, column: column} = page_board()
      other_column = column_fixture(board)

      here = task_fixture(column, %{priority: :high})
      _elsewhere = task_fixture(other_column, %{priority: :high})
      _low_here = task_fixture(column, %{priority: :low})

      assert ids(
               Tasks.list_board_tasks_page(
                 board.id,
                 %{column_id: column.id, priority: :high},
                 limit: 10
               )
             ) == [here.id]
    end

    test "updated_since is inclusive and excludes older tasks" do
      %{board: board, column: column} = page_board()
      old = column |> task_fixture() |> page_set!(updated_at: ~N[2020-01-01 00:00:00])
      edge = column |> task_fixture() |> page_set!(updated_at: ~N[2025-06-01 12:00:00])
      fresh = task_fixture(column)

      page = fn since ->
        ids(Tasks.list_board_tasks_page(board.id, %{updated_since: since}, limit: 10))
      end

      assert page.(~N[2025-06-01 12:00:00]) == [edge.id, fresh.id]
      refute old.id in page.(~N[2021-01-01 00:00:00])
      assert page.(~N[2999-01-01 00:00:00]) == []
    end

    # D357: reorders and promotions write with update_all; they must still
    # reach an incremental pass.
    test "an updated_since pass includes tasks rewritten by reorder_tasks and by goal promotion" do
      %{board: board, column: column} = page_board()
      old = ~N[2020-01-01 00:00:00]
      [a, b, c] = for _ <- 1..3, do: column |> task_fixture() |> page_set!(updated_at: old)

      backlog = column_fixture(board, %{name: "Backlog"})
      _ready = column_fixture(board, %{name: "Ready"})
      goal = backlog |> task_fixture(%{type: :goal, title: "Goal"}) |> page_set!(updated_at: old)

      child =
        backlog
        |> task_fixture(%{parent_id: goal.id, title: "Child"})
        |> page_set!(updated_at: old)

      pass = fn ->
        board.id
        |> Tasks.list_board_tasks_page(%{updated_since: ~N[2021-01-01 00:00:00]}, limit: 10)
        |> ids()
        |> Enum.sort()
      end

      assert pass.() == []

      assert :ok = Tasks.reorder_tasks(column, [c.id, a.id, b.id])
      assert {:ok, 2} = Tasks.promote_goal_to_ready(goal, board.id)

      assert pass.() == Enum.sort([a.id, b.id, c.id, goal.id, child.id])
    end

    test "parent returns only the children of this board's goal with that identifier" do
      %{board: board, column: column} = page_board()
      %{column: other_column} = page_board()

      goal = task_fixture(column, %{type: :goal, title: "Goal"})
      other_goal = task_fixture(other_column, %{type: :goal, title: "Other goal"})

      # Both boards number their first goal the same, which is what makes the
      # board-scoped resolution load-bearing.
      assert goal.identifier == other_goal.identifier

      child = column |> task_fixture() |> page_set!(parent_id: goal.id)
      _unrelated = task_fixture(column)
      _other_child = other_column |> task_fixture() |> page_set!(parent_id: other_goal.id)

      assert ids(Tasks.list_board_tasks_page(board.id, %{parent: goal.identifier}, limit: 10)) ==
               [child.id]
    end

    test "parent resolves the identifier against this board's goals only" do
      %{board: board, column: column} = page_board()
      %{column: other_column} = page_board()

      other_goal = task_fixture(other_column, %{type: :goal, title: "Other goal"})

      # A row on this board pointing at the other board's goal (not reachable
      # through the API, forced here) must not match that board's identifier.
      _stray = column |> task_fixture() |> page_set!(parent_id: other_goal.id)

      assert {[], nil} =
               Tasks.list_board_tasks_page(board.id, %{parent: other_goal.identifier}, limit: 10)
    end

    test "parent naming a non-goal or unknown identifier returns an empty page" do
      %{board: board, column: column} = page_board()
      work = task_fixture(column)
      _child_of_work = column |> task_fixture() |> page_set!(parent_id: work.id)

      assert {[], nil} =
               Tasks.list_board_tasks_page(board.id, %{parent: work.identifier}, limit: 10)

      assert {[], nil} = Tasks.list_board_tasks_page(board.id, %{parent: "G999999"}, limit: 10)
    end
  end

  describe "list_archived_tasks/1" do
    test "returns only archived tasks" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      task1 = task_fixture(column, %{title: "Active"})
      task2 = task_fixture(column, %{title: "Archived 1"})
      task3 = task_fixture(column, %{title: "Archived 2"})

      {:ok, _} = Tasks.archive_task(task2)
      {:ok, _} = Tasks.archive_task(task3)

      archived = Tasks.list_archived_tasks(column)

      assert length(archived) == 2
      assert Enum.all?(archived, fn t -> t.archived_at != nil end)
      refute Enum.any?(archived, fn t -> t.id == task1.id end)
    end

    test "returns archived tasks sorted by archived_at descending" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      task1 = task_fixture(column, %{title: "First"})
      task2 = task_fixture(column, %{title: "Second"})

      {:ok, first_archived} = Tasks.archive_task(task1)
      Process.sleep(1000)
      {:ok, second_archived} = Tasks.archive_task(task2)

      archived = Tasks.list_archived_tasks(column)

      assert length(archived) == 2
      assert hd(archived).id == second_archived.id
      assert DateTime.compare(hd(archived).archived_at, first_archived.archived_at) == :gt
    end

    test "returns empty list when no archived tasks" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      _task = task_fixture(column)

      assert Tasks.list_archived_tasks(column) == []
    end
  end

  describe "get_task!/1" do
    test "returns the task with given id" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      assert Tasks.get_task!(task.id).id == task.id
    end

    test "raises error when task does not exist" do
      assert_raise Ecto.NoResultsError, fn ->
        Tasks.get_task!(999_999)
      end
    end
  end

  describe "get_task_with_history!/1" do
    test "returns the task with preloaded task histories" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      result = Tasks.get_task_with_history!(task.id)

      assert result.id == task.id
      assert Ecto.assoc_loaded?(result.task_histories)
      refute Enum.empty?(result.task_histories)
      # Should have creation history
      assert Enum.any?(result.task_histories, fn h -> h.type == :creation end)
    end

    test "returns task histories in descending order by inserted_at" do
      user = user_fixture()
      board = board_fixture(user)
      column1 = column_fixture(board, %{name: "To Do"})
      column2 = column_fixture(board, %{name: "In Progress"})
      task = task_fixture(column1)

      # Move task to create another history entry
      {:ok, _moved_task} = Tasks.move_task(task, column2, 0)

      result = Tasks.get_task_with_history!(task.id)

      assert length(result.task_histories) >= 2
      # Most recent history should be first
      timestamps = Enum.map(result.task_histories, & &1.inserted_at)
      assert timestamps == Enum.sort(timestamps, {:desc, NaiveDateTime})
    end

    test "raises error when task does not exist" do
      assert_raise Ecto.NoResultsError, fn ->
        Tasks.get_task_with_history!(999_999)
      end
    end
  end

  describe "create_task/2" do
    test "creates a task with valid attributes" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      assert {:ok, %Task{} = task} =
               Tasks.create_task(column, %{title: "New Task"})

      assert task.title == "New Task"
      assert task.position == 0
      assert task.column_id == column.id
    end

    test "creates tasks with sequential positions" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, task1} = Tasks.create_task(column, %{title: "First"})
      {:ok, task2} = Tasks.create_task(column, %{title: "Second"})
      {:ok, task3} = Tasks.create_task(column, %{title: "Third"})

      assert task1.position == 0
      assert task2.position == 1
      assert task3.position == 2
    end

    test "creates a task with description" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      assert {:ok, %Task{} = task} =
               Tasks.create_task(column, %{
                 title: "Task with description",
                 description: "This is a detailed description"
               })

      assert task.description == "This is a detailed description"
    end

    test "returns error when title is missing" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      assert {:error, %Ecto.Changeset{}} = Tasks.create_task(column, %{})
    end

    test "allows unlimited tasks when wip_limit is 0" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{wip_limit: 0})

      # Create 10 tasks with no limit
      Enum.each(1..10, fn i ->
        assert {:ok, _task} = Tasks.create_task(column, %{title: "Task #{i}"})
      end)

      assert length(Tasks.list_tasks(column)) == 10
    end

    test "enforces wip_limit when creating tasks" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{wip_limit: 2})

      # Create 2 tasks (at limit)
      {:ok, _task1} = Tasks.create_task(column, %{title: "First"})
      {:ok, _task2} = Tasks.create_task(column, %{title: "Second"})

      # Try to create a third task (should fail)
      assert {:error, :wip_limit_reached} =
               Tasks.create_task(column, %{title: "Third"})

      assert length(Tasks.list_tasks(column)) == 2
    end

    test "can add task when under wip_limit" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{wip_limit: 3})

      {:ok, _task1} = Tasks.create_task(column, %{title: "First"})
      {:ok, _task2} = Tasks.create_task(column, %{title: "Second"})

      # Should still be able to add one more
      assert {:ok, _task3} = Tasks.create_task(column, %{title: "Third"})

      assert length(Tasks.list_tasks(column)) == 3
    end

    test "inherits goal's assigned_to_id when child is added under an assigned goal" do
      alice = user_fixture()
      board = board_fixture(alice)
      column = column_fixture(board)

      goal =
        task_fixture(column, %{
          title: "Assigned Goal",
          type: :goal,
          assigned_to_id: alice.id
        })

      assert {:ok, child} =
               Tasks.create_task(column, %{title: "New Child", parent_id: goal.id})

      assert child.assigned_to_id == alice.id
    end

    test "explicit assigned_to_id in attrs wins over inheritance" do
      alice = user_fixture()
      bob = user_fixture()
      board = board_fixture(alice)
      column = column_fixture(board)

      goal =
        task_fixture(column, %{
          title: "Assigned Goal",
          type: :goal,
          assigned_to_id: alice.id
        })

      assert {:ok, child} =
               Tasks.create_task(column, %{
                 title: "Explicit Bob",
                 parent_id: goal.id,
                 assigned_to_id: bob.id
               })

      assert child.assigned_to_id == bob.id
    end

    test "explicit nil assigned_to_id in attrs disables inheritance" do
      alice = user_fixture()
      board = board_fixture(alice)
      column = column_fixture(board)

      goal =
        task_fixture(column, %{
          title: "Assigned Goal",
          type: :goal,
          assigned_to_id: alice.id
        })

      assert {:ok, child} =
               Tasks.create_task(column, %{
                 title: "Explicit Nil",
                 parent_id: goal.id,
                 assigned_to_id: nil
               })

      assert is_nil(child.assigned_to_id)
    end

    test "no inheritance when the goal is unassigned" do
      alice = user_fixture()
      board = board_fixture(alice)
      column = column_fixture(board)

      goal = task_fixture(column, %{title: "Unassigned Goal", type: :goal})

      assert {:ok, child} =
               Tasks.create_task(column, %{title: "Lonely Child", parent_id: goal.id})

      assert is_nil(child.assigned_to_id)
    end

    test "no inheritance of a goal assignee who was disabled later (D385)" do
      alice = user_fixture()
      bob = user_fixture()
      board = board_fixture(alice)
      column = column_fixture(board)
      goal = task_fixture(column, %{title: "Goal", type: :goal, assigned_to_id: bob.id})

      bob
      |> Kanban.Accounts.User.disabled_changeset(DateTime.utc_now(:second))
      |> Kanban.Repo.update!()

      assert {:ok, child} = Tasks.create_task(column, %{title: "New Child", parent_id: goal.id})
      assert is_nil(child.assigned_to_id)
      assert Tasks.get_task!(goal.id).assigned_to_id == bob.id
    end

    test "no inheritance when the parent is not a goal (defensive)" do
      alice = user_fixture()
      board = board_fixture(alice)
      column = column_fixture(board)

      # A work-typed task can technically have an assigned_to_id but should
      # never propagate it to a child via this rule.
      parent_work =
        task_fixture(column, %{
          title: "Sibling work task",
          type: :work,
          assigned_to_id: alice.id
        })

      assert {:ok, child} =
               Tasks.create_task(column, %{title: "Child of work", parent_id: parent_work.id})

      assert is_nil(child.assigned_to_id)
    end

    test "no inheritance when no parent_id is set" do
      alice = user_fixture()
      board = board_fixture(alice)
      column = column_fixture(board)

      # Even though an assigned goal exists on this column, a sibling task
      # without parent_id must NOT pick up the goal's assignment.
      _goal =
        task_fixture(column, %{
          title: "Some Goal",
          type: :goal,
          assigned_to_id: alice.id
        })

      assert {:ok, sibling} = Tasks.create_task(column, %{title: "Standalone"})

      assert is_nil(sibling.assigned_to_id)
    end

    test "string-keyed attrs inherit correctly when assigned_to_id is absent" do
      alice = user_fixture()
      board = board_fixture(alice)
      column = column_fixture(board)

      goal =
        task_fixture(column, %{
          title: "Assigned Goal",
          type: :goal,
          assigned_to_id: alice.id
        })

      assert {:ok, child} =
               Tasks.create_task(column, %{
                 "title" => "Stringy Child",
                 "parent_id" => goal.id
               })

      assert child.assigned_to_id == alice.id
    end

    test "no inheritance when parent_id names a goal on another board (D153)" do
      alice = user_fixture()
      board = board_fixture(alice)
      column = column_fixture(board)

      other_board = board_fixture(alice)
      other_column = column_fixture(other_board)

      other_goal =
        task_fixture(other_column, %{
          title: "Other-board Goal",
          type: :goal,
          assigned_to_id: alice.id
        })

      # A parent_id pointing at a goal on a DIFFERENT board must not resolve —
      # the scoped lookup returns nil, so no assigned_to_id is inherited.
      assert {:ok, child} =
               Tasks.create_task(column, %{title: "Cross-board child", parent_id: other_goal.id})

      assert is_nil(child.assigned_to_id)
    end
  end

  describe "update_task/2" do
    test "updates the task with valid attributes" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column, %{title: "Old Title"})

      assert {:ok, %Task{} = updated_task} =
               Tasks.update_task(task, %{title: "New Title"})

      assert updated_task.title == "New Title"
      assert updated_task.id == task.id
    end

    test "updates task description" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column, %{description: "Old description"})

      assert {:ok, %Task{} = updated_task} =
               Tasks.update_task(task, %{description: "New description"})

      assert updated_task.description == "New description"
    end

    test "returns error with invalid attributes" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      assert {:error, %Ecto.Changeset{}} =
               Tasks.update_task(task, %{title: nil})
    end

    test "creates history record when priority changes" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column, %{priority: :medium})

      # Update task priority
      assert {:ok, %Task{} = updated_task} =
               Tasks.update_task(task, %{priority: :high})

      assert updated_task.priority == :high

      # Check that a history record was created
      task_with_history = Tasks.get_task_with_history!(updated_task.id)

      priority_changes =
        Enum.filter(task_with_history.task_histories, &(&1.type == :priority_change))

      assert length(priority_changes) == 1
      priority_change = hd(priority_changes)
      assert priority_change.from_priority == "medium"
      assert priority_change.to_priority == "high"
      assert priority_change.from_column == nil
      assert priority_change.to_column == nil
    end

    test "does not create history record when priority does not change" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column, %{priority: :medium})

      initial_history_count = length(Tasks.get_task_with_history!(task.id).task_histories)

      # Update task without changing priority
      assert {:ok, %Task{}} = Tasks.update_task(task, %{title: "New Title"})

      # Check that no new history record was created
      task_with_history = Tasks.get_task_with_history!(task.id)
      assert length(task_with_history.task_histories) == initial_history_count
    end

    test "creates multiple history records for multiple priority changes" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column, %{priority: :low})

      # First change: low -> medium
      assert {:ok, task} = Tasks.update_task(task, %{priority: :medium})

      # Second change: medium -> high
      assert {:ok, task} = Tasks.update_task(task, %{priority: :high})

      # Third change: high -> critical
      assert {:ok, task} = Tasks.update_task(task, %{priority: :critical})

      # Check that three priority change history records were created
      task_with_history = Tasks.get_task_with_history!(task.id)

      priority_changes =
        Enum.filter(task_with_history.task_histories, &(&1.type == :priority_change))

      assert length(priority_changes) == 3

      # Verify we have all the expected changes (order may vary in tests due to timing)
      priorities =
        Enum.map(priority_changes, fn change ->
          {change.from_priority, change.to_priority}
        end)

      assert {"low", "medium"} in priorities
      assert {"medium", "high"} in priorities
      assert {"high", "critical"} in priorities
    end

    test "creates history record when user is assigned" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)
      assigned_user = user_fixture()

      assert task.assigned_to_id == nil

      assert {:ok, updated_task} = Tasks.update_task(task, %{assigned_to_id: assigned_user.id})
      assert updated_task.assigned_to_id == assigned_user.id

      task_with_history = Tasks.get_task_with_history!(updated_task.id)

      assignment_histories =
        Enum.filter(task_with_history.task_histories, fn h -> h.type == :assignment end)

      assert length(assignment_histories) == 1
      history = List.first(assignment_histories)
      assert history.from_user_id == nil
      assert history.to_user_id == assigned_user.id
    end

    test "creates history record when user is unassigned" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      assigned_user = user_fixture()
      task = task_fixture(column, %{assigned_to_id: assigned_user.id})

      assert task.assigned_to_id == assigned_user.id

      assert {:ok, updated_task} = Tasks.update_task(task, %{assigned_to_id: nil})
      assert updated_task.assigned_to_id == nil

      task_with_history = Tasks.get_task_with_history!(updated_task.id)

      assignment_histories =
        Enum.filter(task_with_history.task_histories, fn h -> h.type == :assignment end)

      assert length(assignment_histories) == 1
      history = List.first(assignment_histories)
      assert history.from_user_id == assigned_user.id
      assert history.to_user_id == nil
    end

    test "creates history record when user is reassigned" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      user1 = user_fixture()
      user2 = user_fixture()
      task = task_fixture(column, %{assigned_to_id: user1.id})

      assert task.assigned_to_id == user1.id

      assert {:ok, updated_task} = Tasks.update_task(task, %{assigned_to_id: user2.id})
      assert updated_task.assigned_to_id == user2.id

      task_with_history = Tasks.get_task_with_history!(updated_task.id)

      assignment_histories =
        Enum.filter(task_with_history.task_histories, fn h -> h.type == :assignment end)

      assert length(assignment_histories) == 1
      history = List.first(assignment_histories)
      assert history.from_user_id == user1.id
      assert history.to_user_id == user2.id
    end

    test "does not create history record when assignment does not change" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      assigned_user = user_fixture()
      task = task_fixture(column, %{assigned_to_id: assigned_user.id})

      assert {:ok, _updated_task} = Tasks.update_task(task, %{title: "New Title"})

      task_with_history = Tasks.get_task_with_history!(task.id)

      assignment_histories =
        Enum.filter(task_with_history.task_histories, fn h -> h.type == :assignment end)

      assert Enum.empty?(assignment_histories)
    end

    test "creates multiple history records for multiple assignment changes" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      user1 = user_fixture()
      user2 = user_fixture()
      user3 = user_fixture()
      task = task_fixture(column)

      assert {:ok, task} = Tasks.update_task(task, %{assigned_to_id: user1.id})
      assert {:ok, task} = Tasks.update_task(task, %{assigned_to_id: user2.id})
      assert {:ok, task} = Tasks.update_task(task, %{assigned_to_id: user3.id})

      task_with_history = Tasks.get_task_with_history!(task.id)

      assignment_histories =
        Enum.filter(task_with_history.task_histories, fn h -> h.type == :assignment end)

      assert length(assignment_histories) == 3

      assignments =
        Enum.map(assignment_histories, fn change ->
          {change.from_user_id, change.to_user_id}
        end)

      assert {nil, user1.id} in assignments
      assert {user1.id, user2.id} in assignments
      assert {user2.id, user3.id} in assignments
    end
  end

  describe "ids beyond the Postgres bigint range" do
    @overflow "99999999999999999999"

    setup do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      %{column: column, task: task_fixture(column)}
    end

    test "create_task/2 refuses them with a changeset instead of raising", %{column: column} do
      for field <- ["parent_id", "assigned_to_id"] do
        attrs = %{"title" => "Overflow", "type" => "work", field => @overflow}

        assert {:error, %Ecto.Changeset{} = changeset} = Tasks.create_task(column, attrs)
        assert id_range_error?(changeset, field)
      end
    end

    test "update_task/2 refuses them with a changeset instead of raising", %{task: task} do
      for field <- ["parent_id", "assigned_to_id", "column_id", "duplicate_of_id"] do
        assert {:error, %Ecto.Changeset{} = changeset} =
                 Tasks.update_task(task, %{field => @overflow})

        assert id_range_error?(changeset, field)
      end

      assert Tasks.get_task!(task.id).parent_id == nil
    end

    defp id_range_error?(changeset, field) do
      changeset.errors
      |> Keyword.get_values(String.to_existing_atom(field))
      |> Enum.any?(&match?({"is not a valid id", _}, &1))
    end
  end

  describe "update_task/2 and disabled assignees (D385)" do
    setup do
      owner = user_fixture()
      member = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)
      {:ok, _} = Kanban.Boards.add_user_to_board(board, member, :modify, owner)

      %{owner: owner, member: member, column: column, task: task_fixture(column)}
    end

    defp disable!(user) do
      user
      |> Kanban.Accounts.User.disabled_changeset(DateTime.utc_now(:second))
      |> Kanban.Repo.update!()
    end

    test "update_task assigns an enabled board member", %{member: member, task: task} do
      assert {:ok, updated} = Tasks.update_task(task, %{assigned_to_id: member.id})
      assert updated.assigned_to_id == member.id
    end

    test "refuses a newly assigned disabled user, read from the database", %{
      member: member,
      task: task
    } do
      disable!(member)

      # `member` is the struct loaded before the disable; only its id reaches update_task.
      assert {:error, changeset} = Tasks.update_task(task, %{assigned_to_id: member.id})
      assert "does not have access to this board" in errors_on(changeset).assigned_to_id
      assert Tasks.get_task!(task.id).assigned_to_id == nil
    end

    test "unchanged disabled assignee does not block a save", %{member: member, task: task} do
      {:ok, task} = Tasks.update_task(task, %{assigned_to_id: member.id})
      disable!(member)

      assert {:ok, updated} =
               Tasks.update_task(task, %{assigned_to_id: member.id, title: "Renamed"})

      assert updated.title == "Renamed"
      assert updated.assigned_to_id == member.id
    end

    test "clearing a disabled assignee works", %{member: member, task: task} do
      {:ok, task} = Tasks.update_task(task, %{assigned_to_id: member.id})
      disable!(member)

      assert {:ok, updated} = Tasks.update_task(task, %{assigned_to_id: nil})
      assert updated.assigned_to_id == nil
    end

    test "assigning a goal to a disabled user is refused and cascades to no child", %{
      member: member,
      column: column
    } do
      goal = task_fixture(column, %{type: :goal})
      child = task_fixture(column, %{parent_id: goal.id})
      disable!(member)

      assert {:error, changeset} = Tasks.update_task(goal, %{assigned_to_id: member.id})
      assert errors_on(changeset).assigned_to_id != []
      assert Tasks.get_task!(goal.id).assigned_to_id == nil
      assert Tasks.get_task!(child.id).assigned_to_id == nil
    end
  end

  describe "update_task/2 goal assignment cascade" do
    setup do
      alice = user_fixture()
      bob = user_fixture()
      board = board_fixture(alice)
      column = column_fixture(board)

      goal = task_fixture(column, %{title: "Some Goal", type: :goal})

      child1 = task_fixture(column, %{title: "Child 1", parent_id: goal.id})
      child2 = task_fixture(column, %{title: "Child 2", parent_id: goal.id})
      child3 = task_fixture(column, %{title: "Child 3", parent_id: goal.id})

      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{board.id}")

      %{
        alice: alice,
        bob: bob,
        board: board,
        column: column,
        goal: goal,
        child1: child1,
        child2: child2,
        child3: child3
      }
    end

    test "assigning a goal cascades to every non-completed child", %{
      alice: alice,
      goal: goal,
      child1: child1,
      child2: child2,
      child3: child3
    } do
      assert {:ok, updated_goal} = Tasks.update_task(goal, %{assigned_to_id: alice.id})
      assert updated_goal.assigned_to_id == alice.id

      assert Kanban.Repo.get!(Kanban.Tasks.Task, child1.id).assigned_to_id == alice.id
      assert Kanban.Repo.get!(Kanban.Tasks.Task, child2.id).assigned_to_id == alice.id
      assert Kanban.Repo.get!(Kanban.Tasks.Task, child3.id).assigned_to_id == alice.id
    end

    test "cascade writes assignment_history for each affected child", %{
      alice: alice,
      goal: goal,
      child1: child1,
      child2: child2,
      child3: child3
    } do
      {:ok, _updated_goal} = Tasks.update_task(goal, %{assigned_to_id: alice.id})

      goal_history = Tasks.get_task_with_history!(goal.id).task_histories
      child1_history = Tasks.get_task_with_history!(child1.id).task_histories
      child2_history = Tasks.get_task_with_history!(child2.id).task_histories
      child3_history = Tasks.get_task_with_history!(child3.id).task_histories

      for histories <- [goal_history, child1_history, child2_history, child3_history] do
        assignment_histories = Enum.filter(histories, &(&1.type == :assignment))
        assert length(assignment_histories) == 1
        assert hd(assignment_histories).from_user_id == nil
        assert hd(assignment_histories).to_user_id == alice.id
      end
    end

    test "cascade broadcasts task_update events for the goal AND each child", %{
      alice: alice,
      goal: goal,
      child1: child1,
      child2: child2,
      child3: child3
    } do
      {:ok, _updated_goal} = Tasks.update_task(goal, %{assigned_to_id: alice.id})

      # Drain all broadcasts that arrived. Order is not guaranteed and the
      # goal's broadcast type may differ from the children's, so collect IDs
      # from any task_update / task_assigned style messages.
      broadcasted_ids = drain_task_broadcasts()

      assert goal.id in broadcasted_ids
      assert child1.id in broadcasted_ids
      assert child2.id in broadcasted_ids
      assert child3.id in broadcasted_ids
    end

    test "cascade does NOT touch completed children", %{
      alice: alice,
      goal: goal,
      child1: child1,
      child2: child2,
      child3: child3
    } do
      from(t in Kanban.Tasks.Task, where: t.id == ^child2.id)
      |> Kanban.Repo.update_all(set: [status: :completed])

      {:ok, _updated_goal} = Tasks.update_task(goal, %{assigned_to_id: alice.id})

      assert Kanban.Repo.get!(Kanban.Tasks.Task, child1.id).assigned_to_id == alice.id
      assert is_nil(Kanban.Repo.get!(Kanban.Tasks.Task, child2.id).assigned_to_id)
      assert Kanban.Repo.get!(Kanban.Tasks.Task, child3.id).assigned_to_id == alice.id

      child2_assignment_count =
        Tasks.get_task_with_history!(child2.id).task_histories
        |> Enum.count(&(&1.type == :assignment))

      assert child2_assignment_count == 0
    end

    test "cascade does NOT create spurious history when a child already matches", %{
      alice: alice,
      goal: goal,
      child1: child1,
      child2: child2,
      child3: child3
    } do
      {:ok, _} = Tasks.update_task(child2, %{assigned_to_id: alice.id})

      child2_history_before =
        Tasks.get_task_with_history!(child2.id).task_histories
        |> Enum.count(&(&1.type == :assignment))

      assert child2_history_before == 1

      {:ok, _updated_goal} = Tasks.update_task(goal, %{assigned_to_id: alice.id})

      child2_history_after =
        Tasks.get_task_with_history!(child2.id).task_histories
        |> Enum.count(&(&1.type == :assignment))

      assert child2_history_after == 1, "no new assignment row should be added"

      assert Kanban.Repo.get!(Kanban.Tasks.Task, child1.id).assigned_to_id == alice.id
      assert Kanban.Repo.get!(Kanban.Tasks.Task, child2.id).assigned_to_id == alice.id
      assert Kanban.Repo.get!(Kanban.Tasks.Task, child3.id).assigned_to_id == alice.id
    end

    test "updating a goal field OTHER than assigned_to_id does NOT cascade", %{
      goal: goal,
      child1: child1,
      child2: child2,
      child3: child3
    } do
      {:ok, _updated_goal} = Tasks.update_task(goal, %{title: "Renamed Goal"})

      assert is_nil(Kanban.Repo.get!(Kanban.Tasks.Task, child1.id).assigned_to_id)
      assert is_nil(Kanban.Repo.get!(Kanban.Tasks.Task, child2.id).assigned_to_id)
      assert is_nil(Kanban.Repo.get!(Kanban.Tasks.Task, child3.id).assigned_to_id)
    end

    test "assigning a non-goal task does NOT touch any other task", %{
      alice: alice,
      column: column
    } do
      sibling_a = task_fixture(column, %{title: "Sibling A"})
      sibling_b = task_fixture(column, %{title: "Sibling B"})

      {:ok, _updated} = Tasks.update_task(sibling_a, %{assigned_to_id: alice.id})

      assert Kanban.Repo.get!(Kanban.Tasks.Task, sibling_a.id).assigned_to_id == alice.id
      assert is_nil(Kanban.Repo.get!(Kanban.Tasks.Task, sibling_b.id).assigned_to_id)
    end

    test "unassigning a goal cascades nil to all assigned children", %{
      alice: alice,
      goal: goal,
      child1: child1,
      child2: child2,
      child3: child3
    } do
      {:ok, assigned_goal} = Tasks.update_task(goal, %{assigned_to_id: alice.id})

      assert Kanban.Repo.get!(Kanban.Tasks.Task, child1.id).assigned_to_id == alice.id
      assert Kanban.Repo.get!(Kanban.Tasks.Task, child2.id).assigned_to_id == alice.id
      assert Kanban.Repo.get!(Kanban.Tasks.Task, child3.id).assigned_to_id == alice.id

      {:ok, updated_goal} = Tasks.update_task(assigned_goal, %{assigned_to_id: nil})

      assert is_nil(updated_goal.assigned_to_id)
      assert is_nil(Kanban.Repo.get!(Kanban.Tasks.Task, child1.id).assigned_to_id)
      assert is_nil(Kanban.Repo.get!(Kanban.Tasks.Task, child2.id).assigned_to_id)
      assert is_nil(Kanban.Repo.get!(Kanban.Tasks.Task, child3.id).assigned_to_id)
    end

    test "goal with zero children: cascade is a no-op", %{
      alice: alice,
      column: column
    } do
      lonely_goal = task_fixture(column, %{title: "Lonely Goal", type: :goal})

      assert {:ok, updated} = Tasks.update_task(lonely_goal, %{assigned_to_id: alice.id})
      assert updated.assigned_to_id == alice.id
    end

    test "count_cascade_affected_children returns the size of the eligible set", %{
      alice: alice,
      goal: goal,
      child1: child1
    } do
      assert Tasks.count_cascade_affected_children(goal, alice.id) == 3

      # Pre-assigning one child to alice removes it from the eligible set.
      {:ok, _} = Tasks.update_task(child1, %{assigned_to_id: alice.id})
      assert Tasks.count_cascade_affected_children(goal, alice.id) == 2

      # Marking that already-assigned child completed leaves the count
      # unchanged (it was already excluded by the assignment match).
      from(t in Kanban.Tasks.Task, where: t.id == ^child1.id)
      |> Kanban.Repo.update_all(set: [status: :completed])

      assert Tasks.count_cascade_affected_children(goal, alice.id) == 2
    end

    test "count_cascade_affected_children returns 0 for non-goal tasks", %{
      alice: alice,
      column: column
    } do
      regular_task = task_fixture(column, %{title: "Just a work task"})
      assert Tasks.count_cascade_affected_children(regular_task, alice.id) == 0
    end

    test "cascade rolls back atomically when the Multi step fails", %{
      goal: goal,
      child1: child1,
      child2: child2,
      child3: child3
    } do
      # Assigning to a non-existent user id triggers the foreign-key
      # constraint on assigned_to_id, which surfaces as a changeset error
      # from inside the Multi. The goal update (Multi step :goal) fails,
      # the transaction rolls back, and no child mutations persist.
      assert {:error, %Ecto.Changeset{} = failed} =
               Tasks.update_task(goal, %{assigned_to_id: 2_000_000_000})

      assert %{assigned_to_id: ["does not exist"]} = errors_on(failed)

      # Children must still be in their original (unassigned) state.
      assert is_nil(Kanban.Repo.get!(Kanban.Tasks.Task, child1.id).assigned_to_id)
      assert is_nil(Kanban.Repo.get!(Kanban.Tasks.Task, child2.id).assigned_to_id)
      assert is_nil(Kanban.Repo.get!(Kanban.Tasks.Task, child3.id).assigned_to_id)

      # And the goal must still be unassigned.
      assert is_nil(Kanban.Repo.get!(Kanban.Tasks.Task, goal.id).assigned_to_id)
    end

    test "goal cascade also writes a priority_change history when priority changes", %{
      alice: alice,
      goal: goal
    } do
      assert {:ok, _updated} =
               Tasks.update_task(goal, %{assigned_to_id: alice.id, priority: :high})

      priority_histories =
        Tasks.get_task_with_history!(goal.id).task_histories
        |> Enum.filter(&(&1.type == :priority_change))

      assert length(priority_histories) == 1
    end

    test "goal cascade fires the status->completed side effect path", %{
      alice: alice,
      goal: goal
    } do
      # Combining assignment with status: :completed exercises the cascade
      # path's status-completed branch, which preloads the column and runs
      # Dependencies.unblock_dependent_tasks/2. The goal has no dependents
      # here, so the work is a no-op — but the side-effect code must run.
      assert {:ok, updated} =
               Tasks.update_task(goal, %{
                 assigned_to_id: alice.id,
                 status: :completed,
                 completed_at: DateTime.utc_now() |> DateTime.truncate(:second)
               })

      assert updated.status == :completed
    end

    test "goal cascade fires the dependencies-changed side effect path", %{
      alice: alice,
      column: column,
      goal: goal
    } do
      # Create a sibling so we have something to point to; combine
      # :assigned_to_id with :dependencies on the goal update to exercise
      # the cascade path's `Map.has_key?(changeset.changes, :dependencies)`
      # branch.
      sibling = task_fixture(column, %{title: "Sibling"})

      assert {:ok, updated} =
               Tasks.update_task(goal, %{
                 assigned_to_id: alice.id,
                 dependencies: [sibling.identifier]
               })

      assert updated.dependencies == [sibling.identifier]
    end

    defp drain_task_broadcasts do
      drain_task_broadcasts([])
    end

    defp drain_task_broadcasts(acc) do
      receive do
        {Kanban.Tasks, _event, %{id: id}} -> drain_task_broadcasts([id | acc])
        _other -> drain_task_broadcasts(acc)
      after
        50 -> Enum.uniq(acc)
      end
    end
  end

  describe "delete_task/2" do
    test "deletes the task" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      assert {:ok, %Task{}} = Tasks.delete_task(task, Kanban.AccountsFixtures.user_fixture())
      assert_raise Ecto.NoResultsError, fn -> Tasks.get_task!(task.id) end
    end

    test "reorders remaining tasks after deletion" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      task1 = task_fixture(column, %{title: "First"})
      task2 = task_fixture(column, %{title: "Second"})
      task3 = task_fixture(column, %{title: "Third"})

      # Delete the middle task
      {:ok, _deleted} = Tasks.delete_task(task2, Kanban.AccountsFixtures.user_fixture())

      # Refresh tasks from database
      remaining_tasks = Tasks.list_tasks(column)

      assert length(remaining_tasks) == 2
      assert Enum.at(remaining_tasks, 0).id == task1.id
      assert Enum.at(remaining_tasks, 0).position == 0
      assert Enum.at(remaining_tasks, 1).id == task3.id
      assert Enum.at(remaining_tasks, 1).position == 1
    end

    test "reorders when deleting first task" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      task1 = task_fixture(column, %{title: "First"})
      task2 = task_fixture(column, %{title: "Second"})
      task3 = task_fixture(column, %{title: "Third"})

      {:ok, _deleted} = Tasks.delete_task(task1, Kanban.AccountsFixtures.user_fixture())

      remaining_tasks = Tasks.list_tasks(column)

      assert length(remaining_tasks) == 2
      assert Enum.at(remaining_tasks, 0).id == task2.id
      assert Enum.at(remaining_tasks, 0).position == 0
      assert Enum.at(remaining_tasks, 1).id == task3.id
      assert Enum.at(remaining_tasks, 1).position == 1
    end

    test "does not affect other column's tasks" do
      user = user_fixture()
      board = board_fixture(user)
      column1 = column_fixture(board)
      column2 = column_fixture(board)

      task1 = task_fixture(column1)
      task2 = task_fixture(column2)

      {:ok, _deleted} = Tasks.delete_task(task1, Kanban.AccountsFixtures.user_fixture())

      # Column2's task should be unaffected
      assert Tasks.get_task!(task2.id).position == 0
    end
  end

  describe "move_task/3" do
    test "moves task to a different column" do
      user = user_fixture()
      board = board_fixture(user)
      column1 = column_fixture(board, %{name: "To Do"})
      column2 = column_fixture(board, %{name: "In Progress"})

      task = task_fixture(column1)

      assert {:ok, %Task{} = moved_task} = Tasks.move_task(task, column2, 0)

      assert moved_task.column_id == column2.id
      assert moved_task.position == 0
    end

    test "moves task to a different position in the same column" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      task1 = task_fixture(column, %{title: "First"})
      task2 = task_fixture(column, %{title: "Second"})
      task3 = task_fixture(column, %{title: "Third"})

      # Move task1 to position 2 (end)
      assert {:ok, %Task{} = moved_task} = Tasks.move_task(task1, column, 2)

      assert moved_task.position == 2

      # Verify new order
      tasks = Tasks.list_tasks(column)
      assert Enum.map(tasks, & &1.id) == [task2.id, task3.id, task1.id]
      assert Enum.map(tasks, & &1.position) == [0, 1, 2]
    end

    test "respects wip_limit when moving to different column" do
      user = user_fixture()
      board = board_fixture(user)
      column1 = column_fixture(board, %{name: "To Do"})
      column2 = column_fixture(board, %{name: "In Progress", wip_limit: 2})

      task = task_fixture(column1)

      # Fill column2 to its limit
      task_fixture(column2)
      task_fixture(column2)

      # Try to move task to full column
      assert {:error, :wip_limit_reached} = Tasks.move_task(task, column2, 0)

      # Task should still be in column1
      refreshed_task = Tasks.get_task!(task.id)
      assert refreshed_task.column_id == column1.id
    end

    test "allows move to column with wip_limit if not at capacity" do
      user = user_fixture()
      board = board_fixture(user)
      column1 = column_fixture(board, %{name: "To Do"})
      column2 = column_fixture(board, %{name: "In Progress", wip_limit: 3})

      task = task_fixture(column1)

      # Add one task to column2 (under limit)
      task_fixture(column2)

      # Should be able to move
      assert {:ok, moved_task} = Tasks.move_task(task, column2, 1)
      assert moved_task.column_id == column2.id
    end

    test "ignores wip_limit when moving within same column" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{wip_limit: 2})

      task1 = task_fixture(column)
      _task2 = task_fixture(column)

      # Should be able to reorder within same column even at limit
      assert {:ok, _moved_task} = Tasks.move_task(task1, column, 1)
    end

    test "reorders tasks in source column after move" do
      user = user_fixture()
      board = board_fixture(user)
      column1 = column_fixture(board)
      column2 = column_fixture(board)

      task1 = task_fixture(column1, %{title: "First"})
      task2 = task_fixture(column1, %{title: "Second"})
      task3 = task_fixture(column1, %{title: "Third"})

      # Move middle task to column2
      Tasks.move_task(task2, column2, 0)

      # Check column1 tasks are reordered
      column1_tasks = Tasks.list_tasks(column1)
      assert length(column1_tasks) == 2
      assert Enum.at(column1_tasks, 0).id == task1.id
      assert Enum.at(column1_tasks, 0).position == 0
      assert Enum.at(column1_tasks, 1).id == task3.id
      assert Enum.at(column1_tasks, 1).position == 1
    end
  end

  describe "reorder_tasks/2" do
    test "reorders tasks based on list of IDs" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      task1 = task_fixture(column, %{title: "First"})
      task2 = task_fixture(column, %{title: "Second"})
      task3 = task_fixture(column, %{title: "Third"})

      # Reorder: Third, First, Second
      Tasks.reorder_tasks(column, [task3.id, task1.id, task2.id])

      tasks = Tasks.list_tasks(column)

      assert Enum.at(tasks, 0).id == task3.id
      assert Enum.at(tasks, 0).position == 0
      assert Enum.at(tasks, 1).id == task1.id
      assert Enum.at(tasks, 1).position == 1
      assert Enum.at(tasks, 2).id == task2.id
      assert Enum.at(tasks, 2).position == 2
    end

    test "handles partial reordering" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      task1 = task_fixture(column)
      task2 = task_fixture(column)

      # Swap them
      Tasks.reorder_tasks(column, [task2.id, task1.id])

      tasks = Tasks.list_tasks(column)

      assert Enum.at(tasks, 0).id == task2.id
      assert Enum.at(tasks, 1).id == task1.id
    end

    test "does not violate unique constraint when archived tasks exist" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      task1 = task_fixture(column, %{title: "Active 1"})
      task2 = task_fixture(column, %{title: "To Archive"})
      task3 = task_fixture(column, %{title: "Active 2"})

      # Archive the middle task - it keeps its position in the DB
      {:ok, _archived} = Tasks.archive_task(task2)

      # Reorder the non-archived tasks (which is what the UI sends)
      # This should not crash with a unique constraint violation
      assert :ok = Tasks.reorder_tasks(column, [task3.id, task1.id])

      tasks = Tasks.list_tasks(column)
      assert Enum.at(tasks, 0).id == task3.id
      assert Enum.at(tasks, 0).position == 0
      assert Enum.at(tasks, 1).id == task1.id
      assert Enum.at(tasks, 1).position == 1
    end
  end

  describe "can_add_task?/1" do
    test "returns true when wip_limit is 0" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{wip_limit: 0})

      # Add several tasks
      Enum.each(1..5, fn i ->
        task_fixture(column, %{title: "Task #{i}"})
      end)

      # Should still allow more tasks
      assert Tasks.can_add_task?(column)
    end

    test "returns true when under wip_limit" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{wip_limit: 3})

      task_fixture(column)

      # 1 task, limit is 3
      assert Tasks.can_add_task?(column)
    end

    test "returns false when at wip_limit" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{wip_limit: 2})

      task_fixture(column)
      task_fixture(column)

      # At limit
      refute Tasks.can_add_task?(column)
    end

    test "returns false when over wip_limit" do
      user = user_fixture()
      board = board_fixture(user)
      # Create column with limit 1
      column = column_fixture(board, %{wip_limit: 1})

      # Add one task
      task_fixture(column)

      # Now manually update wip_limit to 0 to simulate over-limit scenario
      # (This could happen if limit is reduced after tasks are added)
      # For this test, we just verify the logic with the current state
      refute Tasks.can_add_task?(column)
    end

    test "returns true for empty column with wip_limit" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{wip_limit: 5})

      # Empty column with limit
      assert Tasks.can_add_task?(column)
    end
  end

  describe "create_task with string keys" do
    test "creates task with string keys in attributes" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      # Pass attrs with string keys (as from form params)
      assert {:ok, %Task{} = task} =
               Tasks.create_task(column, %{"title" => "Task with string key"})

      assert task.title == "Task with string key"
      assert task.position == 0
    end

    test "creates task with string keys for description" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      assert {:ok, %Task{} = task} =
               Tasks.create_task(column, %{
                 "title" => "Task",
                 "description" => "Description with string key"
               })

      assert task.description == "Description with string key"
    end
  end

  describe "move_task edge cases" do
    test "moves task between columns at middle position" do
      user = user_fixture()
      board = board_fixture(user)
      column1 = column_fixture(board)
      column2 = column_fixture(board)

      task_to_move = task_fixture(column1, %{title: "Moving task"})
      task1 = task_fixture(column2, %{title: "Task 1"})
      task2 = task_fixture(column2, %{title: "Task 2"})
      task3 = task_fixture(column2, %{title: "Task 3"})

      # Move task to position 2 (between task2 and task3)
      assert {:ok, moved_task} = Tasks.move_task(task_to_move, column2, 2)

      assert moved_task.position == 2

      # Verify task order in column2
      tasks = Tasks.list_tasks(column2)
      assert length(tasks) == 4
      assert Enum.at(tasks, 0).id == task1.id
      assert Enum.at(tasks, 1).id == task2.id
      assert Enum.at(tasks, 2).id == moved_task.id
      assert Enum.at(tasks, 3).id == task3.id
    end

    test "moves task to same position in same column (no-op)" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      task1 = task_fixture(column, %{title: "Task 1"})
      task2 = task_fixture(column, %{title: "Task 2"})
      task3 = task_fixture(column, %{title: "Task 3"})

      # Move task2 to position 1 (its current position)
      assert {:ok, moved_task} = Tasks.move_task(task2, column, 1)

      assert moved_task.position == 1

      # Verify order hasn't changed
      tasks = Tasks.list_tasks(column)
      assert Enum.map(tasks, & &1.id) == [task1.id, task2.id, task3.id]
    end

    test "moves task from end to beginning within same column" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      task1 = task_fixture(column, %{title: "Task 1"})
      task2 = task_fixture(column, %{title: "Task 2"})
      task3 = task_fixture(column, %{title: "Task 3"})

      # Move task3 from position 2 to position 0
      assert {:ok, moved_task} = Tasks.move_task(task3, column, 0)

      assert moved_task.position == 0

      # Verify new order
      tasks = Tasks.list_tasks(column)
      assert Enum.map(tasks, & &1.id) == [task3.id, task1.id, task2.id]
    end

    test "moves task from middle position upward within same column" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      task1 = task_fixture(column, %{title: "Task 1"})
      task2 = task_fixture(column, %{title: "Task 2"})
      task3 = task_fixture(column, %{title: "Task 3"})
      task4 = task_fixture(column, %{title: "Task 4"})

      # Move task3 from position 2 to position 1
      assert {:ok, moved_task} = Tasks.move_task(task3, column, 1)

      assert moved_task.position == 1

      # Verify new order
      tasks = Tasks.list_tasks(column)
      assert Enum.map(tasks, & &1.id) == [task1.id, task3.id, task2.id, task4.id]
    end

    test "moves task from middle position downward within same column" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      task1 = task_fixture(column, %{title: "Task 1"})
      task2 = task_fixture(column, %{title: "Task 2"})
      task3 = task_fixture(column, %{title: "Task 3"})
      task4 = task_fixture(column, %{title: "Task 4"})

      # Move task2 from position 1 to position 3
      assert {:ok, moved_task} = Tasks.move_task(task2, column, 3)

      assert moved_task.position == 3

      # Verify new order
      tasks = Tasks.list_tasks(column)
      assert Enum.map(tasks, & &1.id) == [task1.id, task3.id, task4.id, task2.id]
    end

    test "moves task between columns at end position" do
      user = user_fixture()
      board = board_fixture(user)
      column1 = column_fixture(board)
      column2 = column_fixture(board)

      task_to_move = task_fixture(column1, %{title: "Moving task"})
      task1 = task_fixture(column2, %{title: "Task 1"})
      task2 = task_fixture(column2, %{title: "Task 2"})

      # Move task to end of column2
      assert {:ok, moved_task} = Tasks.move_task(task_to_move, column2, 2)

      assert moved_task.position == 2

      # Verify task order in column2
      tasks = Tasks.list_tasks(column2)
      assert length(tasks) == 3
      assert Enum.at(tasks, 0).id == task1.id
      assert Enum.at(tasks, 1).id == task2.id
      assert Enum.at(tasks, 2).id == moved_task.id
    end
  end

  describe "status synchronization when moving tasks" do
    test "sets status to :open when moving to Ready column" do
      user = user_fixture()
      board = board_fixture(user)
      doing_column = column_fixture(board, %{name: "Doing"})
      ready_column = column_fixture(board, %{name: "Ready"})

      # Create task in Doing with in_progress status
      task = task_fixture(doing_column, %{title: "Test Task", status: :in_progress})
      assert task.status == :in_progress

      # Move to Ready
      assert {:ok, moved_task} = Tasks.move_task(task, ready_column, 0)

      assert moved_task.status == :open
      assert moved_task.completed_at == nil
    end

    test "sets status to :open when moving to Backlog column" do
      user = user_fixture()
      board = board_fixture(user)
      doing_column = column_fixture(board, %{name: "Doing"})
      backlog_column = column_fixture(board, %{name: "Backlog"})

      task = task_fixture(doing_column, %{title: "Test Task", status: :in_progress})

      assert {:ok, moved_task} = Tasks.move_task(task, backlog_column, 0)

      assert moved_task.status == :open
      assert moved_task.completed_at == nil
    end

    test "sets status to :in_progress when moving to Doing column" do
      user = user_fixture()
      board = board_fixture(user)
      ready_column = column_fixture(board, %{name: "Ready"})
      doing_column = column_fixture(board, %{name: "Doing"})

      task = task_fixture(ready_column, %{title: "Test Task", status: :open})

      assert {:ok, moved_task} = Tasks.move_task(task, doing_column, 0)

      assert moved_task.status == :in_progress
      assert moved_task.completed_at == nil
    end

    test "sets status to :in_progress when moving to Review column" do
      user = user_fixture()
      board = board_fixture(user)
      doing_column = column_fixture(board, %{name: "Doing"})
      review_column = column_fixture(board, %{name: "Review"})

      task = task_fixture(doing_column, %{title: "Test Task", status: :in_progress})

      assert {:ok, moved_task} = Tasks.move_task(task, review_column, 0)

      assert moved_task.status == :in_progress
      assert moved_task.completed_at == nil
    end

    test "sets status to :completed and sets completed_at when moving to Done column" do
      user = user_fixture()
      board = board_fixture(user)
      review_column = column_fixture(board, %{name: "Review"})
      done_column = column_fixture(board, %{name: "Done"})

      task = task_fixture(review_column, %{title: "Test Task", status: :in_progress})
      assert task.completed_at == nil

      assert {:ok, moved_task} = Tasks.move_task(task, done_column, 0)

      assert moved_task.status == :completed
      assert moved_task.completed_at != nil
    end

    test "preserves completed_at when task already has it set" do
      user = user_fixture()
      board = board_fixture(user)
      review_column = column_fixture(board, %{name: "Review"})
      done_column = column_fixture(board, %{name: "Done"})

      # Create a task with completed_at already set
      original_completed_at = DateTime.utc_now() |> DateTime.add(-3600, :second)

      task =
        task_fixture(review_column, %{
          title: "Test Task",
          status: :in_progress,
          completed_at: original_completed_at
        })

      assert {:ok, moved_task} = Tasks.move_task(task, done_column, 0)

      assert moved_task.status == :completed
      # Should preserve the original completed_at (within 2 seconds for database truncation)
      assert abs(DateTime.diff(moved_task.completed_at, original_completed_at)) <= 2
    end

    test "clears completed_at when moving from Done back to Doing" do
      user = user_fixture()
      board = board_fixture(user)
      done_column = column_fixture(board, %{name: "Done"})
      doing_column = column_fixture(board, %{name: "Doing"})

      completed_at = DateTime.utc_now()

      task =
        task_fixture(done_column, %{
          title: "Test Task",
          status: :completed,
          completed_at: completed_at
        })

      assert {:ok, moved_task} = Tasks.move_task(task, doing_column, 0)

      assert moved_task.status == :in_progress
      assert moved_task.completed_at == nil
    end

    test "defaults to :in_progress for custom column names" do
      user = user_fixture()
      board = board_fixture(user)
      ready_column = column_fixture(board, %{name: "Ready"})
      custom_column = column_fixture(board, %{name: "Custom Column"})

      task = task_fixture(ready_column, %{title: "Test Task", status: :open})

      assert {:ok, moved_task} = Tasks.move_task(task, custom_column, 0)

      assert moved_task.status == :in_progress
      assert moved_task.completed_at == nil
    end

    test "preserves :blocked status when moving between columns" do
      user = user_fixture()
      board = board_fixture(user)
      ready_column = column_fixture(board, %{name: "Ready"})
      doing_column = column_fixture(board, %{name: "Doing"})
      backlog_column = column_fixture(board, %{name: "Backlog"})

      # Create a blocked task in Ready
      task = task_fixture(ready_column, %{title: "Blocked Task", status: :blocked})
      assert task.status == :blocked

      # Move to Doing - should stay blocked
      assert {:ok, moved_task} = Tasks.move_task(task, doing_column, 0)
      assert moved_task.status == :blocked

      # Move to Backlog - should stay blocked
      assert {:ok, moved_task} = Tasks.move_task(moved_task, backlog_column, 0)
      assert moved_task.status == :blocked
    end

    test "preserves :blocked status even in Done column" do
      user = user_fixture()
      board = board_fixture(user)
      ready_column = column_fixture(board, %{name: "Ready"})
      done_column = column_fixture(board, %{name: "Done"})

      # Create a blocked task
      task = task_fixture(ready_column, %{title: "Blocked Task", status: :blocked})

      # Move blocked task to Done - should stay blocked (unusual but valid)
      assert {:ok, moved_task} = Tasks.move_task(task, done_column, 0)
      assert moved_task.status == :blocked
      # Should still clear completed_at for blocked tasks
      assert moved_task.completed_at == nil
    end
  end

  describe "scalar AI fields" do
    test "stores and retrieves planning context fields" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Implement user authentication",
        complexity: :medium,
        estimated_files: "5-7",
        why: "Users need secure login functionality",
        what: "Add JWT-based authentication with refresh tokens",
        where_context: "lib/kanban_web/controllers/auth and lib/kanban/accounts"
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.complexity == :medium
      assert task.estimated_files == "5-7"
      assert task.why == "Users need secure login functionality"
      assert task.what == "Add JWT-based authentication with refresh tokens"
      assert task.where_context =~ "lib/kanban_web/controllers/auth"
    end

    test "stores and retrieves implementation guidance fields" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Add user settings page",
        patterns_to_follow: "Use LiveView components, follow Phoenix naming conventions",
        database_changes: "Add settings table with user_id foreign key",
        validation_rules: "Email must be unique, password min 12 chars"
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.patterns_to_follow =~ "LiveView"
      assert task.database_changes =~ "settings table"
      assert task.validation_rules =~ "Email must be unique"
    end

    test "stores and retrieves observability fields" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Add metrics endpoint",
        telemetry_event: "kanban.tasks.metrics_exported",
        metrics_to_track: "Export count, export duration, error rate",
        logging_requirements: "Log exports at info level, errors at error level"
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.telemetry_event == "kanban.tasks.metrics_exported"
      assert task.metrics_to_track =~ "Export count"
      assert task.logging_requirements =~ "info level"
    end

    test "stores and retrieves error handling fields" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Add file upload",
        error_user_message: "File upload failed. Please try again or contact support.",
        error_on_failure: "Send alert to ops team, log full stack trace"
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.error_user_message =~ "File upload failed"
      assert task.error_on_failure =~ "Send alert to ops team"
    end
  end

  describe "complexity validation" do
    test "validates complexity values" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Test task",
        complexity: :invalid_value
      }

      {:error, changeset} = Tasks.create_task(column, attrs)
      assert "is invalid" in errors_on(changeset).complexity
    end

    test "allows valid complexity values" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      for complexity <- [:small, :medium, :large] do
        attrs = %{
          title: "Test task #{complexity}",
          complexity: complexity
        }

        {:ok, task} = Tasks.create_task(column, attrs)
        assert task.complexity == complexity
      end
    end
  end

  describe "backward compatibility" do
    test "creates task without scalar fields (backward compatibility)" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Simple task"
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.title == "Simple task"
      assert task.complexity == :small
      assert task.why == nil
      assert task.telemetry_event == nil
    end
  end

  describe "scalar field updates" do
    test "updates scalar fields" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      update_attrs = %{
        complexity: :large,
        why: "Updated rationale",
        telemetry_event: "updated.event"
      }

      {:ok, updated_task} = Tasks.update_task(task, update_attrs)

      assert updated_task.complexity == :large
      assert updated_task.why == "Updated rationale"
      assert updated_task.telemetry_event == "updated.event"
    end
  end

  describe "key_files embedded schema" do
    test "stores and retrieves key files with ordering" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Refactor authentication",
        key_files: [
          %{file_path: "lib/kanban/accounts.ex", note: "Update create_user/1", position: 0},
          %{file_path: "lib/kanban_web/user_auth.ex", note: "Add token validation", position: 1},
          %{file_path: "test/kanban/accounts_test.exs", note: "Add tests", position: 2}
        ]
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert length(task.key_files) == 3
      assert Enum.at(task.key_files, 0).file_path == "lib/kanban/accounts.ex"
      assert Enum.at(task.key_files, 1).note == "Add token validation"
      assert Enum.at(task.key_files, 2).position == 2
    end

    test "validates key file paths" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Test task",
        key_files: [
          %{file_path: "/absolute/path/bad.ex", position: 0}
        ]
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert %{key_files: [%{file_path: ["must be a relative path, not absolute"]}]} =
               errors_on(changeset)
    end

    test "rejects path traversal in key files" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Test task",
        key_files: [
          %{file_path: "../../../etc/passwd", position: 0}
        ]
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert %{key_files: [%{file_path: ["must not contain .. path traversal"]}]} =
               errors_on(changeset)
    end

    test "rejects a null byte in key file paths (D114)" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Test task",
        key_files: [
          %{file_path: "lib/foo\0.ex", position: 0}
        ]
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert %{key_files: [%{file_path: ["must not contain a null byte"]}]} =
               errors_on(changeset)
    end
  end

  describe "verification_steps embedded schema" do
    test "stores and retrieves verification steps with ordering" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Add feature",
        verification_steps: [
          %{
            step_type: "command",
            step_text: "mix test",
            expected_result: "All tests pass",
            position: 0
          },
          %{
            step_type: "manual",
            step_text: "Check UI in browser",
            expected_result: "Button appears and is clickable",
            position: 1
          }
        ]
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert length(task.verification_steps) == 2
      assert Enum.at(task.verification_steps, 0).step_type == "command"
      assert Enum.at(task.verification_steps, 1).step_text == "Check UI in browser"
    end

    test "validates step_type enum" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Test task",
        verification_steps: [
          %{
            step_type: "invalid_type",
            step_text: "Do something",
            position: 0
          }
        ]
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert %{verification_steps: [%{step_type: ["must be 'command' or 'manual'"]}]} =
               errors_on(changeset)
    end
  end

  describe "simple JSONB arrays" do
    test "stores and retrieves technology requirements" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Build API",
        technology_requirements: ["ecto", "phoenix", "jose"]
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert "ecto" in task.technology_requirements
      assert "phoenix" in task.technology_requirements
      assert length(task.technology_requirements) == 3
    end

    test "stores and retrieves pitfalls" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Optimize queries",
        pitfalls: [
          "Don't use Repo.all without limit",
          "Remember to preload associations",
          "Add indexes for foreign keys"
        ]
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert length(task.pitfalls) == 3
      assert Enum.any?(task.pitfalls, &String.contains?(&1, "preload"))
    end

    test "stores and retrieves out_of_scope items" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Add user profile",
        out_of_scope: [
          "Profile photo upload (defer to next sprint)",
          "Social media integration",
          "Email notifications"
        ]
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert length(task.out_of_scope) == 3
      assert Enum.any?(task.out_of_scope, &String.contains?(&1, "photo"))
    end
  end

  describe "JSONB querying" do
    test "finds tasks modifying specific file" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, task1} =
        Tasks.create_task(column, %{
          title: "Task 1",
          key_files: [
            %{file_path: "lib/kanban/tasks.ex", position: 0}
          ]
        })

      {:ok, _task2} =
        Tasks.create_task(column, %{
          title: "Task 2",
          key_files: [
            %{file_path: "lib/kanban/boards.ex", position: 0}
          ]
        })

      results = Tasks.get_tasks_modifying_file(board.id, "lib/kanban/tasks.ex")

      assert length(results) == 1
      assert hd(results).id == task1.id
    end

    test "get_tasks_modifying_file does not leak tasks from other boards" do
      user = user_fixture()
      board_a = board_fixture(user)
      board_b = board_fixture(user)
      column_a = column_fixture(board_a)
      column_b = column_fixture(board_b)

      {:ok, _task_a} =
        Tasks.create_task(column_a, %{
          title: "A",
          key_files: [%{file_path: "shared/file.ex", position: 0}]
        })

      {:ok, task_b} =
        Tasks.create_task(column_b, %{
          title: "B",
          key_files: [%{file_path: "shared/file.ex", position: 0}]
        })

      results = Tasks.get_tasks_modifying_file(board_b.id, "shared/file.ex")

      assert length(results) == 1
      assert hd(results).id == task_b.id
    end

    test "finds tasks requiring specific technology" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, task1} =
        Tasks.create_task(column, %{
          title: "Task 1",
          technology_requirements: ["ecto", "phoenix"]
        })

      {:ok, _task2} =
        Tasks.create_task(column, %{
          title: "Task 2",
          technology_requirements: ["react", "typescript"]
        })

      # Verify tasks were created with the right data
      all_tasks = Tasks.list_tasks(column)
      assert length(all_tasks) == 2

      assert Enum.any?(all_tasks, fn t ->
               t.id == task1.id && t.technology_requirements == ["ecto", "phoenix"]
             end)

      results = Tasks.get_tasks_requiring_technology(board.id, "ecto")

      assert length(results) == 1
      assert hd(results).id == task1.id
    end

    test "get_tasks_requiring_technology does not leak tasks from other boards" do
      user = user_fixture()
      board_a = board_fixture(user)
      board_b = board_fixture(user)
      column_a = column_fixture(board_a)
      column_b = column_fixture(board_b)

      {:ok, _task_a} =
        Tasks.create_task(column_a, %{title: "A", technology_requirements: ["ecto"]})

      {:ok, task_b} =
        Tasks.create_task(column_b, %{title: "B", technology_requirements: ["ecto"]})

      results = Tasks.get_tasks_requiring_technology(board_b.id, "ecto")

      assert length(results) == 1
      assert hd(results).id == task_b.id
    end
  end

  describe "updating JSONB collections" do
    test "replaces key_files on update" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, task} =
        Tasks.create_task(column, %{
          title: "Test task",
          key_files: [
            %{file_path: "lib/old.ex", position: 0}
          ]
        })

      {:ok, updated_task} =
        Tasks.update_task(task, %{
          key_files: [
            %{file_path: "lib/new.ex", position: 0}
          ]
        })

      assert length(updated_task.key_files) == 1
      assert hd(updated_task.key_files).file_path == "lib/new.ex"
    end

    test "appends to technology_requirements" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, task} =
        Tasks.create_task(column, %{
          title: "Test task",
          technology_requirements: ["ecto"]
        })

      {:ok, updated_task} =
        Tasks.update_task(task, %{
          technology_requirements: ["ecto", "phoenix", "jose"]
        })

      assert length(updated_task.technology_requirements) == 3
    end
  end

  describe "Task.changeset/2 type validation" do
    test "validates type enum with valid values" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      for type <- [:work, :defect] do
        attrs = %{title: "Test #{type}", type: type}
        {:ok, task} = Tasks.create_task(column, attrs)
        assert task.type == type
      end
    end

    test "rejects invalid type values" do
      attrs = %{title: "Test task", position: 0, type: :invalid_type}
      changeset = Kanban.Tasks.Task.changeset(%Kanban.Tasks.Task{}, attrs)
      refute changeset.valid?
      assert "is invalid" in errors_on(changeset).type
    end

    test "defaults to :work when type is not provided" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{title: "Test task"}
      {:ok, task} = Tasks.create_task(column, attrs)
      assert task.type == :work
    end
  end

  describe "Task.changeset/2 priority validation" do
    test "validates priority enum with all valid values" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      for priority <- [:low, :medium, :high, :critical] do
        attrs = %{title: "Test #{priority}", priority: priority}
        {:ok, task} = Tasks.create_task(column, attrs)
        assert task.priority == priority
      end
    end

    test "rejects invalid priority values" do
      attrs = %{title: "Test task", position: 0, priority: :invalid_priority}
      changeset = Kanban.Tasks.Task.changeset(%Kanban.Tasks.Task{}, attrs)
      refute changeset.valid?
      assert "is invalid" in errors_on(changeset).priority
    end

    test "defaults to :medium when priority is not provided" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{title: "Test task"}
      {:ok, task} = Tasks.create_task(column, attrs)
      assert task.priority == :medium
    end
  end

  describe "Task.changeset/2 required fields" do
    test "requires title" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{description: "Has description but no title"}
      {:error, changeset} = Tasks.create_task(column, attrs)
      assert "can't be blank" in errors_on(changeset).title
    end

    test "requires position" do
      attrs = %{title: "Test task"}
      changeset = Kanban.Tasks.Task.changeset(%Kanban.Tasks.Task{}, attrs)
      refute changeset.valid?
      assert "can't be blank" in errors_on(changeset).position
    end

    test "requires type" do
      attrs = %{title: "Test task", position: 0, type: nil}
      changeset = Kanban.Tasks.Task.changeset(%Kanban.Tasks.Task{}, attrs)
      refute changeset.valid?
      assert "can't be blank" in errors_on(changeset).type
    end

    test "requires priority" do
      attrs = %{title: "Test task", position: 0, priority: nil}
      changeset = Kanban.Tasks.Task.changeset(%Kanban.Tasks.Task{}, attrs)
      refute changeset.valid?
      assert "can't be blank" in errors_on(changeset).priority
    end
  end

  describe "Task.changeset/2 technology_requirements validation" do
    test "accepts nil technology_requirements" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{title: "Test task", technology_requirements: nil}
      {:ok, task} = Tasks.create_task(column, attrs)
      assert task.technology_requirements == nil
    end

    test "accepts empty array" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{title: "Test task", technology_requirements: []}
      {:ok, task} = Tasks.create_task(column, attrs)
      assert task.technology_requirements == []
    end

    test "accepts valid string array" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{title: "Test task", technology_requirements: ["ecto", "phoenix"]}
      {:ok, task} = Tasks.create_task(column, attrs)
      assert task.technology_requirements == ["ecto", "phoenix"]
    end

    test "rejects array with non-string values through custom validation" do
      task = %Kanban.Tasks.Task{
        title: "Test task",
        position: 0,
        type: :work,
        priority: :medium,
        technology_requirements: ["ecto", 123, :phoenix]
      }

      changeset = Kanban.Tasks.Task.changeset(task, %{})
      refute changeset.valid?
      assert "must be a list of strings" in errors_on(changeset).technology_requirements
    end

    test "rejects non-list values through custom validation" do
      task = %Kanban.Tasks.Task{
        title: "Test task",
        position: 0,
        type: :work,
        priority: :medium,
        technology_requirements: "not a list"
      }

      changeset = Kanban.Tasks.Task.changeset(task, %{})
      refute changeset.valid?
      assert "must be a list" in errors_on(changeset).technology_requirements
    end

    test "rejects non-list values at cast level" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{title: "Test task", technology_requirements: %{invalid: "map"}}
      {:error, changeset} = Tasks.create_task(column, attrs)
      assert "is invalid" in errors_on(changeset).technology_requirements
    end
  end

  describe "Task.changeset/2 required_capabilities validation" do
    test "accepts nil required_capabilities" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{title: "Test task", required_capabilities: nil}
      {:ok, task} = Tasks.create_task(column, attrs)
      assert task.required_capabilities == nil || task.required_capabilities == []
    end

    test "accepts empty array" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{title: "Test task", required_capabilities: []}
      {:ok, task} = Tasks.create_task(column, attrs)
      assert task.required_capabilities == []
    end

    test "accepts valid capabilities" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Test task",
        required_capabilities: ["testing", "debugging", "code_generation"]
      }

      {:ok, task} = Tasks.create_task(column, attrs)
      assert task.required_capabilities == ["testing", "debugging", "code_generation"]
    end

    test "rejects invalid capability" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{title: "Test task", required_capabilities: ["invalid_capability"]}
      {:error, changeset} = Tasks.create_task(column, attrs)

      assert changeset.errors[:required_capabilities] != nil

      {message, _} = changeset.errors[:required_capabilities]
      assert message =~ "invalid capability: 'invalid_capability'"
      assert message =~ "Must be one of:"
    end

    test "rejects multiple invalid capabilities" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Test task",
        required_capabilities: ["testing", "invalid1", "debugging", "invalid2"]
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert changeset.errors[:required_capabilities] != nil

      {message, _} = changeset.errors[:required_capabilities]
      assert message =~ "invalid capabilities: invalid1, invalid2"
      assert message =~ "Must be one of:"
    end

    test "rejects array with non-string values" do
      task = %Kanban.Tasks.Task{
        title: "Test task",
        position: 0,
        type: :work,
        priority: :medium,
        required_capabilities: ["testing", 123, :debugging]
      }

      changeset = Kanban.Tasks.Task.changeset(task, %{})
      refute changeset.valid?
      assert "must be a list of strings" in errors_on(changeset).required_capabilities
    end

    test "rejects non-list values" do
      task = %Kanban.Tasks.Task{
        title: "Test task",
        position: 0,
        type: :work,
        priority: :medium,
        required_capabilities: "not a list"
      }

      changeset = Kanban.Tasks.Task.changeset(task, %{})
      refute changeset.valid?
      assert "must be a list" in errors_on(changeset).required_capabilities
    end
  end

  describe "Task.changeset/2 key_files validation" do
    test "requires file_path in key_files" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Test task",
        key_files: [%{note: "Some note", position: 0}]
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert %{key_files: [%{file_path: ["is required (relative path from project root)"]}]} =
               errors_on(changeset)
    end

    test "requires position in key_files" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Test task",
        key_files: [%{file_path: "lib/test.ex", note: "Some note"}]
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert %{key_files: [%{position: ["is required (integer starting from 0)"]}]} =
               errors_on(changeset)
    end

    test "validates position is non-negative" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Test task",
        key_files: [%{file_path: "lib/test.ex", position: -1}]
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert %{key_files: [%{position: ["must be greater than or equal to 0"]}]} =
               errors_on(changeset)
    end
  end

  describe "Task.changeset/2 verification_steps validation" do
    test "requires step_type in verification_steps" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Test task",
        verification_steps: [%{step_text: "Do something", position: 0}]
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert %{verification_steps: [%{step_type: ["is required ('command' or 'manual')"]}]} =
               errors_on(changeset)
    end

    test "requires step_text in verification_steps" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Test task",
        verification_steps: [%{step_type: "command", position: 0}]
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert %{verification_steps: [%{step_text: ["is required (command or instruction)"]}]} =
               errors_on(changeset)
    end

    test "requires position in verification_steps" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Test task",
        verification_steps: [%{step_type: "command", step_text: "mix test"}]
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert %{verification_steps: [%{position: ["is required (integer starting from 0)"]}]} =
               errors_on(changeset)
    end

    test "validates position is non-negative in verification_steps" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Test task",
        verification_steps: [%{step_type: "command", step_text: "mix test", position: -5}]
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert %{verification_steps: [%{position: ["must be greater than or equal to 0"]}]} =
               errors_on(changeset)
    end

    test "allows optional expected_result in verification_steps" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Test task",
        verification_steps: [%{step_type: "manual", step_text: "Check UI", position: 0}]
      }

      {:ok, task} = Tasks.create_task(column, attrs)
      assert length(task.verification_steps) == 1
      assert hd(task.verification_steps).expected_result == nil
    end

    test "rejects verification_steps as array of strings" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Test task",
        verification_steps: ["mix test", "mix credo"]
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert %{verification_steps: error_messages} = errors_on(changeset)
      assert Enum.any?(error_messages, &(&1 =~ "must be an array of objects"))
    end

    test "rejects verification_steps as string" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Test task",
        verification_steps: "mix test"
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert %{verification_steps: error_messages} = errors_on(changeset)
      assert Enum.any?(error_messages, &(&1 =~ "must be an array of objects"))
    end

    test "allows empty verification_steps array" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Test task",
        verification_steps: []
      }

      {:ok, task} = Tasks.create_task(column, attrs)
      assert task.verification_steps == []
    end
  end

  describe "Task.changeset/2 unique constraints" do
    test "auto-generates unique identifiers" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, task1} = Tasks.create_task(column, %{title: "Task 1", type: :work})
      {:ok, task2} = Tasks.create_task(column, %{title: "Task 2", type: :work})

      assert task1.identifier =~ ~r/^W\d+$/
      assert task2.identifier =~ ~r/^W\d+$/
      assert task1.identifier != task2.identifier
    end

    test "generates different identifier prefixes for different types" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, work_task} = Tasks.create_task(column, %{title: "Work Task", type: :work})
      {:ok, defect_task} = Tasks.create_task(column, %{title: "Defect Task", type: :defect})

      assert work_task.identifier =~ ~r/^W\d+$/
      assert defect_task.identifier =~ ~r/^D\d+$/
    end

    test "unique constraint on identifier at database level" do
      task1 = %Kanban.Tasks.Task{
        title: "Task 1",
        position: 0,
        type: :work,
        priority: :medium,
        identifier: "DUPLICATE-123",
        column_id: 1
      }

      task2 = %Kanban.Tasks.Task{
        title: "Task 2",
        position: 1,
        type: :work,
        priority: :medium,
        identifier: "DUPLICATE-123",
        column_id: 1
      }

      changeset1 = Kanban.Tasks.Task.changeset(task1, %{})
      changeset2 = Kanban.Tasks.Task.changeset(task2, %{})

      assert changeset1.valid?
      assert changeset2.valid?
    end

    test "handles tasks with mismatched type and identifier prefix" do
      # Regression test: When a task's type is changed (e.g., work -> defect),
      # the identifier remains unchanged. New task creation should skip
      # identifiers that exist with mismatched prefixes.
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      # Create a work task
      {:ok, work_task} = Tasks.create_task(column, %{title: "Work Task", type: :work})
      original_identifier = work_task.identifier

      # Manually change its type to defect (simulating a user changing the type)
      # This leaves the work identifier on a defect task, which is a mismatch
      {:ok, task_as_defect} = Tasks.update_task(work_task, %{type: :defect})

      # Verify the identifier didn't change when type changed
      assert task_as_defect.identifier == original_identifier
      assert task_as_defect.type == :defect
      assert original_identifier =~ ~r/^W\d+$/

      # Create a goal with child tasks - this should generate identifiers
      # that skip the mismatched identifier
      goal_attrs = %{title: "Test Goal", type: :goal}
      child_tasks = [%{title: "Child Task", type: :work}]

      {:ok, %{goal: goal, child_tasks: [child_task]}} =
        Tasks.create_goal_with_tasks(column, goal_attrs, child_tasks)

      # The goal should get an identifier
      assert goal.identifier =~ ~r/^G\d+$/

      # The child task should NOT reuse the identifier of the mismatched task
      refute child_task.identifier == original_identifier
      assert child_task.identifier =~ ~r/^W\d+$/

      # Extract the numbers to verify the child task got a higher number
      original_number =
        original_identifier
        |> String.replace("W", "")
        |> String.to_integer()

      child_number =
        child_task.identifier
        |> String.replace("W", "")
        |> String.to_integer()

      # The child task should have a higher number than the mismatched task
      assert child_number > original_number
    end
  end

  describe "Task.changeset/2 pitfalls and out_of_scope arrays" do
    test "accepts valid pitfalls array" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Test task",
        pitfalls: ["Watch out for race conditions", "Remember to handle nil values"]
      }

      {:ok, task} = Tasks.create_task(column, attrs)
      assert length(task.pitfalls) == 2
    end

    test "accepts empty pitfalls array" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{title: "Test task", pitfalls: []}
      {:ok, task} = Tasks.create_task(column, attrs)
      assert task.pitfalls == []
    end

    test "accepts valid out_of_scope array" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Test task",
        out_of_scope: ["Email notifications", "Mobile app support"]
      }

      {:ok, task} = Tasks.create_task(column, attrs)
      assert length(task.out_of_scope) == 2
    end

    test "accepts nil for pitfalls and out_of_scope" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{title: "Test task", pitfalls: nil, out_of_scope: nil}
      {:ok, task} = Tasks.create_task(column, attrs)
      assert task.pitfalls == nil
      assert task.out_of_scope == nil
    end
  end

  describe "Task.changeset/2 all scalar AI fields" do
    test "accepts all scalar fields together" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      attrs = %{
        title: "Full featured task",
        complexity: :large,
        estimated_files: "10-15",
        why: "Business needs",
        what: "Feature description",
        where_context: "lib/kanban",
        patterns_to_follow: "Use LiveView",
        database_changes: "Add table",
        validation_rules: "Email required",
        telemetry_event: "task.completed",
        metrics_to_track: "Duration",
        logging_requirements: "Log at info",
        error_user_message: "Something went wrong",
        error_on_failure: "Alert ops"
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.complexity == :large
      assert task.estimated_files == "10-15"
      assert task.why == "Business needs"
      assert task.what == "Feature description"
      assert task.where_context == "lib/kanban"
      assert task.patterns_to_follow == "Use LiveView"
      assert task.database_changes == "Add table"
      assert task.validation_rules == "Email required"
      assert task.telemetry_event == "task.completed"
      assert task.metrics_to_track == "Duration"
      assert task.logging_requirements == "Log at info"
      assert task.error_user_message == "Something went wrong"
      assert task.error_on_failure == "Alert ops"
    end
  end

  describe "Task metadata fields (02)" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      {:ok, column: column, user: user}
    end

    test "creates task with creator tracking", %{column: column, user: user} do
      attrs = %{
        title: "Test task",
        position: 0,
        created_by_id: user.id,
        created_by_agent: "claude-code"
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.created_by_id == user.id
      assert task.created_by_agent == "claude-code"
    end

    test "creates task with completion tracking", %{column: column, user: user} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      attrs = %{
        title: "Test task",
        position: 0,
        status: :completed,
        completed_at: now,
        completed_by_id: user.id,
        completed_by_agent: "claude-code",
        completion_summary: "Task completed successfully"
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.status == :completed
      assert DateTime.compare(task.completed_at, now) == :eq
      assert task.completed_by_id == user.id
      assert task.completed_by_agent == "claude-code"
      assert task.completion_summary == "Task completed successfully"
    end

    test "creates task with dependencies", %{column: column} do
      {:ok, dep1} = Tasks.create_task(column, %{"title" => "Dep 1"})
      {:ok, dep2} = Tasks.create_task(column, %{"title" => "Dep 2"})
      {:ok, dep3} = Tasks.create_task(column, %{"title" => "Dep 3"})

      attrs = %{
        title: "Test task",
        position: 0,
        dependencies: [dep1.identifier, dep2.identifier, dep3.identifier]
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.dependencies == [dep1.identifier, dep2.identifier, dep3.identifier]
    end

    test "validates status enum values", %{column: column} do
      attrs = %{
        title: "Test task",
        position: 0,
        status: :invalid
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert "is invalid" in errors_on(changeset).status
    end

    test "validates actual_complexity enum values", %{column: column} do
      attrs = %{
        title: "Test task",
        position: 0,
        actual_complexity: :invalid
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert "is invalid" in errors_on(changeset).actual_complexity
    end

    test "validates review_status enum values", %{column: column} do
      attrs = %{
        title: "Test task",
        position: 0,
        review_status: :invalid
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert "is invalid" in errors_on(changeset).review_status
    end

    test "creates task with claim tracking", %{column: column} do
      claimed_at = DateTime.utc_now() |> DateTime.truncate(:second)
      claim_expires_at = DateTime.add(claimed_at, 3600, :second)

      attrs = %{
        title: "Test task",
        position: 0,
        claimed_at: claimed_at,
        claim_expires_at: claim_expires_at
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert DateTime.compare(task.claimed_at, claimed_at) == :eq
      assert DateTime.compare(task.claim_expires_at, claim_expires_at) == :eq
    end

    test "validates claim_expires_at is after claimed_at", %{column: column} do
      claimed_at = DateTime.utc_now() |> DateTime.truncate(:second)
      claim_expires_at = DateTime.add(claimed_at, -3600, :second)

      attrs = %{
        title: "Test task",
        position: 0,
        claimed_at: claimed_at,
        claim_expires_at: claim_expires_at
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert "must be after claimed_at" in errors_on(changeset).claim_expires_at
    end

    test "validates claimed_at is set when claim_expires_at is set", %{column: column} do
      claim_expires_at = DateTime.utc_now() |> DateTime.truncate(:second)

      attrs = %{
        title: "Test task",
        position: 0,
        claim_expires_at: claim_expires_at
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert "must be set when claim_expires_at is set" in errors_on(changeset).claimed_at
    end

    test "creates task with required_capabilities", %{column: column} do
      attrs = %{
        title: "Test task",
        position: 0,
        required_capabilities: ["testing", "debugging", "code_generation"]
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.required_capabilities == ["testing", "debugging", "code_generation"]
    end

    test "validates required_capabilities must be list of strings" do
      task = %Kanban.Tasks.Task{
        title: "Test task",
        position: 0,
        type: :work,
        priority: :medium,
        status: :open,
        required_capabilities: ["testing", 123, :debugging]
      }

      changeset = Kanban.Tasks.Task.changeset(task, %{})
      refute changeset.valid?
      assert "must be a list of strings" in errors_on(changeset).required_capabilities
    end

    test "validates required_capabilities must be a list" do
      task = %Kanban.Tasks.Task{
        title: "Test task",
        position: 0,
        type: :work,
        priority: :medium,
        status: :open,
        required_capabilities: "not a list"
      }

      changeset = Kanban.Tasks.Task.changeset(task, %{})
      refute changeset.valid?
      assert "must be a list" in errors_on(changeset).required_capabilities
    end

    test "validates dependencies must be list of strings" do
      task = %Kanban.Tasks.Task{
        title: "Test task",
        position: 0,
        type: :work,
        priority: :medium,
        status: :open,
        dependencies: ["W1", 2, "W3"]
      }

      changeset = Kanban.Tasks.Task.changeset(task, %{})
      refute changeset.valid?
      assert "must be a list of task identifiers (strings)" in errors_on(changeset).dependencies
    end

    test "validates dependencies must be a list" do
      task = %Kanban.Tasks.Task{
        title: "Test task",
        position: 0,
        type: :work,
        priority: :medium,
        status: :open,
        dependencies: "not a list"
      }

      changeset = Kanban.Tasks.Task.changeset(task, %{})
      refute changeset.valid?
      assert "must be a list" in errors_on(changeset).dependencies
    end

    test "creates task with actual vs estimated tracking", %{column: column} do
      attrs = %{
        title: "Test task",
        position: 0,
        actual_complexity: :large,
        actual_files_changed: "lib/kanban/tasks.ex\nlib/kanban/tasks/task.ex",
        time_spent_minutes: 120
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.actual_complexity == :large
      assert task.actual_files_changed == "lib/kanban/tasks.ex\nlib/kanban/tasks/task.ex"
      assert task.time_spent_minutes == 120
    end

    test "validates time_spent_minutes must be non-negative", %{column: column} do
      attrs = %{
        title: "Test task",
        position: 0,
        time_spent_minutes: -10
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert "must be greater than or equal to 0" in errors_on(changeset).time_spent_minutes
    end

    test "creates task with review queue fields", %{column: column, user: user} do
      reviewed_at = DateTime.utc_now() |> DateTime.truncate(:second)

      attrs = %{
        title: "Test task",
        position: 0,
        needs_review: true,
        review_status: :approved,
        review_notes: "Looks good!",
        reviewed_by_id: user.id,
        reviewed_at: reviewed_at
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.needs_review == true
      assert task.review_status == :approved
      assert task.review_notes == "Looks good!"
      assert task.reviewed_by_id == user.id
      assert DateTime.compare(task.reviewed_at, reviewed_at) == :eq
    end

    test "creates task with review_report field", %{column: column} do
      attrs = %{
        title: "Test task",
        position: 0,
        review_report: "## Review Report\n\nAll acceptance criteria met. No issues found."
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.review_report ==
               "## Review Report\n\nAll acceptance criteria met. No issues found."
    end

    test "review_report is optional (changeset valid without it)", %{column: column} do
      attrs = %{
        title: "Test task",
        position: 0
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert is_nil(task.review_report)
    end

    test "workflow_steps defaults to empty list when absent from params", %{column: column} do
      attrs = %{title: "Test task", position: 0}

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.workflow_steps == []
    end

    test "workflow_steps casts an array of maps", %{column: column} do
      steps = [
        %{"name" => "before_doing", "exit_code" => 0},
        %{"name" => "after_doing", "exit_code" => 0, "duration_ms" => 120}
      ]

      attrs = %{title: "Test task", position: 0, workflow_steps: steps}

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.workflow_steps == steps
    end

    test "workflow_steps accepts a single-step list", %{column: column} do
      attrs = %{
        title: "Test task",
        position: 0,
        workflow_steps: [%{"name" => "before_doing", "exit_code" => 0}]
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.workflow_steps == [%{"name" => "before_doing", "exit_code" => 0}]
    end

    test "workflow_steps accepts an explicit empty list", %{column: column} do
      attrs = %{title: "Test task", position: 0, workflow_steps: []}

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.workflow_steps == []
    end

    test "explorer_result defaults to nil when absent from params", %{column: column} do
      attrs = %{title: "Test task", position: 0}

      {:ok, task} = Tasks.create_task(column, attrs)

      assert is_nil(task.explorer_result)
    end

    test "explorer_result casts a map", %{column: column} do
      result = %{
        "dispatched" => true,
        "summary" => "Explored 5 files and identified the existing telemetry pattern",
        "duration_ms" => 12_000
      }

      attrs = %{title: "Test task", position: 0, explorer_result: result}

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.explorer_result == result
    end

    test "reviewer_result defaults to nil when absent from params", %{column: column} do
      attrs = %{title: "Test task", position: 0}

      {:ok, task} = Tasks.create_task(column, attrs)

      assert is_nil(task.reviewer_result)
    end

    test "reviewer_result casts a map", %{column: column} do
      result = %{
        "dispatched" => true,
        "summary" => "Reviewed diff against the six acceptance criteria and four pitfalls",
        "duration_ms" => 8_000,
        "acceptance_criteria_checked" => 6,
        "issues_found" => 0
      }

      attrs = %{title: "Test task", position: 0, reviewer_result: result}

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.reviewer_result == result
    end

    test "validates reviewed_at must be set when review_status is not pending", %{
      column: column,
      user: user
    } do
      attrs = %{
        title: "Test task",
        position: 0,
        review_status: :approved,
        reviewed_by_id: user.id
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert "must be set when review_status is not pending" in errors_on(changeset).reviewed_at
    end

    test "validates reviewed_by_id must be set when review_status is not pending", %{
      column: column
    } do
      reviewed_at = DateTime.utc_now() |> DateTime.truncate(:second)

      attrs = %{
        title: "Test task",
        position: 0,
        review_status: :approved,
        reviewed_at: reviewed_at
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert "must be set when review_status is not pending" in errors_on(changeset).reviewed_by_id
    end

    test "validates completed_at must be set when status is completed", %{column: column} do
      attrs = %{
        title: "Test task",
        position: 0,
        status: :completed
      }

      {:error, changeset} = Tasks.create_task(column, attrs)

      assert "must be set when status is completed" in errors_on(changeset).completed_at
    end

    test "allows pending review_status without reviewed_at or reviewed_by_id", %{column: column} do
      attrs = %{
        title: "Test task",
        position: 0,
        review_status: :pending
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.review_status == :pending
      assert is_nil(task.reviewed_at)
      assert is_nil(task.reviewed_by_id)
    end

    test "creates task with all metadata fields together", %{column: column, user: user} do
      {:ok, dep1} = Tasks.create_task(column, %{"title" => "Dep 1"})
      {:ok, dep2} = Tasks.create_task(column, %{"title" => "Dep 2"})

      claimed_at = DateTime.utc_now() |> DateTime.truncate(:second)
      claim_expires_at = DateTime.add(claimed_at, 3600, :second)
      completed_at = DateTime.add(claimed_at, 7200, :second)
      reviewed_at = DateTime.add(claimed_at, 7300, :second)

      attrs = %{
        title: "Complex task",
        position: 0,
        created_by_id: user.id,
        created_by_agent: "claude-code",
        completed_at: completed_at,
        completed_by_id: user.id,
        completed_by_agent: "claude-code",
        completion_summary: "All tests passing",
        completion_notes: "Explored the importer and parked two off-charter findings.",
        dependencies: [dep1.identifier, dep2.identifier],
        status: :completed,
        claimed_at: claimed_at,
        claim_expires_at: claim_expires_at,
        required_capabilities: ["testing", "debugging"],
        actual_complexity: :medium,
        actual_files_changed: "lib/kanban/tasks.ex",
        time_spent_minutes: 90,
        needs_review: true,
        review_status: :approved,
        review_notes: "Great work!",
        reviewed_by_id: user.id,
        reviewed_at: reviewed_at
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.created_by_id == user.id
      assert task.created_by_agent == "claude-code"
      assert DateTime.compare(task.completed_at, completed_at) == :eq
      assert task.completed_by_id == user.id
      assert task.completed_by_agent == "claude-code"
      assert task.completion_summary == "All tests passing"
      assert task.completion_notes == "Explored the importer and parked two off-charter findings."
      assert task.dependencies == [dep1.identifier, dep2.identifier]
      assert task.status == :completed
      assert DateTime.compare(task.claimed_at, claimed_at) == :eq
      assert DateTime.compare(task.claim_expires_at, claim_expires_at) == :eq
      assert task.required_capabilities == ["testing", "debugging"]
      assert task.actual_complexity == :medium
      assert task.actual_files_changed == "lib/kanban/tasks.ex"
      assert task.time_spent_minutes == 90
      assert task.needs_review == true
      assert task.review_status == :approved
      assert task.review_notes == "Great work!"
      assert task.reviewed_by_id == user.id
      assert DateTime.compare(task.reviewed_at, reviewed_at) == :eq
    end

    test "default values are set correctly", %{column: column} do
      attrs = %{
        title: "Test task",
        position: 0
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.dependencies == []
      assert task.status == :open
      assert task.required_capabilities == []
      assert task.needs_review == false
    end

    test "allows nil for all optional metadata fields", %{column: column} do
      attrs = %{
        title: "Test task",
        position: 0,
        created_by_id: nil,
        created_by_agent: nil,
        completed_at: nil,
        completed_by_id: nil,
        completed_by_agent: nil,
        completion_summary: nil,
        completion_notes: nil,
        dependencies: nil,
        claimed_at: nil,
        claim_expires_at: nil,
        required_capabilities: nil,
        actual_complexity: nil,
        actual_files_changed: nil,
        time_spent_minutes: nil,
        review_status: nil,
        review_notes: nil,
        review_report: nil,
        reviewed_by_id: nil,
        reviewed_at: nil
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert is_nil(task.created_by_id)
      assert is_nil(task.created_by_agent)
      assert is_nil(task.completed_at)
      assert is_nil(task.completed_by_id)
      assert is_nil(task.completed_by_agent)
      assert is_nil(task.completion_summary)
      assert is_nil(task.completion_notes)
      assert is_nil(task.claimed_at)
      assert is_nil(task.claim_expires_at)
      assert is_nil(task.actual_complexity)
      assert is_nil(task.actual_files_changed)
      assert is_nil(task.time_spent_minutes)
      assert is_nil(task.review_status)
      assert is_nil(task.review_notes)
      assert is_nil(task.review_report)
      assert is_nil(task.reviewed_by_id)
      assert is_nil(task.reviewed_at)
    end

    test "allows empty arrays for collection fields", %{column: column} do
      attrs = %{
        title: "Test task",
        position: 0,
        dependencies: [],
        required_capabilities: []
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.dependencies == []
      assert task.required_capabilities == []
    end

    test "validates completion without completed_by_id", %{column: column} do
      completed_at = DateTime.utc_now() |> DateTime.truncate(:second)

      attrs = %{
        title: "Test task",
        position: 0,
        status: :completed,
        completed_at: completed_at,
        completion_summary: "Done"
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert task.status == :completed
      assert DateTime.compare(task.completed_at, completed_at) == :eq
      assert is_nil(task.completed_by_id)
    end

    test "allows claimed_at without claim_expires_at", %{column: column} do
      claimed_at = DateTime.utc_now() |> DateTime.truncate(:second)

      attrs = %{
        title: "Test task",
        position: 0,
        claimed_at: claimed_at
      }

      {:ok, task} = Tasks.create_task(column, attrs)

      assert DateTime.compare(task.claimed_at, claimed_at) == :eq
      assert is_nil(task.claim_expires_at)
    end
  end

  describe "PubSub broadcasts for task metadata changes" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      # Subscribe to PubSub for testing
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{board.id}")

      {:ok, column: column, user: user, board: board}
    end

    test "broadcasts :task_created when task is created", %{column: column} do
      {:ok, task} = Tasks.create_task(column, %{title: "New task"})

      assert_received {Kanban.Tasks, :task_created, broadcasted_task}
      assert broadcasted_task.id == task.id
    end

    test "broadcasts :task_status_changed when status changes", %{column: column} do
      {:ok, task} = Tasks.create_task(column, %{title: "Test task"})

      # Clear the create message
      assert_received {Kanban.Tasks, :task_created, _}

      completed_at = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, updated_task} =
        Tasks.update_task(task, %{status: :completed, completed_at: completed_at})

      assert_received {Kanban.Tasks, :task_status_changed, broadcasted_task}
      assert broadcasted_task.id == updated_task.id
      assert broadcasted_task.status == :completed
    end

    test "broadcasts :task_claimed when task is claimed", %{column: column} do
      {:ok, task} = Tasks.create_task(column, %{title: "Test task"})

      # Clear the create message
      assert_received {Kanban.Tasks, :task_created, _}

      claimed_at = DateTime.utc_now() |> DateTime.truncate(:second)
      {:ok, updated_task} = Tasks.update_task(task, %{claimed_at: claimed_at})

      assert_received {Kanban.Tasks, :task_claimed, broadcasted_task}
      assert broadcasted_task.id == updated_task.id
    end

    test "broadcasts :task_completed when completed_at is set", %{column: column} do
      {:ok, task} = Tasks.create_task(column, %{title: "Test task"})

      # Clear the create message
      assert_received {Kanban.Tasks, :task_created, _}

      completed_at = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, updated_task} =
        Tasks.update_task(task, %{status: :completed, completed_at: completed_at})

      # Should broadcast status_changed (not completed) because status changed first
      assert_received {Kanban.Tasks, :task_status_changed, broadcasted_task}
      assert broadcasted_task.id == updated_task.id
    end

    test "broadcasts :task_reviewed when review_status changes", %{column: column, user: user} do
      {:ok, task} = Tasks.create_task(column, %{title: "Test task"})

      # Clear the create message
      assert_received {Kanban.Tasks, :task_created, _}

      reviewed_at = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, updated_task} =
        Tasks.update_task(task, %{
          review_status: :approved,
          reviewed_by_id: user.id,
          reviewed_at: reviewed_at
        })

      assert_received {Kanban.Tasks, :task_reviewed, broadcasted_task}
      assert broadcasted_task.id == updated_task.id
      assert broadcasted_task.review_status == :approved
    end

    test "broadcasts :task_updated for general field changes", %{column: column} do
      {:ok, task} = Tasks.create_task(column, %{title: "Test task"})

      # Clear the create message
      assert_received {Kanban.Tasks, :task_created, _}

      {:ok, updated_task} = Tasks.update_task(task, %{title: "Updated title"})

      assert_received {Kanban.Tasks, :task_updated, broadcasted_task}
      assert broadcasted_task.id == updated_task.id
    end

    test "broadcasts :task_deleted when task is deleted", %{column: column} do
      {:ok, task} = Tasks.create_task(column, %{title: "Test task"})

      # Clear the create message
      assert_received {Kanban.Tasks, :task_created, _}

      {:ok, deleted_task} = Tasks.delete_task(task, Kanban.AccountsFixtures.user_fixture())

      assert_received {Kanban.Tasks, :task_deleted, broadcasted_task}
      assert broadcasted_task.id == deleted_task.id
    end

    test "broadcasts :task_moved when task is moved to different column", %{
      column: column,
      board: board
    } do
      column2 = column_fixture(board, %{name: "Another column"})
      {:ok, task} = Tasks.create_task(column, %{title: "Test task"})

      # Clear the create message
      assert_received {Kanban.Tasks, :task_created, _}

      {:ok, moved_task} = Tasks.move_task(task, column2, 0)

      assert_received {Kanban.Tasks, :task_moved, broadcasted_task}
      assert broadcasted_task.id == moved_task.id
    end

    test "also broadcasts a :create agent_event on the board-scoped agents topic for task_created",
         %{column: column, board: board} do
      Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{board.id}")
      {:ok, task} = Tasks.create_task(column, %{title: "New task"})

      assert_received {:agent_event, payload}
      assert payload.kind == :create
      assert payload.task_id == task.id
    end

    test "broadcasts :claim agent_event on the board-scoped agents topic when claimed_at is set",
         %{column: column, board: board} do
      {:ok, task} = Tasks.create_task(column, %{title: "Test task"})
      Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{board.id}")

      claimed_at = DateTime.utc_now() |> DateTime.truncate(:second)
      {:ok, _} = Tasks.update_task(task, %{claimed_at: claimed_at})

      assert_received {:agent_event, %{kind: :claim, task_id: task_id}}
      assert task_id == task.id
    end

    test "broadcasts :complete agent_event on the board-scoped agents topic when completed_at is set",
         %{column: column, board: board} do
      {:ok, task} = Tasks.create_task(column, %{title: "Test task"})
      Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{board.id}")

      {:ok, _} =
        Tasks.update_task(task, %{
          completed_at: DateTime.utc_now() |> DateTime.truncate(:second),
          completed_by_agent: "Codex"
        })

      assert_received {:agent_event, payload}
      assert payload.kind == :complete
      assert payload.agent_name == "Codex"
    end

    test "broadcasts :review agent_event on the board-scoped agents topic when review_status changes",
         %{column: column, user: user, board: board} do
      {:ok, task} = Tasks.create_task(column, %{title: "Test task"})
      Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{board.id}")

      {:ok, _} =
        Tasks.update_task(task, %{
          review_status: :approved,
          reviewed_by_id: user.id,
          reviewed_at: DateTime.utc_now() |> DateTime.truncate(:second)
        })

      assert_received {:agent_event, %{kind: :review}}
    end

    test "does NOT broadcast on the board-scoped agents topic for unrelated updates like :task_moved",
         %{column: column, board: board} do
      column2 = column_fixture(board, %{position: 1})
      {:ok, task} = Tasks.create_task(column, %{title: "Test task"})

      Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{board.id}")
      {:ok, _} = Tasks.move_task(task, column2, 0)

      refute_received {:agent_event, _}
    end

    test "includes telemetry data for broadcasts", %{column: column, board: board} do
      attach_telemetry([:kanban, :pubsub, :broadcast])

      {:ok, task} = Tasks.create_task(column, %{title: "Test task"})

      # Should receive telemetry event
      assert_received {:telemetry_event, [:kanban, :pubsub, :broadcast], %{count: 1},
                       %{event: :task_created, task_id: task_id, board_id: board_id}}

      assert task_id == task.id
      assert board_id == board.id
    end
  end

  describe "get_next_task/2" do
    setup do
      user = Kanban.AccountsFixtures.user_fixture()
      board = Kanban.BoardsFixtures.ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))
      doing_column = Enum.find(columns, &(&1.name == "Doing"))
      review_column = Enum.find(columns, &(&1.name == "Review"))

      %{
        user: user,
        board: board,
        ready_column: ready_column,
        doing_column: doing_column,
        review_column: review_column
      }
    end

    test "returns next available task from Ready column", %{
      ready_column: column,
      board: board,
      user: user
    } do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Next Task",
          "status" => "open",
          "created_by_id" => user.id
        })

      result = Tasks.get_next_task([], board.id)

      assert result.id == task.id
      assert result.title == "Next Task"
    end

    test "returns nil when no tasks available", %{board: board} do
      result = Tasks.get_next_task([], board.id)

      assert result == nil
    end

    test "excludes tasks with active claims", %{ready_column: column, board: board, user: user} do
      {:ok, _claimed_task} =
        Tasks.create_task(column, %{
          "title" => "Claimed Task",
          "status" => "in_progress",
          "claimed_at" => DateTime.utc_now(),
          "claim_expires_at" => DateTime.add(DateTime.utc_now(), 3600, :second),
          "created_by_id" => user.id
        })

      result = Tasks.get_next_task([], board.id)

      assert result == nil
    end

    test "includes tasks with expired claims", %{ready_column: column, board: board, user: user} do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Expired Task",
          "status" => "in_progress",
          "claimed_at" => DateTime.add(DateTime.utc_now(), -3600, :second),
          "claim_expires_at" => DateTime.add(DateTime.utc_now(), -60, :second),
          "created_by_id" => user.id
        })

      result = Tasks.get_next_task([], board.id)

      assert result.id == task.id
    end

    test "filters by agent capabilities", %{ready_column: column, board: board, user: user} do
      {:ok, _task1} =
        Tasks.create_task(column, %{
          "title" => "Requires Testing",
          "status" => "open",
          "required_capabilities" => ["testing", "devops"],
          "created_by_id" => user.id
        })

      {:ok, task2} =
        Tasks.create_task(column, %{
          "title" => "Requires Code Gen",
          "status" => "open",
          "required_capabilities" => ["code_generation"],
          "created_by_id" => user.id
        })

      result = Tasks.get_next_task(["code_generation", "testing"], board.id)

      assert result.id == task2.id
    end

    test "returns tasks with empty required_capabilities", %{
      ready_column: column,
      board: board,
      user: user
    } do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "No Requirements",
          "status" => "open",
          "required_capabilities" => [],
          "created_by_id" => user.id
        })

      result = Tasks.get_next_task([], board.id)

      assert result.id == task.id
    end

    test "orders by position in column", %{ready_column: column, board: board, user: user} do
      {:ok, task1} =
        Tasks.create_task(column, %{
          "title" => "Task 1",
          "status" => "open",
          "position" => 1,
          "created_by_id" => user.id
        })

      {:ok, _task2} =
        Tasks.create_task(column, %{
          "title" => "Task 2",
          "status" => "open",
          "position" => 0,
          "created_by_id" => user.id
        })

      result = Tasks.get_next_task([], board.id)

      # Task 1 is created first, so it gets position 0 and should be returned first
      assert result.id == task1.id
    end

    test "orders by priority first (critical > high > medium > low), then position", %{
      ready_column: column,
      board: board,
      user: user
    } do
      # Create tasks with all priority levels in random order
      # This ensures we're not relying on creation order
      {:ok, low_task} =
        Tasks.create_task(column, %{
          "title" => "Low Priority Task",
          "status" => "open",
          "priority" => "low",
          "created_by_id" => user.id
        })

      {:ok, medium_task} =
        Tasks.create_task(column, %{
          "title" => "Medium Priority Task",
          "status" => "open",
          "priority" => "medium",
          "created_by_id" => user.id
        })

      {:ok, critical_task} =
        Tasks.create_task(column, %{
          "title" => "Critical Priority Task",
          "status" => "open",
          "priority" => "critical",
          "created_by_id" => user.id
        })

      {:ok, high_task} =
        Tasks.create_task(column, %{
          "title" => "High Priority Task",
          "status" => "open",
          "priority" => "high",
          "created_by_id" => user.id
        })

      done_column =
        board
        |> Kanban.Columns.list_columns()
        |> Enum.find(&(&1.name == "Done"))

      # Test 1: Critical should be returned first
      result1 = Tasks.get_next_task([], board.id)
      assert result1.id == critical_task.id
      assert result1.priority == :critical
      Tasks.move_task(critical_task, done_column, 0)

      # Test 2: High should be returned next
      result2 = Tasks.get_next_task([], board.id)
      assert result2.id == high_task.id
      assert result2.priority == :high
      Tasks.move_task(high_task, done_column, 1)

      # Test 3: Medium should be returned next
      result3 = Tasks.get_next_task([], board.id)
      assert result3.id == medium_task.id
      assert result3.priority == :medium
      Tasks.move_task(medium_task, done_column, 2)

      # Test 4: Low should be returned last
      result4 = Tasks.get_next_task([], board.id)
      assert result4.id == low_task.id
      assert result4.priority == :low
    end

    test "orders by position when priorities are equal (selects task higher in Ready column)", %{
      ready_column: column,
      board: board,
      user: user
    } do
      # Create multiple tasks with the same priority
      # Position 0 = top of column, position 2 = bottom of column
      {:ok, high_task1} =
        Tasks.create_task(column, %{
          "title" => "High Priority Task 1 (top of column, position 0)",
          "status" => "open",
          "priority" => "high",
          "created_by_id" => user.id
        })

      {:ok, high_task2} =
        Tasks.create_task(column, %{
          "title" => "High Priority Task 2 (middle of column, position 1)",
          "status" => "open",
          "priority" => "high",
          "created_by_id" => user.id
        })

      {:ok, high_task3} =
        Tasks.create_task(column, %{
          "title" => "High Priority Task 3 (bottom of column, position 2)",
          "status" => "open",
          "priority" => "high",
          "created_by_id" => user.id
        })

      done_column =
        board
        |> Kanban.Columns.list_columns()
        |> Enum.find(&(&1.name == "Done"))

      # Should return task at top of column (position 0) first
      result1 = Tasks.get_next_task([], board.id)
      assert result1.id == high_task1.id
      assert result1.position == 0, "First task should be at position 0 (top of column)"
      Tasks.move_task(high_task1, done_column, 0)

      # Should return task that was originally at position 1 next
      # Note: After moving task1, positions may have been reordered
      result2 = Tasks.get_next_task([], board.id)
      assert result2.id == high_task2.id
      Tasks.move_task(high_task2, done_column, 1)

      # Should return task that was originally at position 2 last
      result3 = Tasks.get_next_task([], board.id)
      assert result3.id == high_task3.id
    end

    test "never returns lower priority when higher priority exists", %{
      ready_column: column,
      board: board,
      user: user
    } do
      # Create one critical and multiple low priority tasks
      {:ok, _low_task1} =
        Tasks.create_task(column, %{
          "title" => "Low Priority Task 1",
          "status" => "open",
          "priority" => "low",
          "created_by_id" => user.id
        })

      {:ok, _low_task2} =
        Tasks.create_task(column, %{
          "title" => "Low Priority Task 2",
          "status" => "open",
          "priority" => "low",
          "created_by_id" => user.id
        })

      {:ok, _medium_task} =
        Tasks.create_task(column, %{
          "title" => "Medium Priority Task",
          "status" => "open",
          "priority" => "medium",
          "created_by_id" => user.id
        })

      {:ok, critical_task} =
        Tasks.create_task(column, %{
          "title" => "Critical Priority Task",
          "status" => "open",
          "priority" => "critical",
          "created_by_id" => user.id
        })

      # Even though critical was created last (highest position),
      # it should still be returned first
      result = Tasks.get_next_task([], board.id)
      assert result.id == critical_task.id
      assert result.priority == :critical
    end

    test "excludes tasks with incomplete dependencies", %{
      ready_column: column,
      board: board,
      user: user
    } do
      {:ok, dependency_task} =
        Tasks.create_task(column, %{
          "title" => "Dependency",
          "status" => "open",
          "created_by_id" => user.id
        })

      {:ok, _blocked_task} =
        Tasks.create_task(column, %{
          "title" => "Blocked Task",
          "status" => "open",
          "dependencies" => [dependency_task.identifier],
          "created_by_id" => user.id
        })

      result = Tasks.get_next_task([], board.id)

      assert result.id == dependency_task.id
    end

    test "includes tasks with completed dependencies", %{
      ready_column: column,
      board: board,
      user: user
    } do
      {:ok, dependency_task} =
        Tasks.create_task(column, %{
          "title" => "Dependency",
          "status" => "completed",
          "completed_at" => DateTime.utc_now(),
          "created_by_id" => user.id
        })

      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Unblocked Task",
          "status" => "open",
          "dependencies" => [dependency_task.identifier],
          "created_by_id" => user.id
        })

      result = Tasks.get_next_task([], board.id)

      assert result.id == task.id
    end

    test "excludes tasks with key_file conflicts in Doing column", %{
      ready_column: ready_column,
      doing_column: doing_column,
      board: board,
      user: user
    } do
      {:ok, _active_task} =
        Tasks.create_task(doing_column, %{
          "title" => "Active Task",
          "status" => "in_progress",
          "key_files" => [%{"file_path" => "lib/test.ex", "note" => "Main file", "position" => 0}],
          "created_by_id" => user.id
        })

      {:ok, _conflicting_task} =
        Tasks.create_task(ready_column, %{
          "title" => "Conflicting Task",
          "status" => "open",
          "key_files" => [%{"file_path" => "lib/test.ex", "note" => "Same file", "position" => 0}],
          "created_by_id" => user.id
        })

      {:ok, task} =
        Tasks.create_task(ready_column, %{
          "title" => "Non-conflicting Task",
          "status" => "open",
          "key_files" => [
            %{"file_path" => "lib/other.ex", "note" => "Different file", "position" => 0}
          ],
          "created_by_id" => user.id
        })

      result = Tasks.get_next_task([], board.id)

      assert result.id == task.id
    end

    test "never returns goals as next task", %{ready_column: column, board: board, user: user} do
      # Create a goal in Ready column
      {:ok, _goal} =
        Tasks.create_task(column, %{
          "title" => "Test Goal",
          "type" => "goal",
          "status" => "open",
          "created_by_id" => user.id
        })

      # Create a work task in Ready column
      {:ok, work_task} =
        Tasks.create_task(column, %{
          "title" => "Work Task",
          "type" => "work",
          "status" => "open",
          "created_by_id" => user.id
        })

      result = Tasks.get_next_task([], board.id)

      # Should return the work task, not the goal
      assert result.id == work_task.id
      assert result.type == :work
    end

    test "returns nil when only goals are available", %{
      ready_column: column,
      board: board,
      user: user
    } do
      # Create only a goal in Ready column
      {:ok, _goal} =
        Tasks.create_task(column, %{
          "title" => "Test Goal",
          "type" => "goal",
          "status" => "open",
          "created_by_id" => user.id
        })

      result = Tasks.get_next_task([], board.id)

      # Should return nil since goals cannot be claimed
      assert result == nil
    end
  end

  describe "claim_next_task/3" do
    setup do
      user = Kanban.AccountsFixtures.user_fixture()
      board = Kanban.BoardsFixtures.ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))
      doing_column = Enum.find(columns, &(&1.name == "Doing"))

      %{user: user, board: board, ready_column: ready_column, doing_column: doing_column}
    end

    test "atomically claims next available task", %{
      ready_column: column,
      board: board,
      user: user,
      doing_column: doing_column
    } do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task to Claim",
          "status" => "open",
          "created_by_id" => user.id
        })

      {:ok, result, _hook_info} = Tasks.claim_next_task([], user, board.id)

      assert result.id == task.id
      assert result.status == :in_progress
      assert result.column_id == doing_column.id
      assert result.assigned_to_id == user.id
      assert result.claimed_at != nil
      assert result.claim_expires_at != nil
    end

    test "returns error when no tasks available", %{board: board, user: user} do
      result = Tasks.claim_next_task([], user, board.id)

      assert result == {:error, :no_tasks_available}
    end

    test "prevents double claiming", %{ready_column: column, board: board, user: user} do
      {:ok, _task} =
        Tasks.create_task(column, %{
          "title" => "Only Task",
          "status" => "open",
          "created_by_id" => user.id
        })

      user2 = Kanban.AccountsFixtures.user_fixture()
      {:ok, _} = Kanban.Boards.add_user_to_board(board, user2, :modify, user)

      {:ok, _result1, _hook_info} = Tasks.claim_next_task([], user, board.id)
      result2 = Tasks.claim_next_task([], user2, board.id)

      assert result2 == {:error, :no_tasks_available}
    end

    test "sets claim expiration to 60 minutes", %{ready_column: column, board: board, user: user} do
      {:ok, _task} =
        Tasks.create_task(column, %{
          "title" => "Task",
          "status" => "open",
          "created_by_id" => user.id
        })

      now = DateTime.utc_now()
      {:ok, result, _hook_info} = Tasks.claim_next_task([], user, board.id)

      expires_at = result.claim_expires_at
      diff = DateTime.diff(expires_at, now, :second)

      assert diff >= 3590
      assert diff <= 3610
    end

    test "respects capability requirements", %{ready_column: column, board: board, user: user} do
      {:ok, _task} =
        Tasks.create_task(column, %{
          "title" => "Requires Deployment",
          "status" => "open",
          "required_capabilities" => ["devops"],
          "created_by_id" => user.id
        })

      result = Tasks.claim_next_task(["code_generation"], user, board.id)

      assert result == {:error, :no_tasks_available}
    end

    test "cannot claim a goal by identifier", %{ready_column: column, board: board, user: user} do
      {:ok, goal} =
        Tasks.create_task(column, %{
          "title" => "Test Goal",
          "type" => "goal",
          "status" => "open",
          "created_by_id" => user.id
        })

      result = Tasks.claim_next_task([], user, board.id, goal.identifier)

      assert result == {:error, :no_tasks_available}
    end

    test "cannot claim a goal without specifying identifier", %{
      ready_column: column,
      board: board,
      user: user
    } do
      {:ok, _goal} =
        Tasks.create_task(column, %{
          "title" => "Test Goal",
          "type" => "goal",
          "status" => "open",
          "created_by_id" => user.id
        })

      result = Tasks.claim_next_task([], user, board.id)

      assert result == {:error, :no_tasks_available}
    end
  end

  describe "unclaim_task/3" do
    setup do
      user = Kanban.AccountsFixtures.user_fixture()
      board = Kanban.BoardsFixtures.ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))
      doing_column = Enum.find(columns, &(&1.name == "Doing"))

      {:ok, task} =
        Tasks.create_task(doing_column, %{
          "title" => "Claimed Task",
          "status" => "in_progress",
          "claimed_at" => DateTime.utc_now(),
          "claim_expires_at" => DateTime.add(DateTime.utc_now(), 3600, :second),
          "assigned_to_id" => user.id,
          "created_by_id" => user.id
        })

      %{
        user: user,
        board: board,
        ready_column: ready_column,
        doing_column: doing_column,
        task: task
      }
    end

    test "releases claimed task back to Ready column", %{
      task: task,
      user: user,
      ready_column: ready_column
    } do
      {:ok, result} = Tasks.unclaim_task(task, user)

      assert result.status == :open
      assert result.column_id == ready_column.id
      assert result.assigned_to_id == nil
      assert result.claimed_at == nil
      assert result.claim_expires_at == nil
    end

    test "accepts optional reason parameter", %{task: task, user: user} do
      {:ok, result} = Tasks.unclaim_task(task, user, "task too complex")

      assert result.status == :open
    end

    test "returns error when unclaiming someone else's task", %{task: task} do
      other_user = Kanban.AccountsFixtures.user_fixture()

      result = Tasks.unclaim_task(task, other_user)

      assert result == {:error, :not_authorized}
    end

    test "returns error when task is not claimed", %{ready_column: column, user: user} do
      {:ok, open_task} =
        Tasks.create_task(column, %{
          "title" => "Open Task",
          "status" => "open",
          "created_by_id" => user.id
        })

      result = Tasks.unclaim_task(open_task, user)

      assert result == {:error, :not_claimed}
    end

    test "sets a valid position when unclaiming task", %{
      task: task,
      user: user,
      ready_column: ready_column
    } do
      {:ok, unclaimed_task} = Tasks.unclaim_task(task, user)

      assert unclaimed_task.column_id == ready_column.id
      assert unclaimed_task.position != nil
      assert unclaimed_task.position >= 0
    end

    test "places task at end of Ready column when unclaiming", %{
      task: task,
      user: user,
      ready_column: ready_column
    } do
      existing_task_count =
        from(t in Kanban.Tasks.Task,
          where: t.column_id == ^ready_column.id,
          select: count(t.id)
        )
        |> Kanban.Repo.one()

      {:ok, unclaimed_task} = Tasks.unclaim_task(task, user)

      assert unclaimed_task.position == existing_task_count
    end

    test "maintains unique positions when unclaiming multiple tasks", %{
      ready_column: ready_column,
      user: user
    } do
      doing_column =
        from(c in Kanban.Columns.Column,
          where: c.board_id == ^ready_column.board_id and c.name == "Doing"
        )
        |> Kanban.Repo.one()

      {:ok, task1} =
        Tasks.create_task(doing_column, %{
          "title" => "Task 1",
          "status" => "in_progress",
          "created_by_id" => user.id,
          "claimed_at" => DateTime.utc_now(),
          "assigned_to_id" => user.id
        })

      {:ok, task2} =
        Tasks.create_task(doing_column, %{
          "title" => "Task 2",
          "status" => "in_progress",
          "created_by_id" => user.id,
          "claimed_at" => DateTime.utc_now(),
          "assigned_to_id" => user.id
        })

      {:ok, unclaimed_task1} = Tasks.unclaim_task(task1, user)
      {:ok, unclaimed_task2} = Tasks.unclaim_task(task2, user)

      assert unclaimed_task1.column_id == ready_column.id
      assert unclaimed_task2.column_id == ready_column.id
      assert unclaimed_task1.position != unclaimed_task2.position

      positions =
        from(t in Kanban.Tasks.Task,
          where: t.column_id == ^ready_column.id,
          select: t.position,
          order_by: t.position
        )
        |> Kanban.Repo.all()

      assert positions == Enum.uniq(positions), "All positions should be unique"
    end

    test "does not cause unique constraint violation when unclaiming", %{
      task: task,
      user: user,
      ready_column: ready_column
    } do
      {:ok, existing_task} =
        Tasks.create_task(ready_column, %{
          "title" => "Existing Task in Ready",
          "status" => "open",
          "created_by_id" => user.id
        })

      result = Tasks.unclaim_task(task, user)

      assert {:ok, unclaimed_task} = result
      assert unclaimed_task.column_id == ready_column.id
      assert unclaimed_task.position != existing_task.position
    end
  end

  describe "circular dependency detection" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      %{user: user, board: board, column: column}
    end

    test "prevents task from depending on itself", %{column: column} do
      {:ok, task1} =
        Tasks.create_task(column, %{
          "title" => "Task 1"
        })

      changeset = Kanban.Tasks.Task.changeset(task1, %{dependencies: [task1.identifier]})

      refute changeset.valid?
      assert "cannot depend on itself" in errors_on(changeset).dependencies
    end

    test "prevents simple circular dependency (A->B->A)", %{column: column} do
      {:ok, task1} =
        Tasks.create_task(column, %{
          "title" => "Task 1"
        })

      {:ok, task2} =
        Tasks.create_task(column, %{
          "title" => "Task 2",
          "dependencies" => [task1.identifier]
        })

      result = Tasks.update_task(task1, %{dependencies: [task2.identifier]})

      assert {:error, changeset} = result
      assert "creates a circular dependency" in errors_on(changeset).dependencies
    end

    test "prevents complex circular dependency (A->B->C->A)", %{column: column} do
      {:ok, task1} =
        Tasks.create_task(column, %{
          "title" => "Task 1"
        })

      {:ok, task2} =
        Tasks.create_task(column, %{
          "title" => "Task 2",
          "dependencies" => [task1.identifier]
        })

      {:ok, task3} =
        Tasks.create_task(column, %{
          "title" => "Task 3",
          "dependencies" => [task2.identifier]
        })

      result = Tasks.update_task(task1, %{dependencies: [task3.identifier]})

      assert {:error, changeset} = result
      assert "creates a circular dependency" in errors_on(changeset).dependencies
    end

    test "allows valid dependency chains without cycles", %{column: column} do
      {:ok, task1} =
        Tasks.create_task(column, %{
          "title" => "Task 1"
        })

      {:ok, task2} =
        Tasks.create_task(column, %{
          "title" => "Task 2",
          "dependencies" => [task1.identifier]
        })

      {:ok, task3} =
        Tasks.create_task(column, %{
          "title" => "Task 3",
          "dependencies" => [task2.identifier]
        })

      assert task3.dependencies == [task2.identifier]
      assert task2.dependencies == [task1.identifier]
    end

    test "allows task to depend on task that has no dependencies", %{column: column} do
      {:ok, task1} =
        Tasks.create_task(column, %{
          "title" => "Task W26"
        })

      result =
        Tasks.create_task(column, %{
          "title" => "Task W27",
          "dependencies" => [task1.identifier]
        })

      assert {:ok, task2} = result
      assert task2.dependencies == [task1.identifier]
    end

    test "allows task to depend on task that itself has dependencies", %{column: column} do
      {:ok, task_w25} =
        Tasks.create_task(column, %{
          "title" => "Task W25"
        })

      {:ok, task_w26} =
        Tasks.create_task(column, %{
          "title" => "Task W26",
          "dependencies" => [task_w25.identifier]
        })

      result =
        Tasks.create_task(column, %{
          "title" => "Task W27",
          "dependencies" => [task_w26.identifier]
        })

      assert {:ok, task_w27} = result
      assert task_w27.dependencies == [task_w26.identifier]
    end

    test "cross-board duplicate identifiers do not cause false circular dependency", %{
      column: column,
      user: user
    } do
      # Board 1: task_a (W1), task_b (W2) — no deps between them
      {:ok, task_a} = Tasks.create_task(column, %{"title" => "Task A"})
      {:ok, task_b} = Tasks.create_task(column, %{"title" => "Task B"})

      # Board 2: identifiers auto-generated to W1, W2 (same as Board 1)
      other_board = board_fixture(user, %{name: "Other Board"})
      other_column = column_fixture(other_board)
      {:ok, other_w1} = Tasks.create_task(other_column, %{"title" => "Other W1"})
      {:ok, other_w2} = Tasks.create_task(other_column, %{"title" => "Other W2"})

      # Verify identifiers collide across boards
      assert other_w1.identifier == task_a.identifier
      assert other_w2.identifier == task_b.identifier

      # Create a dependency on Board 2: other_w2 -> other_w1
      {:ok, _} = Tasks.update_task(other_w2, %{dependencies: [other_w1.identifier]})

      # Now on Board 1, task_a (W1) depending on task_b (W2) should NOT be circular
      # The W2->W1 dependency exists only on Board 2
      result = Tasks.update_task(task_a, %{dependencies: [task_b.identifier]})

      assert {:ok, updated_task} = result
      assert updated_task.dependencies == [task_b.identifier]
    end

    test "cross-board deps in goals do not cause false circular dependency", %{
      column: column,
      user: user
    } do
      # Board 1: Goal A with child tasks, Goal B with child task
      {:ok, %{child_tasks: [child_a1, child_a2]}} =
        Tasks.create_goal_with_tasks(
          column,
          %{title: "Goal A", priority: :medium},
          [
            %{title: "Child A1", priority: :medium},
            %{title: "Child A2", priority: :medium}
          ]
        )

      {:ok, %{child_tasks: [child_b1]}} =
        Tasks.create_goal_with_tasks(
          column,
          %{title: "Goal B", priority: :medium},
          [%{title: "Child B1", priority: :medium}]
        )

      # Board 2: create matching goal structure to get same identifiers
      other_board = board_fixture(user, %{name: "Other Board 2"})
      other_column = column_fixture(other_board)

      {:ok, %{child_tasks: [dup_a1, dup_a2]}} =
        Tasks.create_goal_with_tasks(
          other_column,
          %{title: "Dup Goal A", priority: :medium},
          [
            %{title: "Dup A1", priority: :medium},
            %{title: "Dup A2", priority: :medium}
          ]
        )

      {:ok, %{child_tasks: [dup_b1]}} =
        Tasks.create_goal_with_tasks(
          other_column,
          %{title: "Dup Goal B", priority: :medium},
          [%{title: "Dup B1", priority: :medium}]
        )

      # Verify identifiers match across boards
      assert dup_a1.identifier == child_a1.identifier
      assert dup_a2.identifier == child_a2.identifier
      assert dup_b1.identifier == child_b1.identifier

      # Create cross-board dependencies that point back to child_a1's identifier
      {:ok, _} = Tasks.update_task(dup_a2, %{dependencies: [dup_a1.identifier]})
      {:ok, _} = Tasks.update_task(dup_b1, %{dependencies: [dup_a1.identifier]})

      # On Board 1, child_a1 depending on both child_a2 (same goal) and child_b1 (diff goal)
      # should succeed — the "cycles" only exist cross-board
      result =
        Tasks.update_task(child_a1, %{
          dependencies: [child_a2.identifier, child_b1.identifier]
        })

      assert {:ok, updated} = result
      assert child_a2.identifier in updated.dependencies
      assert child_b1.identifier in updated.dependencies
    end
  end

  describe "auto-blocking on task creation" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      %{user: user, board: board, column: column}
    end

    test "task is blocked when created with incomplete dependencies", %{column: column} do
      {:ok, dep_task} =
        Tasks.create_task(column, %{
          "title" => "Dependency Task",
          "status" => "open"
        })

      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task with dependency",
          "dependencies" => [dep_task.identifier]
        })

      refreshed_task = Tasks.get_task!(task.id)
      assert refreshed_task.status == :blocked
    end

    test "task remains open when created with completed dependencies", %{
      column: column,
      user: user
    } do
      {:ok, dep_task} =
        Tasks.create_task(column, %{
          "title" => "Dependency Task",
          "status" => "completed",
          "completed_at" => DateTime.utc_now(),
          "created_by_id" => user.id
        })

      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task with completed dependency",
          "dependencies" => [dep_task.identifier]
        })

      refreshed_task = Tasks.get_task!(task.id)
      assert refreshed_task.status == :open
    end

    test "task remains open when created without dependencies", %{column: column} do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task without dependencies"
        })

      assert task.status == :open
    end

    test "task is blocked when some dependencies are incomplete", %{column: column, user: user} do
      {:ok, completed_dep} =
        Tasks.create_task(column, %{
          "title" => "Completed Dependency",
          "status" => "completed",
          "completed_at" => DateTime.utc_now(),
          "created_by_id" => user.id
        })

      {:ok, incomplete_dep} =
        Tasks.create_task(column, %{
          "title" => "Incomplete Dependency",
          "status" => "open"
        })

      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task with mixed dependencies",
          "dependencies" => [completed_dep.identifier, incomplete_dep.identifier]
        })

      refreshed_task = Tasks.get_task!(task.id)
      assert refreshed_task.status == :blocked
    end
  end

  describe "auto-blocking on task update" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      %{user: user, board: board, column: column}
    end

    test "task becomes blocked when dependencies are added", %{column: column} do
      {:ok, dep_task} =
        Tasks.create_task(column, %{
          "title" => "Dependency Task",
          "status" => "open"
        })

      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task",
          "status" => "open"
        })

      assert task.status == :open

      {:ok, updated_task} = Tasks.update_task(task, %{dependencies: [dep_task.identifier]})
      refreshed_task = Tasks.get_task!(updated_task.id)

      assert refreshed_task.status == :blocked
    end

    test "task remains open when all dependencies are completed", %{column: column, user: user} do
      {:ok, dep_task} =
        Tasks.create_task(column, %{
          "title" => "Dependency Task",
          "status" => "completed",
          "completed_at" => DateTime.utc_now(),
          "created_by_id" => user.id
        })

      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task",
          "status" => "open"
        })

      {:ok, updated_task} = Tasks.update_task(task, %{dependencies: [dep_task.identifier]})
      refreshed_task = Tasks.get_task!(updated_task.id)

      assert refreshed_task.status == :open
    end

    test "completed task does not change status when dependencies are added", %{
      column: column,
      user: user
    } do
      {:ok, dep_task} =
        Tasks.create_task(column, %{
          "title" => "Dependency Task",
          "status" => "open"
        })

      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task",
          "status" => "completed",
          "completed_at" => DateTime.utc_now(),
          "created_by_id" => user.id
        })

      assert task.status == :completed

      {:ok, updated_task} = Tasks.update_task(task, %{dependencies: [dep_task.identifier]})

      assert updated_task.status == :completed
    end
  end

  describe "auto-unblocking when dependencies complete" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      ready_column = column_fixture(board, %{name: "Ready"})
      review_column = column_fixture(board, %{name: "Review"})
      done_column = column_fixture(board, %{name: "Done"})

      %{
        user: user,
        board: board,
        ready_column: ready_column,
        review_column: review_column,
        done_column: done_column
      }
    end

    test "unblocks dependent task when dependency is completed", %{
      ready_column: ready_column,
      review_column: review_column,
      user: user
    } do
      {:ok, dep_task} =
        Tasks.create_task(ready_column, %{
          "title" => "Dependency Task",
          "identifier" => "W220",
          "status" => "open",
          "created_by_id" => user.id
        })

      {:ok, blocked_task} =
        Tasks.create_task(ready_column, %{
          "title" => "Blocked Task",
          "dependencies" => [dep_task.identifier]
        })

      refreshed_blocked = Tasks.get_task!(blocked_task.id)
      assert refreshed_blocked.status == :blocked

      {:ok, moved_dep} = Tasks.move_task(dep_task, review_column, 0)
      {:ok, _} = Tasks.mark_done(moved_dep, user)

      final_task = Tasks.get_task!(blocked_task.id)
      assert final_task.status == :open
    end

    test "unblocks multiple dependent tasks", %{
      ready_column: ready_column,
      review_column: review_column,
      user: user
    } do
      {:ok, dep_task} =
        Tasks.create_task(ready_column, %{
          "title" => "Dependency Task",
          "identifier" => "W222",
          "status" => "open",
          "created_by_id" => user.id
        })

      {:ok, blocked_task1} =
        Tasks.create_task(ready_column, %{
          "title" => "Blocked Task 1",
          "dependencies" => [dep_task.identifier]
        })

      {:ok, blocked_task2} =
        Tasks.create_task(ready_column, %{
          "title" => "Blocked Task 2",
          "dependencies" => [dep_task.identifier]
        })

      assert Tasks.get_task!(blocked_task1.id).status == :blocked
      assert Tasks.get_task!(blocked_task2.id).status == :blocked

      {:ok, moved_dep} = Tasks.move_task(dep_task, review_column, 0)
      {:ok, _} = Tasks.mark_done(moved_dep, user)

      assert Tasks.get_task!(blocked_task1.id).status == :open
      assert Tasks.get_task!(blocked_task2.id).status == :open
    end

    test "task remains blocked if other dependencies are incomplete", %{
      ready_column: ready_column,
      review_column: review_column,
      user: user
    } do
      {:ok, dep_task1} =
        Tasks.create_task(ready_column, %{
          "title" => "Dependency Task 1",
          "identifier" => "W225",
          "status" => "open",
          "created_by_id" => user.id
        })

      {:ok, dep_task2} =
        Tasks.create_task(ready_column, %{
          "title" => "Dependency Task 2",
          "status" => "open"
        })

      {:ok, blocked_task} =
        Tasks.create_task(ready_column, %{
          "title" => "Blocked Task",
          "dependencies" => [dep_task1.identifier, dep_task2.identifier]
        })

      assert Tasks.get_task!(blocked_task.id).status == :blocked

      {:ok, moved_dep} = Tasks.move_task(dep_task1, review_column, 0)
      {:ok, _} = Tasks.mark_done(moved_dep, user)

      final_task = Tasks.get_task!(blocked_task.id)
      assert final_task.status == :blocked
    end

    test "unblocks dependent task when status updated to completed via update_task", %{
      ready_column: ready_column
    } do
      {:ok, dep_task} =
        Tasks.create_task(ready_column, %{
          "title" => "Dependency Task",
          "status" => "open"
        })

      {:ok, blocked_task} =
        Tasks.create_task(ready_column, %{
          "title" => "Blocked Task",
          "dependencies" => [dep_task.identifier]
        })

      assert Tasks.get_task!(blocked_task.id).status == :blocked

      # Update the dependency task's status to completed (simulating UI update)
      {:ok, _completed_dep} =
        Tasks.update_task(dep_task, %{status: :completed, completed_at: DateTime.utc_now()})

      # Dependent task should now be unblocked
      final_task = Tasks.get_task!(blocked_task.id)
      assert final_task.status == :open
    end
  end

  describe "get_dependency_tree/1" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      %{user: user, board: board, column: column}
    end

    test "returns empty dependencies for task without dependencies", %{column: column} do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task",
          "identifier" => "W230"
        })

      tree = Tasks.get_dependency_tree(task)

      assert tree.task.id == task.id
      assert tree.dependencies == []
    end

    test "returns single level dependency tree", %{column: column} do
      {:ok, dep_task} =
        Tasks.create_task(column, %{
          "title" => "Dependency",
          "identifier" => "W231"
        })

      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task",
          "dependencies" => [dep_task.identifier]
        })

      tree = Tasks.get_dependency_tree(task)

      assert tree.task.id == task.id
      assert length(tree.dependencies) == 1
      assert hd(tree.dependencies).task.id == dep_task.id
    end

    test "returns nested dependency tree", %{column: column} do
      {:ok, dep1} =
        Tasks.create_task(column, %{
          "title" => "Dependency 1",
          "identifier" => "W233"
        })

      {:ok, dep2} =
        Tasks.create_task(column, %{
          "title" => "Dependency 2",
          "dependencies" => [dep1.identifier]
        })

      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task",
          "dependencies" => [dep2.identifier]
        })

      tree = Tasks.get_dependency_tree(task)

      assert tree.task.id == task.id
      assert length(tree.dependencies) == 1

      dep2_tree = hd(tree.dependencies)
      assert dep2_tree.task.id == dep2.id
      assert length(dep2_tree.dependencies) == 1
      assert hd(dep2_tree.dependencies).task.id == dep1.id
    end

    test "returns tree with multiple dependencies at each level", %{column: column} do
      {:ok, dep1} =
        Tasks.create_task(column, %{
          "title" => "Dependency 1",
          "identifier" => "W236"
        })

      {:ok, dep2} =
        Tasks.create_task(column, %{
          "title" => "Dependency 2",
          "identifier" => "W237"
        })

      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task",
          "dependencies" => [dep1.identifier, dep2.identifier]
        })

      tree = Tasks.get_dependency_tree(task)

      assert tree.task.id == task.id
      assert length(tree.dependencies) == 2

      dep_ids = Enum.map(tree.dependencies, & &1.task.id)
      assert dep1.id in dep_ids
      assert dep2.id in dep_ids
    end
  end

  describe "get_dependent_tasks/1" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      %{user: user, board: board, column: column}
    end

    test "returns empty list for task with no dependents", %{column: column} do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task",
          "identifier" => "W240"
        })

      dependents = Tasks.get_dependent_tasks(task)

      assert dependents == []
    end

    test "returns single dependent task", %{column: column} do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task",
          "identifier" => "W241"
        })

      {:ok, dependent} =
        Tasks.create_task(column, %{
          "title" => "Dependent",
          "dependencies" => [task.identifier]
        })

      dependents = Tasks.get_dependent_tasks(task)

      assert length(dependents) == 1
      assert hd(dependents).id == dependent.id
    end

    test "returns multiple dependent tasks", %{column: column} do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task",
          "identifier" => "W243"
        })

      {:ok, dependent1} =
        Tasks.create_task(column, %{
          "title" => "Dependent 1",
          "dependencies" => [task.identifier]
        })

      {:ok, dependent2} =
        Tasks.create_task(column, %{
          "title" => "Dependent 2",
          "dependencies" => [task.identifier]
        })

      dependents = Tasks.get_dependent_tasks(task)

      assert length(dependents) == 2

      dependent_ids = Enum.map(dependents, & &1.id)
      assert dependent1.id in dependent_ids
      assert dependent2.id in dependent_ids
    end

    test "does not return tasks that depend on other tasks", %{column: column} do
      {:ok, task1} =
        Tasks.create_task(column, %{
          "title" => "Task 1",
          "identifier" => "W246"
        })

      {:ok, task2} =
        Tasks.create_task(column, %{
          "title" => "Task 2",
          "identifier" => "W247"
        })

      {:ok, _dependent} =
        Tasks.create_task(column, %{
          "title" => "Dependent",
          "dependencies" => [task2.identifier]
        })

      dependents = Tasks.get_dependent_tasks(task1)

      assert dependents == []
    end
  end

  describe "delete_task/2 with dependencies" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      %{user: user, board: board, column: column}
    end

    test "prevents deletion of task with dependent tasks", %{column: column} do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task",
          "identifier" => "W250"
        })

      {:ok, _dependent} =
        Tasks.create_task(column, %{
          "title" => "Dependent",
          "dependencies" => [task.identifier]
        })

      result = Tasks.delete_task(task, Kanban.AccountsFixtures.user_fixture())

      assert result == {:error, :has_dependents}
      assert Tasks.get_task!(task.id)
    end

    test "allows deletion of task without dependents", %{column: column} do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task",
          "identifier" => "W252"
        })

      result = Tasks.delete_task(task, Kanban.AccountsFixtures.user_fixture())

      assert {:ok, _deleted} = result

      assert_raise Ecto.NoResultsError, fn ->
        Tasks.get_task!(task.id)
      end
    end

    test "allows deletion when only dependent task is archived", %{column: column} do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Dep Target",
          "identifier" => "W260"
        })

      {:ok, dependent} =
        Tasks.create_task(column, %{
          "title" => "Archived Dependent",
          "dependencies" => [task.identifier]
        })

      {:ok, _archived} = Tasks.archive_task(dependent)

      assert {:ok, _deleted} = Tasks.delete_task(task, Kanban.AccountsFixtures.user_fixture())
    end

    test "allows deletion of task that depends on other tasks", %{column: column} do
      {:ok, dep_task} =
        Tasks.create_task(column, %{
          "title" => "Dependency",
          "identifier" => "W253"
        })

      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task",
          "identifier" => "W254",
          "dependencies" => [dep_task.identifier]
        })

      result = Tasks.delete_task(task, Kanban.AccountsFixtures.user_fixture())

      assert {:ok, _deleted} = result
      assert Tasks.get_task!(dep_task.id)
    end
  end

  describe "positioning excludes archived tasks" do
    test "moving a task into a column with archived tasks leaves archived positions untouched" do
      user = user_fixture()
      board = board_fixture(user)
      src = column_fixture(board, %{name: "Src", position: 0})
      dst = column_fixture(board, %{name: "Dst", position: 1})

      # Archived tasks occupy low positions 0..4 in the destination column.
      archived =
        for p <- 0..4 do
          dst |> task_fixture(%{title: "Arch #{p}"}) |> archive_at!(p)
        end

      mover = task_fixture(src, %{title: "Mover"})

      {:ok, _} = Tasks.move_task(mover, dst, 0)

      # The archived rows must NOT be renumbered by the live insert.
      for {t, p} <- Enum.zip(archived, 0..4) do
        assert Tasks.get_task!(t.id).position == p,
               "archived task expected to stay at position #{p}"
      end

      # The moved (live) task lands at position 0 — allowed alongside the
      # archived task at 0 because the unique index is partial on archived_at.
      assert Tasks.get_task!(mover.id).position == 0
    end

    test "reorder_tasks/2 leaves archived tasks' positions untouched" do
      user = user_fixture()
      board = board_fixture(user)
      col = column_fixture(board, %{name: "Col", position: 0})

      # Archived tasks occupying positions 0,1 in the column.
      archived =
        for p <- 0..1 do
          col |> task_fixture(%{title: "Arch #{p}"}) |> archive_at!(p)
        end

      live1 = task_fixture(col, %{title: "Live 1"})
      live2 = task_fixture(col, %{title: "Live 2"})
      live3 = task_fixture(col, %{title: "Live 3"})

      # Same-column reorder of the live tasks (reverse order).
      :ok = Tasks.reorder_tasks(col, [live3.id, live2.id, live1.id])

      for {t, p} <- Enum.zip(archived, 0..1) do
        assert Tasks.get_task!(t.id).position == p,
               "archived task expected to stay at position #{p}"
      end

      assert Tasks.get_task!(live3.id).position == 0
      assert Tasks.get_task!(live2.id).position == 1
      assert Tasks.get_task!(live1.id).position == 2
    end

    test "unarchive_task assigns a fresh live position and does not collide with a live task" do
      user = user_fixture()
      board = board_fixture(user)
      col = column_fixture(board, %{name: "Col", position: 0})

      # An archived task parked at position 0.
      archived = col |> task_fixture(%{title: "Archived"}) |> archive_at!(0)

      # A live task also at position 0 (permitted by the partial index).
      live = task_fixture(col, %{title: "Live"})

      Kanban.Tasks.Task
      |> where([t], t.id == ^live.id)
      |> Kanban.Repo.update_all(set: [position: 0])

      assert {:ok, restored} = Tasks.unarchive_task(archived)
      assert is_nil(restored.archived_at)

      # It must get a fresh position rather than its stale 0 (which would
      # collide with the live task under the partial unique index).
      assert restored.position > 0
      assert Tasks.get_task!(live.id).position == 0
    end

    test "moving a completed child to the top of a Done column with an archived backlog promotes the goal and leaves archived rows untouched" do
      user = user_fixture()
      board = board_fixture(user)
      review = column_fixture(board, %{name: "Review", position: 0})
      done = column_fixture(board, %{name: "Done", position: 1})

      # Representative archived backlog at low positions in Done (proves the
      # shift scope drops to live-only; not 1,000 rows, since the test asserts
      # SCOPE not wall-clock).
      archived =
        for p <- 0..29 do
          done |> task_fixture(%{title: "Old #{p}"}) |> archive_at!(p)
        end

      {:ok, goal} = Tasks.create_task(review, %{"title" => "Goal", "type" => "goal"})

      for i <- 1..8 do
        {:ok, c} = Tasks.create_task(done, %{"title" => "Child #{i}", "parent_id" => goal.id})
        set_completed!(c, DateTime.utc_now() |> DateTime.truncate(:second))
      end

      {:ok, child9} = Tasks.create_task(review, %{"title" => "Child 9", "parent_id" => goal.id})
      child9 = set_completed!(child9, DateTime.utc_now() |> DateTime.truncate(:second))

      {:ok, goal} =
        goal
        |> Ecto.Changeset.change(%{
          status: :completed,
          completed_at: DateTime.utc_now() |> DateTime.truncate(:second)
        })
        |> Repo.update()

      # Drag the completed child to the TOP of Done.
      {:ok, _} = Tasks.move_task(child9, done, 0)

      assert Tasks.get_task!(child9.id).column_id == done.id
      assert Tasks.get_task!(goal.id).column_id == done.id

      for {t, p} <- Enum.zip(archived, 0..29) do
        assert Tasks.get_task!(t.id).position == p,
               "archived backlog row expected to stay at position #{p}"
      end
    end

    test "an archived non-Done child does not block the goal from promoting to Done" do
      user = user_fixture()
      board = board_fixture(user)
      todo = column_fixture(board, %{name: "To Do", position: 0})
      done = column_fixture(board, %{name: "Done", position: 1})

      {:ok, goal} = Tasks.create_task(todo, %{"title" => "Goal", "type" => "goal"})
      {:ok, live_child} = Tasks.create_task(todo, %{"title" => "Live", "parent_id" => goal.id})
      {:ok, arch_child} = Tasks.create_task(todo, %{"title" => "Arch", "parent_id" => goal.id})

      # Archive the second child while it sits in a non-Done column.
      archive_at!(arch_child, 5)

      # Move the only live child to Done.
      {:ok, _} = Tasks.move_task(live_child, done, 0)

      assert Tasks.get_task!(goal.id).column_id == done.id,
             "goal should promote to Done; an archived non-Done child must not block it"
    end
  end

  describe "goal hierarchy" do
    test "create_task/2 creates a goal task with G identifier" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, goal} =
        Tasks.create_task(column, %{
          "title" => "Implement Feature X",
          "type" => "goal"
        })

      assert goal.type == :goal
      assert String.starts_with?(goal.identifier, "G")
      assert goal.identifier == "G1"
    end

    test "create_task/2 creates multiple goals with sequential identifiers" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, goal1} = Tasks.create_task(column, %{"title" => "Goal 1", "type" => "goal"})
      {:ok, goal2} = Tasks.create_task(column, %{"title" => "Goal 2", "type" => "goal"})
      {:ok, goal3} = Tasks.create_task(column, %{"title" => "Goal 3", "type" => "goal"})

      assert goal1.identifier == "G1"
      assert goal2.identifier == "G2"
      assert goal3.identifier == "G3"
    end

    test "create_task/2 creates a task with a parent goal" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, goal} =
        Tasks.create_task(column, %{
          "title" => "Parent Goal",
          "type" => "goal"
        })

      {:ok, child_task} =
        Tasks.create_task(column, %{
          "title" => "Child Task",
          "type" => "work",
          "parent_id" => goal.id
        })

      assert child_task.parent_id == goal.id
      assert child_task.type == :work
      assert String.starts_with?(child_task.identifier, "W")
    end

    test "get_task_children/2 returns children of a goal" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, goal} =
        Tasks.create_task(column, %{
          "title" => "Parent Goal",
          "type" => "goal"
        })

      {:ok, child1} =
        Tasks.create_task(column, %{
          "title" => "Child 1",
          "parent_id" => goal.id
        })

      {:ok, child2} =
        Tasks.create_task(column, %{
          "title" => "Child 2",
          "parent_id" => goal.id
        })

      children = Tasks.get_task_children(goal.id, board.id)

      assert length(children) == 2
      assert Enum.map(children, & &1.id) |> Enum.sort() == [child1.id, child2.id] |> Enum.sort()
    end

    test "get_task_children/2 returns empty list for non-goal tasks" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Regular Task",
          "type" => "work"
        })

      children = Tasks.get_task_children(task.id, board.id)

      assert children == []
    end

    test "get_task_children/2 returns [] when board_id does not match (W397 IDOR defense)" do
      user_a = user_fixture()
      board_a = board_fixture(user_a)
      column_a = column_fixture(board_a)

      {:ok, goal_a} =
        Tasks.create_task(column_a, %{"title" => "Goal on A", "type" => "goal"})

      {:ok, _child} =
        Tasks.create_task(column_a, %{"title" => "Child A", "parent_id" => goal_a.id})

      user_b = user_fixture()
      board_b = board_fixture(user_b)

      assert Tasks.get_task_children(goal_a.id, board_b.id) == []
    end

    test "get_task_tree/2 returns nil when board_id does not match (W397 IDOR defense)" do
      user_a = user_fixture()
      board_a = board_fixture(user_a)
      column_a = column_fixture(board_a)

      {:ok, goal_a} =
        Tasks.create_task(column_a, %{"title" => "Goal on A", "type" => "goal"})

      user_b = user_fixture()
      board_b = board_fixture(user_b)

      assert Tasks.get_task_tree(goal_a.id, board_b.id) == nil
    end

    test "get_task_tree/2 returns tree with children for goals" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, goal} =
        Tasks.create_task(column, %{
          "title" => "Parent Goal",
          "type" => "goal"
        })

      {:ok, child1} =
        Tasks.create_task(column, %{
          "title" => "Child 1",
          "parent_id" => goal.id
        })

      {:ok, _child1} =
        Tasks.update_task(child1, %{"status" => "completed", "completed_at" => DateTime.utc_now()})

      {:ok, _child2} =
        Tasks.create_task(column, %{
          "title" => "Child 2",
          "parent_id" => goal.id,
          "status" => "open"
        })

      tree = Tasks.get_task_tree(goal.id, board.id)

      assert tree.task.id == goal.id
      assert length(tree.children) == 2
      assert tree.counts.total == 3
      assert tree.counts.completed == 1
      assert tree.counts.blocked == 0
    end

    test "get_task_tree/2 counts include parent task in totals" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, goal} =
        Tasks.create_task(column, %{
          "title" => "Completed Goal",
          "type" => "goal"
        })

      {:ok, goal} =
        Tasks.update_task(goal, %{"status" => "completed", "completed_at" => DateTime.utc_now()})

      {:ok, child} =
        Tasks.create_task(column, %{
          "title" => "Completed Child",
          "parent_id" => goal.id
        })

      {:ok, _child} =
        Tasks.update_task(child, %{"status" => "completed", "completed_at" => DateTime.utc_now()})

      tree = Tasks.get_task_tree(goal.id, board.id)

      assert tree.counts.total == 2
      assert tree.counts.completed == 2
    end

    test "get_task_tree/2 returns empty children for non-goal tasks" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Regular Task",
          "type" => "work"
        })

      tree = Tasks.get_task_tree(task.id, board.id)

      assert tree.task.id == task.id
      assert tree.children == []
      assert tree.counts.total == 1
    end

    test "deleting a goal task sets parent_id to nil for children" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, goal} =
        Tasks.create_task(column, %{
          "title" => "Parent Goal",
          "type" => "goal"
        })

      {:ok, child} =
        Tasks.create_task(column, %{
          "title" => "Child Task",
          "parent_id" => goal.id
        })

      {:ok, _deleted} = Tasks.delete_task(goal, Kanban.AccountsFixtures.user_fixture())

      reloaded_child = Tasks.get_task!(child.id)
      assert reloaded_child.parent_id == nil
    end

    test "update_task/2 can change parent_id" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, goal1} =
        Tasks.create_task(column, %{
          "title" => "Goal 1",
          "type" => "goal"
        })

      {:ok, goal2} =
        Tasks.create_task(column, %{
          "title" => "Goal 2",
          "type" => "goal"
        })

      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task",
          "parent_id" => goal1.id
        })

      {:ok, updated_task} = Tasks.update_task(task, %{"parent_id" => goal2.id})

      assert updated_task.parent_id == goal2.id
    end

    test "update_task/2 can clear parent_id" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, goal} =
        Tasks.create_task(column, %{
          "title" => "Goal",
          "type" => "goal"
        })

      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task",
          "parent_id" => goal.id
        })

      {:ok, updated_task} = Tasks.update_task(task, %{"parent_id" => nil})

      assert updated_task.parent_id == nil
    end

    test "moving first child task to in_progress moves parent goal to in_progress" do
      user = user_fixture()
      board = board_fixture(user)
      todo_column = column_fixture(board, %{name: "To Do", position: 0})
      doing_column = column_fixture(board, %{name: "Doing", position: 1})

      {:ok, goal} =
        Tasks.create_task(todo_column, %{
          "title" => "Parent Goal",
          "type" => "goal"
        })

      {:ok, child_task} =
        Tasks.create_task(todo_column, %{
          "title" => "Child Task",
          "parent_id" => goal.id
        })

      {:ok, _moved_task} = Tasks.move_task(child_task, doing_column, 0)

      reloaded_goal = Tasks.get_task!(goal.id)
      assert reloaded_goal.column_id == doing_column.id
    end

    test "moving last child task to done moves parent goal to done" do
      user = user_fixture()
      board = board_fixture(user)
      todo_column = column_fixture(board, %{name: "To Do", position: 0})
      column_fixture(board, %{name: "Doing", position: 1})
      done_column = column_fixture(board, %{name: "Done", position: 2})

      {:ok, goal} =
        Tasks.create_task(todo_column, %{
          "title" => "Parent Goal",
          "type" => "goal"
        })

      {:ok, child1} =
        Tasks.create_task(todo_column, %{
          "title" => "Child 1",
          "parent_id" => goal.id
        })

      {:ok, child2} =
        Tasks.create_task(todo_column, %{
          "title" => "Child 2",
          "parent_id" => goal.id
        })

      {:ok, _} = Tasks.move_task(child1, done_column, 0)

      reloaded_goal = Tasks.get_task!(goal.id)

      assert reloaded_goal.column_id == todo_column.id,
             "Goal stays in To Do while child2 is still there"

      {:ok, _} = Tasks.move_task(child2, done_column, 0)

      reloaded_goal = Tasks.get_task!(goal.id)

      assert reloaded_goal.column_id == done_column.id,
             "Goal moves to Done when all children are done"
    end

    test "creating a non-Done child under a Done goal pulls the goal back to the leftmost child column" do
      user = user_fixture()
      board = board_fixture(user)
      todo_column = column_fixture(board, %{name: "To Do", position: 0})
      column_fixture(board, %{name: "Doing", position: 1})
      done_column = column_fixture(board, %{name: "Done", position: 2})

      {:ok, goal} =
        Tasks.create_task(todo_column, %{"title" => "Parent Goal", "type" => "goal"})

      {:ok, child1} =
        Tasks.create_task(todo_column, %{"title" => "Child 1", "parent_id" => goal.id})

      # Move the only child to Done so the goal auto-promotes to Done.
      {:ok, _} = Tasks.move_task(child1, done_column, 0)

      assert Tasks.get_task!(goal.id).column_id == done_column.id,
             "Precondition: goal sits in Done with its only child done"

      # Creating a new non-Done child under the Done goal must immediately pull
      # the goal back out of Done to the leftmost occupied child column.
      {:ok, _child2} =
        Tasks.create_task(todo_column, %{"title" => "Child 2", "parent_id" => goal.id})

      assert Tasks.get_task!(goal.id).column_id == todo_column.id,
             "Goal is pulled back to To Do (leftmost child column) when a non-Done child is created"
    end

    test "creating a child that keeps all children Done leaves the goal in Done" do
      user = user_fixture()
      board = board_fixture(user)
      todo_column = column_fixture(board, %{name: "To Do", position: 0})
      column_fixture(board, %{name: "Doing", position: 1})
      done_column = column_fixture(board, %{name: "Done", position: 2})

      {:ok, goal} =
        Tasks.create_task(todo_column, %{"title" => "Parent Goal", "type" => "goal"})

      {:ok, child1} =
        Tasks.create_task(todo_column, %{"title" => "Child 1", "parent_id" => goal.id})

      {:ok, _} = Tasks.move_task(child1, done_column, 0)

      assert Tasks.get_task!(goal.id).column_id == done_column.id,
             "Precondition: goal sits in Done"

      # A new child created directly in Done keeps every child Done, so the goal
      # must stay in Done — no spurious move.
      {:ok, _child2} =
        Tasks.create_task(done_column, %{"title" => "Child 2", "parent_id" => goal.id})

      assert Tasks.get_task!(goal.id).column_id == done_column.id,
             "Goal stays in Done when the new child is itself Done"
    end

    test "creating a top-level task with no parent_id triggers no goal recalculation" do
      user = user_fixture()
      board = board_fixture(user)
      todo_column = column_fixture(board, %{name: "To Do", position: 0})

      {:ok, task} =
        Tasks.create_task(todo_column, %{"title" => "Standalone Task"})

      assert is_nil(task.parent_id)
      assert task.column_id == todo_column.id
    end

    test "creating a child under a goal held by after_goal :pending respects the hold" do
      user = user_fixture()
      board = board_fixture(user)
      column_fixture(board, %{name: "To Do", position: 0})
      doing_column = column_fixture(board, %{name: "Doing", position: 1})
      done_column = column_fixture(board, %{name: "Done", position: 2})

      {:ok, goal} =
        Tasks.create_task(doing_column, %{"title" => "Parent Goal", "type" => "goal"})

      {:ok, child1} =
        Tasks.create_task(doing_column, %{"title" => "Child 1", "parent_id" => goal.id})

      # Arm the after_goal lifecycle: a :pending status holds the goal In
      # Progress even once every child is Done.
      set_after_goal_pending!(goal)

      # Move-path recalc: all children Done + :pending must hold the goal in
      # Doing rather than promoting it to Done.
      {:ok, _} = Tasks.move_task(child1, done_column, 0)

      assert Tasks.get_task!(goal.id).column_id == doing_column.id,
             "Precondition: a pending goal is held in Doing even with all children Done"

      # Creating another Done child keeps every child Done. The creation-path
      # recalc must respect the same :pending hold as the move path — the goal
      # stays in Doing and is NOT promoted to Done.
      {:ok, _child2} =
        Tasks.create_task(done_column, %{"title" => "Child 2", "parent_id" => goal.id})

      assert Tasks.get_task!(goal.id).column_id == doing_column.id,
             "Creation-path recalc respects the after_goal :pending hold"
    end

    test "creating a child excludes archived children from the goal recalculation" do
      user = user_fixture()
      board = board_fixture(user)
      column_fixture(board, %{name: "To Do", position: 0})
      doing_column = column_fixture(board, %{name: "Doing", position: 1})
      done_column = column_fixture(board, %{name: "Done", position: 2})

      {:ok, goal} =
        Tasks.create_task(doing_column, %{"title" => "Parent Goal", "type" => "goal"})

      # A non-Done child that is then archived. Once archived it must be
      # excluded from the recalculation context.
      {:ok, stale_child} =
        Tasks.create_task(doing_column, %{"title" => "Stale Child", "parent_id" => goal.id})

      {:ok, _} = Tasks.archive_task(stale_child)

      # Creating a Done child leaves every LIVE child Done, so the goal is
      # promoted to Done. If the archived child were wrongly counted, its
      # non-Done state would hold the goal in Doing.
      {:ok, _live_child} =
        Tasks.create_task(done_column, %{"title" => "Live Child", "parent_id" => goal.id})

      assert Tasks.get_task!(goal.id).column_id == done_column.id,
             "Archived children are excluded from the creation-triggered recalculation"
    end

    test "goal does not move when child task moves within non-done columns" do
      user = user_fixture()
      board = board_fixture(user)
      todo_column = column_fixture(board, %{name: "To Do", position: 0})
      doing_column = column_fixture(board, %{name: "Doing", position: 1})
      review_column = column_fixture(board, %{name: "Review", position: 2})

      {:ok, goal} =
        Tasks.create_task(todo_column, %{
          "title" => "Parent Goal",
          "type" => "goal"
        })

      {:ok, child_task} =
        Tasks.create_task(doing_column, %{
          "title" => "Child Task",
          "parent_id" => goal.id
        })

      {:ok, _} = Tasks.move_task(child_task, review_column, 0)

      reloaded_goal = Tasks.get_task!(goal.id)

      assert reloaded_goal.column_id == review_column.id,
             "Goal moves to Review when child moves there"
    end

    test "goal moves to Done when a :completed child is stranded in a non-Done column" do
      user = user_fixture()
      board = board_fixture(user)
      todo_column = column_fixture(board, %{name: "To Do", position: 0})
      review_column = column_fixture(board, %{name: "Review", position: 1})
      done_column = column_fixture(board, %{name: "Done", position: 2})

      {:ok, goal} =
        Tasks.create_task(todo_column, %{"title" => "Parent Goal", "type" => "goal"})

      {:ok, child1} =
        Tasks.create_task(todo_column, %{"title" => "Child 1", "parent_id" => goal.id})

      {:ok, child2} =
        Tasks.create_task(todo_column, %{"title" => "Child 2", "parent_id" => goal.id})

      # child2 was manually verified: marked :completed but parked in Review
      # (never moved to Done through the normal claim/complete pipeline).
      {:ok, _} = Tasks.move_task(child2, review_column, 0)
      set_completed!(child2, DateTime.utc_now() |> DateTime.truncate(:second))

      # Moving the remaining child to Done triggers the goal recompute.
      {:ok, _} = Tasks.move_task(child1, done_column, 0)

      reloaded_goal = Tasks.get_task!(goal.id)

      assert reloaded_goal.column_id == done_column.id,
             "Goal promotes to Done because every child is :completed, even though child2 sits in Review"
    end

    test "goal promotes to Done when a :completed child is stranded in Backlog" do
      user = user_fixture()
      board = board_fixture(user)
      backlog_column = column_fixture(board, %{name: "Backlog", position: 0})
      done_column = column_fixture(board, %{name: "Done", position: 1})

      {:ok, goal} =
        Tasks.create_task(backlog_column, %{"title" => "Parent Goal", "type" => "goal"})

      {:ok, child1} =
        Tasks.create_task(backlog_column, %{"title" => "Child 1", "parent_id" => goal.id})

      {:ok, child2} =
        Tasks.create_task(backlog_column, %{"title" => "Child 2", "parent_id" => goal.id})

      # child2 is :completed but never left Backlog.
      set_completed!(child2, DateTime.utc_now() |> DateTime.truncate(:second))

      {:ok, _} = Tasks.move_task(child1, done_column, 0)

      reloaded_goal = Tasks.get_task!(goal.id)

      assert reloaded_goal.column_id == done_column.id,
             "Goal promotes to Done when all children are :completed regardless of column"
    end

    test "goal does NOT promote to Done while a needs_review child is :in_progress in Review" do
      user = user_fixture()
      board = board_fixture(user)
      todo_column = column_fixture(board, %{name: "To Do", position: 0})
      review_column = column_fixture(board, %{name: "Review", position: 1})
      done_column = column_fixture(board, %{name: "Done", position: 2})

      {:ok, goal} =
        Tasks.create_task(todo_column, %{"title" => "Parent Goal", "type" => "goal"})

      {:ok, child1} =
        Tasks.create_task(todo_column, %{"title" => "Child 1", "parent_id" => goal.id})

      {:ok, child2} =
        Tasks.create_task(todo_column, %{"title" => "Child 2", "parent_id" => goal.id})

      # child2 is awaiting human review: moved to Review, status stays :in_progress.
      {:ok, child2_in_review} = Tasks.move_task(child2, review_column, 0)
      assert child2_in_review.status == :in_progress

      {:ok, _} = Tasks.move_task(child1, done_column, 0)

      reloaded_goal = Tasks.get_task!(goal.id)

      refute reloaded_goal.column_id == done_column.id,
             "Goal must NOT reach Done while a child is still awaiting review (in_progress in Review)"

      assert reloaded_goal.column_id == review_column.id,
             "Goal follows its leftmost child to Review"
    end

    test "dragging an already-:completed child into Done persists and keeps the goal in Done" do
      user = user_fixture()
      board = board_fixture(user)
      todo_column = column_fixture(board, %{name: "To Do", position: 0})
      review_column = column_fixture(board, %{name: "Review", position: 1})
      done_column = column_fixture(board, %{name: "Done", position: 2})

      {:ok, goal} =
        Tasks.create_task(todo_column, %{"title" => "Parent Goal", "type" => "goal"})

      {:ok, child1} =
        Tasks.create_task(todo_column, %{"title" => "Child 1", "parent_id" => goal.id})

      {:ok, child2} =
        Tasks.create_task(todo_column, %{"title" => "Child 2", "parent_id" => goal.id})

      # child2 was manually verified: :completed but parked in Review.
      {:ok, _} = Tasks.move_task(child2, review_column, 0)
      child2 = set_completed!(child2, DateTime.utc_now() |> DateTime.truncate(:second))

      {:ok, _} = Tasks.move_task(child1, done_column, 0)

      # Now drag the already-:completed child2 from Review into Done. This is
      # the literal "revert on refresh" scenario: perform_move runs the
      # in-transaction goal recompute. The move must persist on reload and the
      # goal must stay in Done.
      {:ok, _} = Tasks.move_task(child2, done_column, 1)

      reloaded_child2 = Tasks.get_task!(child2.id)
      reloaded_goal = Tasks.get_task!(goal.id)

      assert reloaded_child2.column_id == done_column.id,
             "Completed child stays in Done after being moved there (no revert on reload)"

      assert reloaded_child2.status == :completed

      assert reloaded_goal.column_id == done_column.id,
             "Goal remains in Done after the completed child is moved into Done"
    end

    test "moving multiple child tasks to same column positions goal correctly" do
      user = user_fixture()
      board = board_fixture(user)
      backlog_column = column_fixture(board, %{name: "Backlog", position: 0})
      ready_column = column_fixture(board, %{name: "Ready", position: 1})

      {:ok, goal} =
        Tasks.create_task(backlog_column, %{
          "title" => "Parent Goal",
          "type" => "goal"
        })

      {:ok, child1} =
        Tasks.create_task(backlog_column, %{
          "title" => "Child Task 1",
          "parent_id" => goal.id
        })

      {:ok, child2} =
        Tasks.create_task(backlog_column, %{
          "title" => "Child Task 2",
          "parent_id" => goal.id
        })

      {:ok, moved_child1} = Tasks.move_task(child1, ready_column, 0)
      assert moved_child1.column_id == ready_column.id
      assert moved_child1.position == 0

      reloaded_goal = Tasks.get_task!(goal.id)

      assert reloaded_goal.column_id == backlog_column.id,
             "Goal stays in Backlog while child2 is still there"

      {:ok, moved_child2} = Tasks.move_task(child2, ready_column, 1)
      assert moved_child2.column_id == ready_column.id
      assert moved_child2.position == 1

      reloaded_goal = Tasks.get_task!(goal.id)

      assert reloaded_goal.column_id == ready_column.id,
             "Goal moves to Ready when all children move there"

      all_tasks_in_ready =
        from(t in Kanban.Tasks.Task,
          where: t.column_id == ^ready_column.id,
          order_by: [asc: t.position],
          select: {t.id, t.position, t.title}
        )
        |> Repo.all()

      positions = Enum.map(all_tasks_in_ready, fn {_, pos, _} -> pos end)
      assert positions == Enum.sort(positions), "Positions should be sequential"
      assert length(Enum.uniq(positions)) == length(positions), "No duplicate positions"
    end

    test "goal is positioned before its children when all children are claimed to Doing column" do
      user = user_fixture()
      board = board_fixture(user)
      ready_column = column_fixture(board, %{name: "Ready", position: 0})
      doing_column = column_fixture(board, %{name: "Doing", position: 1})

      {:ok, goal} =
        Tasks.create_task(ready_column, %{
          "title" => "Parent Goal",
          "type" => "goal"
        })

      {:ok, _child1} =
        Tasks.create_task(ready_column, %{
          "title" => "Child 1",
          "type" => "work",
          "parent_id" => goal.id
        })

      {:ok, claimed_task, _hook} = Tasks.claim_next_task([], user, board.id)

      assert claimed_task.column_id == doing_column.id

      updated_goal = Tasks.get_task!(goal.id)
      updated_child1 = Tasks.get_task!(claimed_task.id)

      assert updated_goal.column_id == doing_column.id,
             "Goal should move to Doing when its only child moves"

      assert updated_goal.position < updated_child1.position,
             "Goal (pos #{updated_goal.position}) should be positioned before child (pos #{updated_child1.position})"
    end

    test "goal is positioned before all its children when multiple children are in target column" do
      user = user_fixture()
      board = board_fixture(user)
      ready_column = column_fixture(board, %{name: "Ready", position: 0})
      doing_column = column_fixture(board, %{name: "Doing", position: 1})

      {:ok, goal} =
        Tasks.create_task(ready_column, %{
          "title" => "Parent Goal",
          "type" => "goal"
        })

      {:ok, child1} =
        Tasks.create_task(ready_column, %{
          "title" => "Child 1",
          "type" => "work",
          "parent_id" => goal.id
        })

      {:ok, child2} =
        Tasks.create_task(ready_column, %{
          "title" => "Child 2",
          "type" => "work",
          "parent_id" => goal.id
        })

      {:ok, child3} =
        Tasks.create_task(ready_column, %{
          "title" => "Child 3",
          "type" => "work",
          "parent_id" => goal.id
        })

      {:ok, _claimed1, _} = Tasks.claim_next_task([], user, board.id, child1.identifier)
      {:ok, _claimed2, _} = Tasks.claim_next_task([], user, board.id, child2.identifier)
      {:ok, _claimed3, _} = Tasks.claim_next_task([], user, board.id, child3.identifier)

      updated_goal = Tasks.get_task!(goal.id)
      updated_child1 = Tasks.get_task!(child1.id)
      updated_child2 = Tasks.get_task!(child2.id)
      updated_child3 = Tasks.get_task!(child3.id)

      assert updated_goal.column_id == doing_column.id
      assert updated_child1.column_id == doing_column.id
      assert updated_child2.column_id == doing_column.id
      assert updated_child3.column_id == doing_column.id

      assert updated_goal.position < updated_child1.position,
             "Goal should be before child1"

      assert updated_goal.position < updated_child2.position,
             "Goal should be before child2"

      assert updated_goal.position < updated_child3.position,
             "Goal should be before child3"
    end

    test "goal is positioned after other goals when moving to new column" do
      user = user_fixture()
      board = board_fixture(user)
      ready_column = column_fixture(board, %{name: "Ready", position: 0})
      doing_column = column_fixture(board, %{name: "Doing", position: 1})

      {:ok, other_goal} =
        Tasks.create_task(doing_column, %{
          "title" => "Other Goal",
          "type" => "goal"
        })

      {:ok, goal} =
        Tasks.create_task(ready_column, %{
          "title" => "Parent Goal",
          "type" => "goal"
        })

      {:ok, child} =
        Tasks.create_task(ready_column, %{
          "title" => "Child",
          "type" => "work",
          "parent_id" => goal.id
        })

      {:ok, _claimed, _} = Tasks.claim_next_task([], user, board.id, child.identifier)

      updated_goal = Tasks.get_task!(goal.id)
      updated_other_goal = Tasks.get_task!(other_goal.id)
      updated_child = Tasks.get_task!(child.id)

      assert updated_goal.column_id == doing_column.id

      assert updated_other_goal.position < updated_goal.position,
             "Existing goal should be before new goal"

      assert updated_goal.position < updated_child.position,
             "New goal should be before its child"
    end

    test "goal is positioned before children when moved via drag-and-drop" do
      user = user_fixture()
      board = board_fixture(user)
      ready_column = column_fixture(board, %{name: "Ready", position: 0})
      _doing_column = column_fixture(board, %{name: "Doing", position: 1})
      done_column = column_fixture(board, %{name: "Done", position: 3})

      {:ok, goal} =
        Tasks.create_task(ready_column, %{
          "title" => "Parent Goal",
          "type" => "goal"
        })

      {:ok, child1} =
        Tasks.create_task(ready_column, %{
          "title" => "Child 1",
          "type" => "work",
          "parent_id" => goal.id
        })

      {:ok, child2} =
        Tasks.create_task(ready_column, %{
          "title" => "Child 2",
          "type" => "work",
          "parent_id" => goal.id
        })

      Tasks.move_task(child1, done_column, 0)
      Tasks.move_task(child2, done_column, 1)

      updated_goal = Tasks.get_task!(goal.id)
      updated_child1 = Tasks.get_task!(child1.id)
      updated_child2 = Tasks.get_task!(child2.id)

      assert updated_goal.column_id == done_column.id,
             "Goal should move to Done when all children are in Done"

      assert updated_child1.column_id == done_column.id
      assert updated_child2.column_id == done_column.id

      assert updated_goal.position < updated_child1.position,
             "Goal should be positioned before child1"

      assert updated_goal.position < updated_child2.position,
             "Goal should be positioned before child2"
    end
  end

  describe "update_task/2 parent_id goal recalculation" do
    test "adding an existing task to a Done goal via update_task pulls the goal back out of Done" do
      user = user_fixture()
      board = board_fixture(user)
      todo_column = column_fixture(board, %{name: "To Do", position: 0})
      column_fixture(board, %{name: "Doing", position: 1})
      done_column = column_fixture(board, %{name: "Done", position: 2})

      {:ok, goal} =
        Tasks.create_task(todo_column, %{"title" => "Parent Goal", "type" => "goal"})

      {:ok, child1} =
        Tasks.create_task(todo_column, %{"title" => "Child 1", "parent_id" => goal.id})

      {:ok, _} = Tasks.move_task(child1, done_column, 0)

      assert Tasks.get_task!(goal.id).column_id == done_column.id,
             "Precondition: goal sits in Done with its only child done"

      # An existing standalone task in To Do with no parent yet.
      {:ok, orphan} = Tasks.create_task(todo_column, %{"title" => "Existing Task"})
      assert is_nil(orphan.parent_id)

      # Adding it to the Done goal via update_task must pull the goal back out of
      # Done to the leftmost occupied child column (To Do).
      {:ok, _} = Tasks.update_task(orphan, %{"parent_id" => goal.id})

      assert Tasks.get_task!(goal.id).column_id == todo_column.id,
             "Goal is pulled back to To Do when an existing non-Done task is added via update_task"
    end

    test "moving a task between goals via update_task recalculates both the old and new parent goals" do
      user = user_fixture()
      board = board_fixture(user)
      todo_column = column_fixture(board, %{name: "To Do", position: 0})
      column_fixture(board, %{name: "Doing", position: 1})
      done_column = column_fixture(board, %{name: "Done", position: 2})

      # Goal A: child a1 in Done, child a2 in To Do -> Goal A sits in To Do
      # (its leftmost occupied child column).
      {:ok, goal_a} =
        Tasks.create_task(todo_column, %{"title" => "Goal A", "type" => "goal"})

      {:ok, a1} =
        Tasks.create_task(todo_column, %{"title" => "A1", "parent_id" => goal_a.id})

      {:ok, a2} =
        Tasks.create_task(todo_column, %{"title" => "A2", "parent_id" => goal_a.id})

      {:ok, _} = Tasks.move_task(a1, done_column, 0)

      assert Tasks.get_task!(goal_a.id).column_id == todo_column.id,
             "Precondition: Goal A sits in To Do (leftmost occupied child column)"

      # Goal B: child b1 in Done -> Goal B sits in Done.
      {:ok, goal_b} =
        Tasks.create_task(done_column, %{"title" => "Goal B", "type" => "goal"})

      {:ok, _b1} =
        Tasks.create_task(done_column, %{"title" => "B1", "parent_id" => goal_b.id})

      assert Tasks.get_task!(goal_b.id).column_id == done_column.id,
             "Precondition: Goal B sits in Done"

      # Move a2 (still in To Do) from Goal A to Goal B.
      {:ok, _} = Tasks.update_task(a2, %{"parent_id" => goal_b.id})

      # Old parent (Goal A) now has only a1 (Done) -> advances to Done.
      assert Tasks.get_task!(goal_a.id).column_id == done_column.id,
             "Old parent Goal A recalculates to Done after losing its only non-Done child"

      # New parent (Goal B) now has b1 (Done) + a2 (To Do) -> pulled back to To Do.
      assert Tasks.get_task!(goal_b.id).column_id == todo_column.id,
             "New parent Goal B recalculates to To Do after gaining a non-Done child"
    end

    test "removing a task from a goal via update_task (parent_id -> nil) recalculates the former parent goal" do
      user = user_fixture()
      board = board_fixture(user)
      todo_column = column_fixture(board, %{name: "To Do", position: 0})
      column_fixture(board, %{name: "Doing", position: 1})
      done_column = column_fixture(board, %{name: "Done", position: 2})

      # Goal with child1 in Done and child2 in To Do -> goal sits in To Do.
      {:ok, goal} =
        Tasks.create_task(todo_column, %{"title" => "Parent Goal", "type" => "goal"})

      {:ok, child1} =
        Tasks.create_task(todo_column, %{"title" => "Child 1", "parent_id" => goal.id})

      {:ok, child2} =
        Tasks.create_task(todo_column, %{"title" => "Child 2", "parent_id" => goal.id})

      {:ok, _} = Tasks.move_task(child1, done_column, 0)

      assert Tasks.get_task!(goal.id).column_id == todo_column.id,
             "Precondition: goal sits in To Do (child2 is the leftmost occupied column)"

      # Removing child2 leaves only child1 (Done) -> the goal advances to Done.
      {:ok, updated_child2} = Tasks.update_task(child2, %{"parent_id" => nil})

      assert is_nil(updated_child2.parent_id)

      assert Tasks.get_task!(goal.id).column_id == done_column.id,
             "Former parent goal advances to Done after its only non-Done child is removed"
    end

    test "changing parent_id to a non-goal task is a safe no-op" do
      user = user_fixture()
      board = board_fixture(user)
      todo_column = column_fixture(board, %{name: "To Do", position: 0})
      column_fixture(board, %{name: "Doing", position: 1})
      column_fixture(board, %{name: "Done", position: 2})

      {:ok, not_a_goal} = Tasks.create_task(todo_column, %{"title" => "Regular Task"})
      {:ok, mover} = Tasks.create_task(todo_column, %{"title" => "Mover"})

      # Pointing parent_id at a non-goal task must not crash; the recalc no-ops
      # (update_parent_goal_position only acts on :goal parents) and the
      # non-goal "parent" is left untouched.
      assert {:ok, updated} = Tasks.update_task(mover, %{"parent_id" => not_a_goal.id})
      assert updated.parent_id == not_a_goal.id

      assert Tasks.get_task!(not_a_goal.id).column_id == todo_column.id,
             "The non-goal 'parent' is untouched by the recalc no-op"
    end

    test "an update changing parent_id and another field together fires both side effects" do
      user = user_fixture()
      board = board_fixture(user)
      todo_column = column_fixture(board, %{name: "To Do", position: 0})
      column_fixture(board, %{name: "Doing", position: 1})
      done_column = column_fixture(board, %{name: "Done", position: 2})

      {:ok, goal} =
        Tasks.create_task(todo_column, %{"title" => "Parent Goal", "type" => "goal"})

      {:ok, child1} =
        Tasks.create_task(todo_column, %{"title" => "Child 1", "parent_id" => goal.id})

      {:ok, _} = Tasks.move_task(child1, done_column, 0)

      assert Tasks.get_task!(goal.id).column_id == done_column.id,
             "Precondition: goal sits in Done"

      {:ok, orphan} =
        Tasks.create_task(todo_column, %{"title" => "Existing Task", "priority" => "low"})

      # A single update that changes parent_id AND priority must run the goal
      # recalc (goal pulled out of Done) AND persist the priority change.
      {:ok, updated} =
        Tasks.update_task(orphan, %{"parent_id" => goal.id, "priority" => "high"})

      assert updated.priority == :high,
             "The priority change is persisted alongside the parent_id change"

      assert Tasks.get_task!(goal.id).column_id == todo_column.id,
             "The goal recalc fires even when parent_id changes in the same update as another field"
    end
  end

  describe "create_goal_with_tasks/3" do
    test "creates a goal with multiple child tasks in a single transaction" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      goal_attrs = %{
        title: "Test Goal",
        description: "A goal with child tasks",
        created_by_id: user.id
      }

      child_tasks = [
        %{"title" => "Child Task 1", "type" => "work", "complexity" => "small"},
        %{"title" => "Child Task 2", "type" => "defect", "complexity" => "medium"},
        %{"title" => "Child Task 3", "type" => "work", "complexity" => "large"}
      ]

      assert {:ok, %{goal: goal, child_tasks: created_tasks}} =
               Tasks.create_goal_with_tasks(column, goal_attrs, child_tasks)

      assert goal.title == "Test Goal"
      assert goal.type == :goal
      assert String.starts_with?(goal.identifier, "G")
      assert length(created_tasks) == 3

      Enum.each(created_tasks, fn task ->
        assert task.parent_id == goal.id
        assert task.column_id == column.id
      end)

      assert Enum.at(created_tasks, 0).identifier =~ ~r/^W\d+$/
      assert Enum.at(created_tasks, 1).identifier =~ ~r/^D\d+$/
      assert Enum.at(created_tasks, 2).identifier =~ ~r/^W\d+$/
    end

    test "creates goal without child tasks when empty array provided" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      goal_attrs = %{
        title: "Standalone Goal",
        created_by_id: user.id
      }

      assert {:ok, %{goal: goal, child_tasks: created_tasks}} =
               Tasks.create_goal_with_tasks(column, goal_attrs, [])

      assert goal.title == "Standalone Goal"
      assert goal.type == :goal
      assert created_tasks == []
    end

    test "sets correct positions for child tasks" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      goal_attrs = %{title: "Goal", created_by_id: user.id}

      child_tasks = [
        %{"title" => "Task 1", "type" => "work"},
        %{"title" => "Task 2", "type" => "work"},
        %{"title" => "Task 3", "type" => "work"}
      ]

      assert {:ok, %{goal: goal, child_tasks: created_tasks}} =
               Tasks.create_goal_with_tasks(column, goal_attrs, child_tasks)

      assert goal.position == 0

      positions = Enum.map(created_tasks, & &1.position)
      assert length(Enum.uniq(positions)) == 3
      assert Enum.sort(positions) == positions
      assert Enum.all?(positions, &(&1 > goal.position))
    end

    test "rolls back everything if goal creation fails" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      invalid_goal_attrs = %{
        title: nil,
        created_by_id: user.id
      }

      child_tasks = [
        %{"title" => "Task 1", "type" => "work"}
      ]

      initial_task_count = Repo.aggregate(Task, :count, :id)

      assert {:error, :goal, changeset} =
               Tasks.create_goal_with_tasks(column, invalid_goal_attrs, child_tasks)

      assert changeset.errors[:title]

      final_task_count = Repo.aggregate(Task, :count, :id)
      assert final_task_count == initial_task_count
    end

    test "rolls back everything if child task creation fails" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      goal_attrs = %{
        title: "Valid Goal",
        created_by_id: user.id
      }

      child_tasks = [
        %{"title" => "Valid Task", "type" => "work"},
        %{"title" => nil, "type" => "work"}
      ]

      initial_task_count = Repo.aggregate(Task, :count, :id)

      assert {:error, _operation, _changeset} =
               Tasks.create_goal_with_tasks(column, goal_attrs, child_tasks)

      final_task_count = Repo.aggregate(Task, :count, :id)
      assert final_task_count == initial_task_count
    end

    test "goals do not count toward WIP limit" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{wip_limit: 1})

      # Create a work task that fills the WIP limit
      task_fixture(column)

      # Goals should not count toward WIP limit, so this should succeed
      goal_attrs = %{title: "Goal", created_by_id: user.id}
      child_tasks = [%{"title" => "Task", "type" => "work"}]

      assert {:ok, %{goal: goal, child_tasks: _child_tasks}} =
               Tasks.create_goal_with_tasks(column, goal_attrs, child_tasks)

      assert goal.type == :goal
    end

    test "work and defect tasks still respect WIP limit even with goals present" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{wip_limit: 2})

      # Create a goal (doesn't count toward limit)
      {:ok, goal} = Tasks.create_task(column, %{title: "Goal", type: "goal"})
      assert goal.type == :goal

      # Create 2 work tasks (fills the WIP limit)
      {:ok, _task1} = Tasks.create_task(column, %{title: "Work 1", type: "work"})
      {:ok, _task2} = Tasks.create_task(column, %{title: "Work 2", type: "work"})

      # Try to create another work task (should fail)
      assert {:error, :wip_limit_reached} =
               Tasks.create_task(column, %{title: "Work 3", type: "work"})

      # Try to create a defect (should also fail)
      assert {:error, :wip_limit_reached} =
               Tasks.create_task(column, %{title: "Defect 1", type: "defect"})

      # But creating another goal should succeed
      assert {:ok, goal2} = Tasks.create_task(column, %{title: "Goal 2", type: "goal"})
      assert goal2.type == :goal
    end

    test "sets created_by_agent when provided" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      goal_attrs = %{
        title: "AI Created Goal",
        created_by_id: user.id,
        created_by_agent: "Claude Sonnet 4.5"
      }

      child_tasks = [
        %{"title" => "AI Task", "type" => "work", "created_by_agent" => "Claude Sonnet 4.5"}
      ]

      assert {:ok, %{goal: goal, child_tasks: [child_task]}} =
               Tasks.create_goal_with_tasks(column, goal_attrs, child_tasks)

      assert goal.created_by_agent == "Claude Sonnet 4.5"
      assert child_task.created_by_agent == "Claude Sonnet 4.5"
    end

    test "creates task history entries for goal and all child tasks" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      goal_attrs = %{title: "Goal", created_by_id: user.id}
      child_tasks = [%{"title" => "Task", "type" => "work"}]

      assert {:ok, %{goal: goal, child_tasks: [child_task]}} =
               Tasks.create_goal_with_tasks(column, goal_attrs, child_tasks)

      goal_with_history = Tasks.get_task_with_history!(goal.id)
      assert Enum.any?(goal_with_history.task_histories, fn h -> h.type == :creation end)

      child_with_history = Tasks.get_task_with_history!(child_task.id)
      assert Enum.any?(child_with_history.task_histories, fn h -> h.type == :creation end)
    end

    test "preserves all AI-optimized fields from child task attributes" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      goal_attrs = %{title: "Goal", created_by_id: user.id}

      child_tasks = [
        %{
          "title" => "Rich Task",
          "type" => "work",
          "complexity" => "large",
          "why" => "To test rich fields",
          "what" => "Verify all fields are preserved",
          "patterns_to_follow" => "Follow existing patterns",
          "verification_steps" => [
            %{
              "step_type" => "command",
              "step_text" => "mix test",
              "position" => 0
            }
          ]
        }
      ]

      assert {:ok, %{child_tasks: [task]}} =
               Tasks.create_goal_with_tasks(column, goal_attrs, child_tasks)

      assert task.complexity == :large
      assert task.why == "To test rich fields"
      assert task.what == "Verify all fields are preserved"
      assert task.patterns_to_follow == "Follow existing patterns"
      assert is_list(task.verification_steps)
      assert length(task.verification_steps) == 1

      step = hd(task.verification_steps)
      assert step.step_type == "command"
      assert step.step_text == "mix test"
    end

    test "deleting all child tasks also deletes the parent goal" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      goal_attrs = %{
        "title" => "Goal to be deleted",
        "type" => "goal",
        "created_by_id" => user.id
      }

      child_tasks = [
        %{"title" => "Child Task 1", "type" => "work"},
        %{"title" => "Child Task 2", "type" => "work"}
      ]

      assert {:ok, %{goal: goal, child_tasks: [task1, task2]}} =
               Tasks.create_goal_with_tasks(column, goal_attrs, child_tasks)

      goal_id = goal.id

      # Verify goal exists
      assert Tasks.get_task!(goal_id)

      # Delete first child task
      assert {:ok, _} = Tasks.delete_task(task1, Kanban.AccountsFixtures.user_fixture())

      # Goal should still exist
      assert Tasks.get_task!(goal_id)

      # Delete second child task
      assert {:ok, _} = Tasks.delete_task(task2, Kanban.AccountsFixtures.user_fixture())

      # Goal should be automatically deleted
      assert_raise Ecto.NoResultsError, fn ->
        Tasks.get_task!(goal_id)
      end
    end

    test "converts index-based dependencies to task identifiers" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      goal_attrs = %{
        "title" => "Test Goal with Dependencies",
        "type" => "goal",
        "created_by_id" => user.id
      }

      child_tasks = [
        %{"title" => "First Task", "type" => "work"},
        %{"title" => "Second Task", "type" => "work", "dependencies" => [0]},
        %{"title" => "Third Task", "type" => "work", "dependencies" => [0, 1]}
      ]

      assert {:ok, %{goal: _goal, child_tasks: [task1, task2, task3]}} =
               Tasks.create_goal_with_tasks(column, goal_attrs, child_tasks)

      # First task has no dependencies
      assert task1.dependencies == []

      # Second task depends on first task (index 0 converted to task1's identifier)
      assert task2.dependencies == [task1.identifier]

      # Third task depends on first and second tasks
      assert task3.dependencies == [task1.identifier, task2.identifier]
    end

    test "allows mixing index-based and string identifier dependencies" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      # Create a separate task first to reference by identifier
      existing_task = task_fixture(column, %{title: "Existing Task", type: :work})

      goal_attrs = %{
        "title" => "Test Goal",
        "type" => "goal",
        "created_by_id" => user.id
      }

      child_tasks = [
        %{"title" => "First Task", "type" => "work"},
        %{
          "title" => "Second Task",
          "type" => "work",
          "dependencies" => [0, existing_task.identifier]
        }
      ]

      assert {:ok, %{goal: _goal, child_tasks: [task1, task2]}} =
               Tasks.create_goal_with_tasks(column, goal_attrs, child_tasks)

      # Second task has dependencies on both the first child task (by index) and the existing task (by identifier)
      assert Enum.sort(task2.dependencies) ==
               Enum.sort([task1.identifier, existing_task.identifier])
    end

    test "handles different task types with index-based dependencies" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      goal_attrs = %{
        "title" => "Mixed Type Goal",
        "type" => "goal",
        "created_by_id" => user.id
      }

      child_tasks = [
        %{"title" => "Work Task", "type" => "work"},
        %{"title" => "Defect Task", "type" => "defect"},
        %{"title" => "Another Work Task", "type" => "work", "dependencies" => [0, 1]}
      ]

      assert {:ok, %{goal: _goal, child_tasks: [task1, task2, task3]}} =
               Tasks.create_goal_with_tasks(column, goal_attrs, child_tasks)

      # Verify types are different (W1, D1, W2)
      assert task1.type == :work
      assert task2.type == :defect
      assert task3.type == :work

      # Third task correctly depends on both
      assert task3.dependencies == [task1.identifier, task2.identifier]
    end

    test "handles invalid index gracefully" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      goal_attrs = %{
        "title" => "Test Goal",
        "type" => "goal",
        "created_by_id" => user.id
      }

      # Index 99 doesn't exist (only indices 0-1 valid)
      child_tasks = [
        %{"title" => "First Task", "type" => "work"},
        %{"title" => "Second Task", "type" => "work", "dependencies" => [99]}
      ]

      # Should fail validation because dependency 99 won't resolve to a valid identifier
      assert {:error, _operation, _changeset} =
               Tasks.create_goal_with_tasks(column, goal_attrs, child_tasks)
    end

    test "sets blocked status for tasks with incomplete dependencies on creation" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      goal_attrs = %{
        "title" => "Test Goal with Blocking",
        "type" => "goal",
        "created_by_id" => user.id
      }

      child_tasks = [
        %{"title" => "First Task", "type" => "work"},
        %{"title" => "Second Task", "type" => "work", "dependencies" => [0]},
        %{"title" => "Third Task", "type" => "work", "dependencies" => [0, 1]}
      ]

      assert {:ok, %{goal: _goal, child_tasks: [task1, task2, task3]}} =
               Tasks.create_goal_with_tasks(column, goal_attrs, child_tasks)

      # First task has no dependencies, should be :open
      assert task1.status == :open

      # Second task depends on incomplete first task, should be :blocked
      assert task2.status == :blocked
      assert task2.dependencies == [task1.identifier]

      # Third task depends on incomplete tasks, should be :blocked
      assert task3.status == :blocked
      assert task3.dependencies == [task1.identifier, task2.identifier]
    end

    test "sets open status for tasks whose dependencies are already complete" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      # Create and complete a task first
      completed_task = task_fixture(column, %{title: "Completed Task", type: :work})

      {:ok, completed_task} =
        Tasks.update_task(completed_task, %{status: :completed, completed_at: DateTime.utc_now()})

      goal_attrs = %{
        "title" => "Test Goal",
        "type" => "goal",
        "created_by_id" => user.id
      }

      child_tasks = [
        %{
          "title" => "Task with completed dependency",
          "type" => "work",
          "dependencies" => [completed_task.identifier]
        }
      ]

      assert {:ok, %{child_tasks: [task]}} =
               Tasks.create_goal_with_tasks(column, goal_attrs, child_tasks)

      # Task depends on a completed task, should be :open
      assert task.status == :open
      assert task.dependencies == [completed_task.identifier]
    end

    test "correctly handles mixed complete and incomplete dependencies" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      # Create one completed and one incomplete task
      completed_task = task_fixture(column, %{title: "Completed", type: :work})

      {:ok, completed_task} =
        Tasks.update_task(completed_task, %{status: :completed, completed_at: DateTime.utc_now()})

      incomplete_task = task_fixture(column, %{title: "Incomplete", type: :work})

      goal_attrs = %{
        "title" => "Test Goal",
        "type" => "goal",
        "created_by_id" => user.id
      }

      child_tasks = [
        %{
          "title" => "Mixed dependencies task",
          "type" => "work",
          "dependencies" => [completed_task.identifier, incomplete_task.identifier]
        }
      ]

      assert {:ok, %{child_tasks: [task]}} =
               Tasks.create_goal_with_tasks(column, goal_attrs, child_tasks)

      # Has at least one incomplete dependency, should be :blocked
      assert task.status == :blocked

      assert Enum.sort(task.dependencies) ==
               Enum.sort([completed_task.identifier, incomplete_task.identifier])
    end

    test "places goal at top of column when child tasks trigger move" do
      user = user_fixture()
      board = board_fixture(user)
      backlog = column_fixture(board, %{name: "Backlog", position: 0})
      ready = column_fixture(board, %{name: "Ready", position: 1})

      # Create a couple of existing tasks in ready column
      _existing_task1 = task_fixture(ready, %{title: "Existing 1", type: :work})
      _existing_task2 = task_fixture(ready, %{title: "Existing 2", type: :work})

      # Create a goal with child tasks in backlog
      goal_attrs = %{
        "title" => "Test Goal",
        "type" => "goal",
        "created_by_id" => user.id
      }

      child_tasks = [
        %{"title" => "Child Task 1", "type" => "work"}
      ]

      assert {:ok, %{goal: goal, child_tasks: [child_task]}} =
               Tasks.create_goal_with_tasks(backlog, goal_attrs, child_tasks)

      # Move child task to ready column
      assert {:ok, moved_child} = Tasks.move_task(child_task, ready, 2)

      # Verify the goal moved to ready
      updated_goal = Tasks.get_task!(goal.id)
      assert updated_goal.column_id == ready.id

      # Get all tasks in ready column sorted by position
      tasks_in_ready = Tasks.list_tasks(ready) |> Enum.sort_by(& &1.position)

      # Goal should be positioned before its child
      assert updated_goal.position < moved_child.id

      # Find goal position in the sorted list
      goal_index = Enum.find_index(tasks_in_ready, &(&1.id == updated_goal.id))
      child_index = Enum.find_index(tasks_in_ready, &(&1.id == moved_child.id))

      assert goal_index < child_index,
             "Goal should be positioned before its child in the sorted list"
    end

    test "places goal after existing goals when multiple goals exist" do
      user = user_fixture()
      board = board_fixture(user)
      backlog = column_fixture(board, %{name: "Backlog", position: 0})
      ready = column_fixture(board, %{name: "Ready", position: 1})

      # Create an existing goal in ready column
      existing_goal = task_fixture(ready, %{title: "Existing Goal", type: :goal})

      _existing_goal_child =
        task_fixture(ready, %{title: "Goal 1 Child", parent_id: existing_goal.id})

      # Create some regular tasks
      _task1 = task_fixture(ready, %{title: "Task 1", type: :work})
      _task2 = task_fixture(ready, %{title: "Task 2", type: :work})

      # Create a new goal with child in backlog
      new_goal_attrs = %{
        "title" => "New Goal",
        "type" => "goal",
        "created_by_id" => user.id
      }

      child_tasks = [
        %{"title" => "New Goal Child", "type" => "work"}
      ]

      assert {:ok, %{goal: new_goal, child_tasks: [new_child]}} =
               Tasks.create_goal_with_tasks(backlog, new_goal_attrs, child_tasks)

      # Move child task to ready column
      assert {:ok, _moved_child} = Tasks.move_task(new_child, ready, 4)

      # Get all tasks in ready column
      tasks_in_ready = Tasks.list_tasks(ready) |> Enum.sort_by(& &1.position)

      # Extract goals and non-goals
      goals = Enum.filter(tasks_in_ready, &(&1.type == :goal))
      _regular_tasks = Enum.filter(tasks_in_ready, &(&1.type != :goal))

      # Both goals should be at the top
      assert length(goals) == 2
      assert hd(tasks_in_ready).type == :goal
      assert Enum.at(tasks_in_ready, 1).type == :goal

      # All regular tasks should be after all goals
      first_regular_task_index = Enum.find_index(tasks_in_ready, &(&1.type != :goal))
      assert first_regular_task_index >= 2

      # Verify new goal is after existing goal
      updated_new_goal = Tasks.get_task!(new_goal.id)
      updated_existing_goal = Tasks.get_task!(existing_goal.id)
      assert updated_new_goal.position > updated_existing_goal.position
    end

    test "broadcasts task_updated event when blocking status is set on creation" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      # Subscribe to board updates
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{board.id}")

      goal_attrs = %{
        "title" => "Test Goal",
        "type" => "goal",
        "created_by_id" => user.id
      }

      child_tasks = [
        %{"title" => "First Task", "type" => "work"},
        %{"title" => "Second Task", "type" => "work", "dependencies" => [0]}
      ]

      assert {:ok, %{child_tasks: [_task1, task2]}} =
               Tasks.create_goal_with_tasks(column, goal_attrs, child_tasks)

      # Should receive task_updated for the blocked task (blocking status update)
      assert_receive {:task_updated, updated_task}
      assert updated_task.id == task2.id
      assert updated_task.status == :blocked
    end

    test "children inherit goal's assigned_to_id when their attrs omit it" do
      alice = user_fixture()
      board = board_fixture(alice)
      column = column_fixture(board)

      goal_attrs = %{
        title: "Goal owned by Alice",
        created_by_id: alice.id,
        assigned_to_id: alice.id
      }

      child_tasks = [
        %{"title" => "Inherits", "type" => "work"},
        %{"title" => "Also inherits", "type" => "work"}
      ]

      assert {:ok, %{goal: goal, child_tasks: children}} =
               Tasks.create_goal_with_tasks(column, goal_attrs, child_tasks)

      assert goal.assigned_to_id == alice.id

      Enum.each(children, fn child ->
        assert child.assigned_to_id == alice.id
      end)
    end

    test "explicit child assigned_to_id wins over goal-level inheritance" do
      alice = user_fixture()
      bob = user_fixture()
      board = board_fixture(alice)
      column = column_fixture(board)

      goal_attrs = %{
        title: "Alice's goal",
        created_by_id: alice.id,
        assigned_to_id: alice.id
      }

      child_tasks = [
        %{"title" => "Inherits Alice", "type" => "work"},
        %{"title" => "Bob's child", "type" => "work", "assigned_to_id" => bob.id},
        %{"title" => "Explicitly nil", "type" => "work", "assigned_to_id" => nil}
      ]

      assert {:ok, %{child_tasks: children}} =
               Tasks.create_goal_with_tasks(column, goal_attrs, child_tasks)

      [inherits_alice, bobs_child, explicit_nil] =
        Enum.sort_by(children, & &1.position)

      assert inherits_alice.assigned_to_id == alice.id
      assert bobs_child.assigned_to_id == bob.id
      assert is_nil(explicit_nil.assigned_to_id)
    end
  end

  describe "archive_task/1" do
    test "archives a task by setting archived_at" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      assert task.archived_at == nil

      assert {:ok, archived_task} = Tasks.archive_task(task)
      assert archived_task.archived_at != nil
      assert %DateTime{} = archived_task.archived_at
    end

    test "archiving already archived task updates archived_at" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      assert {:ok, first_archived} = Tasks.archive_task(task)
      first_timestamp = first_archived.archived_at

      Process.sleep(1000)

      assert {:ok, second_archived} = Tasks.archive_task(first_archived)
      assert DateTime.compare(second_archived.archived_at, first_timestamp) == :gt
    end

    test "emits telemetry event when archiving task" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      attach_telemetry([:kanban, :task, :archived])

      assert {:ok, archived_task} = Tasks.archive_task(task)

      assert_receive {:telemetry_event, [:kanban, :task, :archived], measurements, metadata}
      assert measurements == %{count: 1}
      assert metadata.task_id == archived_task.id
      assert metadata.identifier == archived_task.identifier
    end

    test "archiving a goal emits archived for each child with via and goal_id" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      goal = task_fixture(column, %{type: :goal, title: "Goal"})
      child = task_fixture(column, %{title: "Child", parent_id: goal.id})

      attach_telemetry([:kanban, :task, :archived])

      assert {:ok, _archived_goal} = Tasks.archive_task(goal)

      assert_receive {:telemetry_event, [:kanban, :task, :archived], %{count: 1},
                      %{task_id: child_id, via: :goal_cascade, goal_id: goal_id}}

      assert child_id == child.id
      assert goal_id == goal.id
    end

    test "archives a task with review_status set but reviewed_by_id nil" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      # Simulate agent-created task with incomplete review metadata
      reviewed_at = DateTime.utc_now() |> DateTime.truncate(:second)

      Kanban.Tasks.Task
      |> where([t], t.id == ^task.id)
      |> Kanban.Repo.update_all(
        set: [review_status: :approved, reviewed_at: reviewed_at, reviewed_by_id: nil]
      )

      task = Tasks.get_task!(task.id)
      assert task.review_status == :approved
      assert is_nil(task.reviewed_by_id)

      assert {:ok, archived_task} = Tasks.archive_task(task)
      assert archived_task.archived_at != nil
    end

    test "archives a task with status completed but completed_at nil" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      # Simulate task with incomplete completion metadata
      Kanban.Tasks.Task
      |> where([t], t.id == ^task.id)
      |> Kanban.Repo.update_all(set: [status: :completed, completed_at: nil])

      task = Tasks.get_task!(task.id)
      assert task.status == :completed
      assert is_nil(task.completed_at)

      assert {:ok, archived_task} = Tasks.archive_task(task)
      assert archived_task.archived_at != nil
    end
  end

  describe "bulk_archive_completed_tasks_older_than/2" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      %{user: user, board: board, column: column}
    end

    test "archives completed tasks older than the cutoff and returns the count",
         %{board: board, column: column} do
      old1 = task_fixture(column) |> set_completed!(days_ago(45))
      old2 = task_fixture(column) |> set_completed!(days_ago(60))
      recent = task_fixture(column) |> set_completed!(days_ago(10))

      assert {:ok, 2} = Tasks.bulk_archive_completed_tasks_older_than(board.id)

      assert Tasks.get_task!(old1.id).archived_at != nil
      assert Tasks.get_task!(old2.id).archived_at != nil
      assert Tasks.get_task!(recent.id).archived_at == nil
    end

    test "sets archive_reason to :completed on archived tasks",
         %{board: board, column: column} do
      task = task_fixture(column) |> set_completed!(days_ago(45))

      assert {:ok, 1} = Tasks.bulk_archive_completed_tasks_older_than(board.id)

      reloaded = Tasks.get_task!(task.id)
      assert reloaded.archive_reason == :completed
    end

    test "does not archive tasks completed within the cutoff window",
         %{board: board, column: column} do
      recent = task_fixture(column) |> set_completed!(days_ago(5))

      assert {:ok, 0} = Tasks.bulk_archive_completed_tasks_older_than(board.id)
      assert Tasks.get_task!(recent.id).archived_at == nil
    end

    test "does not touch already-archived tasks",
         %{board: board, column: column} do
      task = task_fixture(column) |> set_completed!(days_ago(45))
      {:ok, first_archived} = Tasks.archive_task(task)
      original_archived_at = first_archived.archived_at

      assert {:ok, 0} = Tasks.bulk_archive_completed_tasks_older_than(board.id)

      reloaded = Tasks.get_task!(task.id)
      assert DateTime.compare(reloaded.archived_at, original_archived_at) == :eq
    end

    test "does not archive non-completed tasks regardless of timestamp",
         %{board: board, column: column} do
      open_task = task_fixture(column)

      Kanban.Tasks.Task
      |> where([t], t.id == ^open_task.id)
      |> Kanban.Repo.update_all(set: [completed_at: days_ago(90)])

      assert {:ok, 0} = Tasks.bulk_archive_completed_tasks_older_than(board.id)
      assert Tasks.get_task!(open_task.id).archived_at == nil
    end

    test "does not archive tasks where completed_at is nil even if status is :completed",
         %{board: board, column: column} do
      task = task_fixture(column) |> set_completed!(nil)

      assert {:ok, 0} = Tasks.bulk_archive_completed_tasks_older_than(board.id)
      assert Tasks.get_task!(task.id).archived_at == nil
    end

    test "is scoped to the supplied board and does not affect other boards",
         %{board: board, column: column} do
      other_user = user_fixture()
      other_board = board_fixture(other_user)
      other_column = column_fixture(other_board)

      this_board_task = task_fixture(column) |> set_completed!(days_ago(45))
      other_board_task = task_fixture(other_column) |> set_completed!(days_ago(45))

      assert {:ok, 1} = Tasks.bulk_archive_completed_tasks_older_than(board.id)

      assert Tasks.get_task!(this_board_task.id).archived_at != nil
      assert Tasks.get_task!(other_board_task.id).archived_at == nil
    end

    test "respects a custom cutoff_days argument",
         %{board: board, column: column} do
      ten_day_old = task_fixture(column) |> set_completed!(days_ago(10))
      two_day_old = task_fixture(column) |> set_completed!(days_ago(2))

      assert {:ok, 1} = Tasks.bulk_archive_completed_tasks_older_than(board.id, 7)

      assert Tasks.get_task!(ten_day_old.id).archived_at != nil
      assert Tasks.get_task!(two_day_old.id).archived_at == nil
    end

    test "returns {:ok, 0} when no tasks match", %{board: board} do
      assert {:ok, 0} = Tasks.bulk_archive_completed_tasks_older_than(board.id)
    end

    test "emits [:kanban, :task, :bulk_archived] telemetry with count and board_id",
         %{board: board, column: column} do
      _t1 = task_fixture(column) |> set_completed!(days_ago(45))
      _t2 = task_fixture(column) |> set_completed!(days_ago(60))

      attach_telemetry([:kanban, :task, :bulk_archived])

      assert {:ok, 2} = Tasks.bulk_archive_completed_tasks_older_than(board.id)

      assert_receive {:telemetry_event, [:kanban, :task, :bulk_archived], measurements, metadata}
      assert measurements.count == 2
      assert metadata.board_id == board.id
    end

    test "still emits telemetry (with count 0) when no tasks match",
         %{board: board} do
      attach_telemetry([:kanban, :task, :bulk_archived])

      assert {:ok, 0} = Tasks.bulk_archive_completed_tasks_older_than(board.id)

      assert_receive {:telemetry_event, [:kanban, :task, :bulk_archived], %{count: 0}, %{}}
    end
  end

  describe "unarchive_task/1" do
    test "unarchives a task by setting archived_at to nil" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      {:ok, archived_task} = Tasks.archive_task(task)
      assert archived_task.archived_at != nil

      assert {:ok, unarchived_task} = Tasks.unarchive_task(archived_task)
      assert unarchived_task.archived_at == nil
    end

    test "unarchiving non-archived task keeps archived_at as nil" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)

      assert task.archived_at == nil

      assert {:ok, unarchived_task} = Tasks.unarchive_task(task)
      assert unarchived_task.archived_at == nil
    end

    test "emits telemetry event when unarchiving task" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      task = task_fixture(column)
      {:ok, archived_task} = Tasks.archive_task(task)

      attach_telemetry([:kanban, :task, :unarchived])

      assert {:ok, unarchived_task} = Tasks.unarchive_task(archived_task)

      assert_receive {:telemetry_event, [:kanban, :task, :unarchived], measurements, metadata}
      assert measurements == %{count: 1}
      assert metadata == %{task_id: unarchived_task.id, identifier: unarchived_task.identifier}
    end
  end

  describe "promote_goal_to_ready/2" do
    test "moves goal and its backlog children to the Ready column" do
      user = user_fixture()
      board = board_fixture(user)
      backlog = column_fixture(board, %{name: "Backlog"})
      ready = column_fixture(board, %{name: "Ready"})

      goal = task_fixture(backlog, %{type: :goal, title: "Test Goal"})
      child1 = task_fixture(backlog, %{title: "Child 1", parent_id: goal.id})
      child2 = task_fixture(backlog, %{title: "Child 2", parent_id: goal.id})

      assert {:ok, 3} = Tasks.promote_goal_to_ready(goal, board.id)

      updated_goal = Tasks.get_task!(goal.id)
      updated_child1 = Tasks.get_task!(child1.id)
      updated_child2 = Tasks.get_task!(child2.id)

      assert updated_goal.column_id == ready.id
      assert updated_child1.column_id == ready.id
      assert updated_child2.column_id == ready.id
    end

    test "only moves children that are in the backlog column" do
      user = user_fixture()
      board = board_fixture(user)
      backlog = column_fixture(board, %{name: "Backlog"})
      ready = column_fixture(board, %{name: "Ready"})
      doing = column_fixture(board, %{name: "Doing"})

      goal = task_fixture(backlog, %{type: :goal, title: "Test Goal"})
      backlog_child = task_fixture(backlog, %{title: "Backlog Child", parent_id: goal.id})
      doing_child = task_fixture(doing, %{title: "Doing Child", parent_id: goal.id})

      assert {:ok, 2} = Tasks.promote_goal_to_ready(goal, board.id)

      updated_backlog_child = Tasks.get_task!(backlog_child.id)
      updated_doing_child = Tasks.get_task!(doing_child.id)

      assert updated_backlog_child.column_id == ready.id
      assert updated_doing_child.column_id == doing.id
    end

    test "returns error when task is not a goal" do
      user = user_fixture()
      board = board_fixture(user)
      backlog = column_fixture(board, %{name: "Backlog"})
      _ready = column_fixture(board, %{name: "Ready"})

      task = task_fixture(backlog, %{type: :work, title: "Regular Task"})

      assert {:error, :not_a_goal} = Tasks.promote_goal_to_ready(task, board.id)
    end

    test "returns error when Backlog column does not exist" do
      user = user_fixture()
      board = board_fixture(user)
      ready = column_fixture(board, %{name: "Ready"})

      goal = task_fixture(ready, %{type: :goal, title: "Test Goal"})

      assert {:error, :column_not_found} = Tasks.promote_goal_to_ready(goal, board.id)
    end

    test "sets status to open for moved tasks" do
      user = user_fixture()
      board = board_fixture(user)
      backlog = column_fixture(board, %{name: "Backlog"})
      _ready = column_fixture(board, %{name: "Ready"})

      goal = task_fixture(backlog, %{type: :goal, title: "Test Goal"})
      child = task_fixture(backlog, %{title: "Child Task", parent_id: goal.id})

      assert {:ok, 2} = Tasks.promote_goal_to_ready(goal, board.id)

      updated_goal = Tasks.get_task!(goal.id)
      updated_child = Tasks.get_task!(child.id)

      assert updated_goal.status == :open
      assert updated_child.status == :open
    end

    test "creates move history records for moved tasks" do
      user = user_fixture()
      board = board_fixture(user)
      backlog = column_fixture(board, %{name: "Backlog"})
      _ready = column_fixture(board, %{name: "Ready"})

      goal = task_fixture(backlog, %{type: :goal, title: "Test Goal"})
      _child = task_fixture(backlog, %{title: "Child Task", parent_id: goal.id})

      assert {:ok, 2} = Tasks.promote_goal_to_ready(goal, board.id)

      goal_with_history = Tasks.get_task_with_history!(goal.id)

      assert Enum.any?(goal_with_history.task_histories, fn h ->
               h.from_column == "Backlog" and h.to_column == "Ready"
             end)
    end
  end

  describe "get_tasks_with_automated_verification/1" do
    test "finds tasks with command-based verification steps" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, task_with_commands} =
        Tasks.create_task(column, %{
          title: "Task with commands",
          verification_steps: [
            %{
              step_type: "command",
              step_text: "mix test",
              expected_result: "All pass",
              position: 0
            }
          ]
        })

      {:ok, _task_with_manual} =
        Tasks.create_task(column, %{
          title: "Task with manual steps",
          verification_steps: [
            %{
              step_type: "manual",
              step_text: "Check the UI",
              expected_result: "Looks good",
              position: 0
            }
          ]
        })

      results = Tasks.get_tasks_with_automated_verification(board.id)

      assert length(results) == 1
      assert hd(results).id == task_with_commands.id
    end

    test "returns empty list when no tasks have command verification" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, _task} =
        Tasks.create_task(column, %{
          title: "Task without verification",
          verification_steps: []
        })

      results = Tasks.get_tasks_with_automated_verification(board.id)

      assert results == []
    end

    test "finds tasks with mixed verification steps including commands" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, mixed_task} =
        Tasks.create_task(column, %{
          title: "Task with mixed steps",
          verification_steps: [
            %{
              step_type: "manual",
              step_text: "Review code",
              expected_result: "Looks correct",
              position: 0
            },
            %{
              step_type: "command",
              step_text: "mix credo --strict",
              expected_result: "No issues",
              position: 1
            }
          ]
        })

      results = Tasks.get_tasks_with_automated_verification(board.id)

      assert length(results) == 1
      assert hd(results).id == mixed_task.id
    end
  end

  describe "claim_next_task/5 with specific identifier" do
    setup do
      user = Kanban.AccountsFixtures.user_fixture()
      board = Kanban.BoardsFixtures.ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))
      doing_column = Enum.find(columns, &(&1.name == "Doing"))

      %{user: user, board: board, ready_column: ready_column, doing_column: doing_column}
    end

    test "claims a specific task by identifier", %{
      ready_column: column,
      board: board,
      user: user,
      doing_column: doing_column
    } do
      {:ok, task1} =
        Tasks.create_task(column, %{
          "title" => "First Task",
          "status" => "open",
          "priority" => "low",
          "created_by_id" => user.id
        })

      {:ok, task2} =
        Tasks.create_task(column, %{
          "title" => "Second Task",
          "status" => "open",
          "priority" => "critical",
          "created_by_id" => user.id
        })

      # Claim the lower-priority task by identifier (not the next one by priority)
      {:ok, result, _hook_info} = Tasks.claim_next_task([], user, board.id, task1.identifier)

      assert result.id == task1.id
      assert result.status == :in_progress
      assert result.column_id == doing_column.id

      # Verify task2 (higher priority) is still available
      next = Tasks.get_next_task([], board.id)
      assert next.id == task2.id
    end

    test "returns error for non-existent identifier", %{board: board, user: user} do
      result = Tasks.claim_next_task([], user, board.id, "W99999")

      assert result == {:error, :no_tasks_available}
    end

    test "respects capability requirements when claiming by identifier", %{
      ready_column: column,
      board: board,
      user: user
    } do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "DevOps Task",
          "status" => "open",
          "required_capabilities" => ["devops"],
          "created_by_id" => user.id
        })

      # Agent without devops capability can't claim
      result = Tasks.claim_next_task(["code_generation"], user, board.id, task.identifier)

      assert result == {:error, :no_tasks_available}
    end

    test "respects dependency requirements when claiming by identifier", %{
      ready_column: column,
      board: board,
      user: user
    } do
      {:ok, dep_task} =
        Tasks.create_task(column, %{
          "title" => "Dependency",
          "status" => "open",
          "created_by_id" => user.id
        })

      {:ok, blocked_task} =
        Tasks.create_task(column, %{
          "title" => "Blocked Task",
          "status" => "open",
          "dependencies" => [dep_task.identifier],
          "created_by_id" => user.id
        })

      # Can't claim blocked task even by identifier
      result = Tasks.claim_next_task([], user, board.id, blocked_task.identifier)

      assert result == {:error, :no_tasks_available}
    end

    test "claims task by identifier with empty capabilities", %{
      ready_column: column,
      board: board,
      user: user,
      doing_column: doing_column
    } do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Any Agent Task",
          "status" => "open",
          "required_capabilities" => ["testing"],
          "created_by_id" => user.id
        })

      # Empty capabilities means any task can be claimed
      {:ok, result, _hook_info} = Tasks.claim_next_task([], user, board.id, task.identifier)

      assert result.id == task.id
      assert result.column_id == doing_column.id
    end
  end

  describe "claim_next_task/5 with assigned_to_id gate" do
    setup do
      alice = Kanban.AccountsFixtures.user_fixture()
      bob = Kanban.AccountsFixtures.user_fixture()
      board = Kanban.BoardsFixtures.ai_optimized_board_fixture(alice)
      # bob is a legitimate board member with write access — these tests exercise
      # the assignment gate, not the W1430 board-access gate.
      {:ok, _} = Kanban.Boards.add_user_to_board(board, bob, :modify, alice)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))
      doing_column = Enum.find(columns, &(&1.name == "Doing"))

      %{
        alice: alice,
        bob: bob,
        board: board,
        ready_column: ready_column,
        doing_column: doing_column
      }
    end

    test "the assigned user can claim their own task", %{
      alice: alice,
      board: board,
      ready_column: column,
      doing_column: doing_column
    } do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Alice's task",
          "status" => "open",
          "created_by_id" => alice.id,
          "assigned_to_id" => alice.id
        })

      {:ok, result, _hook_info} = Tasks.claim_next_task([], alice, board.id, task.identifier)

      assert result.id == task.id
      assert result.status == :in_progress
      assert result.column_id == doing_column.id
      assert result.assigned_to_id == alice.id
    end

    test "a different user cannot claim an assigned task", %{
      alice: alice,
      bob: bob,
      board: board,
      ready_column: column
    } do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Alice's task",
          "status" => "open",
          "created_by_id" => alice.id,
          "assigned_to_id" => alice.id
        })

      result = Tasks.claim_next_task([], bob, board.id, task.identifier)

      assert result == {:error, :assigned_to_other_user}

      reloaded = Kanban.Repo.get!(Kanban.Tasks.Task, task.id)
      assert reloaded.status == :open
      assert reloaded.assigned_to_id == alice.id
      assert is_nil(reloaded.claimed_at)
    end

    test "a different user cannot re-claim an Alice-assigned task with an expired claim", %{
      alice: alice,
      bob: bob,
      board: board,
      ready_column: column
    } do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Alice's task",
          "status" => "open",
          "created_by_id" => alice.id,
          "assigned_to_id" => alice.id
        })

      # Simulate an expired claim Alice once held: status :in_progress with
      # claim_expires_at in the past. Other agents would normally be able to
      # re-claim such a row; the assignment gate must prevent that.
      past = DateTime.utc_now() |> DateTime.add(-3600, :second)

      from(t in Kanban.Tasks.Task, where: t.id == ^task.id)
      |> Kanban.Repo.update_all(set: [status: :in_progress, claim_expires_at: past])

      # Bob targets the identifier directly — the gate must still hold.
      result = Tasks.claim_next_task([], bob, board.id, task.identifier)

      assert result == {:error, :assigned_to_other_user}
    end

    test "an unassigned task remains claimable by anyone", %{
      bob: bob,
      board: board,
      ready_column: column,
      doing_column: doing_column
    } do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Open task",
          "status" => "open",
          "created_by_id" => bob.id
        })

      {:ok, result, _hook_info} = Tasks.claim_next_task([], bob, board.id, task.identifier)

      assert result.id == task.id
      assert result.column_id == doing_column.id
      assert result.assigned_to_id == bob.id
    end

    test "get_next_task hides assigned-to-other-user tasks from the queue", %{
      alice: alice,
      bob: bob,
      board: board,
      ready_column: column
    } do
      {:ok, _alice_task} =
        Tasks.create_task(column, %{
          "title" => "Alice's task",
          "status" => "open",
          "created_by_id" => alice.id,
          "assigned_to_id" => alice.id
        })

      {:ok, open_task} =
        Tasks.create_task(column, %{
          "title" => "Open task",
          "status" => "open",
          "created_by_id" => alice.id
        })

      # Bob's queue: only the unassigned task surfaces.
      result = Tasks.get_next_task([], board.id, bob.id)
      assert result.id == open_task.id
    end
  end

  describe "get_next_task/2 key_file conflict edge cases" do
    setup do
      user = Kanban.AccountsFixtures.user_fixture()
      board = Kanban.BoardsFixtures.ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))
      doing_column = Enum.find(columns, &(&1.name == "Doing"))
      review_column = Enum.find(columns, &(&1.name == "Review"))

      %{
        user: user,
        board: board,
        ready_column: ready_column,
        doing_column: doing_column,
        review_column: review_column
      }
    end

    test "excludes tasks with key_file conflicts in Review column", %{
      ready_column: ready_column,
      review_column: review_column,
      board: board,
      user: user
    } do
      {:ok, _review_task} =
        Tasks.create_task(review_column, %{
          "title" => "Review Task",
          "status" => "in_progress",
          "key_files" => [
            %{"file_path" => "lib/shared.ex", "note" => "Shared module", "position" => 0}
          ],
          "created_by_id" => user.id
        })

      {:ok, _conflicting} =
        Tasks.create_task(ready_column, %{
          "title" => "Conflicting Ready Task",
          "status" => "open",
          "key_files" => [
            %{"file_path" => "lib/shared.ex", "note" => "Same module", "position" => 0}
          ],
          "created_by_id" => user.id
        })

      {:ok, safe_task} =
        Tasks.create_task(ready_column, %{
          "title" => "Safe Task",
          "status" => "open",
          "key_files" => [
            %{"file_path" => "lib/unique.ex", "note" => "Different file", "position" => 0}
          ],
          "created_by_id" => user.id
        })

      result = Tasks.get_next_task([], board.id)

      assert result.id == safe_task.id
    end

    test "returns task with nil key_files (no conflict possible)", %{
      ready_column: ready_column,
      doing_column: doing_column,
      board: board,
      user: user
    } do
      {:ok, _doing_task} =
        Tasks.create_task(doing_column, %{
          "title" => "Doing Task",
          "status" => "in_progress",
          "key_files" => [
            %{"file_path" => "lib/test.ex", "note" => "Test file", "position" => 0}
          ],
          "created_by_id" => user.id
        })

      {:ok, task_no_files} =
        Tasks.create_task(ready_column, %{
          "title" => "Task without key_files",
          "status" => "open",
          "created_by_id" => user.id
        })

      result = Tasks.get_next_task([], board.id)

      assert result.id == task_no_files.id
    end

    test "returns nil when all ready tasks conflict with doing tasks", %{
      ready_column: ready_column,
      doing_column: doing_column,
      board: board,
      user: user
    } do
      {:ok, _doing_task} =
        Tasks.create_task(doing_column, %{
          "title" => "Active Task",
          "status" => "in_progress",
          "key_files" => [
            %{"file_path" => "lib/a.ex", "note" => "File A", "position" => 0},
            %{"file_path" => "lib/b.ex", "note" => "File B", "position" => 1}
          ],
          "created_by_id" => user.id
        })

      {:ok, _ready1} =
        Tasks.create_task(ready_column, %{
          "title" => "Conflicts with A",
          "status" => "open",
          "key_files" => [
            %{"file_path" => "lib/a.ex", "note" => "Overlaps with A", "position" => 0}
          ],
          "created_by_id" => user.id
        })

      {:ok, _ready2} =
        Tasks.create_task(ready_column, %{
          "title" => "Conflicts with B",
          "status" => "open",
          "key_files" => [
            %{"file_path" => "lib/b.ex", "note" => "Overlaps with B", "position" => 0}
          ],
          "created_by_id" => user.id
        })

      result = Tasks.get_next_task([], board.id)

      assert result == nil
    end

    test "skips conflicting task and returns next non-conflicting one", %{
      ready_column: ready_column,
      doing_column: doing_column,
      board: board,
      user: user
    } do
      {:ok, _doing_task} =
        Tasks.create_task(doing_column, %{
          "title" => "Active Task",
          "status" => "in_progress",
          "key_files" => [
            %{"file_path" => "lib/conflict.ex", "note" => "Conflict file", "position" => 0}
          ],
          "created_by_id" => user.id
        })

      # Higher priority but conflicts
      {:ok, _conflicting} =
        Tasks.create_task(ready_column, %{
          "title" => "High Priority Conflicting",
          "status" => "open",
          "priority" => "critical",
          "key_files" => [
            %{"file_path" => "lib/conflict.ex", "note" => "Same file", "position" => 0}
          ],
          "created_by_id" => user.id
        })

      # Lower priority but safe
      {:ok, safe_task} =
        Tasks.create_task(ready_column, %{
          "title" => "Low Priority Safe",
          "status" => "open",
          "priority" => "low",
          "key_files" => [
            %{"file_path" => "lib/safe.ex", "note" => "Different file", "position" => 0}
          ],
          "created_by_id" => user.id
        })

      result = Tasks.get_next_task([], board.id)

      # Should skip the critical one (conflict) and return the low priority one
      assert result.id == safe_task.id
    end
  end

  describe "Tasks facade delegation" do
    test "get_tasks_modifying_file delegates to AgentQueries" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, task} =
        Tasks.create_task(column, %{
          title: "Task with files",
          key_files: [
            %{file_path: "lib/kanban/facade_test.ex", position: 0}
          ]
        })

      # Verify both facades return same result
      via_facade = Tasks.get_tasks_modifying_file(board.id, "lib/kanban/facade_test.ex")

      via_direct =
        Kanban.Tasks.AgentQueries.get_tasks_modifying_file(board.id, "lib/kanban/facade_test.ex")

      assert length(via_facade) == 1
      assert hd(via_facade).id == task.id
      assert Enum.map(via_facade, & &1.id) == Enum.map(via_direct, & &1.id)
    end

    test "get_tasks_requiring_technology delegates to AgentQueries" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, task} =
        Tasks.create_task(column, %{
          title: "Task with tech",
          technology_requirements: ["graphql", "absinthe"]
        })

      via_facade = Tasks.get_tasks_requiring_technology(board.id, "graphql")
      via_direct = Kanban.Tasks.AgentQueries.get_tasks_requiring_technology(board.id, "graphql")

      assert length(via_facade) == 1
      assert hd(via_facade).id == task.id
      assert Enum.map(via_facade, & &1.id) == Enum.map(via_direct, & &1.id)
    end

    test "get_tasks_with_automated_verification delegates to AgentQueries" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, task} =
        Tasks.create_task(column, %{
          title: "Task with verification",
          verification_steps: [
            %{step_type: "command", step_text: "mix test", expected_result: "Pass", position: 0}
          ]
        })

      via_facade = Tasks.get_tasks_with_automated_verification(board.id)
      via_direct = Kanban.Tasks.AgentQueries.get_tasks_with_automated_verification(board.id)

      assert via_facade != []
      assert Enum.any?(via_facade, &(&1.id == task.id))
      assert Enum.map(via_facade, & &1.id) == Enum.map(via_direct, & &1.id)
    end

    test "get_next_task delegates to AgentQueries" do
      user = Kanban.AccountsFixtures.user_fixture()
      board = Kanban.BoardsFixtures.ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))

      {:ok, task} =
        Tasks.create_task(ready_column, %{
          "title" => "Delegation Test Task",
          "status" => "open",
          "created_by_id" => user.id
        })

      via_facade = Tasks.get_next_task([], board.id)
      via_direct = Kanban.Tasks.AgentQueries.get_next_task([], board.id)

      assert via_facade.id == task.id
      assert via_facade.id == via_direct.id
    end
  end

  describe "complete_task/4" do
    setup do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))
      doing_column = Enum.find(columns, &(&1.name == "Doing"))
      review_column = Enum.find(columns, &(&1.name == "Review"))
      done_column = Enum.find(columns, &(&1.name == "Done"))

      {:ok, task} =
        Tasks.create_task(doing_column, %{
          "title" => "Task to Complete",
          "status" => "in_progress",
          "claimed_at" => DateTime.utc_now(),
          "claim_expires_at" => DateTime.add(DateTime.utc_now(), 3600, :second),
          "assigned_to_id" => user.id,
          "created_by_id" => user.id,
          "needs_review" => true
        })

      completion_params = %{
        "completion_summary" => "Implemented the feature",
        "actual_complexity" => "medium",
        "actual_files_changed" => "3 files",
        "time_spent_minutes" => 45
      }

      %{
        user: user,
        board: board,
        ready_column: ready_column,
        doing_column: doing_column,
        review_column: review_column,
        done_column: done_column,
        task: task,
        completion_params: completion_params
      }
    end

    test "moves task to Review column with completion details", %{
      task: task,
      user: user,
      review_column: review_column,
      completion_params: params
    } do
      {:ok, result, hooks} = Tasks.complete_task(task, user, params)

      assert result.column_id == review_column.id
      assert result.status == :in_progress
      assert result.completion_summary == "Implemented the feature"
      assert result.actual_complexity == :medium
      assert result.actual_files_changed == "3 files"
      assert result.time_spent_minutes == 45
      assert result.completed_by_id == user.id
      assert is_list(hooks)
    end

    test "flags a review-bound task that reaches Review with no changed_files diff (D128)", %{
      task: task,
      user: user,
      completion_params: params
    } do
      attach_telemetry([:kanban, :task, :changed_files_missing])

      # actual_files_changed is set (params) but changed_files defaults to [] —
      # the non-blocking safety net should flag it while completion still succeeds.
      {:ok, result, _hooks} = Tasks.complete_task(task, user, params)

      assert result.column_id

      assert_received {:telemetry_event, _event, %{count: 1},
                       %{task_id: task_id, identifier: identifier}}

      assert task_id == result.id
      assert identifier == result.identifier
    end

    test "does not flag a review-bound task whose changed_files diff is present (D128)", %{
      task: task,
      user: user,
      completion_params: params
    } do
      {:ok, _} =
        Kanban.Tasks.Lifecycle.update_changed_files(task, [
          %{"path" => "lib/foo.ex", "diff" => "patch"}
        ])

      task = Kanban.Repo.reload!(task)
      attach_telemetry([:kanban, :task, :changed_files_missing])

      {:ok, _result, _hooks} = Tasks.complete_task(task, user, params)

      refute_received {:telemetry_event, _event, _measurements, _metadata}
    end

    test "does not flag a needs_review=false task (out of review scope) (D128)", %{
      user: user,
      doing_column: doing_column,
      completion_params: params
    } do
      {:ok, auto_task} =
        Tasks.create_task(doing_column, %{
          "title" => "Auto-done task",
          "status" => "in_progress",
          "claimed_at" => DateTime.utc_now(),
          "claim_expires_at" => DateTime.add(DateTime.utc_now(), 3600, :second),
          "assigned_to_id" => user.id,
          "created_by_id" => user.id,
          "needs_review" => false
        })

      attach_telemetry([:kanban, :task, :changed_files_missing])

      # actual_files_changed set + changed_files empty, but needs_review=false auto-
      # moves to Done — it is never review-bound, so the audit must not fire.
      assert {:ok, _final_task, _hooks} = Tasks.complete_task(auto_task, user, params)
      refute_received {:telemetry_event, _event, _measurements, _metadata}
    end

    test "accepts review_report as optional parameter", %{
      task: task,
      user: user,
      review_column: review_column,
      completion_params: params
    } do
      params_with_report =
        Map.put(params, "review_report", "## Review\n\nAll criteria met.")

      {:ok, result, _hooks} = Tasks.complete_task(task, user, params_with_report)

      assert result.column_id == review_column.id
      assert result.review_report == "## Review\n\nAll criteria met."
    end

    test "succeeds without review_report (backward compatible)", %{
      task: task,
      user: user,
      completion_params: params
    } do
      {:ok, result, _hooks} = Tasks.complete_task(task, user, params)

      assert is_nil(result.review_report)
      assert result.completion_summary == "Implemented the feature"
    end

    test "persists workflow_steps when provided in params", %{
      task: task,
      user: user,
      completion_params: params
    } do
      steps = [
        %{"name" => "before_doing", "dispatched" => true, "duration_ms" => 50, "exit_code" => 0},
        %{"name" => "after_doing", "dispatched" => true, "duration_ms" => 200, "exit_code" => 0}
      ]

      params_with_steps = Map.put(params, "workflow_steps", steps)

      {:ok, result, _hooks} = Tasks.complete_task(task, user, params_with_steps)

      assert result.workflow_steps == steps
    end

    test "defaults workflow_steps to empty list when omitted from params", %{
      task: task,
      user: user,
      completion_params: params
    } do
      {:ok, result, _hooks} = Tasks.complete_task(task, user, params)

      assert result.workflow_steps == []
    end

    test "returns hooks for after_doing and before_review", %{
      task: task,
      user: user,
      completion_params: params
    } do
      {:ok, _result, hooks} = Tasks.complete_task(task, user, params)

      assert is_list(hooks)
      assert length(hooks) == 2

      hook_names = Enum.map(hooks, fn hook -> hook.name end)
      assert "after_doing" in hook_names
      assert "before_review" in hook_names
    end

    test "auto-moves to Done when needs_review is false", %{
      doing_column: doing_column,
      done_column: done_column,
      user: user,
      completion_params: params
    } do
      {:ok, task} =
        Tasks.create_task(doing_column, %{
          "title" => "Auto-complete Task",
          "status" => "in_progress",
          "claimed_at" => DateTime.utc_now(),
          "claim_expires_at" => DateTime.add(DateTime.utc_now(), 3600, :second),
          "assigned_to_id" => user.id,
          "created_by_id" => user.id,
          "needs_review" => false
        })

      {:ok, result, hooks} = Tasks.complete_task(task, user, params)

      assert result.column_id == done_column.id
      assert result.status == :completed
      assert result.completed_at != nil
      assert length(hooks) == 3

      hook_names = Enum.map(hooks, fn hook -> hook.name end)
      assert "after_doing" in hook_names
      assert "before_review" in hook_names
      assert "after_review" in hook_names
    end

    test "returns error when task status is not in_progress or blocked", %{
      ready_column: ready_column,
      user: user,
      completion_params: params
    } do
      {:ok, open_task} =
        Tasks.create_task(ready_column, %{
          "title" => "Open Task",
          "status" => "open",
          "created_by_id" => user.id
        })

      assert {:error, :invalid_status} = Tasks.complete_task(open_task, user, params)
    end

    test "returns error when user is not the assignee", %{
      task: task,
      completion_params: params
    } do
      other_user = user_fixture()
      assert {:error, :not_authorized} = Tasks.complete_task(task, other_user, params)
    end

    test "returns error when required params are missing", %{
      task: task,
      user: user
    } do
      incomplete_params = %{"completion_summary" => "Done"}
      assert {:error, changeset} = Tasks.complete_task(task, user, incomplete_params)
      assert changeset.valid? == false
    end

    test "validates actual_complexity inclusion", %{
      task: task,
      user: user,
      completion_params: params
    } do
      bad_params = Map.put(params, "actual_complexity", "huge")
      assert {:error, changeset} = Tasks.complete_task(task, user, bad_params)

      assert {"is invalid", _} =
               Keyword.get(changeset.errors, :actual_complexity)
    end

    test "validates time_spent_minutes is non-negative", %{
      task: task,
      user: user,
      completion_params: params
    } do
      bad_params = Map.put(params, "time_spent_minutes", -5)
      assert {:error, changeset} = Tasks.complete_task(task, user, bad_params)

      assert {"must be greater than or equal to %{number}",
              [validation: :number, kind: :greater_than_or_equal_to, number: 0]} =
               Keyword.get(changeset.errors, :time_spent_minutes)
    end

    test "stores agent name when provided", %{
      task: task,
      user: user,
      completion_params: params
    } do
      params_with_agent = Map.put(params, "completed_by_agent", "Claude")
      {:ok, result, _hooks} = Tasks.complete_task(task, user, params_with_agent, "Claude")

      assert result.completed_by_agent == "Claude"
    end

    test "broadcasts task_moved_to_review", %{
      task: task,
      user: user,
      board: board,
      completion_params: params
    } do
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{board.id}")

      {:ok, result, _hooks} = Tasks.complete_task(task, user, params)

      assert_received {:task_moved_to_review, received_task}
      assert received_task.id == result.id
    end
  end

  describe "mark_reviewed/2" do
    setup do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      review_column = Enum.find(columns, &(&1.name == "Review"))
      doing_column = Enum.find(columns, &(&1.name == "Doing"))
      done_column = Enum.find(columns, &(&1.name == "Done"))

      %{
        user: user,
        board: board,
        review_column: review_column,
        doing_column: doing_column,
        done_column: done_column
      }
    end

    test "moves approved task to Done", %{
      review_column: review_column,
      done_column: done_column,
      user: user
    } do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, task} =
        Tasks.create_task(review_column, %{
          "title" => "Approved Task",
          "status" => "in_progress",
          "review_status" => "approved",
          "reviewed_by_id" => user.id,
          "reviewed_at" => now,
          "assigned_to_id" => user.id,
          "created_by_id" => user.id
        })

      {:ok, result, _hook} = Tasks.mark_reviewed(task, user)

      assert result.column_id == done_column.id
      assert result.status == :completed
      assert result.completed_at != nil
      assert result.reviewed_by_id == user.id
    end

    test "returns after_review hook on approval", %{
      review_column: review_column,
      user: user
    } do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, task} =
        Tasks.create_task(review_column, %{
          "title" => "Approved Task",
          "status" => "in_progress",
          "review_status" => "approved",
          "reviewed_by_id" => user.id,
          "reviewed_at" => now,
          "assigned_to_id" => user.id,
          "created_by_id" => user.id
        })

      {:ok, _result, hooks} = Tasks.mark_reviewed(task, user)

      # Post-W492: mark_reviewed returns a list of hooks (consistent with
      # /complete). For an orphan task (no parent goal) the list is
      # `[after_review]` with no after_goal — see W492 for the conditional
      # last-child append behavior.
      assert Enum.map(hooks, & &1.name) == ["after_review"]
    end

    test "moves changes_requested task back to Doing", %{
      review_column: review_column,
      doing_column: doing_column,
      user: user
    } do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, task} =
        Tasks.create_task(review_column, %{
          "title" => "Needs Changes Task",
          "status" => "in_progress",
          "review_status" => "changes_requested",
          "reviewed_by_id" => user.id,
          "reviewed_at" => now,
          "assigned_to_id" => user.id,
          "created_by_id" => user.id
        })

      {:ok, result} = Tasks.mark_reviewed(task, user)

      assert result.column_id == doing_column.id
      assert result.status == :in_progress
      assert result.reviewed_by_id == user.id
    end

    test "moves rejected task back to Doing", %{
      review_column: review_column,
      doing_column: doing_column,
      user: user
    } do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, task} =
        Tasks.create_task(review_column, %{
          "title" => "Rejected Task",
          "status" => "in_progress",
          "review_status" => "rejected",
          "reviewed_by_id" => user.id,
          "reviewed_at" => now,
          "assigned_to_id" => user.id,
          "created_by_id" => user.id
        })

      {:ok, result} = Tasks.mark_reviewed(task, user)

      assert result.column_id == doing_column.id
      assert result.status == :in_progress
    end

    test "returns error when task is not in Review column", %{
      doing_column: doing_column,
      user: user
    } do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, task} =
        Tasks.create_task(doing_column, %{
          "title" => "Doing Task",
          "status" => "in_progress",
          "review_status" => "approved",
          "reviewed_by_id" => user.id,
          "reviewed_at" => now,
          "assigned_to_id" => user.id,
          "created_by_id" => user.id
        })

      assert {:error, :invalid_column} = Tasks.mark_reviewed(task, user)
    end

    test "returns error when review_status is nil", %{
      review_column: review_column,
      user: user
    } do
      {:ok, task} =
        Tasks.create_task(review_column, %{
          "title" => "No Review Status",
          "status" => "in_progress",
          "assigned_to_id" => user.id,
          "created_by_id" => user.id
        })

      assert {:error, :review_not_performed} = Tasks.mark_reviewed(task, user)
    end

    test "returns :invalid_review_status when review_status is :pending", %{
      review_column: review_column,
      user: user
    } do
      # `:pending` is a valid enum value but `mark_reviewed/2` only acts on
      # :approved, :changes_requested, and :rejected. Falling through to the
      # `true ->` branch of the cond returns :invalid_review_status. We have
      # to set the field via Repo.update_all because the schema validation
      # forbids creating a task with status != :pending without
      # reviewed_at/reviewed_by_id, but :pending itself is allowed only at
      # creation time and the controller layer wouldn't normally call
      # mark_reviewed in that state — this guards against that misuse.
      {:ok, task} =
        Tasks.create_task(review_column, %{
          "title" => "Pending Review",
          "status" => "in_progress",
          "review_status" => "pending",
          "assigned_to_id" => user.id,
          "created_by_id" => user.id
        })

      assert {:error, :invalid_review_status} = Tasks.mark_reviewed(task, user)
    end

    test "unblocks dependent tasks when approved", %{
      review_column: review_column,
      user: user
    } do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, task} =
        Tasks.create_task(review_column, %{
          "title" => "Dependency Task",
          "status" => "in_progress",
          "review_status" => "approved",
          "reviewed_by_id" => user.id,
          "reviewed_at" => now,
          "assigned_to_id" => user.id,
          "created_by_id" => user.id
        })

      board_columns = Kanban.Columns.list_columns(%{id: review_column.board_id})
      ready_column = Enum.find(board_columns, &(&1.name == "Ready"))

      {:ok, blocked_task} =
        Tasks.create_task(ready_column, %{
          "title" => "Blocked Task",
          "dependencies" => [task.identifier],
          "created_by_id" => user.id
        })

      assert Tasks.get_task!(blocked_task.id).status == :blocked

      {:ok, _result, _hook} = Tasks.mark_reviewed(task, user)

      assert Tasks.get_task!(blocked_task.id).status == :open
    end

    test "broadcasts task_completed on approval", %{
      review_column: review_column,
      user: user,
      board: board
    } do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, task} =
        Tasks.create_task(review_column, %{
          "title" => "Broadcast Test Task",
          "status" => "in_progress",
          "review_status" => "approved",
          "reviewed_by_id" => user.id,
          "reviewed_at" => now,
          "assigned_to_id" => user.id,
          "created_by_id" => user.id
        })

      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{board.id}")

      {:ok, result, _hook} = Tasks.mark_reviewed(task, user)

      assert_received {:task_completed, received_task}
      assert received_task.id == result.id
    end

    test "broadcasts task_returned_to_doing on rejection", %{
      review_column: review_column,
      user: user,
      board: board
    } do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, task} =
        Tasks.create_task(review_column, %{
          "title" => "Rejection Broadcast Test",
          "status" => "in_progress",
          "review_status" => "rejected",
          "reviewed_by_id" => user.id,
          "reviewed_at" => now,
          "assigned_to_id" => user.id,
          "created_by_id" => user.id
        })

      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{board.id}")

      {:ok, result} = Tasks.mark_reviewed(task, user)

      assert_received {:task_returned_to_doing, received_task}
      assert received_task.id == result.id
    end

    test "preserves original completed_at when approving a reviewed task", %{
      review_column: review_column,
      user: user
    } do
      original_completed_at =
        DateTime.utc_now()
        |> DateTime.add(-2, :hour)
        |> DateTime.truncate(:second)

      reviewed_at =
        DateTime.utc_now()
        |> DateTime.add(-1, :hour)
        |> DateTime.truncate(:second)

      {:ok, task} =
        Tasks.create_task(review_column, %{
          "title" => "Already Completed Task",
          "status" => "in_progress",
          "completed_at" => original_completed_at,
          "review_status" => "approved",
          "reviewed_by_id" => user.id,
          "reviewed_at" => reviewed_at,
          "assigned_to_id" => user.id,
          "created_by_id" => user.id
        })

      {:ok, result, _hook} = Tasks.mark_reviewed(task, user)

      assert result.status == :completed
      assert DateTime.compare(result.completed_at, original_completed_at) == :eq
    end
  end

  describe "list_archived_tasks_for_board/1" do
    test "returns all archived tasks across all columns for a board" do
      user = user_fixture()
      board = board_fixture(user)
      column1 = column_fixture(board, %{name: "Column 1"})
      column2 = column_fixture(board, %{name: "Column 2"})

      task1 = task_fixture(column1, %{title: "Task in Column 1"})
      task2 = task_fixture(column2, %{title: "Task in Column 2"})
      _active_task = task_fixture(column1, %{title: "Active Task"})

      {:ok, _} = Tasks.archive_task(task1)
      {:ok, _} = Tasks.archive_task(task2)

      archived = Tasks.list_archived_tasks_for_board(board.id)

      assert length(archived) == 2
      ids = Enum.map(archived, & &1.id)
      assert task1.id in ids
      assert task2.id in ids
    end

    test "returns empty list when no archived tasks exist" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      _task = task_fixture(column)

      assert Tasks.list_archived_tasks_for_board(board.id) == []
    end

    test "does not return archived tasks from other boards" do
      user = user_fixture()
      board1 = board_fixture(user)
      board2 = board_fixture(user)
      column1 = column_fixture(board1)
      column2 = column_fixture(board2)

      task1 = task_fixture(column1, %{title: "Board 1 Task"})
      task2 = task_fixture(column2, %{title: "Board 2 Task"})

      {:ok, _} = Tasks.archive_task(task1)
      {:ok, _} = Tasks.archive_task(task2)

      archived = Tasks.list_archived_tasks_for_board(board1.id)

      assert length(archived) == 1
      assert hd(archived).id == task1.id
    end

    test "orders by archived_at descending" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      task1 = task_fixture(column, %{title: "First Archived"})
      task2 = task_fixture(column, %{title: "Second Archived"})

      earlier = ~U[2025-01-01 00:00:00Z]
      later = ~U[2025-01-02 00:00:00Z]

      {:ok, _} = Tasks.archive_task(task1)
      {:ok, _} = Tasks.archive_task(task2)

      task1.id
      |> Tasks.get_task!()
      |> Ecto.Changeset.change(archived_at: earlier)
      |> Kanban.Repo.update!()

      task2.id
      |> Tasks.get_task!()
      |> Ecto.Changeset.change(archived_at: later)
      |> Kanban.Repo.update!()

      archived = Tasks.list_archived_tasks_for_board(board.id)

      assert length(archived) == 2
      assert hd(archived).id == task2.id
    end
  end

  describe "get_task_for_view!/1" do
    test "returns task with all associations preloaded" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "View Task",
          "created_by_id" => user.id,
          "assigned_to_id" => user.id
        })

      result = Tasks.get_task_for_view!(task.id)

      assert result.id == task.id
      assert result.column != nil
      assert result.column.id == column.id
      assert result.created_by != nil
      assert result.created_by.id == user.id
      assert result.assigned_to != nil
      assert result.assigned_to.id == user.id
      assert is_list(result.task_histories)
      assert is_list(result.comments)
    end

    test "preloads children for goal type tasks" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, %{goal: goal, child_tasks: [child | _]}} =
        Tasks.create_goal_with_tasks(
          column,
          %{"title" => "Test Goal", "type" => "goal", "created_by_id" => user.id},
          [%{"title" => "Child Task", "type" => "work"}]
        )

      result = Tasks.get_task_for_view!(goal.id)

      assert result.type == :goal
      assert is_list(result.children)
      assert length(result.children) == 1
      assert hd(result.children).id == child.id
    end

    test "does not preload children for work type tasks" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      task = task_fixture(column, %{created_by_id: user.id})

      result = Tasks.get_task_for_view!(task.id)

      assert result.type == :work
      refute Ecto.assoc_loaded?(result.children)
    end

    test "raises when task does not exist" do
      assert_raise Ecto.NoResultsError, fn ->
        Tasks.get_task_for_view!(0)
      end
    end
  end

  describe "get_task_for_view/1" do
    test "returns task with all associations preloaded" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "View Task",
          "created_by_id" => user.id
        })

      result = Tasks.get_task_for_view(task.id)

      assert result != nil
      assert result.id == task.id
      assert result.column != nil
      assert is_list(result.task_histories)
      assert is_list(result.comments)
    end

    test "returns nil when task does not exist" do
      assert Tasks.get_task_for_view(0) == nil
    end

    test "preloads children for goal type tasks" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, %{goal: goal}} =
        Tasks.create_goal_with_tasks(
          column,
          %{"title" => "Test Goal", "type" => "goal", "created_by_id" => user.id},
          [%{"title" => "Child", "type" => "work"}]
        )

      result = Tasks.get_task_for_view(goal.id)

      assert result.type == :goal
      assert is_list(result.children)
      assert length(result.children) == 1
    end
  end

  describe "get_task_by_identifier_for_view/2" do
    test "returns task by identifier scoped to columns" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Identifier Task",
          "created_by_id" => user.id
        })

      result = Tasks.get_task_by_identifier_for_view(task.identifier, [column.id])

      assert result != nil
      assert result.id == task.id
      assert result.identifier == task.identifier
      assert result.column != nil
      assert is_list(result.task_histories)
    end

    test "returns nil when identifier not found" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      assert Tasks.get_task_by_identifier_for_view("NONEXISTENT", [column.id]) == nil
    end

    test "returns nil when task is in a different column" do
      user = user_fixture()
      board = board_fixture(user)
      column1 = column_fixture(board, %{name: "Column 1"})
      column2 = column_fixture(board, %{name: "Column 2"})

      {:ok, task} =
        Tasks.create_task(column1, %{
          "title" => "Column 1 Task",
          "created_by_id" => user.id
        })

      assert Tasks.get_task_by_identifier_for_view(task.identifier, [column2.id]) == nil
    end

    test "finds task when searching across multiple columns" do
      user = user_fixture()
      board = board_fixture(user)
      column1 = column_fixture(board, %{name: "Column 1"})
      column2 = column_fixture(board, %{name: "Column 2"})

      {:ok, task} =
        Tasks.create_task(column1, %{
          "title" => "Multi Column Search Task",
          "created_by_id" => user.id
        })

      result = Tasks.get_task_by_identifier_for_view(task.identifier, [column1.id, column2.id])

      assert result != nil
      assert result.id == task.id
    end
  end

  describe "mark_done/2" do
    setup do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      review_column = Enum.find(columns, &(&1.name == "Review"))
      done_column = Enum.find(columns, &(&1.name == "Done"))

      %{user: user, board: board, review_column: review_column, done_column: done_column}
    end

    test "moves task from Review to Done with completed status", %{
      review_column: review_column,
      done_column: done_column,
      user: user
    } do
      {:ok, task} =
        Tasks.create_task(review_column, %{
          "title" => "Review Task",
          "status" => "in_progress",
          "assigned_to_id" => user.id,
          "created_by_id" => user.id
        })

      {:ok, result} = Tasks.mark_done(task, user)

      assert result.column_id == done_column.id
      assert result.status == :completed
      assert result.completed_at != nil
    end

    test "returns error when task is not in Review column", %{user: user} do
      board = ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      doing_column = Enum.find(columns, &(&1.name == "Doing"))

      {:ok, task} =
        Tasks.create_task(doing_column, %{
          "title" => "Doing Task",
          "status" => "in_progress",
          "assigned_to_id" => user.id,
          "created_by_id" => user.id
        })

      assert {:error, :invalid_column} = Tasks.mark_done(task, user)
    end

    test "broadcasts task_completed", %{
      review_column: review_column,
      board: board,
      user: user
    } do
      {:ok, task} =
        Tasks.create_task(review_column, %{
          "title" => "Broadcast Done Task",
          "status" => "in_progress",
          "assigned_to_id" => user.id,
          "created_by_id" => user.id
        })

      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{board.id}")

      {:ok, result} = Tasks.mark_done(task, user)

      assert_received {:task_completed, received_task}
      assert received_task.id == result.id
    end

    test "unblocks dependent tasks", %{
      review_column: review_column,
      user: user
    } do
      board_columns = Kanban.Columns.list_columns(%{id: review_column.board_id})
      ready_column = Enum.find(board_columns, &(&1.name == "Ready"))

      {:ok, dep_task} =
        Tasks.create_task(review_column, %{
          "title" => "Dep in Review",
          "status" => "in_progress",
          "assigned_to_id" => user.id,
          "created_by_id" => user.id
        })

      {:ok, blocked_task} =
        Tasks.create_task(ready_column, %{
          "title" => "Blocked by Dep",
          "dependencies" => [dep_task.identifier],
          "created_by_id" => user.id
        })

      assert Tasks.get_task!(blocked_task.id).status == :blocked

      {:ok, _} = Tasks.mark_done(dep_task, user)

      assert Tasks.get_task!(blocked_task.id).status == :open
    end
  end

  describe "unclaim_task/3 with reason" do
    setup do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))
      doing_column = Enum.find(columns, &(&1.name == "Doing"))

      {:ok, task} =
        Tasks.create_task(ready_column, %{
          "title" => "Task to Unclaim",
          "created_by_id" => user.id
        })

      # Claim the task to move it to Doing
      {:ok, claimed, _hook} = Tasks.claim_next_task([], user, board.id, task.identifier)

      %{user: user, board: board, task: claimed, doing_column: doing_column}
    end

    test "unclaim with reason logs the reason", %{user: user, task: task} do
      {:ok, unclaimed} = Tasks.unclaim_task(task, user, "Blocked by external dependency")
      assert unclaimed.status == :open
      assert unclaimed.assigned_to_id == nil
    end

    test "unclaim without reason succeeds", %{user: user, task: task} do
      {:ok, unclaimed} = Tasks.unclaim_task(task, user)
      assert unclaimed.status == :open
    end

    test "unclaim returns error when task is not claimed", %{user: user, board: board} do
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))

      {:ok, open_task} =
        Tasks.create_task(ready_column, %{
          "title" => "Open Task",
          "created_by_id" => user.id
        })

      assert {:error, :not_claimed} = Tasks.unclaim_task(open_task, user)
    end

    test "unclaim returns error when user is not the assignee", %{task: task} do
      other_user = user_fixture()
      assert {:error, :not_authorized} = Tasks.unclaim_task(task, other_user)
    end
  end

  describe "mark_reviewed/2 edge cases" do
    setup do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      review_column = Enum.find(columns, &(&1.name == "Review"))

      %{user: user, board: board, review_column: review_column}
    end

    test "returns error for task with pending review_status (nil)", %{
      user: user,
      review_column: review_column
    } do
      {:ok, task} =
        Tasks.create_task(review_column, %{
          "title" => "Pending Review Task",
          "status" => "in_progress",
          "assigned_to_id" => user.id,
          "created_by_id" => user.id
        })

      assert {:error, :review_not_performed} = Tasks.mark_reviewed(task, user)
    end

    test "mark_reviewed for task not in Review column returns error", %{user: user, board: board} do
      columns = Kanban.Columns.list_columns(board)
      doing_column = Enum.find(columns, &(&1.name == "Doing"))

      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, task} =
        Tasks.create_task(doing_column, %{
          "title" => "Wrong Column Task",
          "status" => "in_progress",
          "review_status" => "approved",
          "reviewed_by_id" => user.id,
          "reviewed_at" => now,
          "assigned_to_id" => user.id,
          "created_by_id" => user.id
        })

      assert {:error, :invalid_column} = Tasks.mark_reviewed(task, user)
    end
  end

  describe "claim_next_task/5 race condition" do
    test "returns error when task is already claimed by another user", %{} do
      user1 = user_fixture()
      user2 = user_fixture()
      board = ai_optimized_board_fixture(user1)
      {:ok, _} = Kanban.Boards.add_user_to_board(board, user2, :modify, user1)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))

      {:ok, task} =
        Tasks.create_task(ready_column, %{
          "title" => "Contested Task",
          "created_by_id" => user1.id
        })

      # First claim succeeds
      {:ok, _claimed, _hook} = Tasks.claim_next_task([], user1, board.id, task.identifier)

      # Second claim of the same task should fail since it's already in_progress
      assert {:error, :no_tasks_available} =
               Tasks.claim_next_task([], user2, board.id, task.identifier)
    end
  end

  describe "update_task_blocking_status/1 through facade" do
    test "updates blocking status for task with dependencies" do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))

      {:ok, dep_task} =
        Tasks.create_task(ready_column, %{
          "title" => "Dependency Task",
          "created_by_id" => user.id
        })

      {:ok, blocked_task} =
        Tasks.create_task(ready_column, %{
          "title" => "Blocked Task",
          "dependencies" => [dep_task.identifier],
          "created_by_id" => user.id
        })

      assert Tasks.get_task!(blocked_task.id).status == :blocked

      # Call through the facade to cover the delegation
      Tasks.update_task_blocking_status(blocked_task)
      # Task is still blocked because dep_task hasn't been completed
      assert Tasks.get_task!(blocked_task.id).status == :blocked
    end
  end

  describe "unblock_dependent_tasks/2 through facade" do
    test "unblocks tasks when dependency is completed" do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))

      {:ok, dep_task} =
        Tasks.create_task(ready_column, %{
          "title" => "Dep Task",
          "created_by_id" => user.id
        })

      {:ok, blocked_task} =
        Tasks.create_task(ready_column, %{
          "title" => "Waiting Task",
          "dependencies" => [dep_task.identifier],
          "created_by_id" => user.id
        })

      assert Tasks.get_task!(blocked_task.id).status == :blocked

      # Mark the dependency as completed
      dep_task
      |> Ecto.Changeset.change(%{status: :completed})
      |> Kanban.Repo.update!()

      # Call through the facade to cover delegation
      Tasks.unblock_dependent_tasks(dep_task.identifier, board.id)
      assert Tasks.get_task!(blocked_task.id).status == :open
    end
  end

  describe "validate_circular_dependencies/1 through facade" do
    test "validates changeset for circular dependencies" do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))

      {:ok, task} =
        Tasks.create_task(ready_column, %{
          "title" => "Task",
          "created_by_id" => user.id
        })

      changeset = Ecto.Changeset.change(task, %{dependencies: [task.identifier]})

      validated = Tasks.validate_circular_dependencies(changeset)

      assert %Ecto.Changeset{} = validated
    end
  end

  describe "update_parent_goal_position/3 through facade" do
    test "updates goal column when child task moves" do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))
      doing_column = Enum.find(columns, &(&1.name == "Doing"))

      {:ok, %{goal: goal}} =
        Tasks.create_goal_with_tasks(
          ready_column,
          %{"title" => "Test Goal", "type" => "goal", "created_by_id" => user.id},
          [%{"title" => "Child 1", "type" => "work"}]
        )

      child =
        goal.id
        |> Tasks.get_task_children(board.id)
        |> List.first()

      # Move child to Doing
      Tasks.move_task(child, doing_column, 0)
      updated_child = Tasks.get_task!(child.id)

      # Call through facade
      result =
        Tasks.update_parent_goal_position(updated_child, ready_column.id, doing_column.id)

      assert result == :ok
    end
  end

  describe "create_task/2 embed validation" do
    test "returns error for non-array key_files" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:error, changeset} =
        Tasks.create_task(column, %{
          "title" => "Bad Key Files",
          "key_files" => "not an array"
        })

      assert errors_on(changeset)[:key_files]
    end

    test "returns error for key_files with non-object items" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:error, changeset} =
        Tasks.create_task(column, %{
          "title" => "Bad Key File Items",
          "key_files" => ["string1", "string2"]
        })

      errors = errors_on(changeset)[:key_files]
      assert errors
      assert Enum.any?(errors, &String.contains?(&1, "array of objects"))
    end

    test "returns error for non-array verification_steps" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:error, changeset} =
        Tasks.create_task(column, %{
          "title" => "Bad Steps",
          "verification_steps" => "not an array"
        })

      assert errors_on(changeset)[:verification_steps]
    end

    test "returns error for verification_steps with non-object items" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:error, changeset} =
        Tasks.create_task(column, %{
          "title" => "Bad Step Items",
          "verification_steps" => ["step1", "step2"]
        })

      errors = errors_on(changeset)[:verification_steps]
      assert errors
      assert Enum.any?(errors, &String.contains?(&1, "array of objects"))
    end

    test "returns error for non-list security_considerations" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:error, changeset} =
        Tasks.create_task(column, %{
          "title" => "Bad Security",
          "security_considerations" => 42
        })

      assert errors_on(changeset)[:security_considerations]
    end
  end

  describe "generate_identifier/2 edge cases" do
    test "generates identifier with invalid task type defaulting to work" do
      user = user_fixture()
      board = board_fixture(user)

      identifier =
        Kanban.Repo.transaction(fn ->
          Kanban.Tasks.Identifiers.generate_identifier(board.id, "unknown_type")
        end)

      assert {:ok, identifier} = identifier
      assert String.starts_with?(identifier, "W")
    end
  end

  describe "promote_goal_to_ready/2 with non-backlog goal" do
    test "promotes only children in backlog when goal is already in another column" do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      backlog_column = Enum.find(columns, &(&1.name == "Backlog"))
      ready_column = Enum.find(columns, &(&1.name == "Ready"))

      # If there's no backlog column, skip
      if backlog_column do
        # Create goal in backlog
        {:ok, %{goal: goal}} =
          Tasks.create_goal_with_tasks(
            backlog_column,
            %{"title" => "Goal to Promote", "type" => "goal", "created_by_id" => user.id},
            [
              %{"title" => "Child 1", "type" => "work"},
              %{"title" => "Child 2", "type" => "work"}
            ]
          )

        # Move the goal itself to ready column (but leave children in backlog)
        Tasks.move_task(goal, ready_column, 0)
        goal = Tasks.get_task!(goal.id)

        # Now promote - should only move children (goal is already out of backlog)
        {:ok, count} = Tasks.promote_goal_to_ready(goal, board.id)
        assert count == 2

        # Children should be in ready column
        children = Tasks.get_task_children(goal.id, board.id)
        assert Enum.all?(children, &(&1.column_id == ready_column.id))
      end
    end

    test "returns error for non-goal task" do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))

      {:ok, work_task} =
        Tasks.create_task(ready_column, %{
          "title" => "Work Task",
          "type" => "work",
          "created_by_id" => user.id
        })

      assert {:error, :not_a_goal} = Tasks.promote_goal_to_ready(work_task, board.id)
    end
  end

  describe "get_next_task/2 through facade" do
    test "gets next available task through facade" do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))

      {:ok, _task} =
        Tasks.create_task(ready_column, %{
          "title" => "Available Task",
          "created_by_id" => user.id
        })

      result = Tasks.get_next_task([], board.id)
      assert %Task{} = result
      assert result.title == "Available Task"
    end

    test "returns nil when no tasks available" do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)

      assert is_nil(Tasks.get_next_task([], board.id))
    end
  end

  describe "create_goal_with_tasks/2 with default empty children" do
    test "creates goal with no children when child_tasks_attrs omitted" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, %{goal: goal, child_tasks: children}} =
        Tasks.create_goal_with_tasks(column, %{
          "title" => "Empty Goal",
          "type" => "goal",
          "created_by_id" => user.id
        })

      assert goal.type == :goal
      assert children == []
    end
  end

  describe "list_children_for_goal/2" do
    setup do
      owner = user_fixture()
      outsider = user_fixture()
      board = board_fixture(owner)
      column = column_fixture(board)

      {:ok, %{goal: goal, child_tasks: [first, second, third]}} =
        Tasks.create_goal_with_tasks(
          column,
          %{"title" => "Parent Goal", "created_by_id" => owner.id},
          [
            %{"title" => "Child A", "type" => "work", "created_by_id" => owner.id},
            %{"title" => "Child B", "type" => "work", "created_by_id" => owner.id},
            %{"title" => "Child C", "type" => "defect", "created_by_id" => owner.id}
          ]
        )

      %{
        owner: owner,
        outsider: outsider,
        board: board,
        column: column,
        goal: goal,
        first: first,
        second: second,
        third: third
      }
    end

    test "returns the goal's children ordered by position", %{
      owner: owner,
      goal: goal,
      first: first,
      second: second,
      third: third
    } do
      result = Tasks.list_children_for_goal(owner, goal.id)

      assert Enum.map(result, & &1.id) == [first.id, second.id, third.id]
    end

    test "preloads :assigned_to on each child", %{owner: owner, goal: goal} do
      result = Tasks.list_children_for_goal(owner, goal.id)

      for child <- result do
        refute match?(%Ecto.Association.NotLoaded{}, child.assigned_to)
      end
    end

    test "preloads :parent on each child", %{owner: owner, goal: goal} do
      result = Tasks.list_children_for_goal(owner, goal.id)

      assert Enum.all?(result, fn child -> child.parent.id == goal.id end)
    end

    test "excludes archived children", %{owner: owner, goal: goal, second: second} do
      {:ok, _} = Tasks.archive_task(second)

      result = Tasks.list_children_for_goal(owner, goal.id)

      refute Enum.any?(result, &(&1.id == second.id))
    end

    test "leaves out a child on another board, even for a user who can see both", %{
      owner: owner,
      goal: goal,
      first: first,
      second: second,
      third: third
    } do
      other_column = owner |> board_fixture() |> column_fixture()
      stray = task_fixture(other_column, %{title: "Other board's task"})

      # Written directly: no changeset path sets a cross-board parent, but
      # data imported before the importer refused one can hold it.
      {1, _} =
        from(t in Task, where: t.id == ^stray.id)
        |> Repo.update_all(set: [parent_id: goal.id])

      result = Tasks.list_children_for_goal(owner, goal.id)

      assert Enum.map(result, & &1.id) == [first.id, second.id, third.id]
    end

    test "returns [] for a non-existent goal id", %{owner: owner} do
      assert Tasks.list_children_for_goal(owner, -1) == []
    end

    test "returns [] when the id refers to a non-goal task", %{owner: owner, first: first} do
      # first is a :work task, not a goal — should not match
      assert Tasks.list_children_for_goal(owner, first.id) == []
    end

    test "returns [] when the user has no access to the goal's board", %{
      outsider: outsider,
      goal: goal
    } do
      assert Tasks.list_children_for_goal(outsider, goal.id) == []
    end

    test "returns [] when user is nil (read-only / unauthenticated view)", %{goal: goal} do
      assert Tasks.list_children_for_goal(nil, goal.id) == []
    end

    test "returns [] when the goal has no children", %{owner: owner, column: column} do
      {:ok, %{goal: lonely}} =
        Tasks.create_goal_with_tasks(column, %{
          "title" => "Lonely",
          "type" => "goal",
          "created_by_id" => owner.id
        })

      assert Tasks.list_children_for_goal(owner, lonely.id) == []
    end
  end

  describe "finalize_child_and_check_goal_complete/2" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      goal = task_fixture(column, %{title: "G", type: :goal})

      %{user: user, board: board, column: column, goal: goal}
    end

    test "happy path: last remaining child returns :last_child", %{
      column: column,
      goal: goal
    } do
      child = task_fixture(column, %{title: "only-child", parent_id: goal.id})

      assert {:ok, :last_child} = Tasks.finalize_child_and_check_goal_complete(child)

      reloaded = Tasks.get_task!(child.id)
      assert reloaded.status == :completed
      assert reloaded.completed_at
    end

    test "sibling still open returns :not_last_child", %{column: column, goal: goal} do
      child_a = task_fixture(column, %{title: "child-a", parent_id: goal.id})
      _child_b = task_fixture(column, %{title: "child-b-open", parent_id: goal.id})

      assert {:ok, :not_last_child} = Tasks.finalize_child_and_check_goal_complete(child_a)

      reloaded_a = Tasks.get_task!(child_a.id)
      assert reloaded_a.status == :completed
    end

    test "edge case: goal with a single child task triggers :last_child", %{
      column: column,
      goal: goal
    } do
      only = task_fixture(column, %{title: "only", parent_id: goal.id})

      assert {:ok, :last_child} = Tasks.finalize_child_and_check_goal_complete(only)
    end

    test "edge case: child whose status flapped — sibling already-completed counts", %{
      column: column,
      goal: goal
    } do
      already_done = task_fixture(column, %{title: "a", parent_id: goal.id})

      {:ok, _} =
        already_done
        |> Ecto.Changeset.change(%{
          status: :completed,
          completed_at: DateTime.utc_now() |> DateTime.truncate(:second)
        })
        |> Kanban.Repo.update()

      pending = task_fixture(column, %{title: "b", parent_id: goal.id})

      # `pending` is the last incomplete child — completing it makes it the
      # final transition that finishes the goal.
      assert {:ok, :last_child} = Tasks.finalize_child_and_check_goal_complete(pending)

      # And the flap doesn't double-count: reload and confirm both children
      # are :completed and the goal has zero remaining open siblings.
      assert Tasks.get_task!(already_done.id).status == :completed
      assert Tasks.get_task!(pending.id).status == :completed
    end

    test "orphan task (no parent_id) returns :not_last_child", %{column: column} do
      orphan = task_fixture(column, %{title: "orphan"})

      assert {:ok, :not_last_child} = Tasks.finalize_child_and_check_goal_complete(orphan)
      assert Tasks.get_task!(orphan.id).status == :completed
    end

    test "parent is non-goal (work task with children) returns :not_last_child", %{
      column: column
    } do
      parent_work = task_fixture(column, %{title: "parent-work", type: :work})
      child = task_fixture(column, %{title: "child-of-work", parent_id: parent_work.id})

      assert {:ok, :not_last_child} = Tasks.finalize_child_and_check_goal_complete(child)
    end

    test "accepts caller-provided attrs without losing defaults", %{
      column: column,
      goal: goal
    } do
      child = task_fixture(column, %{title: "with-attrs", parent_id: goal.id})

      fixed_time = ~U[2026-01-01 12:00:00Z]

      assert {:ok, :last_child} =
               Tasks.finalize_child_and_check_goal_complete(child, %{completed_at: fixed_time})

      reloaded = Tasks.get_task!(child.id)
      assert reloaded.status == :completed
      assert reloaded.completed_at == fixed_time
    end

    test "concurrent sibling completions: exactly one transaction sees :last_child", %{
      column: column,
      goal: goal
    } do
      # Two siblings under the same goal, both completing concurrently. The
      # parent-goal row lock must serialize them so that only one sees the
      # other as already-completed and therefore returns :last_child.
      child_a = task_fixture(column, %{title: "race-a", parent_id: goal.id})
      child_b = task_fixture(column, %{title: "race-b", parent_id: goal.id})

      # The test module aliases `Kanban.Tasks.Task` at the top, which
      # shadows Elixir's stdlib `Task`. Fully qualify to reach the OTP
      # one for concurrency primitives.
      results =
        [child_a, child_b]
        |> Enum.map(fn child ->
          Elixir.Task.async(fn ->
            Tasks.finalize_child_and_check_goal_complete(child)
          end)
        end)
        |> Elixir.Task.await_many(10_000)

      tags =
        Enum.map(results, fn
          {:ok, tag} -> tag
        end)

      # Exactly one :last_child, exactly one :not_last_child — never two of
      # either. This is the central race-freedom guarantee.
      assert Enum.sort(tags) == [:last_child, :not_last_child]

      # Both children are persisted as :completed.
      assert Tasks.get_task!(child_a.id).status == :completed
      assert Tasks.get_task!(child_b.id).status == :completed
    end
  end

  describe "group_rows_by_goal/1" do
    defp built_task(id, type, parent_id, day, attrs \\ %{}) do
      Map.merge(
        %Task{
          id: id,
          type: type,
          parent_id: parent_id,
          identifier: "#{type}#{id}",
          title: "Task #{id}",
          inserted_at: ~N[2024-01-01 00:00:00] |> NaiveDateTime.add(day, :day)
        },
        attrs
      )
    end

    test "separates a present goal's own row from its children" do
      goal = built_task(1, :goal, nil, 0)
      child_a = built_task(2, :work, 1, 1)
      child_b = built_task(3, :work, 1, 2)

      assert [%{key: "goal:1", kind: :goal, goal: ^goal, goal_row: ^goal, child_rows: child_rows}] =
               Tasks.group_rows_by_goal([child_b, goal, child_a])

      assert child_rows == [child_a, child_b]
    end

    test "places standalone non-goal tasks in a leading :no_goal group" do
      goal = built_task(1, :goal, nil, 0)
      child = built_task(2, :work, 1, 1)
      standalone = built_task(3, :work, nil, 2)

      groups = Tasks.group_rows_by_goal([goal, child, standalone])

      assert [%{key: "no_goal", kind: :no_goal} = first, %{key: "goal:1", kind: :goal}] = groups
      assert first.goal == nil
      assert first.goal_row == nil
      assert first.child_rows == [standalone]
    end

    test "leaves goal_row nil and synthesizes the goal from the parent when the goal is absent" do
      parent_goal = built_task(1, :goal, nil, 0)
      child = built_task(2, :work, 1, 1, %{parent: parent_goal})

      assert [
               %{
                 key: "goal:1",
                 kind: :goal,
                 goal: ^parent_goal,
                 goal_row: nil,
                 child_rows: [^child]
               }
             ] = Tasks.group_rows_by_goal([child])
    end

    test "orders the :no_goal group first, then goal groups by goal age" do
      older_goal = built_task(1, :goal, nil, 0)
      newer_goal = built_task(2, :goal, nil, 5)
      standalone = built_task(3, :work, nil, 1)

      assert ["no_goal", "goal:1", "goal:2"] =
               [newer_goal, standalone, older_goal]
               |> Tasks.group_rows_by_goal()
               |> Enum.map(& &1.key)
    end

    test "returns an empty list for no rows" do
      assert Tasks.group_rows_by_goal([]) == []
    end

    test "a goal with no children sets goal_row and empty child_rows" do
      goal = built_task(1, :goal, nil, 0)

      assert [%{key: "goal:1", kind: :goal, goal_row: ^goal, child_rows: []}] =
               Tasks.group_rows_by_goal([goal])
    end
  end

  describe "completed_task_counts_by_agent/0" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      %{column: column_fixture(board)}
    end

    test "counts completed tasks per agent, excluding goals and nil-agent tasks, ordered by count desc",
         %{column: column} do
      complete!(task_fixture(column, %{title: "A1"}), "Agent A")
      complete!(task_fixture(column, %{title: "A2"}), "Agent A")
      complete!(task_fixture(column, %{title: "B1"}), "Agent B")
      # Completed with no agent — excluded from the counts.
      complete!(task_fixture(column, %{title: "No agent"}), nil)
      # A goal completed by an agent — excluded (goals inherit completed_at when
      # their last child finishes; counting them double-counts real work, D87).
      complete!(task_fixture(column, %{title: "Goal", type: :goal}), "Agent A")

      assert Tasks.completed_task_counts_by_agent() == [
               %{agent_name: "Agent A", completed_count: 2},
               %{agent_name: "Agent B", completed_count: 1}
             ]
    end

    test "returns an empty list when no completed task has an agent", %{column: column} do
      _open = task_fixture(column, %{title: "Open"})
      complete!(task_fixture(column, %{title: "No agent"}), nil)

      assert Tasks.completed_task_counts_by_agent() == []
    end
  end

  # Marks a task completed, optionally attributing it to an agent — mirrors the
  # Tasks.update_task/2 attribution pattern used in metrics_test.exs.
  defp complete!(task, nil) do
    {:ok, completed} = Tasks.update_task(task, %{completed_at: DateTime.utc_now()})
    completed
  end

  defp complete!(task, agent) do
    {:ok, completed} =
      Tasks.update_task(task, %{completed_at: DateTime.utc_now(), completed_by_agent: agent})

    completed
  end

  describe "task activity telemetry" do
    setup do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board, %{name: "To Do"})
      other_column = column_fixture(board, %{name: "In Progress"})
      %{user: user, board: board, column: column, other_column: other_column}
    end

    test "update_task emits updated with ui source and sorted fields", ctx do
      task = task_fixture(ctx.column)
      attach_telemetry([:kanban, :task, :updated])

      {:ok, _} =
        Tasks.update_task(task, %{priority: :high, title: "Renamed secret"}, actor: ctx.user)

      assert_receive {:telemetry_event, [:kanban, :task, :updated], %{count: 1}, metadata}

      assert metadata == %{
               task_id: task.id,
               board_id: ctx.board.id,
               fields: [:priority, :title],
               source: :ui,
               actor_user_id: ctx.user.id
             }

      refute inspect(metadata) =~ "Renamed secret"
    end

    test "api_update_task emits updated with api source", ctx do
      task = task_fixture(ctx.column)
      attach_telemetry([:kanban, :task, :updated])

      {:ok, _} = Tasks.api_update_task(task, %{"description" => "New text"})

      assert_receive {:telemetry_event, [:kanban, :task, :updated], %{count: 1}, metadata}

      assert metadata == %{
               task_id: task.id,
               board_id: ctx.board.id,
               fields: [:description],
               source: :api,
               actor_user_id: nil
             }
    end

    test "an update that changes nothing emits nothing", ctx do
      task = task_fixture(ctx.column, %{title: "Same"})
      attach_telemetry([:kanban, :task, :updated])

      {:ok, _} = Tasks.update_task(task, %{title: "Same"})

      refute_receive {:telemetry_event, [:kanban, :task, :updated], _, _}
    end

    test "an invalid update emits nothing", ctx do
      task = task_fixture(ctx.column)
      attach_telemetry([:kanban, :task, :updated])

      {:error, _changeset} = Tasks.update_task(task, %{title: ""})

      refute_receive {:telemetry_event, [:kanban, :task, :updated], _, _}
    end

    test "a goal assignment cascade emits one updated, for the goal", ctx do
      goal = task_fixture(ctx.column, %{type: :goal})
      child = task_fixture(ctx.column, %{parent_id: goal.id})
      attach_telemetry([:kanban, :task, :updated])

      {:ok, _} = Tasks.update_task(goal, %{assigned_to_id: ctx.user.id})

      assert_receive {:telemetry_event, [:kanban, :task, :updated], _, %{task_id: goal_id}}
      assert goal_id == goal.id
      refute_receive {:telemetry_event, [:kanban, :task, :updated], _, %{task_id: _}}
      assert Tasks.get_task!(child.id).assigned_to_id == ctx.user.id
    end

    test "delete_task emits deleted and no updated for the shifted tasks", ctx do
      first = task_fixture(ctx.column)
      _second = task_fixture(ctx.column)
      _third = task_fixture(ctx.column)
      attach_telemetry([[:kanban, :task, :deleted], [:kanban, :task, :updated]])

      {:ok, _} = Tasks.delete_task(first, Kanban.AccountsFixtures.user_fixture())

      assert_receive {:telemetry_event, [:kanban, :task, :deleted], %{count: 1}, metadata}
      assert metadata == %{task_id: first.id, board_id: ctx.board.id}
      refute_receive {:telemetry_event, [:kanban, :task, :updated], _, _}
    end

    test "a delete refused for dependents emits nothing", ctx do
      {:ok, first} = Tasks.create_task(ctx.column, %{"title" => "Task"})

      {:ok, _dependent} =
        Tasks.create_task(ctx.column, %{
          "title" => "Dependent",
          "dependencies" => [first.identifier]
        })

      attach_telemetry([:kanban, :task, :deleted])

      assert {:error, :has_dependents} =
               Tasks.delete_task(first, Kanban.AccountsFixtures.user_fixture())

      refute_receive {:telemetry_event, [:kanban, :task, :deleted], _, _}
    end

    test "move_task emits moved", ctx do
      task = task_fixture(ctx.column)
      attach_telemetry([[:kanban, :task, :moved], [:kanban, :task, :reordered]])

      {:ok, _} = Tasks.move_task(task, ctx.other_column, 0)

      assert_receive {:telemetry_event, [:kanban, :task, :moved], %{count: 1}, metadata}

      assert metadata == %{
               task_id: task.id,
               board_id: ctx.board.id,
               from_column_id: ctx.column.id,
               to_column_id: ctx.other_column.id
             }

      refute_receive {:telemetry_event, [:kanban, :task, :reordered], _, _}
    end

    test "same-column move emits reordered", ctx do
      task = task_fixture(ctx.column)
      _other = task_fixture(ctx.column)
      attach_telemetry([[:kanban, :task, :moved], [:kanban, :task, :reordered]])

      {:ok, _} = Tasks.move_task(task, ctx.column, 1)

      assert_receive {:telemetry_event, [:kanban, :task, :reordered], %{count: 1}, metadata}
      assert metadata == %{task_id: task.id, column_id: ctx.column.id, board_id: ctx.board.id}
      refute_receive {:telemetry_event, [:kanban, :task, :moved], _, _}
    end

    test "a move refused by the WIP limit emits nothing", ctx do
      full = column_fixture(ctx.board, %{name: "Full", wip_limit: 1})
      _occupant = task_fixture(full)
      task = task_fixture(ctx.column)
      attach_telemetry([[:kanban, :task, :moved], [:kanban, :task, :reordered]])

      assert {:error, :wip_limit_reached} = Tasks.move_task(task, full, 0)
      refute_receive {:telemetry_event, _, _, _}
    end

    test "reorder_tasks emits reordered with task_count", ctx do
      first = task_fixture(ctx.column)
      second = task_fixture(ctx.column)
      attach_telemetry([:kanban, :task, :reordered])

      :ok = Tasks.reorder_tasks(ctx.column, [second.id, first.id])

      assert_receive {:telemetry_event, [:kanban, :task, :reordered], measurements, metadata}
      assert measurements == %{count: 1, task_count: 2}
      assert metadata == %{column_id: ctx.column.id, board_id: ctx.board.id}
    end

    test "comment event carries no body", ctx do
      task = task_fixture(ctx.column)
      scope = Kanban.Accounts.Scope.for_user(ctx.user)
      attach_telemetry([:kanban, :task, :comment_created])

      {:ok, comment} =
        Tasks.create_comment(scope, task, %{"content" => "Private remark xyz"},
          author_agent_name: "Claude"
        )

      assert_receive {:telemetry_event, [:kanban, :task, :comment_created], %{count: 1}, metadata}

      assert metadata == %{
               task_id: task.id,
               board_id: ctx.board.id,
               comment_id: comment.id,
               user_id: ctx.user.id,
               by_agent: true
             }

      refute inspect(metadata) =~ "Private remark"
    end

    test "a refused comment emits nothing", ctx do
      task = task_fixture(ctx.column)
      attach_telemetry([:kanban, :task, :comment_created])

      assert {:error, :unauthorized} = Tasks.create_comment(nil, task, %{"content" => "x"})
      refute_receive {:telemetry_event, [:kanban, :task, :comment_created], _, _}
    end
  end

  describe "created_via (W2760)" do
    test "created_via is cast and stored and is nil by default" do
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)

      {:ok, plain} = Tasks.create_task(column, %{"title" => "Web"})
      assert Repo.reload!(plain).created_via == nil

      {:ok, captured} = Tasks.create_task(column, %{"title" => "App", "created_via" => "mobile"})
      assert Repo.reload!(captured).created_via == :mobile

      assert {:error, changeset} =
               Tasks.create_task(column, %{"title" => "Forged", "created_via" => "web"})

      assert %{created_via: ["is invalid"]} = errors_on(changeset)

      # The agent API's changesets never cast it.
      refute Map.has_key?(
               Task.api_create_changeset(%Task{}, %{"created_via" => "mobile"}).changes,
               :created_via
             )

      refute Map.has_key?(
               Task.api_update_changeset(plain, %{"created_via" => "mobile"}).changes,
               :created_via
             )
    end
  end
end
