defmodule Kanban.Forecasts.ComputeTest do
  use ExUnit.Case, async: true

  alias Kanban.Forecasts.Compute
  alias Kanban.Forecasts.TargetForecast
  alias Kanban.Targets.MonteCarlo

  @now ~U[2026-07-07 12:00:00Z]

  describe "window/1" do
    test "covers the 90 complete UTC days ending yesterday" do
      assert Compute.window(@now) == {~D[2026-04-08], ~D[2026-07-06]}
      {from, to} = Compute.window(@now)
      assert Date.diff(to, from) + 1 == Compute.sample_days()
    end

    test "reads the day in UTC, not in now's own zone" do
      # 2026-07-07 01:00 in Tokyo is still 2026-07-06 in UTC.
      tokyo = DateTime.shift_zone!(~U[2026-07-06 16:00:00Z], "Asia/Tokyo")
      assert Compute.window(tokyo) == {~D[2026-04-07], ~D[2026-07-05]}
    end
  end

  describe "sum_daily/1" do
    test "sums every board's count for the same day" do
      assert Compute.sum_daily(%{1 => [1, 0, 2], 2 => [3, 4, 0]}) == [4, 4, 2]
    end

    test "is empty for no boards" do
      assert Compute.sum_daily(%{}) == []
    end
  end

  describe "seed/3" do
    test "is stable within a UTC day and differs by kind, id and day" do
      seed = Compute.seed(:target, 1, @now)

      assert seed == Compute.seed(:target, 1, DateTime.add(@now, 3600))
      assert seed == :erlang.phash2({:target, 1, "2026-07-07"})
      refute seed == Compute.seed(:program, 1, @now)
      refute seed == Compute.seed(:target, 2, @now)
      refute seed == Compute.seed(:target, 1, DateTime.add(@now, 86_400))
    end
  end

  describe "attrs/4" do
    test "nothing remaining stores nil dates and a zero remaining" do
      assert Compute.attrs(nil, [], @now, 1) == %{
               p50_date: nil,
               p85_date: nil,
               p95_date: nil,
               trials: nil,
               outcome: "nothing_remaining",
               remaining: 0,
               sample_days: 90,
               computed_at: @now
             }
    end

    test "an all-zero sample is no_throughput" do
      assert %{outcome: "no_throughput", remaining: 4, p50_date: nil, trials: nil} =
               Compute.attrs(4, [0, 0, 0], @now, 1)
    end

    test "a forecast copies MonteCarlo's dates and trials" do
      expected = MonteCarlo.forecast([1, 2, 3], 6, @now, seed: 7)

      assert %{outcome: "forecast", remaining: 6} = attrs = Compute.attrs(6, [1, 2, 3], @now, 7)

      assert {attrs.p50_date, attrs.p85_date, attrs.p95_date} ==
               {expected.p50, expected.p85, expected.p95}

      assert attrs.trials == expected.trials
    end

    test "a percentile past the horizon is beyond_horizon" do
      assert %{outcome: "beyond_horizon", p50_date: nil} =
               Compute.attrs(10_000, [1], @now, 7)
    end
  end

  describe "program_attrs/5" do
    test "no chain, an all-zero chain or a chain earlier than the pool give attrs/4" do
      daily = [0, 1, 3, 2]
      expected = Compute.attrs(12, daily, @now, 5)

      assert Compute.program_attrs(12, daily, @now, 5, nil) == expected
      assert Compute.program_attrs(12, daily, @now, 5, List.duplicate(0, 1_000)) == expected
    end

    test "a chain later than the pool gives the later dates" do
      attrs = Compute.program_attrs(2, [1], @now, 5, List.duplicate(30, 1_000))

      assert {attrs.p50_date, attrs.p95_date, attrs.outcome, attrs.remaining} ==
               {~D[2026-08-06], ~D[2026-08-06], "forecast", 2}
    end

    test "a chain beyond the horizon gives beyond_horizon" do
      attrs = Compute.program_attrs(2, [1], @now, 5, List.duplicate(:beyond, 1_000))
      assert {attrs.p50_date, attrs.outcome} == {nil, "beyond_horizon"}
    end

    test "nothing remaining or no throughput keep their outcomes whatever the chain" do
      chain = List.duplicate(30, 1_000)

      assert Compute.program_attrs(nil, [1], @now, 5, chain).outcome == "nothing_remaining"
      assert Compute.program_attrs(3, [], @now, 5, chain).outcome == "no_throughput"
      assert Compute.program_attrs(3, [0, 0], @now, 5, chain).outcome == "no_throughput"
    end
  end

  describe "attrs/5" do
    test "nil start days give exactly attrs/4" do
      assert Compute.attrs(6, [1, 2, 3], @now, 7, nil) == Compute.attrs(6, [1, 2, 3], @now, 7)
      assert Compute.attrs(nil, [], @now, 7, nil) == Compute.attrs(nil, [], @now, 7)
    end

    test "start days shift the forecast, and nothing remaining ignores them" do
      starts = List.duplicate(20, 1_000)

      assert %{outcome: "forecast", p50_date: ~D[2026-07-28], remaining: 6} =
               Compute.attrs(6, [5], @now, 7, starts)

      assert %{outcome: "nothing_remaining", p50_date: nil} =
               Compute.attrs(nil, [5], @now, 7, starts)
    end

    test ":beyond starts are beyond_horizon and no sample is no_throughput" do
      beyond = List.duplicate(:beyond, 1_000)

      assert %{outcome: "beyond_horizon", p50_date: nil} = Compute.attrs(6, [5], @now, 7, beyond)
      assert %{outcome: "no_throughput"} = Compute.attrs(6, [], @now, 7, beyond)
    end
  end

  describe "TargetForecast.changeset/2" do
    test "casts start_p50_date, which is optional" do
      attrs = nil |> Compute.attrs([], @now, 1) |> Map.put(:target_id, 1)

      changeset =
        TargetForecast.changeset(
          %TargetForecast{},
          Map.put(attrs, :start_p50_date, ~D[2026-08-01])
        )

      assert changeset.valid?
      assert Ecto.Changeset.get_change(changeset, :start_p50_date) == ~D[2026-08-01]
    end
  end

  describe "changeset validation" do
    test "accepts a computed row and rejects an unknown outcome or negative counts" do
      attrs = nil |> Compute.attrs([], @now, 1) |> Map.put(:target_id, 1)

      assert TargetForecast.changeset(%TargetForecast{}, attrs).valid?

      changeset =
        TargetForecast.changeset(%TargetForecast{}, %{attrs | outcome: "maybe", remaining: -1})

      refute changeset.valid?
      assert Keyword.has_key?(changeset.errors, :outcome)
      assert Keyword.has_key?(changeset.errors, :remaining)
      refute TargetForecast.changeset(%TargetForecast{}, %{}).valid?
    end
  end
end
