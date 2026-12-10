defmodule Kanban.Targets.PredecessorEstimatesTest do
  @moduledoc """
  Pure tests of the predecessor walk in `Kanban.Targets.PredecessorEstimates.anchors/4`:
  no database, the estimate of each predecessor supplied by a function of its
  own date and the date it starts from. `load/1` is covered through
  `Kanban.Targets` in `progress_predecessors_test.exs`.
  """
  use ExUnit.Case, async: true

  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Targets.PredecessorEstimates

  @today ~D[2026-07-17]

  # A paced tuple whose remaining count stands in for its lead-time days: the
  # estimate function below adds it to its start (or to today).
  defp paced(id, remaining), do: {%DeliveryTarget{id: id}, [], [], remaining}

  defp estimate({_target, _progress, _goals, remaining}, start),
    do: Date.add(start || @today, remaining)

  defp anchors(paced, edges, predecessors, fun \\ &estimate/2),
    do: PredecessorEstimates.anchors(paced, edges, predecessors, fun)

  describe "anchors/4" do
    test "no edges gives no anchors" do
      assert anchors([paced(1, 3)], [], []) == %{}
    end

    test "a direct incomplete predecessor anchors the dependent at its estimate" do
      result = anchors([paced(1, 3)], [{1, 2, false}], [paced(2, 5)])

      assert result == %{
               1 => %{
                 start: Date.add(@today, 5),
                 waiting_on: %{target_id: 2, estimate: Date.add(@today, 5)}
               }
             }
    end

    test "waiting_on is the latest incomplete predecessor" do
      result =
        anchors([paced(1, 3)], [{1, 2, false}, {1, 3, false}, {1, 4, false}], [
          paced(2, 5),
          paced(3, 9),
          paced(4, nil)
        ])

      assert result[1].waiting_on == %{target_id: 3, estimate: Date.add(@today, 9)}
      assert result[1].start == Date.add(@today, 9)
    end

    test "a tie goes to the lower id" do
      result = anchors([paced(1, 3)], [{1, 7, false}, {1, 4, false}], [paced(7, 2), paced(4, 2)])

      assert result[1].waiting_on.target_id == 4
    end

    test "waiting_on is nil with no or only complete predecessors" do
      result =
        anchors(
          [paced(1, 3), paced(5, 2)],
          [{1, 2, false}, {1, 3, true}],
          [paced(2, nil)]
        )

      assert result[1] == PredecessorEstimates.no_anchor()
      assert result[5] == PredecessorEstimates.no_anchor()
    end

    test "an archived predecessor is complete and is not estimated" do
      fun = fn _paced, _start -> flunk("an archived predecessor must not be estimated") end

      # Paced with work left, so only the archived flag keeps it unestimated.
      assert anchors([paced(1, 3)], [{1, 2, true}], [paced(2, 4)], fun)[1] ==
               PredecessorEstimates.no_anchor()
    end

    test "a target with nothing remaining gets no anchor" do
      assert anchors([paced(1, nil)], [{1, 2, false}], [paced(2, 5)]) == %{}
    end

    test "the chain is walked: a predecessor starts after its own predecessor" do
      # 1 <- 2 <- 3: 3 finishes today + 4, 2 starts there and takes 5 days.
      result = anchors([paced(1, 3)], [{1, 2, false}, {2, 3, false}], [paced(2, 5), paced(3, 4)])

      assert result[1].waiting_on == %{target_id: 2, estimate: Date.add(@today, 9)}
    end

    test "a diamond estimates the shared ancestor once" do
      # 1 <- 2, 1 <- 3, 2 <- 4, 3 <- 4
      edges = [{1, 2, false}, {1, 3, false}, {2, 4, false}, {3, 4, false}]
      counter = :counters.new(1, [])

      fun = fn {target, _, _, _} = paced, start ->
        if target.id == 4, do: :counters.add(counter, 1, 1)
        estimate(paced, start)
      end

      result = anchors([paced(1, 1)], edges, [paced(2, 2), paced(3, 3), paced(4, 4)], fun)

      assert result[1].waiting_on == %{target_id: 3, estimate: Date.add(@today, 7)}
      assert :counters.get(counter, 1) == 1
    end

    test "a stored cycle ends the walk instead of looping" do
      # 1 <- 2 <- 3 <- 2: met again while open, 2 counts as complete for 3.
      edges = [{1, 2, false}, {2, 3, false}, {3, 2, false}]

      result = anchors([paced(1, 1)], edges, [paced(2, 2), paced(3, 3)])

      assert result[1].waiting_on == %{target_id: 2, estimate: Date.add(@today, 5)}
    end

    test "a predecessor with no estimate is still reported, and the start stays nil" do
      fun = fn
        {%{id: 2}, _, _, _}, _start -> nil
        paced, start -> estimate(paced, start)
      end

      result = anchors([paced(1, 3)], [{1, 2, false}], [paced(2, 5)], fun)

      assert result[1] == %{start: nil, waiting_on: %{target_id: 2, estimate: nil}}
    end

    test "any date beats a nil estimate" do
      fun = fn
        {%{id: 2}, _, _, _}, _start -> nil
        paced, start -> estimate(paced, start)
      end

      result =
        anchors([paced(1, 3)], [{1, 2, false}, {1, 3, false}], [paced(2, 5), paced(3, 1)], fun)

      assert result[1].waiting_on == %{target_id: 3, estimate: Date.add(@today, 1)}
    end

    test "a predecessor missing from the loaded set counts as complete" do
      assert anchors([paced(1, 3)], [{1, 2, false}], [])[1] == PredecessorEstimates.no_anchor()
    end
  end
end
