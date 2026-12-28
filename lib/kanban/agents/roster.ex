defmodule Kanban.Agents.Roster do
  @moduledoc """
  Builds the agent roster — the ordered list of `Agent` structs derived from
  the visible Task set, with each agent's status, stuck/dormant flags, owner,
  current task, and per-agent throughput counters.

  Extracted from `Kanban.Agents` so roster derivation lives behind a single-
  responsibility boundary (mirroring `Kanban.Agents.Metrics`). The shared task
  set, owner/identity resolution, and per-task counters come from
  `Kanban.Agents`; `Kanban.Agents.list_agents/1` and `list_agents_from/1`
  re-export this module so callers use the public API unchanged.

  ## Current work belongs to the claimer

  A task in Doing or Review is the current work of the agent that claimed it,
  `claimed_by_agent` under its `assigned_to` owner, and of the agent that
  created or completed it only when `claimed_by_agent` is nil (W3170). The
  rule lives in `Kanban.Agents.Claims`. The agent's status, `stuck` flag,
  `current_task` and `current_tasks` come from the tasks it holds this way;
  the creator of a task someone else claimed keeps it in its counts and
  activity time, but not as current work. A claimer who never created or
  completed a task still gets a roster entry.

  ## Stuck agents

  An agent is **stuck** when it holds a stuck Doing task — it has stalled
  mid-work. A Doing task whose current claim has sent a heartbeat (its
  `last_signal_at` falls in a later second than its `claimed_at`; the claim
  writes both, so its own write is not a heartbeat) is stuck after the silent
  threshold (30 minutes) with no signal, measured from `last_signal_at` or,
  when later, its verdict or its return to Doing from Review
  (`Kanban.AgentActivity.Liveness.last_signal/1`). A heartbeat in
  the claim's own second cannot be told apart from the claim and is not
  counted. A
  Doing task with no heartbeat, from an agent on an older plugin, is stuck
  when its most recent activity is older than the stuck threshold
  (60 minutes). Both thresholds come from config through
  `Kanban.Agents.signal_thresholds/0`. A task in Review is never stuck: the
  agent is waiting on a human, not stalled. Nor is one whose agent waits for its
  user (`Kanban.AgentActivity.Liveness.waiting?/2`). Reported as the independent
  `Agent.stuck` boolean, orthogonal to `:working` / `:waiting` / `:idle`.

  ## Signal

  Each `current_tasks` entry carries `signal`, the task's light from
  `Kanban.AgentActivity.Liveness.signal_state/3` (`:active`, `:quiet`,
  `:silent`, `:failed`, `:waiting_for_you`, or nil with no heartbeat), and
  `last_signal_at`, the time that light was judged from
  (`Liveness.last_signal/1`, a UTC `DateTime`; nil when the signal is nil). It is
  that time, not the raw column, so the light and its age agree after a review
  returns a task to Doing. The agent's `signal` is the worst of its entries'
  (`:waiting_for_you`, `:failed`, `:silent`, `:quiet`, `:active`; nil when none
  has one). It changes neither `stuck` nor its rule: a Silent task is always
  stuck too, since both use the silent threshold on Doing tasks, while a legacy
  task can be stuck with no signal. `failed` reads the hook outcome alone, so it
  can be true while `signal` is nil. An entry also carries `user_wait`, what its
  agent waits for from its user and since when (`Liveness.user_wait/2`), or nil.

  ## Dormant agents

  An agent is **dormant** when its most recent activity is older than
  `@dormant_threshold_days` (14 days). Dormant agents remain in the roster
  (flagged via `Agent.dormant`) but are excluded from the fleet-health rollup.

  ## Archived tasks

  This is a product rule, not a default: an archived task is no current
  work, even when it was archived while still in Doing or Review. The agent's status (`:working` / `:waiting` / `:idle`),
  its `stuck` flag and its `current_task` are taken from its unarchived tasks
  only (`Kanban.Agents.unarchived?/1`), so an archived task never makes an
  agent working or stuck, and never makes a goal or target stalled through
  `Kanban.Targets.DeliveryRollup`.

  An archived task, completed work archived later included, is still work
  the agent did, so everything else counts it: the `today` and `last_7d` completed counts, `success_rate`,
  `last_active_at` (and so the roster order and the `dormant`
  flag), and the owner the agent is shown under. An agent whose only tasks
  are archived stays on the roster, `:idle` and not stuck.
  """

  alias Kanban.AgentActivity.Liveness
  alias Kanban.Agents
  alias Kanban.Agents.Agent
  alias Kanban.Agents.Claims
  alias Kanban.Agents.HookOutcome
  alias Kanban.Agents.Rollup
  alias Kanban.Agents.TaskStep

  # Sentinel recency for an agent with no tasks at all, so it sorts to the
  # bottom of the roster. Agents that have tasks always derive a real timestamp.
  @epoch_recency ~N[0000-01-01 00:00:00]

  # An agent whose most recent activity is older than this many days is
  # classified as dormant.
  @dormant_threshold_days Kanban.Agents.ShownTasks.idle_days()

  @doc """
  Builds the agent roster from an already-fetched task list, ordered by most
  recent activity (newest first), ties broken alphabetically by identity.
  """
  @spec from_tasks([Kanban.Tasks.Task.t()], String.t()) :: [Agent.t()]
  def from_tasks(tasks, timezone \\ "Etc/UTC") do
    today = Agents.local_today(timezone)

    tasks
    |> distinct_agent_identities()
    |> Enum.map(&{&1, [&1]})
    |> build_roster(tasks, {today, timezone}, {nil, nil})
  end

  @doc """
  Builds the roster with every subagent rolled up under its parent (W3171).

  Each identity `{name, owner_key}` is counted under
  `Kanban.Agents.Rollup.rolled_identity/1`: a subagent's tasks count under its
  parent's name and the same owner, and the parent's `via` lists the subagent
  names it worked through, sorted. A parent with no work of its own still gets
  an entry. Everything an entry carries is derived once from the union of its
  members' tasks, so a task the parent created and its subagent claimed is
  counted once, the status takes the members' strongest (working, then
  waiting, then idle), and `dormant` reads the latest activity of any member.

  `from_tasks/2` stays the per-identity roster that
  `Kanban.Targets.DeliveryRollup` reads.

  `states`, from `Kanban.Agents.TaskStep.states/1`, gives each
  `current_tasks` entry its step fields (`Kanban.Agents.Claims.held_refs/3`);
  without it the entries keep their five keys and `signal`. `outcomes`, from
  `Kanban.Agents.HookOutcome.outcomes/1`, gives each entry `last_hook_outcome`
  and `failed`, and the agent `failed` when any of its entries is. Without it
  no entry is `:failed`.
  """
  @spec rolled_up_from_tasks(
          [Kanban.Tasks.Task.t()],
          String.t(),
          TaskStep.states() | nil,
          HookOutcome.outcomes() | nil
        ) :: [Agent.t()]
  def rolled_up_from_tasks(tasks, timezone \\ "Etc/UTC", states \\ nil, outcomes \\ nil) do
    today = Agents.local_today(timezone)

    tasks
    |> distinct_agent_identities()
    |> Enum.group_by(&Rollup.rolled_identity/1)
    |> Enum.to_list()
    |> build_roster(tasks, {today, timezone}, {states, outcomes})
  end

  # The identities whose work the roster entry `identity` counts once subagents
  # are rolled up: the identity itself and every subagent identity in `tasks`
  # that rolls up to it.
  defp members(tasks, identity) do
    rolled =
      tasks
      |> distinct_agent_identities()
      |> Enum.filter(&(Rollup.rolled_identity(&1) == identity))

    Enum.uniq([identity | rolled])
  end

  # The tasks any of the member identities took part in: created, completed or
  # live-claimed. Each task appears once, however many members touched it.
  defp member_tasks(tasks, members) do
    Enum.filter(tasks, fn task ->
      Enum.any?(
        members,
        &(Claims.created_or_completed_by?(task, &1) or Claims.claimed_by?(task, &1))
      )
    end)
  end

  @doc """
  The tasks among `tasks` that the rolled-up roster entry `identity` holds
  now: the unarchived tasks its `status`, `stuck`, `failed` and
  `current_tasks` are read from.
  """
  @spec held_tasks([Kanban.Tasks.Task.t()], {String.t(), String.t()}) :: [Kanban.Tasks.Task.t()]
  def held_tasks(tasks, identity), do: held_by_members(tasks, members(tasks, identity))

  # Sort by identity first (name, then owner_key), then stable-sort by recency
  # descending: because `Enum.sort_by/3` is stable, identities with equal
  # recency keep the name/owner-ascending order as a deterministic tiebreak.
  defp build_roster(groups, tasks, day, task_fields) do
    groups
    |> Enum.map(&with_member_tasks(&1, tasks))
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.sort_by(&(&1 |> elem(2) |> recency()), {:desc, NaiveDateTime})
    |> Enum.map(&build_agent(&1, day, task_fields))
  end

  defp with_member_tasks({identity, members}, tasks),
    do: {identity, members, member_tasks(tasks, members)}

  # The set of distinct agent identities present in the task set, each a
  # `{name, owner_key}` tuple (W1244). An agent is keyed by name AND owning
  # human, so two operators running a same-named agent are two identities; a
  # name with no resolvable owner collapses under the `"none"` sentinel.
  defp distinct_agent_identities(tasks) do
    tasks
    |> Enum.flat_map(&task_identities/1)
    |> Enum.uniq()
  end

  defp task_identities(task) do
    [{task.created_by_agent, task.created_by}, {task.completed_by_agent, task.completed_by}]
    |> Enum.reject(&is_nil(elem(&1, 0)))
    |> Enum.map(fn {name, person} ->
      {name, person |> Agents.to_owner_map() |> Agents.owner_key_for_owner()}
    end)
    |> Enum.uniq()
    |> drop_unowned_twin()
    |> add_claimer(Claims.claimer_identity(task))
  end

  defp add_claimer(identities, nil), do: identities
  defp add_claimer(identities, claimer), do: [claimer | identities]

  # A task one name both created and completed is two agents when two people own
  # them (D527), but a SINGLE one when the owner resolves on only one side (not
  # a phantom "none" split).
  defp drop_unowned_twin([{name, "none"}, {name, _key} = owned]), do: [owned]
  defp drop_unowned_twin([{name, _key} = owned, {name, "none"}]), do: [owned]
  defp drop_unowned_twin(identities), do: identities

  # `via` names the members other than the entry itself, so the per-identity
  # roster, where each entry is its own only member, carries none.
  defp build_agent({{name, owner_key} = identity, members, own_tasks}, day, task_fields) do
    now = now_naive()
    last_active_at = last_active(own_tasks)

    %Agent{
      name: name,
      owner_key: owner_key,
      owner: resolve_owner_for_key(own_tasks, owner_key),
      last_active_at: last_active_at,
      dormant: dormant?(last_active_at, now),
      via: via(members, identity)
    }
    |> Map.merge(current_work_fields(own_tasks, members, now, task_fields))
    |> Map.merge(agent_throughput_fields(own_tasks, day))
  end

  defp via(members, identity), do: members |> List.delete(identity) |> Rollup.via()

  defp held_by_members(tasks, members) do
    Enum.filter(tasks, fn task ->
      Agents.unarchived?(task) and Enum.any?(members, &Claims.holds?(task, &1))
    end)
  end

  # The fields read from the work an identity holds now, split out of
  # build_agent/3 to keep it under the complexity budget. Status, stuck and
  # current work read the unarchived tasks this identity holds (its live
  # claims, or its own unclaimed tasks); the counts, activity time and owner
  # read every task it took part in (see "Archived tasks" and "Current work
  # belongs to the claimer"). The agent is failed when any current task is.
  defp current_work_fields(own_tasks, members, now, {states, outcomes}) do
    held_tasks = held_by_members(own_tasks, members)
    current_tasks = held_tasks |> Claims.held_refs(states, outcomes) |> with_signals(now)

    %{
      status: infer_status(held_tasks),
      stuck: stuck?(held_tasks, now),
      failed: Enum.any?(current_tasks, &(Map.get(&1, :failed) == true)),
      signal: worst_signal(current_tasks),
      current_task: Agents.current_task(held_tasks),
      current_tasks: current_tasks
    }
  end

  # Gives each current_tasks entry its `signal` (`Liveness.signal_state/3`) from
  # the task it describes and the hook outcome already on the entry, with the
  # thresholds read once for the agent, and `last_signal_at`, the time that
  # signal was judged from (nil with no signal), `stuck`, whether this one task is
  # stuck (`stuck_task?/2`), `stalls_at`, when time alone will make it so
  # (`Liveness.stalls_at/3`), and `user_wait`, its agent's wait for its user.
  # Computed on every path, so a roster built without step states or outcomes
  # still carries it (nil, or from the heartbeat and the wait alone). No query:
  # it reads fields the task rows hold.
  defp with_signals(refs, now) do
    thresholds = Agents.signal_thresholds()

    Enum.map(refs, fn {task, entry} ->
      state =
        task
        |> Map.put(:last_hook_outcome, Map.get(entry, :last_hook_outcome))
        |> Liveness.signal_state(thresholds, now)

      Map.merge(entry, %{
        signal: state,
        stuck: stuck_task?(task, now),
        stalls_at: Liveness.stalls_at(task, thresholds, now),
        last_signal_at: signal_time(state, task),
        user_wait: Liveness.user_wait(task, now)
      })
    end)
  end

  defp signal_time(nil, _task), do: nil

  defp signal_time(_state, task) do
    # A light with no signal at all is a wait's: the wait alone gives it.
    if at = Liveness.last_signal(task), do: DateTime.from_naive!(at, "Etc/UTC")
  end

  # The agent's signal: the worst of its entries', waiting for you, failed, silent,
  # quiet, then active. nil when none has one: an entry with no heartbeat is ignored.
  @signal_rank %{active: 0, quiet: 1, silent: 2, failed: 3, waiting_for_you: 4}

  defp worst_signal(entries) do
    entries
    |> Enum.map(& &1.signal)
    |> Enum.reject(&is_nil/1)
    |> case do
      [] -> nil
      signals -> Enum.max_by(signals, &Map.fetch!(@signal_rank, &1))
    end
  end

  # The per-agent throughput counters, split out of build_agent/3 to keep it
  # under the complexity budget. The today/7d counts anchor their day boundary
  # to the viewer's local `today`/`timezone` so they match the header stats.
  defp agent_throughput_fields(own_tasks, {today, timezone}) do
    %{
      today: Agents.count_completed_on_day(own_tasks, today, timezone),
      last_7d: Agents.count_completed_within(own_tasks, today, 7, timezone),
      success_rate: Agents.success_rate(own_tasks)
    }
  end

  # Resolves the human owner map for an identity from its already-identity-scoped
  # tasks. Returns nil for the `"none"` sentinel (no resolvable human).
  defp resolve_owner_for_key(_own_tasks, "none"), do: nil

  defp resolve_owner_for_key(own_tasks, owner_key) do
    Enum.find_value(own_tasks, fn task ->
      owner_for_matching_key(Agents.to_owner_map(task.created_by), owner_key) ||
        owner_for_matching_key(Agents.to_owner_map(task.completed_by), owner_key) ||
        owner_for_matching_key(Claims.claim_owner_map(task), owner_key)
    end)
  end

  defp owner_for_matching_key(owner, owner_key) do
    if owner && Agents.owner_key_for_owner(owner) == owner_key, do: owner
  end

  # Latest activity timestamp across an agent identity's tasks, reusing the same
  # recency rule used to pick an agent's most recent task. Returns a
  # `NaiveDateTime` so the roster can be ordered newest-first.
  defp recency(own_tasks) do
    case most_recent_task(own_tasks) do
      nil -> @epoch_recency
      task -> Agents.task_recency(task)
    end
  end

  # Status is derived from the board column, not the `:in_progress` status,
  # because that status spans both Doing and Review. An agent is `:working`
  # only when it holds a Doing-column task; an agent whose tasks sit in the
  # Review column (and none in Doing) is `:waiting`; everything else is `:idle`.
  defp infer_status(tasks) do
    cond do
      Enum.any?(tasks, &Agents.doing?/1) -> :working
      awaiting_review?(tasks) -> :waiting
      true -> :idle
    end
  end

  defp awaiting_review?(tasks) do
    Enum.any?(tasks, &Agents.in_review?/1)
  end

  defp most_recent_task([]), do: nil

  defp most_recent_task(tasks) do
    Enum.max_by(tasks, &Agents.task_recency/1, NaiveDateTime)
  end

  # The agent's most recent activity timestamp, reusing the same recency rule
  # used to order the roster. nil only when the agent has no tasks (which does
  # not occur for a derived agent — it always has at least one task).
  defp last_active(own_tasks) do
    case most_recent_task(own_tasks) do
      nil -> nil
      task -> Agents.task_recency(task)
    end
  end

  # An agent is dormant when its most recent activity is older than
  # @dormant_threshold_days. An agent with no activity timestamp is not dormant.
  defp dormant?(nil, _now), do: false

  defp dormant?(last_active_at, now) do
    cutoff = NaiveDateTime.add(now, -@dormant_threshold_days * 24 * 60 * 60, :second)
    NaiveDateTime.compare(last_active_at, cutoff) == :lt
  end

  # An agent is stuck when any of its Doing tasks is stuck (stuck_task?/2) —
  # it has stalled mid-work. A Review task is never stuck: the agent is
  # waiting on a human review, not stalled (W3170).
  defp stuck?(tasks, now) do
    Enum.any?(tasks, &stuck_task?(&1, now))
  end

  @doc """
  Whether one task is stuck before `now`, a UTC `NaiveDateTime` that defaults
  to the wall clock. A task in Review is never stuck, nor is one whose agent
  waits for its user (`Kanban.AgentActivity.Liveness.waiting?/2`). A Doing task
  whose claim has sent a heartbeat is stuck when its `last_signal_at` is older
  than the silent threshold (30 minutes); one with no heartbeat when its most
  recent activity is older than the stuck threshold (60 minutes). Both
  thresholds come from `Kanban.Agents.signal_thresholds/0`. The rule that sets
  an agent's `stuck` flag, for a reader that needs it task by task.
  """
  @spec stuck_task?(map(), NaiveDateTime.t()) :: boolean()
  def stuck_task?(task, now \\ now_naive()) do
    Agents.doing?(task) and not Liveness.waiting?(task, now) and stale?(task, now)
  end

  defp stale?(task, now) do
    %{silent_minutes: silent, stuck_minutes: stuck} = Agents.signal_thresholds()

    if Liveness.heartbeat?(task),
      do: older_than?(Liveness.last_signal(task), now, silent),
      else: older_than?(Agents.task_recency(task), now, stuck)
  end

  defp older_than?(stamp, now, minutes) do
    NaiveDateTime.compare(stamp, NaiveDateTime.add(now, -minutes * 60, :second)) == :lt
  end

  defp now_naive, do: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

  @doc """
  Orders agents for the `/agents` roster with the live ordering, so the agents
  that need attention come first (`docs/plans/LIVE-AGENT-VIEW-DESIGN.md`,
  section 6). Pure: it reads only the agents and `now`.

    1. **Failed hook** agents: any current task's latest hook outcome failed
       or timed out and no newer attempt has started (`Kanban.Agents.HookOutcome`),
       whether the task is in Doing or Review, longest in their current step
       first (the Working key below; one with no Doing task comes last).
    2. **Silent** and legacy **stuck** agents, longest on their current task
       first. A Silent task always sets `stuck` (the same threshold, on a Doing
       task) and a failed hook always sets `failed`, so the `failed` and
       `stuck` flags give groups 1 and 2 with no check of `signal`.
    3. **Active** and **Quiet** (working) agents, longest in their current
       step first, measured from the current task's `step_started_at` (its
       `current_tasks` entry) to `now`, or from its `claimed_at` when no step
       is known. An agent with neither comes after those with one. Failed
       and stuck agents use the same key.
    4. **Between tasks**: agents with a live session between tasks
       (`Kanban.Agents.BetweenTasks`) and no Doing claim, most recent signal
       first. A waiting agent with a live session sorts here and keeps its
       `:waiting` status.
    5. **Waiting** for review, most recently active first.
    6. **Idle** agents, most recently active first; no activity time comes last.
    7. **Dormant** agents, most recently active first. The `/agents` page
       leaves them out through `Kanban.Agents.displayed_roster/1`, so this group
       only orders a list that still holds them.

  Agents with equal keys are ordered by name, then by owner key, so the order
  never depends on the input order.
  """
  @spec live_order([Agent.t()], DateTime.t()) :: [Agent.t()]
  def live_order(agents, %DateTime{} = now) do
    Enum.sort_by(agents, &live_order_key(&1, now))
  end

  # {group, time key, name, owner_key}. A nil time key sorts after every
  # integer (Erlang term order puts numbers before atoms), so a missing
  # claim or activity time goes last in its group.
  defp live_order_key(agent, now) do
    {live_group(agent), live_time_key(agent, now), agent.name, agent.owner_key}
  end

  defp live_group(%Agent{failed: true}), do: 0
  defp live_group(%Agent{stuck: true}), do: 1
  defp live_group(%Agent{dormant: true}), do: 6
  defp live_group(%Agent{status: :working}), do: 2
  defp live_group(%Agent{between_tasks: [_ | _]}), do: 3
  defp live_group(%Agent{status: :waiting}), do: 4
  defp live_group(%Agent{}), do: 5

  # Failed, stuck and working: minus the seconds in the current step (else on the
  # current task), so the longest comes first. Between tasks: seconds since the
  # newest signal. Everyone else: seconds since the last activity, so the most
  # recent comes first.
  defp live_time_key(%Agent{failed: failed, stuck: stuck, status: status} = agent, now)
       when failed or stuck or status == :working,
       do: seconds_in_step(agent, now)

  defp live_time_key(%Agent{between_tasks: [%{last_signal_at: at} | _]}, now),
    do: DateTime.diff(now, at, :second)

  defp live_time_key(%Agent{last_active_at: nil}, _now), do: nil

  defp live_time_key(%Agent{last_active_at: last_active_at}, now),
    do: now |> DateTime.to_naive() |> NaiveDateTime.diff(last_active_at, :second)

  defp seconds_in_step(agent, now) do
    case step_started_at(agent) || claimed_at(agent.current_task) do
      %DateTime{} = since -> -DateTime.diff(now, since, :second)
      nil -> nil
    end
  end

  # The step start on the current task's own `current_tasks` entry.
  defp step_started_at(%Agent{current_task: %{identifier: identifier}, current_tasks: tasks}),
    do: Enum.find_value(tasks, &(&1.identifier == identifier and Map.get(&1, :step_started_at)))

  defp step_started_at(_agent), do: nil

  defp claimed_at(%{claimed_at: %DateTime{} = claimed_at}), do: claimed_at
  defp claimed_at(_current_task), do: nil
end
