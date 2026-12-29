defmodule Kanban.Tasks.GoalsTest do
  @moduledoc """
  Unit tests for `Kanban.Tasks.Goals` archived-child exclusion (D60).

  `fetch_scoped_children/3` is the single base query behind
  `get_task_children/2` and `get_task_tree/2`; archived children must not
  appear in either result, otherwise goal-progress badges report inflated
  denominators (e.g. "5/8 · 62%" when every active child is done).
  `promote_goal_to_ready/2` filters archived tasks in its own query
  (`collect_backlog_tasks/2`) and is covered here as a regression guard.

  The W397 cross-board scoping tests live in `test/kanban/tasks_test.exs`
  and continue to cover the `board_id` half of the where-clause.
  """

  use Kanban.DataCase
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query
  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.AgentWorkflowHelpers
  alias Kanban.ColumnLockHelpers
  alias Kanban.Notifications.GoalCompletedWorker
  alias Kanban.Notifications.Notification
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.AfterGoalAttempt
  alias Kanban.Tasks.AgentWorkflow
  alias Kanban.Tasks.Goals
  alias Kanban.Tasks.LockedGoalPlacement
  alias Kanban.Tasks.Task

  setup do
    user = user_fixture()
    board = board_fixture(user)
    column = column_fixture(board)
    goal = task_fixture(column, %{title: "Goal", type: :goal})

    %{user: user, board: board, column: column, goal: goal}
  end

  defp archive!(task) do
    Task
    |> where([t], t.id == ^task.id)
    |> Repo.update_all(set: [archived_at: DateTime.utc_now() |> DateTime.truncate(:second)])

    task
  end

  # `task_fixture/2` makes its own task for each dependency it is given.
  defp blocked_by!(goal, column) do
    column
    |> task_fixture()
    |> Ecto.Changeset.change(dependencies: [goal.identifier], status: :blocked)
    |> Repo.update!()
  end

  defp live_positions(column) do
    from(t in Task,
      where: t.column_id == ^column.id and is_nil(t.archived_at),
      order_by: [asc: t.position],
      select: {t.id, t.position}
    )
    |> Repo.all()
  end

  defp complete!(task) do
    {:ok, task} =
      Tasks.update_task(task, %{
        "status" => "completed",
        "completed_at" => DateTime.utc_now()
      })

    task
  end

  describe "goal creation: tasks that wait for each other (D586)" do
    # One work task for each list of dependencies.
    defp create_goal(column, dependency_lists) do
      children =
        for dependencies <- dependency_lists,
            do: %{"title" => "Child", "type" => "work", "dependencies" => dependencies}

      Tasks.api_create_goal_with_tasks(column, %{"title" => "New goal"}, children)
    end

    defp assert_circular(result, index) do
      assert {:error, {:child_task, ^index}, changeset} = result
      assert errors_on(changeset) == %{dependencies: ["creates a circular dependency"]}
    end

    test "goal creation: two tasks that wait for each other are refused", %{column: column} do
      column |> create_goal([[1], [0]]) |> assert_circular(0)

      by_atom = [%{title: "A", dependencies: [1]}, %{title: "B", dependencies: [0]}]
      assert_circular(Tasks.create_goal_with_tasks(column, %{title: "G"}, by_atom), 0)
    end

    test "goal creation: a cycle over three tasks is refused", %{column: column} do
      column |> create_goal([[], [3], [1], [2]]) |> assert_circular(1)
    end

    test "goal creation: a cycle through a dependency on the new goal itself is refused",
         %{column: column} do
      # The setup's goal is G1, so the new one is G2.
      column |> create_goal([[], ["G2"]]) |> assert_circular(1)
    end

    test "goal creation: a chain and a diamond of dependencies are created",
         %{column: column, goal: goal} do
      assert {:ok, %{child_tasks: chain}} = create_goal(column, [[goal.identifier], [0], [1]])
      assert Enum.map(chain, & &1.dependencies) == [["G1"], ["W1"], ["W2"]]

      assert {:ok, %{child_tasks: diamond}} = create_goal(column, [[1, 2], [3], [3], []])

      assert Enum.map(diamond, & &1.dependencies) ==
               [["W5", "W6"], ["W7"], ["W7"], []]
    end

    test "goal creation: a refused goal leaves no goal and no task", %{column: column} do
      before = Repo.aggregate(Task, :count)
      assert {:error, _step, _changeset} = create_goal(column, [[], [2], [1]])
      assert Repo.aggregate(Task, :count) == before

      # Nor is an identifier used up.
      assert {:ok, %{goal: %{identifier: "G2"}, child_tasks: [%{identifier: "W1"}]}} =
               create_goal(column, [[]])
    end

    test "goal creation: tasks without dependencies are created", %{column: column} do
      assert {:ok, %{child_tasks: [one, two]}} = create_goal(column, [[], nil])
      assert {one.status, two.status} == {:open, :open}
    end

    test "goal creation: a task that names itself keeps its own message", %{column: column} do
      assert {:error, {:child_task, 0}, changeset} = create_goal(column, [[0]])
      assert errors_on(changeset) == %{dependencies: ["cannot depend on itself"]}
    end

    test "goal creation: dependencies that are not a list are refused as before",
         %{column: column} do
      assert {:error, {:child_task, 0}, changeset} = create_goal(column, ["W1"])
      assert errors_on(changeset) == %{dependencies: ["is invalid"]}
    end
  end

  describe "get_task_children/2 (archived-child exclusion)" do
    test "returns only non-archived children when archived children exist",
         %{board: board, column: column, goal: goal} do
      active1 = task_fixture(column, %{title: "Active 1", parent_id: goal.id})
      active2 = task_fixture(column, %{title: "Active 2", parent_id: goal.id})

      column
      |> task_fixture(%{title: "Archived", parent_id: goal.id})
      |> archive!()

      children = Tasks.get_task_children(goal.id, board.id)

      assert Enum.map(children, & &1.id) |> Enum.sort() ==
               Enum.sort([active1.id, active2.id])
    end

    test "returns [] when every child is archived", %{board: board, column: column, goal: goal} do
      column
      |> task_fixture(%{title: "Archived only", parent_id: goal.id})
      |> archive!()

      assert Tasks.get_task_children(goal.id, board.id) == []
    end
  end

  describe "get_task_children_including_archived/2 (target-progress path — D124)" do
    test "includes archived children (unlike get_task_children/2), still board-scoped",
         %{board: board, column: column, goal: goal} do
      active = task_fixture(column, %{title: "Active", parent_id: goal.id})

      archived =
        column
        |> task_fixture(%{title: "Archived", parent_id: goal.id})
        |> archive!()

      including = Tasks.get_task_children_including_archived(goal.id, board.id)

      assert Enum.map(including, & &1.id) |> Enum.sort() ==
               Enum.sort([active.id, archived.id])

      # The board/flow path still excludes the archived child — the change is
      # scoped to the progress fetch only.
      live_only = Tasks.get_task_children(goal.id, board.id)
      assert Enum.map(live_only, & &1.id) == [active.id]
    end

    test "returns [] for children on another board (cross-board IDOR closed)",
         %{column: column, goal: goal} do
      task_fixture(column, %{title: "Child", parent_id: goal.id})

      other_board = board_fixture(user_fixture())
      assert Tasks.get_task_children_including_archived(goal.id, other_board.id) == []
    end
  end

  describe "get_children_including_archived_by_parent/1 (batched target-progress path — D125)" do
    test "groups each goal's children (archived included) by parent id",
         %{board: board, column: column, goal: goal1} do
      goal2 = task_fixture(column, %{title: "Goal 2", type: :goal})

      g1_active = task_fixture(column, %{title: "G1 active", parent_id: goal1.id})

      g1_archived =
        column |> task_fixture(%{title: "G1 archived", parent_id: goal1.id}) |> archive!()

      g2_active = task_fixture(column, %{title: "G2 active", parent_id: goal2.id})

      by_parent =
        Tasks.get_children_including_archived_by_parent([
          {goal1.id, board.id},
          {goal2.id, board.id}
        ])

      assert Enum.map(by_parent[goal1.id], & &1.id) |> Enum.sort() ==
               Enum.sort([g1_active.id, g1_archived.id])

      assert Enum.map(by_parent[goal2.id], & &1.id) == [g2_active.id]
    end

    test "a goal with no children is absent from the map (Map.get default applies)",
         %{board: board, goal: goal} do
      by_parent = Tasks.get_children_including_archived_by_parent([{goal.id, board.id}])

      refute Map.has_key?(by_parent, goal.id)
      assert Map.get(by_parent, goal.id, []) == []
    end

    test "children on another board are excluded per goal (cross-board IDOR closed)",
         %{column: column, goal: goal} do
      task_fixture(column, %{title: "Child", parent_id: goal.id})

      other_board = board_fixture(user_fixture())
      # Scoping the goal to a board it does not live on yields no children.
      assert Tasks.get_children_including_archived_by_parent([{goal.id, other_board.id}]) == %{}
    end
  end

  describe "get_task_tree/2 (archived-child exclusion)" do
    # counts.total is 1 (the goal itself) + the number of ACTIVE children;
    # this is the denominator consumed by compute_goal_progress/2 in
    # KanbanWeb.BoardLive.Show (lib/kanban_web/live/board_live/show.ex:939).
    test "children and counts.total reflect only non-archived children",
         %{board: board, column: column, goal: goal} do
      active = task_fixture(column, %{title: "Active", parent_id: goal.id})

      column
      |> task_fixture(%{title: "Archived", parent_id: goal.id})
      |> archive!()

      tree = Tasks.get_task_tree(goal.id, board.id)

      assert Enum.map(tree.children, & &1.id) == [active.id]
      assert tree.counts.total == 2
    end

    test "counts.completed excludes archived completed children",
         %{board: board, column: column, goal: goal} do
      column
      |> task_fixture(%{title: "Active done", parent_id: goal.id})
      |> complete!()

      column
      |> task_fixture(%{title: "Archived done", parent_id: goal.id})
      |> complete!()
      |> archive!()

      tree = Tasks.get_task_tree(goal.id, board.id)

      assert tree.counts.completed == 1
      assert tree.counts.total == 2
    end

    test "counts.blocked excludes archived blocked children",
         %{board: board, column: column, goal: goal} do
      task_fixture(column, %{title: "Active blocked", parent_id: goal.id, status: :blocked})

      column
      |> task_fixture(%{title: "Archived blocked", parent_id: goal.id, status: :blocked})
      |> archive!()

      tree = Tasks.get_task_tree(goal.id, board.id)

      assert tree.counts.blocked == 1
      assert tree.counts.total == 2
    end
  end

  describe "promote_goal_to_ready/2 (archived-child exclusion)" do
    test "does not move archived backlog children into Ready", %{user: user} do
      board = board_fixture(user)
      backlog = column_fixture(board, %{name: "Backlog"})
      ready = column_fixture(board, %{name: "Ready"})

      goal = task_fixture(backlog, %{title: "Backlog Goal", type: :goal})
      active_child = task_fixture(backlog, %{title: "Active child", parent_id: goal.id})

      archived_child =
        backlog
        |> task_fixture(%{title: "Archived child", parent_id: goal.id})
        |> archive!()

      # Goal + active child move; the archived child stays put.
      assert {:ok, 2} = Tasks.promote_goal_to_ready(goal, board.id)

      assert Tasks.get_task!(goal.id).column_id == ready.id
      assert Tasks.get_task!(active_child.id).column_id == ready.id
      assert Tasks.get_task!(archived_child.id).column_id == backlog.id
    end

    test "finds Backlog and Ready columns named in another case or padded", %{user: user} do
      board = board_fixture(user)
      backlog = column_fixture(board, %{name: " backlog "})
      ready = column_fixture(board, %{name: "READY"})

      goal = task_fixture(backlog, %{title: "Backlog Goal", type: :goal})
      child = task_fixture(backlog, %{title: "Child", parent_id: goal.id})

      assert {:ok, 2} = Tasks.promote_goal_to_ready(goal, board.id)
      assert Tasks.get_task!(child.id).column_id == ready.id
    end

    test "answers column_not_found on a board without a Ready column", %{user: user} do
      board = board_fixture(user)
      backlog = column_fixture(board, %{name: "Backlog"})
      goal = task_fixture(backlog, %{title: "Backlog Goal", type: :goal})

      assert Tasks.promote_goal_to_ready(goal, board.id) == {:error, :column_not_found}
    end
  end

  # D357: promotion and goal-follows-children moves write with update_all,
  # so updated_at must be stamped explicitly for updated_since to see them.
  describe "promote_goal_to_ready and goal follow move bump updated_at (D357)" do
    @old ~N[2020-01-01 00:00:00]

    defp age!(tasks) do
      ids = Enum.map(tasks, & &1.id)
      from(t in Task, where: t.id in ^ids) |> Repo.update_all(set: [updated_at: @old])
      Enum.map(tasks, &Repo.reload!/1)
    end

    defp stamp(task), do: Repo.reload!(task).updated_at
    defp bumped?(task), do: task |> stamp() |> NaiveDateTime.compare(@old) == :gt

    test "promote_goal_to_ready bumps updated_at on each promoted task", %{user: user} do
      board = board_fixture(user)
      backlog = column_fixture(board, %{name: "Backlog"})
      _ready = column_fixture(board, %{name: "Ready"})

      # Above the goal, so closing up the Backlog (D372) does not move it either.
      bystander = task_fixture(backlog, %{title: "Not in the goal"})
      goal = task_fixture(backlog, %{title: "Backlog Goal", type: :goal})
      child_a = task_fixture(backlog, %{title: "Child A", parent_id: goal.id})
      child_b = task_fixture(backlog, %{title: "Child B", parent_id: goal.id})
      [goal, child_a, child_b, bystander] = age!([goal, child_a, child_b, bystander])

      assert {:ok, 3} = Tasks.promote_goal_to_ready(goal, board.id)

      assert Enum.all?([goal, child_a, child_b], &bumped?/1)
      refute bumped?(bystander)

      # One value per promotion, shared by every promoted row.
      assert [_single] = [goal, child_a, child_b] |> Enum.map(&stamp/1) |> Enum.uniq()
    end

    test "promote_goal_to_ready leaves the Backlog column contiguous (D372)", %{user: user} do
      board = board_fixture(user)
      backlog = column_fixture(board, %{name: "Backlog"})
      ready = column_fixture(board, %{name: "Ready"})

      above = task_fixture(backlog, %{title: "Above the goal"})
      goal = task_fixture(backlog, %{title: "Backlog Goal", type: :goal})
      child = task_fixture(backlog, %{title: "Child", parent_id: goal.id})
      below = task_fixture(backlog, %{title: "Below the goal"})
      [above, goal, child, below] = age!([above, goal, child, below])

      assert live_positions(backlog) ==
               [{above.id, 0}, {goal.id, 1}, {child.id, 2}, {below.id, 3}]

      assert {:ok, 2} = Tasks.promote_goal_to_ready(goal, board.id)

      assert live_positions(backlog) == [{above.id, 0}, {below.id, 1}]
      assert live_positions(ready) == [{goal.id, 0}, {child.id, 1}]
      refute bumped?(above)
      assert stamp(below) == stamp(goal)
    end

    test "a goal following its child bumps the goal and the siblings shifted for it", %{
      user: user
    } do
      board = board_fixture(user)
      ready = column_fixture(board, %{name: "Ready"})
      doing = column_fixture(board, %{name: "Doing"})

      goal = task_fixture(ready, %{title: "Following Goal", type: :goal})
      child = task_fixture(ready, %{title: "Child", parent_id: goal.id})
      sibling = task_fixture(doing, %{title: "Already in Doing"})
      [goal, child, sibling] = age!([goal, child, sibling])

      assert {:ok, _} = Tasks.move_task(child, doing, 0)

      goal_after = Repo.reload!(goal)
      assert goal_after.column_id == doing.id
      assert Enum.all?([goal, child, sibling], &bumped?/1)

      # The goal follow is part of the same move, so it shares the move's stamp.
      assert stamp(goal) == stamp(child)
    end

    test "the goal follow bumps a sibling that only the goal placement shifts", %{user: user} do
      board = board_fixture(user)
      ready = column_fixture(board, %{name: "Ready"})
      doing = column_fixture(board, %{name: "Doing"})

      goal = task_fixture(ready, %{title: "Following Goal", type: :goal})
      child = task_fixture(ready, %{title: "Child", parent_id: goal.id})
      # Doing holds another goal (0) and a task (1). The child lands at the end
      # (2), so the move itself shifts nothing in Doing; the goal is then placed
      # after the other goal (1) and only the goal placement shifts the task.
      other_goal = task_fixture(doing, %{title: "Other Goal", type: :goal})
      placement_only = task_fixture(doing, %{title: "Shifted by the goal only"})
      [goal, child, other_goal, placement_only] = age!([goal, child, other_goal, placement_only])

      assert {:ok, _} = Tasks.move_task(child, doing, 2)

      assert Repo.reload!(goal).position == 1
      assert Repo.reload!(placement_only).position == 2
      assert bumped?(placement_only)
      assert stamp(placement_only) == stamp(goal)
      refute bumped?(other_goal)
    end
  end

  describe "mark_after_goal_succeeded_and_promote/2 — Done column resolution" do
    @attempt %{
      "exit_code" => 0,
      "output" => "after_goal hook succeeded",
      "source" => "test"
    }

    test "flips to succeeded but stays put when the board has no Done column",
         %{column: column, goal: goal} do
      # The default board has a single non-Done column, so find_done_column/1
      # returns nil and promotion becomes a no-op move.
      assert {:ok, updated} = Goals.mark_after_goal_succeeded_and_promote(goal, @attempt)

      assert updated.after_goal_status == :succeeded
      assert Tasks.get_task!(goal.id).column_id == column.id
    end

    test "is a no-op move when the goal already sits in the Done column",
         %{board: board} do
      done = column_fixture(board, %{name: "Done"})
      goal = task_fixture(done, %{title: "Done goal", type: :goal})

      assert {:ok, updated} = Goals.mark_after_goal_succeeded_and_promote(goal, @attempt)

      assert updated.after_goal_status == :succeeded
      assert Tasks.get_task!(goal.id).column_id == done.id
    end

    test "closes the gap the goal leaves when it moves into the Done column (D372)",
         %{board: board, column: column, goal: goal} do
      below = task_fixture(column, %{title: "Below the goal"})
      done = column_fixture(board, %{name: "Done"})
      assert live_positions(column) == [{goal.id, 0}, {below.id, 1}]

      assert {:ok, _updated} = Goals.mark_after_goal_succeeded_and_promote(goal, @attempt)

      assert Tasks.get_task!(goal.id).column_id == done.id
      assert live_positions(column) == [{below.id, 0}]
    end

    test "moves the goal into the Done column when one exists elsewhere",
         %{board: board, column: column, goal: goal} do
      done = column_fixture(board, %{name: "Done"})

      assert {:ok, updated} = Goals.mark_after_goal_succeeded_and_promote(goal, @attempt)

      assert updated.after_goal_status == :succeeded
      refute Tasks.get_task!(goal.id).column_id == column.id
      assert Tasks.get_task!(goal.id).column_id == done.id
    end
  end

  describe "promote_after_grace_window/2 (D519)" do
    setup %{board: board, goal: goal} do
      goal = goal |> Ecto.Changeset.change(after_goal_status: :pending) |> Repo.update!()
      %{goal: goal, done: column_fixture(board, %{name: "Done"})}
    end

    test "promotes a goal no agent has reported on", %{goal: goal, done: done} do
      assert {:ok, updated} = Goals.promote_after_grace_window(goal.id, @attempt)

      assert {updated.after_goal_status, updated.after_goal_attempts} == {:succeeded, [@attempt]}
      assert Tasks.get_task!(goal.id).column_id == done.id
    end

    test "says why it skipped a goal, and writes nothing", %{goal: goal} do
      failure = %{"exit_code" => 1, "output" => "boom"}
      success = %{"exit_code" => 0, "output" => "ok"}

      for {status, result, reason} <- [
            {:pending, failure, :attempt_failed},
            {:succeeded, success, :already_succeeded},
            {nil, nil, :not_waiting}
          ] do
        before =
          Task
          |> Repo.get!(goal.id)
          |> Ecto.Changeset.change(after_goal_status: status, after_goal_result: result)
          |> Repo.update!()

        assert Goals.promote_after_grace_window(goal.id, @attempt) == {:skipped, reason}
        assert Repo.reload!(before) == before
      end
    end

    test "skips a goal that is gone" do
      assert Goals.promote_after_grace_window(-1, @attempt) == {:skipped, :not_found}
    end
  end

  describe "promote_unless/3 (W3370)" do
    test "asks about the goal as it stands, and writes only without a reason",
         %{board: board, goal: goal} do
      done = column_fixture(board, %{name: "Done"})
      goal |> Ecto.Changeset.change(title: "Renamed since") |> Repo.update!()

      skip = fn asked -> asked.title end
      assert Goals.promote_unless(goal.id, @attempt, skip) == {:skipped, "Renamed since"}
      assert %{after_goal_attempts: [], after_goal_status: nil} = Repo.get!(Task, goal.id)

      assert {:ok, _} = Goals.promote_unless(goal.id, @attempt, fn _goal -> nil end)
      assert Tasks.get_task!(goal.id).column_id == done.id
    end
  end

  describe "mark_after_goal_succeeded_and_promote/2 — a goal with open work" do
    setup %{board: board, column: column, goal: goal} do
      done = column_fixture(board, %{name: "Done"})
      goal = goal |> Ecto.Changeset.change(after_goal_status: :pending) |> Repo.update!()
      finished = task_fixture(done, %{parent_id: goal.id})
      finished |> Ecto.Changeset.change(status: :completed) |> Repo.update!()

      %{done: done, goal: goal, open_child: task_fixture(column, %{parent_id: goal.id})}
    end

    test "records the report but leaves the goal where it is", ctx do
      assert {:ok, updated} = Goals.mark_after_goal_succeeded_and_promote(ctx.goal, @attempt)

      assert updated.after_goal_status == :succeeded
      assert updated.after_goal_attempts == [@attempt]
      goal = Tasks.get_task!(ctx.goal.id)
      assert {goal.column_id, goal.status} == {ctx.column.id, ctx.goal.status}
    end

    test "moves the goal to Done once the open child is finished", ctx do
      {:ok, _goal} = Goals.mark_after_goal_succeeded_and_promote(ctx.goal, @attempt)

      assert {:ok, _child} = Tasks.move_task(ctx.open_child, ctx.done, 0)
      goal = Tasks.get_task!(ctx.goal.id)
      assert {goal.column_id, goal.status} == {ctx.done.id, :completed}
    end

    test "an archived child holds nothing up", ctx do
      ctx.open_child
      |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second))
      |> Repo.update!()

      assert {:ok, _goal} = Goals.mark_after_goal_succeeded_and_promote(ctx.goal, @attempt)
      assert Tasks.get_task!(ctx.goal.id).column_id == ctx.done.id
    end

    test "a child completed outside the Done column holds nothing up", ctx do
      ctx.open_child |> Ecto.Changeset.change(status: :completed) |> Repo.update!()

      assert {:ok, _goal} = Goals.mark_after_goal_succeeded_and_promote(ctx.goal, @attempt)
      assert Tasks.get_task!(ctx.goal.id).column_id == ctx.done.id
    end

    test "a report that finishes the goal unblocks the tasks that wait for it (D588)", ctx do
      ctx.open_child |> Ecto.Changeset.change(status: :completed) |> Repo.update!()
      dependent = blocked_by!(ctx.goal, ctx.column)

      assert {:ok, _goal} = Goals.mark_after_goal_succeeded_and_promote(ctx.goal, @attempt)
      assert Repo.reload!(dependent).status == :open
    end

    test "a report that leaves the goal unfinished unblocks nothing (D588)", ctx do
      dependent = blocked_by!(ctx.goal, ctx.column)

      assert {:ok, _goal} = Goals.mark_after_goal_succeeded_and_promote(ctx.goal, @attempt)
      assert Repo.reload!(dependent).status == :blocked
    end
  end

  describe "the reported output (D596)" do
    @secret "ghp_abcdefghijklmnopqrstuvwxyz0123456789"

    for {report, exit_code} <- [
          mark_after_goal_succeeded_and_promote: 0,
          record_after_goal_failure: 1
        ] do
      test "a reported output is redacted before it is stored in the result and the attempts (#{report})",
           %{goal: goal} do
        attempt = report(unquote(exit_code), "push with #{@secret} refused")
        apply(Goals, unquote(report), [goal, attempt])

        stored = Repo.reload!(goal)
        clean = %{attempt | "output" => "push with [redacted: github] refused"}
        assert stored.after_goal_result == clean
        assert stored.after_goal_attempts == [clean]
      end
    end

    test "a reported output is cut to its limit after redaction", %{goal: goal} do
      limit = AfterGoalAttempt.max_output_length()
      # The token starts before the limit and ends after it.
      padding = String.duplicate("a ", div(limit, 2) - 5)
      Goals.record_after_goal_failure(goal, report(1, padding <> @secret <> " end"))

      output = Repo.reload!(goal).after_goal_result["output"]
      assert String.length(output) <= limit
      refute output =~ "ghp_"

      Goals.record_after_goal_failure(goal, report(1, String.duplicate("b ", limit)))
      assert String.length(Repo.reload!(goal).after_goal_result["output"]) == limit
    end

    defp report(exit_code, output) do
      %{
        "exit_code" => exit_code,
        "output" => output,
        "duration_ms" => 5,
        "reported_at" => "2026-12-01T10:00:00Z"
      }
    end
  end

  describe "goal_completed notifications (W2204)" do
    @success %{"exit_code" => 0, "output" => "ok", "source" => "test"}
    @failure %{"exit_code" => 1, "output" => "boom", "duration_ms" => 50}

    setup %{user: user, board: board, column: column} do
      done = column_fixture(board, %{name: "Done"})
      assignee = user_fixture()
      {:ok, _} = Kanban.Boards.add_user_to_board(board, assignee, :modify, user)

      goal =
        task_fixture(column, %{
          title: "Notify goal",
          type: :goal,
          created_by_id: user.id,
          assigned_to_id: assignee.id
        })

      %{done: done, assignee: assignee, notify_goal: goal}
    end

    defp goal_rows(event_type) do
      Notification
      |> where(event_type: ^event_type)
      |> Repo.all()
    end

    test "promotion via after_goal success notifies creator and assignee once; a re-report adds nothing",
         ctx do
      assert {:ok, _} = Goals.mark_after_goal_succeeded_and_promote(ctx.notify_goal, @success)

      users = :goal_completed |> goal_rows() |> Enum.map(& &1.user_id) |> Enum.sort()
      assert users == Enum.sort([ctx.user.id, ctx.assignee.id])

      # Idempotent branch: already succeeded.
      assert {:ok, _} = Goals.mark_after_goal_succeeded_and_promote(ctx.notify_goal, @success)
      assert length(goal_rows(:goal_completed)) == 2
    end

    test "a promotion that cannot reach Done notifies nobody" do
      # This describe's setup adds a Done column, so use a fresh board
      # without one: promotion becomes a no-op move.
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      lonely = task_fixture(column, %{type: :goal, created_by_id: user.id})

      assert {:ok, _} = Goals.mark_after_goal_succeeded_and_promote(lonely, @success)
      assert goal_rows(:goal_completed) == []
    end

    test "a human moving the last child into Done notifies once, after the move commits",
         ctx do
      child = task_fixture(ctx.column, %{title: "Last child", parent_id: ctx.notify_goal.id})

      assert {:ok, _} = Tasks.move_task(child, ctx.done, 0)

      assert Tasks.get_task!(ctx.notify_goal.id).column_id == ctx.done.id
      assert_enqueued(worker: GoalCompletedWorker, args: %{goal_id: ctx.notify_goal.id})
      assert goal_rows(:goal_completed) == []

      assert :ok = perform_job(GoalCompletedWorker, %{goal_id: ctx.notify_goal.id})
      assert :ok = perform_job(GoalCompletedWorker, %{goal_id: ctx.notify_goal.id})
      assert length(goal_rows(:goal_completed)) == 2
    end

    test "record_after_goal_failure/2 notifies creator and assignee", ctx do
      assert {:ok, updated} = Goals.record_after_goal_failure(ctx.notify_goal, @failure)
      assert [@failure] == updated.after_goal_attempts

      users = :after_goal_failed |> goal_rows() |> Enum.map(& &1.user_id) |> Enum.sort()
      assert users == Enum.sort([ctx.user.id, ctx.assignee.id])
    end
  end

  describe "goal telemetry" do
    @agent_failure %{
      "exit_code" => 3,
      "output" => "hook printed this line",
      "duration_ms" => 1200,
      "reported_at" => "2026-10-12T12:00:00Z"
    }

    test "after_goal failure emits exit code only", %{goal: goal} do
      attach_telemetry([:kanban, :goal, :after_goal_failed])

      assert {:ok, _} = Goals.record_after_goal_failure(goal, @agent_failure)

      assert_receive {:telemetry_event, [:kanban, :goal, :after_goal_failed], measurements,
                      metadata}

      assert metadata.exit_code == 3
      refute inspect({measurements, metadata}) =~ "hook printed"
    end

    test "after_goal failure metadata shape", %{board: board, goal: goal} do
      attach_telemetry([:kanban, :goal, :after_goal_failed])

      assert {:ok, _} = Goals.record_after_goal_failure(goal, @agent_failure)

      assert_receive {:telemetry_event, [:kanban, :goal, :after_goal_failed], measurements,
                      metadata}

      assert metadata == %{goal_id: goal.id, board_id: board.id, exit_code: 3}
      assert measurements == %{count: 1, duration_ms: 1200}
      refute Map.has_key?(metadata, :output)
    end

    test "an agent's after_goal success emits after_goal_succeeded once", %{
      board: board,
      goal: goal
    } do
      column_fixture(board, %{name: "Done"})
      success = %{"exit_code" => 0, "output" => "pushed", "duration_ms" => 900}

      attach_telemetry([
        [:kanban, :goal, :after_goal_succeeded],
        [:kanban, :goal, :grace_window_expired]
      ])

      assert {:ok, _} = Goals.mark_after_goal_succeeded_and_promote(goal, success)

      assert_receive {:telemetry_event, [:kanban, :goal, :after_goal_succeeded],
                      %{count: 1, duration_ms: 900},
                      %{goal_id: goal_id, board_id: board_id, source: :agent} = metadata}

      assert {goal_id, board_id} == {goal.id, board.id}
      refute inspect(metadata) =~ "pushed"
      # An agent report is not a grace window expiry.
      refute_received {:telemetry_event, [:kanban, :goal, :grace_window_expired], _, _}

      # A duplicate report is idempotent and emits nothing more.
      assert {:ok, _} = Goals.mark_after_goal_succeeded_and_promote(goal, success)
      refute_receive {:telemetry_event, _event, _measurements, _metadata}
    end

    test "promote_goal_to_ready emits the number of tasks moved", %{user: user} do
      board = board_fixture(user)
      backlog = column_fixture(board, %{name: "Backlog"})
      _ready = column_fixture(board, %{name: "Ready"})
      goal = task_fixture(backlog, %{title: "Backlog Goal", type: :goal})
      task_fixture(backlog, %{title: "Child", parent_id: goal.id})
      attach_telemetry([:kanban, :goal, :promoted_to_ready])

      assert {:ok, 2} = Tasks.promote_goal_to_ready(goal, board.id)

      assert_receive {:telemetry_event, [:kanban, :goal, :promoted_to_ready],
                      %{count: 1, task_count: 2}, metadata}

      assert metadata == %{goal_id: goal.id, board_id: board.id}

      # Nothing is left in the Backlog, so a second promotion emits nothing.
      assert {:ok, 0} = goal.id |> Tasks.get_task!() |> Tasks.promote_goal_to_ready(board.id)
      refute_receive {:telemetry_event, [:kanban, :goal, :promoted_to_ready], _, _}
    end

    test "a promotion refused for a missing column emits nothing", %{board: board, goal: goal} do
      attach_telemetry([:kanban, :goal, :promoted_to_ready])

      assert {:error, _} = Tasks.promote_goal_to_ready(goal, board.id)
      refute_receive {:telemetry_event, [:kanban, :goal, :promoted_to_ready], _, _}
    end
  end

  describe "update_parent_goal_position_locked/2 (D373)" do
    setup %{board: board} do
      original = Application.get_env(:kanban, LockedGoalPlacement)
      on_exit(fn -> restore_env(original) end)

      # Everything is created in `created_in`, the only column the test's own
      # inserts lock, then placed without locks so each call's locks show.
      created_in = column_fixture(board, %{name: "Created in"})
      a = column_fixture(board, %{name: "A"})
      b = column_fixture(board, %{name: "B"})
      c = column_fixture(board, %{name: "C"})
      goal = task_fixture(created_in, %{title: "Locked goal", type: :goal})
      child = task_fixture(created_in, %{title: "Child", parent_id: goal.id})
      sibling = task_fixture(created_in, %{title: "Sibling", parent_id: goal.id})
      ColumnLockHelpers.relocate!(goal.id, c.id, 80)
      ColumnLockHelpers.relocate!(child.id, a.id, 80)
      ColumnLockHelpers.relocate!(sibling.id, b.id, 80)

      %{
        a: a,
        b: b,
        c: c,
        locked_goal: goal,
        child: Repo.get!(Task, child.id),
        sibling: sibling
      }
    end

    defp restore_env(nil), do: Application.delete_env(:kanban, LockedGoalPlacement)
    defp restore_env(original), do: Application.put_env(:kanban, LockedGoalPlacement, original)

    defp locks_taken_by(fun) do
      before = ColumnLockHelpers.held_column_locks()
      result = fun.()
      {ColumnLockHelpers.held_column_locks() -- before, result}
    end

    defp column_of(task), do: Repo.get!(Task, task.id).column_id

    test "re-places the parent goal under the locks of every column it touches", ctx do
      {locked, result} =
        locks_taken_by(fn -> Goals.update_parent_goal_position_locked(ctx.child) end)

      assert result == :ok
      # The goal's own column, both children's, and the target (A).
      assert locked == Enum.sort([ctx.a.id, ctx.b.id, ctx.c.id])
      assert column_of(ctx.locked_goal) == ctx.a.id
    end

    test "locks a single column when the goal and its children share it", ctx do
      ColumnLockHelpers.relocate!(ctx.locked_goal.id, ctx.a.id, 81)
      ColumnLockHelpers.relocate!(ctx.sibling.id, ctx.a.id, 82)

      {locked, :ok} =
        locks_taken_by(fn -> Goals.update_parent_goal_position_locked(ctx.child) end)

      assert locked == [ctx.a.id]
      assert column_of(ctx.locked_goal) == ctx.a.id
    end

    test "also locks the Done column when it is the target but holds no child",
         %{board: board} = ctx do
      done = column_fixture(board, %{name: "Done"})

      from(t in Task, where: t.id in ^[ctx.child.id, ctx.sibling.id])
      |> Repo.update_all(set: [status: :completed])

      {locked, :ok} =
        locks_taken_by(fn -> Goals.update_parent_goal_position_locked(ctx.child) end)

      assert done.id in locked
      assert column_of(ctx.locked_goal) == done.id
    end

    test "is a no-op for a task with no parent goal", %{column: column} = ctx do
      orphan = task_fixture(column, %{title: "No parent"})
      not_goal_child = %{ctx.child | parent_id: orphan.id}

      {locked, results} =
        locks_taken_by(fn ->
          [
            Goals.update_parent_goal_position_locked(orphan),
            Goals.update_parent_goal_position_locked(not_goal_child)
          ]
        end)

      assert results == [:ok, :ok]
      assert locked == []
    end

    test "is a no-op that takes no lock for a goal with no live children", ctx do
      archive!(ctx.child)
      archive!(ctx.sibling)

      {locked, :ok} =
        locks_taken_by(fn -> Goals.update_parent_goal_position_locked(ctx.child) end)

      assert locked == []
      assert column_of(ctx.locked_goal) == ctx.c.id
    end

    test "serializes goal re-placement with a concurrent writer", ctx do
      # A board drag holding the goal's column must make the re-placement wait
      # rather than have the goal's rows renumbered under it.
      holder = ColumnLockHelpers.hold_columns([ctx.c.id], 400)

      {waited, :ok} =
        ColumnLockHelpers.timed(fn -> Goals.update_parent_goal_position_locked(ctx.child) end)

      assert {:ok, :held} = Elixir.Task.await(holder, 10_000)
      assert waited >= 300
      assert column_of(ctx.locked_goal) == ctx.a.id
    end

    test "retries when the goal's columns change between the read and the locks", ctx do
      new_column = column_fixture(ctx.board, %{name: "New child column"})
      calls = :counters.new(1, [])

      Application.put_env(:kanban, LockedGoalPlacement,
        after_column_read: fn _task ->
          :counters.add(calls, 1, 1)

          if :counters.get(calls, 1) == 1,
            do: ColumnLockHelpers.relocate!(ctx.sibling.id, new_column.id, 80)
        end
      )

      {locked, :ok} =
        locks_taken_by(fn -> Goals.update_parent_goal_position_locked(ctx.child) end)

      assert :counters.get(calls, 1) == 2
      assert new_column.id in locked
      assert column_of(ctx.locked_goal) == ctx.a.id
    end

    test "gives up quietly when the goal's columns keep changing", ctx do
      x = column_fixture(ctx.board, %{name: "X"})
      y = column_fixture(ctx.board, %{name: "Y"})
      calls = :counters.new(1, [])

      Application.put_env(:kanban, LockedGoalPlacement,
        after_column_read: fn _task ->
          :counters.add(calls, 1, 1)
          n = :counters.get(calls, 1)

          ColumnLockHelpers.relocate!(
            ctx.sibling.id,
            if(rem(n, 2) == 1, do: x.id, else: y.id),
            80 + n
          )
        end
      )

      log =
        capture_log(fn ->
          assert Goals.update_parent_goal_position_locked(ctx.child) == :ok
        end)

      assert :counters.get(calls, 1) == 3
      assert log =~ "gave up"
      assert column_of(ctx.locked_goal) == ctx.c.id
    end

    test "max_placement_attempts sets the retry cap", ctx do
      x = column_fixture(ctx.board, %{name: "X2"})
      calls = :counters.new(1, [])

      Application.put_env(:kanban, LockedGoalPlacement,
        max_placement_attempts: 1,
        after_column_read: fn _task ->
          :counters.add(calls, 1, 1)
          ColumnLockHelpers.relocate!(ctx.sibling.id, x.id, 80)
        end
      )

      capture_log(fn -> assert Goals.update_parent_goal_position_locked(ctx.child) == :ok end)
      assert :counters.get(calls, 1) == 1
      assert column_of(ctx.locked_goal) == ctx.c.id
    end

    test "makes one attempt and rolls nothing back inside a caller's transaction", ctx do
      x = column_fixture(ctx.board, %{name: "X3"})
      calls = :counters.new(1, [])

      Application.put_env(:kanban, LockedGoalPlacement,
        after_column_read: fn _task ->
          :counters.add(calls, 1, 1)
          ColumnLockHelpers.relocate!(ctx.sibling.id, x.id, 80)
        end
      )

      capture_log(fn ->
        assert {:ok, :ok} =
                 Repo.transaction(fn -> Goals.update_parent_goal_position_locked(ctx.child) end)
      end)

      assert :counters.get(calls, 1) == 1
      assert column_of(ctx.locked_goal) == ctx.c.id
    end

    test "never waits inside a caller's transaction for a column another writer holds",
         ctx do
      holder = ColumnLockHelpers.hold_columns([ctx.c.id], 400)

      {waited, {log, result}} =
        ColumnLockHelpers.timed(fn ->
          with_log(fn ->
            Repo.transaction(fn -> Goals.update_parent_goal_position_locked(ctx.child) end)
          end)
          |> then(fn {result, log} -> {log, result} end)
        end)

      assert {:ok, :held} = Elixir.Task.await(holder, 10_000)
      assert result == {:ok, :ok}
      assert log =~ "another writer holds one of the goal's columns"
      assert waited < 250
      assert column_of(ctx.locked_goal) == ctx.c.id
    end

    test "places the goal inside a caller's transaction when its columns are free", ctx do
      assert {:ok, :ok} =
               Repo.transaction(fn -> Goals.update_parent_goal_position_locked(ctx.child) end)

      assert column_of(ctx.locked_goal) == ctx.a.id
    end

    test "logs and swallows a database error outside a transaction", ctx do
      Application.put_env(:kanban, LockedGoalPlacement,
        after_column_read: fn _task -> raise %Postgrex.Error{message: "simulated collision"} end
      )

      log =
        capture_log(fn ->
          assert Goals.update_parent_goal_position_locked(ctx.child) == :ok
        end)

      assert log =~ "simulated collision"
      assert column_of(ctx.locked_goal) == ctx.c.id
    end

    test "logs and swallows a connection error outside a transaction", ctx do
      Application.put_env(:kanban, LockedGoalPlacement,
        after_column_read: fn _task ->
          raise DBConnection.ConnectionError, "simulated checkout timeout"
        end
      )

      log =
        capture_log(fn ->
          assert Goals.update_parent_goal_position_locked(ctx.child) == :ok
        end)

      assert log =~ "simulated checkout timeout"
      assert column_of(ctx.locked_goal) == ctx.c.id
    end

    test "with held: places the goal when the caller's locks cover it, taking none", ctx do
      held = [ctx.a.id, ctx.b.id, ctx.c.id]

      {locked, :ok} =
        locks_taken_by(fn -> Goals.update_parent_goal_position_locked(ctx.child, held: held) end)

      assert locked == []
      assert column_of(ctx.locked_goal) == ctx.a.id
    end

    test "with held: and announce: false, in either order, places the goal without a broadcast",
         ctx do
      held = [ctx.a.id, ctx.b.id, ctx.c.id]
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")

      assert Goals.update_parent_goal_position_locked(ctx.child, announce: false, held: held) ==
               :ok

      assert column_of(ctx.locked_goal) == ctx.a.id
      refute_received {Kanban.Tasks, :task_moved, _goal}

      ColumnLockHelpers.relocate!(ctx.locked_goal.id, ctx.c.id, 80)

      assert Goals.update_parent_goal_position_locked(ctx.child, held: held, announce: false) ==
               :ok

      assert column_of(ctx.locked_goal) == ctx.a.id
      refute_received {Kanban.Tasks, :task_moved, _goal}
    end

    test "with held: alone still broadcasts the goal's move", ctx do
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")
      held = [ctx.a.id, ctx.b.id, ctx.c.id]

      assert Goals.update_parent_goal_position_locked(ctx.child, held: held) == :ok
      goal_id = ctx.locked_goal.id
      assert_received {Kanban.Tasks, :task_moved, %Task{id: ^goal_id}}
    end

    test "with held: leaves the goal when the caller's locks do not cover it", ctx do
      {locked, :ok} =
        locks_taken_by(fn ->
          Goals.update_parent_goal_position_locked(ctx.child, held: [ctx.a.id])
        end)

      assert locked == []
      assert column_of(ctx.locked_goal) == ctx.c.id
    end
  end

  describe "the app's goal list and goal detail (W2762)" do
    setup %{user: user, goal: outer_goal} do
      # The module setup's goal sits on the user's own board; archive it so
      # these lists hold only the goals each test makes.
      archive!(outer_goal)
      scope = user_scope_fixture(user)
      board = ai_optimized_board_fixture(user)
      cols = board |> Kanban.Columns.list_columns() |> Map.new(&{&1.name, &1})

      %{scope: scope, app_board: board, cols: cols}
    end

    defp app_goal!(column, attrs \\ %{}), do: task_fixture(column, Map.put(attrs, :type, :goal))

    defp aged!(task, seconds) do
      at = :second |> NaiveDateTime.utc_now() |> NaiveDateTime.add(seconds)
      task |> Ecto.Changeset.change(inserted_at: at) |> Repo.update!()
    end

    defp list_ids(scope, opts), do: scope |> Goals.list_goals_for_app(opts) |> ids()

    defp ids(%{goals: goals}), do: Enum.map(goals, & &1.goal.id)

    defp detail!(scope, goal) do
      {:ok, goal, board} = Tasks.get_goal_for_app(scope, goal.id)
      Goals.get_goal_detail_for_app(scope, goal, board)
    end

    defp in_group(detail, status),
      do: Enum.find(detail.groups, &(&1.status == status)).tasks

    test "lists goals across workspaces, newest first, with filters", ctx do
      personal = ctx.cols["Backlog"] |> app_goal!() |> aged!(-300)

      org = organization_fixture()
      organization_member_fixture(org, ctx.user)
      workspace = org_workspace_fixture(org)
      workspace_member_fixture(workspace, ctx.user)

      org_board =
        ctx.user
        |> ai_optimized_board_fixture()
        |> Ecto.Changeset.change(workspace_id: workspace.id)
        |> Repo.update!()

      org_cols = org_board |> Kanban.Columns.list_columns() |> Map.new(&{&1.name, &1})
      org_goal = org_cols["Backlog"] |> app_goal!() |> aged!(-200)

      owner = user_fixture()
      shared_board = ai_optimized_board_fixture(owner)
      {:ok, _} = Kanban.Boards.add_user_to_board(shared_board, ctx.user, :modify, owner)
      shared_cols = shared_board |> Kanban.Columns.list_columns() |> Map.new(&{&1.name, &1})
      shared_goal = shared_cols["Backlog"] |> app_goal!() |> aged!(-100)

      done = ctx.cols["Done"] |> app_goal!() |> aged!(-50)
      complete!(done)

      target = delivery_target_fixture(ctx.user)
      personal |> Ecto.Changeset.change(target_id: target.id) |> Repo.update!()

      archived_goal = app_goal!(ctx.cols["Backlog"])
      archive!(archived_goal)

      app_goal!(
        ai_optimized_board_fixture(user_fixture())
        |> Kanban.Columns.list_columns()
        |> hd()
      )

      page = Goals.list_goals_for_app(ctx.scope)
      assert ids(page) == [shared_goal.id, org_goal.id, personal.id]
      assert page.filters == %{open: 3, done: 1, no_target: 2}
      assert %{filter: :open, page: 1, per_page: 100, total: 3, next_page: nil} = page

      assert list_ids(ctx.scope, filter: :done) == [done.id]
      assert list_ids(ctx.scope, filter: :no_target) == [shared_goal.id, org_goal.id]

      for filter <- [:open, :done, :no_target] do
        page = Goals.list_goals_for_app(ctx.scope, filter: filter)
        assert page.total == Map.fetch!(page.filters, filter)
        assert length(page.goals) == page.total
      end

      [org_row] = Enum.filter(page.goals, &(&1.goal.id == org_goal.id))
      assert org_row.board == %{id: org_board.id, name: org_board.name}
    end

    test "no_target includes a goal whose target is archived", ctx do
      goal = app_goal!(ctx.cols["Backlog"])
      target = delivery_target_fixture(ctx.user)
      goal |> Ecto.Changeset.change(target_id: target.id) |> Repo.update!()

      assert list_ids(ctx.scope, filter: :no_target) == []

      target |> Ecto.Changeset.change(archived_at: DateTime.utc_now()) |> Repo.update!()

      assert [%{target: nil}] = Goals.list_goals_for_app(ctx.scope, filter: :no_target).goals
    end

    test "lists goals on boards outside an Organization too, since the app is open to every plan",
         ctx do
      enforce_plans()
      free_goal = app_goal!(ctx.cols["Backlog"])

      org = organization_fixture()
      organization_member_fixture(org, ctx.user)
      workspace = org_workspace_fixture(org)
      workspace_member_fixture(workspace, ctx.user)

      org_board =
        ctx.user
        |> ai_optimized_board_fixture()
        |> Ecto.Changeset.change(workspace_id: workspace.id)
        |> Repo.update!()

      org_goal = org_board |> Kanban.Columns.list_columns() |> hd() |> app_goal!()

      page = Goals.list_goals_for_app(ctx.scope)
      assert page |> ids() |> Enum.sort() == Enum.sort([free_goal.id, org_goal.id])
      assert page.filters == %{open: 2, done: 0, no_target: 2}
    end

    test "a scope without a user lists nothing" do
      assert %{goals: [], total: 0, filters: %{open: 0, done: 0, no_target: 0}} =
               Goals.list_goals_for_app(nil)

      assert %{goals: [], filter: :done} =
               Goals.list_goals_for_app(%Kanban.Accounts.Scope{user: nil}, filter: :done)
    end

    test "parse_goal_filter/1 reads the three filters and refuses anything else" do
      assert Goals.parse_goal_filter(nil) == {:ok, :open}
      assert Goals.parse_goal_filter("open") == {:ok, :open}
      assert Goals.parse_goal_filter("done") == {:ok, :done}
      assert Goals.parse_goal_filter("no_target") == {:ok, :no_target}

      for value <- ["bogus", "OPEN", ["open"], %{"a" => "b"}, 1] do
        assert {:error, changeset} = Goals.parse_goal_filter(value)
        assert errors_on(changeset) == %{filter: ["is invalid"]}
      end
    end

    test "time in column comes from the latest move", ctx do
      goal = app_goal!(ctx.cols["Backlog"])
      task = task_fixture(ctx.cols["Doing"], %{parent_id: goal.id})

      for {to, seconds} <- [{"Ready", -600}, {"Doing", -60}] do
        row = Kanban.Tasks.History.create_move_history(task, "Backlog", to)
        at = :second |> NaiveDateTime.utc_now() |> NaiveDateTime.add(seconds)
        row |> Ecto.Changeset.change(inserted_at: at) |> Repo.update!()
      end

      latest =
        from(h in Kanban.Tasks.TaskHistory,
          where: h.task_id == ^task.id and h.type == :move,
          select: max(h.inserted_at)
        )
        |> Repo.one()

      assert [%{in_column_since: since}] = ctx.scope |> detail!(goal) |> in_group(:doing)
      assert since == DateTime.from_naive!(latest, "Etc/UTC")
    end

    test "a task never moved uses its insert time", ctx do
      goal = app_goal!(ctx.cols["Backlog"])
      task = ctx.cols["Ready"] |> task_fixture(%{parent_id: goal.id}) |> aged!(-3600)

      from(h in Kanban.Tasks.TaskHistory, where: h.task_id == ^task.id) |> Repo.delete_all()

      assert [%{in_column_since: since}] = ctx.scope |> detail!(goal) |> in_group(:ready)
      assert since == DateTime.from_naive!(task.inserted_at, "Etc/UTC")
    end

    test "an agent's claim, review request or completion counts as entering the column",
         ctx do
      goal = app_goal!(ctx.cols["Backlog"])
      long_ago = :second |> NaiveDateTime.utc_now() |> NaiveDateTime.add(-7200)
      stamp = :second |> DateTime.utc_now() |> DateTime.add(-60)

      for {column, field, group} <- [
            {"Doing", :claimed_at, :doing},
            {"Review", :review_requested_at, :review},
            {"Done", :completed_at, :done}
          ] do
        task = task_fixture(ctx.cols[column], %{parent_id: goal.id})

        task
        |> Kanban.Tasks.History.create_move_history("Backlog", "Ready")
        |> Ecto.Changeset.change(inserted_at: long_ago)
        |> Repo.update!()

        task |> Ecto.Changeset.change([{field, stamp}]) |> Repo.update!()

        assert [%{in_column_since: ^stamp}] = ctx.scope |> detail!(goal) |> in_group(group)
      end
    end

    test "a later move beats an older stamp, and a stamp for another column is ignored", ctx do
      goal = app_goal!(ctx.cols["Backlog"])
      old_stamp = :second |> DateTime.utc_now() |> DateTime.add(-7200)
      doing = task_fixture(ctx.cols["Doing"], %{parent_id: goal.id})
      doing |> Ecto.Changeset.change(claimed_at: old_stamp) |> Repo.update!()
      moved_at = :second |> NaiveDateTime.utc_now() |> NaiveDateTime.add(-60)

      doing
      |> Kanban.Tasks.History.create_move_history("Ready", "Doing")
      |> Ecto.Changeset.change(inserted_at: moved_at)
      |> Repo.update!()

      ready = ctx.cols["Ready"] |> task_fixture(%{parent_id: goal.id}) |> aged!(-3600)

      ready =
        ready |> Ecto.Changeset.change(claimed_at: DateTime.utc_now(:second)) |> Repo.update!()

      from(h in Kanban.Tasks.TaskHistory, where: h.task_id == ^ready.id) |> Repo.delete_all()

      detail = detail!(ctx.scope, goal)
      assert [%{in_column_since: since}] = in_group(detail, :doing)
      assert since == DateTime.from_naive!(moved_at, "Etc/UTC")
      assert [%{in_column_since: ready_since}] = in_group(detail, :ready)
      assert ready_since == DateTime.from_naive!(ready.inserted_at, "Etc/UTC")
    end

    # A child of `goal` held by the user through a claim made two hours ago,
    # in `column_name`, whose only move row is three hours old.
    defp claimed_child!(ctx, goal, column_name, extra \\ []) do
      task = task_fixture(ctx.cols[column_name], %{parent_id: goal.id})
      from(h in Kanban.Tasks.TaskHistory, where: h.task_id == ^task.id) |> Repo.delete_all()

      task
      |> Kanban.Tasks.History.create_move_history("Backlog", "Ready")
      |> Ecto.Changeset.change(
        inserted_at: :second |> NaiveDateTime.utc_now() |> NaiveDateTime.add(-10_800)
      )
      |> Repo.update!()

      now = DateTime.utc_now(:second)

      fields =
        [
          status: :in_progress,
          claimed_at: DateTime.add(now, -7200),
          claim_expires_at: DateTime.add(now, 3600),
          assigned_to_id: ctx.user.id
        ] ++ extra

      task |> Ecto.Changeset.change(fields) |> Repo.update!()
    end

    defp latest_move!(task) do
      from(h in Kanban.Tasks.TaskHistory,
        where: h.task_id == ^task.id and h.type == :move,
        select: max(h.inserted_at)
      )
      |> Repo.one()
      |> DateTime.from_naive!("Etc/UTC")
    end

    defp assert_just_entered(since, task) do
      assert since == latest_move!(task)
      assert DateTime.diff(DateTime.utc_now(), since) in 0..60
    end

    test "an unclaim back to Ready counts as entering Ready", ctx do
      goal = app_goal!(ctx.cols["Backlog"])
      task = claimed_child!(ctx, goal, "Doing")

      assert {:ok, _} = Tasks.unclaim_task(task, ctx.user)

      assert [%{in_column_since: since}] = ctx.scope |> detail!(goal) |> in_group(:ready)
      assert_just_entered(since, task)
    end

    test "a claim release back to Ready counts as entering Ready", ctx do
      goal = app_goal!(ctx.cols["Backlog"])
      task = claimed_child!(ctx, goal, "Doing")

      assert [_] = Kanban.Tasks.ClaimRelease.release(ctx.user.id, [ctx.app_board.id])

      assert [%{in_column_since: since}] = ctx.scope |> detail!(goal) |> in_group(:ready)
      assert_just_entered(since, task)
    end

    test "a changes-requested return to Doing counts as entering Doing, not the old claim",
         ctx do
      goal = app_goal!(ctx.cols["Backlog"])
      requested = :second |> DateTime.utc_now() |> DateTime.add(-3600)

      task =
        claimed_child!(ctx, goal, "Review",
          needs_review: true,
          review_requested_at: requested,
          review_status: :changes_requested,
          reviewed_at: DateTime.utc_now(:second),
          reviewed_by_id: ctx.user.id
        )

      assert {:ok, _} = Tasks.mark_reviewed(task, ctx.user)

      assert [%{in_column_since: since}] = ctx.scope |> detail!(goal) |> in_group(:doing)
      assert_just_entered(since, task)
      assert DateTime.compare(since, Repo.get!(Task, task.id).claimed_at) == :gt
    end

    test "a claim, a completion and an approval each count as entering their column", ctx do
      goal = app_goal!(ctx.cols["Backlog"])

      task =
        AgentWorkflowHelpers.create_open_task(ctx.cols["Ready"], ctx.user, %{
          "parent_id" => goal.id,
          "needs_review" => true
        })

      claimed = AgentWorkflowHelpers.claim_for(task, ctx.user, ctx.app_board)
      assert [%{in_column_since: since}] = ctx.scope |> detail!(goal) |> in_group(:doing)
      assert_just_entered(since, task)

      {:ok, completed, _hooks} =
        AgentWorkflow.complete_task(
          claimed,
          ctx.user,
          AgentWorkflowHelpers.valid_complete_params(),
          "A"
        )

      assert [%{in_column_since: since}] = ctx.scope |> detail!(goal) |> in_group(:review)
      assert_just_entered(since, task)

      approved =
        completed
        |> Repo.preload(:column)
        |> AgentWorkflowHelpers.set_review_status(:approved, ctx.user)

      assert {:ok, _done, _hooks} = AgentWorkflow.mark_reviewed(approved, ctx.user)
      assert [%{in_column_since: since}] = ctx.scope |> detail!(goal) |> in_group(:done)
      assert_just_entered(since, task)
    end

    test "a move row into the task's column wins over a later stamp for it", ctx do
      goal = app_goal!(ctx.cols["Backlog"])
      task = task_fixture(ctx.cols["Doing"], %{parent_id: goal.id})
      from(h in Kanban.Tasks.TaskHistory, where: h.task_id == ^task.id) |> Repo.delete_all()
      moved_at = :second |> NaiveDateTime.utc_now() |> NaiveDateTime.add(-3600)

      task
      |> Kanban.Tasks.History.create_move_history("Ready", " doing ")
      |> Ecto.Changeset.change(inserted_at: moved_at)
      |> Repo.update!()

      claimed_at = :second |> DateTime.utc_now() |> DateTime.add(-60)
      task |> Ecto.Changeset.change(claimed_at: claimed_at) |> Repo.update!()

      assert [%{in_column_since: since}] = ctx.scope |> detail!(goal) |> in_group(:doing)
      assert since == DateTime.from_naive!(moved_at, "Etc/UTC")
    end

    test "a goal with only archived children lists no task and counts by D124", ctx do
      goal = app_goal!(ctx.cols["Backlog"])
      done = task_fixture(ctx.cols["Done"], %{parent_id: goal.id})
      complete!(done)
      archive!(done)
      archive!(task_fixture(ctx.cols["Ready"], %{parent_id: goal.id}))

      detail = detail!(ctx.scope, goal)

      assert Enum.all?(detail.groups, &(&1.tasks == []))
      assert length(detail.groups) == 5
      assert detail.archived_done == 1
      assert %{total: 1, completed: 1, doing: 0, review: 0, blocked: 0} = detail.goal.counts
    end

    test "a task in an unknown column is listed under backlog", ctx do
      goal = app_goal!(ctx.cols["Backlog"])
      odd = column_fixture(ctx.app_board, %{name: "Parking"})
      task = task_fixture(odd, %{parent_id: goal.id})

      assert [%{task: %{id: id}}] = ctx.scope |> detail!(goal) |> in_group(:backlog)
      assert id == task.id
    end

    test "header counts match the target page", ctx do
      goal = app_goal!(ctx.cols["Backlog"])
      task_fixture(ctx.cols["Doing"], %{parent_id: goal.id})
      done = task_fixture(ctx.cols["Done"], %{parent_id: goal.id})
      complete!(done)
      archived = task_fixture(ctx.cols["Done"], %{parent_id: goal.id})
      complete!(archived)
      archive!(archived)
      archive!(task_fixture(ctx.cols["Ready"], %{parent_id: goal.id}))

      [view] = Kanban.Targets.Progress.goal_detail_views([Repo.preload(goal, :column)])
      detail = detail!(ctx.scope, goal)
      [row] = Goals.list_goals_for_app(ctx.scope).goals

      for counts <- [detail.goal.counts, row.counts] do
        assert {counts.total, counts.completed} == {view.total, view.completed}
      end
    end

    test "goal_rows_for_app/1 builds rows for goals already read, in order (W2763)", ctx do
      target = delivery_target_fixture(ctx.user)
      second = app_goal!(ctx.cols["Doing"])

      first =
        ctx.cols["Backlog"]
        |> app_goal!()
        |> Ecto.Changeset.change(target_id: target.id)
        |> Repo.update!()

      complete!(task_fixture(ctx.cols["Done"], %{parent_id: first.id}))
      task_fixture(ctx.cols["Doing"], %{parent_id: first.id})

      assert Goals.goal_rows_for_app([]) == []

      assert [one, two] = Tasks.goal_rows_for_app([second, first])
      assert {one.goal.id, two.goal.id} == {second.id, first.id}
      assert one.board == %{id: ctx.app_board.id, name: ctx.app_board.name}
      assert {two.counts.total, two.counts.completed} == {2, 1}
      assert two.target.id == target.id
      assert one.target == nil
      assert {one.waiting_on_you, one.hook_failed} == {0, false}
    end
  end
end
