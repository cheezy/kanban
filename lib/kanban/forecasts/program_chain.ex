defmodule Kanban.Forecasts.ProgramChain do
  @moduledoc """
  The critical path of a program: the per-trial latest chained finish of the
  member targets that wait on an incomplete predecessor, in or out of the
  program. `Kanban.Forecasts.Compute.program_attrs/5` takes, trial by trial,
  the later of that and the pooled finish.

  The pooled forecast already behaves like work in series when a member and
  its predecessor share boards, but it is too early when the waiting member's
  boards differ from its predecessor's, or when the predecessor sits outside
  the program, whose work is never in the pool. Each waiting member is
  simulated as `Kanban.Forecasts.Chain` simulates a target's ancestors: from
  its own boards, remaining work and seed, starting each trial on the latest
  finish of its own predecessors, so its chained finish matches its own
  stored row. The predecessor's work is never added to the pool.

  A member counts only when at least one direct, unarchived predecessor is
  incomplete (`load` does not answer `:finished`). Never every member: a
  program whose members wait on nothing gives `nil`, and its forecast stays
  exactly the pooled one.

  Pure: every read goes through the `load` function the caller passes, and
  each direct predecessor is loaded once.
  """

  alias Kanban.Forecasts.Chain
  alias Kanban.Targets.MonteCarlo

  # The program walks the chain as a virtual target whose predecessors are its
  # waiting members. Target ids are positive, so 0 never collides with one.
  @program_node 0

  @doc """
  The per-trial latest chained finish of the members in `member_ids` that
  wait on an incomplete predecessor, from `edges` (the members' predecessor
  closure from `Kanban.Targets.predecessor_edges/1`), or `nil` when no
  member waits.
  """
  @spec finish_days([integer()], [Chain.edge()], (integer() -> Chain.loaded())) ::
          [MonteCarlo.finish_day()] | nil
  def finish_days(member_ids, edges, load) when is_list(member_ids) and is_function(load, 1) do
    direct = direct_predecessors(member_ids, edges)
    loaded = load_all(direct, load)

    case waiting(direct, loaded) do
      [] -> nil
      waiting -> chain(waiting, edges, loaded, load)
    end
  end

  # Each direct predecessor, loaded once.
  defp load_all(direct, load) do
    direct |> Map.values() |> List.flatten() |> Enum.uniq() |> Map.new(&{&1, load.(&1)})
  end

  # The program node waits on every waiting member; the members' own walks
  # reuse what is already loaded.
  defp chain(waiting, edges, loaded, load) do
    program_edges = Enum.map(waiting, &{@program_node, &1, false})
    load_once = &Map.get_lazy(loaded, &1, fn -> load.(&1) end)

    Chain.start_days(@program_node, program_edges ++ edges, load_once)
  end

  # Each member's unarchived direct predecessors.
  defp direct_predecessors(member_ids, edges) do
    members = MapSet.new(member_ids)

    for {dependent, predecessor, false} <- edges,
        MapSet.member?(members, dependent),
        reduce: %{} do
      acc -> Map.update(acc, dependent, [predecessor], &[predecessor | &1])
    end
  end

  # The members with at least one incomplete direct predecessor, in id order.
  defp waiting(direct, loaded) do
    for {member, predecessors} <- direct,
        Enum.any?(predecessors, &(Map.fetch!(loaded, &1) != :finished)) do
      member
    end
    |> Enum.sort()
  end
end
