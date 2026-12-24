defmodule Kanban.Forecasts.WorkerTest do
  use Kanban.DataCase, async: true
  use Oban.Testing, repo: Kanban.Repo

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ProgramsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Columns
  alias Kanban.Forecasts
  alias Kanban.Forecasts.Worker
  alias Kanban.Metrics.DailyThroughput
  alias Kanban.Programs.Program
  alias Kanban.Reviews
  alias Kanban.Targets
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias Kanban.Telemetry.AfterCommit

  setup do
    user = user_fixture()
    board = ai_optimized_board_fixture(user)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    program = program_fixture(user)
    target = delivery_target_fixture(user)
    target = in_program!(target, program)
    goal = goal_for!(cols["Doing"], target)

    %{user: user, board: board, cols: cols, program: program, target: target, goal: goal}
  end

  defp in_program!(target, program) do
    DeliveryTarget |> where(id: ^target.id) |> Repo.update_all(set: [program_id: program.id])
    Repo.reload!(target)
  end

  defp goal_for!(column, target) do
    goal = task_fixture(column, %{type: :goal})
    {:ok, goal} = Tasks.update_task(goal, %{target_id: target.id})
    goal
  end

  defp child!(column, user, goal, attrs \\ %{}) do
    base = %{
      "title" => "Child #{System.unique_integer([:positive])}",
      "status" => "in_progress",
      "needs_review" => false,
      "claimed_at" => DateTime.utc_now(),
      "claim_expires_at" => DateTime.add(DateTime.utc_now(), 3600, :second),
      "assigned_to_id" => user.id,
      "created_by_id" => user.id,
      "parent_id" => goal.id
    }

    {:ok, child} = Tasks.create_task(column, Map.merge(base, attrs))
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

  defp archive!(schema, id) do
    schema
    |> where(id: ^id)
    |> Repo.update_all(set: [archived_at: DateTime.utc_now(:second)])
  end

  defp forecast_jobs, do: all_enqueued(worker: Worker)

  # A target with one goal of `open` open tasks on its own board, which has
  # completed one task every day around the real UTC today, so the sweep's
  # own clock sees a constant one-a-day sample whichever day it reads.
  defp steady_target!(user, open) do
    column = user |> board_fixture() |> column_fixture()
    target = delivery_target_fixture(user)
    goal = goal_for!(column, target)
    for _ <- 1..open//1, do: task_fixture(column, %{parent_id: goal.id})
    steady_throughput!(column.board_id)
    target
  end

  defp steady_throughput!(board_id) do
    today = Date.utc_today()

    for offset <- -92..1//1 do
      Repo.insert!(%DailyThroughput{
        board_id: board_id,
        day: Date.add(today, offset),
        completed_count: 1
      })
    end
  end

  defp job_args, do: forecast_jobs() |> Enum.map(& &1.args) |> Enum.sort_by(& &1["kind"])

  defp subject_args(%{target: target, program: program}) do
    [%{"kind" => "program", "id" => program.id}, %{"kind" => "target", "id" => target.id}]
  end

  describe "perform/1" do
    test "perform/1 recomputes the target named in the args", %{target: target} do
      assert Forecasts.list_target_forecasts([target.id]) == %{}

      assert :ok = perform_job(Worker, %{"kind" => "target", "id" => target.id})
      assert %{} = Forecasts.list_target_forecasts([target.id])[target.id]
    end

    test "recomputes the program named in the args", %{program: program} do
      assert :ok = perform_job(Worker, %{"kind" => "program", "id" => program.id})
      assert %{} = Forecasts.list_program_forecasts([program.id])[program.id]
    end

    test "an unknown kind or a deleted id completes without raising",
         %{target: target, program: program} do
      assert {:cancel, :invalid_args} = perform_job(Worker, %{"kind" => "board", "id" => 1})

      assert {:cancel, :invalid_args} =
               perform_job(Worker, %{"kind" => "target", "id" => "#{target.id}"})

      assert {:cancel, :invalid_args} = perform_job(Worker, %{"kind" => "target"})

      # Pull the Rug: the subject is gone by the time its job runs.
      assert :ok = perform_job(Worker, %{"kind" => "target", "id" => target.id})
      Repo.delete!(target)
      assert :ok = perform_job(Worker, %{"kind" => "target", "id" => target.id})
      assert Forecasts.list_target_forecasts([target.id]) == %{}

      archive!(Program, program.id)
      assert :ok = perform_job(Worker, %{"kind" => "program", "id" => program.id})
      assert Forecasts.list_program_forecasts([program.id]) == %{}
    end

    test "the worker declares its queue, attempts and debounce uniqueness" do
      opts = Worker.__opts__()

      assert opts[:queue] == :forecasts
      assert opts[:max_attempts] == 3
      assert opts[:unique][:period] == 60
      assert opts[:unique][:keys] == [:kind, :id]
      assert opts[:unique][:states] == [:available, :scheduled]
    end
  end

  describe "enqueue_for_completed_task/1" do
    test "completing a child task enqueues its target and the target's program",
         %{cols: cols, user: user, goal: goal} = ctx do
      child = child!(cols["Doing"], user, goal)
      later = DateTime.add(DateTime.utc_now(), 60, :second)

      assert :ok = Worker.enqueue_for_completed_task(child)

      assert job_args() == subject_args(ctx)

      for job <- forecast_jobs() do
        assert job.queue == "forecasts"
        assert job.state == "scheduled"
        assert_in_delta DateTime.to_unix(job.scheduled_at), DateTime.to_unix(later), 5
      end
    end

    test "a goal enqueues its own target and program", %{goal: goal} = ctx do
      assert :ok = Worker.enqueue_for_completed_task(goal)
      assert job_args() == subject_args(ctx)
    end

    test "a target outside any program enqueues only the target", %{cols: cols, user: user} do
      target = delivery_target_fixture(user)
      goal = goal_for!(cols["Doing"], target)

      cols["Doing"] |> child!(user, goal) |> Worker.enqueue_for_completed_task()

      assert job_args() == [%{"kind" => "target", "id" => target.id}]
    end

    test "an archived program is left out", %{cols: cols, user: user, goal: goal} = ctx do
      archive!(Program, ctx.program.id)

      cols["Doing"] |> child!(user, goal) |> Worker.enqueue_for_completed_task()

      assert job_args() == [%{"kind" => "target", "id" => ctx.target.id}]
    end

    test "a completed task with no parent goal or no target enqueues nothing",
         %{cols: cols, user: user, target: target} do
      orphan = task_fixture(cols["Doing"])
      bare_goal = task_fixture(cols["Doing"], %{type: :goal})
      untargeted_child = child!(cols["Doing"], user, bare_goal)

      archived = delivery_target_fixture(user)
      archived_goal = goal_for!(cols["Doing"], archived)
      archive!(DeliveryTarget, archived.id)

      for task <- [
            orphan,
            bare_goal,
            untargeted_child,
            child!(cols["Doing"], user, archived_goal)
          ] do
        assert :ok = Worker.enqueue_for_completed_task(task)
      end

      assert forecast_jobs() == []
      refute_enqueued(worker: Worker, args: %{"kind" => "target", "id" => target.id})
    end

    test "job args hold only a kind string and an integer id", %{goal: goal} do
      Worker.enqueue_for_completed_task(goal)

      for %{args: args} <- forecast_jobs() do
        assert args |> Map.keys() |> Enum.sort() == ["id", "kind"]
        assert args["kind"] in ["target", "program"]
        assert is_integer(args["id"])
      end
    end

    test "completions within the debounce window enqueue one job per target",
         %{cols: cols, user: user, goal: goal} = ctx do
      first = child!(cols["Doing"], user, goal)
      second = child!(cols["Doing"], user, goal)

      Worker.enqueue_for_completed_task(first)
      Worker.enqueue_for_completed_task(second)
      Worker.enqueue_for_completed_task(first)

      assert job_args() == subject_args(ctx)
    end

    test "a new completion while a recompute is executing schedules another",
         %{goal: goal, target: target} do
      Worker.enqueue_for_completed_task(goal)

      Oban.Job
      |> where([j], fragment("?->>'kind'", j.args) == "target")
      |> Repo.update_all(set: [state: "executing"])

      Worker.enqueue_for_completed_task(goal)

      # all_enqueued/1 lists only available and scheduled jobs, so read every state.
      states =
        Oban.Job
        |> where([j], fragment("?->>'kind'", j.args) == "target")
        |> where([j], fragment("(?->>'id')::bigint", j.args) == ^target.id)
        |> select([j], j.state)
        |> Repo.all()

      assert Enum.sort(states) == ["executing", "scheduled"]
    end

    test "inside a rolled-back transaction it enqueues nothing", %{goal: goal} do
      assert {:error, :rolled_back} =
               AfterCommit.after_commit(fn ->
                 Repo.transaction(fn ->
                   Worker.enqueue_for_completed_task(goal)
                   # Held back until the commit, so not even visible in here.
                   assert forecast_jobs() == []
                   Repo.rollback(:rolled_back)
                 end)
               end)

      assert forecast_jobs() == []
    end

    test "a failing enqueue is logged and never raises" do
      log =
        capture_log(fn ->
          assert :ok = Worker.enqueue_for_completed_task(%Task{type: :goal, id: "not-an-id"})
        end)

      assert log =~ "forecast enqueue failed"
      assert forecast_jobs() == []
    end
  end

  describe "dependent fan-out" do
    defp in_new_program!(user, target), do: in_program!(target, program_fixture(user))

    defp sorted_args, do: Enum.sort_by(job_args(), &{&1["kind"], &1["id"]})

    defp target_args(ids), do: Enum.map(ids, &%{"kind" => "target", "id" => &1})
    defp program_args(ids), do: Enum.map(ids, &%{"kind" => "program", "id" => &1})

    test "subjects_for_task includes transitive dependents and their programs",
         %{cols: cols, user: user, goal: goal, target: target, program: program} do
      # target <- direct <- transitive, and a diamond target <- left/right <- shared.
      direct = in_new_program!(user, delivery_target_fixture(user))
      transitive = delivery_target_fixture(user)
      left = in_program!(delivery_target_fixture(user), program)
      right = delivery_target_fixture(user)
      shared = in_new_program!(user, delivery_target_fixture(user))
      predecessor = delivery_target_fixture(user)
      archived = delivery_target_fixture(user)

      target_dependency_fixture(direct, target)
      target_dependency_fixture(transitive, direct)
      target_dependency_fixture(left, target)
      target_dependency_fixture(right, target)
      target_dependency_fixture(shared, left)
      target_dependency_fixture(shared, right)
      target_dependency_fixture(target, predecessor)
      target_dependency_fixture(archived, target)
      archive!(DeliveryTarget, archived.id)

      child = child!(cols["Doing"], user, goal)

      expected_targets =
        Enum.sort([target.id, direct.id, transitive.id, left.id, right.id, shared.id])

      expected_programs = Enum.sort([program.id, direct.program_id, shared.program_id])

      assert Forecasts.subjects_for_task(child) ==
               Enum.map(expected_targets, &{:target, &1}) ++
                 Enum.map(expected_programs, &{:program, &1})

      assert :ok = Worker.enqueue_for_completed_task(child)

      # The diamond's shared descendant and the shared program are enqueued once.
      assert sorted_args() ==
               program_args(expected_programs) ++ target_args(expected_targets)
    end

    test "a target with no dependents enqueues only itself and its program",
         %{goal: goal, target: target, user: user} = ctx do
      predecessor = delivery_target_fixture(user)
      target_dependency_fixture(target, predecessor)

      assert :ok = Worker.enqueue_for_completed_task(goal)
      assert sorted_args() == subject_args(ctx)
    end

    test "subjects_for_target/1 gives [] for nil and a missing target" do
      assert Forecasts.subjects_for_target(nil) == []
      assert Forecasts.subjects_for_target(-1) == []
    end

    # The program pools the goals of its archived members, so their work and
    # their boards' throughput still move its forecast.
    test "work under an archived target enqueues its active program only",
         %{cols: cols, user: user, target: target, goal: goal, program: program} do
      dependent = in_new_program!(user, delivery_target_fixture(user))
      target_dependency_fixture(dependent, target)
      child = child!(cols["Doing"], user, goal)
      archive!(DeliveryTarget, target.id)

      assert Forecasts.subjects_for_target(target.id) == [{:program, program.id}]
      assert :ok = Worker.enqueue_for_completed_task(child)
      assert job_args() == [%{"kind" => "program", "id" => program.id}]

      Repo.delete_all(Oban.Job)
      archive!(Program, program.id)

      assert :ok = Worker.enqueue_for_completed_task(child)
      assert forecast_jobs() == []
    end

    test "add_dependency enqueues the dependent after commit",
         %{user: user, target: target, program: program} do
      dependent = in_new_program!(user, delivery_target_fixture(user))
      downstream = delivery_target_fixture(user)
      target_dependency_fixture(downstream, dependent)
      scope = Scope.for_user(user)

      assert {:error, :rolled_back} =
               AfterCommit.after_commit(fn ->
                 Repo.transaction(fn ->
                   {:ok, _edge} = Targets.add_dependency(scope, dependent, target.id)
                   assert forecast_jobs() == []
                   Repo.rollback(:rolled_back)
                 end)
               end)

      assert forecast_jobs() == []

      assert {:ok, _edge} = Targets.add_dependency(scope, dependent, target.id)

      # The dependent, what waits on it and its program; never the predecessor.
      assert sorted_args() ==
               program_args([dependent.program_id]) ++
                 target_args(Enum.sort([dependent.id, downstream.id]))

      refute_enqueued(worker: Worker, args: %{"kind" => "target", "id" => target.id})
      refute_enqueued(worker: Worker, args: %{"kind" => "program", "id" => program.id})

      for job <- forecast_jobs() do
        assert job.args |> Map.keys() |> Enum.sort() == ["id", "kind"]
        assert job.state == "scheduled"
      end
    end

    test "a refused add_dependency enqueues nothing", %{user: user, target: target} do
      dependent = delivery_target_fixture(user)
      scope = Scope.for_user(user)
      target_dependency_fixture(target, dependent)

      assert {:error, :cycle} = Targets.add_dependency(scope, dependent, target.id)
      assert {:error, :self_dependency} = Targets.add_dependency(scope, dependent, dependent.id)

      outsider = user_fixture() |> Scope.for_user()
      assert {:error, :not_found} = Targets.add_dependency(outsider, dependent, target.id)

      assert forecast_jobs() == []
    end

    test "remove_dependency enqueues the dependent", %{user: user, target: target} do
      dependent = delivery_target_fixture(user)
      target_dependency_fixture(dependent, target)
      scope = Scope.for_user(user)

      assert {:error, :not_found} = Targets.remove_dependency(scope, dependent, dependent.id)
      assert forecast_jobs() == []

      assert {:ok, _edge} = Targets.remove_dependency(scope, dependent, target.id)
      assert sorted_args() == target_args([dependent.id])
    end
  end

  describe "enqueue_for_boards/1" do
    test "enqueues each target with a goal on the boards, its dependents and programs once",
         %{user: user, board: board, cols: cols, target: target, program: program} do
      goal_for!(cols["Backlog"], target)
      second = user |> board_fixture() |> column_fixture()
      other_target = delivery_target_fixture(user)
      goal_for!(second, other_target)
      dependent = delivery_target_fixture(user)
      target_dependency_fixture(dependent, target)

      # Neither a goal on another board nor an archived target.
      user |> board_fixture() |> column_fixture() |> goal_for!(delivery_target_fixture(user))
      archived = delivery_target_fixture(user)
      goal_for!(second, archived)
      archive!(DeliveryTarget, archived.id)

      assert :ok = Worker.enqueue_for_boards([board.id, second.board_id])

      assert forecast_jobs() |> Enum.map(&{&1.args["kind"], &1.args["id"]}) |> Enum.sort() ==
               Enum.sort([
                 {"target", target.id},
                 {"target", dependent.id},
                 {"target", other_target.id},
                 {"program", program.id}
               ])
    end

    # The program's sample pools the boards of its archived members too.
    test "an archived target enqueues its active program only", ctx do
      archive!(DeliveryTarget, ctx.target.id)
      dependent = delivery_target_fixture(ctx.user)
      target_dependency_fixture(dependent, ctx.target)

      assert :ok = Worker.enqueue_for_boards([ctx.board.id])
      assert job_args() == [%{"kind" => "program", "id" => ctx.program.id}]

      Repo.delete_all(Oban.Job)
      archive!(Program, ctx.program.id)

      assert :ok = Worker.enqueue_for_boards([ctx.board.id])
      assert forecast_jobs() == []
    end

    test "boards with no goal of a target, and no boards, enqueue nothing", %{user: user} do
      column = user |> board_fixture() |> column_fixture()
      task_fixture(column, %{type: :goal})

      assert Forecasts.subjects_for_boards([column.board_id]) == []
      assert :ok = Worker.enqueue_for_boards([column.board_id])
      assert :ok = Worker.enqueue_for_boards([])
      assert forecast_jobs() == []
    end

    test "reads the targets at once and inserts after the commit", ctx do
      in_transaction = fn result ->
        AfterCommit.after_commit(fn ->
          Repo.transaction(fn ->
            :ok = Worker.enqueue_for_boards([ctx.board.id])
            Repo.delete!(ctx.board)
            assert forecast_jobs() == []
            if result == :rolled_back, do: Repo.rollback(result), else: result
          end)
        end)
      end

      assert {:error, :rolled_back} = in_transaction.(:rolled_back)
      assert forecast_jobs() == []

      assert {:ok, :committed} = in_transaction.(:committed)
      assert job_args() == subject_args(ctx)
    end
  end

  describe "enqueue_all_active/0" do
    defp pending!(args), do: args |> Worker.new() |> Oban.insert!()

    defp target_jobs(target_id) do
      Enum.filter(forecast_jobs(), &(&1.args == %{"kind" => "target", "id" => target_id}))
    end

    test "a pending job with a malformed id neither raises nor stops the sweep",
         %{target: target, program: program} do
      for id <- ["abc", "", "1.5", 7.0, "99999999999999999999", %{"x" => 1}, [1], true] do
        pending!(%{"kind" => "target", "id" => id})
        pending!(%{"kind" => "program", "id" => id})
      end

      assert Worker.enqueue_all_active() == 2
      assert [_job] = target_jobs(target.id)
      assert_enqueued(worker: Worker, args: %{"kind" => "program", "id" => program.id})
    end

    test "a pending job whose id is a numeric string does not cover its subject",
         %{target: target} do
      pending!(%{"kind" => "target", "id" => "#{target.id}"})

      Worker.enqueue_all_active()

      assert [_job] = target_jobs(target.id)
    end

    test "the hourly sweep stores chained forecasts for every active target", %{user: user} do
      predecessor = steady_target!(user, 41)
      dependent = steady_target!(user, 1)
      target_dependency_fixture(dependent, predecessor)

      Worker.enqueue_all_active()

      for %{args: %{"kind" => "target"} = args} <- forecast_jobs(),
          do: assert(:ok = perform_job(Worker, args))

      rows = Forecasts.list_target_forecasts([predecessor.id, dependent.id])
      own = Map.fetch!(rows, predecessor.id)
      chained = Map.fetch!(rows, dependent.id)
      today = DateTime.to_date(chained.computed_at)

      assert own.p50_date == own.computed_at |> DateTime.to_date() |> Date.add(40)
      assert own.start_p50_date == nil
      assert chained.start_p50_date == Date.add(today, 40)
      assert chained.p50_date == Date.add(today, 40)
    end

    test "an archived subject with a stored row is enqueued and its row deleted",
         %{target: target, program: program} do
      assert :ok = perform_job(Worker, %{"kind" => "target", "id" => target.id})
      assert :ok = perform_job(Worker, %{"kind" => "program", "id" => program.id})
      archive!(DeliveryTarget, target.id)
      archive!(Program, program.id)

      assert Worker.enqueue_all_active() == 2

      for %{args: args} <- forecast_jobs(), do: assert(:ok = perform_job(Worker, args))

      assert Forecasts.list_target_forecasts([target.id]) == %{}
      assert Forecasts.list_program_forecasts([program.id]) == %{}

      Repo.delete_all(Oban.Job)
      assert Worker.enqueue_all_active() == 0
    end
  end

  describe "completion paths" do
    test "an agent completion that auto-moves to Done enqueues a recompute",
         %{cols: cols, user: user, goal: goal} = ctx do
      child = child!(cols["Doing"], user, goal)

      assert {:ok, completed, _hooks} = Tasks.complete_task(child, user, completion_params())
      assert completed.column_id == cols["Done"].id
      assert job_args() == subject_args(ctx)
    end

    test "an agent completion that moves a needs_review task to Review enqueues a recompute",
         %{cols: cols, user: user, goal: goal} = ctx do
      child = child!(cols["Doing"], user, goal, %{"needs_review" => true})

      assert {:ok, completed, _hooks} = Tasks.complete_task(child, user, completion_params())
      assert completed.column_id == cols["Review"].id
      assert job_args() == subject_args(ctx)
    end

    test "a UI move into or out of Done enqueues a recompute",
         %{cols: cols, user: user, goal: goal} = ctx do
      task = child!(cols["Doing"], user, goal)

      assert {:ok, done} = Tasks.move_task(task, cols["Done"], 0)
      assert job_args() == subject_args(ctx)

      Repo.delete_all(Oban.Job)
      assert {:ok, reopened} = Tasks.move_task(done, cols["Doing"], 0)
      assert job_args() == subject_args(ctx)

      Repo.delete_all(Oban.Job)
      assert {:ok, ready} = Tasks.move_task(reopened, cols["Ready"], 0)
      assert {:ok, _reordered} = Tasks.move_task(ready, cols["Ready"], 0)
      assert forecast_jobs() == []
    end

    test "a review approval enqueues a recompute after commit",
         %{cols: cols, user: user, goal: goal} = ctx do
      task = child!(cols["Review"], user, goal, %{"needs_review" => true})

      {:ok, task} =
        Tasks.update_task(task, %{
          completed_at: DateTime.utc_now(:second),
          completed_by_agent: "Claude"
        })

      scope = Scope.for_user(user)

      assert {:error, :caller_rolled_back} =
               AfterCommit.after_commit(fn ->
                 Repo.transaction(fn ->
                   {:ok, _task} = Reviews.approve_review(scope, task)
                   assert forecast_jobs() == []
                   Repo.rollback(:caller_rolled_back)
                 end)
               end)

      assert forecast_jobs() == []

      assert {:ok, approved} = Reviews.approve_review(scope, task)
      assert Repo.reload!(approved).column_id == cols["Done"].id
      assert job_args() == subject_args(ctx)
    end

    test "completing a predecessor's last task recomputes the dependent's stored forecast",
         %{cols: cols, user: user, board: board} do
      predecessor = delivery_target_fixture(user)
      predecessor_goal = goal_for!(cols["Doing"], predecessor)
      last = child!(cols["Doing"], user, predecessor_goal)

      # One completion every ten days, so even one remaining task holds the
      # dependent's median start past today.
      for offset <- -90..0//10 do
        Repo.insert!(%DailyThroughput{
          board_id: board.id,
          day: Date.add(Date.utc_today(), offset),
          completed_count: 1
        })
      end

      dependent = steady_target!(user, 1)
      target_dependency_fixture(dependent, predecessor)

      assert :ok = perform_job(Worker, %{"kind" => "target", "id" => dependent.id})
      before = Forecasts.list_target_forecasts([dependent.id])[dependent.id]
      assert before.start_p50_date

      assert {:ok, _completed, _hooks} = Tasks.complete_task(last, user, completion_params())
      assert_enqueued(worker: Worker, args: %{"kind" => "target", "id" => dependent.id})

      for %{args: args} <- forecast_jobs(), do: assert(:ok = perform_job(Worker, args))

      recomputed = Forecasts.list_target_forecasts([dependent.id])[dependent.id]
      assert recomputed.start_p50_date == nil
      assert Date.compare(recomputed.p50_date, before.p50_date) == :lt
    end

    test "completing the outside predecessor's work moves the program forecast earlier after the fan-out recompute",
         %{cols: cols, user: user, board: board} do
      predecessor = delivery_target_fixture(user)
      predecessor_goal = goal_for!(cols["Doing"], predecessor)
      last = child!(cols["Doing"], user, predecessor_goal)

      # One completion every ten days, so the outside predecessor holds the
      # waiting member, and so the program, past its pooled finish.
      for offset <- -90..0//10 do
        Repo.insert!(%DailyThroughput{
          board_id: board.id,
          day: Date.add(Date.utc_today(), offset),
          completed_count: 1
        })
      end

      program = program_fixture(user)
      waiting = user |> steady_target!(1) |> in_program!(program)
      target_dependency_fixture(waiting, predecessor)

      assert :ok = perform_job(Worker, %{"kind" => "program", "id" => program.id})
      before = Forecasts.list_program_forecasts([program.id])[program.id]
      assert Date.after?(before.p50_date, Date.utc_today())

      assert {:ok, _completed, _hooks} = Tasks.complete_task(last, user, completion_params())
      assert_enqueued(worker: Worker, args: %{"kind" => "program", "id" => program.id})

      for %{args: args} <- forecast_jobs(), do: assert(:ok = perform_job(Worker, args))

      recomputed = Forecasts.list_program_forecasts([program.id])[program.id]
      assert Date.compare(recomputed.p50_date, before.p50_date) == :lt
    end

    test "a request for changes enqueues nothing", %{cols: cols, user: user, goal: goal} do
      task = child!(cols["Review"], user, goal, %{"needs_review" => true})

      scope = Scope.for_user(user)

      assert {:ok, _task} =
               Reviews.request_changes_review(scope, task, review_notes: "Please fix")

      assert forecast_jobs() == []
    end
  end
end
