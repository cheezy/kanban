defmodule Kanban.Tasks.AgentWorkflow.Support do
  @moduledoc """
  Helpers shared by the claim, completion and review concerns of
  `Kanban.Tasks.AgentWorkflow`.

  Each function here is called from more than one lifecycle path — board-write
  authorization, column lookup by name, the post-completion side effects, and
  the after_goal grace-window scheduling — so it lives in one place rather than
  being copied into each concern as the facade is split up (W2355).

  This module is **not** a public entry point. Its functions are public only so
  the `AgentWorkflow` modules can call them, and are marked `@doc false`. Callers
  outside the agent workflow must go through `Kanban.Tasks.AgentWorkflow`, whose
  functions perform the authorization checks.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.AfterGoal
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Forecasts
  alias Kanban.Repo
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.CompletionAnnouncement
  alias Kanban.Tasks.Dependencies
  alias Kanban.Tasks.Goals
  alias Kanban.Tasks.Queries
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskTelemetry
  alias Kanban.Telemetry.AfterCommit
  alias Kanban.Workspaces.Policy

  require Logger

  # Live board-write authorization: the user must currently be a member of the
  # board with at least :modify access (owners included). Read-only members and
  # non-members cannot claim, complete, or advance tasks. This is re-checked on
  # every claim/complete/review so a member who was downgraded to :read_only or
  # removed from the board cannot keep progressing work with a still-valid
  # board-bound API token (W1430).
  @doc false
  def board_write_access?(board_id, %{id: user_id}),
    do: write_access?(Boards.get_user_access(board_id, user_id))

  # The ids among `board_ids` that board_write_access?/2 accepts, from one query.
  @doc false
  def writable_board_ids(board_ids, user) do
    for {id, access} <- Policy.effective_board_accesses(board_ids, user),
        write_access?(access),
        into: MapSet.new(),
        do: id
  end

  defp write_access?(access), do: access in [:owner, :modify]

  # Whether the task's row still holds the claim state `task` was read with.
  # Unclaim, owner release and completion each check a struct and then write it,
  # so each calls this inside its transaction: the row lock holds any other
  # writer until the commit, and a stale write is refused instead of undoing the
  # one that got there first (a completion moving a released task to Review).
  # Heartbeats and reorders change none of these fields. A deleted row is false.
  @doc false
  def claim_unchanged_under_lock?(%Task{} = task), do: check_claim_under_lock(task) == :ok

  # The same check, saying what changed: `:claim_changed` when the task is still
  # claimed where it was, by another assignee or under another claim, and
  # `:not_claimed` for any other change.
  @doc false
  def check_claim_under_lock(%Task{id: id} = task) do
    fields = [:status, :column_id, :assigned_to_id, :claimed_at]

    query =
      from(t in Task,
        where: t.id == ^id,
        lock: "FOR NO KEY UPDATE",
        select: map(t, ^fields)
      )

    compare_claims(Repo.one(query), Map.take(task, fields))
  end

  defp compare_claims(read, read), do: :ok

  defp compare_claims(
         %{claimed_at: %DateTime{}, status: status, column_id: column} = now,
         %{column_id: column} = read
       )
       when status != :completed do
    if holder(now) == holder(read),
      do: {:error, :not_claimed},
      else: {:error, :claim_changed}
  end

  defp compare_claims(_over, _read), do: {:error, :not_claimed}

  defp holder(row), do: Map.take(row, [:assigned_to_id, :claimed_at])

  # Matched as `Kanban.Columns.named?/2` matches a name (case and surrounding
  # whitespace ignored), the lowest-positioned match when names repeat.
  @doc false
  def get_column_by_name(board_id, name), do: Columns.get_column_by_name(board_id, name)

  @doc false
  def finalize_completion(task, user, board_id, _done_column, opts \\ []) do
    updated_task = Queries.get_task_for_view!(task.id)

    Goals.update_parent_goal_position_locked(updated_task)

    Logger.info("Task #{task.id} completed and moved to Done by user #{user.id}")

    TaskTelemetry.completed(updated_task, user.id)

    # A review approval enqueues its own recompute after its transaction
    # commits (Kanban.Reviews.ReviewCommit) and passes `forecast: false`.
    if Keyword.get(opts, :forecast, true),
      do: Forecasts.Worker.enqueue_for_completed_task(updated_task)

    # A review approval runs this inside its own transaction, so the open pages
    # are told once that has committed: sooner, they would read the task as it was.
    AfterCommit.defer(fn -> broadcast_completed(updated_task, board_id) end)
    Broadcaster.emit_webhook(updated_task, :task_completed, board_id, opts)

    Dependencies.unblock_dependent_tasks(updated_task.identifier, board_id)
    # A goal whose after_goal had already succeeded finishes with this task
    # (D585). An approval holds the goal's locks until it commits, so this waits.
    AfterCommit.defer(fn -> Dependencies.unblock_completed_goal(updated_task.parent_id) end)
    CompletionAnnouncement.announce_finished(updated_task)

    updated_task
  end

  # The agents topic is told as well as the board's, so that AgentsLive (/agents)
  # refreshes on completion too.
  defp broadcast_completed(task, board_id) do
    Phoenix.PubSub.broadcast(Kanban.PubSub, "board:#{board_id}", {:task_completed, task})
    Broadcaster.broadcast_agent_event(task, :task_completed, board_id)
  end

  # Schedules the back-compat Oban grace job whenever this completion
  # was the final child of its parent goal. The job's role is to
  # promote the goal to Done after a grace window if the agent never
  # reports after_goal (e.g., older plugin versions that don't speak
  # the protocol). A faster agent report (via PATCH
  # /api/tasks/:goal_id/after_goal) makes the grace job a no-op.
  @doc false
  def maybe_schedule_after_goal_grace(%Task{parent_id: nil}, _tag), do: :ok
  def maybe_schedule_after_goal_grace(_task, :not_last_child), do: :ok

  def maybe_schedule_after_goal_grace(%Task{parent_id: parent_id}, :last_child) do
    case Repo.get(Task, parent_id) do
      %Task{type: :goal} = goal ->
        # Best-effort — a scheduling failure should not break the
        # child completion response. The error_tracker integration will
        # surface persistent Oban failures.
        case AfterGoal.schedule_grace_window(goal) do
          {:ok, _job} -> :ok
          {:error, _reason} -> :ok
        end

      _ ->
        :ok
    end
  end
end
