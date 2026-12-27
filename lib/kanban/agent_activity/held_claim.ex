defmodule Kanban.AgentActivity.HeldClaim do
  @moduledoc """
  A held task's current claim and the activity events it has so far, as
  `Kanban.AgentActivity.held_claims/2` reads them, with the two states the
  roster shows derived from them.

  It is pure, so a page that holds the claims applies a broadcast event
  (`Kanban.AgentActivity.ActivityPayload`) with `add_event/2` and derives the
  states again without a read. The result is what a new read would give.
  """

  alias Kanban.AgentActivity.Liveness
  alias Kanban.AgentActivity.Steps
  alias Kanban.AgentActivity.Steps.Rounds

  @outcome_states ["finished", "failed"]

  @typedoc """
  `returned_at` is when the task last went back from Review to Doing, if it did.
  `task` is what `Kanban.Agents.LivePanel.Tracker` reads of the task.
  """
  @type t :: %{
          optional(:task) => map(),
          required(:claim_at) => DateTime.t(),
          required(:needs_review) => boolean() | nil,
          required(:events) => [map()],
          optional(:returned_at) => DateTime.t() | nil
        }

  @type step_state :: %{step: String.t() | nil, step_started_at: DateTime.t() | nil}

  @type outcome :: %{last_hook_outcome: Steps.hook_outcome(), failed: boolean()}

  @doc "The claim's running step and its start, both nil when none is running."
  @spec step_state(t()) :: step_state()
  def step_state(%{claim_at: claim_at, events: events} = claim) do
    case Steps.current(events, claim_at, step_opts(claim)) do
      nil -> %{step: nil, step_started_at: nil}
      {step, started_at} -> %{step: step, step_started_at: started_at}
    end
  end

  @doc "The options `Kanban.AgentActivity.Steps` takes for the claim."
  @spec step_opts(map()) :: keyword()
  def step_opts(claim) do
    [
      needs_review: Map.get(claim, :needs_review) == true,
      returned_at: Map.get(claim, :returned_at)
    ]
  end

  @doc """
  The latest hook outcome of the claim's latest round and whether it failed, or
  nil when no hook ran in it.
  """
  @spec hook_outcome(t()) :: outcome() | nil
  def hook_outcome(%{claim_at: claim_at, events: events} = claim) do
    case Steps.latest_hook_outcome(events, claim_at, step_opts(claim)) do
      nil -> nil
      outcome -> %{last_hook_outcome: outcome, failed: Liveness.failed?(outcome)}
    end
  end

  @doc "The claim with `event` added; unchanged for an event from before the claim."
  @spec add_event(t(), map()) :: t()
  def add_event(%{claim_at: claim_at, events: events} = claim, event) do
    if DateTime.before?(event.occurred_at, claim_at) do
      claim
    else
      round = Rounds.beside(events, event, claim_at, Map.get(claim, :returned_at))
      %{claim | events: insert_event(events, event, round)}
    end
  end

  @doc """
  `events` with `event` in its place, oldest first (`occurred_at`, then id),
  whatever order they arrive in. An event already there is not added twice.

  A hook has one outcome a round, as the stores keep it
  (`Kanban.AgentActivity.ResultOutcomes`): a live outcome replaces the hook's
  outcome from a `*_result` payload, and such an outcome is not added beside a
  live one. `round` is the events of the round `event` is in
  (`Kanban.AgentActivity.Steps.Rounds.beside/4`), by default all of them.
  """
  @spec insert_event([map()], map(), [map()] | nil) :: [map()]
  def insert_event(events, event, round \\ nil) do
    round = round || events

    if Enum.any?(events, &(&1.id == event.id)) or Enum.any?(round, &superseded?(event, &1)),
      do: events,
      else:
        [event | events -- Enum.filter(round, &superseded?(&1, event))]
        |> Enum.sort_by(&position/1)
  end

  defp superseded?(%{source: "result_payload", step: hook}, %{source: "live", step: hook} = live),
    do: live.state in @outcome_states

  defp superseded?(_event, _other), do: false

  defp position(event), do: {DateTime.to_unix(event.occurred_at, :microsecond), event.id}
end
