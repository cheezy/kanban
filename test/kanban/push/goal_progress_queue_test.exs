defmodule Kanban.Push.GoalProgressQueueTest do
  @moduledoc """
  Every way a goal's tasks can change queues its progress, once, and only for a
  goal somebody follows. What is then sent is in
  `Kanban.Push.GoalProgressWorkerTest`.
  """
  # async: false - counts the queries of this process and breaks the query
  # that queues, in handlers every process shares.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.DevicesFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Archives
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Push.GoalProgress
  alias Kanban.Push.GoalProgressFollower
  alias Kanban.Push.GoalProgressQueue
  alias Kanban.Push.GoalProgressWorker
  alias Kanban.Reviews
  alias Kanban.Tasks
  alias Kanban.Tasks.Task

  # Two goals of one board, each followed on the owner's iPhone. `task` belongs
  # to `goal` and `kept` keeps the goal open when `task` is finished or deleted.
  setup do
    owner = user_fixture()
    scope = Scope.for_user(owner)
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    goal = task_fixture(cols["Ready"], %{type: :goal})
    other = task_fixture(cols["Ready"], %{type: :goal})
    task = task_fixture(cols["Ready"], %{parent_id: goal.id})
    kept = task_fixture(cols["Ready"], %{parent_id: goal.id})
    task_fixture(cols["Ready"], %{parent_id: other.id})
    phone = device_fixture(scope)

    follows =
      for followed <- [goal, other], do: follow!(scope, phone, followed)

    Repo.delete_all(Oban.Job)

    %{
      owner: owner,
      scope: scope,
      board: board,
      cols: cols,
      goal: goal,
      other: other,
      task: task,
      kept: kept,
      phone: phone,
      follows: follows
    }
  end

  # -- helpers -------------------------------------------------------------------

  defp follow!(scope, phone, goal) do
    params = %{"activity_token" => "live-#{goal.id}", "environment" => "production"}
    {:ok, follower} = GoalProgress.follow(scope, phone, goal.id, params)
    follower
  end

  defp jobs, do: all_enqueued(worker: GoalProgressWorker)

  # The goals that `fun` queued, and the follows their jobs gave a turn or an end.
  defp queued_by(fun) do
    Repo.delete_all(Oban.Job)
    fun.()
    goal_ids = jobs() |> Enum.map(& &1.args["goal_id"]) |> Enum.uniq() |> Enum.sort()
    Oban.drain_queue(queue: :push)
    {goal_ids, jobs() |> Enum.map(& &1.args) |> Enum.sort()}
  end

  # What `queued_by/1` returns when only the first follow gets one turn.
  defp one_turn(ctx), do: {[ctx.goal.id], [%{"follower_id" => hd(ctx.follows).id}]}

  # The same for the second follow.
  defp other_turn(ctx),
    do: {[ctx.other.id], [%{"follower_id" => List.last(ctx.follows).id}]}

  defp claim!(ctx, task) do
    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], ctx.owner, ctx.board.id, task.identifier, "Agent")

    claimed
  end

  defp complete!(ctx, task) do
    {:ok, completed, _hooks} =
      Tasks.complete_task(
        task,
        ctx.owner,
        %{
          "completion_summary" => "Did the work",
          "actual_complexity" => "small",
          "actual_files_changed" => "lib/foo.ex",
          "time_spent_minutes" => 5
        },
        "Agent"
      )

    completed
  end

  defp in_review!(ctx) do
    {:ok, task} = Tasks.move_task(ctx.task, ctx.cols["Review"], 0)

    {:ok, task} =
      Tasks.update_task(task, %{
        needs_review: true,
        completed_by_agent: "Agent",
        completed_by_id: ctx.owner.id
      })

    task
  end

  # Runs `fun`, passing the text of each query it makes to `on_query`.
  defp watch_queries(on_query, fun) do
    test_pid = self()
    handler_id = "goal-progress-queue-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, %{query: query}, _config ->
        if self() == test_pid, do: on_query.(query)
      end,
      nil
    )

    try do
      fun.()
    after
      :telemetry.detach(handler_id)
    end
  end

  # How often `fun` looks for the followed goals.
  defp lookups(fun) do
    ref = :counters.new(1, [])

    watch_queries(
      fn query ->
        if query =~ ~s(FROM "goal_progress_followers") and query =~ "DISTINCT",
          do: :counters.add(ref, 1, 1)
      end,
      fun
    )

    :counters.get(ref, 1)
  end

  # -- the agent workflow ----------------------------------------------------------

  describe "a task in the agent workflow" do
    test "claiming, completing, reviewing, releasing, deleting and bulk-moving a child each queue one job",
         ctx do
      claim = queued_by(fn -> claim!(ctx, ctx.task) end)
      Repo.update_all(GoalProgressFollower, set: [message_due_at: nil])
      task = reload(ctx.task)
      release = queued_by(fn -> Tasks.unclaim_task(task, ctx.owner, "why") end)
      Repo.update_all(GoalProgressFollower, set: [message_due_at: nil])
      claimed = claim!(ctx, ctx.task)
      complete = queued_by(fn -> complete!(ctx, claimed) end)
      Repo.update_all(GoalProgressFollower, set: [message_due_at: nil])

      bulk =
        queued_by(fn ->
          Tasks.bulk_move_tasks(ctx.scope, ctx.board, [ctx.kept.id], ctx.cols["Doing"].id)
        end)

      Repo.update_all(GoalProgressFollower, set: [message_due_at: nil])
      review = in_review!(%{ctx | task: reload(ctx.kept)})
      approve = queued_by(fn -> Reviews.approve_review(ctx.scope, review) end)
      Repo.update_all(GoalProgressFollower, set: [message_due_at: nil])
      kept = reload(ctx.kept)
      delete = queued_by(fn -> Tasks.delete_task(kept, ctx.owner) end)

      assert claim == one_turn(ctx)
      assert release == one_turn(ctx)
      assert complete == one_turn(ctx)
      assert bulk == one_turn(ctx)
      assert approve == one_turn(ctx)
      assert delete == one_turn(ctx)
    end

    test "claiming a task", ctx do
      assert queued_by(fn -> claim!(ctx, ctx.task) end) == one_turn(ctx)
    end

    test "claiming a task whose claim expired", ctx do
      expired_at = :second |> DateTime.utc_now() |> DateTime.add(-60)

      ctx.task
      |> change(status: :in_progress, claimed_at: expired_at, claim_expires_at: expired_at)
      |> Repo.update!()

      assert queued_by(fn -> claim!(ctx, ctx.task) end) == one_turn(ctx)
    end

    test "unclaiming a task", ctx do
      claimed = claim!(ctx, ctx.task)

      assert queued_by(fn -> {:ok, _} = Tasks.unclaim_task(claimed, ctx.owner, "why") end) ==
               one_turn(ctx)
    end

    test "completing a task that needs no review", ctx do
      claimed = claim!(ctx, ctx.task)
      assert queued_by(fn -> complete!(ctx, claimed) end) == one_turn(ctx)
    end

    test "completing a task that needs a review", ctx do
      {:ok, task} = Tasks.update_task(ctx.task, %{needs_review: true})
      claimed = claim!(ctx, task)

      assert queued_by(fn -> complete!(ctx, claimed) end) == one_turn(ctx)
      assert reload(ctx.task).column_id == ctx.cols["Review"].id
    end

    test "approving a review", ctx do
      task = in_review!(ctx)

      assert queued_by(fn -> {:ok, _} = Reviews.approve_review(ctx.scope, task) end) ==
               one_turn(ctx)
    end

    test "sending a task back after a review", ctx do
      {:ok, reviewed} =
        Reviews.request_changes_review(ctx.scope, in_review!(ctx), review_notes: "Fix it")

      assert queued_by(fn -> {:ok, _} = Tasks.mark_reviewed(reviewed, ctx.owner) end) ==
               one_turn(ctx)
    end

    test "sending it back without a webhook still queues it", ctx do
      {:ok, reviewed} =
        Reviews.request_changes_review(ctx.scope, in_review!(ctx), review_notes: "Fix it")

      send_back = fn -> {:ok, _} = Tasks.mark_reviewed(reviewed, ctx.owner, webhook: false) end
      assert queued_by(send_back) == one_turn(ctx)
    end

    test "a claim that goes back to Ready because its person was removed", ctx do
      member = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, member, :modify, ctx.owner)
      claim!(%{ctx | owner: member}, ctx.task)

      remove = fn -> {:ok, _} = Boards.remove_user_from_board(ctx.board, member, ctx.owner) end
      assert queued_by(remove) == one_turn(ctx)
      assert reload(ctx.task).status == :open
    end
  end

  # -- people on the board -----------------------------------------------------------

  describe "a task on the board" do
    test "creating a task in the goal", ctx do
      create = fn ->
        {:ok, _} =
          Tasks.create_task(ctx.cols["Ready"], %{"title" => "New", "parent_id" => ctx.goal.id})
      end

      assert queued_by(create) == one_turn(ctx)
    end

    test "creating a task in no goal queues nothing", ctx do
      create = fn -> {:ok, _} = Tasks.create_task(ctx.cols["Ready"], %{"title" => "New"}) end
      assert queued_by(create) == {[], []}
    end

    test "dragging a task to another column", ctx do
      assert queued_by(fn -> {:ok, _} = Tasks.move_task(ctx.task, ctx.cols["Doing"], 0) end) ==
               one_turn(ctx)
    end

    test "deleting a task", ctx do
      assert queued_by(fn -> {:ok, _} = Tasks.delete_task(ctx.task, ctx.owner) end) ==
               one_turn(ctx)
    end

    test "the tasks that move up behind a deleted one queue nothing", ctx do
      # Every task here is in Ready, behind the deleted one.
      task = reload(ctx.task)
      delete = fn -> {:ok, _} = Tasks.delete_task(task, ctx.owner) end
      assert lookups(delete) == 1
    end

    test "archiving a task", ctx do
      assert queued_by(fn -> {:ok, _} = Tasks.archive_task(ctx.task) end) == one_turn(ctx)
    end

    test "unarchiving a task", ctx do
      {:ok, archived} = Tasks.archive_task(ctx.task)

      assert queued_by(fn -> {:ok, _} = Tasks.unarchive_task(archived) end) == one_turn(ctx)
    end

    test "archiving the goal ends its follow, and looks once for all its tasks", ctx do
      goal = reload(ctx.goal)

      assert queued_by(fn -> {:ok, _} = Tasks.archive_task(goal) end) ==
               {[ctx.goal.id], [%{"ended_follower_id" => hd(ctx.follows).id}]}

      archived = reload(ctx.goal)
      assert lookups(fn -> {:ok, _} = Tasks.unarchive_task(archived) end) == 1
    end

    test "moving a task to another goal queues both", ctx do
      reparent = fn -> {:ok, _} = Tasks.update_task(ctx.task, %{"parent_id" => ctx.other.id}) end
      {goal_ids, turns} = queued_by(reparent)

      assert goal_ids == [ctx.goal.id, ctx.other.id]
      assert turns == Enum.map(ctx.follows, &%{"follower_id" => &1.id})
    end

    test "taking a task out of its goal queues the goal it left", ctx do
      reparent = fn -> {:ok, _} = Tasks.update_task(ctx.task, %{"parent_id" => nil}) end
      assert queued_by(reparent) == one_turn(ctx)
    end

    test "putting a task into a goal queues that goal", ctx do
      loose = task_fixture(ctx.cols["Ready"])
      reparent = fn -> {:ok, _} = Tasks.update_task(loose, %{"parent_id" => ctx.goal.id}) end
      assert queued_by(reparent) == one_turn(ctx)
    end

    test "an edit of a copy from before the task changed goals queues the goal it is in", ctx do
      old_copy = reload(ctx.task)
      {:ok, _} = Tasks.update_task(ctx.task, %{"parent_id" => ctx.other.id})
      Repo.update_all(GoalProgressFollower, set: [message_due_at: nil])

      block = fn -> {:ok, _} = Tasks.update_task(old_copy, %{"status" => "blocked"}) end
      assert queued_by(block) == other_turn(ctx)
    end

    test "taking a task out of its goal from such a copy queues the goal it left", ctx do
      old_copy = reload(ctx.task)
      {:ok, _} = Tasks.update_task(ctx.task, %{"parent_id" => ctx.other.id})
      Repo.update_all(GoalProgressFollower, set: [message_due_at: nil])

      leave = fn -> {:ok, _} = Tasks.update_task(old_copy, %{"parent_id" => nil}) end
      assert queued_by(leave) == other_turn(ctx)
    end

    test "promoting the goal", ctx do
      goal = task_fixture(ctx.cols["Backlog"], %{type: :goal})
      task_fixture(ctx.cols["Backlog"], %{parent_id: goal.id})
      follower = follow!(ctx.scope, ctx.phone, goal)
      Repo.update_all(GoalProgressFollower, set: [message_due_at: nil])

      assert queued_by(fn -> {:ok, _} = Tasks.promote_goal_to_ready(goal, ctx.board.id) end) ==
               {[goal.id], [%{"follower_id" => follower.id}]}
    end

    test "promoting its tasks from the board", ctx do
      task = task_fixture(ctx.cols["Backlog"], %{parent_id: ctx.goal.id})
      promote = fn -> {:ok, _} = Tasks.promote_to_ready(ctx.scope, ctx.board, [task.id]) end
      assert queued_by(promote) == one_turn(ctx)
    end

    test "moving a task back to Backlog", ctx do
      back = fn -> {:ok, _} = Tasks.move_to_backlog(ctx.scope, ctx.board, ctx.task) end
      assert queued_by(back) == one_turn(ctx)
    end
  end

  describe "a dependency" do
    # A task outside the goal that `ctx.task` waits for, so that only the
    # blocked task itself concerns the goal.
    defp blocker!(ctx), do: task_fixture(ctx.cols["Ready"])

    test "a task that gets one is blocked, and queues its goal", ctx do
      blocker = blocker!(ctx)

      block = fn ->
        {:ok, _} = Tasks.update_task(ctx.task, %{dependencies: [blocker.identifier]})
      end

      assert queued_by(block) == one_turn(ctx)
      assert reload(ctx.task).status == :blocked
    end

    test "finishing it unblocks the task, and queues that task's goal", ctx do
      blocker = blocker!(ctx)
      {:ok, _} = Tasks.update_task(ctx.task, %{dependencies: [blocker.identifier]})
      Repo.update_all(GoalProgressFollower, set: [message_due_at: nil])

      assert queued_by(fn -> {:ok, _} = Tasks.move_task(blocker, ctx.cols["Done"], 0) end) ==
               one_turn(ctx)

      assert reload(ctx.task).status == :open
    end
  end

  # -- many tasks at once --------------------------------------------------------------

  describe "a change of many tasks" do
    # A task that lies in `column` though it was completed 40 days ago.
    defp old!(ctx, task, column) do
      at = :second |> DateTime.utc_now() |> DateTime.add(-40, :day)

      task
      |> reload()
      |> change(status: :completed, completed_at: at, column_id: ctx.cols[column].id)
      |> Repo.update!()
    end

    defp archive_old(ctx), do: Tasks.bulk_archive_completed_tasks_older_than(ctx.board.id)

    setup ctx do
      %{many: for(_ <- 1..8, do: task_fixture(ctx.cols["Ready"], %{parent_id: ctx.goal.id}))}
    end

    test "a bulk move queues one job for its goal, with one lookup", ctx do
      ids = Enum.map(ctx.many, & &1.id)
      Repo.delete_all(Oban.Job)

      looked =
        lookups(fn ->
          {:ok, %{count: 8}} =
            Tasks.bulk_move_tasks(ctx.scope, ctx.board, ids, ctx.cols["Doing"].id)
        end)

      assert looked == 1
      assert Enum.map(jobs(), & &1.args) == [%{"goal_id" => ctx.goal.id}]
    end

    test "a bulk archive queues one job for its goal, with one lookup", ctx do
      ids = Enum.map(ctx.many, & &1.id)
      Repo.delete_all(Oban.Job)

      looked =
        lookups(fn ->
          {:ok, %{count: 8}} = Tasks.bulk_archive_tasks(ctx.scope, ctx.board, ids)
        end)

      assert looked == 1
      assert Enum.map(jobs(), & &1.args) == [%{"goal_id" => ctx.goal.id}]
    end

    test "a bulk assignment changes no count and queues nothing", ctx do
      ids = Enum.map(ctx.many, & &1.id)

      assign = fn ->
        {:ok, _} = Tasks.bulk_assign_tasks(ctx.scope, ctx.board, ids, ctx.owner.id)
      end

      assert queued_by(assign) == {[], []}
    end

    test "deleting a column with its tasks queues each goal once", ctx do
      {:ok, column} = Columns.create_column(ctx.board, %{"name" => "Extra"}, ctx.owner)

      for goal <- [ctx.goal, ctx.goal, ctx.other],
          do: task_fixture(column, %{parent_id: goal.id})

      Repo.update_all(GoalProgressFollower, set: [message_due_at: nil])

      {goal_ids, turns} = queued_by(fn -> {:ok, _} = Columns.delete_column(column, ctx.owner) end)
      assert goal_ids == [ctx.goal.id, ctx.other.id]
      assert length(turns) == 2
    end

    test "a new column name can change the counts and queues the goals in it", ctx do
      rename = fn ->
        {:ok, _} = Columns.update_column(ctx.cols["Ready"], %{name: "Next"}, ctx.owner)
      end

      {goal_ids, turns} = queued_by(rename)

      assert goal_ids == [ctx.goal.id, ctx.other.id]
      assert length(turns) == 2
    end

    test "archiving old completed tasks queues the goal of one left in Doing", ctx do
      old!(ctx, ctx.task, "Doing")
      assert queued_by(fn -> {:ok, 1} = archive_old(ctx) end) == one_turn(ctx)
    end

    test "archiving old completed tasks queues the goal of one left in Review", ctx do
      old!(ctx, ctx.task, "Review")
      assert queued_by(fn -> {:ok, 1} = archive_old(ctx) end) == one_turn(ctx)
    end

    test "archiving an old completed goal ends its follow", ctx do
      old!(ctx, ctx.goal, "Doing")

      assert queued_by(fn -> {:ok, 1} = archive_old(ctx) end) ==
               {[ctx.goal.id], [%{"ended_follower_id" => hd(ctx.follows).id}]}
    end

    test "archiving old completed tasks when there are none queues nothing", ctx do
      assert queued_by(fn -> {:ok, 0} = archive_old(ctx) end) == {[], []}
    end

    test "another setting of a column queues nothing", ctx do
      change = fn ->
        {:ok, _} = Columns.update_column(ctx.cols["Ready"], %{wip_limit: 90}, ctx.owner)
      end

      assert queued_by(change) == {[], []}
    end

    test "the retention purge queues the goals its tasks belonged to", ctx do
      now = DateTime.utc_now(:second)
      old = DateTime.add(now, -60, :day)
      ctx.task |> change(archived_at: old, status: :completed) |> Repo.update!()
      cutoff = DateTime.add(now, -30, :day)

      assert queued_by(fn ->
               {1, _held} = Archives.purge_archived_before(cutoff, 10, [ctx.board.id])
             end) == one_turn(ctx)
    end
  end

  # -- cost and failure -------------------------------------------------------------------

  describe "goals_changed/1" do
    test "a goal nobody follows makes one query and queues nothing", ctx do
      Repo.delete_all(GoalProgressFollower)

      assert lookups(fn -> :ok = GoalProgressQueue.goals_changed([ctx.goal.id]) end) == 1
      assert jobs() == []
    end

    test "only the followed goals among many are queued", ctx do
      unfollowed = task_fixture(ctx.cols["Ready"], %{type: :goal})

      :ok = GoalProgressQueue.goals_changed([unfollowed.id, ctx.other.id])

      assert Enum.map(jobs(), & &1.args) == [%{"goal_id" => ctx.other.id}]
    end

    test "nil ids and repeats are ignored, and none of either makes no query", ctx do
      assert lookups(fn -> :ok = GoalProgressQueue.goals_changed([nil, nil]) end) == 0
      assert lookups(fn -> :ok = GoalProgressQueue.goals_changed([]) end) == 0

      :ok = GoalProgressQueue.goals_changed([ctx.goal.id, nil, ctx.goal.id])
      assert Enum.map(jobs(), & &1.args) == [%{"goal_id" => ctx.goal.id}]
    end

    test "an id of no goal queues nothing" do
      assert :ok = GoalProgressQueue.goals_changed([-1])
      assert jobs() == []
    end

    test "a change that is rolled back queues nothing", ctx do
      Repo.transact(fn ->
        {:ok, _} = Tasks.move_task(ctx.task, ctx.cols["Doing"], 0)
        {:error, :changed_my_mind}
      end)

      assert jobs() == []
    end

    test "progress that cannot be queued never fails the change", ctx do
      moved =
        watch_queries(
          fn query ->
            if query =~ ~s(FROM "goal_progress_followers"), do: Process.put(:looked, true)
          end,
          fn ->
            log =
              capture_log(fn ->
                # An id Postgres cannot store as a bigint fails the lookup itself.
                assert :ok = GoalProgressQueue.goals_changed([2 ** 80])
              end)

            assert log =~ "not queued"
            refute log =~ "live-"
            Tasks.move_task(ctx.task, ctx.cols["Doing"], 0)
          end
        )

      assert {:ok, %Task{}} = moved
      assert Process.get(:looked)
    end
  end

  describe "tasks_changed/1" do
    test "a goal among the tasks counts for itself, a task for its goal", ctx do
      :ok = GoalProgressQueue.tasks_changed([reload(ctx.other), reload(ctx.task)])

      assert jobs() |> Enum.map(& &1.args["goal_id"]) |> Enum.sort() == [
               ctx.goal.id,
               ctx.other.id
             ]
    end

    test "a task in no goal makes no query", ctx do
      loose = task_fixture(ctx.cols["Ready"])
      assert lookups(fn -> :ok = GoalProgressQueue.tasks_changed([loose]) end) == 0
    end
  end

  describe "column_changed/1" do
    test "queues the followed goals with a task in the column", ctx do
      task_fixture(ctx.cols["Backlog"], %{parent_id: ctx.other.id})

      Repo.delete_all(Oban.Job)
      :ok = GoalProgressQueue.column_changed(ctx.cols["Backlog"].id)

      assert Enum.map(jobs(), & &1.args) == [%{"goal_id" => ctx.other.id}]
    end

    test "an empty column queues nothing", ctx do
      :ok = GoalProgressQueue.column_changed(ctx.cols["Backlog"].id)
      assert jobs() == []
    end
  end

  # -- turns ----------------------------------------------------------------------------------

  describe "take_turn/3 and put_back/2" do
    setup ctx do
      Repo.update_all(GoalProgressFollower, set: [message_due_at: nil, last_turn_at: nil])
      %{id: hd(ctx.follows).id, due_at: ~U[2026-12-01 12:00:00.000000Z]}
    end

    defp due!(id, due_at) do
      GoalProgressFollower |> where(id: ^id) |> Repo.update_all(set: [message_due_at: due_at])
    end

    test "a turn that is due is taken once", ctx do
      due!(ctx.id, ctx.due_at)

      assert {:ok, %DateTime{} = taken_at} = GoalProgressQueue.take_turn(ctx.id, ctx.due_at)
      assert GoalProgressQueue.take_turn(ctx.id, ctx.due_at) == :none

      assert %{message_due_at: nil, last_turn_at: ^taken_at} =
               Repo.get!(GoalProgressFollower, ctx.id)
    end

    test "a turn that is due later is left", ctx do
      due!(ctx.id, DateTime.add(ctx.due_at, 1, :microsecond))
      assert GoalProgressQueue.take_turn(ctx.id, ctx.due_at) == :none
      assert GoalProgressQueue.take_turn(ctx.id, ctx.due_at, again?: true) == :none
    end

    test "only a job that took it before may take a turn that is gone", ctx do
      assert GoalProgressQueue.take_turn(ctx.id, ctx.due_at) == :none
      assert {:ok, _} = GoalProgressQueue.take_turn(ctx.id, ctx.due_at, again?: true)
    end

    test "a follow that ended has no turn to take or to put back", ctx do
      follow = where(GoalProgressFollower, id: ^ctx.id)
      ending = [ended_at: ~U[2026-12-01 12:00:00Z], message_due_at: ctx.due_at]
      Repo.update_all(follow, set: ending)

      assert GoalProgressQueue.take_turn(ctx.id, ctx.due_at) == :none
      assert GoalProgressQueue.take_turn(ctx.id, ctx.due_at, again?: true) == :none

      Repo.update_all(follow, set: [message_due_at: nil, activity_token: nil, environment: nil])
      refute GoalProgressQueue.put_back(ctx.id, 30)
    end

    test "a turn is put back unless a later change has one", ctx do
      assert GoalProgressQueue.put_back(ctx.id, 30)
      %{message_due_at: due_at} = Repo.get!(GoalProgressFollower, ctx.id)
      assert_in_delta DateTime.diff(due_at, DateTime.utc_now(), :millisecond), 30_000, 3_000

      refute GoalProgressQueue.put_back(ctx.id, 600)
      assert Repo.get!(GoalProgressFollower, ctx.id).message_due_at == due_at
    end
  end

  describe "record_sent/3" do
    setup ctx do
      Repo.update_all(GoalProgressFollower,
        set: [message_due_at: ~U[2026-12-01 12:00:00.000000Z]]
      )

      id = hd(ctx.follows).id
      {:ok, taken_at} = GoalProgressQueue.take_turn(id, DateTime.utc_now())
      %{follower: Repo.get!(GoalProgressFollower, id), taken_at: taken_at}
    end

    test "remembers the counts", ctx do
      counts = %{"total" => 2}
      assert GoalProgressQueue.record_sent(ctx.follower, ctx.taken_at, counts) == :ok
      assert Repo.reload!(ctx.follower).last_state == counts
    end

    test "is stale after another turn, a new token, a new follow or an end", ctx do
      stale? = fn changes ->
        ctx.follower |> change(changes) |> Repo.update!()
        result = GoalProgressQueue.record_sent(ctx.follower, ctx.taken_at, %{"total" => 2})

        ctx.follower
        |> Repo.reload!()
        |> change(Map.take(ctx.follower, Map.keys(changes)))
        |> Repo.update!()

        result
      end

      assert stale?.(%{last_turn_at: DateTime.add(ctx.taken_at, 1)}) == :stale
      assert stale?.(%{activity_token: "newer"}) == :stale
      assert stale?.(%{started_at: DateTime.add(ctx.follower.started_at, 1)}) == :stale
      ended = %{ended_at: DateTime.utc_now(:second), message_due_at: ctx.taken_at}
      assert stale?.(ended) == :stale
      assert Repo.reload!(ctx.follower).last_state == ctx.follower.last_state
    end
  end

  defp reload(%Task{id: id}), do: Tasks.get_task!(id)
end
