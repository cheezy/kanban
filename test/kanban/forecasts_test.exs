defmodule Kanban.ForecastsTest do
  @moduledoc """
  Tests for `Kanban.Forecasts`: recomputing and storing target and program
  forecasts from the daily throughput rollup, and reading them in bulk.

  Not async: the telemetry and query-count tests attach global handlers.
  """
  use Kanban.DataCase, async: false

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
