defmodule Kanban.AgentActivity.FailedHook do
  @moduledoc """
  Whether one failed hook attempt of a task is still where its agent stopped.

  `Kanban.AgentActivity.Steps.latest_hook_outcome/3` alone decides what the
  latest outcome is, so the answer is the one the agent pages give: a newer
  attempt that has started, any later hook, a return from Review to Doing and a
  new claim each end the failure.

  A failed `before_doing` or `after_doing` also ends when the task leaves Doing, as
  a completion shows it passed even when no later live report did. `before_review`
  and `after_review` can run once the task is done, so theirs holds in any column.

  It has no user scope, so it returns nothing of the task.

  Call it as `Kanban.AgentActivity.hook_failed?/4`.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.Liveness
  alias Kanban.AgentActivity.Steps
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim

  @in_doing ~w(before_doing after_doing)

  # What `Steps` reads, without the failing command.
  @fields [:id, :step, :state, :occurred_at, :attempt, :reason_code, :duration_ms]

  @doc """
  Whether attempt `attempt` of `hook` is the latest hook outcome of the claim
  `claim_id`, and failed, while that is still the latest claim of the task
  `task_id`. An outcome with no attempt counts as attempt 1, as in
  `Kanban.Notifications.FollowEvents`. False for a task that is gone or
  archived.
  """
  @spec latest?(integer() | nil, integer(), String.t(), pos_integer()) :: boolean()
  def latest?(nil, _claim_id, _hook, _attempt), do: false

  def latest?(task_id, claim_id, hook, attempt) do
    with %Task{returned_to_doing_at: returned_at} = task <- task(task_id),
         true <- runs_in?(hook, task.column),
         ^claim_id <- TaskClaim.latest_id(task_id),
         claimed_at = TaskClaim.latest_claims([task_id])[task_id],
         outcome = latest_outcome(task_id, claimed_at, returned_at),
         true <- Liveness.failed?(outcome) do
      outcome.hook == hook and (outcome.attempt || 1) == attempt
    else
      _gone_moved_on_or_over -> false
    end
  end

  defp task(id) do
    from(t in Task,
      join: c in assoc(t, :column),
      where: t.id == ^id and is_nil(t.archived_at),
      select: struct(t, [:id, :returned_to_doing_at, column: [:id, :name]]),
      preload: [column: c]
    )
    |> Repo.one()
  end

  defp runs_in?(hook, column) when hook in @in_doing, do: Columns.named?(column, "Doing")
  defp runs_in?(_hook, _column), do: true

  # Received in the claim too, as `Kanban.AgentActivity.held_claims/2` asks: an
  # agent whose clock is ahead can date an earlier claim's event after this one.
  defp latest_outcome(task_id, claimed_at, returned_at) do
    from(e in ActivityEvent,
      where: e.task_id == ^task_id and e.occurred_at >= ^claimed_at,
      where: e.inserted_at >= ^claimed_at,
      select: struct(e, ^@fields)
    )
    |> Repo.all()
    |> Steps.latest_hook_outcome(claimed_at, returned_at: returned_at)
  end
end
