defmodule Kanban.Agents.Metrics do
  @moduledoc """
  Fleet-level aggregate rollups derived from the visible Task set.

  This module holds the read-only aggregate functions for the Agents view —
  the daily header counters, the fleet-health rollup, and the throughput
  time-series with cycle time. They were extracted from
  `Kanban.Agents` (which kept growing past the module-size guideline) so the
  roster/event derivation and the aggregate rollups live behind clear,
  single-responsibility boundaries.

  All functions delegate task fetching, scope filtering, and the shared
  per-task counters back to `Kanban.Agents`, so there is a single source of
  truth for the task set and the counting rules. `Kanban.Agents` re-exposes
  each of these functions through a thin wrapper, so callers continue to use
  the `Kanban.Agents` public API unchanged.

  Every keyword function accepts the same `:scope` option documented on
  `Kanban.Agents`.
  """

  alias Kanban.Agents

  # Default number of trailing days in the throughput time-series window, one
  # bucket per viewer-local day (see `default_trend_days/0`).
  @default_trend_days 14

  @doc """
  Returns aggregate header counters for the Agents view.

  The returned map contains:

    * `:created_today` — count of tasks whose `inserted_at` falls on the
      current local date
    * `:claimed_today` — count of tasks whose `claimed_at` falls on the
      current UTC date
    * `:completed_today` — count of tasks whose `completed_at` falls on
      the current UTC date
    * `:approved_today` — count of tasks whose `reviewed_at` falls on the
      current UTC date with `review_status` `:approved`
  """
  @spec header_stats(keyword()) :: %{
          created_today: non_neg_integer(),
          claimed_today: non_neg_integer(),
          completed_today: non_neg_integer(),
          approved_today: non_neg_integer()
        }
  def header_stats(opts \\ []), do: header_stats_from(Agents.fetch_tasks(opts))

  @doc """
  Header counters computed from an already-fetched task list. Same shape and
  rules as `header_stats/1`; lets the Agents view share one fetch.
  """
  @spec header_stats_from([Kanban.Tasks.Task.t()], String.t()) :: %{
          created_today: non_neg_integer(),
          claimed_today: non_neg_integer(),
          completed_today: non_neg_integer(),
          approved_today: non_neg_integer()
        }
  def header_stats_from(tasks, timezone \\ "Etc/UTC") do
    today = local_today(timezone)

    %{
      created_today: count_on_day(tasks, :inserted_at, today, timezone),
      claimed_today: count_on_day(tasks, :claimed_at, today, timezone),
      completed_today: count_on_day(tasks, :completed_at, today, timezone),
      approved_today: count_approved_on(tasks, today, timezone)
    }
  end

  @doc """
  Returns fleet-health rollup counts for the scoped agent set.

  The returned map carries one count per dimension:

    * `:working` / `:waiting` / `:idle` — number of agents in each derived
      `Agent.status`. These three partition the agent set.
    * `:stuck` — number of agents whose `Agent.stuck` flag is set. Because
      stuck-ness is orthogonal to status (see the "Stuck agents" section of
      `Kanban.Agents`), this is a cross-cutting count that overlaps the status
      buckets — a stalled `:working` agent is counted in both `:working` and
      `:stuck`.

  Counts are derived from `Kanban.Agents.list_agents/1`, so the status and
  stuck rules are shared verbatim (no drift) and the `:scope` board filtering
  is respected. **Dormant agents are excluded** (see the "Dormant agents"
  section of `Kanban.Agents`), so the rollup reflects only live agents. An
  empty (or all-dormant) agent set returns all zeros.
  """
  @spec fleet_health(keyword()) :: %{
          working: non_neg_integer(),
          waiting: non_neg_integer(),
          idle: non_neg_integer(),
          stuck: non_neg_integer()
        }
  def fleet_health(opts \\ []), do: fleet_health_from(Agents.list_agents(opts))

  @doc """
  Fleet-health rollup computed from an already-built agent list. Same shape and
  dormant-exclusion rule as `fleet_health/1`; the caller supplies the roster so
  it is built only once. Pass the full roster (including dormant agents) — this
  function applies the dormant exclusion itself.
  """
  @spec fleet_health_from([Agents.Agent.t()]) :: %{
          working: non_neg_integer(),
          waiting: non_neg_integer(),
          idle: non_neg_integer(),
          stuck: non_neg_integer()
        }
  def fleet_health_from(agents) do
    # Dormant agents are excluded so the rollup reflects only live agents — a
    # long tail of weeks-idle agents must not inflate the idle bucket.
    live_agents = Enum.reject(agents, & &1.dormant)
    by_status = Enum.frequencies_by(live_agents, & &1.status)

    %{
      working: working_count_from(live_agents),
      waiting: Map.get(by_status, :waiting, 0),
      idle: Enum.count(live_agents, &idle?/1),
      stuck: Enum.count(live_agents, & &1.stuck)
    }
  end

  @doc """
  The number of working agents in an already-built roster: the live (not
  dormant) entries whose status is `:working`, which an agent has while it
  holds a task in Doing by claim, plus one for each live session between tasks
  (the agent's `between_tasks`, `Kanban.Agents.BetweenTasks`). This is the one
  count of working agents: `fleet_health_from/1` takes its `:working` from it,
  and so do the `/agents` header, the app's Agents tab and the decisions
  summary's `agents_working`.

  Given a rolled-up roster (`Kanban.Agents.list_rolled_up_agents_from/2`), a
  parent and its subagents are one entry and so count once. Each session
  counts once: an agent holding a claim counts one for the claim and one for
  each of its other sessions between tasks.
  """
  @spec working_count_from([Agents.Agent.t()]) :: non_neg_integer()
  def working_count_from(agents) do
    agents
    |> Enum.reject(& &1.dormant)
    |> Enum.reduce(0, fn agent, count ->
      count + working_claim(agent) + length(agent.between_tasks)
    end)
  end

  @doc """
  The number of live sessions between tasks in an already-built roster: the
  length of each live (not dormant) agent's `between_tasks`, summed. It is the
  between-tasks part of `working_count_from/1`, which the `/agents` header
  shows as "of which N between tasks" beside Working.
  """
  @spec between_tasks_count_from([Agents.Agent.t()]) :: non_neg_integer()
  def between_tasks_count_from(agents) do
    agents
    |> Enum.reject(& &1.dormant)
    |> Enum.reduce(0, fn agent, count -> count + length(agent.between_tasks) end)
  end

  # An agent between tasks keeps status :idle on the wire but is working.
  defp idle?(%{status: :idle, between_tasks: []}), do: true
  defp idle?(_agent), do: false

  defp working_claim(%{status: :working}), do: 1
  defp working_claim(_agent), do: 0

  @doc """
  Per-day throughput series and cycle-time metric computed from an
  already-fetched task list over a `days`-day window, as a map of `:series`
  (one `%{date: Date.t(), count: non_neg_integer()}` bucket per day, oldest
  first, zero-filled, empty for a non-positive `days`) and `:avg_cycle_minutes`
  (the average `time_spent_minutes` across completed tasks, `0.0` when none).
  The agent detail panel uses it; callers that want the default window should
  pass `default_trend_days/0`.

  `timezone` keys each bucket on the viewer's local calendar day (via the same
  `local_today/1` + `count_on_day/4` machinery the header's "Completed today"
  stat uses), so the most-recent bar agrees with that stat.
  An unknown/empty `timezone` falls back to UTC bucketing without raising.
  """
  @spec throughput_trends_from([Kanban.Tasks.Task.t()], integer(), String.t()) :: %{
          series: [%{date: Date.t(), count: non_neg_integer()}],
          avg_cycle_minutes: number()
        }
  def throughput_trends_from(tasks, days \\ @default_trend_days, timezone \\ "Etc/UTC") do
    today = local_today(timezone)

    %{
      series: throughput_buckets(tasks, today, days, timezone),
      avg_cycle_minutes: avg_cycle_minutes(tasks)
    }
  end

  @doc """
  The default throughput-trends window (in days), for callers of
  `throughput_trends_from/3`.
  """
  @spec default_trend_days() :: pos_integer()
  def default_trend_days, do: @default_trend_days

  # --- private helpers -------------------------------------------------------

  defp count_on_day(tasks, field, date, timezone) do
    Enum.count(tasks, fn task ->
      case Map.get(task, field) do
        %DateTime{} = dt ->
          local_date(dt, timezone) == date

        # `inserted_at`/`updated_at` come from bare `timestamps()` and are
        # naive UTC, unlike the `:utc_datetime` claim/complete/review fields.
        # Treat them as UTC so the local-day comparison matches the others.
        %NaiveDateTime{} = ndt ->
          local_date(DateTime.from_naive!(ndt, "Etc/UTC"), timezone) == date

        _ ->
          false
      end
    end)
  end

  defp count_approved_on(tasks, date, timezone) do
    Enum.count(tasks, fn task ->
      task.review_status == :approved and match?(%DateTime{}, task.reviewed_at) and
        local_date(task.reviewed_at, timezone) == date
    end)
  end

  # All-time average `time_spent_minutes` across completed tasks, reported by
  # `throughput_trends_from/3` (the agent detail panel's trends).
  defp avg_cycle_minutes(tasks) do
    minutes =
      tasks
      |> Enum.filter(&(not is_nil(&1.completed_at) and is_integer(&1.time_spent_minutes)))
      |> Enum.map(& &1.time_spent_minutes)

    average(minutes)
  end

  defp average([]), do: 0.0
  defp average(list), do: Enum.sum(list) / length(list)

  # Local-day helpers live on `Kanban.Agents` as the single source of truth so
  # the header, trends, and roster counts all anchor to the same local
  # "today"/date boundary. These thin wrappers keep the call sites terse.
  defp local_today(timezone), do: Agents.local_today(timezone)
  defp local_date(dt, timezone), do: Agents.local_date(dt, timezone)

  # One zero-filled throughput bucket per day across the trailing window, oldest
  # first. Counts each day on the viewer's local calendar via count_on_day/4 (the
  # same shared local-day count the header's "Completed today" stat uses), so
  # the most-recent bar agrees with that stat; an unknown timezone falls back
  # to UTC. A non-positive window yields an empty series.
  defp throughput_buckets(_tasks, _today, days, _timezone) when days < 1, do: []

  defp throughput_buckets(tasks, today, days, timezone) do
    earliest = Date.add(today, -(days - 1))

    earliest
    |> Date.range(today)
    |> Enum.map(fn date ->
      %{date: date, count: count_on_day(tasks, :completed_at, date, timezone)}
    end)
  end
end
