defmodule Kanban.Agents.TaskStep do
  @moduledoc """
  The current step of each task an agent holds, for the `/agents` roster
  (Live Agent View design, section 23, Phase 7; sections 6 and 13.1).

  `states/2` reads the step states of the held Doing tasks in one query,
  through `Kanban.AgentActivity.current_state/2`, scoped to the boards the
  viewer can read. `fields/3` is pure: it turns one held task and those
  states into the step fields a `current_tasks` entry carries:

    * `step` and `step_started_at`: the running step and when it started, for
      a Doing task; nil when no step is known, and always nil in Review.
    * `live_reporting`: whether the current claim has sent a heartbeat or a
      step event. A claim's own write is not a heartbeat (`heartbeat?/1`).
    * `waiting_since`: for a Review task, when it started waiting for review
      (`Kanban.Reviews.waiting_since/1`); nil in Doing.

  Only step names and times reach the roster, never a reason or a command.
  The fields reach the apps only in Phase 11 (section 13.4):
  `KanbanWeb.API.Me.AgentJSON` keeps its own key list.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.Agents
  alias Kanban.Reviews

  @no_step %{step: nil, step_started_at: nil}

  @type states :: %{integer() => %{step: String.t() | nil, step_started_at: DateTime.t() | nil}}

  @type fields :: %{
          step: String.t() | nil,
          step_started_at: DateTime.t() | nil,
          live_reporting: boolean(),
          waiting_since: DateTime.t() | nil
        }

  @doc """
  The step states of the claimed, unarchived Doing tasks among `tasks`, keyed
  by task id, read in one query (none when no such task is given). A task on a
  board `scope`'s user cannot read is left out.
  """
  @spec states(Scope.t(), [map()]) :: states()
  def states(%Scope{} = scope, tasks) when is_list(tasks) do
    case Enum.filter(tasks, &held_doing?/1) do
      [] -> %{}
      held -> AgentActivity.current_state(scope, held)
    end
  end

  defp held_doing?(task) do
    is_integer(Map.get(task, :id)) and not is_nil(Map.get(task, :claimed_at)) and
      Agents.unarchived?(task) and Agents.doing?(task)
  end

  @doc """
  The step fields of one held task in `column` (`:doing` or `:review`), read
  from `states` by the task's id. A Doing task with no state has no step.
  """
  @spec fields(map(), :doing | :review, states()) :: fields()
  def fields(task, :doing, states) do
    %{step: step, step_started_at: started_at} = Map.get(states, Map.get(task, :id), @no_step)

    %{
      step: step,
      step_started_at: started_at,
      live_reporting: live_reporting?(task, step),
      waiting_since: nil
    }
  end

  def fields(task, :review, _states) do
    %{
      step: nil,
      step_started_at: nil,
      live_reporting: heartbeat?(task),
      waiting_since: Reviews.waiting_since(task)
    }
  end

  # A known step needs an event since the claim, since Steps infers nothing
  # without one; a heartbeat-only claim (an older plugin) is live too.
  defp live_reporting?(task, step), do: not is_nil(step) or heartbeat?(task)

  @doc """
  Whether the task's current claim has sent a heartbeat. The claim writes the
  same instant to `claimed_at` (seconds) and `last_signal_at` (microseconds),
  so a non-nil `last_signal_at` alone is not a heartbeat: only a signal in a
  later second than the claim counts, comparing both truncated to the second.
  Also the rule behind `Kanban.Agents.Roster`'s stuck threshold.
  """
  @spec heartbeat?(map()) :: boolean()
  def heartbeat?(task) do
    case {Map.get(task, :last_signal_at), Map.get(task, :claimed_at)} do
      {nil, _claimed_at} -> false
      {_signal, nil} -> false
      {signal, claimed_at} -> signal |> second() |> NaiveDateTime.after?(second(claimed_at))
    end
  end

  defp second(stamp), do: stamp |> naive() |> NaiveDateTime.truncate(:second)

  defp naive(%NaiveDateTime{} = stamp), do: stamp
  defp naive(%DateTime{} = stamp), do: DateTime.to_naive(stamp)
end
