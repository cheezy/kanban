defmodule Kanban.Tasks.GoalCompletionTest do
  @moduledoc """
  Unit tests for `Kanban.Tasks.GoalCompletion` branches that the
  existing integration tests in `Kanban.TasksTest` do not reach:

    * Idempotent `maybe_mark_after_goal_pending/2` semantics — the
      compare-and-set must NOT overwrite an already-`:pending` or
      already-`:succeeded` status when a later child completion
      happens (e.g., a sibling that was completed, re-opened, and
      re-completed).
    * Transaction error path — when the child update changeset fails,
      the function returns the canonical `{:error, step, value, changes}`
      shape and does not partially mutate the database.

  The happy paths (last-child, sibling-still-open, single-child goal,
  status-flapped sibling, orphan, non-goal parent, attrs override, and
  the 2-sibling concurrency race) are already covered in
  `test/kanban/tasks_test.exs` and not duplicated here.
  """

  use Kanban.DataCase

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.AgentWorkflowHelpers
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.AfterGoal.GraceWorker
  alias Kanban.ApiTokens
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.AgentWorkflow
  alias Kanban.Tasks.BulkActions
  alias Kanban.Tasks.GoalCompletion
  alias Kanban.Tasks.Task
  alias Kanban.Telemetry.AfterCommit

  setup do
    user = user_fixture()
    board = board_fixture(user)
    column = column_fixture(board)
    goal = task_fixture(column, %{title: "G", type: :goal})

    %{user: user, board: board, column: column, goal: goal}
  end

  @succeeded %{"exit_code" => 0, "output" => "pushed", "duration_ms" => 5}

  # A goal in Doing whose only task is done and which waits for its report.
  defp waiting_goal(ctx) do
    goal = goal_with_status(ctx, :pending)
    ctx.done |> task_fixture(%{parent_id: goal.id}) |> set(status: :completed)
    goal
  end

  defp goal_with_status(ctx, status),
    do: ctx.doing |> task_fixture(%{type: :goal}) |> set(after_goal_status: status)

  # An unfinished goal in `column` with a child for each `{column, status}`.
  defp goal_in(column, children) do
    goal = task_fixture(column, %{type: :goal})

    for {child_column, status} <- children,
        do: child_column |> task_fixture(%{parent_id: goal.id}) |> set(status: status)

    # The children have moved it; its id is a position no other task has.
    goal
    |> Repo.reload!()
    |> set(column_id: column.id, position: goal.id, status: :open, completed_at: nil)
  end

  defp set(task, changes), do: task |> Ecto.Changeset.change(changes) |> Repo.update!()

  defp blocked_by(column, tasks) do
    column
    |> task_fixture()
    |> set(dependencies: Enum.map(tasks, & &1.identifier), status: :blocked)
  end

  defp report(goal, attempt), do: goal.id |> Tasks.get_task!() |> Tasks.report_after_goal(attempt)
  defp status(task), do: Repo.reload!(task).status

  # A claimed task of `goal`, whose own report had already succeeded.
  defp last_child(ctx, goal, attrs) do
    ctx.ready
    |> create_open_task(ctx.user, Map.put(attrs, "parent_id", goal.id))
    |> claim_for(ctx.user, ctx.board)
  end

  defp complete(task, user) do
    {:ok, completed, _hooks} =
      AgentWorkflow.complete_task(task, user, valid_complete_params(), "Claude")

    completed
  end

  describe "the tasks that wait for a goal (D585)" do
    setup :setup_board

    test "after goal: a success unblocks the tasks that wait for the goal", ctx do
      goal = waiting_goal(ctx)
      dependents = for _ <- 1..2, do: blocked_by(ctx.ready, [goal])

      assert {:ok, _goal} = report(goal, @succeeded)
      assert Enum.map(dependents, &status/1) == [:open, :open]
    end

    test "after goal: the grace period unblocks them too", ctx do
      goal = waiting_goal(ctx)
      dependent = blocked_by(ctx.ready, [goal])

      assert GraceWorker.perform(%Oban.Job{args: %{"goal_id" => goal.id}}) == :ok
      assert status(dependent) == :open
    end

    test "after goal: a dependent that waits for another unfinished task stays blocked", ctx do
      goal = waiting_goal(ctx)
      dependent = blocked_by(ctx.ready, [goal, task_fixture(ctx.ready)])

      assert {:ok, _goal} = report(goal, @succeeded)
      assert status(goal) == :completed
      assert status(dependent) == :blocked
    end

    test "after goal: a failed attempt unblocks nothing", ctx do
      goal = waiting_goal(ctx)
      dependent = blocked_by(ctx.ready, [goal])

      assert {:ok, _goal} = report(goal, %{@succeeded | "exit_code" => 1})
      assert status(dependent) == :blocked
    end

    test "after goal: a goal nobody waits for finishes as before", ctx do
      goal = waiting_goal(ctx)
      unrelated = ctx.ready |> task_fixture() |> set(status: :blocked)

      assert {:ok, _goal} = report(goal, @succeeded)
      assert status(goal) == :completed
      assert status(unrelated) == :blocked
    end

    test "after goal: a second success report changes nothing", ctx do
      goal = waiting_goal(ctx)
      dependent = blocked_by(ctx.ready, [goal])
      assert {:ok, _goal} = report(goal, @succeeded)
      # Blocked again by hand, which the second report must leave alone.
      set(Repo.reload!(dependent), status: :blocked)

      assert {:ok, _goal} = report(goal, @succeeded)
      assert status(dependent) == :blocked
    end

    test "completion: a goal whose step had already succeeded unblocks them on its last task's completion",
         ctx do
      goal = goal_with_status(ctx, :succeeded)
      child = last_child(ctx, goal, %{"needs_review" => false})
      dependent = blocked_by(ctx.ready, [goal])

      complete(child, ctx.user)

      assert status(goal) == :completed
      assert status(dependent) == :open
    end

    test "completion: a goal that waits for its report unblocks nothing yet", ctx do
      goal = goal_with_status(ctx, nil)
      child = last_child(ctx, goal, %{"needs_review" => false})
      dependent = blocked_by(ctx.ready, [goal])

      complete(child, ctx.user)

      assert Repo.reload!(goal).after_goal_status == :pending
      assert status(dependent) == :blocked
    end

    test "completion: an approval unblocks them once its transaction has committed", ctx do
      goal = goal_with_status(ctx, :succeeded)
      child = last_child(ctx, goal, %{"needs_review" => true})
      dependent = blocked_by(ctx.ready, [goal])

      approved =
        child
        |> complete(ctx.user)
        |> Repo.preload(:column)
        |> set_review_status(:approved, ctx.user)

      {:ok, inside} =
        AfterCommit.after_commit(fn ->
          Repo.transaction(fn ->
            {:ok, _done, _hooks} = AgentWorkflow.mark_reviewed(approved, ctx.user)
            {status(goal), status(dependent)}
          end)
        end)

      assert inside == {:completed, :blocked}
      assert status(dependent) == :open
    end

    test "edit: a goal finished because its last open task moved to another goal unblocks them",
         ctx do
      goal = goal_with_status(ctx, nil)
      ctx.done |> task_fixture(%{parent_id: goal.id}) |> set(status: :completed)
      open = task_fixture(ctx.doing, %{parent_id: goal.id})
      dependent = blocked_by(ctx.ready, [goal])

      assert {:ok, _task} = Tasks.update_task(open, %{parent_id: goal_with_status(ctx, nil).id})

      assert status(goal) == :completed
      assert status(dependent) == :open
    end

    test "edit: a goal finished because a completed task joined it unblocks them", ctx do
      goal = goal_with_status(ctx, nil)
      done = ctx.done |> task_fixture() |> set(status: :completed)
      dependent = blocked_by(ctx.ready, [goal])

      assert {:ok, _task} = Tasks.update_task(done, %{parent_id: goal.id})

      assert status(goal) == :completed
      assert status(dependent) == :open
    end

    test "edit: a goal in Done is finished when its reopened task leaves it", ctx do
      for new_goal <- [nil, goal_with_status(ctx, nil).id] do
        goal = goal_in(ctx.done, [{ctx.done, :completed}])
        reopened = task_fixture(ctx.done, %{parent_id: goal.id})
        dependent = blocked_by(ctx.ready, [goal])

        assert {:ok, _task} = Tasks.update_task(reopened, %{parent_id: new_goal})
        assert {new_goal, status(goal), status(dependent)} == {new_goal, :completed, :open}
      end
    end

    test "move: a completed task moved to Done finishes its goal and unblocks them", ctx do
      goal = goal_in(ctx.doing, [{ctx.done, :completed}])
      child = ctx.doing |> task_fixture(%{parent_id: goal.id}) |> set(status: :completed)
      dependent = blocked_by(ctx.ready, [goal])

      assert {:ok, _task} = Tasks.move_task(child, ctx.done, 0)

      assert status(goal) == :completed
      assert status(dependent) == :open
    end

    test "move: a reorder in Done that finishes the goal unblocks them", ctx do
      goal = goal_in(ctx.done, [{ctx.done, :completed}])
      child = Repo.get_by!(Task, parent_id: goal.id)
      dependent = blocked_by(ctx.ready, [goal])

      assert {:ok, _task} = Tasks.move_task(child, ctx.done, 0)

      assert status(goal) == :completed
      assert status(dependent) == :open
    end

    test "move: a completed task moved while its goal has open work unblocks nothing", ctx do
      goal = goal_in(ctx.doing, [{ctx.doing, :open}])
      child = ctx.doing |> task_fixture(%{parent_id: goal.id}) |> set(status: :completed)
      dependent = blocked_by(ctx.ready, [goal])

      assert {:ok, _task} = Tasks.move_task(child, ctx.done, 0)
      assert status(dependent) == :blocked
    end

    test "bulk move: completed tasks moved to Done finish their goal and unblock them", ctx do
      goal = goal_in(ctx.doing, [{ctx.doing, :completed}, {ctx.doing, :completed}])
      ids = Task |> where(parent_id: ^goal.id) |> select([t], t.id) |> Repo.all()
      dependent = blocked_by(ctx.ready, [goal])
      scope = user_scope_fixture(ctx.user)

      assert {:ok, %{count: 2}} = BulkActions.move(scope, ctx.board, ids, ctx.done.id)

      assert status(goal) == :completed
      assert status(dependent) == :open
    end

    test "column delete: a goal whose last open task went with the column unblocks them", ctx do
      extra = column_fixture(ctx.board, %{name: "Extra"})
      goal = goal_in(ctx.doing, [{ctx.done, :completed}, {extra, :open}])
      dependent = blocked_by(ctx.ready, [goal])

      assert {:ok, _column} = Columns.delete_column(extra, ctx.user)

      assert status(goal) == :completed
      assert status(dependent) == :open
    end

    test "column delete: a goal with open work elsewhere, or none left, stays unfinished", ctx do
      extra = column_fixture(ctx.board, %{name: "Extra"})
      working = goal_in(ctx.done, [{ctx.ready, :open}, {extra, :open}])
      emptied = goal_in(ctx.done, [{extra, :open}])
      dependents = [blocked_by(ctx.ready, [working]), blocked_by(ctx.ready, [emptied])]

      assert {:ok, _column} = Columns.delete_column(extra, ctx.user)
      assert Enum.map([working, emptied], &status/1) == [:open, :open]
      assert Enum.map(dependents, &status/1) == [:blocked, :blocked]
    end

    test "restore: a goal whose last open task was deleted in the archive unblocks them", ctx do
      goal = goal_in(ctx.doing, [{ctx.done, :completed}])
      open = task_fixture(ctx.ready, %{parent_id: goal.id})
      dependent = blocked_by(ctx.ready, [goal])

      assert {:ok, archived} = Tasks.archive_task(goal)
      assert {:ok, _task} = open |> Repo.reload!() |> Tasks.delete_task(ctx.user)
      assert status(dependent) == :blocked
      assert {:ok, _goal} = Tasks.unarchive_task(archived)

      assert status(goal) == :completed
      assert status(dependent) == :open
    end

    test "restore: a goal that still has an open task stays unfinished", ctx do
      goal = goal_in(ctx.done, [{ctx.done, :completed}, {ctx.ready, :open}])
      dependent = blocked_by(ctx.ready, [goal])

      assert {:ok, archived} = Tasks.archive_task(goal)
      assert {:ok, _goal} = Tasks.unarchive_task(archived)

      assert status(goal) == :open
      assert status(dependent) == :blocked
    end

    test "edit: a completed last task finishes its goal on a board whose Done has a space", ctx do
      set(ctx.done, name: "Done ")
      goal = goal_in(ctx.ready, [{ctx.ready, :open}])
      child = Repo.get_by!(Task, parent_id: goal.id)
      dependent = blocked_by(ctx.ready, [goal])

      assert {:ok, _task} = Tasks.update_task(child, %{status: :completed})

      assert status(goal) == :completed
      assert status(dependent) == :open
    end
  end

  describe "archived siblings" do
    test "an archived incomplete sibling does not block the last-child trigger",
         %{column: column, goal: goal} do
      child1 = task_fixture(column, %{title: "C1", parent_id: goal.id})
      child2 = task_fixture(column, %{title: "C2", parent_id: goal.id})

      # Archive child2 while it is still incomplete (status not completed).
      Task
      |> where([t], t.id == ^child2.id)
      |> Repo.update_all(set: [archived_at: DateTime.utc_now() |> DateTime.truncate(:second)])

      assert {:ok, :last_child} =
               GoalCompletion.finalize_child_and_check_goal_complete(child1)
    end
  end

  defp stray_child!(goal) do
    other_column = column_fixture(board_fixture(user_fixture()))
    stray = task_fixture(other_column, %{title: "Stray"})

    Task
    |> where([t], t.id == ^stray.id)
    |> Repo.update_all(set: [parent_id: goal.id])

    Repo.reload!(stray)
  end

  describe "children on another board" do
    test "completing a child on another board never completes the goal", %{goal: goal} do
      stray = stray_child!(goal)

      assert {:ok, :not_last_child} =
               GoalCompletion.finalize_child_and_check_goal_complete(stray)

      assert Tasks.get_task!(goal.id).after_goal_status == nil
    end

    test "an open child on another board does not hold back the last child",
         %{column: column, goal: goal} do
      _open_stray = stray_child!(goal)
      child = task_fixture(column, %{title: "Own child", parent_id: goal.id})

      assert {:ok, :last_child} = GoalCompletion.finalize_child_and_check_goal_complete(child)
      assert Tasks.get_task!(goal.id).after_goal_status == :pending
    end
  end

  describe "idempotent after_goal_status flip" do
    test "does not overwrite already-:pending status when last-child fires again",
         %{column: column, goal: goal} do
      # Pre-seed the goal as :pending (simulating a prior last-child
      # event that flipped it). A subsequent last-child fire — say,
      # because a sibling was completed, reopened, and completed
      # again — must not clobber the existing :pending status.
      {:ok, _} =
        goal
        |> Ecto.Changeset.change(%{after_goal_status: :pending})
        |> Repo.update()

      child = task_fixture(column, %{title: "Late child", parent_id: goal.id})

      assert {:ok, :last_child} =
               GoalCompletion.finalize_child_and_check_goal_complete(child)

      reloaded_goal = Tasks.get_task!(goal.id)
      assert reloaded_goal.after_goal_status == :pending
    end

    test "does NOT downgrade :succeeded → :pending when a late last-child event arrives",
         %{column: column, goal: goal} do
      # The race the compare-and-set guards against: the agent has
      # already reported after_goal (status flipped to :succeeded), and
      # then a slow concurrent sibling-completion path arrives at the
      # last-child check with stale state. The `WHERE is_nil(...)`
      # filter on the SQL update_all is the linchpin — it must keep
      # the goal at :succeeded.
      {:ok, _} =
        goal
        |> Ecto.Changeset.change(%{
          after_goal_status: :succeeded,
          after_goal_result: %{"exit_code" => 0, "output" => "ok", "duration_ms" => 1},
          after_goal_attempts: [%{"exit_code" => 0, "output" => "ok", "duration_ms" => 1}]
        })
        |> Repo.update()

      child = task_fixture(column, %{title: "Late arrival", parent_id: goal.id})

      assert {:ok, :last_child} =
               GoalCompletion.finalize_child_and_check_goal_complete(child)

      reloaded_goal = Tasks.get_task!(goal.id)
      assert reloaded_goal.after_goal_status == :succeeded
      # Audit log intact too.
      assert length(reloaded_goal.after_goal_attempts) == 1
    end
  end

  describe "non-existent parent goal" do
    test "returns :not_last_child when parent_id refers to a deleted row",
         %{column: column, goal: goal} do
      child = task_fixture(column, %{title: "Will be orphaned", parent_id: goal.id})

      # Hard-delete the parent goal (skipping the soft-archive path so
      # the row is genuinely gone). The child still has the stale
      # parent_id; lock_parent_goal/2 should return nil and the
      # function should report :not_last_child without crashing.
      from_query = from(t in Task, where: t.id == ^goal.id)
      Repo.delete_all(from_query)

      assert {:ok, :not_last_child} =
               GoalCompletion.finalize_child_and_check_goal_complete(child)

      reloaded_child = Tasks.get_task!(child.id)
      assert reloaded_child.status == :completed
    end
  end

  describe "goal.completed telemetry" do
    setup %{user: user} do
      board = ai_optimized_board_fixture(user)
      cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
      {:ok, goal} = Tasks.create_task(cols["Doing"], goal_attrs(user))

      %{agent_board: board, cols: cols, agent_goal: goal}
    end

    test "last child emits goal.completed", ctx do
      %{user: user, agent_board: board, cols: cols, agent_goal: goal} = ctx
      first = claimed_child!(cols["Doing"], user, goal)
      last = claimed_child!(cols["Doing"], user, goal)
      attach_telemetry([:kanban, :goal, :completed])

      assert {:ok, _, _} = Tasks.complete_task(first, user, completion_params())
      refute_received {:telemetry_event, [:kanban, :goal, :completed], _, _}

      assert {:ok, _, _} = Tasks.complete_task(last, user, completion_params())

      assert_receive {:telemetry_event, [:kanban, :goal, :completed], %{count: 1}, metadata}
      assert metadata == %{goal_id: goal.id, board_id: board.id}
      refute_receive {:telemetry_event, [:kanban, :goal, :completed], _, _}
    end

    test "re-completing the last child emits no second goal.completed", ctx do
      %{user: user, cols: cols, agent_goal: goal} = ctx
      child = claimed_child!(cols["Doing"], user, goal)
      attach_telemetry([:kanban, :goal, :completed])

      assert {:ok, _, _} = Tasks.complete_task(child, user, completion_params())
      assert_receive {:telemetry_event, [:kanban, :goal, :completed], _, _}

      # Re-open the child, as a reviewer sending it back would, and finish it again.
      Task
      |> where([t], t.id == ^child.id)
      |> Repo.update_all(
        set: [status: :in_progress, column_id: cols["Doing"].id, completed_at: nil]
      )

      reopened = Tasks.get_task!(child.id)
      assert {:ok, _, _} = Tasks.complete_task(reopened, user, completion_params())

      refute_receive {:telemetry_event, [:kanban, :goal, :completed], _, _}
    end

    test "goal without children", ctx do
      %{user: user, cols: cols} = ctx
      {:ok, childless} = Tasks.create_task(cols["Doing"], goal_attrs(user))
      orphan = claimed_child!(cols["Doing"], user, nil)
      attach_telemetry([:kanban, :goal, :completed])

      assert {:ok, _, _} = Tasks.complete_task(orphan, user, completion_params())

      refute_receive {:telemetry_event, [:kanban, :goal, :completed], _, _}
      assert Tasks.get_task!(childless.id).after_goal_status == nil
    end

    test "api completion emits goal.completed", ctx do
      %{user: user, agent_board: board, cols: cols, agent_goal: goal} = ctx
      child = claimed_child!(cols["Doing"], user, goal)

      attach_telemetry([[:kanban, :task, :completed], [:kanban, :goal, :completed]])

      response =
        board
        |> api_conn(user)
        |> Phoenix.ConnTest.dispatch(
          KanbanWeb.Endpoint,
          :patch,
          "/api/tasks/#{child.id}/complete",
          Map.merge(completion_params(), %{
            "after_doing_result" => %{"exit_code" => 0, "output" => "ok", "duration_ms" => 100},
            "before_review_result" => %{"exit_code" => 0, "output" => "ok", "duration_ms" => 100}
          })
        )

      assert response.status == 200

      assert_receive {:telemetry_event, [:kanban, :task, :completed], %{count: 1},
                      %{task_id: task_id}}

      assert task_id == child.id

      assert_receive {:telemetry_event, [:kanban, :goal, :completed], %{count: 1}, metadata}
      assert metadata == %{goal_id: goal.id, board_id: board.id}
    end
  end

  describe "finalize_child/2" do
    test "returns the goal id only for the call that completes the goal",
         %{column: column, goal: goal} do
      first = task_fixture(column, %{title: "C1", parent_id: goal.id})
      last = task_fixture(column, %{title: "C2", parent_id: goal.id})

      assert {:ok, :not_last_child, nil} = GoalCompletion.finalize_child(first)
      assert {:ok, :last_child, goal_id} = GoalCompletion.finalize_child(last)
      assert goal_id == goal.id

      # A later last-child event (a re-completed sibling) no longer flips the goal.
      assert {:ok, :last_child, nil} = GoalCompletion.finalize_child(last)
    end

    test "returns nil for a task with no parent", %{column: column} do
      orphan = task_fixture(column, %{title: "Orphan"})
      assert {:ok, :not_last_child, nil} = GoalCompletion.finalize_child(orphan)
    end
  end

  defp goal_attrs(user) do
    %{
      "title" => "Goal #{System.unique_integer([:positive])}",
      "type" => "goal",
      "created_by_id" => user.id
    }
  end

  defp claimed_child!(column, user, goal) do
    attrs = %{
      "title" => "Child #{System.unique_integer([:positive])}",
      "status" => "in_progress",
      "needs_review" => false,
      "claimed_at" => DateTime.utc_now(),
      "claim_expires_at" => DateTime.add(DateTime.utc_now(), 3600, :second),
      "assigned_to_id" => user.id,
      "created_by_id" => user.id
    }

    attrs = if goal, do: Map.put(attrs, "parent_id", goal.id), else: attrs
    {:ok, child} = Tasks.create_task(column, attrs)
    child
  end

  defp completion_params do
    %{
      "completion_summary" => "Implemented the feature",
      "actual_complexity" => "small",
      "actual_files_changed" => "1 file",
      "time_spent_minutes" => 10
    }
  end

  defp api_conn(board, user) do
    {:ok, {_token, plain_token}} =
      ApiTokens.create_api_token(user, board, %{
        "name" => "Telemetry token",
        "agent_capabilities" => ["code_generation", "testing"]
      })

    Phoenix.ConnTest.build_conn()
    |> Plug.Conn.put_req_header("accept", "application/json")
    |> Plug.Conn.put_req_header("authorization", "Bearer #{plain_token}")
  end
end
