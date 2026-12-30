defmodule Kanban.Targets.Dependencies do
  @moduledoc """
  Dependency edges between delivery targets: a *dependent* target cannot
  start until each of its *predecessors* is done.

  Edges are stored in `target_dependencies` (`Kanban.Targets.TargetDependency`)
  by id, because the two targets can sit on different boards. Writing an edge
  follows the same rule as editing the dependent: only its owner may add or
  remove its dependencies (`Kanban.Targets.get_owned_target/2`), and the
  predecessor must be a target that owner can view
  (`Kanban.Targets.get_viewable_target/2`).

  `add_dependency/3` refuses a self dependency, an archived dependent or
  predecessor, a duplicate edge, a 21st direct predecessor and any edge that
  would close a cycle, directly or through a chain. Every write takes one
  transaction-scoped advisory lock, the same key for every edge, so two adds
  on disjoint pairs cannot each pass the cycle check and together form a
  cycle.

  `predecessor_closure/1`, `predecessor_edges/1` and `dependent_closure/1`
  walk the whole graph in one recursive query each, whatever the chain
  depth. They are unscoped by design, for the forecast code: never show their results to a viewer
  without filtering them by visibility first.

  A saved add or remove enqueues a forecast recompute of the dependent, the
  targets that depend on it and their programs
  (`Kanban.Forecasts.Worker.enqueue_for_target/1`), after the edge's
  transaction commits; a refused write enqueues nothing.

  The public API is delegated from `Kanban.Targets`; call it from there.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.Scope
  alias Kanban.Forecasts.Worker
  alias Kanban.Repo
  alias Kanban.Targets
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Targets.Progress
  alias Kanban.Targets.Queries
  alias Kanban.Targets.Status
  alias Kanban.Targets.TargetDependency
  alias Kanban.Targets.TargetTelemetry

  @max_predecessors 20

  # One key for every dependency write: a cycle can be closed by two edges on
  # disjoint pairs, so locking only the endpoint rows would not serialize them.
  @lock_key "kanban:target_dependencies"

  @predecessor_closure_sql """
  WITH RECURSIVE closure(id) AS (
    SELECT d.predecessor_id FROM target_dependencies d WHERE d.dependent_id = ANY($1)
    UNION
    SELECT d.predecessor_id FROM target_dependencies d JOIN closure c ON d.dependent_id = c.id
  )
  SELECT id FROM closure ORDER BY id
  """

  # UNION over (dependent, predecessor) pairs ends even on a stored cycle,
  # which writes refuse but the walk must survive.
  @predecessor_edges_sql """
  WITH RECURSIVE closure(dependent_id, predecessor_id) AS (
    SELECT d.dependent_id, d.predecessor_id FROM target_dependencies d
    WHERE d.dependent_id = ANY($1)
    UNION
    SELECT d.dependent_id, d.predecessor_id FROM target_dependencies d
    JOIN closure c ON d.dependent_id = c.predecessor_id
  )
  SELECT c.dependent_id, c.predecessor_id, t.archived_at IS NOT NULL
  FROM closure c JOIN delivery_targets t ON t.id = c.predecessor_id
  ORDER BY c.dependent_id, c.predecessor_id
  """

  @dependent_closure_sql """
  WITH RECURSIVE closure(id) AS (
    SELECT d.dependent_id FROM target_dependencies d WHERE d.predecessor_id = ANY($1)
    UNION
    SELECT d.dependent_id FROM target_dependencies d JOIN closure c ON d.predecessor_id = c.id
  )
  SELECT id FROM closure ORDER BY id
  """

  @type add_error ::
          :not_found
          | :self_dependency
          | :archived
          | :already_depends
          | :too_many_dependencies
          | :cycle

  @type overview :: %{
          predecessors: [Progress.target_summary()],
          dependents: [Progress.target_summary()],
          hidden_predecessors: non_neg_integer(),
          hidden_dependents: non_neg_integer(),
          late_predecessors: [Progress.target_summary()]
        }

  @doc """
  The most direct predecessors one target may have.
  """
  @spec max_predecessors() :: pos_integer()
  def max_predecessors, do: @max_predecessors

  @doc false
  # The advisory lock key, for the concurrency test only.
  def lock_key, do: @lock_key

  @doc """
  Makes `dependent` depend on the target `predecessor_id`.

  Only the dependent's owner may do this, and the predecessor must be a
  target the owner can view. Returns `{:ok, %TargetDependency{}}`, or
  `{:error, reason}` with nothing written:

    * `:not_found` - the scope does not own the dependent, or cannot view the
      predecessor, or either is missing
    * `:self_dependency` - the two are the same target
    * `:archived` - the dependent or the predecessor is archived
    * `:already_depends` - the edge already exists
    * `:too_many_dependencies` - the dependent already has
      `max_predecessors/0` direct predecessors
    * `:cycle` - the predecessor already depends on the dependent, directly
      or through a chain

  Emits `[:kanban, :target, :dependency_added]` once the edge is saved.
  """
  @spec add_dependency(Scope.t() | nil, DeliveryTarget.t(), integer() | String.t()) ::
          {:ok, TargetDependency.t()} | {:error, add_error()}
  def add_dependency(scope, %DeliveryTarget{id: dependent_id}, predecessor_id) do
    with {:ok, dependent} <- Targets.get_owned_target(scope, dependent_id),
         {:ok, predecessor_id} <- cast_id(predecessor_id),
         :ok <- not_self(dependent.id, predecessor_id),
         {:ok, predecessor} <- Targets.get_viewable_target(scope, predecessor_id) do
      dependent
      |> insert_locked(predecessor)
      |> TargetTelemetry.dependency_added(dependent, scope.user)
      |> enqueue_forecasts(dependent)
    end
  end

  @doc """
  Removes the edge that makes `dependent` depend on `predecessor_id`.

  Only the dependent's owner may do this. Removing an edge from an archived
  target is allowed: it cannot make the graph worse. Returns
  `{:ok, %TargetDependency{}}` with the deleted edge, or
  `{:error, :not_found}` when the scope does not own the dependent or the
  edge does not exist.

  Emits `[:kanban, :target, :dependency_removed]` once the edge is deleted.
  """
  @spec remove_dependency(Scope.t() | nil, DeliveryTarget.t(), integer() | String.t()) ::
          {:ok, TargetDependency.t()} | {:error, :not_found}
  def remove_dependency(scope, %DeliveryTarget{id: dependent_id}, predecessor_id) do
    with {:ok, dependent} <- Targets.get_owned_target(scope, dependent_id),
         {:ok, predecessor_id} <- cast_id(predecessor_id) do
      dependent.id
      |> delete_locked(predecessor_id)
      |> TargetTelemetry.dependency_removed(dependent, scope.user)
      |> enqueue_forecasts(dependent)
    end
  end

  # Only the dependent and what waits on it move: the predecessor's own
  # forecast never reads its dependents. The edge's transaction has committed
  # by now, and a refused write returns its error untouched.
  defp enqueue_forecasts({:ok, _edge} = result, %DeliveryTarget{id: id}) do
    Worker.enqueue_for_target(id)
    result
  end

  defp enqueue_forecasts(error, _dependent), do: error

  @doc """
  The direct predecessors of `target` that the scope can view, ordered by
  target date, name and id. Empty when the scope cannot view `target`.
  """
  @spec list_predecessors(Scope.t() | nil, DeliveryTarget.t()) :: [DeliveryTarget.t()]
  def list_predecessors(scope, %DeliveryTarget{id: id}) do
    list_neighbours(scope, id, :predecessor)
  end

  @doc """
  The targets that depend directly on `target` and that the scope can view,
  ordered by target date, name and id. Empty when the scope cannot view
  `target`.
  """
  @spec list_dependents(Scope.t() | nil, DeliveryTarget.t()) :: [DeliveryTarget.t()]
  def list_dependents(scope, %DeliveryTarget{id: id}) do
    list_neighbours(scope, id, :dependent)
  end

  @doc """
  The targets the owner of `target` could add as its predecessors: active
  targets the scope can view, minus `target` itself and the targets it
  already depends on, ordered by target date, name and id. Empty when the
  scope does not own `target`.

  A target that would close a cycle is listed; `add_dependency/3` refuses it.
  """
  @spec list_available_predecessors(Scope.t() | nil, DeliveryTarget.t()) ::
          [DeliveryTarget.t()]
  def list_available_predecessors(scope, %DeliveryTarget{id: id}) do
    case Targets.get_owned_target(scope, id) do
      {:ok, target} -> Queries.available_predecessors(target.owner_id, target.id)
      {:error, :not_found} -> []
    end
  end

  @doc """
  What `target` waits on and what waits on it, as the scope may see them:

    * `:predecessors` and `:dependents` - a `t:Kanban.Targets.Progress.target_summary/0`
      for each direct neighbour the scope can view, ordered by target date,
      name and id, carrying its status and estimated completion date
    * `:hidden_predecessors` and `:hidden_dependents` - how many direct
      neighbours the scope cannot view; their names never leave the context
    * `:late_predecessors` - the visible, active predecessors whose estimated
      completion date is after `target`'s own target date; none once `target`
      is complete or archived, since nothing can make it late any more (W3249)

  Every list is empty and every count zero when the scope cannot view
  `target`. Statuses and estimates are anchored on `now`, as
  `Kanban.Targets.list_targets_with_status/2` anchors them.
  """
  @spec dependency_overview(Scope.t() | nil, DeliveryTarget.t(), DateTime.t()) :: overview()
  def dependency_overview(scope, %DeliveryTarget{id: id} = target, %DateTime{} = now) do
    case Targets.get_viewable_target(scope, id) do
      {:ok, _target} -> build_overview(scope, target, now)
      {:error, :not_found} -> empty_overview()
    end
  end

  defp build_overview(scope, target, now) do
    {predecessors, hidden_predecessors} = split_neighbours(scope, target.id, :predecessor)
    {dependents, hidden_dependents} = split_neighbours(scope, target.id, :dependent)

    {predecessor_summaries, dependent_summaries} =
      summarize_neighbours(scope, predecessors, dependents, now)

    %{
      predecessors: predecessor_summaries,
      dependents: dependent_summaries,
      hidden_predecessors: hidden_predecessors,
      hidden_dependents: hidden_dependents,
      late_predecessors: late_predecessors(scope, target, predecessor_summaries)
    }
  end

  defp late_predecessors(_scope, %DeliveryTarget{archived_at: %DateTime{}}, _summaries), do: []

  # The target's own status is read only when a predecessor is late.
  defp late_predecessors(scope, target, summaries) do
    late = Enum.filter(summaries, &late?(&1, target))

    if late != [] and Progress.derive_target_status(scope, target) == :complete,
      do: [],
      else: late
  end

  # One batch, so every neighbour's estimate comes from one lead-time sample.
  defp summarize_neighbours(scope, predecessors, dependents, now) do
    scope
    |> Progress.summarize_targets(predecessors ++ dependents, now)
    |> Enum.map(fn {summary, _goals} -> summary end)
    |> Enum.split(length(predecessors))
  end

  defp empty_overview do
    %{
      predecessors: [],
      dependents: [],
      hidden_predecessors: 0,
      hidden_dependents: 0,
      late_predecessors: []
    }
  end

  defp late?(%{target: %DeliveryTarget{archived_at: nil}} = summary, target) do
    Status.slipped?(summary.estimated_completion_date, target.target_date)
  end

  defp late?(_summary, _target), do: false

  @doc """
  The ids of every target that any of `target_ids` depends on, directly or
  through a chain, each once and in ascending order. A seed id is included
  only when another seed depends on it.

  One query, whatever the depth. Unscoped, for the forecast code: filter the
  result by visibility before a viewer sees it.
  """
  @spec predecessor_closure([integer()]) :: [integer()]
  def predecessor_closure([]), do: []
  def predecessor_closure(target_ids), do: closure(@predecessor_closure_sql, target_ids)

  @doc """
  Every edge in the predecessor closure of `target_ids`, as
  `{dependent_id, predecessor_id, predecessor_archived?}`, each once and
  ordered by dependent then predecessor id. The edges cover exactly the
  targets `predecessor_closure/1` returns, and carry what the forecast chain
  needs to order them and to skip archived predecessors.

  One query, whatever the depth, and it ends on a stored cycle. Unscoped, for
  the forecast code: filter the result by visibility before a viewer sees it.
  """
  @spec predecessor_edges([integer()]) :: [{integer(), integer(), boolean()}]
  def predecessor_edges([]), do: []

  def predecessor_edges(target_ids) do
    %{rows: rows} = Repo.query!(@predecessor_edges_sql, [target_ids])

    Enum.map(rows, fn [dependent_id, predecessor_id, archived?] ->
      {dependent_id, predecessor_id, archived?}
    end)
  end

  @doc """
  The ids of every target that depends on any of `target_ids`, directly or
  through a chain, each once and in ascending order. A seed id is included
  only when it depends on another seed.

  One query, whatever the depth. Unscoped, for the forecast code: filter the
  result by visibility before a viewer sees it.
  """
  @spec dependent_closure([integer()]) :: [integer()]
  def dependent_closure([]), do: []
  def dependent_closure(target_ids), do: closure(@dependent_closure_sql, target_ids)

  defp closure(sql, target_ids) do
    %{rows: rows} = Repo.query!(sql, [target_ids])
    List.flatten(rows)
  end

  defp insert_locked(dependent, predecessor) do
    Repo.transact(fn ->
      lock!()

      # Archiving is re-read under the lock, so a target archived after the
      # caller loaded it is still refused.
      with :ok <- active(dependent.id, predecessor.id),
           :ok <- new_edge(dependent.id, predecessor.id),
           :ok <- under_cap(dependent.id),
           :ok <- acyclic(dependent.id, predecessor.id) do
        %TargetDependency{dependent_id: dependent.id, predecessor_id: predecessor.id}
        |> TargetDependency.insert_changeset()
        |> Repo.insert()
        |> constraint_error()
      end
    end)
  end

  defp delete_locked(dependent_id, predecessor_id) do
    Repo.transact(fn ->
      lock!()

      edge_query(dependent_id, predecessor_id)
      |> select([d], d)
      |> Repo.delete_all()
      |> case do
        {0, _} -> {:error, :not_found}
        {1, [edge]} -> {:ok, edge}
      end
    end)
  end

  defp lock! do
    Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [@lock_key])
  end

  defp cast_id(id) do
    case Ecto.Type.cast(:id, id) do
      {:ok, cast} -> {:ok, cast}
      :error -> {:error, :not_found}
    end
  end

  defp not_self(id, id), do: {:error, :self_dependency}
  defp not_self(_dependent_id, _predecessor_id), do: :ok

  defp active(dependent_id, predecessor_id) do
    DeliveryTarget
    |> where([t], t.id in ^[dependent_id, predecessor_id] and not is_nil(t.archived_at))
    |> Repo.exists?()
    |> if(do: {:error, :archived}, else: :ok)
  end

  defp new_edge(dependent_id, predecessor_id) do
    edge_query(dependent_id, predecessor_id)
    |> Repo.exists?()
    |> if(do: {:error, :already_depends}, else: :ok)
  end

  defp under_cap(dependent_id) do
    TargetDependency
    |> where([d], d.dependent_id == ^dependent_id)
    |> Repo.aggregate(:count)
    |> Kernel.<(@max_predecessors)
    |> if(do: :ok, else: {:error, :too_many_dependencies})
  end

  # The new edge closes a cycle exactly when the dependent is already one of
  # the predecessor's own predecessors.
  defp acyclic(dependent_id, predecessor_id) do
    if dependent_id in predecessor_closure([predecessor_id]),
      do: {:error, :cycle},
      else: :ok
  end

  defp edge_query(dependent_id, predecessor_id) do
    where(
      TargetDependency,
      [d],
      d.dependent_id == ^dependent_id and d.predecessor_id == ^predecessor_id
    )
  end

  # The checks above run under the lock, so these constraints fire only if a
  # target is deleted meanwhile, or as a backstop.
  defp constraint_error({:ok, _edge} = result), do: result

  defp constraint_error({:error, %Ecto.Changeset{errors: [{_field, {_message, opts}} | _]}}) do
    case opts[:constraint] do
      :unique -> {:error, :already_depends}
      :check -> {:error, :self_dependency}
      _foreign_key -> {:error, :not_found}
    end
  end

  defp list_neighbours(scope, id, side) do
    case Targets.get_viewable_target(scope, id) do
      {:ok, _target} ->
        {visible, _hidden} = split_neighbours(scope, id, side)
        visible

      {:error, :not_found} ->
        []
    end
  end

  # The neighbours the scope can view, and how many it cannot. Only the
  # count of the hidden ones ever leaves this function.
  defp split_neighbours(scope, id, side) do
    targets = neighbours(id, side)
    visible_ids = Targets.viewable_target_ids(scope, Enum.map(targets, & &1.id))
    visible = Enum.filter(targets, &MapSet.member?(visible_ids, &1.id))
    {visible, length(targets) - length(visible)}
  end

  defp neighbours(id, :predecessor) do
    DeliveryTarget
    |> join(:inner, [t], d in TargetDependency,
      on: d.predecessor_id == t.id and d.dependent_id == ^id
    )
    |> order_by([t], asc: t.target_date, asc: t.name, asc: t.id)
    |> Repo.all()
  end

  defp neighbours(id, :dependent) do
    DeliveryTarget
    |> join(:inner, [t], d in TargetDependency,
      on: d.dependent_id == t.id and d.predecessor_id == ^id
    )
    |> order_by([t], asc: t.target_date, asc: t.name, asc: t.id)
    |> Repo.all()
  end
end
