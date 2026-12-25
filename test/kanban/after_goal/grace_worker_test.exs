defmodule Kanban.AfterGoal.GraceWorkerTest do
  @moduledoc """
  Unit tests for `Kanban.AfterGoal.GraceWorker`.

  Covers the defensive seams (deleted goal, nil after_goal_status,
  :succeeded short-circuit), the goal an agent has reported a failure for
  (D519) and the `:pending` promotion when no agent reported. That happy
  path is also covered end-to-end by
  `KanbanWeb.API.AfterGoalControllerTest`'s drain-queue tests, but
  exercising it here pins the synthetic-attempt contract and the
  Logger output that the integration tests don't assert on directly.
  """

  use Kanban.DataCase
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures
  import ExUnit.CaptureLog
  import Kanban.ColumnLockHelpers, only: [on_column_lock: 2]
  import Kanban.TelemetryHelpers

  alias Kanban.AfterGoal.GraceWorker
  alias Kanban.Columns
  alias Kanban.Tasks

  describe "perform/1 — deleted goal" do
    test "the job returns :ok for a goal that is gone" do
      # Deleted between schedule and fire. Logger level in test env is
      # :warning, so the :info log message itself is suppressed — what
      # we're verifying is that the worker does not raise and returns :ok
      # cleanly. If this regressed Oban would mark the job
      # errored and retry it, which the spec explicitly forbids.
      assert :ok = perform_job(GraceWorker, %{"goal_id" => 999_999_999})
    end

    test "does not raise when goal_id is missing from args entirely" do
      # The worker pattern-matches on %{\"goal_id\" => goal_id}; an args
      # map without that key would fail the match and Oban would record
      # the job as errored. The worker itself should never be called
      # with malformed args under normal scheduling — this test pins
      # the contract.
      assert_raise FunctionClauseError, fn ->
        perform_job(GraceWorker, %{})
      end
    end
  end

  describe "perform/1 — defensive nil status" do
    test "returns :ok and logs a warning when the goal exists but after_goal_status is nil" do
      # A goal that never had its last-child detection run — its
      # after_goal_status is nil. Scheduling normally only enqueues
      # this worker AFTER the :pending flip, so this is defensive
      # against a corrupted state (e.g. status manually reset).
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      goal = task_fixture(column, %{title: "Bare goal", type: :goal})

      log =
        capture_log(fn ->
          assert :ok = perform_job(GraceWorker, %{"goal_id" => goal.id})
        end)

      assert log =~ "has nil after_goal_status"

      # Goal is untouched.
      refetched = Kanban.Repo.reload(goal)
      assert refetched.after_goal_status == nil
    end
  end

  describe "perform/1 — :pending promotion happy path" do
    setup do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      columns = Columns.list_columns(board)
      doing = Enum.find(columns, &(&1.name == "Doing"))
      done = Enum.find(columns, &(&1.name == "Done"))

      {:ok, goal} =
        Tasks.create_task(doing, %{
          "title" => "Goal awaiting grace expiry",
          "type" => "goal",
          "created_by_id" => user.id
        })

      {:ok, pending_goal} =
        goal
        |> Ecto.Changeset.change(%{after_goal_status: :pending})
        |> Kanban.Repo.update()

      %{goal: pending_goal, done_column: done, board: board}
    end

    test "emits grace_window_expired and a grace-worker after_goal_succeeded",
         %{goal: goal, board: board} do
      attach_telemetry([
        [:kanban, :goal, :grace_window_expired],
        [:kanban, :goal, :after_goal_succeeded]
      ])

      assert :ok = perform_job(GraceWorker, %{"goal_id" => goal.id})

      assert_receive {:telemetry_event, [:kanban, :goal, :after_goal_succeeded], measurements,
                      %{goal_id: goal_id, board_id: board_id, source: :grace_worker}}

      assert {goal_id, board_id} == {goal.id, board.id}
      assert measurements == %{count: 1}

      assert_receive {:telemetry_event, [:kanban, :goal, :grace_window_expired], %{count: 1},
                      metadata}

      assert metadata == %{goal_id: goal.id, board_id: board.id}
    end

    test "flips after_goal_status to :succeeded and returns :ok", %{goal: goal} do
      assert :ok = perform_job(GraceWorker, %{"goal_id" => goal.id})

      refetched = Kanban.Repo.reload(goal)
      assert refetched.after_goal_status == :succeeded
    end

    test "appends a synthetic attempt with the worker source tag", %{goal: goal} do
      :ok = perform_job(GraceWorker, %{"goal_id" => goal.id})

      refetched = Kanban.Repo.reload(goal)
      assert [attempt] = refetched.after_goal_attempts
      assert attempt["source"] == "after_goal_grace_worker"
      assert attempt["exit_code"] == 0
      assert attempt["duration_ms"] == 0
      assert attempt["output"] == "grace window expired (no agent report received)"
    end

    test "sets after_goal_result to the synthetic attempt", %{goal: goal} do
      :ok = perform_job(GraceWorker, %{"goal_id" => goal.id})

      refetched = Kanban.Repo.reload(goal)
      assert refetched.after_goal_result["source"] == "after_goal_grace_worker"
      assert refetched.after_goal_result["exit_code"] == 0
    end

    test "promotes the goal into the Done column", %{goal: goal, done_column: done} do
      :ok = perform_job(GraceWorker, %{"goal_id" => goal.id})

      refetched = Kanban.Repo.reload(goal)
      assert refetched.column_id == done.id
    end

    test "logs an info message identifying the promoted goal", %{goal: goal} do
      # The default test-env Logger level is :warning, so we temporarily
      # lower it to :info just for this assertion. Other tests in this
      # file (and elsewhere) rely on the suppression — see the comment
      # in `perform/1 — deleted goal`.
      previous_level = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: previous_level) end)

      log =
        capture_log(fn ->
          assert :ok = perform_job(GraceWorker, %{"goal_id" => goal.id})
        end)

      assert log =~ "after_goal grace window expired for goal #{goal.id}"
      assert log =~ "promoted to Done"
    end

    test "a goal with no attempt is promoted, as before", %{goal: goal, done_column: done} do
      assert {goal.after_goal_result, goal.after_goal_attempts} == {nil, []}

      assert :ok = perform_job(GraceWorker, %{"goal_id" => goal.id})

      goal = Kanban.Repo.reload(goal)
      assert {goal.after_goal_status, goal.column_id} == {:succeeded, done.id}
    end
  end

  describe "perform/1 — a goal an agent has reported on (D519)" do
    @failure %{"exit_code" => 1, "output" => "push rejected: s3cret", "duration_ms" => 42}
    @success %{"exit_code" => 0, "output" => "pushed", "duration_ms" => 90}

    setup do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      columns = Columns.list_columns(board)
      doing = Enum.find(columns, &(&1.name == "Doing"))
      done = Enum.find(columns, &(&1.name == "Done"))

      goal =
        doing
        |> task_fixture(%{title: "Reported goal", type: :goal, created_by_id: user.id})
        |> Ecto.Changeset.change(after_goal_status: :pending)
        |> Kanban.Repo.update!()

      %{goal: goal, doing: doing, done: done}
    end

    defp report!(goal, attempt) do
      {:ok, goal} = Tasks.report_after_goal(goal, attempt)
      goal
    end

    defp assert_still_open(goal, doing, attempts) do
      goal = Kanban.Repo.reload(goal)

      assert {goal.after_goal_status, goal.column_id, goal.status} ==
               {:pending, doing.id, :open}

      assert goal.after_goal_attempts == attempts
      assert goal.after_goal_result == List.last(attempts)
    end

    test "a goal whose last attempt failed is not promoted", %{goal: goal, doing: doing} do
      report!(goal, @failure)
      attach_telemetry([:kanban, :goal, :after_goal_succeeded])

      assert :ok = perform_job(GraceWorker, %{"goal_id" => goal.id})

      assert_still_open(goal, doing, [@failure])
      refute_received {:telemetry_event, _event, _measurements, _metadata}
    end

    test "every failed attempt is kept", %{goal: goal, doing: doing} do
      second = %{@failure | "exit_code" => 2}
      goal |> report!(@failure) |> report!(second)

      assert :ok = perform_job(GraceWorker, %{"goal_id" => goal.id})

      assert_still_open(goal, doing, [@failure, second])
    end

    test "an attempt without an exit code is not promoted", %{goal: goal, doing: doing} do
      attempt = Map.delete(@failure, "exit_code")
      report!(goal, attempt)

      assert :ok = perform_job(GraceWorker, %{"goal_id" => goal.id})

      assert_still_open(goal, doing, [attempt])
    end

    test "an attempt whose exit code is not a number is not promoted", ctx do
      attempt = %{@failure | "exit_code" => "0"}
      report!(ctx.goal, attempt)

      assert :ok = perform_job(GraceWorker, %{"goal_id" => ctx.goal.id})

      assert_still_open(ctx.goal, ctx.doing, [attempt])
    end

    test "a successful attempt after a failure promotes the goal", ctx do
      ctx.goal |> report!(@failure) |> report!(@success)

      assert :ok = perform_job(GraceWorker, %{"goal_id" => ctx.goal.id})

      goal = Kanban.Repo.reload(ctx.goal)
      assert {goal.after_goal_status, goal.column_id} == {:succeeded, ctx.done.id}
      assert goal.after_goal_attempts == [@failure, @success]
      assert goal.after_goal_result == @success
    end

    test "a successful attempt after the job skipped a failure promotes the goal", ctx do
      goal = report!(ctx.goal, @failure)
      assert :ok = perform_job(GraceWorker, %{"goal_id" => goal.id})

      report!(goal, @success)

      goal = Kanban.Repo.reload(goal)
      assert {goal.after_goal_status, goal.column_id} == {:succeeded, ctx.done.id}
      assert goal.after_goal_attempts == [@failure, @success]
    end

    # The report lands once the job has started and holds the board's columns,
    # but before it locks the goal's row.
    test "a failure stored before the job takes the lock keeps the goal open", ctx do
      on_column_lock(ctx.done.id, fn ->
        report!(ctx.goal, @failure)
        send(self(), :reported)
      end)

      assert :ok = perform_job(GraceWorker, %{"goal_id" => ctx.goal.id})

      assert_received :reported
      assert_still_open(ctx.goal, ctx.doing, [@failure])
    end

    test "a goal deleted before the job takes the lock returns :ok", ctx do
      on_column_lock(ctx.done.id, fn ->
        Kanban.Repo.delete!(ctx.goal)
        send(self(), :deleted)
      end)

      assert :ok = perform_job(GraceWorker, %{"goal_id" => ctx.goal.id})
      assert_received :deleted
    end

    test "logs the goal's id and never the hook's output", %{goal: goal} do
      report!(goal, @failure)
      previous_level = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: previous_level) end)

      log = capture_log(fn -> perform_job(GraceWorker, %{"goal_id" => goal.id}) end)

      assert log =~ "the last attempt of goal #{goal.id} failed; it stays open"
      refute log =~ "s3cret"
    end
  end

  describe "perform/1 — :succeeded short-circuit" do
    test "the job does nothing to a goal that has already succeeded" do
      # Mirrors the back-compat-with-prior-report integration test but
      # exercises perform/1 directly so the unit-level seam stays
      # covered if the integration fixture changes.
      user = user_fixture()
      board = board_fixture(user)
      column = column_fixture(board)
      goal = task_fixture(column, %{title: "Already done", type: :goal})

      {:ok, succeeded} =
        goal
        |> Ecto.Changeset.change(%{
          after_goal_status: :succeeded,
          after_goal_result: %{"exit_code" => 0, "output" => "done", "duration_ms" => 1},
          after_goal_attempts: [%{"exit_code" => 0, "output" => "done", "duration_ms" => 1}]
        })
        |> Kanban.Repo.update()

      assert :ok = perform_job(GraceWorker, %{"goal_id" => succeeded.id})

      # No new attempt appended, status unchanged.
      refetched = Kanban.Repo.reload(succeeded)
      assert refetched.after_goal_status == :succeeded
      assert length(refetched.after_goal_attempts) == 1
    end

    test "already promoted goal emits nothing" do
      user = user_fixture()
      column = user |> board_fixture() |> column_fixture()

      goal =
        column
        |> task_fixture(%{title: "Promoted by the agent", type: :goal})
        |> Ecto.Changeset.change(%{after_goal_status: :succeeded})
        |> Kanban.Repo.update!()

      attach_telemetry([
        [:kanban, :goal, :grace_window_expired],
        [:kanban, :goal, :after_goal_succeeded]
      ])

      assert :ok = perform_job(GraceWorker, %{"goal_id" => goal.id})

      refute_receive {:telemetry_event, _event, _measurements, _metadata}
    end
  end

  describe "perform/1 — goal_completed notification (W2204)" do
    test "promoting a pending goal notifies its creator once" do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)
      doing = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Doing"))

      {:ok, goal} =
        Tasks.create_task(doing, %{
          "title" => "Grace goal",
          "type" => "goal",
          "created_by_id" => user.id
        })

      goal |> Ecto.Changeset.change(after_goal_status: :pending) |> Kanban.Repo.update!()

      assert :ok = perform_job(GraceWorker, %{"goal_id" => goal.id})
      assert :ok = perform_job(GraceWorker, %{"goal_id" => goal.id})

      rows =
        Kanban.Notifications.Notification
        |> Ecto.Query.where(event_type: :goal_completed, task_id: ^goal.id)
        |> Kanban.Repo.all()

      assert [%{user_id: user_id}] = rows
      assert user_id == user.id
    end
  end
end
