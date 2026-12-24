defmodule Kanban.Agents.Metrics do
  @moduledoc """
  Fleet-level aggregate rollups derived from the visible Task set.

  This module holds the read-only aggregate functions for the Agents view —
  the daily header counters and the fleet-health rollup. They were extracted from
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
  rules as `header_stats/1`; lets the Agents view share one fetch. `today` is as in
  `completed_today/3`, which decides the completed count.
  """
  @spec header_stats_from([Kanban.Tasks.Task.t()], String.t(), Date.t() | nil) :: %{
          created_today: non_neg_integer(),
          claimed_today: non_neg_integer(),
          completed_today: non_neg_integer(),
          approved_today: non_neg_integer()
        }
  def header_stats_from(tasks, timezone \\ "Etc/UTC", today \\ nil) do
    today = today || local_today(timezone)

    %{
      created_today: count_on_day(tasks, :inserted_at, today, timezone),
      claimed_today: count_on_day(tasks, :claimed_at, today, timezone),
      completed_today: tasks |> completed_today(timezone, today) |> length(),
      approved_today: count_approved_on(tasks, today, timezone)
    }
  end

  @doc """
  The `tasks` completed today in `timezone`: the one rule behind the header's
  completed count and the wall's list of them (`Kanban.Agents.FinishedToday`).

  `today` is the viewer's current day, read from the clock when it is nil. A caller
  that shows both reads it once and gives it to both, so that they agree at
  midnight.
  """
  @spec completed_today([map()], String.t(), Date.t() | nil) :: [map()]
  def completed_today(tasks, timezone \\ "Etc/UTC", today \\ nil),
    do: on_day(tasks, :completed_at, today || local_today(timezone), timezone)

  @typedoc "The fleet-health counts of `fleet_health/1` and `fleet_health_from/1`."
  @type fleet_health :: %{
          working: non_neg_integer(),
          waiting: non_neg_integer(),
          idle: non_neg_integer(),
          stuck: non_neg_integer(),
          silent: non_neg_integer(),
          failed_hook: non_neg_integer()
        }

  @doc """
  Returns fleet-health rollup counts for the scoped agent set.

  The returned map carries one count per dimension:

    * `:working` / `:waiting` / `:idle` — number of agents in each derived
      `Agent.status`. These three partition the agent set.
    * `:stuck` — number of agents whose `Agent.stuck` flag is set and whose
      `Agent.signal` is nil, so only agents with no heartbeat (a legacy
      agent past the 60-minute rule). An agent that sends heartbeats and has
      gone quiet is counted in `:silent` instead. An agent holding a stuck
      legacy claim beside a heartbeating one has a signal, so it is not
      counted here: it is under `:silent` or `:failed_hook` when its signal
      is one of those, and in neither count when it is Active or Quiet.
      Because stuck-ness is orthogonal to status (see the "Stuck agents"
      section of `Kanban.Agents`), this is a cross-cutting count that
      overlaps the status buckets — a stalled `:working` agent is counted in
      both `:working` and `:stuck`.
    * `:silent` — number of agents whose `Agent.signal` is `:silent`.
    * `:failed_hook` — number of agents whose `Agent.signal` is `:failed`.
      An agent whose hook failed on a claim with no heartbeat has no signal
      and is in neither.

  An agent is counted once in `:stuck`, `:silent` and `:failed_hook` at most,
  by its worst signal; the three overlap the status buckets the same way.

  Counts are derived from `Kanban.Agents.list_agents/1`, so the status and
  stuck rules are shared verbatim (no drift) and the `:scope` board filtering
  is respected. **Dormant agents are excluded** (see the "Dormant agents"
  section of `Kanban.Agents`), so the rollup reflects only live agents. An
  empty (or all-dormant) agent set returns all zeros.
  """
  @spec fleet_health(keyword()) :: fleet_health()
  def fleet_health(opts \\ []), do: fleet_health_from(Agents.list_agents(opts))

  @doc """
  Fleet-health rollup computed from an already-built agent list. Same shape and
  dormant-exclusion rule as `fleet_health/1`; the caller supplies the roster so
  it is built only once. Pass the full roster (including dormant agents) — this
  function applies the dormant exclusion itself.
  """
  @spec fleet_health_from([Agents.Agent.t()]) :: fleet_health()
  def fleet_health_from(agents) do
    # Dormant agents are excluded so the rollup reflects only live agents — a
    # long tail of weeks-idle agents must not inflate the idle bucket.
    live_agents = Enum.reject(agents, & &1.dormant)

    %{
      working: working_count_from(live_agents),
      waiting: Enum.count(live_agents, &(&1.status == :waiting)),
      idle: Enum.count(live_agents, &idle?/1),
      stuck: Enum.count(live_agents, &Agents.Agent.legacy_stuck?/1),
      silent: count_signal(live_agents, :silent),
      failed_hook: count_signal(live_agents, :failed)
    }
  end

  defp count_signal(agents, signal), do: Enum.count(agents, &(&1.signal == signal))

  @doc """
  The Working count of an already-built roster: one for each task a live (not
  dormant) agent holds in Doing, plus one for each live session between tasks
  (the agent's `between_tasks`, `Kanban.Agents.BetweenTasks`). The Doing tasks
  are the agent's `current_tasks` entries whose `column` is `:doing`; entries in
  Review are not counted, and an archived task never has an entry. This is the
  one Working count: `fleet_health_from/1` takes its `:working` from it, and so
  do the `/agents` header, the decisions summary's `agents_working` and
  `Kanban.Agents.working_count_for_app/2`.

  It counts claims, not agents, so it can be larger than the number of agents
  that are working: an agent holding three tasks in Doing counts three, and two
  sessions with one name count as two. Given a rolled-up roster
  (`Kanban.Agents.list_rolled_up_agents_from/2`) a parent and its subagents are
  one entry whose `current_tasks` holds the tasks of all of them, so each task
  still counts once. The other `fleet_health_from/1` buckets (waiting, idle,
  stuck, silent, failed hook) stay per agent.
  """
  @spec working_count_from([Agents.Agent.t()]) :: non_neg_integer()
  def working_count_from(agents) do
    agents
    |> Enum.reject(& &1.dormant)
    |> Enum.reduce(0, fn agent, count ->
      count + doing_task_count(agent) + length(agent.between_tasks)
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

  @doc """
  Whether the agent counts as idle. An agent between tasks keeps status `:idle`
  on the wire but is working, so it does not.
  """
  @spec idle?(Agents.Agent.t()) :: boolean()
  def idle?(%{status: :idle, between_tasks: []}), do: true
  def idle?(_agent), do: false

  defp doing_task_count(%{current_tasks: tasks}), do: Enum.count(tasks, &(&1.column == :doing))

  # --- private helpers -------------------------------------------------------

  defp count_on_day(tasks, field, date, timezone),
    do: tasks |> on_day(field, date, timezone) |> length()

  defp on_day(tasks, field, date, timezone) do
    Enum.filter(tasks, fn task ->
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

  # Local-day helpers live on `Kanban.Agents` as the single source of truth so
  # the header and roster counts all anchor to the same local
  # "today"/date boundary. These thin wrappers keep the call sites terse.
  defp local_today(timezone), do: Agents.local_today(timezone)
  defp local_date(dt, timezone), do: Agents.local_date(dt, timezone)
end
