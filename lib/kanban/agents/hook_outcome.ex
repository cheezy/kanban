defmodule Kanban.Agents.HookOutcome do
  @moduledoc """
  The latest hook outcome and the Failed state of each task an agent holds,
  for the `/agents` roster (Live Agent View design, section 23, Phase 8;
  sections 6, 10.1 and 11.3).

  `outcomes/2` reads the outcomes of the held Doing and Review tasks in one
  query, through `Kanban.AgentActivity.latest_hook_outcomes/2`, scoped to the
  boards the viewer can read. `fields/2` is pure: it turns one held task and
  those outcomes into the fields a `current_tasks` entry carries:

    * `last_hook_outcome`: the newest hook event of the current claim (hook,
      attempt, state, duration, the stored and already redacted
      `failed_command`, and whether it timed out), or nil.
    * `failed`: true when that outcome failed or timed out and no newer
      attempt has started. Failed is a state on the card, not a status: a
      failed task in Doing still counts as working.

  The fields reach the apps only in Phase 11: `KanbanWeb.API.Me.AgentJSON`
  keeps its own key list.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.Steps
  alias Kanban.Agents

  @none %{last_hook_outcome: nil, failed: false}

  @type outcomes :: %{
          integer() => %{last_hook_outcome: Steps.hook_outcome() | nil, failed: boolean()}
        }

  @type fields :: %{last_hook_outcome: Steps.hook_outcome() | nil, failed: boolean()}

  @doc """
  The latest hook outcomes of the claimed, unarchived Doing and Review tasks
  among `tasks`, keyed by task id, read in one query (none when no such task
  is given). A task on a board `scope`'s user cannot read, or with no hook
  event in its current claim, is left out.
  """
  @spec outcomes(Scope.t(), [map()]) :: outcomes()
  def outcomes(%Scope{} = scope, tasks) when is_list(tasks) do
    case Enum.filter(tasks, &held?/1) do
      [] -> %{}
      held -> AgentActivity.latest_hook_outcomes(scope, held)
    end
  end

  defp held?(task) do
    is_integer(Map.get(task, :id)) and not is_nil(Map.get(task, :claimed_at)) and
      Agents.unarchived?(task) and (Agents.doing?(task) or Agents.in_review?(task))
  end

  @doc """
  The hook outcome fields of one held task, read from `outcomes` by the
  task's id. A task with no outcome has none and is not failed.
  """
  @spec fields(map(), outcomes()) :: fields()
  def fields(task, outcomes), do: Map.get(outcomes, Map.get(task, :id), @none)
end
