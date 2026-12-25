defmodule Kanban.AfterGoal.GraceWorker do
  @moduledoc """
  Oban worker for the after_goal grace-window back-compat fallback (W493).

  When the last child of a goal completes,
  `Kanban.Tasks.GoalCompletion.finalize_child_and_check_goal_complete/2`
  flips the parent goal's `after_goal_status` to `:pending` and
  `Kanban.AfterGoal` schedules this worker to fire after the configured
  grace window. If the agent never reports — the case the spec calls
  "plugin predates after_goal" — this worker treats the absence as success,
  appends a synthetic attempt to the audit log, and promotes the goal to its
  Done column.

  The worker acts only when no report has arrived (D519). A goal whose last
  attempt failed (`Kanban.Tasks.AfterGoalAttempt.failed?/1`) stays open until
  an agent reports a success or a person closes it
  (`Kanban.Tasks.FailedGoalFinish`), however long that takes, and keeps its attempts.
  `Kanban.Tasks.Goals.promote_after_grace_window/2` decides this under the
  goal's row lock, because a report can arrive while the worker runs.

  Idempotent: when the agent has already reported a success, when its last
  report failed, and when the goal cannot be found (deleted between
  scheduling and execution), the worker returns `:ok` without touching the
  goal, so Oban does not retry forever.
  """

  use Oban.Worker,
    queue: :after_goal_grace,
    max_attempts: 3

  alias Kanban.Tasks.Goals

  require Logger

  @synthetic_attempt %{
    "exit_code" => 0,
    "output" => "grace window expired (no agent report received)",
    "duration_ms" => 0,
    "source" => "after_goal_grace_worker"
  }

  # Only the goal's id is logged, never an attempt: a hook's output can hold
  # secrets.
  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"goal_id" => goal_id}}) do
    case Goals.promote_after_grace_window(goal_id, @synthetic_attempt) do
      {:ok, _updated_goal} ->
        Logger.info("after_goal grace window expired for goal #{goal_id}; promoted to Done")
        :ok

      {:skipped, reason} ->
        log_skipped(reason, goal_id)

      {:error, reason} ->
        Logger.warning("after_goal grace worker: promotion failed for goal #{goal_id}")
        {:error, reason}
    end
  end

  # The agent beat the grace window — nothing to say.
  defp log_skipped(:already_succeeded, _goal_id), do: :ok

  defp log_skipped(:not_found, goal_id),
    do: Logger.info("after_goal grace worker: goal #{goal_id} not found, skipping")

  defp log_skipped(:attempt_failed, goal_id) do
    Logger.info(
      "after_goal grace worker: the last attempt of goal #{goal_id} failed; it stays open"
    )
  end

  # Should not happen — scheduling only enqueues this worker after
  # flipping :pending. Log and treat as no-op rather than crash.
  defp log_skipped(:not_waiting, goal_id) do
    Logger.warning("after_goal grace worker: goal #{goal_id} has nil after_goal_status; skipping")
  end
end
