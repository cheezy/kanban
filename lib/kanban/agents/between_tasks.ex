defmodule Kanban.Agents.BetweenTasks do
  @moduledoc """
  Merges the live sessions between tasks into the roster
  (`docs/plans/LIVE-AGENT-VIEW-DESIGN.md`, section 23, Phase 6, and sections
  11.5 and 13.3).

  A session between tasks holds no claim, so the task-derived roster
  (`Kanban.Agents.Roster`) cannot see it. This module adds it the way
  `Kanban.Agents.Claims` adds the live claims, as a second source read through
  the context:

    * `fetch/1` reads the live sessions on the boards the viewer can see
      (`Kanban.AgentActivity.Sessions.list_live_for_user/2`), one query. A
      scope with no user reads nothing.
    * `merge/2` adds each session to the agent it rolls up to
      (`Kanban.Agents.Rollup`): the session's agent name under its owner's
      key, a subagent's session under its parent's name. An agent with no
      tasks gets a new entry. Each session becomes one entry in the agent's
      `between_tasks`, `%{activity, last_signal_at}`, newest first.
    * `identities/1` is the set of rolled identities that have a live
      session, for `Kanban.Agents.Idle`.

  An agent with a live session is not dormant, and is not idle for
  `Kanban.Agents.Idle`. Its `status` keeps its three values: an agent with no
  claim stays `:idle`, because the apps decode a closed enum, and an agent
  with a claim stays `:working` while its other sessions are listed as
  between tasks. `Kanban.Agents.Metrics.working_count_from/1` counts one for
  each session between tasks, in addition to one for each task the agent holds
  in Doing.

  The Silent threshold is the sessions' own (`Kanban.Agents.signal_thresholds/0`):
  a session past it is not live and so is never read. The `session_key`, the
  token and the board of a session never reach the `Kanban.Agents.Agent`.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.AgentActivity.AgentSession
  alias Kanban.AgentActivity.Sessions
  alias Kanban.Agents
  alias Kanban.Agents.Agent
  alias Kanban.Agents.Rollup
  alias Kanban.Tasks.AgentName

  @type entry :: %{activity: String.t() | nil, last_signal_at: DateTime.t()}

  @doc """
  The live sessions on the boards the scope's user can see, most recent
  first. Options: `:scope` (required for any result), `:board_id` to read one
  board (nil reads every visible board) and `:now`, the time the Silent
  threshold is measured from. A scope with no user returns `[]` without a
  query.
  """
  @spec fetch(keyword()) :: [AgentSession.t()]
  def fetch(opts) do
    case Keyword.get(opts, :scope) do
      %Scope{user: %User{id: user_id}} ->
        Sessions.list_live_for_user(user_id, Keyword.take(opts, [:board_id, :now]))

      _no_user ->
        []
    end
  end

  @doc """
  Adds `sessions` to `agents`, a rolled-up roster
  (`Kanban.Agents.list_rolled_up_agents_from/2`). An agent with a live session
  gets its `between_tasks` entries, is not dormant, and takes the newest
  signal as its last activity when it is later than its own. A session whose
  agent has no entry adds one, with status `:idle`. No sessions return
  `agents` unchanged.
  """
  @spec merge([Agent.t()], [AgentSession.t()]) :: [Agent.t()]
  def merge(agents, []), do: agents

  def merge(agents, sessions) do
    by_identity = Enum.group_by(sessions, &identity/1)
    Enum.map(agents, &with_own_sessions(&1, by_identity)) ++ added(agents, by_identity)
  end

  defp with_own_sessions(agent, by_identity) do
    case Map.fetch(by_identity, {agent.name, agent.owner_key}) do
      {:ok, own} -> with_sessions(agent, own)
      :error -> agent
    end
  end

  # One new entry for each identity with a live session and no roster entry,
  # in identity order so the result never depends on the session order.
  defp added(agents, by_identity) do
    known = Enum.map(agents, &{&1.name, &1.owner_key})

    by_identity
    |> Map.drop(known)
    |> Enum.sort()
    |> Enum.map(&new_agent/1)
  end

  @doc """
  The rolled identities (`{name, owner_key}`) that hold a live session among
  `sessions`.
  """
  @spec identities([AgentSession.t()]) :: MapSet.t()
  def identities(sessions), do: MapSet.new(sessions, &identity/1)

  @doc """
  The rolled identity a session counts under: its agent name, or `"Unknown"`
  when it sent none, under its owner's key, with a subagent's name rolled up
  to its parent's.
  """
  @spec identity(AgentSession.t()) :: {String.t(), String.t()}
  def identity(%AgentSession{agent_name: name, owner_id: owner_id}) do
    Rollup.rolled_identity({AgentName.sanitize(name), owner_key(owner_id)})
  end

  defp owner_key(id) when is_integer(id), do: Agents.owner_key_for_owner(%{id: id})
  defp owner_key(_id), do: Agents.owner_key_for_owner(nil)

  defp with_sessions(%Agent{} = agent, sessions) do
    entries = entries(sessions)

    %{
      agent
      | between_tasks: entries,
        dormant: false,
        last_active_at: latest(agent.last_active_at, newest_signal(entries))
    }
  end

  defp new_agent({{name, owner_key}, [session | _] = sessions}) do
    entries = entries(sessions)

    %Agent{
      name: name,
      owner_key: owner_key,
      owner: Agents.to_owner_map(session.owner),
      status: :idle,
      between_tasks: entries,
      last_active_at: newest_signal(entries)
    }
  end

  defp entries(sessions) do
    sessions
    |> Enum.sort_by(& &1.last_signal_at, {:desc, DateTime})
    |> Enum.map(&%{activity: &1.activity, last_signal_at: &1.last_signal_at})
  end

  defp newest_signal([%{last_signal_at: at} | _]),
    do: at |> DateTime.to_naive() |> NaiveDateTime.truncate(:second)

  defp latest(nil, signal), do: signal

  defp latest(%NaiveDateTime{} = at, signal),
    do: if(NaiveDateTime.after?(signal, at), do: signal, else: at)
end
