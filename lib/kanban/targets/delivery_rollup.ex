defmodule Kanban.Targets.DeliveryRollup do
  @moduledoc """
  Read-only bridge from the agent roster to the delivery targets.

  This is the data foundation for the Phase 2 delivery-centric views: it
  connects each active agent to the delivery target it is contributing toward
  by walking the chain

      agent -> its tasks -> parent goal -> goal's target

  and produces, for every target the caller can access, the derived
  `Kanban.Targets.Status`, the target's member goals, the agents active on it,
  and the goals and agents that have stalled.

  ## What "active on a target" means

  An agent is active on a target when at least one of the agent's tasks (a task
  it created or completed) has a parent goal assigned to that target. A single
  agent can be active on several targets at once — it appears under each.

  ## Agents outside the rollup

  An agent whose tasks never reach a target — because they have no parent goal,
  or the parent goal is not assigned to any target — is not attributed to any
  target.

  The task fetch is bounded to target-bridged tasks (tasks whose parent goal is
  assigned to a target) so the /agents load stays within the database statement
  timeout at production scale (D122). A consequence of that bound is that agents
  whose work never reaches a target are not fetched at all, so `:unrolled_agents`
  is always `[]`. The key is retained in the return shape for API stability; it
  is not currently rendered by any caller.

  ## Stalled goals and agents

  "Stalled" is judged goal by goal, from the goal's own live tasks: its
  unarchived tasks in Doing or Review. A member goal is stalled when an agent
  holding one of them (`Kanban.Agents.Claims.holds?/2`) is stuck on it, because
  that task is itself stuck (`Kanban.Agents.Roster.stuck_task?/2`, the rule
  behind the roster's `stuck` flag), or is `dormant` (no activity past the
  dormancy threshold, the roster's flag) while still holding it.

  An agent's history on a goal never stalls it: a goal whose tasks are all
  done, archived or not started has no live task, so it is never stalled,
  whatever its agents are doing elsewhere. Agents are identified by name and
  owner, so many short sessions of one model under one person are one roster
  agent; judging each goal by its own tasks keeps one stale task from marking
  every goal that agent ever touched. Each stalled detail's agent has its
  `stuck` flag narrowed to that goal, so an agent stuck on another goal's task
  is listed only as `dormant` here, or not at all. Its `signal` is narrowed the
  same way: `:silent` when a stuck task it holds on the goal has a heartbeat,
  nil when every stuck task there is a legacy one (no heartbeat), and the
  roster's own when it is not stuck on the goal. `stalled_agents` keeps the
  roster's own structs.

  ## Scoping / security

  Every read is board-scoped to `scope`. The task set comes from
  `Kanban.Agents.fetch_tasks/1` (board-scoped, goal-excluded), the targets and
  their member goals come from `Kanban.Targets` (board-scoped), and the
  agent->goal->target bridge is derived purely in memory from that already
  board-scoped data — so no target, goal, agent, or status from an inaccessible
  board can leak into the rollup.

  ## Purity / time injection

  `now` (for status derivation and for pacing the completion estimate) and
  `timezone` (for the roster's stuck/dormant clock) are injected at this impure
  boundary — `now` defaults to the local *instant* in `timezone`. The pure
  derivation is deterministic and testable by passing an explicit `now`.

  It is an instant rather than a calendar day because the estimate needs the
  time of day to tell whether the remaining work fits inside the rest of the
  local day (D212); the date the status derives against is taken from that same
  value downstream. Note the option is `:now` — a `:today` key is silently
  ignored and leaves the anchor on the wall clock, so a test passing one would
  be non-deterministic while still looking green.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity.Liveness
  alias Kanban.Agents
  alias Kanban.Agents.Agent
  alias Kanban.Agents.Claims
  alias Kanban.Agents.Roster
  alias Kanban.Targets
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Targets.PredecessorEstimates
  alias Kanban.Targets.Progress
  alias Kanban.Targets.Status
  alias Kanban.Tasks.Task
  alias Kanban.Timezone

  @typedoc """
  One stalled member goal paired with the stalled agents active on it — the
  per-goal breakdown the at-risk explainer renders under a target.
  """
  @type stalled_detail :: %{goal: Task.t(), agents: [Agent.t()]}

  @typedoc """
  One target's rollup entry: the target, its read-time status, its member
  goals, the agents active on it, and the stalled subset of each.

  `completed` and `total` are the target's child-task counts, passed through
  from the status summary the entry is built from rather than recounted, so
  they are the counts the boards strip shows (W2763, the app's Targets list).

  `stalled_details` pairs each stalled goal with the stalled agents active on
  that specific goal (a subset of `stalled_agents`), so a consumer can tie a
  named agent stall to the named goal it is stalling without re-deriving the
  agent→goal bridge.

  `waiting_on` is the summary's `Kanban.Targets.PredecessorEstimates`
  waiting-on, passed through like the counts: the incomplete direct
  predecessor the estimate waits on, by id only, or `nil` (W3165).
  """
  @type target_rollup :: %{
          target: DeliveryTarget.t(),
          status: Status.status(),
          estimated_completion_date: Date.t() | nil,
          completed: non_neg_integer(),
          total: non_neg_integer(),
          goals: [Task.t()],
          agents: [Agent.t()],
          stalled_goals: [Task.t()],
          stalled_agents: [Agent.t()],
          stalled_details: [stalled_detail()],
          waiting_on: PredecessorEstimates.waiting_on() | nil
        }

  @typedoc """
  One target+goal an agent is advancing, with the target's read-time status.
  The `/agents` roster no longer reads it: the card names its target from its
  task's goal (W3181) and the roster is ordered by `Kanban.Agents.live_order/2`
  (W3182).
  """
  @type agent_annotation :: %{
          target: DeliveryTarget.t(),
          goal: Task.t(),
          status: Status.status()
        }

  @typedoc """
  The full delivery rollup: one entry per accessible target (ordered as
  `Kanban.Targets.list_targets_with_status/2` orders them, soonest date first),
  `unrolled_agents` (always `[]` — see the "Agents outside the rollup" moduledoc
  section; retained for API stability), and `agent_targets` — a map from each
  agent's `{name, owner_key}` identity to the target+goal annotations it is
  advancing (empty list for an agent that reaches no target). Both derive from
  the same board-scoped data. The `/agents` roster no longer reads
  `agent_targets` (W3181, W3182); it stays until the rollup leaves `/agents`.
  """
  @type t :: %{
          targets: [target_rollup()],
          unrolled_agents: [Agent.t()],
          agent_targets: %{{String.t(), String.t()} => [agent_annotation()]}
        }

  @doc """
  Builds the delivery rollup for `scope`.

  ## Options

    * `:timezone` — IANA zone anchoring the roster's stuck/dormant clock and the
      default `now` (default `"Etc/UTC"`).
    * `:now` — the `DateTime` used for status derivation and for pacing the
      completion estimate (default: the local instant in `:timezone`). It is an
      instant rather than a date because the estimate needs the time of day to
      know how much of the local day is left (D212); the calendar day used for
      status derivation is taken from this same value downstream. Pass an
      explicit value to keep derivation deterministic in tests.

  Returns `%{targets: [target_rollup()], unrolled_agents: [Agent.t()]}`.
  """
  @spec build(Scope.t() | nil, keyword()) :: t()
  def build(scope, opts \\ []) do
    timezone = Keyword.get(opts, :timezone, "Etc/UTC")
    now = Keyword.get(opts, :now, Timezone.local_now(timezone))

    tasks = fetch_bridged_tasks(scope)
    agents = Roster.from_tasks(tasks, timezone)
    bridges = agent_bridges(agents, tasks)
    target_rollups = build_target_rollups(scope, now, agents, bridges, live_tasks_by_goal(tasks))

    %{
      targets: target_rollups,
      unrolled_agents: unrolled_agents(agents, bridges),
      agent_targets: agent_targets(agents, bridges, target_rollups)
    }
  end

  @doc """
  The rollup entry of one target, as `t:target_rollup/0`: the entry `build/2`
  gives it with the same `scope` and options, or `nil` when `build/2` has none
  (the target is archived, or has no member goal on a board `scope` can see).
  `target` is a `Kanban.Targets.DeliveryTarget` or its id.

  It reads the same board-scoped task set and roster as `build/2`, since an
  agent's stuck and dormant flags come from all of its work, but summarizes
  only this target, so a one-target read (the app's Target screen) does not
  pay for every other target's member goals and status.
  """
  @spec build_target(Scope.t() | nil, DeliveryTarget.t() | integer(), keyword()) ::
          target_rollup() | nil
  def build_target(scope, target, opts \\ [])

  def build_target(scope, %DeliveryTarget{id: id}, opts), do: build_target(scope, id, opts)

  def build_target(scope, target_id, opts) when is_integer(target_id) do
    case visible_target(scope, target_id) do
      nil -> nil
      %DeliveryTarget{} = target -> one_target_rollup(scope, target, opts)
    end
  end

  # The target as `build/2` lists it: active, with a member goal `scope` can see.
  defp visible_target(scope, target_id),
    do: scope |> Targets.list_targets() |> Enum.find(&(&1.id == target_id))

  defp one_target_rollup(scope, target, opts) do
    timezone = Keyword.get(opts, :timezone, "Etc/UTC")
    now = Keyword.get(opts, :now, Timezone.local_now(timezone))

    tasks = fetch_bridged_tasks(scope)
    agents = Roster.from_tasks(tasks, timezone)
    [{summary, goals}] = Progress.summarize_targets(scope, [target], now)

    summary
    |> Map.put(:goals, goals)
    |> target_rollup(agents, agent_bridges(agents, tasks), live_tasks_by_goal(tasks))
  end

  # The board-scoped task set the in-memory bridge needs. Each projected task
  # carries a `parent: %{id, target_id}` map so the bridge can walk task ->
  # parent goal -> target without any further query. `fetch_target_bridged_tasks/1`
  # bounds the fetch to tasks whose parent goal is assigned to a target (D122) —
  # the only tasks that can produce a bridge pair — so the query stays within the
  # database statement timeout at production scale without dropping any
  # attribution. Parent goals share their children's board, so an already
  # board-scoped task set yields only accessible goals.
  #
  # Only the parent goal's `id` and `target_id` are read, and the projected fetch
  # (W1735) resolves them in its join, so no `Repo.preload(:parent)` is needed —
  # the rollup issues one query. The target/status structs the UI renders come
  # from `Kanban.Targets`, a separate path this fetch never touches.
  defp fetch_bridged_tasks(scope) do
    Agents.fetch_target_bridged_tasks(scope: scope)
  end

  # One rollup entry per accessible target. `list_targets_with_status_and_goals/2`
  # returns the target + status AND the member goals in one pass, fetching each
  # target's member goals exactly once — previously the rollup called
  # `list_member_goals/2` a second time per target on top of the fetch inside
  # the status summary (a redundant query per target on every /agents refresh).
  #
  # Since W1951 that status also accounts for the estimated completion date,
  # computed from one batched lead-time query for the whole target list, so the
  # band badges a target exactly as the boards strip does at no per-target query
  # cost. The entry also carries the estimate DATE itself (W1952): the health
  # band renders only a badge, but `KanbanWeb.TargetRiskExplainer` has to name
  # the projected date alongside the target date to explain a slip-driven
  # :at_risk. It is the same value the status was derived from, passed through
  # rather than recomputed.
  defp build_target_rollups(scope, now, agents, bridges, live_by_goal) do
    scope
    |> Targets.list_targets_with_status_and_goals(now)
    |> Enum.map(&target_rollup(&1, agents, bridges, live_by_goal))
  end

  defp target_rollup(
         %{target: target, status: status, goals: goals} = summary,
         agents,
         bridges,
         live_by_goal
       ) do
    target_agents = Enum.filter(agents, &active_on_target?(&1, target.id, bridges))
    stalled_details = stalled_details(goals, target_agents, live_by_goal)

    summary
    |> summary_fields()
    |> Map.merge(%{
      target: target,
      status: status,
      goals: goals,
      agents: target_agents,
      stalled_goals: Enum.map(stalled_details, & &1.goal),
      stalled_agents: stalled_agents(target_agents, stalled_details),
      stalled_details: stalled_details
    })
  end

  # The target's agents named in any stalled detail, as the roster's own
  # structs rather than the per-goal copies with a narrowed `stuck` flag.
  defp stalled_agents(target_agents, stalled_details) do
    named = for d <- stalled_details, a <- d.agents, into: MapSet.new(), do: identity(a)
    Enum.filter(target_agents, &MapSet.member?(named, identity(&1)))
  end

  # The summary's estimate and task counts, passed through rather than
  # recomputed, so the entry carries the values the status was derived from.
  defp summary_fields(summary) do
    %{
      estimated_completion_date: Map.get(summary, :estimated_completion_date),
      completed: Map.get(summary, :completed, 0),
      total: Map.get(summary, :total, 0),
      waiting_on: Map.get(summary, :waiting_on)
    }
  end

  # Each stalled member goal paired with the agents stalling it, in goal order
  # — the per-goal breakdown the at-risk explainer renders. A goal with no
  # stalled agent is left out.
  defp stalled_details(goals, target_agents, live_by_goal) do
    for goal <- goals,
        live = Map.get(live_by_goal, goal.id, []),
        live != [],
        agents = stalled_on_goal(target_agents, live),
        agents != [],
        do: %{goal: goal, agents: agents}
  end

  # The agents stalling one goal, judged only by the goal's own live tasks: an
  # agent stalls it when a task it holds there is stuck, or when it is dormant
  # and still holds one there. Each agent's `stuck` and `dormant` flags are
  # narrowed to this goal, so an agent stuck on another goal's task is not
  # named Stuck here, and so is its `signal`: stuck on this goal, it is
  # `:silent` when a stuck task held here has a heartbeat (a Silent task is
  # always stuck) and nil otherwise (a legacy task); not stuck here, the
  # roster's `signal` is left alone.
  defp stalled_on_goal(target_agents, live) do
    Enum.flat_map(target_agents, fn agent ->
      held = Enum.filter(live, &Claims.holds?(&1, identity(agent)))
      stuck_tasks = Enum.filter(held, &Roster.stuck_task?/1)
      stuck = stuck_tasks != []

      if held != [] and (stuck or agent.dormant),
        do: [narrow(agent, stuck, stuck_tasks)],
        else: []
    end)
  end

  defp narrow(agent, false, _stuck_tasks), do: %{agent | stuck: false}

  defp narrow(agent, true, stuck_tasks) do
    signal = if Enum.any?(stuck_tasks, &Liveness.heartbeat?/1), do: :silent
    %{agent | stuck: true, signal: signal}
  end

  # Member-goal id -> the goal's live tasks: unarchived and in Doing or Review.
  # Only live work can stall a goal; done, archived and not-yet-started tasks
  # never do.
  defp live_tasks_by_goal(tasks) do
    tasks
    |> Enum.filter(&live_task?/1)
    |> Enum.group_by(& &1.parent.id)
  end

  defp live_task?(%{parent: %{id: _, target_id: target_id}} = task) when not is_nil(target_id),
    do: Agents.unarchived?(task) and (Agents.doing?(task) or Agents.in_review?(task))

  defp live_task?(_task), do: false

  # Agents with no bridge at all — every task lacks a parent goal or the parent
  # goal has no target — are returned outside the target rollup.
  defp unrolled_agents(agents, bridges) do
    Enum.filter(agents, fn agent -> Map.get(bridges, identity(agent), []) == [] end)
  end

  # Maps each agent identity to the target+goal annotations it is advancing,
  # resolving the bridge's `{goal_id, target_id}` pairs against the already-built
  # target rollups (so goal/target structs and status come from the same
  # board-scoped derivation — no extra query, no inaccessible data).
  defp agent_targets(agents, bridges, target_rollups) do
    goal_index = goal_index(target_rollups)
    target_index = target_index(target_rollups)

    Map.new(agents, fn agent ->
      id = identity(agent)
      {id, annotations_for(id, bridges, goal_index, target_index)}
    end)
  end

  # goal id -> goal task, across every accessible target's member goals.
  defp goal_index(target_rollups) do
    target_rollups
    |> Enum.flat_map(& &1.goals)
    |> Map.new(&{&1.id, &1})
  end

  # target id -> {target, status}, from the already-built target rollups.
  defp target_index(target_rollups) do
    Map.new(target_rollups, &{&1.target.id, {&1.target, &1.status}})
  end

  defp annotations_for(identity, bridges, goal_index, target_index) do
    bridges
    |> Map.get(identity, [])
    |> Enum.uniq()
    |> Enum.flat_map(&annotation(&1, goal_index, target_index))
  end

  # A single `{goal_id, target_id}` bridge pair resolved to an annotation, or an
  # empty list when either the goal or the target is not in the accessible
  # rollup (defensive — the bridge pairs come from the same scoped data).
  defp annotation({goal_id, target_id}, goal_index, target_index) do
    with %Task{} = goal <- Map.get(goal_index, goal_id),
         {%DeliveryTarget{} = target, status} <- Map.get(target_index, target_id) do
      [%{target: target, goal: goal, status: status}]
    else
      _ -> []
    end
  end

  # Maps each agent identity to the `{goal_id, target_id}` pairs its tasks reach.
  # An agent whose tasks never reach a target maps to `[]`. Built once so the
  # per-target derivation is a pure in-memory lookup.
  defp agent_bridges(agents, tasks) do
    Map.new(agents, fn agent ->
      identity = identity(agent)

      pairs =
        tasks
        |> Agents.filter_by_identity(identity)
        |> Enum.map(&task_bridge/1)
        |> Enum.reject(&is_nil/1)

      {identity, pairs}
    end)
  end

  # The `{goal_id, target_id}` a task reaches, or nil when it has no parent goal
  # or the parent goal is not assigned to a target. Matches the projected
  # `parent: %{id, target_id}` map that fetch_target_bridged_tasks/1 now returns
  # (W1735) — not a `%Task{}` struct.
  defp task_bridge(%{parent: %{id: goal_id, target_id: target_id}})
       when not is_nil(target_id),
       do: {goal_id, target_id}

  defp task_bridge(_task), do: nil

  defp active_on_target?(agent, target_id, bridges) do
    bridges
    |> Map.get(identity(agent), [])
    |> Enum.any?(fn {_goal_id, tid} -> tid == target_id end)
  end

  defp identity(%Agent{name: name, owner_key: owner_key}), do: {name, owner_key}
end
