defmodule Kanban.Targets.AppDependencies do
  @moduledoc """
  The dependencies of the app's target rows (`GET /api/me/targets` and `GET
  /api/me/targets/:id`, W3165): each target's direct predecessors the person
  can view, how many they cannot, and the predecessor its estimate waits on.

  It answers for a whole list at once: one query for the direct edges, one for
  visibility (`Kanban.Targets.viewable_target_ids/2`), and one
  `Kanban.Targets.Progress.summarize_targets/3` call for the predecessors
  whose status and estimate the caller does not already hold (`known`). The
  number of rows adds no query; each distinct predecessor that is not itself a
  row of the list adds the queries its own summary costs.

  Visibility follows `Kanban.Targets.Dependencies`: a predecessor is listed
  only when the person can view it, and only the count of the hidden ones
  ever leaves this module, never their ids or names. `waiting_on/2` names the
  predecessor a target waits on only when it is one of the visible ones.

  `Kanban.Targets.AppTargets` calls it directly, as it calls
  `Kanban.Targets.DeliveryRollup`, so `Kanban.Targets` does not grow.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.Scope
  alias Kanban.Repo
  alias Kanban.Targets
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Targets.PredecessorEstimates
  alias Kanban.Targets.Progress
  alias Kanban.Targets.Status
  alias Kanban.Targets.TargetDependency

  @typedoc "A visible direct predecessor with its status and estimate."
  @type dependency :: %{
          target: DeliveryTarget.t(),
          status: Status.status(),
          estimated_completion_date: Date.t() | nil
        }

  @typedoc "One target's visible direct predecessors and the count of hidden ones."
  @type entry :: %{depends_on: [dependency()], hidden_dependency_count: non_neg_integer()}

  @typedoc """
  The predecessor a target's estimate waits on. `target_id` and `name` are
  `nil` when the person cannot view it.
  """
  @type waiting_on :: %{
          target_id: integer() | nil,
          name: String.t() | nil,
          estimate: Date.t() | nil
        }

  @doc "The entry of a target with no dependency to show."
  @spec empty() :: entry()
  def empty, do: %{depends_on: [], hidden_dependency_count: 0}

  @doc """
  The `t:entry/0` of each target in `ids`, keyed by id. A target with no
  predecessor has `empty/0`. Predecessors are ordered by target date, name and
  id, as `Kanban.Targets.list_predecessors/2` orders them.

  `known` maps a target id to a `t:dependency/0` the caller already holds (a
  rollup entry, say), so a predecessor that is also a row shows the same
  status and estimate as its own row; the rest are summarized in one batch,
  anchored on `now`.
  """
  @spec for_targets(Scope.t() | nil, [integer()], DateTime.t(), %{integer() => dependency()}) ::
          %{integer() => entry()}
  def for_targets(scope, ids, now, known \\ %{})

  def for_targets(_scope, [], _now, _known), do: %{}

  def for_targets(scope, ids, %DateTime{} = now, known) do
    edges = direct_predecessors(ids)
    predecessors = unique_predecessors(edges)
    visible = Targets.viewable_target_ids(scope, Enum.map(predecessors, & &1.id))

    summaries =
      predecessors
      |> Enum.filter(&MapSet.member?(visible, &1.id))
      |> summaries(scope, now, known)

    ids
    |> Map.new(&{&1, empty()})
    |> Map.merge(entries(edges, visible, summaries))
  end

  defp unique_predecessors(edges) do
    edges |> Enum.map(fn {_dependent_id, target} -> target end) |> Enum.uniq()
  end

  defp entries(edges, visible, summaries) do
    edges
    |> Enum.group_by(fn {dependent_id, _target} -> dependent_id end, fn {_id, t} -> t end)
    |> Map.new(fn {id, targets} -> {id, entry(targets, visible, summaries)} end)
  end

  @doc """
  The `t:waiting_on/0` for a target's `PredecessorEstimates` waiting-on and
  its `t:entry/0`: named only when the predecessor is one the person can view,
  else with a `nil` id and name. `nil` when nothing waits.
  """
  @spec waiting_on(PredecessorEstimates.waiting_on() | nil, entry()) :: waiting_on() | nil
  def waiting_on(nil, _entry), do: nil

  def waiting_on(%{target_id: id} = waiting, %{depends_on: depends_on}) do
    case Enum.find(depends_on, &(&1.target.id == id)) do
      %{target: target} -> %{target_id: target.id, name: target.name, estimate: waiting.estimate}
      nil -> %{target_id: nil, name: nil, estimate: waiting.estimate}
    end
  end

  @doc """
  The `t:waiting_on/0` of each summary in `summaries` whose estimate a
  predecessor pushes, keyed by the summary's target id, for the web surfaces
  that explain a moved date (W3164): the target header, the program rows and
  the /agents risk explainer.

  A summary is any map with a `:target` and the `:waiting_on` that
  `Kanban.Targets.Progress` puts on it. One is left out when its
  `:waiting_on` is `nil` or carries no estimate, because then the
  predecessor did not move its date (`Kanban.Targets.PredecessorEstimates`).
  The predecessor is named only when the person can view it; otherwise its
  id and name are `nil`, so a hidden name never leaves this module. One
  visibility query and one name query for the whole list, none when nothing
  waits.
  """
  @spec resolve_waiting_on(Scope.t() | nil, [map()]) :: %{integer() => waiting_on()}
  def resolve_waiting_on(scope, summaries) do
    waiting = Enum.flat_map(summaries, &moved_by/1)

    names =
      visible_names(scope, waiting |> Enum.map(fn {_id, w} -> w.target_id end) |> Enum.uniq())

    Map.new(waiting, fn {id, w} -> {id, named(w, Map.get(names, w.target_id))} end)
  end

  # A summary whose date a predecessor moved, as `{dependent_id, waiting_on}`.
  defp moved_by(%{target: %{id: id}, waiting_on: %{estimate: %Date{}} = waiting}),
    do: [{id, waiting}]

  defp moved_by(_summary), do: []

  defp named(waiting, nil), do: %{target_id: nil, name: nil, estimate: waiting.estimate}

  defp named(waiting, name),
    do: %{target_id: waiting.target_id, name: name, estimate: waiting.estimate}

  defp visible_names(_scope, []), do: %{}

  defp visible_names(scope, ids) do
    case scope |> Targets.viewable_target_ids(ids) |> MapSet.to_list() do
      [] ->
        %{}

      visible ->
        DeliveryTarget
        |> where([t], t.id in ^visible)
        |> select([t], {t.id, t.name})
        |> Repo.all()
        |> Map.new()
    end
  end

  # Every direct edge of the dependents in one query, with the predecessor
  # loaded, in the order the web lists predecessors.
  defp direct_predecessors(ids) do
    TargetDependency
    |> join(:inner, [d], t in DeliveryTarget, on: t.id == d.predecessor_id)
    |> where([d], d.dependent_id in ^ids)
    |> order_by([_d, t], asc: t.target_date, asc: t.name, asc: t.id)
    |> select([d, t], {d.dependent_id, t})
    |> Repo.all()
  end

  # The known summaries first, then one batch for the rest.
  defp summaries(targets, scope, now, known) do
    missing = Enum.reject(targets, &Map.has_key?(known, &1.id))

    scope
    |> Progress.summarize_targets(missing, now)
    |> Map.new(fn {summary, _goals} ->
      {summary.target.id, Map.take(summary, [:target, :status, :estimated_completion_date])}
    end)
    |> Map.merge(Map.take(known, Enum.map(targets, & &1.id)))
  end

  defp entry(targets, visible, summaries) do
    {shown, hidden} = Enum.split_with(targets, &MapSet.member?(visible, &1.id))

    %{
      depends_on: Enum.map(shown, &dependency(&1, summaries)),
      hidden_dependency_count: length(hidden)
    }
  end

  defp dependency(target, summaries) do
    summaries
    |> Map.fetch!(target.id)
    |> Map.put(:target, target)
  end
end
