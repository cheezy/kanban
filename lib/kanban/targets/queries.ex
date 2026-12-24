defmodule Kanban.Targets.Queries do
  @moduledoc """
  Board-scoped Ecto reads for delivery targets and their member goals.

  This module is the single place `Kanban.Targets` builds and runs its
  *board-scoped* reads — the owner-scoped ones deliberately stay behind, see
  below. It owns the fetching; `Kanban.Targets.Progress` owns the math over what
  is fetched, and `Kanban.Targets` composes the two into the public API. Nothing
  here computes progress, derives status, or maps a goal into a display shape —
  a function that does either belongs in `Progress`.

  ## Board scoping

  Every read here is board-scoped through the *member goals*, never through
  target ownership. A delivery target has no `board_id` of its own; it relates
  to boards only via the goal-type tasks that reference it through
  `tasks.target_id`. `member_target_ids_query/1` is the one place that
  relationship is expressed, and `list_targets/1`, `list_archived_targets/1`,
  and `get_target/2` all filter through it, so target visibility is defined
  exactly once. It is public so `Kanban.Programs.Queries` can build program
  visibility on it.

  A `nil` scope (or `%Scope{user: nil}`) means "no board filter", matching the
  convention in `Kanban.Reviews` and `Kanban.Archives`.

  **The owner-scoped reads deliberately do not live here.** `get_owned_target/2`
  filters on `owner_id` rather than board membership, and stays in
  `Kanban.Targets` alongside the ownership checks it belongs with. The two
  scoping models coexist on purpose; mixing them in one module invites a shared
  "fetch a target" helper that silently drops one of the two checks.

  `viewable_target/2` is the one read that combines them, on purpose and in a
  single query: the drill-down at `/targets/:id` opens for the owner, or for a
  user who can reach the board of *every* member goal. `viewable_target_ids/2`
  applies the same rule, from the same query, to a list of targets at once.
  Both are reads only; every mutation stays owner-scoped in `Kanban.Targets`.

  ## Ordering

  Every goal-listing function returns goals in ascending *numeric* identifier
  order (so `G18` precedes `G131`), tie-broken by `id` ascending, via
  `sort_by_identifier/1`. Callers depend on this order; `Progress` preserves it
  when mapping, it does not re-sort.

  ## The `_with_owner` variants

  `list_member_goals/2` preloads `:column` only; `list_member_goals_with_owner/2`
  preloads `[:column, :assigned_to]`. They are separate functions rather than one
  with an option because they back different pages with different query costs —
  merging them would silently add an `:assigned_to` preload to the boards strip
  and the /agents rollup, which fetch member goals on every refresh.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.Scope
  alias Kanban.Queries.BoardScope
  alias Kanban.Repo
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Targets.TargetDependency
  alias Kanban.Tasks.Task
  alias Kanban.Workspaces.Policy

  @doc """
  Every *active* delivery target with at least one member goal on a board the
  scoped user can access, ordered by `target_date` (soonest first).
  """
  @spec list_targets(Scope.t() | nil) :: [DeliveryTarget.t()]
  def list_targets(scope) do
    DeliveryTarget
    |> where([dt], dt.id in subquery(member_target_ids_query(scope)))
    |> where([dt], is_nil(dt.archived_at))
    |> order_by([dt], asc: dt.target_date, asc: dt.id)
    |> Repo.all()
  end

  @doc """
  Every *archived* delivery target visible to the scoped user, newest archived
  first. The archived-only mirror of `list_targets/1`.
  """
  @spec list_archived_targets(Scope.t() | nil) :: [DeliveryTarget.t()]
  def list_archived_targets(scope) do
    DeliveryTarget
    |> where([dt], dt.id in subquery(member_target_ids_query(scope)))
    |> where([dt], not is_nil(dt.archived_at))
    |> order_by([dt], desc: dt.archived_at, desc: dt.id)
    |> Repo.all()
  end

  @doc """
  Fetches a single delivery target by id under the caller's board scope.

  Returns `{:ok, target}` when the target has a member goal on an accessible
  board, `{:error, :not_found}` otherwise (including a target with no member
  goals). Resolves archived targets too, so an archived target stays fetchable
  and therefore unarchivable.
  """
  @spec get_target(Scope.t() | nil, integer() | String.t()) ::
          {:ok, DeliveryTarget.t()} | {:error, :not_found}
  def get_target(scope, id) do
    DeliveryTarget
    |> where([dt], dt.id == ^id)
    |> where([dt], dt.id in subquery(member_target_ids_query(scope)))
    |> Repo.one()
    |> case do
      nil -> {:error, :not_found}
      %DeliveryTarget{} = target -> {:ok, target}
    end
  end

  @doc """
  The goal-type member tasks of `target` on boards the scoped user can access,
  each with its `:column` preloaded (so `goal.column.board_id` scopes each
  goal's own child query downstream).
  """
  @spec list_member_goals(Scope.t() | nil, DeliveryTarget.t()) :: [Task.t()]
  def list_member_goals(scope, %DeliveryTarget{} = target) do
    Task
    |> where([t], t.type == :goal and t.target_id == ^target.id)
    |> BoardScope.apply_board_scope_with_column_join(scope)
    |> preload(:column)
    |> Repo.all()
    |> sort_by_identifier()
  end

  @doc """
  Like `list_member_goals/2`, but preloads `[:column, :assigned_to]` so a caller
  rendering an owner column needs no further query.
  """
  @spec list_member_goals_with_owner(Scope.t() | nil, DeliveryTarget.t()) :: [Task.t()]
  def list_member_goals_with_owner(scope, %DeliveryTarget{} = target) do
    Task
    |> where([t], t.type == :goal and t.target_id == ^target.id)
    |> BoardScope.apply_board_scope_with_column_join(scope)
    |> preload([:column, :assigned_to])
    |> Repo.all()
    |> sort_by_identifier()
  end

  @doc """
  The active targets among `target_ids` that `scope` can see:
  `list_targets/1` narrowed to the given ids, in no set order. One query, and
  none for `[]`.
  """
  @spec list_visible_targets(Scope.t() | nil, [integer()]) :: [DeliveryTarget.t()]
  def list_visible_targets(_scope, []), do: []

  def list_visible_targets(scope, target_ids) when is_list(target_ids) do
    DeliveryTarget
    |> where([dt], dt.id in ^target_ids and is_nil(dt.archived_at))
    |> where([dt], dt.id in subquery(member_target_ids_query(scope)))
    |> Repo.all()
  end

  @doc """
  `list_member_goals/2` for several targets in one query: the member goals
  `scope` can see, `:column` preloaded, keyed by target id and ordered as
  `list_member_goals/2` orders them. A target with no visible goal is absent.
  No query for `[]`.
  """
  @spec list_visible_member_goals_by_target(Scope.t() | nil, [integer()]) ::
          %{integer() => [Task.t()]}
  def list_visible_member_goals_by_target(_scope, []), do: %{}

  def list_visible_member_goals_by_target(scope, target_ids) when is_list(target_ids) do
    Task
    |> join(:inner, [t], c in assoc(t, :column), as: :column)
    |> where([t], t.type == :goal and t.target_id in ^target_ids)
    |> BoardScope.apply_board_scope(scope)
    |> preload([column: c], column: c)
    |> goals_by_target()
  end

  @doc """
  Every goal-type member task of each target in `target_ids`, **unscoped**,
  each with its `:column` preloaded, keyed by target id and ordered as
  `list_member_goals/2` orders them. A target with no goals is absent.

  One query for the whole list, and none for `[]`. For the predecessor
  estimates in `Kanban.Targets.PredecessorEstimates` only: they move a
  dependent's date but are never shown, so they read every goal, as the
  stored forecast does, whatever the viewer can see.
  """
  @spec list_member_goals_by_target([integer()]) :: %{integer() => [Task.t()]}
  def list_member_goals_by_target([]), do: %{}

  def list_member_goals_by_target(target_ids) when is_list(target_ids) do
    Task
    |> join(:inner, [t], c in assoc(t, :column))
    |> where([t], t.type == :goal and t.target_id in ^target_ids)
    |> preload([_t, c], column: c)
    |> goals_by_target()
  end

  defp goals_by_target(query) do
    query
    |> Repo.all()
    |> Enum.group_by(& &1.target_id)
    |> Map.new(fn {target_id, goals} -> {target_id, sort_by_identifier(goals)} end)
  end

  @doc """
  The child tasks of every goal in `goal_ids`, archived included (D124), keyed by
  goal id and in position order — the same children
  `Kanban.Tasks.get_children_including_archived_by_parent/1` returns, where a
  child counts only on its goal's own board, but in ONE query whatever the
  number of boards, and none for `[]`.
  """
  @spec list_goal_children_including_archived([integer()]) :: %{integer() => [Task.t()]}
  def list_goal_children_including_archived([]), do: %{}

  def list_goal_children_including_archived(goal_ids) when is_list(goal_ids) do
    Task
    |> join(:inner, [t], c in assoc(t, :column))
    |> join(:inner, [t], p in Task, on: p.id == t.parent_id)
    |> join(:inner, [_t, _c, p], pc in assoc(p, :column))
    |> where([t, c, _p, pc], t.parent_id in ^goal_ids and c.board_id == pc.board_id)
    |> order_by([t], asc: t.position)
    |> Repo.all()
    |> Enum.group_by(& &1.parent_id)
  end

  @doc """
  Goal-type tasks visible to `scope` that are not yet assigned to ANY target —
  the candidates an owner can attach.

  Only unassigned goals (`is_nil(target_id)`) qualify, so assigning cannot
  silently steal a goal from another target. Preloads nothing.
  """
  @spec list_assignable_goals(Scope.t() | nil, boolean()) :: [Task.t()]
  def list_assignable_goals(scope, exclude_archived?) do
    Task
    |> where([t], t.type == :goal and is_nil(t.target_id))
    |> maybe_exclude_archived(exclude_archived?)
    |> BoardScope.apply_board_scope_with_column_join(scope)
    |> Repo.all()
    |> sort_by_identifier()
  end

  @doc """
  Like `list_assignable_goals/2`, but preloads `[:column, :assigned_to]` — note
  `list_assignable_goals/2` preloads neither.
  """
  @spec list_assignable_goals_with_owner(Scope.t() | nil, boolean()) :: [Task.t()]
  def list_assignable_goals_with_owner(scope, exclude_archived?) do
    Task
    |> where([t], t.type == :goal and is_nil(t.target_id))
    |> maybe_exclude_archived(exclude_archived?)
    |> BoardScope.apply_board_scope_with_column_join(scope)
    |> preload([:column, :assigned_to])
    |> Repo.all()
    |> sort_by_identifier()
  end

  @doc """
  Lead times (in seconds, as floats) of every non-goal task on the given
  boards completed on or after `since`, **grouped by board id** — the historical sample behind a
  target's estimated completion date (`Kanban.Targets.Estimation`).

  Returns one query's worth of history for a whole SET of boards, so a caller
  summarizing many targets fetches the sample once and re-pools each target
  from only that target's own boards (W1951). Grouping rather than pooling is
  load-bearing: a flat sample across every summarized target's boards would
  let one target's history pace another. A board with no completed non-goal
  work is simply absent from the map — callers default it to `[]`.

  Mirrors the filters of `Kanban.Metrics.get_lead_time_stats/2` (completed
  only, goal-type excluded, none completed before it was created,
  creation-to-completion diffed in SQL), including
  its inclusive lower bound: only tasks completed on or after `since` are
  sampled. The caller (`Kanban.Targets.Progress.batched_lead_times/2`)
  derives `since` as a 90-day window back from its injected `now`, so the
  sample is a trailing window rather than the whole history and the read stays
  a range scan on `(column_id, completed_at)` however long a board has run
  (W2977). `since` must be a UTC `DateTime` — `completed_at` is a
  `:utc_datetime` column — and is only ever pinned as a parameter.

  Unlike every other read in this module it takes pre-resolved `board_ids`
  rather than a `Scope`: the ids come from the caller's already scope-filtered
  member goals (`goal.column.board_id`), so board scoping is upheld by
  construction — this function never widens the set it is handed. An empty id
  list short-circuits to `%{}` without a query.
  """
  @spec list_completed_lead_times_by_board([pos_integer()], DateTime.t()) ::
          %{pos_integer() => [float()]}
  def list_completed_lead_times_by_board([], _since), do: %{}

  def list_completed_lead_times_by_board(board_ids, %DateTime{} = since)
      when is_list(board_ids) do
    Task
    |> join(:inner, [t], c in assoc(t, :column))
    |> where([t, c], c.board_id in ^board_ids)
    |> where([t], not is_nil(t.completed_at))
    |> where([t], t.completed_at >= ^since)
    |> where([t], t.completed_at >= t.inserted_at)
    |> where([t], t.type != ^:goal)
    |> select(
      [t, c],
      {c.board_id, fragment("EXTRACT(EPOCH FROM (? - ?))", t.completed_at, t.inserted_at)}
    )
    |> Repo.all()
    |> Enum.group_by(&elem(&1, 0), &decimal_to_float(elem(&1, 1)))
  end

  # EXTRACT(EPOCH ...) comes back as a Postgres numeric -> Decimal; downstream
  # arithmetic (Kanban.Targets.Estimation) needs plain numbers. Same
  # normalization Kanban.Metrics applies to its lead-time seconds.
  defp decimal_to_float(%Decimal{} = seconds), do: Decimal.to_float(seconds)
  defp decimal_to_float(seconds), do: seconds

  @doc """
  Fetches the delivery target `id` when `user_id` may view it, `:owner`
  preloaded, or `nil` otherwise.

  The user may view the target when they own it, or when it has at least one
  goal-type member and *no* goal-type member sits on a board outside
  `Kanban.Workspaces.Policy.accessible_board_ids/1` (board membership or derived
  org-admin access). Every member goal counts, archived ones included, and an
  archived target follows the same rule. This is stricter than `get_target/2`,
  which needs only one accessible member goal, so it is not built on
  `member_target_ids_query/1`. It takes a user id rather than a scope, so there
  is no "nil means no filter" case.
  """
  @spec viewable_target(integer(), integer() | String.t()) :: DeliveryTarget.t() | nil
  def viewable_target(user_id, id) when is_integer(user_id) do
    user_id
    |> viewable_targets_query()
    |> where([target: dt], dt.id == ^id)
    |> preload(:owner)
    |> Repo.one()
  end

  @doc """
  The ids among `ids` of the delivery targets `user_id` may view, as a
  `MapSet`, in one query: `viewable_target/2`'s rule, built from the same
  query, for a whole list at once (the app's Targets list sets each row's
  `can_open` from it). An empty `ids` list returns an empty set without a
  query.
  """
  @spec viewable_target_ids(integer(), [integer()]) :: MapSet.t(integer())
  def viewable_target_ids(user_id, []) when is_integer(user_id), do: MapSet.new()

  def viewable_target_ids(user_id, ids) when is_integer(user_id) and is_list(ids) do
    user_id
    |> viewable_targets_query()
    |> where([target: dt], dt.id in ^ids)
    |> select([target: dt], dt.id)
    |> Repo.all()
    |> MapSet.new()
  end

  @doc """
  The active delivery targets `user_id` may view that `target_id` could add
  as a predecessor: `viewable_target/2`'s rule, minus `target_id` itself,
  archived targets and the targets `target_id` already depends on. Ordered by
  target date, name and id.

  Targets that would close a cycle are kept: the add refuses them with a
  reason the form can show, which is clearer than a target that silently
  never appears.
  """
  @spec available_predecessors(integer(), integer()) :: [DeliveryTarget.t()]
  def available_predecessors(user_id, target_id)
      when is_integer(user_id) and is_integer(target_id) do
    existing =
      from(d in TargetDependency,
        where: d.dependent_id == ^target_id and d.predecessor_id == parent_as(:target).id,
        select: 1
      )

    user_id
    |> viewable_targets_query()
    |> where([target: dt], dt.id != ^target_id and is_nil(dt.archived_at))
    |> where([target: dt], not exists(subquery(existing)))
    |> order_by([target: dt], asc: dt.target_date, asc: dt.name, asc: dt.id)
    |> Repo.all()
  end

  # The one definition of the viewer rule behind viewable_target/2 and
  # viewable_target_ids/2: the targets `user_id` owns, and those with at least
  # one goal-type member and no goal-type member, archived or not, on a board
  # outside Policy.accessible_board_ids/1. The target binding is named :target
  # for the correlated subqueries and the callers' filters.
  defp viewable_targets_query(user_id) do
    any_member =
      from(t in Task,
        where: t.type == :goal and t.target_id == parent_as(:target).id,
        select: 1
      )

    inaccessible_member =
      from(t in Task,
        join: c in assoc(t, :column),
        left_join: a in subquery(Policy.accessible_board_ids(user_id)),
        on: a.board_id == c.board_id,
        where: t.type == :goal and t.target_id == parent_as(:target).id,
        where: is_nil(a.board_id),
        select: 1
      )

    from(dt in DeliveryTarget,
      as: :target,
      where:
        dt.owner_id == ^user_id or
          (exists(subquery(any_member)) and not exists(subquery(inaccessible_member)))
    )
  end

  @doc """
  Fetches a single task by id under the caller's board scope, `:column`
  preloaded. Returns `nil` when the task is missing or on a board the caller
  cannot access. A nil / userless scope applies no board filter.
  """
  @spec fetch_scoped_task(Scope.t() | nil, integer() | String.t()) :: Task.t() | nil
  def fetch_scoped_task(scope, id) do
    Task
    |> where([t], t.id == ^id)
    |> BoardScope.apply_board_scope_with_column_join(scope)
    |> preload(:column)
    |> Repo.one()
  end

  @doc """
  Builds the query of target ids visible to `scope`: the `target_id` of every
  goal-type task on a board the caller can access. A `nil` or userless scope
  applies no board filter, but a target still needs a goal-type member.

  This is the one definition of target visibility. `Kanban.Programs.Queries`
  builds program visibility on it rather than restating the rule.
  """
  # Task-rooted so BoardScope can walk t -> column -> board_users; it adds the
  # column join itself, so no named binding is required from the caller. Used
  # as a subquery (`dt.id in subquery(...)`), which cannot fan out — the outer
  # query needs no `distinct`.
  @spec member_target_ids_query(Scope.t() | nil) :: Ecto.Query.t()
  def member_target_ids_query(scope) do
    Task
    |> where([t], t.type == :goal and not is_nil(t.target_id))
    |> BoardScope.apply_board_scope_with_column_join(scope)
    |> select([t], t.target_id)
  end

  @doc """
  The goals among `goal_ids` that are on a board `scope` can access and belong
  to an unarchived delivery target, as `{goal_id, goal_identifier,
  goal_title, target_id, target_name}` rows, in one query. Ids that are not
  goals, goals with no target and goals of an archived target are left out. An
  empty `goal_ids` list returns `[]` without a query.

  The visibility rule is `member_target_ids_query/1`'s: a goal on an accessible
  board makes its target visible. `Kanban.Targets.goal_targets/2` shapes the
  rows and closes the `nil`-scope case.
  """
  @spec goal_target_rows(Scope.t() | nil, [integer()]) ::
          [{integer(), String.t(), String.t(), integer(), String.t()}]
  def goal_target_rows(_scope, []), do: []

  def goal_target_rows(scope, goal_ids) when is_list(goal_ids) do
    # BoardScope joins the column by position ([t, c]), so it runs before the
    # target join.
    Task
    |> where([t], t.id in ^goal_ids and t.type == :goal and not is_nil(t.target_id))
    |> BoardScope.apply_board_scope_with_column_join(scope)
    |> join(:inner, [t], dt in DeliveryTarget, as: :goal_target, on: dt.id == t.target_id)
    |> where([goal_target: dt], is_nil(dt.archived_at))
    |> select([t, goal_target: dt], {t.id, t.identifier, t.title, dt.id, dt.name})
    |> Repo.all()
  end

  # Drops archived goals (those with a set `archived_at`) when asked; a no-op
  # otherwise. Applied before BoardScope's joins so only the `t` binding exists.
  defp maybe_exclude_archived(query, true), do: where(query, [t], is_nil(t.archived_at))
  defp maybe_exclude_archived(query, false), do: query

  # Orders goals by the integer embedded in their identifier ("G18" -> 18) so
  # numeric order holds (G18 before G131) instead of the string order the bare
  # Repo.all() returns. Identifier numbers are generated per board and so are
  # not globally unique; `id` ascending is the deterministic tie-breaker. Parses
  # defensively: an identifier with no digits sorts as 0 rather than raising.
  defp sort_by_identifier(goals) do
    Enum.sort_by(goals, &{identifier_number(&1.identifier), &1.id})
  end

  defp identifier_number(identifier) do
    case Regex.run(~r/\d+/, identifier || "") do
      [digits] -> String.to_integer(digits)
      nil -> 0
    end
  end
end
