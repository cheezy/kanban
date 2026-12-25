defmodule Kanban.AfterGoal do
  @moduledoc """
  Coordination surface for the after_goal hook protocol (W493 / G113).

  The protocol gates a goal's transition to Done on an agent-reported
  `after_goal` exit code. When the last child of a goal completes the
  parent goal is flipped to `:pending` (in the same transaction as the
  child completion — see `Kanban.Tasks.GoalCompletion`) and a one-shot
  Oban job is scheduled to act as the back-compat fallback for plugins
  that don't speak after_goal: if no agent report arrives within the
  configured grace window, the worker promotes the goal to Done with a
  synthetic success result. It acts only then: a goal whose last attempt
  failed stays open past the window, until an attempt succeeds (D519) or a
  person closes it (`Kanban.Tasks.FailedGoalFinish`).

  The actual promotion logic lives in `Kanban.Tasks.Goals`
  (`mark_after_goal_succeeded_and_promote/2`,
  `promote_after_grace_window/2` and `record_after_goal_failure/2`), and the
  locks it holds in `Kanban.Tasks.AfterGoalLock`. This module owns the scheduling
  policy (which queue, what window, how to read the configured window
  at runtime).
  """

  alias Kanban.AfterGoal.GraceWorker
  alias Kanban.Tasks.GoalTelemetry
  alias Kanban.Tasks.Task

  @doc """
  Schedule the back-compat grace-window job for `goal`. Inserts an
  Oban job that fires `grace_window_ms/0` milliseconds from now. The
  insert participates in the surrounding `Ecto.Repo.transaction/1` (if
  any), so if the caller's transaction rolls back the job is never
  enqueued.

  The job is scheduled with an explicit `scheduled_at:` at millisecond
  precision, so a sub-second window (the 1ms the tests use) is not
  rounded down to zero as Oban's integer `schedule_in:` would.

  Returns `{:ok, %Oban.Job{}}` on success, `{:error, changeset}` on
  insert failure. Callers should not block on this — the protocol
  treats a failed schedule as best-effort.
  """
  @spec schedule_grace_window(Task.t()) :: {:ok, Oban.Job.t()} | {:error, Ecto.Changeset.t()}
  def schedule_grace_window(%Task{id: goal_id, type: :goal} = goal) do
    window_ms = grace_window_ms()
    scheduled_at = DateTime.utc_now() |> DateTime.add(window_ms, :millisecond)

    %{goal_id: goal_id}
    |> GraceWorker.new(scheduled_at: scheduled_at)
    |> Oban.insert()
    |> GoalTelemetry.grace_window_scheduled(goal, window_ms)
  end

  @doc """
  Configured grace window in milliseconds. Defaults to 5 minutes
  (300_000): long enough for an agent's after_goal hook to run and
  report through `PATCH /api/tasks/:id/after_goal`, so the grace worker
  only promotes goals whose plugin never reports.

  Tests override to 1ms so `Oban.drain_queue(with_scheduled: true)`
  picks the job up on the first pass.
  """
  @spec grace_window_ms() :: pos_integer()
  def grace_window_ms do
    Application.get_env(:kanban, :after_goal_grace_window_ms, 300_000)
  end
end
