defmodule Kanban.Targets.PredecessorEstimates do
  @moduledoc """
  Where a target's lead-time estimate starts when it has predecessors, and
  which predecessor it is waiting on (W3161).

  The stored forecast (`Kanban.Forecasts.Chain`) already starts a dependent
  after its predecessors finish. The lead-time fallback in
  `Kanban.Targets.Progress` must do the same, or a target with a missing or
  stale stored row would show an earlier date than its stored forecast does.
  So, for every estimable target in a batch, this module resolves the
  estimate of each of its incomplete direct predecessors — stored first, then
  lead time, each starting after its own predecessors, through the chain —
  and picks the latest:

    * `:start` is the date the dependent's lead-time estimate counts from,
      or `nil` to count from now, exactly as before dependencies existed.
    * `:waiting_on` is `%{target_id: id, estimate: date}` for the incomplete
      direct predecessor with the latest estimate, or `nil` when every direct
      predecessor is complete or there are none. When no incomplete
      predecessor has an estimate (no stored row and no lead-time sample) it
      names the lowest-id one with a `nil` estimate, and `:start` stays `nil`,
      so the dependent keeps its own lead time.

  Ties go to the lower id. A predecessor is complete, as in
  `Kanban.Forecasts.Chain`, when it is archived or has nothing remaining to
  pace; its own predecessors are then not walked. A target met again while its
  own walk is still open is a cycle — writes refuse one, but stored edges could
  still hold one — and counts as complete, so the walk never loops.

  ## Scope

  Predecessors are loaded unscoped, as the stored forecast is: a predecessor
  the viewer cannot see still moves the date, so every viewer of a target
  gets the same estimate. Nothing about a predecessor is shown from here but
  its id and date: `:waiting_on` never carries a name, and the surfaces that
  read it decide what to show.

  ## Queries

  `load/1` is one recursive edge query for a batch with any estimable target
  and none otherwise, plus, only when some edge names an unarchived
  predecessor, one member-goal query and one child-task query for every
  predecessor at once, whatever the depth or the number of boards.
  `anchors/4` is pure: the caller reads the predecessors' stored dates and
  lead-time sample in the same single queries it reads its own.
  """

  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Targets.Dependencies
  alias Kanban.Targets.Progress
  alias Kanban.Targets.Queries

  @typedoc "An edge from `Kanban.Targets.Dependencies.predecessor_edges/1`."
  @type edge :: {integer(), integer(), boolean()}

  @typedoc "The predecessor a target is waiting on, by id only."
  @type waiting_on :: %{target_id: integer(), estimate: Date.t() | nil}

  @typedoc "Where a target's lead-time estimate starts, and why."
  @type anchor :: %{start: Date.t() | nil, waiting_on: waiting_on() | nil}

  @typedoc "One paced predecessor's estimate given the date it starts from."
  @type estimate_fun :: (Progress.paced(), Date.t() | nil -> Date.t() | nil)

  @no_anchor %{start: nil, waiting_on: nil}

  @doc "The anchor of a target with no incomplete predecessor."
  @spec no_anchor() :: anchor()
  def no_anchor, do: @no_anchor

  @doc """
  The predecessor edges of the estimable targets in `paced` and every
  unarchived predecessor they reach, paced unscoped. `{[], []}` with no query
  when nothing in `paced` is estimable.
  """
  @spec load([Progress.paced()]) :: {[edge()], [Progress.paced()]}
  def load(paced) do
    edges = paced |> estimable_ids() |> Dependencies.predecessor_edges()

    {edges, edges |> unarchived_predecessor_ids() |> pace_predecessors()}
  end

  @doc """
  The anchor of each estimable target in `paced`, keyed by id, walking
  `edges` over the paced `predecessors`. `estimate` gives one predecessor's
  estimate from the date it starts. A target missing from the result has no
  anchor (`no_anchor/0`).
  """
  @spec anchors([Progress.paced()], [edge()], [Progress.paced()], estimate_fun()) ::
          %{integer() => anchor()}
  def anchors(_paced, [], _predecessors, _estimate), do: %{}

  def anchors(paced, edges, predecessors, estimate) when is_function(estimate, 2) do
    graph = graph(edges, predecessors, estimate)

    {anchors, _memo} =
      paced
      |> estimable_ids()
      |> Enum.map_reduce(%{}, fn id, memo ->
        {anchor, memo} = anchor(id, graph, MapSet.new([id]), memo)
        {{id, anchor}, memo}
      end)

    Map.new(anchors)
  end

  defp estimable_ids(paced) do
    paced
    |> Enum.flat_map(fn
      {_subject, _progress, _goals, nil} -> []
      {subject, _progress, _goals, _remaining} -> [subject.id]
    end)
    |> Enum.uniq()
  end

  defp unarchived_predecessor_ids(edges) do
    edges
    |> Enum.flat_map(fn
      {_dependent, _predecessor, true} -> []
      {_dependent, predecessor, false} -> [predecessor]
    end)
    |> Enum.uniq()
  end

  defp pace_predecessors([]), do: []

  defp pace_predecessors(ids) do
    goals_by_target = Queries.list_member_goals_by_target(ids)

    children_by_goal =
      goals_by_target
      |> Map.values()
      |> List.flatten()
      |> Enum.map(& &1.id)
      |> Queries.list_goal_children_including_archived()

    Enum.map(ids, fn id ->
      goals = Map.get(goals_by_target, id, [])

      Progress.pace(
        {%DeliveryTarget{id: id}, Progress.progress_of(goals, children_by_goal), goals}
      )
    end)
  end

  # Each dependent's direct predecessors in id order, the archived ids, and the
  # paced predecessors by id.
  defp graph(edges, predecessors, estimate) do
    %{
      predecessors: direct_predecessors(edges),
      archived: for({_dependent, id, true} <- edges, into: MapSet.new(), do: id),
      paced: Map.new(predecessors, fn {subject, _, _, _} = paced -> {subject.id, paced} end),
      estimate: estimate
    }
  end

  defp direct_predecessors(edges) do
    edges
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {id, ids} -> {id, ids |> Enum.uniq() |> Enum.sort()} end)
  end

  defp anchor(id, graph, open, memo) do
    ids = Map.get(graph.predecessors, id, [])
    {results, memo} = Enum.map_reduce(ids, memo, &resolve(&1, graph, open, &2))

    {ids |> Enum.zip(results) |> latest(), memo}
  end

  defp resolve(id, graph, open, memo) do
    cond do
      Map.has_key?(memo, id) -> {Map.fetch!(memo, id), memo}
      MapSet.member?(open, id) -> {:complete, memo}
      MapSet.member?(graph.archived, id) -> remember(memo, id, :complete)
      true -> resolve_paced(id, Map.get(graph.paced, id), graph, open, memo)
    end
  end

  defp resolve_paced(id, nil, _graph, _open, memo), do: remember(memo, id, :complete)

  defp resolve_paced(id, {_subject, _progress, _goals, nil}, _graph, _open, memo),
    do: remember(memo, id, :complete)

  defp resolve_paced(id, paced, graph, open, memo) do
    {%{start: start}, memo} = anchor(id, graph, MapSet.put(open, id), memo)

    remember(memo, id, {:incomplete, graph.estimate.(paced, start)})
  end

  defp remember(memo, id, result), do: {result, Map.put(memo, id, result)}

  # The incomplete predecessor with the latest estimate, in ascending id order
  # so a tie keeps the lower id; any date beats a nil estimate.
  defp latest(results) do
    results
    |> Enum.reduce(nil, fn
      {id, {:incomplete, estimate}}, best -> later(best, %{target_id: id, estimate: estimate})
      {_id, :complete}, best -> best
    end)
    |> to_anchor()
  end

  defp later(nil, candidate), do: candidate
  defp later(%{estimate: nil}, %{estimate: %Date{}} = candidate), do: candidate

  defp later(%{estimate: %Date{} = best} = current, %{estimate: %Date{} = date} = candidate) do
    if Date.after?(date, best), do: candidate, else: current
  end

  defp later(current, _candidate), do: current

  defp to_anchor(nil), do: @no_anchor

  defp to_anchor(%{estimate: estimate} = waiting_on),
    do: %{start: estimate, waiting_on: waiting_on}
end
