defmodule Kanban.Agents.TaskStep do
  @moduledoc """
  The current step of each task an agent holds, for the `/agents` roster
  (Live Agent View design, section 23, Phase 7; sections 6 and 13.1).

  `states/1` derives the step states from the claims
  `Kanban.AgentActivity.held_claims/2` read, and `fields/3` turns one held
  task and those states into the step fields a `current_tasks` entry carries.
  Both are pure:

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

  alias Kanban.AgentActivity.HeldClaim
  alias Kanban.Reviews

  @no_step %{step: nil, step_started_at: nil}

  @type states :: %{integer() => HeldClaim.step_state()}

  @type fields :: %{
          step: String.t() | nil,
          step_started_at: DateTime.t() | nil,
          live_reporting: boolean(),
          waiting_since: DateTime.t() | nil
        }

  @doc "Each held task's current step, keyed by task id."
  @spec states(%{integer() => HeldClaim.t()}) :: states()
  def states(claims),
    do: Map.new(claims, fn {id, claim} -> {id, HeldClaim.step_state(claim)} end)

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
