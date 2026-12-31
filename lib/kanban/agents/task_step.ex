defmodule Kanban.Agents.TaskStep do
  @moduledoc """
  The current step of each task an agent holds, for the `/agents` roster
  (Live Agent View design, section 23, Phase 7; sections 6 and 13.1).

  `states/1` derives the step states from the claims
  `Kanban.AgentActivity.held_claims/2` read, and `fields/3` turns one held
  task and those states into the step fields a `current_tasks` entry carries.
  Both are pure:

    * `step` and `step_started_at`: the running step and when it started; nil
      when none is known. A Review task keeps the step its claim is in, as a rule
      `review_gate`, when that claim has sent a heartbeat. One from an older plugin
      has none: its only step would come from the hook results of its completion.
    * `live_reporting`: whether the current claim has sent a heartbeat or a
      step event. A claim's own write is not a heartbeat
      (`Kanban.AgentActivity.Liveness.heartbeat?/1`).
    * `waiting_since`: for a Review task, when it started waiting for review
      (`Kanban.Reviews.waiting_since/1`); nil in Doing.
    * `awaiting_review`: whether a Review task still waits for a decision
      (`Kanban.Reviews.pending_review?/1`). One whose reviewer asked for changes
      stays in Review until its agent moves it, and waits for no one there.
    * `changes_requested`: whether that is why a Review task waits for no one. One can
      also be approved and not moved yet, or need no review.

  Only step names and times reach the roster, never a reason or a command.
  `KanbanWeb.API.Me.AgentJSON` sends `step` and `step_started_at` to the apps (W3440), and
  an app version below 1.1.0 gets the step's name as text too
  (`KanbanWeb.API.Me.AgentRowText`).
  """

  alias Kanban.AgentActivity.HeldClaim
  alias Kanban.AgentActivity.Liveness
  alias Kanban.Reviews

  @no_step %{step: nil, step_started_at: nil}

  @type states :: %{integer() => HeldClaim.step_state()}

  @type fields :: %{
          step: String.t() | nil,
          step_started_at: DateTime.t() | nil,
          live_reporting: boolean(),
          waiting_since: DateTime.t() | nil,
          awaiting_review: boolean(),
          changes_requested: boolean()
        }

  @doc "Each held task's current step, keyed by task id."
  @spec states(%{integer() => HeldClaim.t()}) :: states()
  def states(claims),
    do: Map.new(claims, fn {id, claim} -> {id, HeldClaim.step_state(claim)} end)

  @doc """
  The step fields of one held task in `column` (`:doing` or `:review`), read
  from `states` by the task's id. A task with no state has no step, nor has a
  Review task whose claim sent no heartbeat.
  """
  @spec fields(map(), :doing | :review, states()) :: fields()
  def fields(task, :doing, states) do
    %{step: step, step_started_at: started_at} = step_state(task, states)

    %{
      step: step,
      step_started_at: started_at,
      live_reporting: live_reporting?(task, step),
      waiting_since: nil,
      awaiting_review: false,
      changes_requested: false
    }
  end

  # The hook results every completion carries give a claim that never sent a heartbeat a
  # step too, the review gate, so in Review a step is not enough to call it live.
  def fields(task, :review, states) do
    live_reporting = Liveness.heartbeat?(task)
    state = if live_reporting, do: step_state(task, states), else: @no_step

    %{
      step: state.step,
      step_started_at: state.step_started_at,
      live_reporting: live_reporting,
      waiting_since: Reviews.waiting_since(task),
      awaiting_review: Reviews.pending_review?(task),
      changes_requested: Map.get(task, :review_status) == :changes_requested
    }
  end

  defp step_state(task, states), do: Map.get(states, Map.get(task, :id), @no_step)

  # A known step needs an event since the claim, since Steps infers nothing
  # without one; a heartbeat-only claim (an older plugin) is live too.
  defp live_reporting?(task, step), do: not is_nil(step) or Liveness.heartbeat?(task)
end
