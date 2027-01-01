defmodule Kanban.Reviews.ReviewCommit do
  @moduledoc """
  The write path behind `Kanban.Reviews.approve_review/3` and
  `Kanban.Reviews.request_changes_review/3`, kept apart so `Kanban.Reviews`
  stays the queue's read API plus those two entry points.

  `perform/5` runs one review in a transaction: it locks the task row, reads
  the task again as a pending review (`Kanban.Reviews.get_pending_review/2`,
  so a task decided, moved out of Review or archived since the caller loaded
  it is refused with `:not_found`), checks board-write access, refuses with
  `:resubmitted` a task sent for review again since the caller loaded it, so
  no decision lands on work its reviewer has not seen, writes the
  review fields and clears the task's `changed_files` in the same update (a
  diff exists only while a human needs it for the review, so a rolled-back
  review keeps it), moves the task when the review approves it
  (`Kanban.Tasks.AgentWorkflow.mark_reviewed/3`) and writes the audit row as
  its last write (`Kanban.Reviews.Audit.record/4`).

  Everything the review causes outside the database waits for the commit:
  the completion and goal telemetry the move emits, the audit event's
  telemetry and log line (`Kanban.AuditLog.event/2` defers them), the
  completer's notification, the board broadcast of a review that did not
  move the task, the webhooks, the forecast recompute of an
  approved task's target and program (`Kanban.Forecasts.Worker`), the review
  telemetry and the first-action count (`Kanban.Decisions.ActedOn.reviewed/3`, read from the
  locked task) all go through `Kanban.Telemetry.AfterCommit`. A caller that runs the review inside
  its own transaction, as the app's approval and request for changes do
  (`Kanban.Reviews.Approval`, `Kanban.Reviews.RequestChanges`), wraps that
  transaction in `AfterCommit.after_commit/1`, so all of it waits for the
  outer commit and a rollback there emits and sends nothing.
  """

  import Ecto.Query, warn: false

  alias Kanban.Decisions.ActedOn
  alias Kanban.Forecasts
  alias Kanban.Notifications.Events
  alias Kanban.Repo
  alias Kanban.Reviews
  alias Kanban.Reviews.Audit
  alias Kanban.Reviews.DecisionChecks
  alias Kanban.Tasks.AgentWorkflow
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskTelemetry
  alias Kanban.Telemetry.AfterCommit

  @doc """
  Runs one review of `task` by `user` (the scope's user), as described in the
  moduledoc. `base_attrs` holds the `review_status` (and, for a request for
  changes, the `review_notes`); `opts` holds `:move_after_review?` and the
  `Kanban.Reviews.Audit.context/2` options.

  Returns `{:ok, task}` or `{:error, reason}`.
  """
  @spec perform(term(), Task.t(), %{id: integer()}, map(), keyword()) ::
          {:ok, Task.t()} | {:error, term()}
  def perform(scope, %Task{} = task, user, base_attrs, opts) do
    context = Audit.context(opts, user)
    moved? = Keyword.get(opts, :move_after_review?, true)

    scope
    |> run_transaction(task, user, base_attrs, opts, context)
    |> after_commit(fn task ->
      Events.task_reviewed(task, user)
      broadcast_unmoved(task, moved?)
      emit_reviewed_webhooks(task, moved?)
      enqueue_forecast(task, moved?)

      TaskTelemetry.reviewed(
        {:ok, task},
        base_attrs.review_status,
        user,
        Audit.telemetry_metadata(context)
      )
    end)
  end

  @doc """
  Whether `user` may decide reviews on `board_id`: the board-write check an
  approval or a request for changes runs
  (`Kanban.Tasks.AgentWorkflow.authorized_reviewer?/2`).
  """
  @spec authorized?(integer(), %{id: integer()} | nil) :: boolean()
  def authorized?(_board_id, nil), do: false
  def authorized?(board_id, user), do: AgentWorkflow.authorized_reviewer?(board_id, user)

  # Runs once the review's transaction has returned, and through
  # AfterCommit.defer/2, so when the caller holds its own transaction open
  # (the app's decisions) the notification, webhooks and review telemetry wait
  # for that outer commit too and are dropped if it rolls back.
  defp after_commit({:ok, task} = result, fun) do
    AfterCommit.defer(fn -> fun.(task) end)
    result
  end

  defp after_commit(error, _fun), do: error

  # A review that moved the task was broadcast by the move. One that left it
  # in place, a request for changes, changed only review fields, so it is
  # broadcast here: open boards, and every reviewer's device following
  # `me:inbox`, then drop the review they still showed as waiting. The
  # webhook is emitted below.
  defp broadcast_unmoved(_task, true), do: :ok

  defp broadcast_unmoved(task, false),
    do: Broadcaster.broadcast_task_change(task, :task_reviewed, webhook: false)

  # When the review also moved the task, its webhook event was held back
  # inside the transaction (`webhook: false` below) and is emitted here,
  # before task.reviewed.
  defp emit_reviewed_webhooks(task, moved?) do
    case Repo.preload(task, :column) do
      %Task{column: %{board_id: board_id}} = task ->
        if moved?, do: Broadcaster.emit_webhook(task, moved_event(task), board_id)
        Broadcaster.emit_webhook(task, :task_reviewed, board_id)

      _no_column ->
        :ok
    end
  end

  # An approval that moved the task into Done changes its target's remaining
  # count. The move itself held its recompute back (`forecast: false` below),
  # so it is enqueued here, once the review has committed.
  defp enqueue_forecast(%Task{review_status: :approved} = task, true),
    do: Forecasts.Worker.enqueue_for_completed_task(task)

  defp enqueue_forecast(_task, _moved?), do: :ok

  defp moved_event(%Task{review_status: :approved}), do: :task_completed
  defp moved_event(%Task{}), do: :task_returned_to_doing

  defp run_transaction(scope, task, user, base_attrs, opts, context) do
    # Telemetry the approval causes (task.completed, task.unblocked,
    # goal.completed, goal.grace_window_scheduled, the audit event) is held
    # back until this transaction commits.
    AfterCommit.after_commit(fn ->
      Repo.transaction(fn -> commit!(scope, task, user, base_attrs, opts, context) end)
    end)
  end

  # The task row is locked first, so two reviews of one task run one after the
  # other: the second reads the task once the first has committed, finds it no
  # longer pending and is refused with `:not_found`. The audit row is the last
  # write, so any refusal rolls back before it and a committed review always
  # has exactly one row. `fetched` is the fresh record with its column, which
  # the row's board id and change size read; it is loaded before the review
  # write clears `changed_files`, so the audit row still sizes the diff.
  defp commit!(scope, task, user, base_attrs, opts, context) do
    with {:ok, fetched} <- fetch_decidable(scope, task, user),
         {:ok, final} <- write_review(task, user, base_attrs, opts),
         :ok <- record(base_attrs.review_status, fetched, user, context) do
      final
    else
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  # The task as it is under the lock, while it still waits for this user's
  # decision about the submission they loaded.
  defp fetch_decidable(scope, task, user) do
    with :ok <- lock_task_row(task.id),
         {:ok, fetched} <- Reviews.get_pending_review(scope, task.id),
         :ok <- authorize_write(fetched, user),
         :ok <- same_submission(fetched, task),
         do: {:ok, fetched}
  end

  # The audit row, then the first-action count, which waits for the commit.
  defp record(status, fetched, user, context) do
    with :ok <- Audit.record(status, fetched, user, context),
         do: ActedOn.reviewed(fetched, status, context.via)
  end

  defp lock_task_row(task_id) do
    query = from(t in Task, where: t.id == ^task_id, lock: "FOR UPDATE", select: t.id)

    case Repo.one(query) do
      nil -> {:error, :not_found}
      _id -> :ok
    end
  end

  # `get_pending_review/2` is membership-scoped (it lists every board member's
  # queue, read-only included), so it must not double as the write gate. The
  # request-changes path sets `move_after_review?: false` and never reaches
  # `AgentWorkflow.mark_reviewed/2`, where board-write access is otherwise
  # enforced — so we re-run the same check here, inside the transaction, to
  # close the read-only->write escalation (D138). The check runs before any
  # review field is persisted, so an unauthorized caller rolls back cleanly.
  defp authorize_write(%Task{column: %{board_id: board_id}}, user) do
    if authorized?(board_id, user), do: :ok, else: {:error, :not_authorized}
  end

  # Each submission's `review_requested_at` is later than the last one's
  # (`Kanban.Tasks.ReviewStamp`), so a stamp other than the caller's means the
  # task was sent for review again since the caller loaded it.
  defp same_submission(%Task{} = fetched, %Task{} = decided) do
    if DecisionChecks.same_stamp?(fetched.review_requested_at, decided.review_requested_at),
      do: :ok,
      else: {:error, :resubmitted}
  end

  defp write_review(task, user, base_attrs, opts) do
    with {:ok, prepared} <- persist_review_fields(task, user, base_attrs) do
      maybe_mark_reviewed(prepared, user, opts)
    end
  end

  defp maybe_mark_reviewed(task, user, opts) do
    if Keyword.get(opts, :move_after_review?, true) do
      normalize_workflow(AgentWorkflow.mark_reviewed(task, user, webhook: false, forecast: false))
    else
      {:ok, task}
    end
  end

  defp persist_review_fields(task, user, base_attrs) do
    attrs =
      base_attrs
      |> Map.put(:reviewed_at, DateTime.utc_now() |> DateTime.truncate(:second))
      |> Map.put(:reviewed_by_id, user.id)

    # Forced, not cast: the caller's struct can predate a diff uploaded since
    # it was loaded, and a cast of `[]` over a struct already holding `[]`
    # writes nothing, leaving that later diff on the decided task. The notes
    # likewise: an approval has none, and those of an earlier request for
    # changes must not read as its own (D525).
    task
    |> Task.changeset(attrs)
    |> Ecto.Changeset.force_change(:changed_files, [])
    |> Ecto.Changeset.force_change(:review_notes, base_attrs[:review_notes])
    |> Repo.update()
  end

  defp normalize_workflow({:ok, task, _after_review_hook}), do: {:ok, task}
  defp normalize_workflow({:ok, task}), do: {:ok, task}
  defp normalize_workflow({:error, _} = err), do: err
end
