defmodule Kanban.Tasks.GoalCompletion do
  @moduledoc """
  Transactional last-child-completion detection for parent goals.

  Provides the building block for the after_goal hook protocol (G113):
  given a child task being completed, atomically transition the child to
  `:completed` and determine whether this completion is the final
  remaining child of its parent goal. Concurrent sibling completions are
  serialized by a row-level `FOR UPDATE` lock on the parent goal, so
  exactly one completion sees `:last_child` — even if many siblings call
  this function simultaneously.

  Downstream wiring is owned by sibling tasks; this module is the
  serialization primitive they sit on top of:

  * W491 — wire `after_goal` into the completion endpoint response when
    `:last_child` is detected
  * W492 — same for `mark_reviewed`
  * W493 — gate the parent goal's Done transition on the agent-reported
    after_goal exit code (this is why `finalize_child_and_check_goal_complete/2`
    does NOT itself mark the parent goal `:completed` — promotion is
    deferred until the agent confirms `after_goal` exited 0).
  """

  import Ecto.Query, warn: false

  alias Ecto.Multi
  alias Kanban.Repo
  alias Kanban.Tasks.ChangedFilesRetention
  alias Kanban.Tasks.Task

  @doc """
  Atomically transition `child` to `:completed` and determine whether the
  transition finished the parent goal.

  Wraps two operations in a single `Ecto.Multi`:

    1. Update the child task with the merged `attrs` (defaults to
       `status: :completed` + `completed_at: utc_now`).
    2. If the child has a parent goal, row-lock the parent (`SELECT ...
       FOR UPDATE`), then count siblings whose `status != :completed`.

  Returns `{:ok, :last_child}` when the parent goal exists and zero
  siblings remain incomplete after this transition; returns
  `{:ok, :not_last_child}` otherwise — including the cases where the
  task has no parent (`parent_id` is nil) or the parent is not of type
  `:goal`. Returns the standard `{:error, step, value, changes_so_far}`
  shape on transaction failure.

  Concurrent calls for siblings of the same parent goal are serialized
  by the parent-goal row lock: only one transaction can hold the lock at
  a time, so each sees a consistent view of the remaining-incomplete
  count when it computes `:last_child` vs `:not_last_child`. The result
  is unambiguous — duplicate `:last_child` returns are not possible.

  Accepts `attrs` as either a map or keyword list; missing `:status` and
  `:completed_at` keys default to `:completed` / `DateTime.utc_now/0`.

  ## Examples

      # Last child of a goal — parent has no other open siblings.
      iex> Tasks.finalize_child_and_check_goal_complete(child)
      {:ok, :last_child}

      # Sibling still open under the same parent goal.
      iex> Tasks.finalize_child_and_check_goal_complete(child)
      {:ok, :not_last_child}

      # Orphan (no parent goal) — always :not_last_child.
      iex> Tasks.finalize_child_and_check_goal_complete(orphan)
      {:ok, :not_last_child}
  """
  @spec finalize_child_and_check_goal_complete(Task.t(), map() | keyword()) ::
          {:ok, :last_child}
          | {:ok, :not_last_child}
          | {:error, atom(), term(), map()}
  def finalize_child_and_check_goal_complete(%Task{} = child, attrs \\ %{}) do
    case finalize_child(child, attrs) do
      {:ok, tag, _completed_goal_id} -> {:ok, tag}
      {:error, _step, _value, _changes} = err -> err
    end
  end

  @doc """
  Same transition as `finalize_child_and_check_goal_complete/2`, but also
  returns the id of the goal this call completed.

  The third element is the parent goal's id only when this call's
  compare-and-set flipped the goal's `after_goal_status` from `nil` to
  `:pending`, and `nil` otherwise. `after_goal_status` never returns to
  `nil`, so at most one call per goal ever returns its id — a sibling that is
  re-opened and re-completed still gets `:last_child`, but `nil` here. That
  makes the id the exactly-once signal for `[:kanban, :goal, :completed]`,
  which the caller passes to `Kanban.Tasks.GoalTelemetry.completed/2` once its
  outermost transaction has committed.
  """
  @spec finalize_child(Task.t(), map() | keyword()) ::
          {:ok, :last_child | :not_last_child, pos_integer() | nil}
          | {:error, atom(), term(), map()}
  def finalize_child(%Task{} = child, attrs \\ %{}) do
    child
    |> build_done_multi(merge_done_defaults(attrs))
    |> Repo.transaction()
    |> case do
      {:ok, %{goal_check: {tag, completed_goal_id}}} -> {:ok, tag, completed_goal_id}
      {:error, _step, _value, _changes} = err -> err
    end
  end

  defp merge_done_defaults(attrs) do
    attrs
    |> Map.new()
    |> Map.put_new(:status, :completed)
    |> Map.put_new(:completed_at, DateTime.utc_now() |> DateTime.truncate(:second))
  end

  defp build_done_multi(child, done_attrs) do
    Multi.new()
    |> Multi.update(:child, done_changeset(child, done_attrs))
    |> Multi.run(:goal_check, fn repo, %{child: updated_child} ->
      check_parent_goal_complete(repo, updated_child)
    end)
  end

  # A task reaching Done keeps no diff (W2987): this one write covers the
  # auto-Done /complete path and an approved review alike, and runs in the
  # move's transaction, so a rolled-back move keeps the diff.
  defp done_changeset(child, done_attrs) do
    child
    |> Ecto.Changeset.change(done_attrs)
    |> ChangedFilesRetention.clear()
  end

  # Row-locks the parent goal under the current transaction and inspects
  # remaining open siblings. The lock is the linchpin of the race-freedom
  # guarantee: PostgreSQL holds it until the enclosing transaction
  # commits, so concurrent sibling completions queue behind each other
  # and each sees a consistent post-update sibling count.
  defp check_parent_goal_complete(_repo, %Task{parent_id: nil}), do: {:ok, {:not_last_child, nil}}

  defp check_parent_goal_complete(repo, %Task{parent_id: parent_id} = child) do
    case lock_parent_goal(repo, parent_id) do
      %Task{type: :goal} = parent -> {:ok, goal_check(repo, parent, child)}
      _ -> {:ok, {:not_last_child, nil}}
    end
  end

  # Only the goal's own board counts (W3031): a child on another board that
  # names this goal as its parent never completes it, and the open children
  # are counted on the goal's board alone.
  defp goal_check(repo, parent, child) do
    board_id = column_board_id(repo, parent.column_id)

    if column_board_id(repo, child.column_id) == board_id and
         remaining_children(repo, parent.id, board_id) == 0 do
      # Last child detected. Atomically flip the parent goal into
      # the :pending after_goal state while we still hold the row
      # lock — this is the gate that prevents the existing
      # update_parent_goal_position promotion logic from racing the
      # child completion to move the goal to Done before the agent
      # has reported after_goal (W493).
      {:last_child, maybe_mark_after_goal_pending(repo, parent)}
    else
      {:not_last_child, nil}
    end
  end

  defp column_board_id(repo, column_id) do
    from(c in Kanban.Columns.Column, where: c.id == ^column_id, select: c.board_id)
    |> repo.one()
  end

  defp remaining_children(repo, parent_id, board_id) do
    from(t in Task,
      join: c in assoc(t, :column),
      where: t.parent_id == ^parent_id and t.status != :completed and is_nil(t.archived_at),
      where: c.board_id == ^board_id
    )
    |> repo.aggregate(:count)
  end

  # `:pending` is only set when no prior after_goal lifecycle has run
  # for this goal — idempotent re-runs (a sibling that was completed
  # then re-opened then re-completed) never overwrite a later
  # `:succeeded`. The compare-and-set is enforced at the SQL level so a
  # concurrent endpoint update flipping status to `:succeeded` cannot be
  # clobbered by this code path. Returns the goal id when this call made the
  # flip, which happens at most once per goal, and nil otherwise.
  defp maybe_mark_after_goal_pending(repo, %Task{id: goal_id}) do
    from(t in Task,
      where: t.id == ^goal_id and is_nil(t.after_goal_status)
    )
    |> repo.update_all(set: [after_goal_status: :pending])
    |> case do
      {1, _} -> goal_id
      {_count, _} -> nil
    end
  end

  defp lock_parent_goal(repo, parent_id) do
    from(t in Task, where: t.id == ^parent_id, lock: "FOR UPDATE")
    |> repo.one()
  end
end
