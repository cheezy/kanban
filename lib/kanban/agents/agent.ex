defmodule Kanban.Agents.Agent do
  @moduledoc """
  Represents an AI agent derived from Task records.

  Agents are not persisted as their own schema. They are derived from the
  distinct non-nil values of `created_by_agent` and `completed_by_agent`
  across the visible Task set, and from the `claimed_by_agent` of every task
  held in Doing or Review.

  Current work belongs to the claimer (W3170): `status`, `stuck`,
  `current_task` and `current_tasks` read the tasks the agent holds, its live
  claims in Doing and Review, falling back to the tasks it created or
  completed only when a task has no claimer (`Kanban.Agents.Claims`).
  `current_tasks` lists every held Doing and Review task, Doing first, each
  with its `claimed_at` (nil when its creator holds it without a claim) and its
  `parent_id`, the goal /agents names a delivery target from (W3181);
  `current_task` is the first Doing one, or nil. On the
  rosters of `/agents` and the apps each `current_tasks` entry also carries its current step:
  `step`, `step_started_at`, `live_reporting` and, in Review,
  `waiting_since` and `awaiting_review` (`Kanban.Agents.TaskStep`), and its
  latest hook outcome:
  `last_hook_outcome` and `failed` (`Kanban.Agents.HookOutcome`). The agent's
  own `failed` is true when any of its current tasks is failed; it is a state
  beside the status, not a status, so a failed agent in Doing still counts as
  working. GET /api/me/agents orders its agents by them
  (`Kanban.Agents.Wall.order_agents/1`) and sends the step, its start and the name of a
  failed hook (W3440); an old app version gets them as text too
  (`KanbanWeb.API.Me.AgentRowText`).

  `signal` is the light of the agent's live claims
  (`Kanban.AgentActivity.Liveness`, Live Agent View design section 10.1).
  Each `current_tasks` entry carries its own `signal` (`:active`, `:quiet`,
  `:silent`, `:failed`, `:waiting_for_you`, or nil when the claim has sent no
  heartbeat, as with a legacy agent) and `last_signal_at`, the UTC time that
  signal was judged from (nil when the signal is nil), and the agent's `signal`
  is the worst of its entries': `:waiting_for_you`, then `:failed`, `:silent`,
  `:quiet`, `:active`; nil when no entry has one, including an agent with no
  current task. `stuck` is unchanged by it: it
  keeps its rule, and a Silent task always sets it. `failed` can be true
  while `signal` is nil, when a hook failed on a claim with no heartbeat.
  GET /api/me/agents sends `signal`, with `live_reporting?/1` beside it (W3440).

  Identity is the composite of `name` and `owner_key` (W1244): two agents that
  share a `name` but are run by different humans are distinct agents. `owner_key`
  is the owning user's id as a string, or `"none"` when no human owner resolves
  (so same-named agents with no owner stay a single entry). Group, select, and
  filter on `{name, owner_key}` — never on `name` alone.

  `status` (`:working` / `:waiting` / `:idle`) and `stuck` are independent
  dimensions: `stuck` flags an agent whose Doing task has stalled past a
  threshold; a task waiting in Review never makes an agent stuck. The stuck
  threshold and derivation live in `Kanban.Agents.Roster`.

  `last_active_at` is the agent's most recent activity timestamp (the same
  recency rule used to order the roster), and `dormant` flags an agent whose
  most recent activity is older than the dormancy threshold. The threshold and
  derivation live in `Kanban.Agents`. Dormant agents are excluded from the
  fleet-health rollup so its counts reflect only live agents.

  `via` lists the subagent names whose work this entry counts (W3171), sorted,
  as in `["stride:task-runner"]` on the entry for `"Claude Opus 5.5"` when
  `"Claude Opus 5.5 (stride:task-runner)"` claimed a task. It is filled only on
  the rolled-up roster (`Kanban.Agents.Roster.rolled_up_from_tasks/2`) and is
  empty otherwise. The roll-up rule lives in `Kanban.Agents.Rollup`.

  `between_tasks` lists the agent's live sessions between tasks (Live Agent
  View design section 23, Phase 6), one `%{activity, last_signal_at}` per
  session, newest first, merged in by `Kanban.Agents.BetweenTasks`. An agent
  with a live session and no claim is Between tasks: it counts one in Working
  (`Kanban.Agents.Metrics.working_count_from/1`, which also counts one for each task
  the agent holds in Doing), is never idle or dormant,
  and keeps `status` `:idle`, because the apps decode `status` as a closed
  enum of three values; `KanbanWeb.API.Me.AgentJSON` sends `working` to the app versions
  that show nothing else of the session. A session's key, token and board never reach this
  struct.
  """

  @type status :: :working | :waiting | :idle

  @doc """
  Whether the agent is stuck with no light: `stuck` is true and `signal` is
  nil, so no claim has sent a heartbeat (an agent on an older plugin). Such an
  agent is "Stuck", with "No live reporting" on the task; a stuck agent with a
  signal is shown under its light (Silent) instead. Reads the keys with
  `Map.get/2`, so a plain map lacking either answers false.
  """
  @spec legacy_stuck?(map()) :: boolean()
  def legacy_stuck?(agent), do: Map.get(agent, :stuck) == true and is_nil(Map.get(agent, :signal))

  @doc """
  Whether the agent is stuck with a light: the other half of
  `legacy_stuck?/1`. Its claim reports live, so it is "Silent", never "Stuck".
  """
  @spec silent?(map()) :: boolean()
  def silent?(agent), do: Map.get(agent, :stuck) == true and not is_nil(Map.get(agent, :signal))

  @doc """
  Whether the agent's hook failed and its light does not already say Failed, so
  the Failed marker adds something. A hook that failed on a claim with no
  heartbeat has no light, so it needs the marker.
  """
  @spec failed_marker?(map()) :: boolean()
  def failed_marker?(agent),
    do: Map.get(agent, :failed) == true and Map.get(agent, :signal) != :failed

  @doc """
  Whether anything the agent does now reports live: it has a light, one of its current
  tasks reports live, or it has a live session between tasks. False for an agent on an
  older plugin and for an idle one. The light counts by itself because a wait for the
  user gives one before the claim's first heartbeat.
  """
  @spec live_reporting?(map()) :: boolean()
  def live_reporting?(agent) do
    Map.get(agent, :signal) != nil or
      Map.get(agent, :between_tasks, []) != [] or
      agent |> Map.get(:current_tasks, []) |> Enum.any?(&(Map.get(&1, :live_reporting) == true))
  end

  @type t :: %__MODULE__{
          name: String.t(),
          owner_key: String.t(),
          owner: map() | nil,
          status: status(),
          stuck: boolean(),
          failed: boolean(),
          signal: Kanban.AgentActivity.Liveness.state() | nil,
          last_active_at: NaiveDateTime.t() | nil,
          dormant: boolean(),
          current_task:
            %{
              identifier: String.t(),
              title: String.t(),
              claimed_at: DateTime.t() | nil
            }
            | nil,
          current_tasks: [
            %{
              required(:id) => integer(),
              required(:identifier) => String.t(),
              required(:title) => String.t(),
              required(:column) => :doing | :review,
              required(:parent_id) => integer() | nil,
              required(:claimed_at) => DateTime.t() | nil,
              required(:via) => String.t() | nil,
              optional(:step) => String.t() | nil,
              optional(:step_started_at) => DateTime.t() | nil,
              optional(:live_reporting) => boolean(),
              optional(:waiting_since) => DateTime.t() | nil,
              optional(:awaiting_review) => boolean(),
              optional(:changes_requested) => boolean(),
              optional(:last_hook_outcome) => Kanban.AgentActivity.Steps.hook_outcome() | nil,
              optional(:failed) => boolean(),
              optional(:signal) => Kanban.AgentActivity.Liveness.state() | nil,
              optional(:stuck) => boolean(),
              optional(:user_wait) => map() | nil,
              optional(:last_signal_at) => DateTime.t() | nil
            }
          ],
          today: non_neg_integer(),
          last_7d: non_neg_integer(),
          success_rate: float() | nil,
          via: [String.t()],
          between_tasks: [%{activity: String.t() | nil, last_signal_at: DateTime.t()}]
        }

  defstruct [
    :name,
    :owner,
    :status,
    :current_task,
    :last_active_at,
    signal: nil,
    owner_key: "none",
    stuck: false,
    failed: false,
    dormant: false,
    current_tasks: [],
    today: 0,
    last_7d: 0,
    success_rate: nil,
    via: [],
    between_tasks: []
  ]
end
