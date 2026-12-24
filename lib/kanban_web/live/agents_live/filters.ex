defmodule KanbanWeb.AgentsLive.Filters do
  @moduledoc """
  Client-payload parsing and in-memory filtering for `KanbanWeb.AgentsLive`,
  extracted from the LiveView to keep it under the module-size guideline.

  Holds the allow-list parsers for the board, status and view (roster or wall)
  selectors, the query a control patches to (`query/3`), and the
  activity-feed kind tabs, the status filter of the roster and of the wall's
  tiles (`filter_tiles/2`), the roster as it
  stands now (`recompute_signals/2`) or with one agent moved on
  (`recompute_agent/4`), the idle agents too old for the page (`fold_idle/2`), the
  kind + selected-agent event filter
  shared by the event handlers and the data load
  (`KanbanWeb.AgentsLive.DataLoader`), and the two small toggles behind agent
  selection and detail-section collapse. Every function works in memory, with
  no socket and no DB access.
  """

  alias Kanban.AgentActivity.Sessions
  alias Kanban.Agents
  alias Kanban.Agents.Agent
  alias Kanban.Agents.LiveRoster
  alias Kanban.Agents.Metrics
  alias Kanban.Agents.Rollup

  @statuses [:active, :quiet, :silent, :failed_hook, :between_tasks, :waiting, :idle]
  @statuses_by_param Map.new(@statuses, &{Atom.to_string(&1), &1})

  @typedoc "A status the roster can be narrowed to."
  @type status :: :active | :quiet | :silent | :failed_hook | :between_tasks | :waiting | :idle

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

  @doc "The statuses the roster can be narrowed to, in the order the selector lists them."
  @spec statuses() :: [status()]
  def statuses, do: @statuses

  @doc """
  The status a URL or form value names, or nil (every status) for any other
  value. The value is client-supplied, so it is looked up and never converted.
  """
  @spec parse_status(term()) :: status() | nil
  def parse_status(param), do: Map.get(@statuses_by_param, param)

  @doc """
  The view a URL or form value names: `:wall` for "wall", the roster for any
  other value. The value is client-supplied, so it is matched and never converted.
  """
  @spec parse_view(term()) :: :roster | :wall
  def parse_view("wall"), do: :wall
  def parse_view(_param), do: :roster

  @doc """
  The query of the `/agents` URL for a board, a status and a view: it names only
  what is chosen, so the roster of every board in every status is the bare URL.
  Every control that changes one of them patches to this, so none drops another.
  """
  @spec query(integer() | nil, status() | nil, :roster | :wall) :: keyword()
  def query(board_id, status, view) do
    for {key, value} <- [board_id: board_id, status: status, view: view_param(view)],
        value,
        do: {key, value}
  end

  defp view_param(:wall), do: :wall
  defp view_param(_view), do: nil

  @doc """
  The agents in `status`, in their order; every agent when it is nil.

  Active, Quiet, Silent and Failed hook read the agent's signal light, so an
  agent with no heartbeat is in none of them. Each status means what the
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
  the tasks the same agents hold, and any other status keeps every tile.
  """
  @spec filter_tiles([map()], status() | nil) :: [map()]
  def filter_tiles(tiles, :between_tasks), do: Enum.filter(tiles, &(&1.kind == :session))
  def filter_tiles(tiles, _status), do: tiles

  @doc """
  The status to name in the empty roster's line: `status` when there are agents
  and none is in it, else nil.
  """
  @spec unmatched_status([Agent.t()], status() | nil) :: status() | nil
  def unmatched_status([], _status), do: nil

  def unmatched_status(agents, status),
    do: if(filter_agents(agents, status) == [], do: status)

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
    do: task_sets |> roster(timezone) |> Agents.live_order(DateTime.utc_now())

  # The roster of the sets without the sessions that have gone Silent since the
  # sets were read, which a load would no longer read.
  defp roster(task_sets, timezone) do
    sessions = Sessions.drop_silent(task_sets.sessions, DateTime.utc_now())
    LiveRoster.agents(%{task_sets | sessions: sessions}, timezone)
  end

  @doc """
  `agents` with only the agent of `identity` (its name and owner key) worked out
  again from the sets, in the live order; unchanged when the sets hold no such
  agent. A broadcast moves only the agent that reported, in both views, and time
  moves the others on the tick.
  """
  @spec recompute_agent([Agent.t()], LiveRoster.sets(), {String.t(), String.t()}, String.t()) ::
          [Agent.t()]
  def recompute_agent(agents, task_sets, identity, timezone) do
    case task_sets |> roster(timezone) |> Enum.find(&(identity(&1) == identity)) do
      nil ->
        agents

      agent ->
        others = Enum.reject(agents, &(identity(&1) == identity))
        Agents.live_order([agent | others], DateTime.utc_now())
    end
  end

  @doc """
  `agents` split into the ones the page shows and the older idle ones, both in
  their order.

  An idle agent (`Kanban.Agents.Metrics.idle?/1`) is older when its last activity
  is more than `Kanban.Agents.idle_hours/0` before `now`, in whole seconds, or is
  not known. Any other agent is shown, however old its activity is: it holds a
  task or has a session between tasks. The roster, the wall's strip and the Idle
  count all come from the shown agents, so they cannot disagree.
  """
  @spec fold_idle([Agent.t()], DateTime.t()) :: {[Agent.t()], [Agent.t()]}
  def fold_idle(agents, now) do
    oldest = now |> DateTime.to_naive() |> NaiveDateTime.add(-Agents.idle_hours(), :hour)
    Enum.split_with(agents, &(not Metrics.idle?(&1) or active_since?(&1, oldest)))
  end

  defp active_since?(%{last_active_at: nil}, _oldest), do: false

  defp active_since?(%{last_active_at: at}, oldest),
    do: NaiveDateTime.diff(at, oldest, :second) >= 0

  @doc "What names an agent on the page, or the agent of a wall tile: its name and its owner key."
  @spec identity(%{
          :name => String.t(),
          :owner_key => String.t(),
          optional(atom()) => term()
        }) :: {String.t(), String.t()}
  def identity(agent), do: {agent.name, agent.owner_key}

  @doc false
  def parse_filter("all"), do: :all
  def parse_filter("claims"), do: :claims
  def parse_filter("reviewed"), do: :reviewed
  def parse_filter("completions"), do: :completions
  def parse_filter(_), do: :all

  defp filter_events(events, :all), do: events
  defp filter_events(events, :claims), do: Enum.filter(events, &(&1.kind == :claim))
  defp filter_events(events, :reviewed), do: Enum.filter(events, &(&1.kind == :review))
  defp filter_events(events, :completions), do: Enum.filter(events, &(&1.kind == :complete))

  # Composes the kind filter with the optional agent filter. The kind filter
  # always runs first; when an agent identity {name, owner_key} is selected,
  # only events whose actor name AND owner key match survive — so selecting one
  # of two same-named agents shows only that human's events (W1244). A
  # subagent's events count as its parent's (W3171), so selecting the parent's
  # roster entry keeps them. A nil selection leaves the kind-filtered list
  # untouched.
  @doc false
  def apply_filters(events, kind_filter, nil), do: filter_events(events, kind_filter)

  def apply_filters(events, kind_filter, {name, owner_key}) do
    events
    |> filter_events(kind_filter)
    |> Enum.filter(
      &(Rollup.rolls_up_to?(&1.actor, name) and Agents.owner_key_for_owner(&1.owner) == owner_key)
    )
  end

  # Toggling the currently-selected agent identity clears the selection; any
  # other identity replaces it. Identities are {name, owner_key} tuples, so
  # equality is by value.
  @doc false
  def toggle_agent(selected_identity, selected_identity), do: nil
  def toggle_agent(_current, identity), do: identity

  # Flip a member's presence in a MapSet: drop it when present, add it when
  # absent. Backs the per-section collapse state for the live agent panel.
  @doc false
  def toggle_member(set, member) do
    if MapSet.member?(set, member),
      do: MapSet.delete(set, member),
      else: MapSet.put(set, member)
  end
end
