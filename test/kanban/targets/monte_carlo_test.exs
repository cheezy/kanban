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

  describe "nearest_rank/2" do
    test "takes the nearest rank rounded up, never interpolating earlier" do
      assert MonteCarlo.nearest_rank([0, 1], 50) == 0
      assert MonteCarlo.nearest_rank([0, 1, 2, 3], 50) == 1
      # Interpolation would give 2.55; nearest rank rounds up to the 4th value.
      assert MonteCarlo.nearest_rank([0, 1, 2, 3], 85) == 3
      assert MonteCarlo.nearest_rank([0, 1, 2, 3], 95) == 3
      assert MonteCarlo.nearest_rank([4], 95) == 4
    end
  end
end
