defmodule Kanban.Agents do
  @moduledoc """
  Derives AI agent state from existing Task records.

  This is a read-only context. It performs no writes and persists no Agent
  or Event records. All derived data comes from existing fields on
  `Kanban.Tasks.Task` — `created_by_agent`, `completed_by_agent`,
  `claimed_at`, `completed_at`, `reviewed_at`, `inserted_at`,
  `review_status`, `status`, and `time_spent_minutes`.

  This module is the public API and the single source of truth for the scoped
  task fetch and the shared per-task primitives. The derivation concerns are
  split into focused sibling modules, each behind a single-responsibility
  boundary, that delegate the shared task set and counters back here:

    * `Kanban.Agents.Queries` — the scoped task fetch/projection
      (`fetch_tasks/1`, `fetch_target_bridged_tasks/1`) and the window/cap
      query helpers, re-exported through the delegates below.
    * `Kanban.Agents.Roster` — the agent roster (status, stuck/dormant flags,
      per-agent throughput), incl. the stuck/dormant classification rules.
    * `Kanban.Agents.Events` — the activity-event stream synthesis.
    * `Kanban.Agents.Metrics` — fleet-level aggregate rollups.
    * `Kanban.Agents.AppAgents` — the app's Agents tab: the roster and the
      open goals its agents work on.
    * `Kanban.Agents.Wall` — one tile per claimed task and one item per session
      between tasks for the wall view, in the wall's sort order;
    * `Kanban.Agents.LatestActivity` — the wall's list of what agents did last;
    * `Kanban.Agents.FinishedToday` — the wall's list of the tasks completed today;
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
    * `:limit` — for `recent_activity/1`, maximum number of events to
      return. Defaults to `50`. Ignored by the other functions.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.AgentActivity.Liveness
  alias Kanban.Agents.Agent
  alias Kanban.Agents.AppAgents
  alias Kanban.Agents.Claims
  alias Kanban.Agents.Event
  alias Kanban.Agents.Events
  alias Kanban.Agents.FinishedToday
  alias Kanban.Agents.HookOutcome
  alias Kanban.Agents.LatestActivity
  alias Kanban.Agents.Metrics
  alias Kanban.Agents.Queries
  alias Kanban.Agents.Roster
  alias Kanban.Agents.TaskStep
  alias Kanban.Agents.Wall
  alias Kanban.Columns
  alias Kanban.Targets
  alias Kanban.Tasks.Task

  @default_event_limit 50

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
  parent. Both the web `/agents` page and the app's Agents tab show this list.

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
  The wall view's tiles: one per claimed task and one item per live session
  between tasks, in the wall's order. Pass the `Kanban.Agents.LiveRoster` claims
  for the eight-step strips, and the `Kanban.Targets.goal_targets/2` map for the
  goal and target a tile names. It runs no query: the claims and the agents'
  sessions come from the one read `/agents` already makes, and beyond that read
  the wall runs only the target lookup and `latest_activity/3`. See
  `Kanban.Agents.Wall.tiles/4`.
  """
  @spec wall_tiles(
          [Agent.t()],
          DateTime.t(),
          %{integer() => map()},
          %{integer() => Targets.goal_target()}
        ) :: [Wall.tile() | Wall.session_item()]
  defdelegate wall_tiles(agents, now, claims \\ %{}, goal_targets \\ %{}), to: Wall, as: :tiles

  @doc """
  How many of the agents' tasks need the user: a failed hook, a silent or stuck task,
  or a task waiting for review. The tiles of `wall_tiles/4` in the group
  `:needs_you`, so give it the same agents. It runs no query.
  """
  @spec needs_you_count([Agent.t()]) :: non_neg_integer()
  defdelegate needs_you_count(agents), to: Wall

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
  The app's Agents tab: the roster and the open goals its agents work on, for
  the boards the plan unlocks. See `Kanban.Agents.AppAgents.overview/2`.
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
  Returns a chronological list of derived activity events.

  Events are synthesized from Task timestamps and returned in descending
  order, capped at the `:limit` option (default `#{@default_event_limit}`).
  """
  @spec recent_activity(keyword()) :: [Event.t()]
  def recent_activity(opts \\ []) do
    recent_activity_from(fetch_tasks(opts), Keyword.get(opts, :limit, @default_event_limit))
  end

  @doc """
  Synthesizes the descending activity-event list from an already-fetched task
  list, capped at `limit`. The cap is applied in Elixir (after sorting), never
  pushed into the DB, so the shared task fetch feeds this without a new query.
  """
  @spec recent_activity_from([Task.t()], non_neg_integer()) :: [Event.t()]
  def recent_activity_from(tasks, limit \\ @default_event_limit),
    do: Events.recent_activity_from(tasks, limit)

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
  # Owner/identity resolution reused by the Roster and Events modules,
  # exposed as @doc false so they share one definition of the rules.

  @doc false
  # The stable, non-sensitive identity key for an owner map (or nil): the
  # owning user's id as a string, or the `"none"` sentinel. Also used by the
  # Agents LiveView to key event filtering without leaking the owner's email
  # into the DOM. Keep this the single source of the key rule.
  def owner_key_for_owner(%{id: id}), do: Integer.to_string(id)
  def owner_key_for_owner(_), do: "none"

  @doc false
  # The non-sensitive owner map (id/name/email) for a preloaded user association,
  # or nil when unloaded/absent. Shared by Roster (identity resolution) and
  # Events (event owner).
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

  @default_idle_hours 24

  @doc """
  How many hours after its last activity an idle agent stays on the web Agents
  page, from `idle_hours` in the `Kanban.Agents` application config: 24 when it is
  missing or not a positive whole number. Only `/agents` applies it
  (`KanbanWeb.AgentsLive.Filters.fold_idle/2`); the 14 days after which an agent
  is dormant are a rule of `Kanban.Agents.Roster`.
  """
  @spec idle_hours() :: pos_integer()
  def idle_hours do
    case Application.get_env(:kanban, __MODULE__, [])[:idle_hours] do
      hours when is_integer(hours) and hours > 0 -> hours
      _missing_or_bad -> @default_idle_hours
    end
  end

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

  # The task's goal (`parent_id`) and claim time travel with it so /agents can
  # name the goal's delivery target (W3181). Map.get tolerates a projection
  # without either key.
  defp current_task_ref(task) do
    %{
      identifier: task.identifier,
      title: task.title,
      parent_id: Map.get(task, :parent_id),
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
