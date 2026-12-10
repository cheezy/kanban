defmodule Kanban.Targets.AppTargets do
  @moduledoc """
  The app's Targets list and Target screen (`GET /api/me/targets` and `GET
  /api/me/targets/:id`, W2763, docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md
  §6.16, §6.17, §7.10).

  It composes `Kanban.Targets.DeliveryRollup`, `Kanban.Targets` and
  `Kanban.Plans` and runs no query of its own, so the status, the estimate and
  the counts are the web's, never the app's. It is called directly by
  `KanbanWeb.API.Me.TargetController`, so `Kanban.Targets`, already over the
  module-size guideline, does not grow.

  ## The time zone

  Both reads take `:timezone`, the device's zone, else `"Etc/UTC"`, and read
  `now` in it once, so the rollup and the target's progress derive against the
  same local instant (D123, D212), as `/agents` and `/targets/:id` derive
  against the browser's. `:now` exists for tests.

  ## The list

  `DeliveryRollup.build/2`'s targets, in its order (soonest target date first):
  every active target with at least one member goal on a board the person can
  see, as `/agents` and the boards strip list them. Archived targets are left
  out. Each row carries the rollup's status and estimate, the `completed` and
  `total` task counts of its summary, the member-goal count, `owner`
  (`Kanban.Targets.owner?/2`) and `can_open`: true exactly when `detail/3`
  opens the target for the person, read for the whole list in one query
  (`Kanban.Targets.viewable_target_ids/2`, the rule
  `Kanban.Targets.get_viewable_target/2` applies).

  Plans on cross-board lists (design §7.10): member goals on boards the plan
  does not unlock (`Kanban.Plans.unlocked_board_ids/1`) are left out of
  `goal_count`, and a target with no member goal on an unlocked board is left
  out of the list. A target's status and counts stay the web's.

  ## The detail

  The web's viewer rule (W2975): `Kanban.Targets.get_viewable_target/2` opens
  the target for its owner, or read-only for anyone who can reach the board of
  every member goal, archived goals included, and answers `{:error,
  :not_found}` for everyone else, so a refusal looks like a missing target.
  `owner` is `Kanban.Targets.owner?/2`, false for a viewer, and `can_open` is
  true. Editing, archiving and goal assignment stay owner-only. The counts and
  member goals are
  `Kanban.Targets.get_target_progress/3`'s, as `/targets/:id` reads them; the
  status, the estimate and the stalled goals are the target's rollup entry
  (`Kanban.Targets.DeliveryRollup.build_target/3`, the entry `build/2` gives
  it, built for this target alone), as the risk explanation on `/agents`
  reads them. A target the rollup
  has no entry for (archived, or with no visible member goal) takes its status
  and estimate from its progress summary and has no stalled goals. Goal rows
  and stalled goals on boards outside the plan are left out.

  `risk` is present only when the status is `:at_risk` and there is a
  structured reason to give: an estimate that slipped past the target date
  (`Kanban.Targets.Status.slipped?/2`), or stalled goals. Unlike
  `KanbanWeb.TargetRiskExplainer`, it carries no reason for the no-estimate
  calendar-lag fallback (D495): the app contract has no field for one yet, so
  such a target has `risk: nil`. Each stalled goal names its stalled agents with their
  reasons, `:stuck` and/or `:dormant`, in that order.

  ## Dependencies

  Behind the `:target_dependencies` flag (W3165), every row of both reads
  carries `depends_on`, its direct predecessors the person can view, and
  `hidden_dependency_count`, how many they cannot
  (`Kanban.Targets.AppDependencies`, read for the whole list at once; only
  predecessors that are not rows of the list add queries). A row the person cannot open (`can_open` false) shows none, as the
  web shows dependencies only on a target page the person can open. A present
  `risk` carries `waiting_on`, the predecessor the estimate waits on, named
  only when the person can view it; `risk` itself stays `nil` under the rule
  above, so nothing waiting never makes a risk. With the flag off for the
  person, `depends_on` is empty, `hidden_dependency_count` 0 and `waiting_on`
  `nil`, and no dependency is read.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Agents.Agent
  alias Kanban.FeatureFlags
  alias Kanban.Plans
  alias Kanban.Targets
  alias Kanban.Targets.AppDependencies
  alias Kanban.Targets.DeliveryRollup
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Targets.Status
  alias Kanban.Tasks
  alias Kanban.Tasks.AppGoals
  alias Kanban.Tasks.Task
  alias Kanban.Timezone

  # `can_open`, `depends_on` and `hidden_dependency_count` are set by list/2
  # and detail/3; a program's member-target rows (`Kanban.Programs.AppPrograms`)
  # reuse this type without them.
  @type row :: %{
          required(:target) => DeliveryTarget.t(),
          required(:status) => Status.status(),
          required(:estimated_completion_date) => Date.t() | nil,
          required(:goal_count) => non_neg_integer(),
          required(:completed) => non_neg_integer(),
          required(:total) => non_neg_integer(),
          required(:owner) => boolean(),
          optional(:can_open) => boolean(),
          optional(:depends_on) => [AppDependencies.dependency()],
          optional(:hidden_dependency_count) => non_neg_integer()
        }

  @type stalled_agent :: %{name: String.t(), reasons: [:stuck | :dormant]}

  @type stalled_goal :: %{goal: Task.t(), agents: [stalled_agent()]}

  # `waiting_on` is added by detail/3; risk/4 leaves it out.
  @type risk :: %{
          required(:slipped) => %{estimate: Date.t(), target_date: Date.t()} | nil,
          required(:stalled) => [stalled_goal()],
          optional(:waiting_on) => AppDependencies.waiting_on() | nil
        }

  @type detail :: %{target: row(), goals: [AppGoals.entry()], risk: risk() | nil}

  @doc """
  The person's targets, as `t:row/0`. Options: `:timezone` (default
  `"Etc/UTC"`) and `:now`. A scope with no user lists nothing.
  """
  @spec list(Scope.t() | nil, keyword()) :: [row()]
  def list(scope, opts \\ [])

  def list(%Scope{user: %User{} = user} = scope, opts) do
    {zone, now} = clock(opts)
    entries = DeliveryRollup.build(scope, timezone: zone, now: now).targets

    entries
    |> list_rows(user)
    |> put_can_open(scope)
    |> put_dependencies(scope, now, entries)
  end

  def list(_scope, _opts), do: []

  defp list_rows(entries, user) do
    unlocked = entries |> Enum.flat_map(& &1.goals) |> unlocked()

    entries
    |> Enum.map(&list_row(&1, unlocked, user))
    |> Enum.reject(&(&1.goal_count == 0))
  end

  @doc """
  The Target screen for the target `id` the person may view
  (`Kanban.Targets.get_viewable_target/2`), as `t:detail/0`. Options as
  `list/2`. `{:error, :not_found}` when the person may not view it, it does
  not exist, or the scope has no user.
  """
  @spec detail(Scope.t() | nil, integer(), keyword()) :: {:ok, detail()} | {:error, :not_found}
  def detail(scope, id, opts \\ []) do
    with {:ok, target} <- Targets.get_viewable_target(scope, id) do
      {zone, now} = clock(opts)
      progress = Targets.get_target_progress(scope, target, now)
      entry = rollup_entry(scope, zone, now, target)
      detail = build_detail(target, progress, entry, Targets.owner?(target, scope.user))
      {:ok, put_detail_dependencies(detail, scope, now, waiting_source(entry, progress.summary))}
    end
  end

  defp build_detail(target, progress, entry, owner?) do
    goals = Enum.map(progress.goals, & &1.goal)
    unlocked = unlocked(goals)
    visible = Enum.filter(goals, &on_unlocked?(&1, unlocked))
    {status, estimate} = status_and_estimate(entry, progress.summary)

    %{
      target: %{
        target: target,
        status: status,
        estimated_completion_date: estimate,
        goal_count: length(visible),
        completed: progress.summary.completed,
        total: progress.summary.total,
        owner: owner?,
        can_open: true
      },
      goals: Tasks.goal_rows_for_app(visible),
      risk: risk(status, estimate, target.target_date, stalled(entry, unlocked))
    }
  end

  @doc """
  The risk reason for a target, or `nil` when there is none to give: only an
  `:at_risk` status with a slipped estimate or stalled goals has one.
  """
  @spec risk(Status.status(), Date.t() | nil, Date.t(), [stalled_goal()]) :: risk() | nil
  def risk(:at_risk, estimate, target_date, stalled) do
    case {slipped(estimate, target_date), stalled} do
      {nil, []} -> nil
      {slipped, stalled} -> %{slipped: slipped, stalled: stalled}
    end
  end

  def risk(_status, _estimate, _target_date, _stalled), do: nil

  @doc "An agent's stall reasons, `:stuck` before `:dormant`."
  @spec reasons(Agent.t()) :: [:stuck | :dormant]
  def reasons(%Agent{stuck: stuck, dormant: dormant}) do
    [{stuck, :stuck}, {dormant, :dormant}]
    |> Enum.filter(fn {flag, _reason} -> flag end)
    |> Enum.map(fn {_flag, reason} -> reason end)
  end

  defp clock(opts) do
    zone = Keyword.get(opts, :timezone) || "Etc/UTC"
    {zone, Keyword.get(opts, :now) || Timezone.local_now(zone)}
  end

  defp list_row(entry, unlocked, user) do
    %{
      target: entry.target,
      status: entry.status,
      estimated_completion_date: entry.estimated_completion_date,
      goal_count: Enum.count(entry.goals, &on_unlocked?(&1, unlocked)),
      completed: entry.completed,
      total: entry.total,
      owner: Targets.owner?(entry.target, user)
    }
  end

  # One query for the whole list, so every row's can_open is the answer
  # detail/3 would give that person.
  defp put_can_open(rows, scope) do
    openable = Targets.viewable_target_ids(scope, Enum.map(rows, & &1.target.id))
    Enum.map(rows, &Map.put(&1, :can_open, MapSet.member?(openable, &1.target.id)))
  end

  # Every openable row's dependencies in one batch; a predecessor that is also
  # a row shows the status and estimate of its own row.
  defp put_dependencies(rows, scope, now, entries) do
    deps = row_dependencies(rows, scope, now, entries)
    Enum.map(rows, &Map.merge(&1, Map.get(deps, &1.target.id, AppDependencies.empty())))
  end

  defp row_dependencies(rows, scope, now, entries) do
    if FeatureFlags.enabled?(scope, :target_dependencies) do
      ids = for %{can_open: true, target: target} <- rows, do: target.id
      AppDependencies.for_targets(scope, ids, now, Map.new(entries, &known_entry/1))
    else
      %{}
    end
  end

  defp known_entry(entry) do
    {entry.target.id, Map.take(entry, [:target, :status, :estimated_completion_date])}
  end

  defp put_detail_dependencies(detail, scope, now, waiting) do
    {deps, waiting_on} =
      if FeatureFlags.enabled?(scope, :target_dependencies) do
        id = detail.target.target.id
        deps = scope |> AppDependencies.for_targets([id], now) |> Map.fetch!(id)
        {deps, AppDependencies.waiting_on(waiting, deps)}
      else
        {AppDependencies.empty(), nil}
      end

    %{
      detail
      | target: Map.merge(detail.target, deps),
        risk: put_waiting_on(detail.risk, waiting_on)
    }
  end

  defp put_waiting_on(nil, _waiting_on), do: nil
  defp put_waiting_on(risk, waiting_on), do: Map.put(risk, :waiting_on, waiting_on)

  defp waiting_source(nil, summary), do: Map.get(summary, :waiting_on)
  defp waiting_source(entry, _summary), do: entry.waiting_on

  defp rollup_entry(scope, zone, now, %DeliveryTarget{} = target),
    do: DeliveryRollup.build_target(scope, target, timezone: zone, now: now)

  defp status_and_estimate(nil, summary), do: {summary.status, summary.estimated_completion_date}
  defp status_and_estimate(entry, _summary), do: {entry.status, entry.estimated_completion_date}

  defp stalled(nil, _unlocked), do: []

  defp stalled(entry, unlocked) do
    entry.stalled_details
    |> Enum.filter(&on_unlocked?(&1.goal, unlocked))
    |> Enum.map(fn %{goal: goal, agents: agents} ->
      %{goal: goal, agents: Enum.map(agents, &%{name: &1.name, reasons: reasons(&1)})}
    end)
  end

  defp slipped(estimate, target_date) do
    if Status.slipped?(estimate, target_date),
      do: %{estimate: estimate, target_date: target_date}
  end

  defp unlocked(goals) do
    goals |> Enum.map(&board_id/1) |> Enum.uniq() |> Plans.unlocked_board_ids()
  end

  defp on_unlocked?(goal, unlocked), do: MapSet.member?(unlocked, board_id(goal))

  defp board_id(%Task{column: %{board_id: board_id}}), do: board_id
end
