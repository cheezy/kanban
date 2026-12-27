defmodule Kanban.Agents.LiveRoster do
  @moduledoc """
  The reads and the roster behind the Live Agent View: the `/agents` page
  (`KanbanWeb.AgentsLive.DataLoader`) and an agent's own panel
  (`Kanban.Agents.LivePanel`) build the same agents from the same sets, so an
  agent the page shows opens, and a dormant one does not. The page then leaves
  out or folds the older idle ones (`KanbanWeb.AgentsLive.Filters.fold_idle/2`),
  whose panels still open.

  `fetch/2` runs the board-scoped reads, at most four queries however many
  agents or tasks there are. `agents/2` derives the roster from them, `agents/3`
  some agents of it and `agent/3` one, without a query. Nor does `apply_event/2`
  run one: it adds a broadcast activity event to the sets, so a page shows it
  without reading them again.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.ActivityPayload
  alias Kanban.AgentActivity.AgentSession
  alias Kanban.AgentActivity.HeldClaim
  alias Kanban.Agents
  alias Kanban.Agents.Agent
  alias Kanban.Agents.BetweenTasks
  alias Kanban.Agents.HookOutcome
  alias Kanban.Agents.Rollup
  alias Kanban.Agents.TaskStep

  @typedoc """
  What one load reads:

    * `tasks` - what `Kanban.Agents.fetch_tasks/1` loads: what the page must always
      show and the most recently updated tasks (`Kanban.Agents.ShownTasks`);
    * `roster_tasks` - those and every live claim (W3170), so an agent working
      a task outside the limits of that set still shows as working;
    * `sessions` - the live sessions between tasks (W3257);
    * `claims` - each held task's current claim and its events, for its
      current step (W3270) and latest hook outcome (W3278).
  """
  @type sets :: %{
          tasks: [map()],
          roster_tasks: [map()],
          sessions: [AgentSession.t()],
          claims: %{integer() => HeldClaim.t()}
        }

  @typedoc "What a report made a task's last signal, claim expiry and wait for the user."
  @type signal :: %{
          last_signal_at: DateTime.t(),
          claim_expires_at: DateTime.t() | nil,
          user_wait: %{kind: atom(), started_at: DateTime.t() | nil} | nil
        }

  @typedoc "Signals read again: of held tasks and of sessions between tasks, each by id."
  @type signals :: %{
          tasks: %{integer() => signal()},
          sessions: %{integer() => AgentSession.t()}
        }

  @typedoc "An agent's rolled-up name and its owner key."
  @type identity :: {String.t(), String.t()}

  @doc "The sets of a load that read nothing. `agents/2` gives `[]` for them."
  @spec empty() :: sets()
  def empty,
    do: %{tasks: [], roster_tasks: [], sessions: [], claims: %{}}

  @doc """
  Reads the sets for `scope` and, with an integer `board_id`, one board of it.
  One query each for the tasks, the live claims and the sessions, and one for
  the held claims' events when a task is held.
  """
  @spec fetch(Scope.t(), integer() | nil) :: sets()
  def fetch(%Scope{} = scope, board_id \\ nil) do
    tasks = Agents.fetch_tasks(scope: scope, board_id: board_id)
    claims = Agents.fetch_current_claims(scope: scope, board_id: board_id)
    sessions = BetweenTasks.fetch(scope: scope, board_id: board_id)

    read_claims(scope, %{
      tasks: tasks,
      roster_tasks: Agents.merge_current_claims(tasks, claims),
      sessions: sessions,
      claims: %{}
    })
  end

  @doc """
  `sets` with the claims of the held tasks in its `roster_tasks`, in one query however
  many there are and none when no task is held. For a caller that builds its sets itself,
  as `Kanban.Agents.AppAgents` does, and leaves out boards before it reads the claims.
  """
  @spec read_claims(Scope.t(), sets()) :: sets()
  def read_claims(%Scope{} = scope, sets),
    do: %{
      sets
      | claims: AgentActivity.held_claims(scope, Enum.filter(sets.roster_tasks, &held?/1))
    }

  defp held?(task) do
    is_integer(task.id) and not is_nil(task.claimed_at) and Agents.unarchived?(task) and
      (Agents.doing?(task) or Agents.in_review?(task))
  end

  @doc """
  `sets` with one `{:agent_activity, payload}` applied: the event joins its
  task's claim, and the task's last signal, claim expiry and wait for the user
  become what the report made them. An event for a task these sets do not hold changes
  nothing.
  """
  @spec apply_event(sets(), ActivityPayload.t()) :: sets()
  def apply_event(%{claims: claims} = sets, %{task_id: task_id} = payload)
      when is_map_key(claims, task_id) do
    %{
      sets
      | claims: Map.update!(claims, task_id, &HeldClaim.add_event(&1, payload)),
        roster_tasks: Enum.map(sets.roster_tasks, &signalled(&1, payload))
    }
  end

  def apply_event(sets, _payload), do: sets

  @doc """
  `sets` with the latest signals (`Kanban.Agents.LatestSignals`): each task's last
  signal, claim expiry and wait for the user follow it, unless the sets hold a newer one,
  and each session becomes the one read. It adds no task and no session.
  """
  @spec put_signals(sets(), signals()) :: sets()
  def put_signals(sets, %{tasks: tasks, sessions: sessions}) do
    %{
      sets
      | roster_tasks: Enum.map(sets.roster_tasks, &put_signal(&1, tasks)),
        sessions: Enum.map(sets.sessions, &Map.get(sessions, &1.id, &1))
    }
  end

  defp put_signal(%{id: id} = task, signals) when is_map_key(signals, id),
    do: signalled(task, %{task_id: id, signal: signals[id]})

  defp put_signal(task, _signals), do: task

  # The newest report wins, as events can arrive in any order. Its claim expiry
  # can be the earlier one: a wait for the user that ends brings it back.
  defp signalled(%{id: id} = task, %{task_id: id, signal: %{} = signal}) do
    if newer?(task.last_signal_at, signal.last_signal_at),
      do: task,
      else: %{
        task
        | last_signal_at: signal.last_signal_at,
          claim_expires_at: signal.claim_expires_at,
          user_wait_kind: signal.user_wait && signal.user_wait.kind,
          user_wait_started_at: signal.user_wait && signal.user_wait.started_at
      }
  end

  defp signalled(task, _payload), do: task

  defp newer?(nil, _at), do: false
  defp newer?(current, at), do: DateTime.after?(current, at)

  @doc """
  `sets` with only the tasks, sessions and claims of the boards `board_ids`, for a page
  that cannot read them again after its viewer lost a board.
  """
  @spec keep_boards(sets(), MapSet.t(integer())) :: sets()
  def keep_boards(sets, board_ids) do
    [tasks, roster_tasks, sessions] =
      for rows <- [sets.tasks, sets.roster_tasks, sets.sessions],
          do: Enum.filter(rows, &(&1.board_id in board_ids))

    %{
      tasks: tasks,
      roster_tasks: roster_tasks,
      sessions: sessions,
      claims: Map.take(sets.claims, Enum.map(roster_tasks, & &1.id))
    }
  end

  @doc """
  The agents people are shown: subagents rolled up under their parent (W3171),
  the live sessions between tasks merged in (W3257), then dormant agents left
  out. In that order, so a parent and its subagent count as one agent and an
  agent between tasks is never dormant.
  """
  @spec agents(sets(), String.t()) :: [Agent.t()]
  def agents(%{roster_tasks: tasks, sessions: sessions} = sets, timezone) do
    tasks
    |> Agents.list_rolled_up_agents_from(
      timezone,
      TaskStep.states(sets.claims),
      HookOutcome.outcomes(sets.claims)
    )
    |> BetweenTasks.merge(sessions)
    |> Agents.displayed_roster()
  end

  @doc """
  The agents of `agents/2` with one of `identities` (a rolled-up name and an owner key
  each), without those it does not have. They are worked out together, once, from their
  own tasks and sessions (`only/2`), so it costs at most about what `agents/2` does, also
  when many people's agents share a name. Finding those tasks still goes over the names
  on every task in the sets, which is light beside working an agent out.
  """
  @spec agents(sets(), String.t(), [identity()]) :: [Agent.t()]
  def agents(sets, timezone, identities) do
    sets
    |> only(identities)
    |> agents(timezone)
    |> Enum.filter(&({&1.name, &1.owner_key} in identities))
  end

  @doc "The one agent of `agents/2` with `identity`, or nil when it has none, as `agents/3`."
  @spec agent(sets(), String.t(), identity()) :: Agent.t() | nil
  def agent(sets, timezone, identity),
    do: sets |> agents(timezone, [identity]) |> List.first()

  @doc """
  `sets` with only what the agents of `identities` are worked out from: every task that
  names one, or a subagent of it, as creator, completer or claimer, those tasks' claims,
  and their sessions between tasks.

  A task is kept by the name alone, whoever owns it. The owner of a name is not the same
  on each side of a task, and `Kanban.Agents.Roster` reads all of them, so narrowing by
  the owner here could leave out a task that counts.
  """
  @spec only(sets(), [identity()]) :: sets()
  def only(%{sessions: sessions, claims: claims} = sets, identities) do
    own = tasks_naming(sets.roster_tasks, Enum.map(identities, &elem(&1, 0)))

    %{
      sets
      | roster_tasks: own,
        sessions: Enum.filter(sessions, &(BetweenTasks.identity(&1) in identities)),
        claims: Map.take(claims, Enum.map(own, & &1.id))
    }
  end

  # The few names there are, are rolled up once each and not once for every task.
  defp tasks_naming(tasks, wanted) do
    counting =
      tasks |> Enum.flat_map(&names/1) |> Enum.uniq() |> Enum.filter(&counts_under?(&1, wanted))

    Enum.filter(tasks, fn task -> Enum.any?(names(task), &(&1 in counting)) end)
  end

  defp names(task),
    do: [task.created_by_agent, task.completed_by_agent, Map.get(task, :claimed_by_agent)]

  defp counts_under?(nil, _wanted), do: false
  defp counts_under?(actor, wanted), do: Rollup.parent_name(actor) in wanted
end
