defmodule Kanban.Agents.LiveRoster do
  @moduledoc """
  The reads and the roster behind the Live Agent View: the `/agents` page
  (`KanbanWeb.AgentsLive.DataLoader`) and an agent's own panel
  (`Kanban.Agents.LivePanel`) build the same agents from the same sets, so an
  agent the page shows opens, and a dormant one does not. The page then leaves
  out or folds the older idle ones (`KanbanWeb.AgentsLive.Filters.fold_idle/2`),
  whose panels still open.

  `fetch/2` runs the board-scoped reads, at most four queries however many
  agents or tasks there are; `agents/2` derives the roster from them and runs
  none. Nor does `apply_event/2`, which adds a broadcast activity event to the
  sets, so a page shows it without reading them again.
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
  alias Kanban.Agents.TaskStep

  @typedoc """
  What one load reads:

    * `tasks` - the most recently updated tasks, up to
      `Kanban.Agents.fetch_tasks/1`'s cap;
    * `roster_tasks` - those and every live claim (W3170), so an agent working
      a task outside the capped set still shows as working;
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
    roster_tasks = Agents.merge_current_claims(tasks, claims)

    %{
      tasks: tasks,
      roster_tasks: roster_tasks,
      sessions: sessions,
      claims: AgentActivity.held_claims(scope, Enum.filter(roster_tasks, &held?/1))
    }
  end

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
end
