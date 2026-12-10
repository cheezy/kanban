defmodule Kanban.Forecasts.Chain do
  @moduledoc """
  Chains a delivery target's predecessors into its forecast: the per-trial
  day each trial of the target can start, which is the latest finish of its
  direct predecessors in that trial.

  Every incomplete, unarchived ancestor is simulated here, inside the
  dependent's own recompute, with `Kanban.Targets.MonteCarlo.finish_days_from_start_days/4`
  from its own throughput sample, its own remaining work and its own seed,
  starting each trial at the latest finish of its own predecessors in that
  trial. A stored forecast row is never read, so a dependent never chains
  from a row that may be an hour stale, and an ancestor simulated here gives
  the same finish days as its own recompute on the same day.

  The walk is depth first from the target, so every predecessor is simulated
  before its dependents, and memoised by id, so a shared ancestor (a diamond)
  is read and simulated once.

    * An archived predecessor finishes on day `0` and is not read.
    * A predecessor with nothing remaining (`load` answers `:finished`)
      finishes on day `0`; its own predecessors are not walked.
    * A predecessor with no throughput cannot finish: every trial is
      `:beyond`, so its dependents fall beyond the horizon.
    * A target met again while its own walk is still open is a cycle, which
      writes refuse but stored edges could still hold. It finishes on day `0`
      and a warning naming the target id is logged, so the walk never loops.

  Pure apart from that warning: every read goes through the `load` function
  the caller passes, and nothing here reads the clock.
  """

  alias Kanban.Targets.MonteCarlo

  require Logger

  @typedoc "An edge from `Kanban.Targets.predecessor_edges/1`."
  @type edge :: {integer(), integer(), boolean()}

  @typedoc """
  What `load` answers for an ancestor id: `:finished` when nothing remains,
  else its paced remaining count, summed daily throughput sample and seed.
  """
  @type loaded :: :finished | {pos_integer(), [non_neg_integer()], non_neg_integer()}

  @doc """
  The per-trial start days of `target_id` from `edges`, or `nil` when the
  target has no direct predecessor, so its forecast runs exactly as it did
  before dependencies existed. Calls `load` once for each unarchived
  ancestor the walk reaches — a complete one answers `:finished` and its own
  predecessors are not walked.
  """
  @spec start_days(integer(), [edge()], (integer() -> loaded())) ::
          [MonteCarlo.start_day()] | nil
  def start_days(target_id, edges, load) when is_list(edges) and is_function(load, 1) do
    graph = graph(edges)

    case Map.get(graph.predecessors, target_id, []) do
      [] ->
        nil

      predecessors ->
        {finishes, _memo} =
          finish_all(predecessors, graph, load, MapSet.new([target_id]), %{})

        latest(finishes)
    end
  end

  @doc """
  The per-trial latest of `finish_lists`, one list per predecessor: `:beyond`
  when any predecessor is beyond the horizon in that trial. No lists means
  nothing to wait for, so every trial starts on day `0`.
  """
  @spec latest([[MonteCarlo.finish_day()]]) :: [MonteCarlo.start_day()]
  def latest([]), do: zeros()

  # Erlang term order puts atoms after numbers, so max picks :beyond.
  def latest(finish_lists), do: Enum.zip_with(finish_lists, &Enum.max/1)

  @doc """
  The median start date: `today` plus the median start day when that is after
  today, else `nil` — also when the median start is beyond the horizon, or
  when there are no start days.
  """
  @spec start_p50_date([MonteCarlo.start_day()] | nil, Date.t()) :: Date.t() | nil
  def start_p50_date(nil, _today), do: nil

  def start_p50_date(start_days, %Date{} = today) do
    case start_days |> Enum.sort() |> MonteCarlo.nearest_rank(50) do
      day when is_integer(day) and day > 0 -> Date.add(today, day)
      _today_or_beyond -> nil
    end
  end

  # Each dependent's direct predecessors in id order, and the archived ids.
  defp graph(edges) do
    predecessors =
      edges
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {id, ids} -> {id, Enum.sort(ids)} end)

    archived = for {_dependent, id, true} <- edges, into: MapSet.new(), do: id

    %{predecessors: predecessors, archived: archived}
  end

  defp finish_all(ids, graph, load, open, memo) do
    Enum.map_reduce(ids, memo, &finish(&1, graph, load, open, &2))
  end

  defp finish(id, graph, load, open, memo) do
    cond do
      Map.has_key?(memo, id) ->
        {Map.fetch!(memo, id), memo}

      MapSet.member?(open, id) ->
        Logger.warning("target forecast: dependency cycle at target #{id}; treated as finished")
        {zeros(), memo}

      MapSet.member?(graph.archived, id) ->
        remember(memo, id, zeros())

      true ->
        simulate(id, load.(id), graph, load, open, memo)
    end
  end

  defp simulate(id, :finished, _graph, _load, _open, memo), do: remember(memo, id, zeros())

  defp simulate(id, {remaining, daily, seed}, graph, load, open, memo) do
    {finishes, memo} =
      graph.predecessors
      |> Map.get(id, [])
      |> finish_all(graph, load, MapSet.put(open, id), memo)

    days =
      MonteCarlo.finish_days_from_start_days(daily, remaining, latest(finishes), seed: seed) ||
        beyond()

    remember(memo, id, days)
  end

  defp remember(memo, id, days), do: {days, Map.put(memo, id, days)}

  defp zeros, do: List.duplicate(0, MonteCarlo.trials([]))
  defp beyond, do: List.duplicate(:beyond, MonteCarlo.trials([]))
end
