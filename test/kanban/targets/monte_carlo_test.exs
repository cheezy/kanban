defmodule Kanban.Targets.MonteCarloTest do
  @moduledoc """
  Deterministic tests for the pure Monte Carlo throughput forecaster: every
  call passes a fixed `:seed`, and most samples are constant so the outcome is
  exact whatever the draws.
  """
  use ExUnit.Case, async: true

  alias Kanban.Targets.MonteCarlo

  @now ~U[2026-07-17 08:00:00Z]
  @today ~D[2026-07-17]
  @seed 42

  describe "forecast/4" do
    test "a constant sample of 5 per day finishes 10 remaining on day index 1" do
      result = MonteCarlo.forecast([5, 5, 5], 10, @now, seed: @seed)

      tomorrow = Date.add(@today, 1)

      assert %{
               p50: ^tomorrow,
               p85: ^tomorrow,
               p95: ^tomorrow,
               trials: 1_000,
               horizon_days: 730,
               beyond_horizon: []
             } = result
    end

    test "remaining equal to one day's throughput finishes today" do
      assert %{p50: @today, p85: @today, p95: @today, beyond_horizon: []} =
               MonteCarlo.forecast([5], 5, @now, seed: @seed)

      assert %{p50: @today, p85: @today, p95: @today} =
               MonteCarlo.forecast([1], 1, @now, seed: @seed)
    end

    test "a sample too slow for the horizon reports nil percentiles listed in beyond_horizon" do
      assert %{p50: nil, p85: nil, p95: nil, beyond_horizon: [:p50, :p85, :p95], horizon_days: 5} =
               MonteCarlo.forecast([1], 10, @now, seed: @seed, horizon_days: 5)
    end

    test "only the percentiles past the horizon are nil" do
      # Three draws in four finish all 10 on day 0; the rest never finish
      # inside a one-day horizon, so p50 lands today and p85/p95 fall beyond.
      assert %{p50: @today, p85: nil, p95: nil, beyond_horizon: [:p85, :p95]} =
               MonteCarlo.forecast([0, 10, 10, 10], 10, @now, seed: @seed, horizon_days: 1)
    end

    test "remaining at the best-day maximum still finishes on the last horizon day; one more is beyond" do
      assert %{p50: last, p95: last, beyond_horizon: []} =
               MonteCarlo.forecast([5], 10, @now, seed: @seed, horizon_days: 2)

      assert last == Date.add(@today, 1)

      assert %{p50: nil, p85: nil, p95: nil, beyond_horizon: [:p50, :p85, :p95]} =
               MonteCarlo.forecast([5], 11, @now, seed: @seed, horizon_days: 2)
    end

    test "a remaining no run of best days could clear is answered beyond the horizon without simulating" do
      huge = Integer.pow(2, 2_000_000)

      {microseconds, result} =
        :timer.tc(fn ->
          MonteCarlo.forecast([1, 0, 3], huge, @now,
            seed: @seed,
            trials: 2_000,
            horizon_days: 730
          )
        end)

      assert %{p50: nil, p85: nil, p95: nil, trials: 2_000, horizon_days: 730} = result
      assert result.beyond_horizon == [:p50, :p85, :p95]
      assert microseconds < 1_000_000
    end

    test "a single non-zero day among many zeros finishes late or beyond the horizon" do
      sample = [1 | List.duplicate(0, 99)]

      result = MonteCarlo.forecast(sample, 3, @now, seed: @seed)

      assert %{p50: %Date{} = p50, p95: p95} = result
      assert Date.diff(p50, @today) > 100
      assert p95 == nil or Date.diff(p95, p50) >= 0
    end

    test "trials and horizon_days are clamped to their caps" do
      assert %{trials: 2_000, horizon_days: 730} =
               MonteCarlo.forecast([5], 10, @now,
                 seed: @seed,
                 trials: 10_000,
                 horizon_days: 10_000
               )

      assert %{trials: 100, horizon_days: 1} =
               MonteCarlo.forecast([5], 10, @now, seed: @seed, trials: 1, horizon_days: 0)

      assert %{trials: 100, horizon_days: 1} =
               MonteCarlo.forecast([5], 10, @now, seed: @seed, trials: -5, horizon_days: -5)

      assert %{trials: 1_500, horizon_days: 30} =
               MonteCarlo.forecast([5], 10, @now, seed: @seed, trials: 1_500, horizon_days: 30)
    end

    test "a negative remaining or a negative daily count raises FunctionClauseError" do
      assert_raise FunctionClauseError, fn ->
        MonteCarlo.forecast([5], -1, @now, seed: @seed)
      end

      assert_raise FunctionClauseError, fn ->
        MonteCarlo.forecast([5, -1, 3], 10, @now, seed: @seed)
      end

      # The sample is validated even when remaining alone would return nil.
      assert_raise FunctionClauseError, fn ->
        MonteCarlo.forecast([-1], 0, @now, seed: @seed)
      end
    end

    test "a missing seed raises KeyError" do
      assert_raise KeyError, fn -> MonteCarlo.forecast([5], 10, @now, []) end
    end

    test "returns nil for an empty sample, remaining 0 or an all-zero sample" do
      assert MonteCarlo.forecast([], 10, @now, seed: @seed) == nil
      assert MonteCarlo.forecast([5, 3], 0, @now, seed: @seed) == nil
      assert MonteCarlo.forecast([0, 0, 0], 10, @now, seed: @seed) == nil
    end

    test "the same seed gives the same result and the process random state is untouched" do
      sample = [0, 1, 2, 3, 8, 0, 4]

      first = MonteCarlo.forecast(sample, 40, @now, seed: 7)
      assert MonteCarlo.forecast(sample, 40, @now, seed: 7) == first

      :rand.seed(:exsss, 1234)
      before = :rand.export_seed()
      MonteCarlo.forecast(sample, 40, @now, seed: 7)
      assert :rand.export_seed() == before

      unseeded =
        Task.async(fn ->
          MonteCarlo.forecast(sample, 40, @now, seed: 7)
          Process.get(:rand_seed)
        end)

      assert Task.await(unseeded) == nil
    end

    test "p50 <= p85 <= p95 and every date is a Date in now's zone" do
      sample = [0, 0, 1, 2, 7, 0, 3, 12, 0, 1]

      %{p50: p50, p85: p85, p95: p95} = MonteCarlo.forecast(sample, 60, @now, seed: @seed)

      for date <- [p50, p85, p95], do: assert(%Date{} = date)
      assert Date.compare(p50, p85) in [:lt, :eq]
      assert Date.compare(p85, p95) in [:lt, :eq]

      # 23:30 in Edmonton is already the 18th in UTC; day 0 is the local 17th.
      late_evening = DateTime.new!(~D[2026-07-17], ~T[23:30:00], "America/Edmonton")

      assert late_evening |> DateTime.shift_zone!("Etc/UTC") |> DateTime.to_date() ==
               ~D[2026-07-18]

      assert %{p50: ~D[2026-07-17], p95: ~D[2026-07-17]} =
               MonteCarlo.forecast([10], 10, late_evening, seed: @seed)
    end
  end

  describe "finish_days/3" do
    test "finish_days returns one entry per trial and is seed-deterministic" do
      sample = [0, 1, 2, 3, 8, 0, 4]

      first = MonteCarlo.finish_days(sample, 40, seed: 7)
      assert length(first) == 1_000
      assert MonteCarlo.finish_days(sample, 40, seed: 7) == first
      refute MonteCarlo.finish_days(sample, 40, seed: 8) == first

      assert length(MonteCarlo.finish_days(sample, 40, seed: 7, trials: 1)) == 100
      assert length(MonteCarlo.finish_days(sample, 40, seed: 7, trials: 1_500)) == 1_500
    end

    test "constant samples give exact finish days, :beyond past the horizon and zeros for nothing left" do
      assert MonteCarlo.finish_days([5], 10, seed: @seed) == List.duplicate(1, 1_000)

      assert MonteCarlo.finish_days([1], 10, seed: @seed, horizon_days: 5) ==
               List.duplicate(:beyond, 1_000)

      assert MonteCarlo.finish_days([5], 0, seed: @seed, trials: 100) == List.duplicate(0, 100)

      huge = Integer.pow(2, 2_000_000)

      assert MonteCarlo.finish_days([1, 0, 3], huge, seed: @seed, trials: 100) ==
               List.duplicate(:beyond, 100)
    end

    test "an empty or all-zero sample with work left returns nil" do
      assert MonteCarlo.finish_days([], 10, seed: @seed) == nil
      assert MonteCarlo.finish_days([0, 0], 10, seed: @seed) == nil
      # No history is never a forecast, even with nothing left.
      assert MonteCarlo.finish_days([], 0, seed: @seed) == nil
      assert MonteCarlo.finish_days([0, 0], 0, seed: @seed, trials: 100) == List.duplicate(0, 100)
    end

    test "raises like forecast/4 on a missing seed or negative input" do
      assert_raise KeyError, fn -> MonteCarlo.finish_days([5], 10, []) end
      assert_raise FunctionClauseError, fn -> MonteCarlo.finish_days([5], -1, seed: @seed) end
      assert_raise FunctionClauseError, fn -> MonteCarlo.finish_days([-1], 1, seed: @seed) end
    end

    test "its percentiles are forecast/4's percentiles" do
      sample = [0, 0, 1, 2, 7, 0, 3, 12, 0, 1]
      forecast = MonteCarlo.forecast(sample, 60, @now, seed: @seed)

      sorted =
        sample
        |> MonteCarlo.finish_days(60, seed: @seed)
        |> Enum.map(fn
          :beyond -> 730
          day -> day
        end)
        |> Enum.sort()

      for {key, p} <- [p50: 50, p85: 85, p95: 95] do
        assert Map.fetch!(forecast, key) == Date.add(@today, MonteCarlo.nearest_rank(sorted, p))
      end
    end
  end

  describe "finish_days_from_start_days/4 and trials/1" do
    test "every start 0 gives finish_days/3's list" do
      sample = [0, 0, 1, 2, 7, 0, 3, 12, 0, 1]
      zeros = List.duplicate(0, 1_000)

      assert MonteCarlo.finish_days_from_start_days(sample, 60, zeros, seed: @seed) ==
               MonteCarlo.finish_days(sample, 60, seed: @seed)
    end

    test "each trial is shifted by its start, and :beyond or the horizon gives :beyond" do
      starts = [0, 3, :beyond, 4 | List.duplicate(10, 96)]

      assert [1, 4, :beyond, :beyond | rest] =
               MonteCarlo.finish_days_from_start_days([5], 10, starts,
                 seed: @seed,
                 trials: 100,
                 horizon_days: 5
               )

      assert rest == List.duplicate(:beyond, 96)
    end

    test "nothing remaining finishes on the start day, and an empty sample is nil" do
      starts = [7 | List.duplicate(0, 99)]

      assert MonteCarlo.finish_days_from_start_days([5], 0, starts, seed: @seed, trials: 100) ==
               starts

      assert MonteCarlo.finish_days_from_start_days([], 3, starts, seed: @seed, trials: 100) ==
               nil

      assert MonteCarlo.finish_days_from_start_days([0], 3, starts, seed: @seed, trials: 100) ==
               nil
    end

    test "a start list of the wrong length or with a bad entry raises" do
      assert_raise ArgumentError, fn ->
        MonteCarlo.finish_days_from_start_days([5], 10, [0], seed: @seed)
      end

      assert_raise FunctionClauseError, fn ->
        MonteCarlo.finish_days_from_start_days([5], 10, List.duplicate(-1, 100),
          seed: @seed,
          trials: 100
        )
      end
    end

    test "trials/1 is the clamped trial count" do
      assert MonteCarlo.trials([]) == 1_000
      assert MonteCarlo.trials(trials: 5) == 100
      assert MonteCarlo.trials(trials: 50_000) == 2_000
      assert MonteCarlo.trials(trials: 250) == 250
    end
  end

  describe "finish_days/3 and forecast_from_start_days/5 together" do
    test "trial i of the dependent starts on trial i's predecessor finish day" do
      predecessor = MonteCarlo.finish_days([0, 1, 2, 3], 20, seed: 11)
      dependent_runs = MonteCarlo.finish_days([0, 1, 2, 3, 8, 0, 4], 40, seed: 7)

      # Trial order, not sorted order: the pairing below depends on it.
      refute predecessor == Enum.sort(predecessor)

      sorted =
        predecessor
        |> Enum.zip_with(dependent_runs, fn start, run -> min(start + run, 730) end)
        |> Enum.sort()

      chained =
        MonteCarlo.forecast_from_start_days([0, 1, 2, 3, 8, 0, 4], 40, @now, predecessor, seed: 7)

      for {key, p} <- [p50: 50, p85: 85, p95: 95] do
        assert Map.fetch!(chained, key) == Date.add(@today, MonteCarlo.nearest_rank(sorted, p))
      end
    end
  end

  describe "forecast_from_start_days/5" do
    test "forecast_from_start_days with zero starts equals forecast/4" do
      cases = [
        {[0, 1, 2, 3, 8, 0, 4], 40, [seed: 7]},
        {[0, 0, 1, 2, 7, 0, 3, 12, 0, 1], 60, [seed: @seed]},
        {[0, 10, 10, 10], 10, [seed: @seed, horizon_days: 1]},
        {[1, 0, 3], Integer.pow(2, 2_000), [seed: @seed, trials: 2_000]},
        {[5], 10, [seed: @seed, trials: 1, horizon_days: 0]},
        {[5, 3], 0, [seed: @seed]},
        {[], 10, [seed: @seed]},
        {[0, 0, 0], 10, [seed: @seed]}
      ]

      for {sample, remaining, opts} <- cases do
        trials = opts |> Keyword.get(:trials, 1_000) |> max(100) |> min(2_000)
        zeros = List.duplicate(0, trials)

        assert MonteCarlo.forecast_from_start_days(sample, remaining, @now, zeros, opts) ==
                 MonteCarlo.forecast(sample, remaining, @now, opts)
      end
    end

    test "a later start shifts every percentile later" do
      sample = [0, 1, 2, 3, 8, 0, 4]
      from_today = MonteCarlo.forecast(sample, 40, @now, seed: 7)

      later =
        MonteCarlo.forecast_from_start_days(sample, 40, @now, List.duplicate(30, 1_000), seed: 7)

      for key <- [:p50, :p85, :p95] do
        assert Map.fetch!(later, key) == from_today |> Map.fetch!(key) |> Date.add(30)
      end

      assert later.beyond_horizon == []
    end

    test "each trial started on day 30 finishes 30 days after the same trial started on day 0" do
      # Every trial of [5] with 10 left finishes on day 1 from a day-0 start, so
      # the 50 trials started on day 30 must all land on day 31.
      starts = List.duplicate(0, 50) ++ List.duplicate(30, 50)
      tomorrow = Date.add(@today, 1)
      day_31 = Date.add(@today, 31)

      assert %{p50: ^tomorrow, p85: ^day_31, p95: ^day_31, beyond_horizon: []} =
               MonteCarlo.forecast_from_start_days([5], 10, @now, starts,
                 seed: @seed,
                 trials: 100
               )

      # With a varied sample, starting only some trials later never moves a
      # percentile earlier, because each trial's own draws are unchanged.
      sample = [0, 1, 2, 3, 8, 0, 4]
      zeros = List.duplicate(0, 100)
      mixed = List.duplicate(30, 30) ++ List.duplicate(0, 70)

      base = MonteCarlo.forecast_from_start_days(sample, 40, @now, zeros, seed: 7, trials: 100)
      shifted = MonteCarlo.forecast_from_start_days(sample, 40, @now, mixed, seed: 7, trials: 100)

      for key <- [:p50, :p85, :p95] do
        comparison = shifted |> Map.fetch!(key) |> Date.compare(Map.fetch!(base, key))
        assert comparison in [:eq, :gt]
      end
    end

    test "a start near the horizon yields beyond_horizon" do
      assert %{p50: nil, p85: nil, p95: nil, beyond_horizon: [:p50, :p85, :p95]} =
               MonteCarlo.forecast_from_start_days([5], 10, @now, List.duplicate(729, 1_000),
                 seed: @seed
               )

      last_day = Date.add(@today, 729)

      assert %{p50: ^last_day, p95: ^last_day, beyond_horizon: []} =
               MonteCarlo.forecast_from_start_days([5], 10, @now, List.duplicate(728, 1_000),
                 seed: @seed
               )

      assert %{p50: ^last_day, beyond_horizon: []} =
               MonteCarlo.forecast_from_start_days([5], 5, @now, List.duplicate(729, 1_000),
                 seed: @seed
               )

      assert %{beyond_horizon: [:p50, :p85, :p95]} =
               MonteCarlo.forecast_from_start_days([5], 0, @now, List.duplicate(730, 100),
                 seed: @seed,
                 trials: 100
               )
    end

    test "a :beyond start makes only that trial beyond the horizon" do
      assert %{p50: nil, beyond_horizon: [:p50, :p85, :p95]} =
               MonteCarlo.forecast_from_start_days([5], 10, @now, List.duplicate(:beyond, 100),
                 seed: @seed,
                 trials: 100
               )

      starts = List.duplicate(0, 50) ++ List.duplicate(:beyond, 50)
      tomorrow = Date.add(@today, 1)

      assert %{p50: ^tomorrow, p85: nil, p95: nil, beyond_horizon: [:p85, :p95]} =
               MonteCarlo.forecast_from_start_days([5], 10, @now, starts,
                 seed: @seed,
                 trials: 100
               )
    end

    test "zero remaining finishes on the start day" do
      day_20 = Date.add(@today, 20)

      assert %{p50: ^day_20, p85: ^day_20, p95: ^day_20, beyond_horizon: []} =
               MonteCarlo.forecast_from_start_days([5], 0, @now, List.duplicate(20, 1_000),
                 seed: @seed
               )

      # An all-zero sample cannot finish work, but with nothing left there is
      # no work to finish: the dependent only waits.
      assert %{p50: ^day_20} =
               MonteCarlo.forecast_from_start_days([0], 0, @now, List.duplicate(20, 1_000),
                 seed: @seed
               )
    end

    test "an empty sample returns nil" do
      starts = List.duplicate(20, 1_000)

      assert MonteCarlo.forecast_from_start_days([], 10, @now, starts, seed: @seed) == nil
      assert MonteCarlo.forecast_from_start_days([], 0, @now, starts, seed: @seed) == nil
      assert MonteCarlo.forecast_from_start_days([0, 0], 10, @now, starts, seed: @seed) == nil
    end

    test "mismatched start_days length raises ArgumentError" do
      for count <- [99, 101, 999, 1_001] do
        assert_raise ArgumentError,
                     ~r/start_days has #{count} entries but the forecast runs 1000 trials/,
                     fn ->
                       MonteCarlo.forecast_from_start_days(
                         [5],
                         10,
                         @now,
                         List.duplicate(0, count),
                         seed: @seed
                       )
                     end
      end

      # The length is checked against the clamped trial count, and before any nil case.
      assert_raise ArgumentError, fn ->
        MonteCarlo.forecast_from_start_days([5], 10, @now, [0], seed: @seed, trials: 1)
      end

      assert_raise ArgumentError, fn ->
        MonteCarlo.forecast_from_start_days([], 0, @now, [0], seed: @seed)
      end
    end

    test "a negative or non-integer start raises FunctionClauseError and a missing seed KeyError" do
      assert_raise FunctionClauseError, fn ->
        MonteCarlo.forecast_from_start_days([5], 10, @now, [-1 | List.duplicate(0, 99)],
          seed: @seed,
          trials: 100
        )
      end

      assert_raise FunctionClauseError, fn ->
        MonteCarlo.forecast_from_start_days([5], 10, @now, [:late | List.duplicate(0, 99)],
          seed: @seed,
          trials: 100
        )
      end

      assert_raise KeyError, fn ->
        MonteCarlo.forecast_from_start_days([5], 10, @now, List.duplicate(0, 1_000), [])
      end
    end

    test "chaining a predecessor's finish days never forecasts earlier and leaves the process random state alone" do
      predecessor = MonteCarlo.finish_days([0, 1, 2, 3], 20, seed: 11)
      sample = [0, 1, 2, 3, 8, 0, 4]

      :rand.seed(:exsss, 1234)
      before = :rand.export_seed()
      chained = MonteCarlo.forecast_from_start_days(sample, 40, @now, predecessor, seed: 7)
      assert :rand.export_seed() == before

      alone = MonteCarlo.forecast(sample, 40, @now, seed: 7)

      for key <- [:p50, :p85, :p95] do
        assert chained |> Map.fetch!(key) |> Date.compare(Map.fetch!(alone, key)) == :gt
      end
    end
  end

  describe "forecast_from_finish_days/3" do
    test "a finish_days/3 list gives exactly the forecast its seed gives" do
      for {daily, remaining, seed} <- [{[0, 1, 3, 2], 25, 7}, {[5, 0, 0, 1], 40, 99}] do
        finish_days = MonteCarlo.finish_days(daily, remaining, seed: seed)

        assert MonteCarlo.forecast_from_finish_days(finish_days, @now, []) ==
                 MonteCarlo.forecast(daily, remaining, @now, seed: seed)
      end
    end

    test "the per-trial later of two lists is forecast from the later days" do
      later = Enum.zip_with([List.duplicate(3, 1_000), List.duplicate(9, 1_000)], &Enum.max/1)

      assert %{p50: p50, p95: p95, beyond_horizon: []} =
               MonteCarlo.forecast_from_finish_days(later, @now, [])

      assert {p50, p95} == {Date.add(@today, 9), Date.add(@today, 9)}
    end

    test ":beyond at a percentile's rank gives nil and lists the percentile" do
      days = List.duplicate(2, 900) ++ List.duplicate(:beyond, 100)

      assert %{p50: p50, p85: p85, p95: nil, beyond_horizon: [:p95]} =
               MonteCarlo.forecast_from_finish_days(days, @now, [])

      assert p50 == Date.add(@today, 2)
      assert p85 == Date.add(@today, 2)
    end

    test "a wrong trial count or a negative day raises" do
      too_few = List.duplicate(1, 10)

      assert_raise ArgumentError, fn ->
        MonteCarlo.forecast_from_finish_days(too_few, @now, [])
      end

      assert_raise FunctionClauseError, fn ->
        MonteCarlo.forecast_from_finish_days([-1 | List.duplicate(1, 999)], @now, [])
      end
    end
  end

  describe "nearest_rank/2" do
    test "takes the nearest rank rounded up, never interpolating earlier" do
      assert MonteCarlo.nearest_rank([0, 1], 50) == 0
      assert MonteCarlo.nearest_rank([0, 1, 2, 3], 50) == 1
      # Interpolation would give 2.55; nearest rank rounds up to the 4th value.
      assert MonteCarlo.nearest_rank([0, 1, 2, 3], 85) == 3
      assert MonteCarlo.nearest_rank([0, 1, 2, 3], 95) == 3
      assert MonteCarlo.nearest_rank([4], 95) == 4
    end

    test "sorted day lists put :beyond last" do
      sorted = Enum.sort([:beyond, 3, :beyond, 1])
      assert sorted == [1, 3, :beyond, :beyond]
      assert MonteCarlo.nearest_rank(sorted, 50) == 3
      assert MonteCarlo.nearest_rank(sorted, 85) == :beyond
    end
  end
end
