defmodule Kanban.ForecastsTest do
  @moduledoc """
  Tests for `Kanban.Forecasts`: recomputing and storing target and program
  forecasts from the daily throughput rollup, and reading them in bulk.

  Not async: the telemetry and query-count tests attach global handlers.
  """
  use Kanban.DataCase, async: false

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ProgramsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Forecasts
  alias Kanban.Forecasts.Compute
  alias Kanban.Forecasts.ProgramForecast
  alias Kanban.Forecasts.TargetForecast
  alias Kanban.Metrics.DailyThroughput
  alias Kanban.Targets.MonteCarlo
  alias Kanban.Targets.Progress

  @now ~U[2026-07-07 12:00:00.000000Z]
  @today ~D[2026-07-07]
  @event [:kanban, :target, :forecast_computed]

  setup do
    user = user_fixture()

    %{
      user: user,
      column_a: user |> board_fixture() |> column_fixture(),
      column_b: user |> board_fixture() |> column_fixture(),
      column_c: user |> board_fixture() |> column_fixture()
    }
  end

  describe "recompute_target/2" do
    test "recompute_target/2 stores p50, p85 and p95 from the summed daily throughput of the target's boards",
         ctx do
      target = delivery_target_fixture(ctx.user)
      goal_on(ctx.column_a, target, open: 2)
      goal_on(ctx.column_b, target, open: 3)

      rollup(ctx.column_a, %{-1 => 2, -10 => 1, -40 => 3})
      rollup(ctx.column_b, %{-1 => 1, -5 => 4})

      assert {:ok, %TargetForecast{} = forecast} = Forecasts.recompute_target(target.id, @now)

      daily = daily(%{-1 => 3, -10 => 1, -40 => 3, -5 => 4})
      expected = MonteCarlo.forecast(daily, 5, @now, seed: Compute.seed(:target, target.id, @now))

      assert forecast.outcome == "forecast"

      assert {forecast.p50_date, forecast.p85_date, forecast.p95_date} ==
               {expected.p50, expected.p85, expected.p95}

      assert forecast.remaining == 5
      assert forecast.trials == expected.trials
      assert forecast.sample_days == 90
      assert DateTime.compare(forecast.computed_at, @now) == :eq
      assert forecast.start_p50_date == nil
    end

    test "daily counts are summed across boards per day, not concatenated", ctx do
      target = delivery_target_fixture(ctx.user)
      goal_on(ctx.column_a, target, open: 5)
      goal_on(ctx.column_b, target, open: 5)
      # A member-goal board with no rollup rows at all only adds zeros.
      goal_on(ctx.column_c, target, open: 0)

      every_day = Map.new(-90..-1//1, &{&1, 1})
      rollup(ctx.column_a, every_day)
      rollup(ctx.column_b, every_day)

      assert {:ok, forecast} = Forecasts.recompute_target(target.id, @now)

      # Summed: 2 a day, so 10 remaining finish on day index 4. Concatenated
      # (1 a day) would finish on day index 9.
      assert forecast.p50_date == Date.add(@today, 4)
      assert forecast.p95_date == Date.add(@today, 4)
      assert forecast.remaining == 10
    end

    test "the sample window is the 90 complete UTC days ending yesterday", ctx do
      assert Compute.window(@now) == {Date.add(@today, -90), Date.add(@today, -1)}

      target = delivery_target_fixture(ctx.user)
      goal_on(ctx.column_a, target, open: 1)

      # Today's partial day and the 91st day back are both outside the window.
      rollup(ctx.column_a, %{0 => 5, -91 => 5})
      assert {:ok, %{outcome: "no_throughput"}} = Forecasts.recompute_target(target.id, @now)

      rollup(ctx.column_a, %{-90 => 1})
      assert {:ok, %{outcome: "forecast"}} = Forecasts.recompute_target(target.id, @now)

      Repo.delete_all(DailyThroughput)
      rollup(ctx.column_a, %{-1 => 1})
      assert {:ok, %{outcome: "forecast"}} = Forecasts.recompute_target(target.id, @now)
    end

    test "recompute_target/2 for a missing or archived target deletes any stored row and returns :ok",
         ctx do
      target = delivery_target_fixture(ctx.user)
      goal_on(ctx.column_a, target, open: 1)
      assert {:ok, _forecast} = Forecasts.recompute_target(target.id, @now)

      target
      |> Ecto.Changeset.change(archived_at: DateTime.add(@now, -60))
      |> Repo.update!()

      assert :ok = Forecasts.recompute_target(target.id, @now)
      assert Repo.aggregate(TargetForecast, :count) == 0

      # Pull the Rug: the target is deleted between enqueue and recompute.
      gone = delivery_target_fixture(ctx.user)
      assert {:ok, _forecast} = Forecasts.recompute_target(gone.id, @now)
      Repo.delete!(gone)

      assert :ok = Forecasts.recompute_target(gone.id, @now)
      assert Repo.aggregate(TargetForecast, :count) == 0
    end

    test "a target with nothing remaining or no throughput stores a row with nil dates and its outcome",
         ctx do
      done = delivery_target_fixture(ctx.user)
      goal_on(ctx.column_a, done, completed: 2, status: :completed)
      rollup(ctx.column_a, %{-1 => 4})

      assert {:ok, forecast} = Forecasts.recompute_target(done.id, @now)

      assert %{outcome: "nothing_remaining", remaining: 0, trials: nil} = forecast
      assert {forecast.p50_date, forecast.p85_date, forecast.p95_date} == {nil, nil, nil}

      idle = delivery_target_fixture(ctx.user)
      goal_on(ctx.column_b, idle, open: 3)

      assert {:ok, forecast} = Forecasts.recompute_target(idle.id, @now)

      assert %{outcome: "no_throughput", remaining: 3, trials: nil} = forecast
      assert {forecast.p50_date, forecast.p85_date, forecast.p95_date} == {nil, nil, nil}
    end

    test "a target whose remaining work lies past the horizon stores beyond_horizon", ctx do
      target = delivery_target_fixture(ctx.user)
      goal_on(ctx.column_a, target, open: 12)
      rollup(ctx.column_a, %{-1 => 1})

      # 12 remaining at about 1 every 90 days takes some 1,080 days, past the
      # 730-day horizon.
      assert {:ok, forecast} = Forecasts.recompute_target(target.id, @now)
      assert forecast.outcome == "beyond_horizon"
      assert forecast.p50_date == nil
    end

    test "two recomputes of the same target upsert one row", ctx do
      target = delivery_target_fixture(ctx.user)
      goal_on(ctx.column_a, target, open: 1)
      rollup(ctx.column_a, %{-1 => 1})

      assert {:ok, first} = Forecasts.recompute_target(target.id, @now)
      later = DateTime.add(@now, 3600)
      assert {:ok, second} = Forecasts.recompute_target(target.id, later)

      assert Repo.aggregate(TargetForecast, :count) == 1
      assert second.id == first.id
      assert second.inserted_at == first.inserted_at
      assert DateTime.compare(second.computed_at, later) == :eq
      # Same UTC day, same seed: the forecast is stable.
      assert second.p50_date == first.p50_date
    end

    test "a target archived after its row was written loses the row on the next recompute",
         ctx do
      target = delivery_target_fixture(ctx.user)
      other = delivery_target_fixture(ctx.user)
      assert {:ok, _} = Forecasts.recompute_target(target.id, @now)
      assert {:ok, _} = Forecasts.recompute_target(other.id, @now)

      target |> Ecto.Changeset.change(archived_at: @now) |> Repo.update!()

      assert :ok = Forecasts.recompute_target(target.id, @now)

      assert [target.id, other.id] |> Forecasts.list_target_forecasts() |> Map.keys() == [
               other.id
             ]
    end
  end

  # One task a day on every board below, so a target with `n` open tasks
  # finishes on day `n - 1` in every trial and each chained date is exact.
  describe "recompute_target/2 with predecessors" do
    test "a target with no predecessors stores the same forecast as before", ctx do
      target = delivery_target_fixture(ctx.user)
      goal_on(ctx.column_a, target, open: 9)
      rollup(ctx.column_a, %{-1 => 2, -3 => 1, -20 => 5, -60 => 3})
      other = delivery_target_fixture(ctx.user)
      target_dependency_fixture(other, target)

      assert {:ok, forecast} = Forecasts.recompute_target(target.id, @now)

      expected =
        %{-1 => 2, -3 => 1, -20 => 5, -60 => 3}
        |> daily()
        |> MonteCarlo.forecast(9, @now, seed: Compute.seed(:target, target.id, @now))

      assert {forecast.p50_date, forecast.p85_date, forecast.p95_date, forecast.outcome} ==
               {expected.p50, expected.p85, expected.p95, "forecast"}

      assert forecast.start_p50_date == nil
    end

    test "a dependent starts after its predecessor", ctx do
      predecessor = steady_target(ctx.user, 41)
      dependent = steady_target(ctx.user, 1)
      target_dependency_fixture(dependent, predecessor)

      assert {:ok, own} = Forecasts.recompute_target(predecessor.id, @now)
      assert own.p50_date == Date.add(@today, 40)

      assert {:ok, forecast} = Forecasts.recompute_target(dependent.id, @now)
      assert forecast.outcome == "forecast"
      assert forecast.p50_date == Date.add(@today, 40)
      assert forecast.start_p50_date == Date.add(@today, 40)
      assert Date.compare(forecast.start_p50_date, own.p50_date) != :lt
    end

    test "two predecessors start the dependent at the later finish", ctx do
      dependent = steady_target(ctx.user, 1)
      target_dependency_fixture(dependent, steady_target(ctx.user, 11))
      target_dependency_fixture(dependent, steady_target(ctx.user, 31))

      assert {:ok, forecast} = Forecasts.recompute_target(dependent.id, @now)
      assert forecast.start_p50_date == Date.add(@today, 30)
      assert forecast.p50_date == Date.add(@today, 30)
    end

    test "a three-target chain chains through the middle target", ctx do
      [a, b, c] = [
        steady_target(ctx.user, 1),
        steady_target(ctx.user, 6),
        steady_target(ctx.user, 11)
      ]

      target_dependency_fixture(a, b)
      target_dependency_fixture(b, c)

      assert {:ok, forecast} = Forecasts.recompute_target(a.id, @now)
      assert forecast.start_p50_date == Date.add(@today, 15)

      assert {forecast.p50_date, forecast.p95_date} ==
               {Date.add(@today, 15), Date.add(@today, 15)}
    end

    test "complete and archived predecessors do not delay", ctx do
      dependent = steady_target(ctx.user, 4)
      complete = steady_target(ctx.user, 0, completed: 3)
      archived = steady_target(ctx.user, 50)
      archived |> Ecto.Changeset.change(archived_at: @now) |> Repo.update!()
      target_dependency_fixture(dependent, complete)
      target_dependency_fixture(dependent, archived)

      assert {:ok, forecast} = Forecasts.recompute_target(dependent.id, @now)
      assert {forecast.outcome, forecast.p50_date} == {"forecast", Date.add(@today, 3)}
      assert forecast.start_p50_date == nil
    end

    test "a no-throughput predecessor gives beyond_horizon", ctx do
      dependent = steady_target(ctx.user, 2)
      stalled = delivery_target_fixture(ctx.user)
      goal_on(ctx.column_b, stalled, open: 3)
      target_dependency_fixture(dependent, stalled)

      assert {:ok, forecast} = Forecasts.recompute_target(dependent.id, @now)
      assert forecast.outcome == "beyond_horizon"
      assert {forecast.p50_date, forecast.p85_date, forecast.p95_date} == {nil, nil, nil}
      assert forecast.start_p50_date == nil
    end

    test "nothing remaining keeps nothing_remaining", ctx do
      dependent = steady_target(ctx.user, 0, completed: 2)
      target_dependency_fixture(dependent, steady_target(ctx.user, 20))

      assert {:ok, forecast} = Forecasts.recompute_target(dependent.id, @now)
      assert forecast.outcome == "nothing_remaining"
      assert forecast.start_p50_date == nil
    end

    test "start_p50_date is nil when the start is not in the future", ctx do
      dependent = steady_target(ctx.user, 3)
      # One open task at one a day finishes today, day 0.
      target_dependency_fixture(dependent, steady_target(ctx.user, 1))

      assert {:ok, forecast} = Forecasts.recompute_target(dependent.id, @now)
      assert forecast.start_p50_date == nil
      assert forecast.p50_date == Date.add(@today, 2)
    end

    test "the in-chain predecessor p50 equals its own stored p50", ctx do
      predecessor = delivery_target_fixture(ctx.user)
      goal_on(ctx.column_a, predecessor, open: 25)
      rollup(ctx.column_a, %{-1 => 2, -2 => 1, -9 => 4, -30 => 3, -70 => 6})
      # One task at one a day adds no days, so each trial of the dependent
      # finishes on its start: the predecessor's finish in that trial.
      dependent = steady_target(ctx.user, 1)
      target_dependency_fixture(dependent, predecessor)

      assert {:ok, own} = Forecasts.recompute_target(predecessor.id, @now)
      assert {:ok, chained} = Forecasts.recompute_target(dependent.id, @now)

      assert {chained.p50_date, chained.p85_date, chained.p95_date} ==
               {own.p50_date, own.p85_date, own.p95_date}

      assert chained.start_p50_date == own.p50_date
    end

    test "a predecessor on the same board as the dependent still delays it", ctx do
      predecessor = delivery_target_fixture(ctx.user)
      dependent = delivery_target_fixture(ctx.user)
      goal_on(ctx.column_a, predecessor, open: 11)
      goal_on(ctx.column_a, dependent, open: 1)
      rollup(ctx.column_a, ones())
      target_dependency_fixture(dependent, predecessor)

      assert {:ok, forecast} = Forecasts.recompute_target(dependent.id, @now)
      assert forecast.p50_date == Date.add(@today, 10)
    end

    test "a predecessor on boards the dependent's owner cannot see still delays it", ctx do
      stranger = user_fixture()
      predecessor = steady_target(stranger, 21)
      dependent = steady_target(ctx.user, 1)
      target_dependency_fixture(dependent, predecessor)

      assert {:ok, forecast} = Forecasts.recompute_target(dependent.id, @now)
      assert forecast.start_p50_date == Date.add(@today, 20)
    end

    test "a stored cycle does not loop", ctx do
      a = steady_target(ctx.user, 1)
      b = steady_target(ctx.user, 5)
      target_dependency_fixture(a, b)
      target_dependency_fixture(b, a)

      log =
        capture_log(fn ->
          assert {:ok, forecast} = Forecasts.recompute_target(a.id, @now)
          assert forecast.p50_date == Date.add(@today, 4)
        end)

      assert log =~ "dependency cycle at target #{a.id}"
    end

    test "recompute_target query count for a three-target chain", ctx do
      [a, b, c] = [
        steady_target(ctx.user, 1),
        steady_target(ctx.user, 6),
        steady_target(ctx.user, 11)
      ]

      alone = steady_target(ctx.user, 1)
      target_dependency_fixture(a, b)
      target_dependency_fixture(b, c)

      {{:ok, _}, unchained} = count_queries(fn -> Forecasts.recompute_target(alone.id, @now) end)
      {{:ok, _}, chained} = count_queries(fn -> Forecasts.recompute_target(a.id, @now) end)
      {_progress, progress_read} = count_queries(fn -> Progress.member_goal_progress(nil, b) end)

      # Unchained: the target, its progress read, the (empty) edges query,
      # its throughput read and the upsert. The chain adds, per incomplete
      # ancestor, exactly one progress read and one throughput read — and no
      # second edges query, however deep the chain.
      assert progress_read == 3
      assert unchained == 1 + progress_read + 1 + 1 + 1
      assert chained == unchained + 2 * (progress_read + 1)
      assert chained == 15
    end

    test "a diamond's shared ancestor is read once", ctx do
      [a, b, c, d] = [
        steady_target(ctx.user, 1),
        steady_target(ctx.user, 2),
        steady_target(ctx.user, 3),
        steady_target(ctx.user, 4)
      ]

      for {x, y} <- [{a, b}, {a, c}, {b, d}, {c, d}], do: target_dependency_fixture(x, y)

      {{:ok, forecast}, queries} = count_queries(fn -> Forecasts.recompute_target(a.id, @now) end)

      # Three ancestors, each read once: 7 + 3 × 4.
      assert queries == 19
      # d finishes on day 3; c runs 2 more days after it.
      assert forecast.start_p50_date == Date.add(@today, 5)
    end
  end

  describe "recompute_program/2" do
    test "recompute_program/2 pools the boards and remaining work of every member target", ctx do
      program = program_fixture(ctx.user)
      first = member(ctx.user, program)
      second = member(ctx.user, program)
      goal_on(ctx.column_a, first, open: 2)
      # Board A backs both members' goals; it is counted once per day.
      goal_on(ctx.column_a, second, open: 1)
      goal_on(ctx.column_b, second, open: 2)

      rollup(ctx.column_a, %{-1 => 2, -3 => 1})
      rollup(ctx.column_b, %{-1 => 1})

      assert {:ok, %ProgramForecast{} = forecast} = Forecasts.recompute_program(program.id, @now)

      daily = daily(%{-1 => 3, -3 => 1})
      seed = Compute.seed(:program, program.id, @now)
      expected = MonteCarlo.forecast(daily, 5, @now, seed: seed)

      assert forecast.remaining == 5
      assert forecast.outcome == "forecast"

      assert {forecast.p50_date, forecast.p85_date, forecast.p95_date} ==
               {expected.p50, expected.p85, expected.p95}

      # A program whose every member target is done has nothing remaining.
      empty = program_fixture(ctx.user)
      assert {:ok, %{outcome: "nothing_remaining"}} = Forecasts.recompute_program(empty.id, @now)
    end

    test "a missing or archived program deletes its row and returns :ok", ctx do
      program = program_fixture(ctx.user)
      assert {:ok, _} = Forecasts.recompute_program(program.id, @now)

      program |> Ecto.Changeset.change(archived_at: @now) |> Repo.update!()
      assert :ok = Forecasts.recompute_program(program.id, @now)
      assert Repo.aggregate(ProgramForecast, :count) == 0

      gone = program_fixture(ctx.user)
      assert {:ok, _} = Forecasts.recompute_program(gone.id, @now)
      Repo.delete!(gone)

      assert :ok = Forecasts.recompute_program(gone.id, @now)
      assert Repo.aggregate(ProgramForecast, :count) == 0
    end
  end

  describe "recompute_program/2 with dependencies" do
    test "a program without dependencies is unchanged", ctx do
      program = program_fixture(ctx.user)
      first = ctx.user |> steady_target(5) |> join(program)
      second = ctx.user |> steady_target(3) |> join(program)

      # Only complete or archived predecessors, and a member that is itself
      # a predecessor of an outside target: nothing for a member to wait on.
      target_dependency_fixture(first, steady_target(ctx.user, 0, completed: 2))
      archived = steady_target(ctx.user, 30)
      target_dependency_fixture(second, archived)
      archived |> Ecto.Changeset.change(archived_at: @now) |> Repo.update!()
      target_dependency_fixture(steady_target(ctx.user, 4), first)

      assert {:ok, forecast} = Forecasts.recompute_program(program.id, @now)

      expected = pooled_forecast(program, 2, 8)

      assert {forecast.p50_date, forecast.p85_date, forecast.p95_date, forecast.outcome} ==
               {expected.p50, expected.p85, expected.p95, "forecast"}
    end

    test "an outside predecessor delays the program", ctx do
      outside = steady_target(ctx.user, 41)
      program = program_fixture(ctx.user)
      waiting = ctx.user |> steady_target(1) |> join(program)
      _other = ctx.user |> steady_target(3) |> join(program)
      target_dependency_fixture(waiting, outside)

      # Pooled alone the four tasks finish on day 1; the waiting member cannot
      # start until the outside predecessor finishes on day 40.
      assert pooled_forecast(program, 2, 4).p50 == Date.add(@today, 1)

      assert {:ok, forecast} = Forecasts.recompute_program(program.id, @now)
      assert forecast.p50_date == Date.add(@today, 40)
      assert forecast.remaining == 4

      assert {:ok, own} = Forecasts.recompute_target(waiting.id, @now)
      assert Date.compare(forecast.p50_date, own.p50_date) != :lt

      # The predecessor in another program forecasts that program from its
      # own pool: the waiting member's work never reaches it.
      other_program = program_fixture(ctx.user)
      join(outside, other_program)
      assert {:ok, theirs} = Forecasts.recompute_program(other_program.id, @now)
      assert theirs.p50_date == pooled_forecast(other_program, 1, 41).p50
    end

    test "a waiting member on other boards delays the program", ctx do
      program = program_fixture(ctx.user)
      predecessor = ctx.user |> steady_target(21) |> join(program)
      waiting = ctx.user |> steady_target(1) |> join(program)
      target_dependency_fixture(waiting, predecessor)

      # Pooled, 22 tasks at two a day finish on day 10.
      assert pooled_forecast(program, 2, 22).p50 == Date.add(@today, 10)

      assert {:ok, forecast} = Forecasts.recompute_program(program.id, @now)
      assert forecast.p50_date == Date.add(@today, 20)
    end

    test "a same-board chain stays near the pooled p50", ctx do
      program = program_fixture(ctx.user)
      predecessor = member(ctx.user, program)
      waiting = member(ctx.user, program)
      goal_on(ctx.column_a, predecessor, open: 10)
      goal_on(ctx.column_a, waiting, open: 5)
      rollup(ctx.column_a, ones())
      target_dependency_fixture(waiting, predecessor)

      assert {:ok, forecast} = Forecasts.recompute_program(program.id, @now)

      pooled = pooled_forecast(program, 1, 15)
      assert abs(Date.diff(forecast.p50_date, pooled.p50)) <= 1
    end

    test "an outside predecessor with no throughput gives beyond_horizon", ctx do
      program = program_fixture(ctx.user)
      waiting = ctx.user |> steady_target(1) |> join(program)
      stalled = delivery_target_fixture(ctx.user)
      goal_on(ctx.column_c, stalled, open: 2)
      target_dependency_fixture(waiting, stalled)

      assert {:ok, forecast} = Forecasts.recompute_program(program.id, @now)
      assert forecast.outcome == "beyond_horizon"
      assert forecast.p50_date == nil
    end

    test "an archived member never waits on its predecessor", ctx do
      program = program_fixture(ctx.user)
      _active = ctx.user |> steady_target(3) |> join(program)
      # Open work, so only its archiving keeps it from waiting on day 40.
      archived = ctx.user |> steady_target(1) |> join(program)
      target_dependency_fixture(archived, steady_target(ctx.user, 41))
      archived |> Ecto.Changeset.change(archived_at: @now) |> Repo.update!()

      assert {:ok, forecast} = Forecasts.recompute_program(program.id, @now)
      assert forecast.p50_date == pooled_forecast(program, 2, 4).p50
    end

    test "nothing remaining stays nothing_remaining whatever the predecessors", ctx do
      program = program_fixture(ctx.user)
      done = ctx.user |> steady_target(0, completed: 1) |> join(program)
      target_dependency_fixture(done, steady_target(ctx.user, 41))

      assert {:ok, %{outcome: "nothing_remaining", p50_date: nil}} =
               Forecasts.recompute_program(program.id, @now)
    end
  end

  describe "telemetry" do
    test "recompute emits [:kanban, :target, :forecast_computed] with ids and outcome only",
         ctx do
      attach_telemetry(@event)
      program = program_fixture(ctx.user)
      target = member(ctx.user, program)
      goal_on(ctx.column_a, target, open: 1)
      rollup(ctx.column_a, %{-1 => 1})

      Forecasts.recompute_target(target.id, @now)

      assert_receive {:telemetry_event, @event, measurements, metadata}
      assert metadata == %{target_id: target.id, program_id: program.id, outcome: :forecast}
      assert %{count: 1, duration_ms: ms, trials: 1_000} = measurements
      assert is_integer(ms) and ms >= 0
      refute inspect(metadata) =~ target.name

      Forecasts.recompute_program(program.id, @now)

      assert_receive {:telemetry_event, @event, %{count: 1},
                      %{target_id: nil, program_id: program_id, outcome: :forecast}}

      assert program_id == program.id

      lone = delivery_target_fixture(ctx.user)
      Forecasts.recompute_target(lone.id, @now)

      assert_receive {:telemetry_event, @event, %{trials: 0},
                      %{target_id: lone_id, program_id: nil, outcome: :nothing_remaining}}

      assert lone_id == lone.id

      lone |> Ecto.Changeset.change(archived_at: @now) |> Repo.update!()
      Forecasts.recompute_target(lone.id, @now)
      refute_receive {:telemetry_event, @event, _, _}
    end
  end

  describe "list_target_forecasts/1 and list_program_forecasts/1" do
    test "list_target_forecasts/1 and list_program_forecasts/1 read many rows in one query",
         ctx do
      targets = for _ <- 1..3, do: delivery_target_fixture(ctx.user)
      programs = for _ <- 1..2, do: program_fixture(ctx.user)
      Enum.each(targets, &Forecasts.recompute_target(&1.id, @now))
      Enum.each(programs, &Forecasts.recompute_program(&1.id, @now))
      unforecast = delivery_target_fixture(ctx.user)

      target_ids = Enum.map(targets, & &1.id)
      program_ids = Enum.map(programs, & &1.id)

      {by_target, queries} =
        count_queries(fn -> Forecasts.list_target_forecasts([unforecast.id | target_ids]) end)

      assert queries == 1
      assert by_target |> Map.keys() |> Enum.sort() == Enum.sort(target_ids)
      assert Enum.all?(by_target, fn {id, row} -> row.target_id == id end)

      {by_program, queries} =
        count_queries(fn -> Forecasts.list_program_forecasts(program_ids) end)

      assert queries == 1
      assert by_program |> Map.keys() |> Enum.sort() == Enum.sort(program_ids)
      assert Enum.all?(by_program, fn {id, row} -> row.program_id == id end)

      assert {%{}, 0} == count_queries(fn -> Forecasts.list_target_forecasts([]) end)
      assert {%{}, 0} == count_queries(fn -> Forecasts.list_program_forecasts([]) end)
    end
  end

  # A goal of `target` on `column` with `open` open and `completed` completed
  # child tasks.
  defp goal_on(column, target, opts) do
    goal =
      column
      |> task_fixture(%{type: :goal})
      |> Ecto.Changeset.change(
        target_id: target.id,
        status: Keyword.get(opts, :status, :in_progress)
      )
      |> Repo.update!()

    for _ <- 1..Keyword.get(opts, :open, 0)//1, do: task_fixture(column, %{parent_id: goal.id})

    for _ <- 1..Keyword.get(opts, :completed, 0)//1 do
      column
      |> task_fixture(%{parent_id: goal.id})
      |> Ecto.Changeset.change(status: :completed)
      |> Repo.update!()
    end

    goal
  end

  defp member(owner, program) do
    owner
    |> delivery_target_fixture()
    |> Ecto.Changeset.change(program_id: program.id)
    |> Repo.update!()
  end

  defp join(target, program) do
    target |> Ecto.Changeset.change(program_id: program.id) |> Repo.update!()
  end

  # The pooled forecast alone: `remaining` tasks over `boards` steady boards,
  # with the program's own seed.
  defp pooled_forecast(program, boards, remaining) do
    boards
    |> List.duplicate(90)
    |> MonteCarlo.forecast(remaining, @now, seed: Compute.seed(:program, program.id, @now))
  end

  # Rollup rows for the board of `column`, keyed by day offset from today.
  defp rollup(column, counts_by_offset) do
    for {offset, count} <- counts_by_offset do
      Repo.insert!(%DailyThroughput{
        board_id: column.board_id,
        day: Date.add(@today, offset),
        completed_count: count
      })
    end
  end

  # A target of `owner` with one goal of `open` open tasks (and any
  # `completed` ones) on its own new board, which completes one task a day.
  defp steady_target(owner, open, opts \\ []) do
    column = owner |> board_fixture() |> column_fixture()
    target = delivery_target_fixture(owner)
    goal_on(column, target, open: open, completed: Keyword.get(opts, :completed, 0))
    rollup(column, ones())
    target
  end

  defp ones, do: Map.new(-90..-1//1, &{&1, 1})

  # The expected summed sample, oldest first, from day-offset counts.
  defp daily(counts_by_offset), do: Enum.map(-90..-1//1, &Map.get(counts_by_offset, &1, 0))

  defp count_queries(fun) do
    ref = :counters.new(1, [])
    handler_id = "forecasts-qc-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, _metadata, _config -> :counters.add(ref, 1, 1) end,
      nil
    )

    try do
      result = fun.()
      {result, :counters.get(ref, 1)}
    after
      :telemetry.detach(handler_id)
    end
  end
end
