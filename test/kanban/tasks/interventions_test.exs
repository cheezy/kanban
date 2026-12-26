defmodule Kanban.Tasks.InterventionsTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Accounts.Scope
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Targets
  alias Kanban.Tasks
  alias Kanban.Tasks.Interventions
  alias Kanban.Tasks.Task

  describe "can_intervene?/2" do
    setup do
      board_owner = user_fixture()
      board = board_fixture(board_owner)
      column = column_fixture(board)

      %{board_owner: board_owner, board: board, column: column}
    end

    test "returns true for the board owner of the goal's board", %{
      board_owner: board_owner,
      column: column
    } do
      goal = task_fixture(column, %{type: :goal})
      scope = Scope.for_user(board_owner)

      assert Interventions.can_intervene?(scope, goal)
    end

    test "returns true for the goal's delivery-target owner who is a board member",
         %{board_owner: board_owner, board: board, column: column} do
      target_owner = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, target_owner, :read_only, board_owner)
      target = delivery_target_fixture(target_owner)
      goal = task_fixture(column, %{type: :goal, target_id: target.id})
      scope = Scope.for_user(target_owner)

      assert Interventions.can_intervene?(scope, goal)
    end

    test "returns true for a user who is both target owner and board owner", %{
      board_owner: board_owner,
      column: column
    } do
      target = delivery_target_fixture(board_owner)
      goal = task_fixture(column, %{type: :goal, target_id: target.id})
      scope = Scope.for_user(board_owner)

      assert Interventions.can_intervene?(scope, goal)
    end

    test "returns true for the board owner even when the goal has no delivery target",
         %{board_owner: board_owner, column: column} do
      goal = task_fixture(column, %{type: :goal})
      scope = Scope.for_user(board_owner)

      assert goal.target_id == nil
      assert Interventions.can_intervene?(scope, goal)
    end

    test "returns false for a non-owner who can read the board", %{
      board_owner: board_owner,
      board: board,
      column: column
    } do
      reader = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, reader, :read_only, board_owner)
      goal = task_fixture(column, %{type: :goal})
      scope = Scope.for_user(reader)

      refute Interventions.can_intervene?(scope, goal)
    end

    test "returns false when the goal is on a board the target owner cannot access",
         %{board: board, column: column} do
      # target_owner owns the target but is NOT a member of the goal's board.
      target_owner = user_fixture()
      target = delivery_target_fixture(target_owner)
      goal = task_fixture(column, %{type: :goal, target_id: target.id})
      scope = Scope.for_user(target_owner)

      # Sanity: without the board-access guard, target ownership alone would pass.
      assert Targets.owner?(target, target_owner)
      refute Boards.owner?(board, target_owner)

      refute Interventions.can_intervene?(scope, goal)
    end

    test "returns false for a nil scope", %{column: column} do
      goal = task_fixture(column, %{type: :goal})

      refute Interventions.can_intervene?(nil, goal)
    end

    test "returns false for a scope with a nil user", %{column: column} do
      goal = task_fixture(column, %{type: :goal})

      refute Interventions.can_intervene?(%Scope{user: nil}, goal)
    end
  end

  describe "reassign_goal_unstarted/3" do
    setup do
      owner = user_fixture()
      assignee = user_fixture()
      board = ai_optimized_board_fixture(owner)
      {:ok, _} = Boards.add_user_to_board(board, assignee, :modify, owner)
      columns = Columns.list_columns(board)

      cols = Map.new(columns, &{&1.name, &1})
      goal = task_fixture(cols["Ready"], %{type: :goal})

      %{
        owner: owner,
        assignee: assignee,
        board: board,
        cols: cols,
        goal: goal,
        scope: Scope.for_user(owner)
      }
    end

    test "notifies the new assignee once, for the goal (W2203)", ctx do
      %{cols: cols, goal: goal, assignee: assignee, scope: scope} = ctx
      task_fixture(cols["Backlog"], %{parent_id: goal.id})
      task_fixture(cols["Ready"], %{parent_id: goal.id})

      assert {:ok, %{moved: [_, _, _], skipped: []}} =
               Interventions.reassign_goal_unstarted(scope, goal, assignee.id)

      assert [%Kanban.Notifications.Notification{user_id: user_id, task_id: task_id}] =
               task_assigned_rows()

      assert user_id == assignee.id
      assert task_id == goal.id
    end

    test "reassigning to the acting user notifies nobody (W2203)", ctx do
      assert {:ok, _} = Interventions.reassign_goal_unstarted(ctx.scope, ctx.goal, ctx.owner.id)
      assert task_assigned_rows() == []
    end

    test "reassigning to the current assignee notifies nobody (W2203)", ctx do
      goal = ctx.goal |> Ecto.Changeset.change(assigned_to_id: ctx.assignee.id) |> Repo.update!()

      assert {:ok, _} = Interventions.reassign_goal_unstarted(ctx.scope, goal, ctx.assignee.id)
      assert task_assigned_rows() == []
    end

    test "whether the assignee is new is asked of the goal as it is now", ctx do
      ctx.goal |> Ecto.Changeset.change(assigned_to_id: ctx.assignee.id) |> Repo.update!()

      # `ctx.goal` still says nobody.
      assert {:ok, _} =
               Interventions.reassign_goal_unstarted(ctx.scope, ctx.goal, ctx.assignee.id)

      assert task_assigned_rows() == []
    end

    test "on a custom board, a child in the column before Doing counts as not started", ctx do
      board = board_fixture(ctx.owner)
      {:ok, _} = Boards.add_user_to_board(board, ctx.assignee, :modify, ctx.owner)
      todo = column_fixture(board, %{name: "To Do"})
      doing = column_fixture(board, %{name: "Doing"})
      goal = task_fixture(todo, %{type: :goal})
      waiting = task_fixture(todo, %{parent_id: goal.id})
      started = task_fixture(doing, %{parent_id: goal.id, status: :in_progress})

      assert {:ok, %{moved: moved, skipped: []}} =
               Interventions.reassign_goal_unstarted(ctx.scope, goal, ctx.assignee.id)

      assert moved |> Enum.map(& &1.id) |> Enum.sort() == Enum.sort([goal.id, waiting.id])
      assert reload(waiting).assigned_to_id == ctx.assignee.id
      assert reload(started).assigned_to_id == nil
    end

    test "an unauthorized reassignment notifies nobody (W2203)", ctx do
      stranger = Scope.for_user(user_fixture())

      assert {:error, :unauthorized} =
               Interventions.reassign_goal_unstarted(stranger, ctx.goal, ctx.assignee.id)

      assert task_assigned_rows() == []
    end

    test "a reassignment whose write fails and rolls back notifies nobody", ctx do
      %{cols: cols, goal: goal, assignee: assignee, scope: scope} = ctx
      # An on-board assignee who WOULD be notified on success; a child whose
      # stored title fails validate_required makes the transaction roll back.
      child = task_fixture(cols["Backlog"], %{parent_id: goal.id})
      {1, _} = from(t in Task, where: t.id == ^child.id) |> Repo.update_all(set: [title: ""])

      assert {:error, %Ecto.Changeset{}} =
               Interventions.reassign_goal_unstarted(scope, goal, assignee.id)

      assert reload(goal).assigned_to_id == nil
      assert task_assigned_rows() == []
    end

    test "reassigns the goal and every Backlog/Ready open child", ctx do
      %{cols: cols, goal: goal, assignee: assignee, scope: scope} = ctx
      backlog_child = task_fixture(cols["Backlog"], %{parent_id: goal.id})
      ready_child = task_fixture(cols["Ready"], %{parent_id: goal.id})

      assert {:ok, %{moved: moved, skipped: []}} =
               Interventions.reassign_goal_unstarted(scope, goal, assignee.id)

      moved_ids = Enum.map(moved, & &1.id)
      assert goal.id in moved_ids
      assert backlog_child.id in moved_ids
      assert ready_child.id in moved_ids

      for task <- moved, do: assert(task.assigned_to_id == assignee.id)
      assert reload(goal).assigned_to_id == assignee.id
      assert reload(backlog_child).assigned_to_id == assignee.id
      assert reload(ready_child).assigned_to_id == assignee.id
    end

    test "never touches Doing, Review, or Done children", ctx do
      %{cols: cols, goal: goal, assignee: assignee, scope: scope} = ctx
      doing = task_fixture(cols["Doing"], %{parent_id: goal.id, status: :in_progress})
      review = task_fixture(cols["Review"], %{parent_id: goal.id, status: :in_progress})

      done =
        task_fixture(cols["Done"], %{
          parent_id: goal.id,
          status: :completed,
          completed_at: DateTime.utc_now()
        })

      assert {:ok, %{moved: moved, skipped: skipped}} =
               Interventions.reassign_goal_unstarted(scope, goal, assignee.id)

      untouched = [doing.id, review.id, done.id]
      refute Enum.any?(moved, &(&1.id in untouched))
      refute Enum.any?(skipped, &(&1.id in untouched))

      assert reload(doing).assigned_to_id == nil
      assert reload(review).assigned_to_id == nil
      assert reload(done).assigned_to_id == nil
    end

    test "skips a Backlog/Ready child claimed after the goal was inspected", ctx do
      %{cols: cols, goal: goal, assignee: assignee, scope: scope} = ctx
      open_child = task_fixture(cols["Ready"], %{parent_id: goal.id})
      claimed_child = task_fixture(cols["Backlog"], %{parent_id: goal.id})

      # Simulate a concurrent agent claim landing between inspection and write.
      now = DateTime.utc_now()
      claim_expires = DateTime.add(now, 3600, :second)

      {1, _} =
        from(t in Task, where: t.id == ^claimed_child.id)
        |> Repo.update_all(set: [status: :in_progress, claim_expires_at: claim_expires])

      assert {:ok, %{moved: moved, skipped: skipped}} =
               Interventions.reassign_goal_unstarted(scope, goal, assignee.id)

      assert Enum.any?(moved, &(&1.id == open_child.id))
      refute Enum.any?(moved, &(&1.id == claimed_child.id))
      assert Enum.map(skipped, & &1.id) == [claimed_child.id]

      assert reload(open_child).assigned_to_id == assignee.id
      assert reload(claimed_child).assigned_to_id == nil
    end

    test "records assignment history for the goal and each moved child", ctx do
      %{cols: cols, goal: goal, assignee: assignee, scope: scope} = ctx
      child = task_fixture(cols["Backlog"], %{parent_id: goal.id})

      assert {:ok, _} = Interventions.reassign_goal_unstarted(scope, goal, assignee.id)

      assert assignment_to(goal.id) == [assignee.id]
      assert assignment_to(child.id) == [assignee.id]
    end

    test "records no assignment history for a task whose assignee does not change", ctx do
      %{cols: cols, goal: goal, assignee: assignee, scope: scope} = ctx
      unassigned = task_fixture(cols["Backlog"], %{parent_id: goal.id})
      already = task_fixture(cols["Backlog"], %{parent_id: goal.id})
      {:ok, _} = Tasks.update_task(already, %{assigned_to_id: assignee.id})

      # Unassigning children that are already unassigned writes nothing.
      assert {:ok, _} = Interventions.reassign_goal_unstarted(scope, goal, nil)
      assert assignment_to(goal.id) == []
      assert assignment_to(unassigned.id) == []
      # History is newest first, so the unassignment precedes the earlier assignment.
      assert assignment_to(already.id) == [nil, assignee.id]

      # Assigning only records the tasks that change.
      assert {:ok, _} = Interventions.reassign_goal_unstarted(scope, reload(goal), assignee.id)
      assert assignment_to(goal.id) == [assignee.id]
      assert assignment_to(unassigned.id) == [assignee.id]
    end

    test "returns {:ok, %{moved: ..., skipped: ...}} with only the goal when there are no children",
         ctx do
      %{goal: goal, assignee: assignee, scope: scope} = ctx

      assert {:ok, %{moved: [moved_goal], skipped: []}} =
               Interventions.reassign_goal_unstarted(scope, goal, assignee.id)

      assert moved_goal.id == goal.id
      assert moved_goal.assigned_to_id == assignee.id
    end

    test "unassigns when new_assigned_to_id is nil", ctx do
      %{cols: cols, goal: goal, assignee: assignee, scope: scope} = ctx
      child = task_fixture(cols["Backlog"], %{parent_id: goal.id})
      {:ok, _} = Interventions.reassign_goal_unstarted(scope, goal, assignee.id)

      assert {:ok, %{moved: moved}} =
               Interventions.reassign_goal_unstarted(scope, reload(goal), nil)

      for task <- moved, do: assert(task.assigned_to_id == nil)
      assert reload(child).assigned_to_id == nil
    end

    test "rejects a nonexistent assignee and reassigns nothing", ctx do
      %{cols: cols, goal: goal, scope: scope} = ctx
      child = task_fixture(cols["Backlog"], %{parent_id: goal.id})

      assert {:error, :assignee_not_on_board} =
               Interventions.reassign_goal_unstarted(scope, goal, -1)

      assert reload(goal).assigned_to_id == nil
      assert reload(child).assigned_to_id == nil
      assert assignment_to(goal.id) == []
    end

    test "rejects a real user who is not a member of the goal's board", ctx do
      %{cols: cols, goal: goal, scope: scope} = ctx
      off_board = user_fixture()
      child = task_fixture(cols["Backlog"], %{parent_id: goal.id})

      assert {:error, :assignee_not_on_board} =
               Interventions.reassign_goal_unstarted(scope, goal, off_board.id)

      assert reload(goal).assigned_to_id == nil
      assert reload(child).assigned_to_id == nil
      assert assignment_to(goal.id) == []
    end

    test "returns {:error, :unauthorized} for a scope that cannot intervene", ctx do
      %{goal: goal, assignee: assignee, cols: cols} = ctx
      stranger_scope = Scope.for_user(user_fixture())
      child = task_fixture(cols["Backlog"], %{parent_id: goal.id})

      assert {:error, :unauthorized} =
               Interventions.reassign_goal_unstarted(stranger_scope, goal, assignee.id)

      assert reload(goal).assigned_to_id == nil
      assert reload(child).assigned_to_id == nil
    end
  end

  describe "reprioritize_goal_unstarted/3" do
    setup do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)
      columns = Columns.list_columns(board)

      cols = Map.new(columns, &{&1.name, &1})
      goal = task_fixture(cols["Ready"], %{type: :goal, priority: :medium})

      %{owner: owner, board: board, cols: cols, goal: goal, scope: Scope.for_user(owner)}
    end

    test "sets the goal and every Backlog/Ready open child to the new priority", ctx do
      %{cols: cols, goal: goal, scope: scope} = ctx
      backlog_child = task_fixture(cols["Backlog"], %{parent_id: goal.id, priority: :low})
      ready_child = task_fixture(cols["Ready"], %{parent_id: goal.id, priority: :medium})

      assert {:ok, %{moved: moved, skipped: []}} =
               Interventions.reprioritize_goal_unstarted(scope, goal, :critical)

      for task <- moved, do: assert(task.priority == :critical)
      assert reload(goal).priority == :critical
      assert reload(backlog_child).priority == :critical
      assert reload(ready_child).priority == :critical
    end

    test "leaves Doing, Review, and Done children unchanged", ctx do
      %{cols: cols, goal: goal, scope: scope} = ctx

      doing =
        task_fixture(cols["Doing"], %{parent_id: goal.id, status: :in_progress, priority: :low})

      review =
        task_fixture(cols["Review"], %{parent_id: goal.id, status: :in_progress, priority: :low})

      done =
        task_fixture(cols["Done"], %{
          parent_id: goal.id,
          status: :completed,
          completed_at: DateTime.utc_now(),
          priority: :low
        })

      assert {:ok, _} = Interventions.reprioritize_goal_unstarted(scope, goal, :high)

      assert reload(doing).priority == :low
      assert reload(review).priority == :low
      assert reload(done).priority == :low
    end

    test "skips a Backlog/Ready child that has been claimed", ctx do
      %{cols: cols, goal: goal, scope: scope} = ctx
      open_child = task_fixture(cols["Ready"], %{parent_id: goal.id, priority: :low})
      claimed_child = task_fixture(cols["Backlog"], %{parent_id: goal.id, priority: :low})

      {1, _} =
        from(t in Task, where: t.id == ^claimed_child.id)
        |> Repo.update_all(set: [status: :in_progress])

      assert {:ok, %{moved: moved, skipped: skipped}} =
               Interventions.reprioritize_goal_unstarted(scope, goal, :high)

      assert Enum.any?(moved, &(&1.id == open_child.id))
      assert Enum.map(skipped, & &1.id) == [claimed_child.id]
      assert reload(open_child).priority == :high
      assert reload(claimed_child).priority == :low
    end

    test "records no priority history for a task already at the new priority", ctx do
      %{cols: cols, goal: goal, scope: scope} = ctx
      same = task_fixture(cols["Backlog"], %{parent_id: goal.id, priority: :high})
      changed = task_fixture(cols["Backlog"], %{parent_id: goal.id, priority: :low})

      assert {:ok, _} = Interventions.reprioritize_goal_unstarted(scope, goal, :high)

      assert priority_changes_to(same.id) == []
      assert priority_changes_to(changed.id) == ["high"]
    end

    test "records priority-change history for the goal and each moved child", ctx do
      %{cols: cols, goal: goal, scope: scope} = ctx
      child = task_fixture(cols["Backlog"], %{parent_id: goal.id, priority: :medium})

      assert {:ok, _} = Interventions.reprioritize_goal_unstarted(scope, goal, :high)

      assert priority_changes_to(goal.id) == ["high"]
      assert priority_changes_to(child.id) == ["high"]
    end

    test "returns {:ok, %{moved: ..., skipped: ...}} with only the goal when there are no children",
         ctx do
      %{goal: goal, scope: scope} = ctx

      assert {:ok, %{moved: [moved_goal], skipped: []}} =
               Interventions.reprioritize_goal_unstarted(scope, goal, :high)

      assert moved_goal.id == goal.id
      assert moved_goal.priority == :high
    end

    test "accepts an allowed priority passed as a string", ctx do
      %{cols: cols, goal: goal, scope: scope} = ctx
      child = task_fixture(cols["Backlog"], %{parent_id: goal.id, priority: :medium})

      assert {:ok, _} = Interventions.reprioritize_goal_unstarted(scope, goal, "critical")

      assert reload(goal).priority == :critical
      assert reload(child).priority == :critical
    end

    test "reprioritizing to the current priority is a no-op that still succeeds", ctx do
      %{cols: cols, goal: goal, scope: scope} = ctx
      child = task_fixture(cols["Backlog"], %{parent_id: goal.id, priority: :medium})

      assert {:ok, %{moved: moved, skipped: []}} =
               Interventions.reprioritize_goal_unstarted(scope, goal, :medium)

      for task <- moved, do: assert(task.priority == :medium)
      assert reload(goal).priority == :medium
      assert reload(child).priority == :medium
      # Nothing changed, so no "medium to medium" history row is written.
      assert priority_changes_to(goal.id) == []
      assert priority_changes_to(child.id) == []
    end

    test "lowering to low succeeds", ctx do
      %{cols: cols, goal: goal, scope: scope} = ctx
      child = task_fixture(cols["Backlog"], %{parent_id: goal.id, priority: :high})

      assert {:ok, _} = Interventions.reprioritize_goal_unstarted(scope, goal, :low)

      assert reload(goal).priority == :low
      assert reload(child).priority == :low
    end

    test "rejects an invalid priority atom and mutates nothing", ctx do
      %{cols: cols, goal: goal, scope: scope} = ctx
      child = task_fixture(cols["Backlog"], %{parent_id: goal.id, priority: :medium})

      assert {:error, :invalid_priority} =
               Interventions.reprioritize_goal_unstarted(scope, goal, :urgent)

      assert reload(goal).priority == :medium
      assert reload(child).priority == :medium
      assert priority_changes_to(goal.id) == []
    end

    test "rejects an invalid priority string and mutates nothing", ctx do
      %{cols: cols, goal: goal, scope: scope} = ctx
      child = task_fixture(cols["Backlog"], %{parent_id: goal.id, priority: :medium})

      assert {:error, :invalid_priority} =
               Interventions.reprioritize_goal_unstarted(scope, goal, "urgent")

      assert reload(goal).priority == :medium
      assert reload(child).priority == :medium
    end

    test "returns {:error, :unauthorized} for a scope that cannot intervene", ctx do
      %{goal: goal, cols: cols} = ctx
      stranger_scope = Scope.for_user(user_fixture())
      child = task_fixture(cols["Backlog"], %{parent_id: goal.id, priority: :medium})

      assert {:error, :unauthorized} =
               Interventions.reprioritize_goal_unstarted(stranger_scope, goal, :high)

      assert reload(goal).priority == :medium
      assert reload(child).priority == :medium
    end
  end

  describe "reassign_preview/2" do
    setup do
      owner = user_fixture()
      member = user_fixture()
      board = ai_optimized_board_fixture(owner)
      {:ok, _} = Boards.add_user_to_board(board, member, :modify, owner)
      cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
      goal = task_fixture(cols["Ready"], %{type: :goal})

      %{
        owner: owner,
        member: member,
        board: board,
        cols: cols,
        goal: goal,
        scope: Scope.for_user(owner)
      }
    end

    test "returns only the not-started, unclaimed children", %{
      cols: cols,
      goal: goal,
      scope: scope
    } do
      backlog = task_fixture(cols["Backlog"], %{parent_id: goal.id})
      ready = task_fixture(cols["Ready"], %{parent_id: goal.id})
      _doing = task_fixture(cols["Doing"], %{parent_id: goal.id, status: :in_progress})

      claimed = task_fixture(cols["Backlog"], %{parent_id: goal.id})

      {1, _} =
        from(t in Task, where: t.id == ^claimed.id)
        |> Repo.update_all(set: [status: :in_progress])

      assert {:ok, %{children: children}} = Interventions.reassign_preview(scope, goal)

      child_ids = children |> Enum.map(& &1.id) |> Enum.sort()
      assert child_ids == Enum.sort([backlog.id, ready.id])
    end

    test "leaves read-only members out of the candidates", %{
      owner: owner,
      board: board,
      goal: goal,
      scope: scope
    } do
      reader = user_fixture()
      {:ok, _} = Boards.add_user_to_board(board, reader, :read_only, owner)

      assert {:ok, %{members: members}} = Interventions.reassign_preview(scope, goal)
      refute reader.id in Enum.map(members, & &1.user.id)
    end

    test "preloads the goal's board and lists its members", %{
      owner: owner,
      member: member,
      board: board,
      goal: goal,
      scope: scope
    } do
      assert {:ok, %{goal: preloaded, members: members}} =
               Interventions.reassign_preview(scope, goal)

      assert preloaded.column.board.id == board.id
      member_ids = Enum.map(members, & &1.user.id)
      assert owner.id in member_ids
      assert member.id in member_ids
    end

    test "returns an empty child list for a goal with no not-started children", %{
      cols: cols,
      goal: goal,
      scope: scope
    } do
      _doing = task_fixture(cols["Doing"], %{parent_id: goal.id, status: :in_progress})

      assert {:ok, %{children: []}} = Interventions.reassign_preview(scope, goal)
    end

    test "returns {:error, :unauthorized} for a scope that cannot intervene", %{goal: goal} do
      stranger_scope = Scope.for_user(user_fixture())

      assert {:error, :unauthorized} = Interventions.reassign_preview(stranger_scope, goal)
    end
  end

  describe "reprioritize_preview/2" do
    setup do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)
      cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
      goal = task_fixture(cols["Ready"], %{type: :goal})

      %{cols: cols, goal: goal, scope: Scope.for_user(owner)}
    end

    test "returns only the not-started, unclaimed children", %{
      cols: cols,
      goal: goal,
      scope: scope
    } do
      backlog = task_fixture(cols["Backlog"], %{parent_id: goal.id})
      ready = task_fixture(cols["Ready"], %{parent_id: goal.id})
      _doing = task_fixture(cols["Doing"], %{parent_id: goal.id, status: :in_progress})

      claimed = task_fixture(cols["Backlog"], %{parent_id: goal.id})

      {1, _} =
        from(t in Task, where: t.id == ^claimed.id)
        |> Repo.update_all(set: [status: :in_progress])

      assert {:ok, %{children: children}} = Interventions.reprioritize_preview(scope, goal)

      child_ids = children |> Enum.map(& &1.id) |> Enum.sort()
      assert child_ids == Enum.sort([backlog.id, ready.id])
    end

    test "preloads the goal's board but omits the member list", %{goal: goal, scope: scope} do
      assert {:ok, preview} = Interventions.reprioritize_preview(scope, goal)

      assert preview.goal.column.board
      refute Map.has_key?(preview, :members)
    end

    test "returns an empty child list for a goal with no not-started children", %{
      cols: cols,
      goal: goal,
      scope: scope
    } do
      _doing = task_fixture(cols["Doing"], %{parent_id: goal.id, status: :in_progress})

      assert {:ok, %{children: []}} = Interventions.reprioritize_preview(scope, goal)
    end

    test "returns {:error, :unauthorized} for a scope that cannot intervene", %{goal: goal} do
      stranger_scope = Scope.for_user(user_fixture())

      assert {:error, :unauthorized} = Interventions.reprioritize_preview(stranger_scope, goal)
    end
  end

  describe "undo_reassignment/3" do
    setup do
      owner = user_fixture()
      assignee = user_fixture()
      original = user_fixture()
      board = ai_optimized_board_fixture(owner)
      {:ok, _} = Boards.add_user_to_board(board, assignee, :modify, owner)
      {:ok, _} = Boards.add_user_to_board(board, original, :modify, owner)
      cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
      goal = task_fixture(cols["Ready"], %{type: :goal})

      %{
        owner: owner,
        assignee: assignee,
        original: original,
        cols: cols,
        goal: goal,
        scope: Scope.for_user(owner)
      }
    end

    test "restores each task to its own prior owner", ctx do
      %{cols: cols, goal: goal, original: original, scope: scope} = ctx
      # Heterogeneous priors: goal unassigned, child owned by `original`.
      child = task_fixture(cols["Backlog"], %{parent_id: goal.id, assigned_to_id: original.id})

      restorations = [
        %{id: goal.id, prior: nil},
        %{id: child.id, prior: original.id}
      ]

      assert {:ok, %{moved: moved, skipped: []}} =
               Interventions.undo_reassignment(scope, reload(goal), restorations)

      assert length(moved) == 2
      assert reload(goal).assigned_to_id == nil
      assert reload(child).assigned_to_id == original.id
    end

    test "leaves a task unassigned when its prior owner may no longer be assigned", ctx do
      %{cols: cols, goal: goal, assignee: assignee, original: original, scope: scope} = ctx
      {:ok, board} = Boards.get_board(cols["Ready"].board_id, ctx.owner)

      lost =
        for change <- [:removed, :read_only, :disabled] do
          user = user_fixture()
          {:ok, _} = Boards.add_user_to_board(board, user, :modify, ctx.owner)
          child = task_fixture(cols["Ready"], %{parent_id: goal.id, assigned_to_id: assignee.id})
          {change, user, child}
        end

      kept = task_fixture(cols["Ready"], %{parent_id: goal.id, assigned_to_id: assignee.id})
      for {change, user, _child} <- lost, do: lose_access(change, board, user, ctx.owner)

      restorations = [
        %{id: goal.id, prior: nil},
        %{id: kept.id, prior: original.id}
        | for({_change, user, child} <- lost, do: %{id: child.id, prior: user.id})
      ]

      assert {:ok, %{moved: moved, skipped: []}} =
               Interventions.undo_reassignment(scope, reload(goal), restorations)

      assert length(moved) == 5
      assert reload(kept).assigned_to_id == original.id

      for {change, _user, child} <- lost,
          do: assert({change, reload(child).assigned_to_id} == {change, nil})
    end

    test "checks the prior owner once the tasks are locked", ctx do
      %{cols: cols, goal: goal, original: original, scope: scope} = ctx
      child = task_fixture(cols["Ready"], %{parent_id: goal.id})
      goal = reload(goal)
      attach_telemetry([:kanban, :repo, :query])

      restorations = [%{id: goal.id, prior: nil}, %{id: child.id, prior: original.id}]
      assert {:ok, _result} = Interventions.undo_reassignment(scope, goal, restorations)

      after_lock = Enum.drop_while(queries(), &(not (&1 =~ "FOR UPDATE")))
      assert Enum.any?(after_lock, &(&1 =~ ~s(SELECT TRUE FROM "users")))
    end

    defp queries do
      receive do
        {:telemetry_event, _event, _measurements, %{query: query}} -> [query | queries()]
      after
        0 -> []
      end
    end

    defp lose_access(:removed, board, user, owner),
      do: {:ok, _} = Boards.remove_user_from_board(board, user, owner)

    defp lose_access(:read_only, board, user, owner),
      do: {:ok, _} = Boards.update_user_access(board, user, :read_only, owner)

    defp lose_access(:disabled, _board, user, _owner) do
      user |> Ecto.Changeset.change(disabled_at: DateTime.utc_now(:second)) |> Repo.update!()
    end

    test "touches only the ids in the restoration set", ctx do
      %{cols: cols, goal: goal, original: original, scope: scope} = ctx

      moved_child =
        task_fixture(cols["Backlog"], %{parent_id: goal.id, assigned_to_id: original.id})

      # A sibling not-started child that was never part of the moved set.
      bystander = task_fixture(cols["Ready"], %{parent_id: goal.id, assigned_to_id: original.id})

      restorations = [%{id: goal.id, prior: nil}, %{id: moved_child.id, prior: nil}]

      assert {:ok, _} = Interventions.undo_reassignment(scope, reload(goal), restorations)

      assert reload(moved_child).assigned_to_id == nil
      # The bystander keeps its owner — undo never widened to the goal's set.
      assert reload(bystander).assigned_to_id == original.id
    end

    test "skips a moved child claimed since and surfaces it, restoring the rest", ctx do
      %{cols: cols, goal: goal, original: original, scope: scope} = ctx

      open_child =
        task_fixture(cols["Backlog"], %{parent_id: goal.id, assigned_to_id: original.id})

      claimed_child =
        task_fixture(cols["Ready"], %{
          parent_id: goal.id,
          assigned_to_id: original.id,
          status: :in_progress
        })

      restorations = [
        %{id: goal.id, prior: nil},
        %{id: open_child.id, prior: nil},
        %{id: claimed_child.id, prior: nil}
      ]

      assert {:ok, %{moved: moved, skipped: skipped}} =
               Interventions.undo_reassignment(scope, reload(goal), restorations)

      moved_ids = Enum.map(moved, & &1.id)
      assert open_child.id in moved_ids
      refute claimed_child.id in moved_ids
      assert Enum.map(skipped, & &1.id) == [claimed_child.id]

      assert reload(open_child).assigned_to_id == nil
      # The claimed child is left as-is (still owned by `original`).
      assert reload(claimed_child).assigned_to_id == original.id
    end

    test "returns {:error, :unauthorized} for a scope that cannot intervene", ctx do
      %{goal: goal} = ctx
      stranger = Scope.for_user(user_fixture())

      assert {:error, :unauthorized} =
               Interventions.undo_reassignment(stranger, reload(goal), [
                 %{id: goal.id, prior: nil}
               ])
    end
  end

  describe "undo_reprioritization/3" do
    setup do
      owner = user_fixture()
      board = ai_optimized_board_fixture(owner)
      cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
      goal = task_fixture(cols["Ready"], %{type: :goal, priority: :medium})

      %{cols: cols, goal: goal, scope: Scope.for_user(owner)}
    end

    test "restores each task to its own prior priority", ctx do
      %{cols: cols, goal: goal, scope: scope} = ctx
      # Both currently :critical (as if a reprioritize had just run); restore to
      # distinct priors per task.
      child =
        task_fixture(cols["Backlog"], %{parent_id: goal.id, priority: :critical})

      {1, _} =
        from(t in Task, where: t.id == ^goal.id)
        |> Repo.update_all(set: [priority: :critical])

      restorations = [%{id: goal.id, prior: :medium}, %{id: child.id, prior: :low}]

      assert {:ok, %{moved: moved}} =
               Interventions.undo_reprioritization(scope, reload(goal), restorations)

      assert length(moved) == 2
      assert reload(goal).priority == :medium
      assert reload(child).priority == :low
    end
  end

  describe "goal intervention telemetry" do
    setup do
      owner = user_fixture()
      assignee = user_fixture()
      board = ai_optimized_board_fixture(owner)
      {:ok, _} = Boards.add_user_to_board(board, assignee, :modify, owner)
      cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
      goal = task_fixture(cols["Ready"], %{type: :goal})
      child = task_fixture(cols["Backlog"], %{parent_id: goal.id})
      task_fixture(cols["Ready"], %{parent_id: goal.id, status: :in_progress})

      %{
        owner: owner,
        assignee: assignee,
        board: board,
        goal: goal,
        child: child,
        scope: Scope.for_user(owner)
      }
    end

    test "reassigning and undoing it emit reassigned and reassignment_undone", ctx do
      %{goal: goal, child: child, scope: scope, owner: owner, board: board} = ctx

      attach_telemetry([
        [:kanban, :goal, :reassigned],
        [:kanban, :goal, :reassignment_undone]
      ])

      assert {:ok, _} = Interventions.reassign_goal_unstarted(scope, goal, ctx.assignee.id)

      assert_receive {:telemetry_event, [:kanban, :goal, :reassigned], measurements, metadata}
      assert measurements == %{count: 1, moved_count: 1, skipped_count: 1}

      assert metadata == %{
               goal_id: goal.id,
               board_id: board.id,
               actor_user_id: owner.id,
               assigned_to_id: ctx.assignee.id
             }

      restorations = [%{id: goal.id, prior: nil}, %{id: child.id, prior: nil}]
      assert {:ok, _} = Interventions.undo_reassignment(scope, reload(goal), restorations)

      assert_receive {:telemetry_event, [:kanban, :goal, :reassignment_undone],
                      %{count: 1, moved_count: 1, skipped_count: 0}, metadata}

      assert metadata == %{goal_id: goal.id, board_id: board.id, actor_user_id: owner.id}
    end

    test "reprioritizing and undoing it emit reprioritized and reprioritization_undone", ctx do
      %{goal: goal, child: child, scope: scope, owner: owner, board: board} = ctx

      attach_telemetry([
        [:kanban, :goal, :reprioritized],
        [:kanban, :goal, :reprioritization_undone]
      ])

      assert {:ok, _} = Interventions.reprioritize_goal_unstarted(scope, goal, "critical")

      assert_receive {:telemetry_event, [:kanban, :goal, :reprioritized],
                      %{count: 1, moved_count: 1, skipped_count: 1}, metadata}

      assert metadata == %{
               goal_id: goal.id,
               board_id: board.id,
               actor_user_id: owner.id,
               priority: :critical
             }

      restorations = [
        %{id: goal.id, prior: goal.priority},
        %{id: child.id, prior: child.priority}
      ]

      assert {:ok, _} = Interventions.undo_reprioritization(scope, reload(goal), restorations)

      assert_receive {:telemetry_event, [:kanban, :goal, :reprioritization_undone],
                      %{count: 1, moved_count: 1, skipped_count: 0}, metadata}

      assert metadata == %{goal_id: goal.id, board_id: board.id, actor_user_id: owner.id}
    end

    test "a refused or invalid intervention emits nothing", ctx do
      %{goal: goal, scope: scope} = ctx
      outsider = Scope.for_user(user_fixture())

      attach_telemetry([
        [:kanban, :goal, :reassigned],
        [:kanban, :goal, :reprioritized],
        [:kanban, :goal, :reassignment_undone],
        [:kanban, :goal, :reprioritization_undone]
      ])

      assert {:error, :unauthorized} =
               Interventions.reassign_goal_unstarted(outsider, goal, ctx.assignee.id)

      assert {:error, :assignee_not_on_board} =
               Interventions.reassign_goal_unstarted(scope, goal, user_fixture().id)

      assert {:error, :invalid_priority} =
               Interventions.reprioritize_goal_unstarted(scope, goal, "urgent")

      assert {:error, :unauthorized} =
               Interventions.undo_reassignment(outsider, goal, [%{id: goal.id, prior: nil}])

      refute_receive {:telemetry_event, _event, _measurements, _metadata}
    end
  end

  defp reload(%Task{id: id}), do: Repo.get!(Task, id)

  defp assignment_to(task_id) do
    task_id
    |> Tasks.get_task_with_history!()
    |> Map.fetch!(:task_histories)
    |> Enum.filter(&(&1.type == :assignment))
    |> Enum.map(& &1.to_user_id)
  end

  defp priority_changes_to(task_id) do
    task_id
    |> Tasks.get_task_with_history!()
    |> Map.fetch!(:task_histories)
    |> Enum.filter(&(&1.type == :priority_change))
    |> Enum.map(& &1.to_priority)
  end

  defp task_assigned_rows do
    Kanban.Notifications.Notification
    |> where(event_type: :task_assigned)
    |> Repo.all()
  end
end
