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
    * `Kanban.Agents.Detail` — the per-agent drill-down.
    * `Kanban.Agents.Metrics` — fleet-level aggregate rollups.
    * `Kanban.Agents.AppAgents` — the app's Agents tab: the roster and the
      open goals its agents work on.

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

  alias Kanban.Accounts.User
  alias Kanban.Agents.Agent
  alias Kanban.Agents.AppAgents
  alias Kanban.Agents.Claims
  alias Kanban.Agents.Detail
  alias Kanban.Agents.Event
  alias Kanban.Agents.Events
  alias Kanban.Agents.Metrics
  alias Kanban.Agents.Queries
  alias Kanban.Agents.Roster
  alias Kanban.Columns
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
  `displayed_roster/1`.
  """
  @spec list_rolled_up_agents_from([Task.t()], String.t()) :: [Agent.t()]
  def list_rolled_up_agents_from(tasks, timezone \\ "Etc/UTC"),
    do: Roster.rolled_up_from_tasks(tasks, timezone)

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
  The app's Agents tab: the roster and the open goals its agents work on, for
  the boards the plan unlocks. See `Kanban.Agents.AppAgents.overview/2`.
  """
  defdelegate list_agents_for_app(scope, opts \\ []), to: AppAgents, as: :overview

  @doc """
  The working agents on the app's Agents tab, which the decisions summary's
  `agents_working` reports. See `Kanban.Agents.AppAgents.working_count/2`.
  """
  defdelegate working_count_for_app(scope, opts \\ []), to: AppAgents, as: :working_count

  @doc """
  The one count of working agents: the live roster entries holding a task in
  Doing by claim, a parent and its subagents once in a rolled-up roster. See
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
          approved_today: non_neg_integer(),
          avg_cycle_minutes: number()
        }
  def header_stats(opts \\ []), do: Metrics.header_stats(opts)

  @doc """
  Header counters computed from an already-fetched task list. Same shape as
  `header_stats/1`; lets the Agents view share one fetch across metrics.

  `timezone` is the viewer's IANA zone — the "today" boundary for the counters
  and the today-scoped cycle time are derived in it (defaulting to `"Etc/UTC"`,
  with a UTC fallback for an unknown zone).
  """
  @spec header_stats_from([Task.t()], String.t()) :: %{
          created_today: non_neg_integer(),
          claimed_today: non_neg_integer(),
          completed_today: non_neg_integer(),
          approved_today: non_neg_integer(),
          avg_cycle_minutes: number()
        }
  def header_stats_from(tasks, timezone \\ "Etc/UTC"),
    do: Metrics.header_stats_from(tasks, timezone)

  @doc """
  Returns fleet-health rollup counts for the scoped agent set.

  Delegates to `Kanban.Agents.Metrics.fleet_health/1`; see there for the
  returned map shape and the dormant-exclusion rule.
  """
  @spec fleet_health(keyword()) :: %{
          working: non_neg_integer(),
          waiting: non_neg_integer(),
          idle: non_neg_integer(),
          stuck: non_neg_integer()
        }
  def fleet_health(opts \\ []), do: Metrics.fleet_health(opts)

  @doc """
  Fleet-health rollup computed from an already-built agent list. Same shape as
  `fleet_health/1`; the caller supplies the roster so it is built only once.
  """
  @spec fleet_health_from([Agent.t()]) :: %{
          working: non_neg_integer(),
          waiting: non_neg_integer(),
          idle: non_neg_integer(),
          stuck: non_neg_integer()
        }
  def fleet_health_from(agents), do: Metrics.fleet_health_from(agents)

  @doc """
  Returns fleet-wide throughput counts and an overall success rate.

  Delegates to `Kanban.Agents.Metrics.throughput_and_success/1`; see there for
  the returned map shape.
  """
  @spec throughput_and_success(keyword()) :: %{
          completed_today: non_neg_integer(),
          completed_7d: non_neg_integer(),
          completed_30d: non_neg_integer(),
          completed_prev_today: non_neg_integer(),
          completed_prev_7d: non_neg_integer(),
          completed_prev_30d: non_neg_integer(),
          success_rate: float()
        }
  def throughput_and_success(opts \\ []), do: Metrics.throughput_and_success(opts)

  @doc """
  Throughput counts and success rate computed from an already-fetched task
  list. Same shape as `throughput_and_success/1`. Pass the viewer's `timezone`
  so `completed_today`/`completed_prev_today` are counted on the local day and
  agree with the header's `completed_today`; omitted, it falls back to UTC.
  """
  @spec throughput_and_success_from([Task.t()], String.t()) :: %{
          completed_today: non_neg_integer(),
          completed_7d: non_neg_integer(),
          completed_30d: non_neg_integer(),
          completed_prev_today: non_neg_integer(),
          completed_prev_7d: non_neg_integer(),
          completed_prev_30d: non_neg_integer(),
          success_rate: float()
        }
  def throughput_and_success_from(tasks, timezone \\ "Etc/UTC"),
    do: Metrics.throughput_and_success_from(tasks, timezone)

  @doc """
  Returns a per-day throughput time-series and an aggregate cycle-time metric.

  Delegates to `Kanban.Agents.Metrics.throughput_trends/1`; see there for the
  returned map shape and the `:days` window option.
  """
  @spec throughput_trends(keyword()) :: %{
          series: [%{date: Date.t(), count: non_neg_integer()}],
          avg_cycle_minutes: number()
        }
  def throughput_trends(opts \\ []), do: Metrics.throughput_trends(opts)

  @doc """
  Per-day throughput series and cycle-time metric computed from an
  already-fetched task list over a `days`-day window. Same shape as
  `throughput_trends/1`. Pass the viewer's `timezone` to bucket each day on the
  local calendar (so the most-recent bar agrees with the local "Completed
  today" stat); omitted, it falls back to UTC bucketing.
  """
  @spec throughput_trends_from([Task.t()], integer(), String.t()) :: %{
          series: [%{date: Date.t(), count: non_neg_integer()}],
          avg_cycle_minutes: number()
        }
  def throughput_trends_from(tasks, days \\ Metrics.default_trend_days(), timezone \\ "Etc/UTC"),
    do: Metrics.throughput_trends_from(tasks, days, timezone)

  @doc """
  The default throughput-trends window (in days). Delegates to
  `Kanban.Agents.Metrics.default_trend_days/0` so callers (e.g. the Agents
  LiveView) can request the default window while passing a viewer timezone.
  """
  @spec default_trend_days() :: pos_integer()
  defdelegate default_trend_days(), to: Metrics

  @doc """
  Returns a per-agent drill-down for the named agent, or `nil` if unknown.

  Derived from the single scoped Task fetch (no N+1) for the agent's own tasks
  (those it created or completed). The returned map contains:

    * `:name` — the agent name (echoed back)
    * `:current_task` — the agent's active Doing-column task as
      `%{identifier, title}`, or `nil` when it holds none
    * `:claims` — claim history: the tasks this agent claimed, each
      `%{identifier, title, at}` (the `claimed_at` time), newest first
    * `:failures` — tasks whose review was rejected, each
      `%{identifier, title, at}` (the `reviewed_at` time), newest first
    * `:recent_activity` — the agent's most recent derived `Event`s
      (create/claim/complete/review), newest first
    * `:activity_series` — a `[%{date, count}]` daily-completion series
    * `:outcome` — `%{approved, rejected, in_progress, success_rate}`

  Returns `nil` for an unknown agent (one with no visible tasks). `:scope`
  board filtering is respected via the shared task fetch, so no task outside
  the scoped board set is surfaced.

  Accepts either an agent identity `{name, owner_key}` (W1244 — drills into only
  that human's agent) or a bare `name` string (back-compat — pools every
  same-named agent across humans). The `/agents` view passes the identity tuple.
  """
  @spec agent_detail({String.t(), String.t()} | String.t(), keyword()) ::
          %{
            name: String.t(),
            current_task: %{identifier: String.t(), title: String.t()} | nil,
            claims: [%{identifier: String.t(), title: String.t(), at: DateTime.t()}],
            failures: [%{identifier: String.t(), title: String.t(), at: DateTime.t()}],
            recent_activity: [Event.t()],
            activity_series: [%{date: Date.t(), count: non_neg_integer()}],
            outcome: %{
              approved: non_neg_integer(),
              rejected: non_neg_integer(),
              in_progress: non_neg_integer(),
              success_rate: float()
            }
          }
          | nil
  def agent_detail(name_or_identity, opts \\ []),
    do: opts |> fetch_tasks() |> Detail.from_tasks(name_or_identity)

  @doc """
  Per-agent drill-down derived from an already-fetched task list. Same shape as
  `agent_detail/2` (or `nil` for an unknown agent). The task list is assumed to
  be scope-filtered already, so no scope is re-applied here.

  Accepts an identity `{name, owner_key}` (per-human) or a bare `name` (pooled).
  """
  @spec agent_detail_from([Task.t()], {String.t(), String.t()} | String.t()) ::
          %{
            name: String.t(),
            current_task: %{identifier: String.t(), title: String.t()} | nil,
            claims: [%{identifier: String.t(), title: String.t(), at: DateTime.t()}],
            failures: [%{identifier: String.t(), title: String.t(), at: DateTime.t()}],
            recent_activity: [Event.t()],
            activity_series: [%{date: Date.t(), count: non_neg_integer()}],
            outcome: %{
              approved: non_neg_integer(),
              rejected: non_neg_integer(),
              in_progress: non_neg_integer(),
              success_rate: float()
            }
          }
          | nil
  def agent_detail_from(tasks, name_or_identity),
    do: Detail.from_tasks(tasks, name_or_identity)

  # --- Query (delegated to Kanban.Agents.Queries) ----------------------------
  # The scoped task fetch/projection and window/cap helpers were extracted into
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

  @doc false
  defdelegate window_start_naive(days_back, timezone), to: Queries

  @doc false
  defdelegate time_range_days_back(range), to: Queries

  @doc false
  defdelegate within_fixed_window(tasks, days_back, timezone), to: Queries

  @doc false
  defdelegate within_time_range(tasks, range, timezone), to: Queries

  # --- Shared identity primitives --------------------------------------------
  # Owner/identity resolution reused by the Roster, Events, and Detail modules,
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
  # same-named agents under different humans from pooling their tasks. Shared by
  # Roster and Detail. Which of these tasks is the agent's current work is
  # `Claims.holds?/2`'s call, not this one's.
  def filter_by_identity(tasks, identity) do
    Enum.filter(
      tasks,
      &(Claims.created_or_completed_by?(&1, identity) or Claims.claimed_by?(&1, identity))
    )
  end

  # --- Shared per-task primitives --------------------------------------------
  # Per-task facts (recency, column/status checks, completion counts, success
  # rate) reused by the Roster, Detail, and Metrics modules.

  @doc false
  # Latest activity timestamp for a task (completed/reviewed/claimed or the
  # claimer's last signal, falling back to inserted_at), as a `NaiveDateTime`.
  # The single recency rule used to order the roster and to classify
  # stuck/dormant agents. `last_signal_at` is read with Map.get so a map from
  # an older projection still works.
  def task_recency(task) do
    [task.completed_at, task.reviewed_at, task.claimed_at, Map.get(task, :last_signal_at)]
    |> Enum.reject(&is_nil/1)
    |> Enum.map(&to_naive/1)
    |> case do
      [] -> task.inserted_at
      stamps -> Enum.max(stamps, NaiveDateTime)
    end
  end

  defp to_naive(%NaiveDateTime{} = ndt), do: ndt
  defp to_naive(%DateTime{} = dt), do: DateTime.to_naive(dt)

  @doc false
  # The current-task pill reflects active work only, so it surfaces an
  # unarchived Doing-column task. When an agent has work in both Doing and
  # Review, the Doing task wins; when its only open tasks are in Review, there
  # is no pill. An archived task left in Doing is no current work. Shared by
  # Roster and Detail.
  def current_task(tasks) do
    case Enum.find(tasks, &(unarchived?(&1) and doing?(&1))) do
      nil -> nil
      task -> %{identifier: task.identifier, title: task.title}
    end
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
  # Approved over (approved + rejected) across the given tasks, or `0.0` when
  # none have been reviewed. Used by the roster's per-agent success rate, the
  # detail outcome breakdown, and `Kanban.Agents.Metrics`.
  def success_rate(tasks) do
    approved = Enum.count(tasks, &(&1.review_status == :approved))
    rejected = Enum.count(tasks, &(&1.review_status == :rejected))

    case approved + rejected do
      0 -> 0.0
      total -> approved / total
    end
  end

  defp completed_on?(%{completed_at: %DateTime{} = dt}, date, timezone),
    do: local_date(dt, timezone) == date

  defp completed_on?(_task, _date, _timezone), do: false
end
