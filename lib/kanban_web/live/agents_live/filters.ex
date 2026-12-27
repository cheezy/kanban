defmodule KanbanWeb.AgentsLive.Filters do
  @moduledoc """
  Client-payload parsing and in-memory filtering for `KanbanWeb.AgentsLive`,
  extracted from the LiveView to keep it under the module-size guideline.

  Holds the allow-list parsers for the board and the status, the query a control
  patches to (`query/2`), the status filter of the agents (`filter_agents/2`) and of
  their tiles (`filter_tiles/2`), the agents as they stand now
  (`recompute_signals/2`) or with some of them moved on (`recompute_agents/4`), the
  idle agents too old for the page (`fold_idle/2`), and the toggle behind agent
  selection. Every function works in memory, with no socket and no DB access.
  """

  alias Kanban.AgentActivity.Sessions
  alias Kanban.Agents
  alias Kanban.Agents.Agent
  alias Kanban.Agents.LiveRoster
  alias Kanban.Agents.Metrics

  @statuses [
    :waiting_for_you,
    :active,
    :quiet,
    :silent,
    :failed_hook,
    :between_tasks,
    :waiting,
    :idle
  ]
  @statuses_by_param Map.new(@statuses, &{Atom.to_string(&1), &1})

  @typedoc "A status the page can be narrowed to."
  @type status ::
          :waiting_for_you
          | :active
          | :quiet
          | :silent
          | :failed_hook
          | :between_tasks
          | :waiting
          | :idle

  # The board select submits "" for "All boards" and a numeric id otherwise; an
  # unparseable value falls back to nil (all boards) rather than crashing.
  @doc false
  def parse_board_id(id) when is_binary(id) and id != "" do
    case Integer.parse(id) do
      {board_id, ""} -> board_id
      _ -> nil
    end
  end

  def parse_board_id(_id), do: nil

  @doc "The statuses the page can be narrowed to, in the order the pills list them."
  @spec statuses() :: [status()]
  def statuses, do: @statuses

  @doc """
  The status a URL or form value names, or nil (every status) for any other
  value. The value is client-supplied, so it is looked up and never converted.
  """
  @spec parse_status(term()) :: status() | nil
  def parse_status(param), do: Map.get(@statuses_by_param, param)

  @doc """
  The query of the `/agents` URL for a board and a status: it names only what is
  chosen, so every board in every status is the bare URL. Every control that changes
  one of them patches to this, so neither drops the other.
  """
  @spec query(integer() | nil, status() | nil) :: keyword()
  def query(board_id, status) do
    for {key, value} <- [board_id: board_id, status: status], value, do: {key, value}
  end

  @doc """
  The agents in `status`, in their order; every agent when it is nil.

  Waiting for you, Active, Quiet, Silent and Failed hook read the agent's signal
  light, so an agent is in one of them at most, and one with no light in none.
  Waiting is for an agent whose task waits for a review. Each status means what the
  header's count of the same name means: an agent between tasks is not Idle.
  """
  @spec filter_agents([Agent.t()], status() | nil) :: [Agent.t()]
  def filter_agents(agents, nil), do: agents
  def filter_agents(agents, status), do: Enum.filter(agents, &in_status?(&1, status))

  defp in_status?(agent, :failed_hook), do: agent.signal == :failed
  defp in_status?(agent, :between_tasks), do: agent.between_tasks != []
  defp in_status?(agent, :waiting), do: agent.status == :waiting
  defp in_status?(agent, :idle), do: Metrics.idle?(agent)
  defp in_status?(agent, signal), do: agent.signal == signal

  @doc """
  The wall's `tiles` in `status`, of agents already narrowed by
  `filter_agents/2`: Between tasks keeps only the sessions between tasks, not
  the tasks the same agents hold, and any other status keeps every tile of an
  agent.

  A goal whose after-goal step failed is no agent's, so its tile stays only with
  every status (nil) and with Failed hook.
  """
  @spec filter_tiles([map()], status() | nil) :: [map()]
  def filter_tiles(tiles, :between_tasks), do: Enum.filter(tiles, &(&1.kind == :session))
  def filter_tiles(tiles, status) when status in [nil, :failed_hook], do: tiles
  def filter_tiles(tiles, _status), do: Enum.reject(tiles, &(&1.kind == :goal))

  @doc """
  The roster of the sets a load read, as it stands now, in the live order.

  Time alone turns an Active agent Quiet and then Silent. The sets hold each
  claim's last signal, so deriving the roster from them again
  (`Kanban.Agents.LiveRoster.agents/2`) moves every light, and what follows from
  it, by the rule a load uses and without a query. A session between tasks that
  time has made Silent leaves the roster (`Kanban.AgentActivity.Sessions.drop_silent/2`).
  """
  @spec recompute_signals(LiveRoster.sets(), String.t()) :: [Agent.t()]
  def recompute_signals(task_sets, timezone),
    do:
      task_sets
      |> current()
      |> LiveRoster.agents(timezone)
      |> Agents.live_order(DateTime.utc_now())

  # The sets without the sessions that have gone Silent since they were read, which a
  # load would no longer read.
  defp current(task_sets),
    do: %{task_sets | sessions: Sessions.drop_silent(task_sets.sessions, DateTime.utc_now())}

  @doc """
  `agents` with only the agents of `identities` (a name and an owner key each) worked
  out again from their own tasks in the sets (`Kanban.Agents.LiveRoster.agents/3`), in
  the live order; unchanged when the sets hold none of them. Broadcasts move only the
  agents that reported, and time moves the others on the tick.
  """
  @spec recompute_agents([Agent.t()], LiveRoster.sets(), [LiveRoster.identity()], String.t()) ::
          [Agent.t()]
  def recompute_agents(agents, task_sets, identities, timezone) do
    case task_sets |> current() |> LiveRoster.agents(timezone, identities) do
      [] ->
        agents

      moved ->
        replaced = Enum.map(moved, &identity/1)
        others = Enum.reject(agents, &(identity(&1) in replaced))
        Agents.live_order(moved ++ others, DateTime.utc_now())
    end
  end

  @doc """
  `agents` split into the ones the page shows and the older idle ones, both in
  their order.

  An idle agent (`Kanban.Agents.Metrics.idle?/1`) is older when its last activity
  is more than `Kanban.Agents.idle_hours/0` before `now`, in whole seconds, or is
  not known. Any other agent is shown, however old its activity is: it holds a
  task or has a session between tasks. The idle strip and the Idle count both come
  from the shown agents, so they cannot disagree.
  """
  @spec fold_idle([Agent.t()], DateTime.t()) :: {[Agent.t()], [Agent.t()]}
  def fold_idle(agents, now) do
    oldest = now |> DateTime.to_naive() |> NaiveDateTime.add(-Agents.idle_hours(), :hour)
    Enum.split_with(agents, &(not Metrics.idle?(&1) or active_since?(&1, oldest)))
  end

  defp active_since?(%{last_active_at: nil}, _oldest), do: false

  defp active_since?(%{last_active_at: at}, oldest),
    do: NaiveDateTime.diff(at, oldest, :second) >= 0

  @doc "What names an agent on the page, or the agent of a tile: its name and its owner key."
  @spec identity(%{
          :name => String.t(),
          :owner_key => String.t(),
          optional(atom()) => term()
        }) :: {String.t(), String.t()}
  def identity(agent), do: {agent.name, agent.owner_key}
end
