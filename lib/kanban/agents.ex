defmodule Kanban.Agents do
  @moduledoc """
  Derives AI agent state from existing Task records.

  This is a read-only context. It performs no writes and persists no Agent
  records. All derived data comes from existing fields on
  `Kanban.Tasks.Task` — `created_by_agent`, `completed_by_agent`,
  `claimed_at`, `completed_at`, `reviewed_at`, `inserted_at`,
  `review_status`, `status`, and `time_spent_minutes`.

  This module is the public API and the single source of truth for the scoped
  task fetch and the shared per-task primitives. The derivation concerns are
  split into focused sibling modules, each behind a single-responsibility
  boundary, that delegate the shared task set and counters back here:

    * `Kanban.Agents.Queries` — the scoped task fetch/projection
      (`fetch_tasks/1`, `fetch_target_bridged_tasks/1`), re-exported through the
      delegates below. `Kanban.Agents.ShownTasks` decides which tasks it loads.
    * `Kanban.Agents.Roster` — the agent roster (status, stuck/dormant flags,
      per-agent throughput), incl. the stuck/dormant classification rules.
    * `Kanban.Agents.Metrics` — fleet-level aggregate rollups.
    * `Kanban.Agents.AppAgents` — the app's Agents tab: the roster and the
      open goals its agents work on or whose after-goal step failed.
    * `Kanban.Agents.Wall` — one tile per claimed task, one item per session
      between tasks and one per goal whose after-goal step failed for the wall
      view, in the wall's sort order;
    * `Kanban.Agents.FailedGoals` — the goals whose after-goal step failed;
    * `Kanban.Agents.LatestActivity` — the wall's list of what agents did last;
    * `Kanban.Agents.FinishedToday` — the wall's list of the tasks completed today;
    * `Kanban.Agents.UpNext` — the wall's list of the tasks in Ready (called directly);
    * `Kanban.Agents.IdleLimit` — how long an idle agent counts as current;
    * `Kanban.Agents.BetweenTasks` — live sessions between tasks (called directly);
    * `Kanban.Agents.LiveRoster` — the reads and roster `/agents` and the live
      panel share (called directly);
    * `Kanban.Agents.LivePanel` — one agent's live panel and the replay of its
      past tasks (called directly).

  Each is re-exported through the thin wrappers below, so callers continue to
  use the `Kanban.Agents` public API unchanged.

  ## Options

  All public functions accept a keyword list of opts:

    * `:scope` — a `Kanban.Accounts.Scope.t/0`. When provided, results
      are filtered to tasks on boards the scoped user has effective access
      to — a `Kanban.Boards.BoardUser` row, or derived org-admin access
      through `Kanban.Workspaces.Policy`. When `nil` (the default), all
      tasks are considered.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.AgentActivity.Liveness
  alias Kanban.Agents.Agent
  alias Kanban.Agents.AppAgents
  alias Kanban.Agents.Claims
  alias Kanban.Agents.FailedGoals
  alias Kanban.Agents.FinishedToday
  alias Kanban.Agents.HookOutcome
  alias Kanban.Agents.IdleLimit
  alias Kanban.Agents.LatestActivity
  alias Kanban.Agents.Metrics
  alias Kanban.Agents.Queries
  alias Kanban.Agents.Roster
  alias Kanban.Agents.TaskStep
  alias Kanban.Agents.Wall
  alias Kanban.Columns
  alias Kanban.Targets
  alias Kanban.Tasks.Task

  # Board column names that drive an agent's derived status. A task's
  # `:in_progress` status spans both Doing and Review, so status is inferred
  # from the column name instead. These mirror the default column names seeded
  # in `Kanban.Boards`, and match as `Kanban.Columns.named?/2` does (case and
  # surrounding spaces ignored), as the claim and decision rules do.
  @doing_column "Doing"
  @review_column "Review"

  @doc """
  Returns the list of agents derived from Task records.

  An agent is any distinct non-nil value of `completed_by_agent` or
  `created_by_agent` across the visible Task set. The returned list is
  ordered by most recent activity, newest first, so agents working right
  now surface at the top of the roster. Most recent activity is the latest
  timestamp across an agent's tasks (claimed, completed, reviewed, or
  created). Ties — including agents whose only activity is task creation —
  break alphabetically by name for a stable order.
  """
  @spec list_agents(keyword()) :: [Agent.t()]
  def list_agents(opts \\ []), do: opts |> fetch_tasks() |> Roster.from_tasks()

  @doc """
  Builds the agent roster from an already-fetched task list.

  Same contract as `list_agents/1` but operates on a caller-supplied task set
  so the Agents view can fetch once and share the result across every metric.
  """
  @spec list_agents_from([Task.t()], String.t()) :: [Agent.t()]
  def list_agents_from(tasks, timezone \\ "Etc/UTC"), do: Roster.from_tasks(tasks, timezone)

  @doc """
  The roster with every subagent rolled up under its parent agent (W3171); see
  `Kanban.Agents.Roster.rolled_up_from_tasks/2`. Pages show this list, through
  `displayed_roster/1`. With `Kanban.Agents.TaskStep.states/1`'s states, each
  held task carries its current step; with
  `Kanban.Agents.HookOutcome.outcomes/1`'s outcomes, its latest hook outcome
  and Failed state.
  """
  @spec list_rolled_up_agents_from(
          [Task.t()],
          String.t(),
          TaskStep.states() | nil,
          HookOutcome.outcomes() | nil
        ) :: [Agent.t()]
  def list_rolled_up_agents_from(tasks, timezone \\ "Etc/UTC", states \\ nil, outcomes \\ nil),
    do: Roster.rolled_up_from_tasks(tasks, timezone, states, outcomes)

  @doc """
  The agents a roster shows people: drops every dormant agent (the roster's
  own `dormant` flag). Subagents are no longer hidden (W3171): build the list
  with `list_rolled_up_agents_from/2`, which counts their work under their
  parent. The app's Agents tab gets this list; the web `/agents` page folds the
  older idle agents of it (`fold_idle/2`).

  Filter only the list a page displays, never the roster itself:
  `Kanban.Targets.DeliveryRollup` and the app's targets read the full roster's
  stuck and dormant flags to mark goals stalled.
  """
  @spec displayed_roster([Agent.t()]) :: [Agent.t()]
  def displayed_roster(agents), do: Enum.reject(agents, & &1.dormant)

  @doc """
  Orders the roster with the live ordering: Failed, then Silent and legacy
  stuck, then Active and Quiet agents longest in their current step (else on
  their current task) first, then between tasks, waiting, idle, dormant.
  The rule is documented on `Kanban.Agents.Roster.live_order/2`.
  """
  @spec live_order([Agent.t()], DateTime.t()) :: [Agent.t()]
  defdelegate live_order(agents, now), to: Roster

  @doc """
  The wall view's tiles: one per claimed task, one item per live session
  between tasks and one per goal of `failed_goals/2`, in the wall's order. Pass the
  `Kanban.Agents.LiveRoster` claims for the eight-step strips, and the
  `Kanban.Targets.goal_targets/2` map for the goal and target a tile names. It
  runs no query: the claims and the agents' sessions come from the one read
  `/agents` already makes. See `Kanban.Agents.Wall.tiles/4`.
  """
  @spec wall_tiles(
          [Agent.t()],
          %{integer() => map()},
          %{integer() => Targets.goal_target()},
          [FailedGoals.t()]
        ) :: [Wall.tile() | Wall.session_item() | Wall.goal_item()]
  defdelegate wall_tiles(agents, claims \\ %{}, goal_targets \\ %{}, failed_goals \\ []),
    to: Wall,
    as: :tiles

  @doc """
  How many of the agents' tasks need the user: a failed hook, a silent or stuck task,
  or a task waiting for review, and every goal of `failed_goals`. The tiles of
  `wall_tiles/4` in the group `:needs_you`, so give it the same agents and goals.
  It runs no query.
  """
  @spec needs_you_count([Agent.t()], [FailedGoals.t()]) :: non_neg_integer()
  defdelegate needs_you_count(agents, failed_goals \\ []), to: Wall

  @doc """
  The goals on the boards `scope`'s user can see, or on `board_id`, whose after-goal
  step failed and has not succeeded since, in one query. See
  `Kanban.Agents.FailedGoals.list/2`.
  """
  @spec failed_goals(Scope.t() | nil, integer() | nil) :: [FailedGoals.t()]
  defdelegate failed_goals(scope, board_id \\ nil), to: FailedGoals, as: :list

  @doc """
  What `scope`'s agents did last, newest first, at most 10: the newest stored
  events, read in one query with `opts` (`:board_id`, `:limit`) by
  `Kanban.AgentActivity.list_latest/2`, merged with the claims, moves to Review
  and completions of the already loaded `tasks`. Pass the tasks of the same
  scope and board (`Kanban.Agents.LiveRoster`'s `roster_tasks`). See
  `Kanban.Agents.LatestActivity`.
  """
  @spec latest_activity(Scope.t(), [map()], keyword()) :: [LatestActivity.entry()]
  def latest_activity(%Scope{} = scope, tasks, opts \\ []),
    do: scope |> AgentActivity.list_latest(opts) |> LatestActivity.merge(tasks)

  @doc """
  `latest_activity/3`'s list with one `{:agent_activity, payload}` broadcast in
  its place, without a read. See `Kanban.Agents.LatestActivity.add/3`.
  """
  @spec add_latest_activity([LatestActivity.entry()], ActivityPayload.t(), [map()]) ::
          [LatestActivity.entry()]
  defdelegate add_latest_activity(entries, payload, tasks), to: LatestActivity, as: :add

  @doc """
  The app's Agents tab: the roster and the open goals its agents work on or whose
  after-goal step failed, for the boards the plan unlocks. See `Kanban.Agents.AppAgents.overview/2`.
  """
  defdelegate list_agents_for_app(scope, opts \\ []), to: AppAgents, as: :overview

  @doc """
  The Working count of the app's Agents tab, one for each task an agent holds in
  Doing, which the decisions summary's `agents_working` reports. See `Kanban.Agents.AppAgents.working_count/2`.
  """
  defdelegate working_count_for_app(scope, opts \\ []), to: AppAgents, as: :working_count

  @doc """
  The one Working count: one for each task the live roster entries hold in
  Doing (a parent and its subagents in a rolled-up roster share one entry, each
  task still once), plus one for each live session between tasks. It counts
  claims, not agents. See
  `Kanban.Agents.Metrics.working_count_from/1`.
  """
  defdelegate working_count_from(agents), to: Metrics

  @doc """
  Returns aggregate header counters for the Agents view.

  Delegates to `Kanban.Agents.Metrics.header_stats/1`; see there for the
  returned map shape.
  """
  @spec header_stats(keyword()) :: %{
          created_today: non_neg_integer(),
          claimed_today: non_neg_integer(),
          completed_today: non_neg_integer(),
          approved_today: non_neg_integer()
        }
  def header_stats(opts \\ []), do: Metrics.header_stats(opts)

  @doc """
  Header counters computed from an already-fetched task list. Same shape as
  `header_stats/1`; lets the Agents view share one fetch across metrics.

  `timezone` is the viewer's IANA zone — the "today" boundary for the counters
  is derived in it (defaulting to `"Etc/UTC"`,
  with a UTC fallback for an unknown zone). `today` is as in `finished_today/3`.
  """
  @spec header_stats_from([Task.t()], String.t(), Date.t() | nil) :: %{
          created_today: non_neg_integer(),
          claimed_today: non_neg_integer(),
          completed_today: non_neg_integer(),
          approved_today: non_neg_integer()
        }
  def header_stats_from(tasks, timezone \\ "Etc/UTC", today \\ nil),
    do: Metrics.header_stats_from(tasks, timezone, today)

  @doc """
  The wall's Finished today list: a row for each of the loaded `tasks` that
  `header_stats_from/3` counts as completed today, newest first. `today` is the
  viewer's current day in `timezone`, read from the clock when it is nil. See
  `Kanban.Agents.FinishedToday`.
  """
  @spec finished_today([map()], String.t(), Date.t() | nil) :: [FinishedToday.row()]
  def finished_today(tasks, timezone, today \\ nil),
    do: tasks |> Metrics.completed_today(timezone, today) |> FinishedToday.rows()

  @doc """
  Returns fleet-health rollup counts for the scoped agent set.

  Delegates to `Kanban.Agents.Metrics.fleet_health/1`; see there for the
  returned map shape and the dormant-exclusion rule.
  """
  @spec fleet_health(keyword()) :: Metrics.fleet_health()
  def fleet_health(opts \\ []), do: Metrics.fleet_health(opts)

  @doc """
  Fleet-health rollup computed from an already-built agent list. Same shape as
  `fleet_health/1`; the caller supplies the roster so it is built only once.
  """
  @spec fleet_health_from([Agent.t()]) :: Metrics.fleet_health()
  def fleet_health_from(agents), do: Metrics.fleet_health_from(agents)

  # --- Query (delegated to Kanban.Agents.Queries) ----------------------------
  # The scoped task fetch/projection and cap helpers were extracted into
  # `Kanban.Agents.Queries` (W1738). These delegates keep the `Kanban.Agents`
  # public API — the entry points the derivation modules, the LiveView, and the
  # DeliveryRollup bridge call — unchanged.

  @doc false
  defdelegate fetch_tasks(opts), to: Queries

  @doc false
  defdelegate fetch_current_claims(opts), to: Queries

  @doc false
  defdelegate merge_current_claims(tasks, claims), to: Claims, as: :merge

  @doc false
  defdelegate fetch_target_bridged_tasks(opts), to: Queries

  # --- Shared identity primitives --------------------------------------------
  # Owner/identity resolution reused by the modules of this context, exposed
  # here so they share one definition of the rules.

  @doc false
  # The stable, non-sensitive identity key for an owner map (or nil): the
  # owning user's id as a string, or the `"none"` sentinel, so a page can name an
  # agent without leaking the owner's email into the DOM. Keep this the single
  # source of the key rule.
  def owner_key_for_owner(%{id: id}), do: Integer.to_string(id)
  def owner_key_for_owner(_), do: "none"

  @doc """
  The label of the human owner behind an agent, which the wall's tiles, idle strip
  and Finished today list show: the owner's name, else their email, else nil, so
  the agent's name stands alone.
  """
  @spec owner_label(map() | nil) :: String.t() | nil
  def owner_label(%{name: name}) when is_binary(name) and name != "", do: name
  def owner_label(%{email: email}) when is_binary(email) and email != "", do: email
  def owner_label(_owner), do: nil

  @doc false
  # The non-sensitive owner map (id/name/email) for a preloaded user association,
  # or nil when unloaded/absent. Shared by Roster, Claims and BetweenTasks.
  def to_owner_map(%User{} = user), do: %{id: user.id, name: user.name, email: user.email}

  # The projected fetch (fetch_tasks/1) already carries the owner as a plain
  # `%{id, name, email}` map for a present owner, or nil for an absent one; keep
  # it idempotent so the shared call sites work identically on both fetch shapes.
  def to_owner_map(%{id: id, name: name, email: email}) when not is_nil(id),
    do: %{id: id, name: name, email: email}

  def to_owner_map(_), do: nil

  @doc false
  # The tasks belonging to a single agent identity: a task contributes when it
  # was created OR completed by this agent name AND the corresponding human
  # owner matches the identity's owner_key, or when this identity is its live
  # claimer (`Kanban.Agents.Claims`). This is the fix that stops two
  # same-named agents under different humans from pooling their tasks. Used by
  # `Kanban.Targets.DeliveryRollup`. Which of these tasks is the agent's current work is
  # `Claims.holds?/2`'s call, not this one's.
  def filter_by_identity(tasks, identity) do
    Enum.filter(
      tasks,
      &(Claims.created_or_completed_by?(&1, identity) or Claims.claimed_by?(&1, identity))
    )
  end

  # --- Shared per-task primitives --------------------------------------------
  # Per-task facts (recency, column/status checks, completion counts, success
  # rate) reused by the Roster and the other `Kanban.Agents` modules.

  @doc false
  # Latest activity timestamp for a task (completed, claimed, or its
  # `Liveness.last_signal/1`: a signal, a verdict or a return from Review to
  # Doing), falling back to inserted_at, as a `NaiveDateTime`. The single
  # recency rule used to order the roster and to classify stuck/dormant agents.
  def task_recency(task) do
    [task.completed_at, task.claimed_at, Liveness.last_signal(task)]
    |> Enum.reject(&is_nil/1)
    |> Enum.map(&to_naive/1)
    |> case do
      [] -> task.inserted_at
      stamps -> Enum.max(stamps, NaiveDateTime)
    end
  end

  defp to_naive(%NaiveDateTime{} = ndt), do: ndt
  defp to_naive(%DateTime{} = dt), do: DateTime.to_naive(dt)

  @doc """
  The signal thresholds, in minutes, from the `Kanban.Agents` application
  config: `active_minutes` (default 2), under which a signal is Active;
  `silent_minutes` (30), over which a Doing task whose claim has sent a
  heartbeat is Silent; and `stuck_minutes` (60) for one that has not. The one
  place the thresholds are read; `Kanban.AgentActivity.Liveness` and
  `Kanban.Agents.Roster` apply them.
  """
  @spec signal_thresholds() :: %{
          active_minutes: pos_integer(),
          silent_minutes: pos_integer(),
          stuck_minutes: pos_integer()
        }
  def signal_thresholds do
    config = Application.get_env(:kanban, __MODULE__, [])

    %{
      active_minutes: Keyword.get(config, :active_minutes, 2),
      silent_minutes: Keyword.get(config, :silent_minutes, 30),
      stuck_minutes: Keyword.get(config, :stuck_minutes, 60)
    }
  end

  @doc """
  How many hours after its last activity an idle agent stays current, from
  `idle_hours` in the `Kanban.Agents` application config: 24 when it is missing or
  not a positive whole number. The 14 days after which an agent is dormant are a
  rule of `Kanban.Agents.Roster`.
  """
  @spec idle_hours() :: pos_integer()
  defdelegate idle_hours, to: IdleLimit

  @doc """
  When an idle agent's `idle_hours/0` run out: its last activity plus those hours,
  or 1970-01-01T00:00:00Z when its last activity is not known. Nil for an agent
  that holds a task or has a session between tasks, which is always current.
  """
  @spec idle_until(Agent.t()) :: DateTime.t() | nil
  defdelegate idle_until(agent), to: IdleLimit

  @doc """
  `agents` split into the current ones and the older idle ones, whose
  `idle_until/1` is before `now` in whole seconds. Both keep their order.
  """
  @spec fold_idle([Agent.t()], DateTime.t()) :: {[Agent.t()], [Agent.t()]}
  defdelegate fold_idle(agents, now), to: IdleLimit

  @doc false
  # The current-task pill reflects active work only, so it surfaces an
  # unarchived Doing-column task. When an agent has work in both Doing and
  # Review, the Doing task wins; when its only open tasks are in Review, there
  # is no pill. An archived task left in Doing is no current work.
  def current_task(tasks) do
    case Enum.find(tasks, &(unarchived?(&1) and doing?(&1))) do
      nil -> nil
      task -> current_task_ref(task)
    end
  end

  # The claim time travels with it for the live order. Map.get tolerates a
  # projection without the key.
  defp current_task_ref(task) do
    %{
      identifier: task.identifier,
      title: task.title,
      claimed_at: Map.get(task, :claimed_at)
    }
  end

  @doc false
  # Whether a task is not archived. An archived task left in Doing or Review
  # is no current work: the roster's status, stuck flag and current task skip
  # it, while its completed counts and activity time still count it. Reads the
  # projected `archived_at` of both fetches (and `%Task{}` structs); a map
  # without the key counts as unarchived.
  def unarchived?(task), do: is_nil(Map.get(task, :archived_at))

  @doc false
  # Whether a task sits in the Doing column (an agent holding one is `:working`).
  # Shared by Roster's status/stuck classification.
  def doing?(task), do: in_column?(task, @doing_column)

  @doc false
  # Whether a task sits in the Review column (an agent whose only open work is
  # here is `:waiting`). Shared by Roster's status/stuck classification.
  def in_review?(task), do: in_column?(task, @review_column)

  defp in_column?(task, column_name), do: Columns.named?(task.column, column_name)

  @doc false
  # Delegated to `Kanban.Timezone`, the single source of truth for the local
  # day-boundary conversion now shared by the agents and metrics surfaces. Kept
  # here so the existing `Agents.local_today/1` and per-task callers keep one
  # entry point.
  defdelegate local_today(timezone), to: Kanban.Timezone

  @doc false
  defdelegate local_date(dt, timezone), to: Kanban.Timezone

  @doc false
  # Count of tasks completed on `date`, where `date` and each task's completion
  # day are both taken in `timezone` (defaults to UTC for back-compat). Used by
  # the roster's per-agent stats and `Kanban.Agents.Metrics`.
  def count_completed_on_day(tasks, date, timezone \\ "Etc/UTC") do
    Enum.count(tasks, &completed_on?(&1, date, timezone))
  end

  @doc false
  # Count of tasks completed within the trailing `days`-day window ending `today`
  # (inclusive), with the window boundary and each task's completion day taken in
  # `timezone` (defaults to UTC for back-compat). Used by the roster's per-agent
  # stats and `Kanban.Agents.Metrics`.
  def count_completed_within(tasks, today, days, timezone \\ "Etc/UTC") do
    earliest = Date.add(today, -(days - 1))

    Enum.count(tasks, fn task ->
      case task.completed_at do
        nil -> false
        %DateTime{} = dt -> Date.compare(local_date(dt, timezone), earliest) != :lt
      end
    end)
  end

  @doc false
  # Approved over (approved + rejected) across the given tasks, or nil when none
  # have been reviewed. Used by the roster's per-agent success rate.
  def success_rate(tasks) do
    approved = Enum.count(tasks, &(&1.review_status == :approved))
    rejected = Enum.count(tasks, &(&1.review_status == :rejected))

    case approved + rejected do
      0 -> nil
      total -> approved / total
    end
  end

  defp completed_on?(%{completed_at: %DateTime{} = dt}, date, timezone),
    do: local_date(dt, timezone) == date

  defp completed_on?(_task, _date, _timezone), do: false
end
