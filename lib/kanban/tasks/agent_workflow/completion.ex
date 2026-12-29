defmodule Kanban.Tasks.AgentWorkflow.Completion do
  @moduledoc """
  The completion transition of the agent workflow: completing a claimed task,
  moving it to Review, and either stopping there (`needs_review` true) or
  auto-moving it to Done; plus `reported_changeset/2`, which casts the
  completion fields and runs the W398 payload validators and the D239
  `workflow_steps` shape check.

  The refusal checks run before any state change and in a fixed order: the claim
  the completion names, when it names one
  (`Kanban.Tasks.AgentWorkflow.NamedClaim`, D506), status, then the live
  board-write check (W1430), then the assignee. The move to Review checks the
  named claim again under the task's row lock, so a release and a reclaim
  cannot land between the check and the write. The detect-only
  credential audits run next, then the move to Review and, for a task that needs
  no review, the move on to Done, both in one transaction (W3414): no reader sees
  the task in Review between them, and a failed move to Done leaves it in Doing
  with nothing of the completion stored. The task's goal is placed in that
  transaction too, so the goal's own `:task_moved` goes out before the commit,
  as in an approval, and a database error in its placement fails the completion,
  which can be sent again. Each move records itself
  as a `task_history` move row in that transaction
  (`Kanban.Tasks.History.record_move/3`), so a completion that skips review
  records Doing to Review and then Review to Done, and a refused or failed
  move records nothing. The auto-Done move's `task.completed` and
  goal telemetry go through `Kanban.Telemetry.AfterCommit.defer/2` after that
  transaction returns (D371), which emits straight away because no caller wraps
  this path in `after_commit/1` today. `AfterCommit` queues deferred emits in
  the calling process's dictionary, so everything here stays in the caller's
  process.

  A completion tells the agent's followers
  (`Kanban.Notifications.Events.agent_task_completed/1`) once, after its last
  transaction: on the move to Review when the task needs review, whose later
  approval does not tell them again, and on the move to Done when it does not.
  A second completion of a task still waiting for its review does not tell them
  again, wherever it ends. `Kanban.Tasks.CompletionAnnouncement` decides that
  under the task's row lock, and the transaction that decides also records the
  announcement, so a notification that then fails is not sent later.

  The same completion sent again while the task is still in Review changes
  nothing a caller sees and tells nobody, unless its followers never heard of
  it: the review it asked for, and any verdict on it, stand. A completion that
  reports something else, or that follows a return to Doing, a new claim or a
  new assignee, opens a new review round.

  Not a public entry point. `Kanban.Tasks.AgentWorkflow` owns the public API,
  its defaults and its documentation, and delegates `complete_task/4` here with
  every argument; callers outside the agent workflow call the facade, never
  this module.
  """

  alias Kanban.AgentActivity.UserWait
  alias Kanban.ChangesetText
  alias Kanban.Forecasts
  alias Kanban.Hooks.Metadata
  alias Kanban.Notifications.Events
  alias Kanban.Repo
  alias Kanban.Tasks.AgentName
  alias Kanban.Tasks.AgentWorkflow.NamedClaim
  alias Kanban.Tasks.AgentWorkflow.Support
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.ChangedFilesAudit
  alias Kanban.Tasks.ColumnLocks
  alias Kanban.Tasks.CompletionAnnouncement
  alias Kanban.Tasks.CompletionNotesScan
  alias Kanban.Tasks.CompletionValidation
  alias Kanban.Tasks.GoalCompletion
  alias Kanban.Tasks.Goals
  alias Kanban.Tasks.GoalTelemetry
  alias Kanban.Tasks.History
  alias Kanban.Tasks.Positioning
  alias Kanban.Tasks.Reopening
  alias Kanban.Tasks.ReviewStamp
  alias Kanban.Tasks.SecurityConsiderationsScan
  alias Kanban.Tasks.TaskTelemetry
  alias Kanban.Tasks.WorkflowSteps

  require Logger

  @doc false
  def complete_task(task, user, params, agent_name) do
    task = Repo.preload(task, [:column, :assigned_to])
    board_id = task.column.board_id
    board = Repo.get!(Kanban.Boards.Board, board_id)

    with :ok <- NamedClaim.check(task, user, params),
         do: complete_claimed(task, user, params, board, agent_name)
  end

  defp complete_claimed(task, user, params, board, agent_name) do
    board_id = board.id

    cond do
      task.status not in [:in_progress, :blocked] ->
        {:error, :invalid_status}

      not Support.board_write_access?(board_id, user) ->
        # Catches the stale-permission case: the user is still the assignee but
        # has since been downgraded to :read_only or removed from the board.
        {:error, :not_authorized}

      task.assigned_to_id != user.id ->
        {:error, :not_authorized}

      resent?(task, params) ->
        answer_again(task, board, agent_name)

      true ->
        audit_credential_shapes(params, task.id, agent_name)
        do_complete_task(task, user, params, board, board_id, agent_name)
    end
  end

  # The completion the task already holds, sent again while the task is still in
  # Review: nobody claimed it or returned it to Doing since, and no field
  # differs. It stands for no new work, so it must leave the review as it is.
  defp resent?(%{needs_review: true, completion_reported_at: %DateTime{}} = task, params) do
    changeset = reported_changeset(task, params)

    Kanban.Columns.named?(task.column, "Review") and
      not CompletionAnnouncement.taken_up_since_completion?(task) and
      changeset.valid? and changeset.changes == %{}
  end

  defp resent?(_task, _params), do: false

  # Answers a resent completion with the task as it stands, verdict and all, and
  # the same hooks, since the first answer may never have arrived. The tag tells
  # the caller that it has already recorded this completion. One that failed on
  # its way to Done before W3414, and so stayed in Review, is announced now.
  defp answer_again(task, board, agent_name) do
    task = task |> Repo.reload!() |> Repo.preload([:column, :assigned_to, :created_by])
    CompletionAnnouncement.announce(task, CompletionAnnouncement.stamp(task))

    {:already_completed, task,
     Metadata.build_completion_hooks(task, board, agent_name, needs_review?: true)}
  end

  # Detect-only scans: each emits a security audit event when agent-authored
  # text looks credential-bearing, and the completion proceeds either way.
  #
  # `completion_notes` is free text that D188 made durable and human-rendered;
  # the redaction rule that governs it is prompt text in external plugin repos.
  # `reviewer_result` carries the reviewer's verbatim echo of the task's
  # security considerations, which covers tasks written before W2382's
  # write-time rejection existed.
  defp audit_credential_shapes(params, task_id, agent_name) do
    CompletionNotesScan.audit(
      params["completion_notes"] || params[:completion_notes],
      task_id,
      agent_name
    )

    SecurityConsiderationsScan.audit(
      params["reviewer_result"] || params[:reviewer_result],
      task_id,
      agent_name
    )
  end

  # Both columns a completion can reach are found before anything moves, as
  # `Kanban.Columns.named?/2` matches a name (case and surrounding whitespace
  # ignored), so a board missing either answers `{:error, :column_not_found}`
  # instead of failing on the way to Done.
  defp do_complete_task(task, user, params, board, board_id, agent_name) do
    with {:ok, review_column} <- workflow_column(board_id, "Review"),
         {:ok, done_column} <- workflow_column(board_id, "Done"),
         columns = %{review: review_column, done: done_column},
         {:ok, saved} <- save_moves(task, user, params, board_id, columns) do
      handle_successful_completion(saved, user, board, columns, params, agent_name)
    end
  end

  defp workflow_column(board_id, name) do
    case Kanban.Columns.get_column_by_name(board_id, name) do
      nil -> {:error, :column_not_found}
      column -> {:ok, column}
    end
  end

  # A completion that needs no review saves its move to Review and its move to
  # Done together, so that no reader finds the task in Review (W3414). It takes
  # the board's columns first, in one ascending pass, as every writer that needs
  # several does (`Kanban.Tasks.ColumnLocks`).
  defp save_moves(%{needs_review: true} = task, user, params, _board_id, columns) do
    Repo.transaction(fn ->
      {updated_task, announced_at} = move_to_review(task, user, params, columns.review)
      %{task: updated_task, announced_at: announced_at}
    end)
  end

  defp save_moves(task, user, params, board_id, columns) do
    Repo.transaction(fn ->
      ColumnLocks.lock_board_columns(board_id)
      {updated_task, _not_announced} = move_to_review(task, user, params, columns.review)
      # The goal follows its last open task to Review and stays there for after_goal.
      Goals.update_parent_goal_position_locked(updated_task)
      updated_task |> move_on_to_done(columns) |> Map.put(:task, updated_task)
    end)
  end

  defp handle_successful_completion(saved, user, board, columns, params, agent_name) do
    board_id = board.id
    updated_task = Repo.preload(saved.task, [:column, :assigned_to, :created_by])

    # The goal of a task that goes on to Done has followed it by now.
    if updated_task.needs_review, do: Goals.update_parent_goal_position_locked(updated_task)

    Logger.info(
      "Task #{updated_task.id} completed and moved to Review by user #{user.id}. Time spent: #{params["time_spent_minutes"]} minutes"
    )

    TaskTelemetry.moved_to_review(updated_task, user.id)

    Phoenix.PubSub.broadcast(
      Kanban.PubSub,
      "board:#{board_id}",
      {:task_moved_to_review, updated_task}
    )

    Broadcaster.emit_webhook(updated_task, :task_moved_to_review, board_id)

    if updated_task.needs_review do
      # Moving to Review is the terminal step for needs_review tasks (no
      # finalize_completion call follows), so emit the agents-topic event here
      # to keep /agents live. The auto-Done path emits it via finalize_completion.
      Broadcaster.broadcast_agent_event(updated_task, :task_completed, board_id)

      # The auto-Done path enqueues through finalize_completion; this one
      # ends here, so it enqueues the forecast recompute itself.
      Forecasts.Worker.enqueue_for_completed_task(updated_task)

      # (D128) Non-blocking safety net: flag a review-bound task that reached
      # Review with no changed_files diff despite having changed files, so the
      # gap is telemetry-visible instead of a silently blind review queue.
      ChangedFilesAudit.audit_review_bound_task(updated_task, board_id)
      Events.review_requested(updated_task)
      CompletionAnnouncement.announce(updated_task, saved.announced_at)

      hooks =
        Metadata.build_completion_hooks(updated_task, board, agent_name, needs_review?: true)

      {:ok, updated_task, hooks}
    else
      finish_in_done(updated_task, saved, user, board, columns.done, agent_name)
    end
  end

  # What follows the move to Done, which is saved by now.
  defp finish_in_done(updated_task, saved, user, board, done_column, agent_name) do
    Support.maybe_schedule_after_goal_grace(updated_task, saved.last_child_tag)
    final_task = Support.finalize_completion(updated_task, user, board.id, done_column)
    GoalTelemetry.completed(saved.completed_goal_id, board.id)
    # As it was completed: a release since then clears the agent's name.
    CompletionAnnouncement.announce(updated_task, saved.announced_at)

    hooks =
      Metadata.build_completion_hooks(final_task, board, agent_name,
        last_child?: saved.last_child_tag == :last_child
      )

    {:ok, final_task, hooks}
  end

  # Runs in the transaction of `save_moves/5`. Uses `GoalCompletion.finalize_child/2`
  # so the child Done write and the parent-goal "is-this-the-last-child"
  # check live in one transactionally-locked unit (W490) — the controller
  # never duplicates that check. In the answer, `last_child_tag` decides whether
  # to append the after_goal hook to the response payload (W491), and
  # `completed_goal_id` (set only when this completion first completed the goal)
  # is emitted as goal.completed after the commit. `announced_at` is set when
  # followers are still to hear of the completion.
  defp move_on_to_done(updated_task, columns) do
    done_attrs = %{
      status: :completed,
      completed_at: updated_task.completed_at || DateTime.utc_now(:second),
      column_id: columns.done.id,
      position: Positioning.get_next_position_locked(columns.done)
    }

    case GoalCompletion.finalize_child(updated_task, done_attrs) do
      {:ok, tag, completed_goal_id} ->
        History.record_move(updated_task, columns.review, columns.done)

        %{
          last_child_tag: tag,
          completed_goal_id: completed_goal_id,
          announced_at: CompletionAnnouncement.stamp(updated_task)
        }

      {:error, _step, changeset, _changes} ->
        Repo.rollback(changeset)
    end
  end

  # A re-completion after a changes-requested/rejected round must re-enter
  # the review queue, which only lists tasks without a review verdict — clear
  # the previous round's verdict and reviewer metadata. Forced, as the verdict
  # may have been recorded after the struct was read: kept, it would make the
  # next correction look like new work.
  defp reset_review_round(changeset) do
    changeset
    |> Ecto.Changeset.force_change(:review_status, nil)
    |> Ecto.Changeset.force_change(:reviewed_at, nil)
    |> Ecto.Changeset.force_change(:reviewed_by_id, nil)
  end

  # Runs in the transaction of `save_moves/5`, and rolls it back when refused.
  defp move_to_review(task, user, params, review_column) do
    next_position = Positioning.get_next_position_locked(review_column)

    with :ok <- check_under_lock(task, user, params),
         changeset = completion_changeset(task, user, params, review_column, next_position),
         {:ok, updated_task, announced_at} <- update_and_announce(task, changeset) do
      History.record_move(updated_task, task.column, review_column)
      {updated_task, announced_at}
    else
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  # The time is set when the followers are to hear of this completion now.
  defp update_and_announce(task, changeset) do
    announced? = CompletionAnnouncement.announced_under_lock?(task)

    with {:ok, updated_task} <- changeset |> put_announcement(announced?) |> Repo.update() do
      announced_at = if not announced?, do: updated_task.completion_announced_at
      {:ok, updated_task, announced_at}
    end
  end

  # Released or completed since it was read: see `claim_unchanged_under_lock?/1`,
  # which takes the row lock and so runs first. The named claim is then checked
  # again, and answered first: a claim that ended meanwhile gets the refusal it
  # gets when it ended earlier.
  defp check_under_lock(task, user, params) do
    unchanged? = Support.claim_unchanged_under_lock?(task)

    with :ok <- NamedClaim.check(task, user, params) do
      if unchanged?, do: :ok, else: {:error, :invalid_status}
    end
  end

  # A completion for new work is announced here when it ends in Review. One that
  # goes on to Done is stamped by that move, so its stamp is cleared here. Forced, as
  # the struct may have been read before the stamp it holds was set.
  defp put_announcement(changeset, true), do: changeset

  defp put_announcement(%{data: %{needs_review: needs_review}} = changeset, false) do
    announced_at = if needs_review, do: DateTime.utc_now()
    Ecto.Changeset.force_change(changeset, :completion_announced_at, announced_at)
  end

  # What the agent reports, and what the server stamps with it.
  defp completion_changeset(task, user, params, review_column, next_position) do
    asked_at = ReviewStamp.next(task.review_requested_at)

    task
    |> reported_changeset(params)
    |> Reopening.forget_earlier_report()
    |> Ecto.Changeset.put_change(:column_id, review_column.id)
    |> Ecto.Changeset.put_change(:position, next_position)
    |> Ecto.Changeset.put_change(:completed_by_id, user.id)
    |> Ecto.Changeset.put_change(:completion_reported_at, reported_at(asked_at))
    |> Ecto.Changeset.put_change(:review_requested_at, asked_at)
    |> reset_review_round()
    |> UserWait.clear_on_save()
  end

  # Now, or the review stamp when that runs a second ahead of the clock: the
  # completion's own entry into Review must not look like a later one.
  defp reported_at(asked_at) do
    asked_at = DateTime.add(asked_at, 0, :microsecond)
    Enum.max([DateTime.utc_now(), asked_at], DateTime)
  end

  # What the agent reports, cast and validated: the part of a completion that
  # tells a new one from the same one sent again.
  #
  # `:changed_files` is owned by `PUT /api/tasks/:id/changed_files`
  # (hook-uploaded); do not cast here, even if the legacy completion body
  # includes it. The PUT endpoint is the only writer.
  #
  # `:completion_notes` IS cast here (D188). It is the documented long-form
  # findings channel alongside the required one-line `:completion_summary`, and
  # was previously dropped silently because `cast/3` ignores unknown keys. It
  # stays out of `validate_required/2` below: omitting it must leave the stored
  # value untouched rather than fail or blank the field. Only the first
  # completion of a reopened task, or of one released from Review and claimed
  # again, clears it (`Reopening.forget_earlier_report/1`).
  defp reported_changeset(task, params) do
    task
    |> Ecto.Changeset.cast(params, [
      :completion_summary,
      :completion_notes,
      :actual_complexity,
      :actual_files_changed,
      :time_spent_minutes,
      :completed_by_agent,
      :review_report,
      :workflow_steps,
      :explorer_result,
      :reviewer_result
    ])
    |> AgentName.clean_changes([:completed_by_agent])
    |> ChangesetText.validate_storable([
      :completion_summary,
      :completion_notes,
      :actual_files_changed,
      :review_report,
      :workflow_steps,
      :explorer_result,
      :reviewer_result
    ])
    |> Ecto.Changeset.validate_required([
      :completion_summary,
      :actual_complexity,
      :actual_files_changed,
      :time_spent_minutes
    ])
    |> Ecto.Changeset.validate_inclusion(:actual_complexity, [:small, :medium, :large])
    # Generous bound: long-form findings are the point of the field, but an
    # unbounded value is persisted AND re-rendered into the Review queue (D188).
    |> Ecto.Changeset.validate_length(:completion_notes, max: 65_535)
    |> Ecto.Changeset.validate_number(:time_spent_minutes, greater_than_or_equal_to: 0)
    |> validate_explorer_result_payload(params)
    |> validate_reviewer_result_payload(params)
    |> validate_workflow_steps_shape(params)
  end

  # Belt-and-suspenders schema-layer validation for the JSON blobs that the API
  # accepts. CompletionResultGate already enforces these at the HTTP boundary
  # when :strict_completion_validation is on, but here we enforce them
  # unconditionally so internal callers and non-strict deployments cannot
  # persist malformed blobs (W398).
  defp validate_explorer_result_payload(changeset, params) do
    case Map.get(params, "explorer_result") do
      nil ->
        changeset

      value ->
        case CompletionValidation.validate_explorer_result(value) do
          {:ok, _} ->
            changeset

          {:error, errors} ->
            Enum.reduce(errors, changeset, fn {_field, message}, acc ->
              Ecto.Changeset.add_error(acc, :explorer_result, message)
            end)
        end
    end
  end

  defp validate_reviewer_result_payload(changeset, params) do
    case Map.get(params, "reviewer_result") do
      nil ->
        changeset

      value ->
        case CompletionValidation.validate_reviewer_result(value) do
          {:ok, _} ->
            changeset

          {:error, errors} ->
            Enum.reduce(errors, changeset, fn {_field, message}, acc ->
              Ecto.Changeset.add_error(acc, :reviewer_result, message)
            end)
        end
    end
  end

  # workflow_steps is {:array, :map} in the schema — Ecto's cast handles the
  # type, but we add an explicit shape check so non-list input or list elements
  # missing the canonical step fields are rejected before persistence.
  #
  # D239 moved the shape check and the reason_code vocabulary into
  # `Kanban.Tasks.WorkflowSteps`: the read side (Compliance) and the API schema
  # documentation both need to name the vocabulary, and this module was already
  # over the 500-line guideline in AGENTS.md.
  defp validate_workflow_steps_shape(changeset, params) do
    WorkflowSteps.validate_shape(changeset, params)
  end
end
