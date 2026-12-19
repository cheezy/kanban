defmodule Kanban.Agents.LiveRoster do
  @moduledoc """
  The reads and the roster behind the Live Agent View: the `/agents` page
  (`KanbanWeb.AgentsLive.DataLoader`) and an agent's own panel
  (`Kanban.Agents.LivePanel`) build the same agents from the same sets, so an
  agent the page shows opens, and one it leaves out does not.

  `fetch/2` runs the board-scoped reads, at most five queries however many
  agents or tasks there are; `agents/2` derives the roster from them and runs
  none.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity.AgentSession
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
    * `step_states` - each held Doing task's current step (W3270);
    * `outcomes` - each held task's latest hook outcome (W3278).
  """
  @type sets :: %{
          tasks: [map()],
          roster_tasks: [map()],
          sessions: [AgentSession.t()],
          step_states: TaskStep.states(),
          outcomes: HookOutcome.outcomes()
        }

  @doc "The sets of a load that read nothing. `agents/2` gives `[]` for them."
  @spec empty() :: sets()
  def empty,
    do: %{tasks: [], roster_tasks: [], sessions: [], step_states: %{}, outcomes: %{}}

  @doc """
  Reads the sets for `scope` and, with an integer `board_id`, one board of it.
  One query each for the tasks, the live claims and the sessions, and one each
  for the step states and the outcomes when a task is held.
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
      step_states: Agents.held_task_states(scope, roster_tasks),
      outcomes: Agents.held_task_outcomes(scope, roster_tasks)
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
    |> Agents.list_rolled_up_agents_from(timezone, sets.step_states, sets.outcomes)
    |> BetweenTasks.merge(sessions)
    |> Agents.displayed_roster()
  end
end
