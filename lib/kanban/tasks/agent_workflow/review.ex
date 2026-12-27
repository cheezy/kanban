defmodule Kanban.Tasks.AgentWorkflow.Review do
  @moduledoc """
  The review and done transitions of the agent workflow: advancing a reviewed
  task (approved to Done, changes requested or rejected back to Doing), the
  deprecated straight-to-Done path, and the board-write check that authorizes
  either.

  Both review moves clear the task's `changed_files` in their transaction: a
  diff exists only while a human needs it for the review.

  Every move records itself in the task's history
  (`Kanban.Tasks.History.record_move/3`) inside the transaction that moves the
  task: an approved review and the deprecated `mark_done/2` from Review to
  Done, a changes-requested or rejected review from Review back to Doing. A
  refused or failed move records nothing.

  The Done and Doing columns are found as `Kanban.Columns.get_column_by_name/2`
  finds a column (case and surrounding whitespace ignored); a board without
  the one a transition needs answers `{:error, :column_not_found}`.

  This is the path `Kanban.Reviews` drives inside its own transaction, with its
  telemetry held by `Kanban.Telemetry.AfterCommit` until commit (D371), so
  everything here runs in the caller's process and transaction.

  Not a public entry point. `Kanban.Tasks.AgentWorkflow` owns the public API,
  its defaults and its documentation, and delegates `mark_reviewed/3`,
  `mark_done/2`, `authorized_reviewer?/2` and `reviewable_board_ids/2` here with
  every argument; callers outside the agent workflow call the facade, never this
  module.
  """

  alias Kanban.AgentActivity.Sessions
  alias Kanban.Columns
  alias Kanban.Hooks.Metadata
  alias Kanban.Repo
  alias Kanban.Tasks.AgentWorkflow.Claiming
  alias Kanban.Tasks.AgentWorkflow.Support
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.ChangedFilesRetention
  alias Kanban.Tasks.GoalCompletion
  alias Kanban.Tasks.Goals
  alias Kanban.Tasks.GoalTelemetry
  alias Kanban.Tasks.History
  alias Kanban.Tasks.Positioning
  alias Kanban.Tasks.Queries
  alias Kanban.Tasks.TaskTelemetry

  require Logger

  @doc false
  def mark_reviewed(task, user, opts) do
    task = Repo.preload(task, [:column, :assigned_to, :created_by])
    board_id = task.column.board_id

    cond do
      not authorized_reviewer?(board_id, user) ->
        {:error, :not_authorized}

      not Columns.named?(task.column, "Review") ->
        {:error, :invalid_column}

      is_nil(task.review_status) ->
        {:error, :review_not_performed}

      task.review_status == :approved ->
        move_to_done(task, user, board_id, opts)

      task.review_status in [:changes_requested, :rejected] ->
        move_to_doing(task, user, board_id, opts)

      true ->
        {:error, :invalid_review_status}
    end
  end

  @doc false
  def mark_done(task, user) do
    task = Repo.preload(task, [:column, :assigned_to, :created_by])
    board_id = task.column.board_id

    cond do
      not authorized_reviewer?(board_id, user) ->
        {:error, :not_authorized}

      not Columns.named?(task.column, "Review") ->
        {:error, :invalid_column}

      true ->
        do_mark_done(task, user, board_id)
    end
  end

  @doc false
  def authorized_reviewer?(board_id, user), do: Support.board_write_access?(board_id, user)

  @doc false
  def reviewable_board_ids(board_ids, user), do: Support.writable_board_ids(board_ids, user)

  defp do_mark_done(task, user, board_id) do
    with {:ok, done_column} <- workflow_column(board_id, "Done"),
         do: mark_done_in(task, user, board_id, done_column)
  end

  defp mark_done_in(task, user, board_id, done_column) do
    result =
      Repo.transaction(fn ->
        next_position = Positioning.get_next_position_locked(done_column)
        now = DateTime.utc_now() |> DateTime.truncate(:second)

        changeset =
          task
          |> Ecto.Changeset.change(%{
            status: :completed,
            completed_at: task.completed_at || now,
            column_id: done_column.id,
            position: next_position
          })
          |> ChangedFilesRetention.clear()

        case Repo.update(changeset) do
          {:ok, updated_task} ->
            History.record_move(updated_task, task.column, done_column)
            :ok

          {:error, changeset} ->
            Repo.rollback(changeset)
        end
      end)

    case result do
      {:ok, :ok} ->
        {:ok, Support.finalize_completion(task, user, board_id, done_column)}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  defp move_to_done(task, user, board_id, opts) do
    with {:ok, done_column} <- workflow_column(board_id, "Done"),
         do: move_to_done_in(task, user, board_id, done_column, opts)
  end

  defp move_to_done_in(task, user, board_id, done_column, opts) do
    board = Repo.get!(Kanban.Boards.Board, board_id)
    agent_name = task.completed_by_agent || "Unknown"

    case run_move_to_done_transaction(task, user, done_column) do
      {:ok, {last_child_tag, completed_goal_id}} ->
        Support.maybe_schedule_after_goal_grace(task, last_child_tag)
        updated_task = Support.finalize_completion(task, user, board_id, done_column, opts)
        # Held back until commit when Kanban.Reviews runs this in its transaction.
        GoalTelemetry.completed(completed_goal_id, board_id)

        hooks =
          Metadata.build_mark_reviewed_hooks(updated_task, board, agent_name,
            last_child?: last_child_tag == :last_child
          )

        {:ok, updated_task, hooks}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  # Approved-review transition. Uses `GoalCompletion.finalize_child/2`
  # (W490) — the same context primitive the auto-done /complete path uses
  # — so the after_goal-on-mark_reviewed wiring is not a fork (W491 pitfall
  # repeated here: do not duplicate the after_goal logic). Returns
  # `{:ok, {tag, completed_goal_id}}`, as `run_auto_done_transaction/2` does.
  defp run_move_to_done_transaction(task, user, done_column) do
    Repo.transaction(fn ->
      next_position = Positioning.get_next_position_locked(done_column)
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      done_attrs = %{
        status: :completed,
        completed_at: task.completed_at || now,
        reviewed_by_id: reviewer_id(task, user),
        column_id: done_column.id,
        position: next_position
      }

      case GoalCompletion.finalize_child(task, done_attrs) do
        {:ok, tag, completed_goal_id} ->
          History.record_move(task, task.column, done_column)
          {tag, completed_goal_id}

        {:error, _step, changeset, _changes} ->
          Repo.rollback(changeset)
      end
    end)
  end

  # The person who decided the review, whoever moves the task on: an agent calls
  # `mark_reviewed` with its own user's token. The caller stands in only for a
  # verdict stored without a reviewer.
  defp reviewer_id(%{reviewed_by_id: nil}, user), do: user.id
  defp reviewer_id(%{reviewed_by_id: reviewer_id}, _user), do: reviewer_id

  defp move_to_doing(task, user, board_id, opts) do
    with {:ok, doing_column} <- workflow_column(board_id, "Doing"),
         do: move_to_doing_in(task, user, board_id, doing_column, opts)
  end

  # The column a review moves the task to, matched as `Kanban.Columns.named?/2`
  # matches a name (case and surrounding whitespace ignored), so a board whose
  # column is "done" or "Done " still works; a board with none answers
  # `{:error, :column_not_found}` instead of crashing the review.
  defp workflow_column(board_id, name) do
    case Columns.get_column_by_name(board_id, name) do
      nil -> {:error, :column_not_found}
      column -> {:ok, column}
    end
  end

  # Changes-requested or rejected review transition. The return to Doing is
  # recorded as a move row, as every agent-workflow move is: the task history
  # shows it and the app's in_column_since reads it, not the first claim's
  # claimed_at, which the task keeps. The claim gets a fresh hour from the
  # return, as from a claim: the review can outlast the claim's hour, and an
  # expired claim would answer the holder's heartbeats with claim_expired. For
  # the same reason the agent's silence counts from returned_to_doing_at. A
  # completed_at the task already had is cleared, as on every move to Doing.
  defp run_return_to_doing_transaction(task, user, doing_column) do
    Repo.transaction(fn ->
      next_position = Positioning.get_next_position_locked(doing_column)

      changeset =
        task
        |> Ecto.Changeset.change(%{
          status: :in_progress,
          reviewed_by_id: reviewer_id(task, user),
          column_id: doing_column.id,
          position: next_position,
          completed_at: nil,
          returned_to_doing_at: DateTime.utc_now()
        })
        |> renew_claim()
        |> Ecto.Changeset.force_change(:changed_files, [])

      case Repo.update(changeset) do
        {:ok, updated_task} ->
          History.record_move(updated_task, task.column, doing_column)
          :ok

        {:error, changeset} ->
          Repo.rollback(changeset)
      end
    end)
  end

  defp renew_claim(%Ecto.Changeset{data: %{claimed_at: nil}} = changeset), do: changeset

  defp renew_claim(changeset) do
    expires_at =
      DateTime.utc_now()
      |> DateTime.truncate(:second)
      |> DateTime.add(Claiming.claim_duration_seconds(), :second)

    Ecto.Changeset.put_change(changeset, :claim_expires_at, expires_at)
  end

  defp move_to_doing_in(task, user, board_id, doing_column, opts) do
    case run_return_to_doing_transaction(task, user, doing_column) do
      {:ok, :ok} ->
        updated_task = Queries.get_task_for_view!(task.id)

        Goals.update_parent_goal_position_locked(updated_task)

        Logger.info(
          "Task #{task.id} needs changes (review status: #{task.review_status}) and moved back to Doing by user #{user.id}"
        )

        TaskTelemetry.returned_to_doing(updated_task, user.id, task.review_status)

        # The claiming agent holds a live claim in Doing again, so it is no
        # longer between tasks: end its session rows, as a claim does.
        {:ok, _ended} = Sessions.end_for_claim(task)

        Phoenix.PubSub.broadcast(
          Kanban.PubSub,
          "board:#{board_id}",
          {:task_returned_to_doing, updated_task}
        )

        # The open agent pages read the task again: it is in Doing, in a new
        # round of its claim, as after a move by hand.
        Broadcaster.broadcast_agent_event(updated_task, :claimed_task_changed, board_id)
        Broadcaster.emit_webhook(updated_task, :task_returned_to_doing, board_id, opts)

        {:ok, updated_task}

      {:error, changeset} ->
        {:error, changeset}
    end
  end
end
