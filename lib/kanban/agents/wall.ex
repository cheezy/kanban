defmodule Kanban.Agents.Wall do
  @moduledoc """
  The wall view's tiles (design section 8): one tile per claimed task, never
  one per agent, so an agent holding a Doing and a Review task gets two, one
  item per live session between tasks, which holds no task, and one per goal
  whose after-goal step failed, which no agent holds. An item's `kind` is
  `:task`, `:session` or `:goal`.

  A session's item comes from its agent's `between_tasks`
  (`Kanban.Agents.BetweenTasks`), which holds no session key, token or board, so
  the item holds none either. Its `id` is the agent's name and owner key with the
  session's place among the agent's sessions, newest signal first.

  A goal's item is a goal of `Kanban.Agents.FailedGoals`. Its `name` and
  `owner_key` are nil, so it is never taken for a tile of the agent that finished
  the goal, which `agent` names: there is no claim, and so no panel, to open.

  Pure: it reads the rolled-up roster (`Kanban.Agents.list_rolled_up_agents_from/4`,
  whose `current_tasks` entries already carry the step, the time it started,
  the last hook outcome and the `signal` from `Kanban.AgentActivity.Liveness`)
  and, for the eight-step strip, the held claims `Kanban.Agents.LiveRoster`
  reads in one query for every task on the page. It never queries, holds no
  threshold and never reads hook output: the failing command on a tile is the
  redacted one the entry already carries. A tile's goal and delivery target are
  the ones `Kanban.Targets.goal_targets/2` found for the page's tasks, so a goal
  with no target, an archived target or a goal the viewer cannot see is not named.

  ## Groups and order

  An item is in one of two groups, by its task's state alone. `need` says what a
  tile of the first one waits for:

    * `:needs_you`: a task whose agent waits for its user (`:answer`), longest
      waiting first, since nothing goes on until the user acts, then a failed
      hook (`:failure`), a task's and a goal's together, the goal's counted from
      its last attempt, then a Silent task (`:silence`; a legacy agent's Stuck task
      counts as Silent, as `Kanban.Agents.Roster.live_order/2` does), then a task
      waiting for review (`:review`), longest waiting first.
    * `:working`: Active and Quiet tasks, longest in the current step first, then
      sessions between tasks, newest signal first, then any other tile: a task that
      stays in Review after its reviewer decided.

  A task in more than one of these states takes the first. Ties break by agent
  name, owner key and the item's id, so the order is the same on every refresh.

  `order_agents/1` puts agents, not tiles, in this order, each by its first item, for
  the apps' Agents tab (`Kanban.Agents.AppAgents`), which lists agents. So the page and
  the apps have one rule for what needs a person.

  A task without a claim can be held by two agents, the one that created it and the
  one that completed it. It gets the first of their tiles.

  ## The strip

  Eight segments, from the steps `Kanban.Agents.LivePanel.Tracker` gives the panel,
  so the two agree on a submitted task: claim, before_doing, explore, plan,
  implement, review, after_doing and complete.
  A task whose claim is not in the claims (unclaimed or moved between the
  roster read and the claims read) still gets its tile, with every segment
  pending.
  """

  alias Kanban.Agents
  alias Kanban.Agents.Agent
  alias Kanban.Agents.FailedGoals
  alias Kanban.Agents.LivePanel.Tracker
  alias Kanban.Targets

  @typedoc "One segment of a tile's strip."
  @type segment :: %{name: String.t(), status: :done | :current | :skipped | :failed | :pending}

  @typedoc "The group of a tile."
  @type group :: :needs_you | :working

  @typedoc "What a tile under Needs you waits for; nil under Working."
  @type need :: :answer | :failure | :silence | :review | nil

  @typedoc "One wall tile; its `id` is the task's id and is stable across refreshes."
  @type tile :: %{
          kind: :task,
          group: group(),
          need: need(),
          id: integer() | nil,
          task_id: integer() | nil,
          name: String.t(),
          owner_key: String.t(),
          owner_name: String.t() | nil,
          via: String.t() | nil,
          identifier: String.t(),
          title: String.t(),
          column: :doing | :review,
          parent_id: integer() | nil,
          goal_target: Targets.goal_target() | nil,
          claimed_at: DateTime.t() | nil,
          step: String.t() | nil,
          step_started_at: DateTime.t() | nil,
          waiting_since: DateTime.t() | nil,
          live_reporting: boolean(),
          steps: [segment()],
          last_hook_outcome: map() | nil,
          failed: boolean(),
          stuck: boolean(),
          signal: atom() | nil,
          last_signal_at: DateTime.t() | nil,
          user_wait: map() | nil
        }

  @typedoc "One live session between tasks; `activity` is what it runs, when the plugin said."
  @type session_item :: %{
          kind: :session,
          group: :working,
          need: nil,
          id: {String.t(), String.t(), non_neg_integer()},
          name: String.t(),
          owner_key: String.t(),
          owner_name: String.t() | nil,
          activity: String.t() | nil,
          last_signal_at: DateTime.t()
        }

  @typedoc """
  One goal whose after-goal step failed: the fields of `t:Kanban.Agents.FailedGoals.t/0`
  but for the command, which is in `last_hook_outcome`, as a task's is.
  """
  @type goal_item :: %{
          kind: :goal,
          group: :needs_you,
          need: :failure,
          id: integer(),
          name: nil,
          owner_key: nil,
          identifier: String.t(),
          title: String.t(),
          board_id: integer(),
          attempts: pos_integer(),
          last_attempt_at: DateTime.t() | nil,
          last_task_id: integer() | nil,
          agent: String.t() | nil,
          owner_name: String.t() | nil,
          person: String.t() | nil,
          finished_last_task: boolean(),
          last_hook_outcome: map()
        }

  # {strip segment, Steps.build step}, in strip order.
  @strip [
    {"claim", "claim"},
    {"before_doing", "before_doing"},
    {"explore", "explorer"},
    {"plan", "planner"},
    {"implement", "implementation"},
    {"review", "reviewer"},
    {"after_doing", "after_doing"},
    {"complete", "complete"}
  ]

  @doc """
  One tile per task the agents hold, one item per session between tasks and one
  per goal of `failed_goals`, in the wall's order.

  `claims` is the `%{task_id => claim}` map of
  `Kanban.AgentActivity.held_claims/2`; without it every strip is pending.
  `goal_targets` is the `%{goal_id => goal_target}` map of
  `Kanban.Targets.goal_targets/2`; without it no tile names a goal or a target.

  A tile holds when a thing started and never how long ago that was: the page compares
  the tiles with the ones it shows and sends each one that differs.
  """
  @spec tiles(
          [Agent.t()],
          %{optional(integer()) => map()},
          %{optional(integer()) => Targets.goal_target()},
          [FailedGoals.t()]
        ) :: [tile() | session_item() | goal_item()]
  def tiles(agents, claims \\ %{}, goal_targets \\ %{}, failed_goals \\ []) do
    failed_goals
    |> Enum.map(&goal_item/1)
    |> Enum.concat(agent_items(agents, claims, goal_targets))
    |> Enum.sort_by(&sort_key/1)
    |> Enum.uniq_by(& &1.id)
  end

  # After every rank of `rank/1`.
  @idle_rank 7

  @doc """
  `agents` in the wall's order, each where the first of its own items stands, so an agent
  in more than one state takes the most urgent. An agent with no item is idle and comes
  after the others, the most recently active first, to the second as in
  `Kanban.Agents.Roster.live_order/2`, and one with no activity last. Ties break by agent
  name, then owner key.
  """
  @spec order_agents([Agent.t()]) :: [Agent.t()]
  def order_agents(agents), do: Enum.sort_by(agents, &agent_sort_key/1)

  defp agent_sort_key(agent) do
    {rank, time} =
      [agent]
      |> agent_items(%{}, %{})
      |> Enum.map(&{rank(&1), time_key(&1)})
      |> Enum.min(fn -> {@idle_rank, idle_time_key(agent.last_active_at)} end)

    {rank, time, agent.name, agent.owner_key}
  end

  defp idle_time_key(nil), do: nil

  defp idle_time_key(%NaiveDateTime{} = at),
    do: -(at |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_unix(:second))

  @doc """
  How many tasks of `agents` and `failed_goals` are under Needs you: the tiles
  `tiles/4` puts in that group, each task once.
  """
  @spec needs_you_count([Agent.t()], [FailedGoals.t()]) :: non_neg_integer()
  def needs_you_count(agents, failed_goals \\ []) do
    needing = for agent <- agents, entry <- agent.current_tasks, need(entry), do: entry.id
    length(Enum.uniq(needing)) + length(failed_goals)
  end

  defp goal_item(goal) do
    {command, goal} = Map.pop!(goal, :failed_command)

    Map.merge(goal, %{
      kind: :goal,
      group: :needs_you,
      need: :failure,
      name: nil,
      owner_key: nil,
      last_hook_outcome: %{
        hook: "after_goal",
        state: "failed",
        attempt: goal.attempts,
        failed_command: command
      }
    })
  end

  defp agent_items(agents, claims, goal_targets),
    do: Enum.flat_map(agents, &(task_tiles(&1, claims, goal_targets) ++ session_items(&1)))

  defp task_tiles(agent, claims, goal_targets) do
    for entry <- agent.current_tasks,
        do: agent |> tile(entry, claims) |> name_goal(goal_targets)
  end

  defp session_items(agent) do
    for {session, position} <- Enum.with_index(agent.between_tasks) do
      %{
        kind: :session,
        group: :working,
        need: nil,
        id: {agent.name, agent.owner_key, position},
        name: agent.name,
        owner_key: agent.owner_key,
        owner_name: Agents.owner_label(agent.owner),
        activity: session.activity,
        last_signal_at: session.last_signal_at
      }
    end
  end

  defp tile(agent, entry, claims) do
    id = Map.get(entry, :id)
    need = need(entry)

    %{
      kind: :task,
      group: if(need, do: :needs_you, else: :working),
      need: need,
      id: id,
      task_id: id,
      name: agent.name,
      owner_key: agent.owner_key,
      owner_name: Agents.owner_label(agent.owner),
      via: Map.get(entry, :via),
      identifier: entry.identifier,
      title: entry.title,
      column: entry.column,
      parent_id: Map.get(entry, :parent_id),
      claimed_at: Map.get(entry, :claimed_at),
      step: Map.get(entry, :step),
      step_started_at: Map.get(entry, :step_started_at),
      waiting_since: Map.get(entry, :waiting_since),
      live_reporting: Map.get(entry, :live_reporting, false),
      steps: strip(Map.get(claims, id)),
      last_hook_outcome: Map.get(entry, :last_hook_outcome),
      failed: Map.get(entry, :failed, false),
      stuck: Map.get(entry, :stuck, false),
      signal: Map.get(entry, :signal),
      last_signal_at: Map.get(entry, :last_signal_at),
      user_wait: Map.get(entry, :user_wait)
    }
  end

  defp name_goal(%{parent_id: goal_id} = tile, goal_targets),
    do: Map.put(tile, :goal_target, Map.get(goal_targets, goal_id))

  defp strip(nil), do: Enum.map(@strip, fn {segment, _step} -> pending(segment) end)

  defp strip(%{claim_at: claim_at, events: events, task: task}) do
    %{steps: steps} = Tracker.build(task, events, {claim_at, nil}, false)
    statuses = Map.new(steps, &{&1.name, &1.status})

    Enum.map(@strip, fn {segment, step} ->
      %{name: segment, status: Map.get(statuses, step, :pending)}
    end)
  end

  defp pending(segment), do: %{name: segment, status: :pending}

  # Without `awaiting_review` (an entry read with no step states) a task in Review
  # counts as waiting.
  defp need(%{signal: :waiting_for_you}), do: :answer
  defp need(%{failed: true}), do: :failure
  defp need(%{signal: :failed}), do: :failure
  defp need(%{signal: :silent}), do: :silence
  defp need(%{stuck: true}), do: :silence
  defp need(%{column: :review, awaiting_review: false}), do: nil
  defp need(%{column: :review}), do: :review
  defp need(_entry), do: nil

  # {rank, time key, name, owner_key, id}. A nil time key and a nil id
  # sort after every integer (Erlang term order), so a tile with no time goes
  # last in its rank.
  defp sort_key(tile), do: {rank(tile), time_key(tile), tile.name, tile.owner_key, tile.id}

  # Every rank of Needs you comes before every rank of Working.
  defp rank(%{need: :answer}), do: 0
  defp rank(%{need: :failure}), do: 1
  defp rank(%{need: :silence}), do: 2
  defp rank(%{need: :review}), do: 3
  defp rank(%{kind: :session}), do: 5
  defp rank(%{column: :doing}), do: 4
  defp rank(_tile), do: 6

  # The second the tile's clock started, so the longest comes first: the wait's
  # start for a task whose agent waits for its user, the step's start (else the
  # claim) for any other task in Doing, the wait's start (else the claim) for one
  # in Review. Never the seconds since then: two tasks of one second would change
  # places as the time passes. A goal's clock started at its last attempt. A
  # session has only its last signal, and the newest comes first.
  defp time_key(%{kind: :session, last_signal_at: at}), do: -DateTime.to_unix(at, :microsecond)

  defp time_key(tile) do
    case since(tile) do
      %DateTime{} = since -> DateTime.to_unix(since, :second)
      nil -> nil
    end
  end

  defp since(%{need: :answer, user_wait: %{started_at: at}}), do: at
  defp since(%{kind: :goal} = tile), do: tile.last_attempt_at
  defp since(%{column: :review} = tile), do: tile.waiting_since || tile.claimed_at
  defp since(tile), do: tile.step_started_at || tile.claimed_at
end
