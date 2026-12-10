defmodule Kanban.Forecasts.ProgramChainTest do
  @moduledoc """
  Tests for `Kanban.Forecasts.ProgramChain` with a fake loader, so which
  members wait and the per-trial critical path are checked with no database.
  One task a day finishes `n` remaining tasks on day `n - 1`.
  """
  use ExUnit.Case, async: true

  alias Kanban.Forecasts.ProgramChain

  @trials 1_000

  defp loader(by_id) do
    test = self()

    fn id ->
      send(test, {:loaded, id})
      Map.get(by_id, id, :finished)
    end
  end

  defp days(n), do: List.duplicate(n, @trials)
  defp one_a_day(remaining), do: {remaining, [1], 1}

  describe "finish_days/3" do
    test "no edges gives nil and loads nothing" do
      assert ProgramChain.finish_days([1, 2], [], loader(%{})) == nil
      refute_received {:loaded, _}
    end

    test "only finished or archived predecessors give nil" do
      edges = [{1, 10, false}, {2, 11, true}]
      assert ProgramChain.finish_days([1, 2], edges, loader(%{11 => one_a_day(5)})) == nil
      assert_received {:loaded, 10}
      refute_received {:loaded, 11}
    end

    test "a member waiting on an outside predecessor finishes after it" do
      edges = [{1, 10, false}]
      by_id = %{1 => one_a_day(3), 10 => one_a_day(41)}

      # Day 40 for the predecessor, then three more tasks: day 42.
      assert ProgramChain.finish_days([1, 2], edges, loader(by_id)) == days(42)
    end

    test "two waiting members give the per-trial later finish" do
      edges = [{1, 10, false}, {2, 11, false}]
      by_id = %{1 => one_a_day(1), 2 => one_a_day(1), 10 => one_a_day(6), 11 => one_a_day(21)}

      assert ProgramChain.finish_days([1, 2], edges, loader(by_id)) == days(20)
    end

    test "a member that is a predecessor of another member chains through it" do
      edges = [{2, 1, false}]
      by_id = %{1 => one_a_day(21), 2 => one_a_day(1)}

      assert ProgramChain.finish_days([1, 2], edges, loader(by_id)) == days(20)
    end

    test "edges of targets outside the members never make a member wait" do
      edges = [{99, 10, false}]
      assert ProgramChain.finish_days([1], edges, loader(%{10 => one_a_day(5)})) == nil
      refute_received {:loaded, _}
    end

    test "each direct predecessor is loaded once" do
      edges = [{1, 10, false}, {2, 10, false}]
      by_id = %{1 => one_a_day(1), 2 => one_a_day(1), 10 => one_a_day(6)}

      assert ProgramChain.finish_days([1, 2], edges, loader(by_id)) == days(5)
      assert_received {:loaded, 10}
      refute_received {:loaded, 10}
    end
  end
end
