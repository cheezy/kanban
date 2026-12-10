defmodule Kanban.Forecasts.ChainTest do
  @moduledoc """
  Tests for `Kanban.Forecasts.Chain` with a fake loader, so the walk, the
  memo, the cycle guard and the per-trial maths are checked with no database.
  Constant samples make every finish day exact: one task a day finishes `n`
  remaining tasks on day `n - 1`.
  """
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Kanban.Forecasts.Chain
  alias Kanban.Targets.MonteCarlo

  @trials 1_000
  @today ~D[2026-07-07]

  # A loader that reports each call to the test process and answers from
  # `by_id`, `:finished` for any id it does not know.
  defp loader(by_id) do
    test = self()

    fn id ->
      send(test, {:loaded, id})
      Map.get(by_id, id, :finished)
    end
  end

  defp days(n), do: List.duplicate(n, @trials)
  defp one_a_day(remaining), do: {remaining, [1], 1}

  describe "start_days/3" do
    test "no direct predecessor gives nil and loads nothing" do
      assert Chain.start_days(1, [{2, 3, false}], loader(%{})) == nil
      refute_received {:loaded, _}
    end

    test "a dependent starts on its predecessor's finish day" do
      assert Chain.start_days(1, [{1, 2, false}], loader(%{2 => one_a_day(41)})) == days(40)
    end

    test "two predecessors start each trial at the later finish" do
      edges = [{1, 2, false}, {1, 3, false}]
      load = loader(%{2 => one_a_day(11), 3 => one_a_day(31)})

      assert Chain.start_days(1, edges, load) == days(30)
    end

    test "a chain walks through the middle target" do
      # 1 depends on 2, 2 on 3: 3 finishes on day 10, 2 runs 6 more days.
      edges = [{1, 2, false}, {2, 3, false}]
      load = loader(%{2 => one_a_day(6), 3 => one_a_day(11)})

      assert Chain.start_days(1, edges, load) == days(15)
    end

    test "a diamond's shared ancestor is loaded and simulated once" do
      edges = [{1, 2, false}, {1, 3, false}, {2, 4, false}, {3, 4, false}]
      load = loader(%{2 => one_a_day(3), 3 => one_a_day(5), 4 => one_a_day(11)})

      assert Chain.start_days(1, edges, load) == days(14)

      for id <- [2, 3, 4], do: assert_received({:loaded, ^id})
      refute_received {:loaded, 4}
    end

    test "archived and finished predecessors finish on day 0, and their ancestors are not read" do
      edges = [{1, 2, true}, {1, 3, false}, {2, 4, false}, {3, 5, false}]
      load = loader(%{4 => one_a_day(50), 5 => one_a_day(50)})

      assert Chain.start_days(1, edges, load) == days(0)
      assert_received {:loaded, 3}
      refute_received {:loaded, 2}
      refute_received {:loaded, 4}
      refute_received {:loaded, 5}
    end

    test "a predecessor with no throughput is beyond the horizon in every trial" do
      load = loader(%{2 => {5, [], 1}})

      assert Chain.start_days(1, [{1, 2, false}], load) == days(:beyond)
    end

    test "a stored cycle is treated as finished and logs a warning with the id only" do
      edges = [{1, 2, false}, {2, 3, false}, {3, 2, false}]
      load = loader(%{2 => one_a_day(4), 3 => one_a_day(2)})

      log = capture_log(fn -> assert Chain.start_days(1, edges, load) == days(4) end)

      assert log =~ "dependency cycle at target 2"
    end

    test "a cycle back to the target itself does not loop" do
      edges = [{1, 2, false}, {2, 1, false}]

      log =
        capture_log(fn ->
          assert Chain.start_days(1, edges, loader(%{2 => one_a_day(3)})) == days(2)
        end)

      assert log =~ "dependency cycle at target 1"
    end

    test "an in-chain predecessor's finish days are its own finish_days/3" do
      sample = [0, 0, 1, 2, 7, 0, 3, 12, 0, 1]
      load = loader(%{2 => {60, sample, 99}})

      assert Chain.start_days(1, [{1, 2, false}], load) ==
               MonteCarlo.finish_days(sample, 60, seed: 99)
    end
  end

  describe "latest/1" do
    test "no lists means every trial starts on day 0" do
      assert Chain.latest([]) == days(0)
    end

    test "takes the per-trial latest, and :beyond wins" do
      assert Chain.latest([[1, 5, :beyond], [3, 2, 9]]) == [3, 5, :beyond]
    end
  end

  describe "start_p50_date/2" do
    test "is the median start when it is after today" do
      assert Chain.start_p50_date([0, 4, 4, 9], @today) == Date.add(@today, 4)
    end

    test "is nil for no starts, a median of today, or a median beyond the horizon" do
      assert Chain.start_p50_date(nil, @today) == nil
      assert Chain.start_p50_date([0, 0, 3], @today) == nil
      assert Chain.start_p50_date([2, :beyond, :beyond], @today) == nil
    end
  end
end
