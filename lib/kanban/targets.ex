defmodule Kanban.Targets do
  @moduledoc """
  Board-scoped CRUD and goal membership for delivery targets.

  A `Kanban.Targets.DeliveryTarget` groups goal-type tasks toward a dated
  outcome. A target has no `board_id` of its own — it relates to boards
  *only* through the goal-type tasks that reference it via `tasks.target_id`.
  Visibility therefore flows through those member goals, NOT through target
  ownership: a target is visible to a caller when it has at least one member
  goal on a board the caller has effective access to (a
  `Kanban.Boards.BoardUser` row, or derived org-admin access through
  `Kanban.Workspaces.Policy`). A target whose goals all live on inaccessible boards — or which
  has no member goals at all — is never returned by `list_targets/1` or
  `get_target/2`.

  Opening a target's drill-down uses a stricter, separate rule:
  `get_viewable_target/2` returns a target to its owner, or to a user who can
  access the board of *every* member goal, and refuses a `nil` or user-less
  scope. Such a viewer reads the page only. Editing, archiving, unarchiving and
  goal assignment stay owner-scoped (`update_target/3`, `archive_target/2`,
  `unarchive_target/2`, and `get_owned_target/2` behind the edit page).

  Archiving is a second, independent axis: `archived_at` (`nil` = active) gates
  `list_targets/1` and its derivatives, while `list_archived_targets/1` reads
  the archived set under the same board scoping. `get_target/2`,
  `get_viewable_target/2` and `get_owned_target/2` deliberately still resolve
  an archived target by id, so an archived target remains fetchable (and
  therefore unarchivable). Archiving
  itself (`archive_target/2`, `unarchive_target/2`) is *owner*-scoped rather
  than board-scoped — the same split `update_target/3` already uses.

  All public functions take a `Kanban.Accounts.Scope` as the first argument.
  A `nil` scope (or `%Scope{user: nil}`) means "no board filter" for the read
  and membership functions, matching the convention in `Kanban.Reviews` and
  `Kanban.Archives`; the two persistence functions require a real user and
  return `{:error, :not_authorized}` otherwise.

  Goal membership (`assign_goal/3`, `unassign_goal/2`) always performs a
  board-scoped fetch of the goal first, then delegates the write to
  `Kanban.Tasks.update_task/2`. That changeset (`Kanban.Tasks.Task.changeset/2`)
  enforces `target_id`-only-on-goal-type, so attaching a target to a
  work/defect task fails with a changeset error without any extra check here.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.Scope
  alias Kanban.Agents.NameChanges
  alias Kanban.Boards
  alias Kanban.Repo
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Targets.Dependencies
  alias Kanban.Targets.Progress
  alias Kanban.Targets.Queries
  alias Kanban.Targets.StatusWatermark
  alias Kanban.Targets.TargetTelemetry
  alias Kanban.Tasks
  alias Kanban.Tasks.Task

  @doc """
  Returns every *active* delivery target with at least one member goal on a
  board the scoped user can access, ordered by `target_date` (soonest first).

  Visibility flows through accessible member goals — a target whose goals are
  all on inaccessible boards, or which has no member goals, is omitted. A
  `nil` scope applies no board filter and returns every target that has at
  least one goal-type member.

  Archived targets (`archived_at` set) are excluded. Because every active-target
  listing is built on this query, archiving a target removes it from the boards
  strip (`list_targets_with_status/2`) and the /agents rollup
  (`list_targets_with_status_and_goals/2`) in one place. Use
  `list_archived_targets/1` to read them back.
  """
  @spec list_targets(Scope.t() | nil) :: [DeliveryTarget.t()]
  def list_targets(scope), do: Queries.list_targets(scope)

  @doc """
  Returns every *archived* delivery target visible to the scoped user, newest
  archived first.

  The board-scoped visibility model is identical to `list_targets/1` (a target
  is visible through its accessible member goals) — this is its archived-only
  mirror. `archived_at` orders the list descending, with `id` as a deterministic
  tiebreak.
  """
  @spec list_archived_targets(Scope.t() | nil) :: [DeliveryTarget.t()]
  def list_archived_targets(scope), do: Queries.list_archived_targets(scope)

  @doc """
  Fetches a single delivery target by id, scoped to the caller.

  Returns `{:ok, target}` when the target has a member goal on an accessible
  board, `{:error, :not_found}` otherwise (including a target with no member
  goals).
  """
  @spec get_target(Scope.t() | nil, integer() | String.t()) ::
          {:ok, DeliveryTarget.t()} | {:error, :not_found}
  def get_target(scope, id), do: Queries.get_target(scope, id)

  @doc """
  Creates a delivery target owned by the scoped user.

  `owner_id` is stamped server-side from `scope.user.id` on the struct — it is
  never cast from `attrs` (see `DeliveryTarget.changeset/2`). Returns
  `{:error, :not_authorized}` when there is no user on the scope.
  """
  @spec create_target(Scope.t() | nil, map()) ::
          {:ok, DeliveryTarget.t()} | {:error, Ecto.Changeset.t()} | {:error, :not_authorized}
  def create_target(scope, attrs) do
    case scope_user(scope) do
      nil ->
        {:error, :not_authorized}

      %{id: user_id} ->
        %DeliveryTarget{owner_id: user_id}
        |> DeliveryTarget.changeset(attrs)
        |> Repo.insert()
        |> TargetTelemetry.created()
    end
  end

  @doc """
  Returns true when `user` owns `target` (`target.owner_id == user.id`).

  Ownership is the authorization basis for editing a target and managing its
  goal assignments, mirroring `Kanban.Boards.owner?/2`.
  """
  @spec owner?(DeliveryTarget.t(), Kanban.Accounts.User.t()) :: boolean()
  def owner?(%DeliveryTarget{owner_id: owner_id}, %{id: user_id}), do: owner_id == user_id

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking delivery-target changes.

  Mirrors `Kanban.Boards.change_board/2` so the LiveView form never builds
  `DeliveryTarget.changeset/2` directly. `owner_id` is never cast (see
  `DeliveryTarget.changeset/2`).
  """
  @spec change_target(DeliveryTarget.t(), map()) :: Ecto.Changeset.t()
  def change_target(%DeliveryTarget{} = target, attrs \\ %{}) do
    DeliveryTarget.changeset(target, attrs)
  end

  @doc """
  Fetches a target the scoped user owns, by id, with `:owner` preloaded.

  Unlike `get_target/2` (board-scoped through member goals), this is scoped by
  *ownership* — so a freshly created target with no member goals is still
  editable by its owner. Returns `{:error, :not_found}` when the target is
  missing, owned by another user, or the scope has no user.
  """
  @spec get_owned_target(Scope.t() | nil, integer() | String.t()) ::
          {:ok, DeliveryTarget.t()} | {:error, :not_found}
  def get_owned_target(scope, id) do
    case scope_user(scope) do
      nil ->
        {:error, :not_found}

      %{id: user_id} ->
        DeliveryTarget
        |> where([dt], dt.id == ^id and dt.owner_id == ^user_id)
        |> preload(:owner)
        |> Repo.one()
        |> case do
          nil -> {:error, :not_found}
          %DeliveryTarget{} = target -> {:ok, target}
        end
    end
  end

  @doc """
  Fetches a target the scoped user may *view*, by id, with `:owner` preloaded.

  This backs the read-only drill-down at `/targets/:id`. The owner can always
  view it, even with no member goals and when archived. Anyone else can view it
  only when it has at least one goal-type member and every member goal
  (archived goals included) is on a board they can access, through a
  `Kanban.Boards.BoardUser` row or derived org-admin access. That is stricter
  than `get_target/2`, which needs only one accessible member goal.

  Returns `{:error, :not_found}` otherwise, and for a `nil` or user-less scope,
  so a target on a board the caller lacks looks exactly like a missing one.
  Viewing grants nothing else: every mutation stays owner-only.
  """
  @spec get_viewable_target(Scope.t() | nil, integer() | String.t()) ::
          {:ok, DeliveryTarget.t()} | {:error, :not_found}
  def get_viewable_target(scope, id) do
    with %{id: user_id} <- scope_user(scope),
         %DeliveryTarget{} = target <- Queries.viewable_target(user_id, id) do
      {:ok, target}
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  The ids among `ids` of the targets the scoped user may view, as a `MapSet`:
  `get_viewable_target/2`'s rule applied to a whole list in one query
  (`Kanban.Targets.Queries.viewable_target_ids/2`). Empty for a `nil` or
  user-less scope.
  """
  @spec viewable_target_ids(Scope.t() | nil, [integer()]) :: MapSet.t(integer())
  def viewable_target_ids(scope, ids) do
    case scope_user(scope) do
      %{id: user_id} -> Queries.viewable_target_ids(user_id, ids)
      nil -> MapSet.new()
    end
  end

  @typedoc "A goal and the delivery target it belongs to, as `goal_targets/2` names them."
  @type goal_target :: %{
          goal: %{id: integer(), identifier: String.t(), title: String.t()},
          target: %{id: integer(), name: String.t()}
        }

  @doc """
  The goals among `goal_ids` that belong to an unarchived delivery target, as a
  map of goal id to `%{goal: %{id, identifier, title}, target: %{id, name}}`, in
  one query.

  Only goals on boards the scoped user can access are named, the same rule
  `list_targets/1` uses. Ids that are not goals, goals with no target and goals
  of an archived target are left out. It reads names only: it builds no rollup
  and derives no status. An empty `goal_ids` list returns `%{}` without a
  query, and so does a `nil` or user-less scope.
  """
  @spec goal_targets(Scope.t() | nil, [integer()]) :: %{integer() => goal_target()}
  def goal_targets(_scope, []), do: %{}

  def goal_targets(scope, goal_ids) when is_list(goal_ids) do
    case scope_user(scope) do
      nil ->
        %{}

      _user ->
        scope
        |> Queries.goal_target_rows(goal_ids)
        |> Map.new(&goal_target/1)
    end
  end

  defp goal_target({goal_id, identifier, title, target_id, name}) do
    goal = %{id: goal_id, identifier: identifier, title: title}
    {goal_id, %{goal: goal, target: %{id: target_id, name: name}}}
  end

  @doc """
  Updates a delivery target's editable fields (`name`, `target_date`,
  `description`). Owner-only.

  Deliberately does not require the target to have accessible member goals —
  a freshly created target must be editable before any goal is assigned.
  Returns `{:error, :not_authorized}` when there is no user on the scope, or
  when the scoped user is not the target's owner.
  """
  @spec update_target(Scope.t() | nil, DeliveryTarget.t(), map()) ::
          {:ok, DeliveryTarget.t()} | {:error, Ecto.Changeset.t()} | {:error, :not_authorized}
  def update_target(scope, %DeliveryTarget{} = target, attrs) do
    case scope_user(scope) do
      nil ->
        {:error, :not_authorized}

      user ->
        if owner?(target, user) do
          target |> DeliveryTarget.changeset(attrs) |> save() |> TargetTelemetry.updated(target)
        else
          {:error, :not_authorized}
        end
    end
  end

  @doc """
  Archives a target the scoped user owns, stamping `archived_at`.

  Only a `:complete` target may be archived: completeness is derived at archive
  time from the target's member goals via `Kanban.Targets.Status.derive/4` —
  there is no stored status column to trust. The gate lives here in the context,
  not in the UI, so no LiveView or API caller can archive an incomplete target.

  Returns:

    * `{:ok, target}` — archived.
    * `{:error, :not_found}` — the target is missing, or is owned by another
      user. Ownership is checked *before* completeness, so a non-owner cannot
      distinguish "exists but incomplete" from "does not exist".
    * `{:error, :not_complete}` — owned, but its derived status is not
      `:complete`. A target with **no** member goals derives `:on_track` (an
      empty target has delivered nothing — see `Status.derive/4`), so it lands
      here too and can never be archived.

  Archiving is idempotent in effect: re-archiving an already-archived complete
  target simply re-stamps `archived_at`.
  """
  @spec archive_target(Scope.t() | nil, integer() | String.t()) ::
          {:ok, DeliveryTarget.t()}
          | {:error, :not_found}
          | {:error, :not_complete}
          | {:error, Ecto.Changeset.t()}
  def archive_target(scope, id) do
    with {:ok, target} <- get_owned_target(scope, id),
         :complete <- Progress.derive_target_status(scope, target) do
      target
      |> DeliveryTarget.archive_changeset(%{archived_at: DateTime.utc_now()})
      |> save()
      |> TargetTelemetry.archived(target)
    else
      {:error, :not_found} -> {:error, :not_found}
      status when is_atom(status) -> {:error, :not_complete}
    end
  end

  @doc """
  Unarchives a target the scoped user owns, clearing `archived_at`.

  Owner-gated exactly as `archive_target/2`, but *not* gated on completeness —
  a target that drifted out of `:complete` while archived (a member goal
  reopened, a new goal assigned) must still be recoverable. Returns
  `{:error, :not_found}` when the target is missing or owned by another user.

  Unarchiving an already-active target is a no-op write that succeeds.
  """
  @spec unarchive_target(Scope.t() | nil, integer() | String.t()) ::
          {:ok, DeliveryTarget.t()} | {:error, :not_found} | {:error, Ecto.Changeset.t()}
  def unarchive_target(scope, id) do
    with {:ok, target} <- get_owned_target(scope, id) do
      target
      |> DeliveryTarget.archive_changeset(%{archived_at: nil})
      |> save()
      |> TargetTelemetry.unarchived(target)
    end
  end

  # The open agent pages show the target of a held task's goal.
  defp save(changeset), do: changeset |> Repo.update() |> NameChanges.target_updated(changeset)

  @doc """
  Attaches `goal` to `target` by setting `goal.target_id`.

  The goal is re-fetched under the caller's board scope first: when it is not
  on an accessible board (or does not exist) the function returns
  `{:error, :not_found}` without writing. The write is delegated to
  `Kanban.Tasks.update_task/2`, whose changeset rejects a `target_id` on a
  non-goal-type task, so a work/defect task yields `{:error, changeset}`.
  """
  @spec assign_goal(Scope.t() | nil, Task.t(), DeliveryTarget.t()) ::
          {:ok, Task.t()}
          | {:error, :not_found}
          | {:error, :not_authorized}
          | {:error, Ecto.Changeset.t()}
  def assign_goal(scope, %Task{} = goal, %DeliveryTarget{} = target) do
    case Queries.fetch_scoped_task(scope, goal.id) do
      nil ->
        {:error, :not_found}

      %Task{} = fetched ->
        with :ok <- authorize_goal_board_write(scope, fetched) do
          fetched
          |> Tasks.update_task(%{target_id: target.id})
          |> TargetTelemetry.goal_assigned(fetched, scope_user(scope))
        end
    end
  end

  @doc """
  Clears the target reference on `goal` (sets `target_id` to `nil`).

  Uses the same board-scoped fetch as `assign_goal/3`; returns
  `{:error, :not_found}` when the goal is missing or on an inaccessible board.
  """
  @spec unassign_goal(Scope.t() | nil, Task.t()) ::
          {:ok, Task.t()} | {:error, :not_found} | {:error, :not_authorized}
  def unassign_goal(scope, %Task{} = goal) do
    case Queries.fetch_scoped_task(scope, goal.id) do
      nil ->
        {:error, :not_found}

      %Task{} = fetched ->
        with :ok <- authorize_goal_board_write(scope, fetched) do
          fetched
          |> Tasks.update_task(%{target_id: nil})
          |> TargetTelemetry.goal_unassigned(fetched, scope_user(scope))
        end
    end
  end

  @doc """
  Lists the goal-type member tasks of `target` that live on boards the scoped
  user can access, each with its `:column` preloaded (so `goal.column.board_id`
  is available to callers such as the target drill-down and
  `member_goal_children/1`). A `nil` scope applies no board filter.

  Goals are returned in ascending numeric identifier order (so `G18` precedes
  `G131`), tie-broken by `id` ascending, via `sort_by_identifier/1`.
  """
  @spec list_member_goals(Scope.t() | nil, DeliveryTarget.t()) :: [Task.t()]
  def list_member_goals(scope, %DeliveryTarget{} = target) do
    Queries.list_member_goals(scope, target)
  end

  @doc """
  Lists goal-type tasks visible to `scope` that are not yet assigned to ANY
  target — the candidates the owner can attach to `target`.

  Only unassigned goals (`is_nil(target_id)`) qualify: a goal already on
  another target is deliberately excluded so assigning here cannot silently
  steal it from someone else's target. Reassignment requires unassigning the
  goal from its current target first. Board scoping mirrors
  `list_member_goals/2` exactly: a `nil` scope applies no board filter. The
  `target` argument is retained for API symmetry with `list_member_goals/2`.

  Candidates are returned in ascending numeric identifier order (so `G18`
  precedes `G131`), tie-broken by `id` ascending, matching
  `list_member_goals/2`.

  ## Options

    * `:exclude_archived` — when `true`, archived goals (those with a set
      `archived_at`) are dropped from the result. Defaults to `false`, so the
      historic behavior (archived goals included) is unchanged.
  """
  @spec list_assignable_goals(Scope.t() | nil, DeliveryTarget.t(), keyword()) :: [Task.t()]
  def list_assignable_goals(scope, %DeliveryTarget{} = _target, opts \\ []) do
    Queries.list_assignable_goals(scope, Keyword.get(opts, :exclude_archived, false))
  end

  @doc """
  Like `list_member_goals/2`, but returns each member goal as a
  `goal_progress_detail/0` (the goal plus its `:flow`/`completed`/`total`/
  `percentage` child fraction) instead of a bare `Task`.

  Every returned goal has both `:column` and `:assigned_to` preloaded so
  callers (such as the Edit Target page's member-goals table) can read
  `goal.column.board_id` and `goal.assigned_to` without further queries. Board
  scoping and per-goal child-count scoping match `list_member_goals/2` exactly;
  a `nil` scope applies no board filter.

  Details are returned in ascending numeric identifier order (so `G18` precedes
  `G131`), tie-broken by `id` ascending, matching `list_member_goals/2`. The
  goals are sorted before `goal_detail_views/1` maps them, which preserves the
  order.
  """
  @spec list_member_goal_details(Scope.t() | nil, DeliveryTarget.t()) ::
          [goal_progress_detail()]
  def list_member_goal_details(scope, %DeliveryTarget{} = target) do
    scope
    |> Queries.list_member_goals_with_owner(target)
    |> Progress.goal_detail_views()
  end

  @doc """
  Like `list_assignable_goals/2`, but returns each candidate goal as a
  `goal_progress_detail/0` instead of a bare `Task`.

  Every returned goal has both `:column` and `:assigned_to` preloaded — note
  `list_assignable_goals/2` preloads neither — so the Edit Target page's
  assignable-goals table can render progress and owner without running Ecto in
  the LiveView. Only unassigned goals (`is_nil(target_id)`) qualify, and board
  scoping matches `list_assignable_goals/2` exactly; a `nil` scope applies no
  board filter.

  Details are returned in ascending numeric identifier order (so `G18` precedes
  `G131`), tie-broken by `id` ascending, matching `list_assignable_goals/2`. The
  goals are sorted before `goal_detail_views/1` maps them, which preserves the
  order.

  ## Options

    * `:exclude_archived` — when `true`, archived goals (those with a set
      `archived_at`) are dropped. Defaults to `false`, so the historic behavior
      (archived goals included) is unchanged. This backs the Edit Target page's
      "hide archived goals" checkbox.
  """
  @spec list_assignable_goal_details(Scope.t() | nil, DeliveryTarget.t(), keyword()) ::
          [goal_progress_detail()]
  def list_assignable_goal_details(scope, %DeliveryTarget{} = _target, opts \\ []) do
    scope
    |> Queries.list_assignable_goals_with_owner(Keyword.get(opts, :exclude_archived, false))
    |> Progress.goal_detail_views()
  end

  @typedoc "See `Kanban.Targets.Progress.target_summary/0`."
  @type target_summary :: Progress.target_summary()

  @typedoc "See `Kanban.Targets.Progress.target_summary_with_goals/0`."
  @type target_summary_with_goals :: Progress.target_summary_with_goals()

  @typedoc "See `Kanban.Targets.Progress.goal_flow/0`."
  @type goal_flow :: Progress.goal_flow()

  @typedoc "See `Kanban.Targets.Progress.goal_progress_detail/0`."
  @type goal_progress_detail :: Progress.goal_progress_detail()

  @typedoc "See `Kanban.Targets.Progress.target_progress/0`."
  @type target_progress :: Progress.target_progress()

  @doc """
  Aggregates every accessible delivery target into the shape the boards-page
  targets strip renders.

  For each target visible to `scope` (via `list_targets/1`), this walks the
  target's board-scoped member goals (`list_member_goals/2`) and, per goal, its
  board-scoped child tasks (`Kanban.Tasks.get_task_children/2`) to produce:

    * `:status` — the read-time `Kanban.Targets.Status.derive/4` verdict
      (`:complete | :on_track | :at_risk | :missed`).
    * `:completed` / `:total` — the single completed/total fraction across ALL
      member goals' child tasks (a childless goal contributes `0/0` to this
      display fraction; when every goal is childless the fraction is `0/0`).
    * `:percentage` — `round(completed / total * 100)`, or `0` when `total == 0`.
    * `:estimated_completion_date` — the calendar day the projection lands on
      when `now` is advanced by remaining tasks × the 50th percentile (median)
      lead time of the non-goal tasks completed on the member goals' boards
      since midnight UTC on the first day of the forecast sample window
      (`Kanban.Forecasts.Compute.window/1`, D488) (`Kanban.Targets.Estimation`,
      W2977). Because the anchor is
      an instant rather than a bare date, work that fits inside the rest of the
      local day estimates *today* (D212). `nil` when every
      member goal is complete, nothing remains, or no task on those boards
      was completed in that window — `nil` means the strip renders no estimate at all. The sample
      costs ONE query for the whole list, not one per target (W1951), on top
      of the N+1 documented below. The estimate also feeds the derivation, so
      an estimate later than the target date reads `:at_risk` (D182) — and
      because every badge read path now supplies the same batched estimate,
      the three surfaces cannot badge one target differently.

  ## Scoping / security

  Every count is derived only from `scope`-filtered reads: `list_member_goals/2`
  restricts to goals on boards the caller can access, and `get_task_children/2`
  is board-scoped to that goal's own board (`goal.column.board_id`). A target
  whose goals live on inaccessible boards is already dropped by
  `list_targets/1`, so no cross-board child counts can leak into a summary.

  ## Time injection

  `now` — a timezone-aware `DateTime` — is injected here at the impure context
  boundary (defaulting to `DateTime.utc_now/0`). `Kanban.Targets.Status.derive/4`
  and `Kanban.Targets.Estimation` stay pure — neither reads the clock.

  The anchor is an instant, not a date, because the estimate needs the time of
  day to know how much of the local day is left (D212). The calendar day
  `Status` derives against is taken from that same instant inside
  `Kanban.Targets.Progress`, so the two can never disagree. Callers that have a
  viewer timezone should pass `Kanban.Timezone.local_now/1`; the
  `DateTime.utc_now/0` default is the exact analogue of the previous
  `Date.utc_today/0` one, since `DateTime.to_date(DateTime.utc_now())` is
  `Date.utc_today()`.

  This issues one member-goal query per target and one child query per goal
  (N+1). That is acceptable for the boards index, which refreshes only every
  30s; a batched version can replace it later without changing the shape.
  """
  @spec list_targets_with_status(Scope.t() | nil, DateTime.t()) :: [target_summary()]
  def list_targets_with_status(scope, now \\ DateTime.utc_now()) do
    scope
    |> list_targets()
    |> then(&Progress.summarize_targets(scope, &1, now))
    |> Enum.map(fn {summary, _goals} -> summary end)
  end

  @doc """
  Like `list_targets_with_status/2`, but each summary map also carries a
  `:goals` key holding the target's member goal tasks (`[Task.t()]`, `:column`
  preloaded — the same structs, in the same order, that `list_member_goals/2`
  returns).

  `Kanban.Targets.DeliveryRollup.build/2` needs both the per-target status
  summary and the raw member-goal list. Fetching them together here means the
  member-goal query runs once per target instead of twice — the summary's own
  fetch plus a second `list_member_goals/2` call the rollup used to make. The
  `:status`/`:completed`/`:total`/`:percentage` fields are identical to a
  `list_targets_with_status/2` row; only the extra `:goals` key is added, so
  existing callers of `list_targets_with_status/2` are unaffected.

  `:estimated_completion_date` is identical to `list_targets_with_status/2`'s,
  computed from the same single batched lead-time sample (W1951), so the
  /agents band and the boards strip can never badge the same target
  differently. The per-target query count is unchanged: the sample costs one
  query for the whole list, not one per target.

  Board scoping, the per-goal child query (N+1) characteristics, and the
  `now` injection are identical to `list_targets_with_status/2`.
  """
  @spec list_targets_with_status_and_goals(Scope.t() | nil, DateTime.t()) :: [
          target_summary_with_goals()
        ]
  def list_targets_with_status_and_goals(scope, now \\ DateTime.utc_now()) do
    scope
    |> list_targets()
    |> then(&Progress.summarize_targets(scope, &1, now))
    |> Enum.map(fn {summary, goals} -> Map.put(summary, :goals, goals) end)
  end

  @doc """
  Owners of every active target, for the target-status sweeper only. See
  `Kanban.Targets.StatusWatermark.list_active_target_owners/0`.
  """
  defdelegate list_active_target_owners(), to: StatusWatermark

  @doc """
  Records the status the target-status sweeper observed. See
  `Kanban.Targets.StatusWatermark.record_observed_status/3`.
  """
  defdelegate record_observed_status(target, status, observed_at), to: StatusWatermark

  @doc """
  Confirms the recorded status in the target-status sweeper's current zone. See
  `Kanban.Targets.StatusWatermark.confirm_observed_status/2`.
  """
  defdelegate confirm_observed_status(target, observed_at), to: StatusWatermark

  @doc "Makes a target depend on another. See `Kanban.Targets.Dependencies.add_dependency/3`."
  defdelegate add_dependency(scope, dependent, predecessor_id), to: Dependencies

  @doc "Removes a target's dependency. See `Kanban.Targets.Dependencies.remove_dependency/3`."
  defdelegate remove_dependency(scope, dependent, predecessor_id), to: Dependencies

  @doc "A target's visible predecessors. See `Kanban.Targets.Dependencies.list_predecessors/2`."
  defdelegate list_predecessors(scope, target), to: Dependencies

  @doc "A target's visible dependents. See `Kanban.Targets.Dependencies.list_dependents/2`."
  defdelegate list_dependents(scope, target), to: Dependencies

  @doc "Targets the owner could add as predecessors. See `Kanban.Targets.Dependencies.list_available_predecessors/2`."
  defdelegate list_available_predecessors(scope, target), to: Dependencies

  @doc "A target's visible neighbours with status, hidden counts and late predecessors. See `Kanban.Targets.Dependencies.dependency_overview/3`."
  defdelegate dependency_overview(scope, target, now), to: Dependencies

  @doc "The most direct predecessors a target may have. See `Kanban.Targets.Dependencies.max_predecessors/0`."
  defdelegate max_predecessors(), to: Dependencies

  @doc "Unscoped ancestor ids. See `Kanban.Targets.Dependencies.predecessor_closure/1`."
  defdelegate predecessor_closure(target_ids), to: Dependencies

  @doc "Unscoped ancestor edges. See `Kanban.Targets.Dependencies.predecessor_edges/1`."
  defdelegate predecessor_edges(target_ids), to: Dependencies

  @doc "Unscoped descendant ids. See `Kanban.Targets.Dependencies.dependent_closure/1`."
  defdelegate dependent_closure(target_ids), to: Dependencies

  @doc """
  Loads one target's full progress payload — the aggregate summary the boards
  strip renders *and* a per-goal breakdown — in a single context call, so a
  LiveView (the target hero and its goals table) never runs Ecto queries.

  `target_or_id` may be a `%DeliveryTarget{}` the caller already holds (the
  common case — the drill-down LiveView fetches it via `get_owned_target/2`),
  or a target id, which is resolved through the board-scoped `get_target/2`.

  Returns `%{summary: target_summary(), goals: [goal_progress_detail()]}`:

    * `:summary` — identical in shape and meaning to a `list_targets_with_status/2`
      row: `:status` (`Kanban.Targets.Status.derive/4`), the aggregate
      `:completed`/`:total` child fraction across all member goals, and
      `:percentage`. Its `:estimated_completion_date` is computed exactly as
      the boards strip computes it (W1951 — a batch of one, so one lead-time
      query when the target is estimable and none otherwise), so the drill-down
      badge always matches the strip. Archived targets, being necessarily
      `:complete`, still read `nil` through the all-complete gate.
    * `:goals` — one entry per accessible member goal, each carrying the goal
      task, its column-bucketed `:flow` map (`%{done, review, doing, ready,
      backlog, total}`), and that goal's own `:completed`/`:total`/`:percentage`.

  A target with no accessible member goals returns a `0/0`, `0%`, `:on_track`
  summary and an empty `:goals` list — it never raises. When `target_or_id` is
  an id that resolves to no accessible target, `{:error, :not_found}` is
  returned (mirroring `get_target/2`).

  ## Scoping / security

  Board scoping is enforced exactly as in `list_targets_with_status/2`:
  `list_member_goals/2` drops goals on boards the caller cannot access, and each
  goal's child query is board-scoped to that goal's own board — so no
  cross-board child counts can leak. The id form additionally re-checks target
  visibility through `get_target/2` before any child read.

  Like `list_targets_with_status/2`, `now` is injected at this impure
  boundary (defaulting to `DateTime.utc_now/0`) so
  `Kanban.Targets.Status.derive/4` and `Kanban.Targets.Estimation` stay pure.
  One member-goal query per call plus one child query per goal
  (N+1) — acceptable for a single drill-down page, matching the module's
  documented stance.
  """
  @spec get_target_progress(
          Scope.t() | nil,
          DeliveryTarget.t() | integer() | String.t(),
          DateTime.t()
        ) :: target_progress() | {:error, :not_found}
  def get_target_progress(scope, target_or_id, now \\ DateTime.utc_now())

  def get_target_progress(scope, %DeliveryTarget{} = target, now) do
    Progress.build_target_progress(scope, target, now)
  end

  def get_target_progress(scope, id, now) when is_integer(id) or is_binary(id) do
    case get_target(scope, id) do
      {:ok, target} -> Progress.build_target_progress(scope, target, now)
      {:error, :not_found} = error -> error
    end
  end

  # --- Query / auth helpers -------------------------------------------------

  # Writing a goal's `target_id` lands on the goal's board, so board-write
  # access (:owner or :modify) on THAT board is required — membership alone is
  # not enough. The target-owner check upstream does not cover this: a target
  # owner who is only a read-only member of the goal's board must not be able
  # to set or clear the goal's target linkage (W1677 M1).
  defp authorize_goal_board_write(scope, %Task{column: %{board_id: board_id}}) do
    case scope_user(scope) do
      nil ->
        {:error, :not_authorized}

      %{id: user_id} ->
        if Boards.get_user_access(board_id, user_id) in [:owner, :modify] do
          :ok
        else
          {:error, :not_authorized}
        end
    end
  end

  defp scope_user(%Scope{user: %{id: _} = user}), do: user
  defp scope_user(_), do: nil
end
