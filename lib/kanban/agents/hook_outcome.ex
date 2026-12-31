defmodule Kanban.Agents.HookOutcome do
  @moduledoc """
  The latest hook outcome and the Failed state of each task an agent holds,
  for the `/agents` roster (Live Agent View design, section 23, Phase 8;
  sections 6, 10.1 and 11.3).

  `outcomes/1` derives the outcomes from the claims
  `Kanban.AgentActivity.held_claims/2` read, and `fields/2` turns one held
  task and those outcomes into the fields a `current_tasks` entry carries.
  Both are pure:

    * `last_hook_outcome`: the newest hook event of the current claim (hook,
      attempt, state, duration, the stored and already redacted
      `failed_command`, and whether it timed out), or nil.
    * `failed`: true when that outcome failed or timed out and no newer
      attempt has started. Failed is a state on the card, not a status: a
      failed task in Doing still counts as working.

  While `failed` is true `KanbanWeb.API.Me.AgentJSON` sends the apps the hook's name
  alone, as `failed_hook` (W3440), and an app version below 1.1.0 gets it as text too
  (`KanbanWeb.API.Me.AgentRowText`).
  """

  alias Kanban.AgentActivity.HeldClaim
  alias Kanban.AgentActivity.Steps

  @none %{last_hook_outcome: nil, failed: false}

  @type outcomes :: %{integer() => HeldClaim.outcome()}

  @type fields :: %{last_hook_outcome: Steps.hook_outcome() | nil, failed: boolean()}

  @doc """
  Each held task's latest hook outcome, keyed by task id. A claim with no hook
  event is left out.
  """
  @spec outcomes(%{integer() => HeldClaim.t()}) :: outcomes()
  def outcomes(claims) do
    for {id, claim} <- claims, outcome = HeldClaim.hook_outcome(claim), into: %{} do
      {id, outcome}
    end
  end

  @doc """
  The hook outcome fields of one held task, read from `outcomes` by the
  task's id. A task with no outcome has none and is not failed.
  """
  @spec fields(map(), outcomes()) :: fields()
  def fields(task, outcomes), do: Map.get(outcomes, Map.get(task, :id), @none)
end
