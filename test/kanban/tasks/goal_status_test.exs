defmodule Kanban.Tasks.GoalStatusTest do
  @moduledoc """
  A goal follows a child whose status is changed by an edit (`Kanban.Tasks.GoalStatus`,
  D524): through `Kanban.Tasks.update_task/2`, as the task form saves it.
  """
  use Kanban.DataCase
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  import ExUnit.CaptureLog, only: [capture_log: 1]

  alias Kanban.Notifications.GoalCompletedWorker
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.GoalStatus

  @earlier ~U[2026-01-05 09:30:00Z]

  setup do
    user = user_fixture()
    board = board_fixture(user)
    [doing, done] = for name <- ["Doing", "Done"], do: column_fixture(board, %{name: name})
    %{user: user, board: board, doing: doing, done: done}
  end

  # A goal with `count` children, each dragged to Done, all completed at @earlier.
  defp finished_goal(ctx, count) do
    goal = task_fixture(ctx.doing, %{type: :goal})

    children =
      for _ <- 1..count do
        child = task_fixture(ctx.doing, %{parent_id: goal.id})
        {:ok, moved} = Tasks.move_task(child, ctx.done, 0)
        moved
      end

    for task <- [goal | children] do
      task |> Repo.reload!() |> Ecto.Changeset.change(completed_at: @earlier) |> Repo.update!()
    end

    assert stored(goal) == {ctx.done.id, :completed, @earlier}
    {goal, children}
  end

  defp save(task, status),
    do: {:ok, _} = task |> Repo.reload!() |> Tasks.update_task(%{status: status})

  defp stored(task) do
    task = Repo.reload!(task)
    {task.column_id, task.status, task.completed_at}
  end

  defp set(task, changes), do: task |> Ecto.Changeset.change(changes) |> Repo.update!()

  # A task that is blocked until `goal` is completed.
  defp dependent_on(goal, ctx) do
    ctx.doing |> task_fixture() |> set(dependencies: [goal.identifier], status: :blocked)
  end

  defp collect_queries do
    receive do
      {:telemetry_event, [:kanban, :repo, :query], _measurements, %{query: query}} ->
        [query | collect_queries()]
    after
      0 -> []
    end
  end

  defp reads_children?(query), do: query =~ ~s("parent_id" = $1) and query =~ "JOIN"

  test "a goal in Done is reopened with its child and completed again with a new time", ctx do
    {goal, [child]} = finished_goal(ctx, 1)
    Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")
    goal_id = goal.id

    save(child, :in_progress)
    assert stored(goal) == {ctx.done.id, :open, nil}
    assert_received {Kanban.Tasks, :task_status_changed, %{id: ^goal_id, status: :open}}

    save(child, :completed)
    assert {_done, :completed, time} = stored(goal)
    assert DateTime.diff(DateTime.utc_now(), time, :second) in 0..5
    assert_received {Kanban.Tasks, :task_status_changed, %{id: ^goal_id, status: :completed}}
    assert_enqueued(worker: GoalCompletedWorker, args: %{goal_id: goal_id})
  end

  # Edge case (D525): a goal is reopened because it gained a new task, or because
  # a child of it was moved out of Done or reopened in its edit form.
  test "reopen: a goal pulled back out of Done is cleared too", ctx do
    gained = fn goal, _child ->
      {:ok, _task} =
        Tasks.create_task(ctx.doing, %{"title" => "One more", "parent_id" => goal.id})
    end

    dragged = fn _goal, child -> {:ok, _task} = Tasks.move_task(child, ctx.doing, 0) end
    edited = fn _goal, child -> save(child, :in_progress) end

    for reopen <- [gained, dragged, edited] do
      {goal, [child]} = finished_goal(ctx, 1)

      goal
      |> Repo.reload!()
      |> set(
        completed_by_agent: "Claude",
        completed_by_id: ctx.user.id,
        review_status: :approved,
        reviewed_by_id: ctx.user.id,
        reviewed_at: @earlier
      )

      reopen.(goal, child)

      assert %{
               status: :open,
               completed_by_agent: nil,
               completed_by_id: nil,
               review_status: nil,
               reviewed_by_id: nil,
               reviewed_at: nil
             } = Repo.reload!(goal)

      rows = Tasks.get_task_with_history!(goal.id).task_histories
      assert %{agent_name: "Claude"} = Enum.find(rows, &(&1.type == :completion))
      assert %{review_status: :approved} = Enum.find(rows, &(&1.type == :review))
    end
  end

  test "a goal with two reopened children waits for both", ctx do
    {goal, [first, second]} = finished_goal(ctx, 2)
    save(first, :open)
    save(second, :blocked)

    save(first, :completed)
    assert stored(goal) == {ctx.done.id, :open, nil}

    save(second, :completed)
    assert {_done, :completed, %DateTime{}} = stored(goal)
  end

  test "a last open child completed in Doing takes its goal to Done", ctx do
    goal = task_fixture(ctx.doing, %{type: :goal})
    child = task_fixture(ctx.doing, %{parent_id: goal.id})

    save(child, :completed)
    assert {done_id, :completed, %DateTime{}} = stored(goal)
    assert done_id == ctx.done.id

    save(child, :in_progress)
    assert stored(goal) == {ctx.doing.id, :open, nil}
  end

  # A placement counts a child in Done as done, whatever its status.
  test "a child completed in Doing does not finish a goal with a child reopened in Done", ctx do
    goal = task_fixture(ctx.doing, %{type: :goal})
    [in_done, in_doing] = for _ <- 1..2, do: task_fixture(ctx.doing, %{parent_id: goal.id})
    {:ok, _moved} = Tasks.move_task(in_done, ctx.done, 0)
    save(in_done, :open)

    save(in_doing, :completed)
    assert stored(goal) == {ctx.doing.id, :open, nil}
    refute_enqueued(worker: GoalCompletedWorker, args: %{goal_id: goal.id})

    save(in_done, :completed)
    assert {_done, :completed, %DateTime{}} = stored(goal)
  end

  test "a completed goal is reopened by an edit that finds another child open", ctx do
    {goal, [first, second]} = finished_goal(ctx, 2)
    first |> Repo.reload!() |> set(status: :open, completed_at: nil)
    second |> Repo.reload!() |> set(status: :blocked, completed_at: nil)

    save(second, :completed)
    assert stored(goal) == {ctx.done.id, :open, nil}
  end

  test "a move inside Done completes the reopened child and its goal", ctx do
    {goal, [child, _other]} = finished_goal(ctx, 2)
    dependent = dependent_on(goal, ctx)
    save(child, :open)
    assert stored(goal) == {ctx.done.id, :open, nil}

    {:ok, _moved} = child |> Repo.reload!() |> Tasks.move_task(ctx.done, 2)
    assert {_done, :completed, %DateTime{}} = stored(goal)
    assert Repo.reload!(dependent).status == :in_progress
  end

  test "a goal is completed when its reopened child is archived or deleted", ctx do
    remove = [&Tasks.archive_task/1, &Tasks.delete_task(&1, ctx.user)]

    for remove <- remove do
      {goal, [child, _other]} = finished_goal(ctx, 2)
      dependent = dependent_on(goal, ctx)
      save(child, :open)

      assert {:ok, _removed} = child |> Repo.reload!() |> remove.()
      assert {_done, :completed, time} = stored(goal)
      assert time != @earlier
      assert Repo.reload!(dependent).status == :in_progress
    end
  end

  test "a goal keeps waiting when another child is still open, and with no child left", ctx do
    {goal, [first, second]} = finished_goal(ctx, 2)
    for child <- [first, second], do: save(child, :open)

    {:ok, _archived} = first |> Repo.reload!() |> Tasks.archive_task()
    assert stored(goal) == {ctx.done.id, :open, nil}

    {:ok, _archived} = second |> Repo.reload!() |> Tasks.archive_task()
    assert stored(goal) == {ctx.done.id, :open, nil}
  end

  test "completing the last child in the form unblocks what waits for the goal", ctx do
    goal = task_fixture(ctx.doing, %{type: :goal})
    child = task_fixture(ctx.doing, %{parent_id: goal.id})
    dependent = dependent_on(goal, ctx)

    save(child, :completed)
    assert Repo.reload!(dependent).status == :in_progress
  end

  test "an open child that is archived or on another board does not count", ctx do
    elsewhere = column_fixture(board_fixture(user_fixture()), %{name: "Doing"})

    for {changes, index} <-
          Enum.with_index([[archived_at: DateTime.utc_now(:second)], [column_id: elsewhere.id]]) do
      {goal, [child, uncounted]} = finished_goal(ctx, 2)
      uncounted = uncounted |> Repo.reload!() |> set([position: 90 + index] ++ changes)

      # Its own edit leaves the goal alone.
      save(uncounted, :open)
      assert stored(goal) == {ctx.done.id, :completed, @earlier}

      # And the goal does not wait for it.
      save(child, :open)
      save(child, :completed)
      assert {_done, :completed, time} = stored(goal)
      assert time != @earlier
    end
  end

  # So of two children completed at once, the second to get the lock sees both.
  test "the goal's row is locked before its children are read", ctx do
    {goal, [child]} = finished_goal(ctx, 1)
    child = child |> Repo.reload!() |> set(status: :open, completed_at: nil)
    attach_telemetry([:kanban, :repo, :query])

    GoalStatus.follow_child(child)
    assert stored(goal) == {ctx.done.id, :open, nil}

    queries = collect_queries()
    locked = Enum.find_index(queries, &String.ends_with?(&1, "FOR NO KEY UPDATE"))
    assert queries |> Enum.drop(locked) |> Enum.any?(&reads_children?/1)
  end

  test "a database error is logged and does not fail the save", ctx do
    {goal, [child]} = finished_goal(ctx, 1)

    Repo.query!("""
    CREATE FUNCTION pg_temp.refuse_goal() RETURNS trigger LANGUAGE plpgsql
    AS $$ BEGIN RAISE EXCEPTION 'refused'; END $$
    """)

    Repo.query!("""
    CREATE TRIGGER refuse_goal BEFORE UPDATE ON tasks
    FOR EACH ROW WHEN (NEW.id = #{goal.id}) EXECUTE FUNCTION pg_temp.refuse_goal()
    """)

    log = capture_log(fn -> save(child, :open) end)

    assert log =~ "Goal #{goal.id} did not follow its child"
    assert {_done, :open, nil} = stored(child)
    assert stored(goal) == {ctx.done.id, :completed, @earlier}
  end

  test "an edit that leaves the status alone leaves the goal alone", ctx do
    {goal, [child]} = finished_goal(ctx, 1)
    {:ok, _} = child |> Repo.reload!() |> Tasks.update_task(%{title: "Another title"})

    assert stored(goal) == {ctx.done.id, :completed, @earlier}
  end

  test "an archived goal keeps its status and its time", ctx do
    {goal, [child]} = finished_goal(ctx, 1)

    goal
    |> Repo.reload!()
    |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second))
    |> Repo.update!()

    save(child, :open)
    assert stored(goal) == {ctx.done.id, :completed, @earlier}
  end

  test "a task without a goal, and a parent that is no goal, change nothing", ctx do
    parent = task_fixture(ctx.done)
    before = stored(parent)
    task = task_fixture(ctx.done)

    child =
      ctx.doing
      |> task_fixture()
      |> Ecto.Changeset.change(parent_id: parent.id)
      |> Repo.update!()

    assert GoalStatus.follow_child(task) == :ok
    assert GoalStatus.follow_child(child) == :ok
    assert stored(parent) == before
  end
end
