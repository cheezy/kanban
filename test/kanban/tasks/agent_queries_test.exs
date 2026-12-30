defmodule Kanban.Tasks.AgentQueriesTest do
  use Kanban.DataCase, async: true

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.AgentQueries
  alias Kanban.Tasks.Task

  describe "get_next_task/2 excludes human tasks" do
    setup do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))

      %{user: user, board: board, ready_column: ready_column}
    end

    test "does not return tasks with human_task=true", %{
      ready_column: column,
      board: board,
      user: user
    } do
      {:ok, _human_task} =
        Tasks.create_task(column, %{
          "title" => "Human Only Task",
          "status" => "open",
          "human_task" => true,
          "created_by_id" => user.id
        })

      result = AgentQueries.get_next_task([], board.id)

      assert result == nil
    end

    test "returns tasks with human_task=false", %{
      ready_column: column,
      board: board,
      user: user
    } do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Agent Task",
          "status" => "open",
          "human_task" => false,
          "created_by_id" => user.id
        })

      result = AgentQueries.get_next_task([], board.id)

      assert result.id == task.id
    end

    test "skips human tasks and returns next eligible task", %{
      ready_column: column,
      board: board,
      user: user
    } do
      {:ok, _human_task} =
        Tasks.create_task(column, %{
          "title" => "Human Only Task",
          "status" => "open",
          "human_task" => true,
          "priority" => "critical",
          "created_by_id" => user.id
        })

      {:ok, agent_task} =
        Tasks.create_task(column, %{
          "title" => "Agent Task",
          "status" => "open",
          "human_task" => false,
          "priority" => "low",
          "created_by_id" => user.id
        })

      result = AgentQueries.get_next_task([], board.id)

      assert result.id == agent_task.id
    end

    test "returns nil when all available tasks are human_task=true", %{
      ready_column: column,
      board: board,
      user: user
    } do
      {:ok, _task1} =
        Tasks.create_task(column, %{
          "title" => "Human Task 1",
          "status" => "open",
          "human_task" => true,
          "created_by_id" => user.id
        })

      {:ok, _task2} =
        Tasks.create_task(column, %{
          "title" => "Human Task 2",
          "status" => "open",
          "human_task" => true,
          "created_by_id" => user.id
        })

      result = AgentQueries.get_next_task([], board.id)

      assert result == nil
    end
  end

  describe "get_specific_task_for_claim/3 excludes human tasks" do
    setup do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))

      %{user: user, board: board, ready_column: ready_column}
    end

    test "rejects tasks with human_task=true", %{
      ready_column: column,
      board: board,
      user: user
    } do
      {:ok, human_task} =
        Tasks.create_task(column, %{
          "title" => "Human Only Task",
          "status" => "open",
          "human_task" => true,
          "created_by_id" => user.id
        })

      result =
        AgentQueries.get_specific_task_for_claim(human_task.identifier, [], board.id)

      assert result == nil
    end

    test "allows tasks with human_task=false", %{
      ready_column: column,
      board: board,
      user: user
    } do
      {:ok, agent_task} =
        Tasks.create_task(column, %{
          "title" => "Agent Task",
          "status" => "open",
          "human_task" => false,
          "created_by_id" => user.id
        })

      result =
        AgentQueries.get_specific_task_for_claim(agent_task.identifier, [], board.id)

      assert result.id == agent_task.id
    end
  end

  describe "get_next_task/3 with assignment filter" do
    setup do
      alice = user_fixture()
      bob = user_fixture()
      board = ai_optimized_board_fixture(alice)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))

      %{alice: alice, bob: bob, board: board, ready_column: ready_column}
    end

    test "returns a task assigned to the requesting user", %{
      alice: alice,
      board: board,
      ready_column: column
    } do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Alice's task",
          "status" => "open",
          "human_task" => false,
          "created_by_id" => alice.id,
          "assigned_to_id" => alice.id
        })

      result = AgentQueries.get_next_task([], board.id, alice.id)

      assert result.id == task.id
    end

    test "does not return a task assigned to a different user", %{
      alice: alice,
      bob: bob,
      board: board,
      ready_column: column
    } do
      {:ok, _task} =
        Tasks.create_task(column, %{
          "title" => "Alice's task",
          "status" => "open",
          "human_task" => false,
          "created_by_id" => alice.id,
          "assigned_to_id" => alice.id
        })

      result = AgentQueries.get_next_task([], board.id, bob.id)

      assert result == nil
    end

    test "returns unassigned tasks to any user", %{
      alice: alice,
      bob: bob,
      board: board,
      ready_column: column
    } do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Open task",
          "status" => "open",
          "human_task" => false,
          "created_by_id" => alice.id
        })

      assert AgentQueries.get_next_task([], board.id, alice.id).id == task.id
      assert AgentQueries.get_next_task([], board.id, bob.id).id == task.id
    end

    test "user_id=nil disables the assignment filter (legacy behavior)", %{
      alice: alice,
      board: board,
      ready_column: column
    } do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Alice's task",
          "status" => "open",
          "human_task" => false,
          "created_by_id" => alice.id,
          "assigned_to_id" => alice.id
        })

      assert AgentQueries.get_next_task([], board.id).id == task.id
    end
  end

  describe "get_specific_task_for_claim/4 with assignment filter" do
    setup do
      alice = user_fixture()
      bob = user_fixture()
      board = ai_optimized_board_fixture(alice)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))

      %{alice: alice, bob: bob, board: board, ready_column: ready_column}
    end

    test "returns the task when assigned to the requesting user", %{
      alice: alice,
      board: board,
      ready_column: column
    } do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Alice's task",
          "status" => "open",
          "human_task" => false,
          "created_by_id" => alice.id,
          "assigned_to_id" => alice.id
        })

      result =
        AgentQueries.get_specific_task_for_claim(task.identifier, [], board.id, alice.id)

      assert result.id == task.id
    end

    test "returns nil when the task is assigned to a different user", %{
      alice: alice,
      bob: bob,
      board: board,
      ready_column: column
    } do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Alice's task",
          "status" => "open",
          "human_task" => false,
          "created_by_id" => alice.id,
          "assigned_to_id" => alice.id
        })

      result =
        AgentQueries.get_specific_task_for_claim(task.identifier, [], board.id, bob.id)

      assert result == nil
    end

    test "returns unassigned tasks regardless of requesting user", %{
      alice: alice,
      bob: bob,
      board: board,
      ready_column: column
    } do
      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Open task",
          "status" => "open",
          "human_task" => false,
          "created_by_id" => alice.id
        })

      assert AgentQueries.get_specific_task_for_claim(task.identifier, [], board.id, alice.id).id ==
               task.id

      assert AgentQueries.get_specific_task_for_claim(task.identifier, [], board.id, bob.id).id ==
               task.id
    end
  end

  describe "archived tasks are not claimable" do
    setup do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      ready_column = Enum.find(columns, &(&1.name == "Ready"))
      %{user: user, board: board, ready_column: ready_column}
    end

    test "get_next_task does not return an archived task sitting in Ready", %{
      ready_column: column,
      board: board,
      user: user
    } do
      {:ok, archived} =
        Tasks.create_task(column, %{
          "title" => "Archived",
          "status" => "open",
          "created_by_id" => user.id
        })

      {:ok, _} = Tasks.archive_task(archived)

      assert AgentQueries.get_next_task([], board.id) == nil
    end

    test "get_next_task returns the live task when an archived one is also present", %{
      ready_column: column,
      board: board,
      user: user
    } do
      {:ok, archived} =
        Tasks.create_task(column, %{
          "title" => "Archived",
          "status" => "open",
          "created_by_id" => user.id
        })

      {:ok, _} = Tasks.archive_task(archived)

      {:ok, live} =
        Tasks.create_task(column, %{
          "title" => "Live",
          "status" => "open",
          "created_by_id" => user.id
        })

      assert AgentQueries.get_next_task([], board.id).id == live.id
    end

    test "get_specific_task_for_claim does not return an archived task by identifier", %{
      ready_column: column,
      board: board,
      user: user
    } do
      {:ok, archived} =
        Tasks.create_task(column, %{
          "title" => "Archived",
          "status" => "open",
          "created_by_id" => user.id
        })

      {:ok, _} = Tasks.archive_task(archived)

      assert AgentQueries.get_specific_task_for_claim(archived.identifier, [], board.id) == nil
    end

    test "get_next_task ignores key-file conflicts from archived in_progress tasks", %{
      ready_column: ready,
      board: board,
      user: user
    } do
      columns = Kanban.Columns.list_columns(board)
      doing = Enum.find(columns, &(&1.name == "Doing"))
      key_files = [%{"file_path" => "lib/kanban/shared.ex", "position" => 0}]

      # An ARCHIVED in_progress task in Doing touching the same file.
      {:ok, archived_doing} =
        Tasks.create_task(doing, %{
          "title" => "Old WIP",
          "status" => "in_progress",
          "key_files" => key_files,
          "created_by_id" => user.id
        })

      {:ok, _} = Tasks.archive_task(archived_doing)

      # A live Ready task touching the same file.
      {:ok, live} =
        Tasks.create_task(ready, %{
          "title" => "Live",
          "status" => "open",
          "key_files" => key_files,
          "created_by_id" => user.id
        })

      # The archived in-progress task must NOT register as a key-file conflict.
      assert AgentQueries.get_next_task([], board.id).id == live.id
    end
  end

  describe "column names match loosely" do
    setup do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      cols = board |> Kanban.Columns.list_columns() |> Map.new(&{&1.name, &1})

      rename = fn name, new_name ->
        cols[name] |> Ecto.Changeset.change(name: new_name) |> Repo.update!()
      end

      %{
        user: user,
        board: board,
        ready: rename.("Ready", "READY"),
        doing: rename.("Doing", " doing "),
        review: rename.("Review", "\treview\n")
      }
    end

    defp open_task!(column, user, attrs \\ %{}) do
      {:ok, task} =
        Tasks.create_task(
          column,
          Map.merge(%{"title" => "T", "status" => "open", "created_by_id" => user.id}, attrs)
        )

      task
    end

    test "get_next_task finds a task in a Ready column named in another case", ctx do
      task = open_task!(ctx.ready, ctx.user)

      assert AgentQueries.get_next_task([], ctx.board.id).id == task.id
    end

    test "get_specific_task_for_claim finds a task in a Ready column named in another case",
         ctx do
      task = open_task!(ctx.ready, ctx.user)

      assert AgentQueries.get_specific_task_for_claim(task.identifier, [], ctx.board.id).id ==
               task.id
    end

    test "a key-file conflict counts in Doing and Review columns padded or cased differently",
         ctx do
      key_files = [%{"file_path" => "lib/kanban/shared.ex", "position" => 0}]
      blocked = open_task!(ctx.ready, ctx.user, %{"key_files" => key_files})

      for column <- [ctx.doing, ctx.review] do
        wip = open_task!(column, ctx.user, %{"key_files" => key_files})

        {1, _} =
          from(t in Task, where: t.id == ^wip.id)
          |> Repo.update_all(set: [status: :in_progress])

        assert AgentQueries.get_next_task([], ctx.board.id) == nil

        {1, _} =
          from(t in Task, where: t.id == ^wip.id)
          |> Repo.update_all(set: [status: :completed])
      end

      assert AgentQueries.get_next_task([], ctx.board.id).id == blocked.id
    end

    test "the full claim moves a task from READY to the doing column and back", ctx do
      task = open_task!(ctx.ready, ctx.user)

      assert {:ok, claimed, _hook} =
               Tasks.claim_next_task([], ctx.user, ctx.board.id, task.identifier)

      assert claimed.column_id == ctx.doing.id

      assert {:ok, unclaimed} = Tasks.unclaim_task(claimed, ctx.user, nil)
      assert unclaimed.column_id == ctx.ready.id
    end
  end

  describe "get_next_task/2 priority ordering" do
    setup do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      columns = Kanban.Columns.list_columns(board)
      ready = Enum.find(columns, &(&1.name == "Ready"))

      %{user: user, board: board, ready: ready, scope: Scope.for_user(user)}
    end

    test "returns the highest-priority eligible Ready task first, position breaking ties within a band",
         %{ready: ready, board: board, user: user} do
      # Insert in ascending-priority order so position order is the OPPOSITE of
      # priority order — proving priority dominates position.
      low = ready_task(ready, user, "low")
      medium = ready_task(ready, user, "medium")
      high = ready_task(ready, user, "high")
      critical = ready_task(ready, user, "critical")

      # Drain the queue by claiming each returned task; the sequence must be
      # strictly critical > high > medium > low.
      order =
        Enum.map(1..4, fn _ ->
          task = AgentQueries.get_next_task([], board.id)
          claim(task)
          task.id
        end)

      assert order == [critical.id, high.id, medium.id, low.id]
    end

    test "breaks ties within a priority band by ascending position", %{
      ready: ready,
      board: board,
      user: user
    } do
      first = ready_task(ready, user, "high")
      second = ready_task(ready, user, "high")

      # Same priority → the earlier-created (lower position) task claims first.
      assert AgentQueries.get_next_task([], board.id).id == first.id
      claim(first)
      assert AgentQueries.get_next_task([], board.id).id == second.id
    end

    # W3372: only two Ready columns can hold tasks of the same priority and position.
    test "two Ready columns with equal priority and position give the older task first", %{
      ready: ready,
      board: board,
      user: user
    } do
      other =
        board
        |> Kanban.ColumnsFixtures.column_fixture(%{name: "Later"})
        |> Ecto.Changeset.change(name: "ready")
        |> Repo.update!()

      older = ready_task(other, user, "high")
      newer = ready_task(ready, user, "high")
      assert newer.position == older.position

      assert AgentQueries.get_next_task([], board.id).id == older.id
      rows = board |> on_board() |> AgentQueries.ready_rows()
      assert Enum.map(rows, & &1.id) == [older.id, newer.id]
    end

    test "reprioritizing a goal's child ahead of a peer changes the next claim", %{
      ready: ready,
      board: board,
      user: user,
      scope: scope
    } do
      {:ok, goal} =
        Tasks.create_task(ready, %{
          "title" => "Goal",
          "type" => "goal",
          "created_by_id" => user.id
        })

      child = ready_task(ready, user, "low", %{"parent_id" => goal.id})
      competitor = ready_task(ready, user, "high")

      # Baseline: the higher-priority competitor is claimed first.
      assert AgentQueries.get_next_task([], board.id).id == competitor.id

      # Raise the goal's not-started child to critical.
      assert {:ok, _} = Tasks.reprioritize_goal_unstarted(scope, goal, :critical)

      # The reprioritized child now outranks the competitor.
      assert AgentQueries.get_next_task([], board.id).id == child.id
    end
  end

  # The rules the Up next card shares with the hand-out (W3372).
  describe "ready_rows/2, held_tasks/1 and conflicting_task/2" do
    setup do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      cols = board |> Kanban.Columns.list_columns() |> Map.new(&{&1.name, &1})
      %{user: user, board: board, cols: cols}
    end

    test "a row has the dependencies that are not done, in the task's order", ctx do
      done = ready_task(ctx.cols["Done"], ctx.user, "low")
      open = ready_task(ctx.cols["Backlog"], ctx.user, "low")
      done |> Ecto.Changeset.change(status: :completed) |> Repo.update!()
      task = ready_task(ctx.cols["Ready"], ctx.user, "low")

      task
      |> Ecto.Changeset.change(dependencies: ["W999", done.identifier, open.identifier])
      |> Repo.update!()

      assert [row] = ctx.board |> on_board() |> AgentQueries.ready_rows()
      assert {row.id, row.unmet, row.barred_by} == {task.id, ["W999", open.identifier], nil}
      assert AgentQueries.get_next_task([], ctx.board.id) == nil
    end

    test "a row names the status that bars it, and one whose claim runs is no row", ctx do
      now = DateTime.utc_now(:second)
      in_an_hour = DateTime.add(now, 3600)
      an_hour_ago = DateTime.add(now, -3600)

      expected =
        for {changes, barred_by} <- [
              {%{status: :open}, nil},
              {%{status: :in_progress, claim_expires_at: an_hour_ago}, nil},
              {%{status: :in_progress}, :in_progress},
              {%{status: :completed}, :completed},
              {%{status: :completed, claim_expires_at: in_an_hour}, :completed},
              {%{status: :blocked}, :blocked}
            ],
            into: %{} do
          task = ready_task(ctx.cols["Ready"], ctx.user, "low")
          task |> Ecto.Changeset.change(changes) |> Repo.update!()
          {task.id, barred_by}
        end

      ctx.cols["Ready"]
      |> ready_task(ctx.user, "low")
      |> Ecto.Changeset.change(status: :in_progress, claim_expires_at: in_an_hour)
      |> Repo.update!()

      rows = ctx.board |> on_board() |> AgentQueries.ready_rows()
      assert Map.new(rows, &{&1.id, &1.barred_by}) == expected
    end

    test "the second limit is on the rows and not on the completed tasks", ctx do
      done = ready_task(ctx.cols["Done"], ctx.user, "low")
      done |> Ecto.Changeset.change(status: :completed) |> Repo.update!()
      [left_out, task] = for _ <- 1..2, do: ready_task(ctx.cols["Ready"], ctx.user, "low")
      task |> Ecto.Changeset.change(dependencies: [done.identifier]) |> Repo.update!()

      only_task = &where(&1, [t], t.id == ^task.id)
      assert [row] = ctx.board |> on_board() |> AgentQueries.ready_rows(only_task)
      assert {row.id, row.unmet} == {task.id, []}
      refute row.id == left_out.id
    end

    test "held tasks are those in progress in Doing or Review, and hold their files", ctx do
      files = %{"key_files" => [%{"file_path" => "lib/a.ex", "position" => 0}]}

      [held, open, ready] =
        for name <- ~w(Doing Review Ready), do: ready_task(ctx.cols[name], ctx.user, "low", files)

      held |> Ecto.Changeset.change(status: :in_progress) |> Repo.update!()

      assert [row] = tasks = ctx.board |> on_board() |> AgentQueries.held_tasks()
      assert row.id == held.id
      refute row.id == open.id

      assert AgentQueries.conflicting_task(ready, tasks).id == held.id
      assert AgentQueries.conflicting_task(ready, []) == nil
      assert AgentQueries.conflicting_task(%{key_files: []}, tasks) == nil
    end
  end

  defp on_board(board), do: &where(&1, [column: c], c.board_id == ^board.id)

  describe "held files: goals (D589)" do
    setup do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      cols = board |> Kanban.Columns.list_columns() |> Map.new(&{&1.name, &1})
      %{user: user, board: board, cols: cols}
    end

    @files %{"key_files" => [%{"file_path" => "lib/a.ex", "position" => 0}]}

    defp in_progress(ctx, name, extra) do
      ctx.cols[name]
      |> ready_task(ctx.user, "low", extra)
      |> Ecto.Changeset.change(status: :in_progress)
      |> Repo.update!()
    end

    defp goal_in(ctx, name, extra \\ @files),
      do: in_progress(ctx, name, Map.put(extra, "type", "goal"))

    defp sharing(ctx, extra \\ %{}),
      do: ready_task(ctx.cols["Ready"], ctx.user, "low", Map.merge(@files, extra))

    # The task comes first: a goal follows a new task out of Doing, and then holds
    # nothing whatever the rule is.
    defp goal_moved_to(ctx, name) do
      goal = ready_task(ctx.cols["Backlog"], ctx.user, "low", Map.put(@files, "type", "goal"))
      task = sharing(ctx, %{"parent_id" => goal.id})
      {:ok, _moved} = goal |> Repo.reload!() |> Kanban.Tasks.move_task(ctx.cols[name], 0)
      moved = Repo.reload!(goal)
      assert {moved.column_id, moved.status} == {ctx.cols[name].id, :in_progress}
      task
    end

    defp next_task(ctx), do: AgentQueries.get_next_task([], ctx.board.id)

    test "held files: a goal in Doing holds no files against its own task", ctx do
      task = goal_moved_to(ctx, "Doing")

      assert next_task(ctx).id == task.id
      assert ctx.board |> on_board() |> AgentQueries.held_tasks() == []
    end

    test "held files: a goal in Review holds none either", ctx do
      task = goal_moved_to(ctx, "Review")
      assert next_task(ctx).id == task.id
    end

    test "held files: a task outside the goal is not held up by it", ctx do
      goal_in(ctx, "Doing")
      task = sharing(ctx)
      assert next_task(ctx).id == task.id
    end

    test "held files: a task and a defect in progress still hold theirs", ctx do
      sharing(ctx)

      for {type, name} <- [{"work", "Doing"}, {"defect", "Review"}] do
        holder = in_progress(ctx, name, Map.put(@files, "type", type))
        assert next_task(ctx) == nil
        holder |> Ecto.Changeset.change(status: :completed) |> Repo.update!()
        assert next_task(ctx)
      end
    end

    test "held files: a goal without key files changes nothing", ctx do
      goal_in(ctx, "Doing", %{})
      holder = in_progress(ctx, "Doing", @files)
      sharing(ctx)

      assert next_task(ctx) == nil
      assert [%{id: id}] = ctx.board |> on_board() |> AgentQueries.held_tasks()
      assert id == holder.id
    end
  end

  describe "get_next_task/4 exclude (W3322)" do
    setup do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      ready = board |> Kanban.Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))

      %{user: user, board: board, ready: ready}
    end

    test "get_next_task skips excluded identifiers", %{ready: ready, board: board, user: user} do
      first = ready_task(ready, user, "critical")
      second = ready_task(ready, user, "high")

      assert AgentQueries.get_next_task([], board.id).id == first.id

      assert AgentQueries.get_next_task([], board.id, nil, exclude: [first.identifier]).id ==
               second.id
    end

    test "get_next_task returns nil when every candidate is excluded", %{
      ready: ready,
      board: board,
      user: user
    } do
      first = ready_task(ready, user, "high")
      second = ready_task(ready, user, "low")

      assert AgentQueries.get_next_task([], board.id, user.id,
               exclude: [first.identifier, second.identifier]
             ) == nil
    end

    test "an empty exclude list changes nothing", %{ready: ready, board: board, user: user} do
      first = ready_task(ready, user, "high")
      _second = ready_task(ready, user, "high")

      assert AgentQueries.get_next_task([], board.id).id == first.id
      assert AgentQueries.get_next_task([], board.id, nil, exclude: []).id == first.id
      assert AgentQueries.get_next_task([], board.id, nil, []).id == first.id
    end

    test "excluding a task keeps the usual order for the rest", %{
      ready: ready,
      board: board,
      user: user
    } do
      low = ready_task(ready, user, "low")
      high_first = ready_task(ready, user, "high")
      high_second = ready_task(ready, user, "high")
      critical = ready_task(ready, user, "critical")

      order =
        Enum.map(1..3, fn _ ->
          task = AgentQueries.get_next_task([], board.id, nil, exclude: [critical.identifier])
          claim(task)
          task.id
        end)

      assert order == [high_first.id, high_second.id, low.id]
    end

    test "human tasks stay excluded when exclude is given", %{
      ready: ready,
      board: board,
      user: user
    } do
      _human = ready_task(ready, user, "critical", %{"human_task" => true})
      agent = ready_task(ready, user, "low")

      assert AgentQueries.get_next_task([], board.id, nil, exclude: ["W999999"]).id == agent.id
      assert AgentQueries.get_next_task([], board.id, nil, exclude: [agent.identifier]) == nil
    end

    test "an identifier from another board changes nothing", %{
      ready: ready,
      board: board,
      user: user
    } do
      other_user = user_fixture()
      other_board = ai_optimized_board_fixture(other_user)

      other_ready =
        other_board |> Kanban.Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))

      # Identifiers are unique per board only, so give the other board's task
      # an identifier this board does not use.
      _filler = ready_task(other_ready, other_user, "low")
      other = ready_task(other_ready, other_user, "critical")
      own = ready_task(ready, user, "high")
      refute other.identifier == own.identifier

      assert AgentQueries.get_next_task([], board.id, nil, exclude: [other.identifier]).id ==
               own.id

      assert AgentQueries.get_next_task([], other_board.id, nil, exclude: [own.identifier]).id ==
               other.id
    end

    test "a task without an identifier is still offered", %{
      ready: ready,
      board: board,
      user: user
    } do
      task = ready_task(ready, user, "high")

      {1, _} =
        from(t in Task, where: t.id == ^task.id) |> Repo.update_all(set: [identifier: nil])

      assert AgentQueries.get_next_task([], board.id, nil, exclude: ["W1"]).id == task.id
    end

    test "Tasks.get_next_task/4 passes exclude through", %{ready: ready, board: board, user: user} do
      first = ready_task(ready, user, "critical")
      second = ready_task(ready, user, "high")

      assert Tasks.get_next_task([], board.id, user.id, exclude: [first.identifier]).id ==
               second.id
    end
  end

  describe "required capabilities (D587)" do
    setup do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)

      ready = board |> Kanban.Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
      %{user: user, board: board, ready: ready}
    end

    defp requiring(ctx, capabilities),
      do: ready_task(ctx.ready, ctx.user, "medium", %{"required_capabilities" => capabilities})

    test "next task: a null capability list is open to an agent with capabilities", ctx do
      task = requiring(ctx, nil)
      assert Repo.reload!(task).required_capabilities == nil
      assert AgentQueries.get_next_task(["testing"], ctx.board.id).id == task.id
    end

    test "claim by identifier: a null capability list is open to an agent with capabilities",
         ctx do
      task = requiring(ctx, nil)
      found = AgentQueries.get_specific_task_for_claim(task.identifier, ["testing"], ctx.board.id)
      assert found.id == task.id
    end

    test "next task: an empty capability list stays open to it", ctx do
      task = requiring(ctx, [])
      assert AgentQueries.get_next_task(["testing"], ctx.board.id).id == task.id
    end

    test "next task: a capability the agent lacks still holds the task back", ctx do
      task = requiring(ctx, ["testing", "devops"])
      assert AgentQueries.get_next_task(["testing"], ctx.board.id) == nil

      able = ["code_generation", "devops", "testing"]
      assert AgentQueries.get_next_task(able, ctx.board.id).id == task.id
    end

    test "next task: an agent without capabilities gets the task as before", ctx do
      for capabilities <- [nil, ["devops"]] do
        task = requiring(ctx, capabilities)
        assert AgentQueries.get_next_task([], ctx.board.id).id == task.id
        claim(task)
      end
    end
  end

  defp ready_task(column, user, priority, extra \\ %{}) do
    attrs =
      Map.merge(
        %{
          "title" => "Task #{System.unique_integer([:positive])}",
          "status" => "open",
          "priority" => priority,
          "created_by_id" => user.id
        },
        extra
      )

    {:ok, task} = Tasks.create_task(column, attrs)
    task
  end

  # Excludes a task from subsequent get_next_task results by giving it an
  # active (unexpired) claim, mimicking another agent picking it up.
  defp claim(%Task{id: id}) do
    future = DateTime.add(DateTime.utc_now(), 3600, :second)

    {1, _} =
      from(t in Task, where: t.id == ^id)
      |> Repo.update_all(set: [status: :in_progress, claim_expires_at: future])
  end
end
