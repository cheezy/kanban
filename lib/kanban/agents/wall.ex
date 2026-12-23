defmodule Kanban.Agents.Wall do
  @moduledoc """
  The wall view's tiles (design section 8): one tile per claimed task, never
  one per agent, so an agent holding a Doing and a Review task gets two, and
  one item per live session between tasks, which holds no task. An item's
  `kind` is `:task` or `:session`.

  A session's item comes from its agent's `between_tasks`
  (`Kanban.Agents.BetweenTasks`), which holds no session key, token or board, so
  the item holds none either. Its `id` is the agent's name and owner key with the
  session's place among the agent's sessions, newest signal first.

  Pure: it reads the rolled-up roster (`Kanban.Agents.list_rolled_up_agents_from/4`,
  whose `current_tasks` entries already carry the step, the time it started,
  the last hook outcome and the `signal` from `Kanban.AgentActivity.Liveness`)
  and, for the eight-step strip, the held claims `Kanban.Agents.LiveRoster`
  reads in one query for every task on the page. It never queries, holds no
  threshold and never reads hook output: the failing command on a tile is the
  redacted one the entry already carries. A tile's goal and delivery target are
  the ones `Kanban.Targets.goal_targets/2` found for the page's tasks, so a goal
  with no target, an archived target or a goal the viewer cannot see is not named.

  ## Order

  Failed, then Silent (a legacy agent's Stuck task counts as Silent, as
  `Kanban.Agents.Roster.live_order/2` does), then Active and Quiet, longest in
  the current step first, then sessions between tasks, newest signal first,
  then tasks waiting for review, longest waiting first, then any other tile.
  Ties break by agent name, owner key and the item's id, so the order is the
  same on every refresh.

  ## The strip

  Eight segments, from `Kanban.AgentActivity.Steps.build/3`'s steps: claim,
  before_doing, explore, plan, implement, review, after_doing and complete.
  A task whose claim is not in the claims (unclaimed or moved between the
  roster read and the claims read) still gets its tile, with every segment
  pending.
  """

  alias Kanban.AgentActivity.Steps
  alias Kanban.Agents.Agent
  alias Kanban.Targets

  @typedoc "One segment of a tile's strip."
  @type segment :: %{name: String.t(), status: :done | :current | :skipped | :failed | :pending}

  @typedoc "One wall tile; its `id` is the task's id and is stable across refreshes."
  @type tile :: %{
          kind: :task,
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
          time_in_step: non_neg_integer() | nil,
          waiting_since: DateTime.t() | nil,
          live_reporting: boolean(),
          steps: [segment()],
          last_hook_outcome: map() | nil,
          failed: boolean(),
          stuck: boolean(),
          signal: atom() | nil,
          last_signal_at: DateTime.t() | nil
        }

  @typedoc "One live session between tasks; `activity` is what it runs, when the plugin said."
  @type session_item :: %{
          kind: :session,
          id: {String.t(), String.t(), non_neg_integer()},
          name: String.t(),
          owner_key: String.t(),
          owner_name: String.t() | nil,
          activity: String.t() | nil,
          last_signal_at: DateTime.t()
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
  One tile per task the agents hold and one item per session between tasks, in
  the wall's order.

  `claims` is the `%{task_id => claim}` map of
  `Kanban.AgentActivity.held_claims/2`; without it every strip is pending.
  `goal_targets` is the `%{goal_id => goal_target}` map of
  `Kanban.Targets.goal_targets/2`; without it no tile names a goal or a target.
  `now` is a `DateTime`.
  """
  @spec tiles(
          [Agent.t()],
          DateTime.t(),
          %{optional(integer()) => map()},
          %{optional(integer()) => Targets.goal_target()}
        ) :: [tile() | session_item()]
  def tiles(agents, %DateTime{} = now, claims \\ %{}, goal_targets \\ %{}) do
    agents
    |> Enum.flat_map(fn agent ->
      tiles = Enum.map(agent.current_tasks, &tile(agent, &1, claims, now))
      Enum.map(tiles, &name_goal(&1, goal_targets)) ++ session_items(agent)
    end)
    |> Enum.sort_by(&sort_key(&1, now))
  end

  defp session_items(agent) do
    for {session, position} <- Enum.with_index(agent.between_tasks) do
      %{
        kind: :session,
        id: {agent.name, agent.owner_key, position},
        name: agent.name,
        owner_key: agent.owner_key,
        owner_name: owner_name(agent.owner),
        activity: session.activity,
        last_signal_at: session.last_signal_at
      }
    end
  end

  defp tile(agent, entry, claims, now) do
    id = Map.get(entry, :id)
    step_started_at = Map.get(entry, :step_started_at)

    %{
      kind: :task,
      id: id,
      task_id: id,
      name: agent.name,
      owner_key: agent.owner_key,
      owner_name: owner_name(agent.owner),
      via: Map.get(entry, :via),
      identifier: entry.identifier,
      title: entry.title,
      column: entry.column,
      parent_id: Map.get(entry, :parent_id),
      claimed_at: Map.get(entry, :claimed_at),
      step: Map.get(entry, :step),
      step_started_at: step_started_at,
      time_in_step: time_in_step(step_started_at, now),
      waiting_since: Map.get(entry, :waiting_since),
      live_reporting: Map.get(entry, :live_reporting, false),
      steps: strip(Map.get(claims, id)),
      last_hook_outcome: Map.get(entry, :last_hook_outcome),
      failed: Map.get(entry, :failed, false),
      stuck: Map.get(entry, :stuck, false),
      signal: Map.get(entry, :signal),
      last_signal_at: Map.get(entry, :last_signal_at)
    }
  end

  defp name_goal(%{parent_id: goal_id} = tile, goal_targets),
    do: Map.put(tile, :goal_target, Map.get(goal_targets, goal_id))

  # The owner as the roster's card names them: the name, else the email, else nil.
  defp owner_name(%{name: name}) when is_binary(name) and name != "", do: name
  defp owner_name(%{email: email}) when is_binary(email) and email != "", do: email
  defp owner_name(_owner), do: nil

  defp time_in_step(%DateTime{} = started_at, now),
    do: max(DateTime.diff(now, started_at, :second), 0)

  defp time_in_step(nil, _now), do: nil

  defp strip(nil), do: Enum.map(@strip, fn {segment, _step} -> pending(segment) end)

  defp strip(%{claim_at: claim_at, events: events} = claim) do
    statuses =
      events
      |> Steps.build(claim_at, needs_review: Map.get(claim, :needs_review) == true)
      |> Map.new(&{&1.name, &1.status})

    Enum.map(@strip, fn {segment, step} ->
      %{name: segment, status: Map.get(statuses, step, :pending)}
    end)
  end

  defp pending(segment), do: %{name: segment, status: :pending}

  # {group, time key, name, owner_key, id}. A nil time key and a nil id
  # sort after every integer (Erlang term order), so a tile with no time goes
  # last in its group.
  defp sort_key(tile, now) do
    {group(tile), time_key(tile, now), tile.name, tile.owner_key, tile.id}
  end

  defp group(%{kind: :session}), do: 3
  defp group(%{failed: true}), do: 0
  defp group(%{signal: :failed}), do: 0
  defp group(%{signal: :silent}), do: 1
  defp group(%{stuck: true}), do: 1
  defp group(%{column: :doing}), do: 2
  defp group(%{column: :review}), do: 4
  defp group(_tile), do: 5

  # Minus the seconds since the tile's clock started, so the longest comes
  # first: the step's start (else the claim) for a working tile, the wait's
  # start (else the claim) for a task waiting for review. A session has only its
  # last signal, and the newest comes first.
  defp time_key(%{kind: :session, last_signal_at: at}, _now),
    do: -DateTime.to_unix(at, :microsecond)

  defp time_key(tile, now) do
    case since(tile) do
      %DateTime{} = since -> -DateTime.diff(now, since, :second)
      nil -> nil
    end
  end

  defp since(%{column: :review} = tile), do: tile.waiting_since || tile.claimed_at
  defp since(tile), do: tile.step_started_at || tile.claimed_at
end
