defmodule Kanban.Tasks.Archiving do
  @moduledoc """
  Archiving tasks: archive and unarchive (both with the goal-to-children
  cascade), and the board-scoped bulk archive of old completed tasks.

  Extracted from `Kanban.Tasks.Lifecycle` (W2350) to keep that module under
  the size cap. The archive and unarchive writes, their `TaskTelemetry`
  events, the `[:kanban, :task, :bulk_archived]` event and the PubSub
  `:task_updated` broadcasts all live here, in the same order as before:
  persist, then telemetry, then broadcast.

  Archiving or unarchiving a claimed task, a child in the cascade included,
  also sends one `:change` agent event
  (`Kanban.Tasks.Broadcaster.broadcast_agent_event/3`), so open agent pages
  stop or start showing it. The bulk archive of old completed tasks sends none.

  Archiving a goal's last open child finishes the goal when its other live
  children are completed (`Kanban.Tasks.GoalStatus.follow_removal/1`, D524, D588),
  and restoring a child settles its goal again
  (`Kanban.Tasks.GoalStatus.follow_restore/1`, D588).
  """

  import Ecto.Query, warn: false

  alias Ecto.Multi
  alias Kanban.Push.GoalProgressQueue
  alias Kanban.Repo
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.ColumnLocks
  alias Kanban.Tasks.DeletedDependencies
  alias Kanban.Tasks.GoalStatus
  alias Kanban.Tasks.Positioning
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskTelemetry
  alias Kanban.Workspaces.Policy

  @doc """
  Archives a task by stamping `archived_at` and persisting optional
  archive metadata.

  When the task is a `:goal`, its non-archived child tasks are
  cascade-archived in the same transaction so the Archive view never
  shows orphaned children of an archived parent. Child attrs are
  derived from the parent's attrs:

    * `archive_reason`: inherits the parent's reason when it is
      `:completed | :wontdo | :deferred | :cancelled`; defaults to
      `:completed` when the parent has no reason or was archived as a
      `:duplicate` (children are not duplicates of whatever the parent
      was a duplicate of).
    * `archive_note`: inherits the parent's note only when the reason
      is one that requires it (`:wontdo | :deferred | :cancelled`).
    * `archived_by_id`: inherits the parent's value.
    * `duplicate_of_id`: never inherited.
    * `archived_at`: same timestamp as the parent's archive. It is the
      record of which tasks were archived with the goal, which
      `unarchive_task/1` restores, so it is always later than the
      `archived_at` of a child archived before on its own. A task that is
      already archived, as when two people archive it at once, keeps its first
      `archived_at`.

  ## Attrs

  When `attrs` is empty (the default), only `archived_at` is set — the
  task looks identical to the legacy archive flow. Callers that want to
  surface a reason on the Archive view pass any subset of:

    * `:archive_reason` — one of `:completed`, `:duplicate`, `:wontdo`,
      `:deferred`, `:cancelled`
    * `:archive_note` — required when `:archive_reason` is `:wontdo`,
      `:deferred`, or `:cancelled`
    * `:duplicate_of_id` — required when `:archive_reason` is `:duplicate`,
      forbidden otherwise
    * `:archived_by_id` — FK to the user performing the archive

  All validation runs through `Task.changeset/2`, so the conditional
  required-field rules introduced in W570 are enforced here. The
  PubSub `:task_updated` event is broadcast for the parent and for each
  cascade-archived child so open ArchiveLive / BoardLive sessions
  refresh.
  """
  def archive_task(%Task{} = task, attrs \\ %{}) do
    attrs_map = Map.new(attrs)

    Multi.new()
    |> Multi.run(:archived_at, fn _repo, _changes -> {:ok, archive_time(task)} end)
    |> Multi.update(:goal, &Task.archive_changeset(task, Map.merge(attrs_map, &1)))
    |> Multi.run(:children, &cascade_archive_children(&1, &2, attrs_map))
    |> Repo.transaction()
    |> handle_archive_result()
  end

  # The time the task already has, else now, or the second after the last child
  # archived on its own when that was in this same second: no such child may share
  # its goal's time.
  defp archive_time(task) do
    locked_archived_at(task) ||
      Enum.max([DateTime.utc_now(:second) | after_children(task)], DateTime)
  end

  defp after_children(%Task{type: :goal, id: id}) do
    from(t in Task,
      where: t.parent_id == ^id and not is_nil(t.archived_at),
      select: t.archived_at
    )
    |> Repo.all()
    |> Enum.map(&DateTime.add(&1, 1))
  end

  defp after_children(_task), do: []

  # As stored now, not as the caller read it, with the row held until the commit, so
  # that archiving or restoring a goal twice at once runs one after the other.
  defp locked_archived_at(%Task{id: id}),
    do: Task |> where(id: ^id) |> lock("FOR UPDATE") |> select([t], t.archived_at) |> Repo.one()

  defp handle_archive_result({:ok, %{goal: updated_task, children: children}}) do
    emit_archive_telemetry(updated_task)
    broadcast_change(updated_task)

    Enum.each(children, fn child ->
      emit_cascade_telemetry(child, updated_task.id)
      broadcast_change(child, goal_progress: false)
    end)

    GoalStatus.follow_removal(updated_task)

    {:ok, updated_task}
  end

  defp handle_archive_result({:error, _step, changeset, _changes}), do: {:error, changeset}

  # The goal's own broadcast already queues its progress, so its children's pass
  # `goal_progress: false`.
  defp broadcast_change(task, opts \\ []) do
    opts = [agent_event: :claimed_task_changed] ++ opts
    Broadcaster.broadcast_task_change(task, :task_updated, opts)
  end

  defp emit_archive_telemetry(task), do: TaskTelemetry.archived(task)

  defp emit_cascade_telemetry(child, goal_id),
    do: TaskTelemetry.archived(child, %{via: :goal_cascade, goal_id: goal_id})

  defp cascade_archive_children(_repo, %{goal: %Task{type: type}}, _parent_attrs)
       when type != :goal do
    {:ok, []}
  end

  defp cascade_archive_children(repo, changes, parent_attrs) do
    %{goal: %Task{id: goal_id}, archived_at: archived_at} = changes
    child_attrs = build_child_archive_attrs(parent_attrs, archived_at)

    children =
      from(t in Task,
        where: t.parent_id == ^goal_id and is_nil(t.archived_at)
      )
      |> repo.all()

    Enum.reduce_while(children, {:ok, []}, fn child, {:ok, acc} ->
      child
      |> Task.archive_changeset(child_attrs)
      |> repo.update()
      |> case do
        {:ok, archived} -> {:cont, {:ok, [archived | acc]}}
        {:error, changeset} -> {:halt, {:error, changeset}}
      end
    end)
  end

  @parent_reasons_that_inherit_to_children [:completed, :wontdo, :deferred, :cancelled]
  @parent_reasons_that_require_note [:wontdo, :deferred, :cancelled]

  defp build_child_archive_attrs(parent_attrs, archived_at) do
    parent_reason = Map.get(parent_attrs, :archive_reason)
    {child_reason, include_note?} = child_reason_for(parent_reason)

    %{archived_at: archived_at, archive_reason: child_reason}
    |> maybe_put(:archived_by_id, Map.get(parent_attrs, :archived_by_id))
    |> maybe_put_note(include_note?, Map.get(parent_attrs, :archive_note))
  end

  defp child_reason_for(reason) when reason in @parent_reasons_that_inherit_to_children do
    {reason, reason in @parent_reasons_that_require_note}
  end

  # nil, :duplicate, or any unexpected value → children are :completed,
  # not duplicates of whatever the parent was a duplicate of.
  defp child_reason_for(_), do: {:completed, false}

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp maybe_put_note(map, false, _note), do: map
  defp maybe_put_note(map, true, nil), do: map
  defp maybe_put_note(map, true, note), do: Map.put(map, :archive_note, note)

  @doc """
  Unarchives a task by clearing `archived_at` and every archive-metadata
  field so the restored task looks fully alive again.

  Per W572 pitfall #3, leaving `archive_reason` set on a restored task
  would surface it on the Archive view's per-reason filter — not what
  the user expects after pressing "Restore".

  An assignee who no longer has write access to the board (removed from it,
  or lowered to read-only, since the task was archived) is cleared, so the
  restored task is open to be claimed or reassigned. A dependency that is no
  longer on the board is dropped, so the task does not wait for it for ever
  (`Kanban.Tasks.DeletedDependencies`, D586).

  Restoring a `:goal` restores the tasks archived with it in the same
  transaction, each by the same rules, so a failure restores nothing. Those are
  its children whose `archived_at` is the goal's own, as stored now (see
  `archive_task/2`). A child archived on its own, before the goal, stays
  archived.

  Broadcasts the PubSub `:task_updated` event for the task and for each child
  restored with it, so open archive pages drop the rows from their list.
  """
  def unarchive_task(%Task{} = task) do
    with {:ok, [updated_task | children]} <- restore_together(task) do
      TaskTelemetry.unarchived(updated_task)
      broadcast_change(updated_task)

      Enum.each(children, fn child ->
        TaskTelemetry.unarchived(child)
        broadcast_change(child, goal_progress: false)
      end)

      GoalStatus.follow_restore(updated_task)

      {:ok, updated_task}
    end
  end

  # Locks the columns of every task it may restore, then the rows: waiting for a
  # column while holding a row could deadlock against a board move
  # (`Kanban.Tasks.AfterGoalLock`).
  defp restore_together(task) do
    Repo.transaction(fn ->
      columns = Task |> where(parent_id: ^task.id) |> select([t], t.column_id) |> Repo.all()
      ColumnLocks.lock([task.column_id | columns])
      goal = %{task | archived_at: locked_archived_at(task)}
      children = goal |> archived_with() |> lock("FOR UPDATE") |> Repo.all()

      Enum.map([task | children], &clear_archive_with_fresh_position/1)
    end)
  end

  # The children archived with `goal`, in the order they had on the board.
  defp archived_with(%Task{type: :goal, id: id, archived_at: %DateTime{} = archived_at}) do
    from(t in Task,
      where: t.parent_id == ^id and t.archived_at == ^archived_at,
      order_by: [t.column_id, t.position, t.id]
    )
  end

  defp archived_with(_task), do: from(t in Task, where: false)

  @cleared %{
    archived_at: nil,
    archive_reason: nil,
    archive_note: nil,
    archived_by_id: nil,
    duplicate_of_id: nil
  }

  # Clears the archive fields AND assigns a fresh live position. The
  # (column_id, position) unique index is partial on archived_at, so an archived
  # task can share a position value with a live one; clearing archived_at without
  # re-positioning would violate the live constraint. get_next_position_locked
  # takes a transactional advisory lock, so this runs in the transaction of
  # restore_together/1, which it rolls back on a refused update.
  defp clear_archive_with_fresh_position(task) do
    column = Kanban.Columns.get_column!(task.column_id)
    next_position = Positioning.get_next_position_locked(column)

    changeset =
      task
      |> Task.archive_changeset(@cleared)
      |> Ecto.Changeset.put_change(:position, next_position)
      |> drop_assignee_without_write_access(task, column)
      |> DeletedDependencies.drop_missing()

    case Repo.update(changeset) do
      {:ok, updated_task} -> updated_task
      {:error, changeset} -> Repo.rollback(changeset)
    end
  end

  # Removing someone from a board, or lowering them to read-only, unassigns
  # them from its open tasks but leaves archived ones alone. A task restored
  # after that would come back assigned to someone who can no longer work it,
  # and Tasks.get_next_task would never offer it to anyone else, so an
  # assignee without write access to the board, read from the database, is
  # cleared here.
  defp drop_assignee_without_write_access(changeset, %Task{assigned_to_id: nil}, _column),
    do: changeset

  defp drop_assignee_without_write_access(changeset, %Task{assigned_to_id: user_id}, column) do
    if Policy.effective_board_access(column.board_id, user_id) in [:owner, :modify],
      do: changeset,
      else: Ecto.Changeset.put_change(changeset, :assigned_to_id, nil)
  end

  @doc """
  Archives every completed, non-archived task on the given board whose
  `completed_at` is strictly older than the cutoff (default 30 days).

  Uses a single `Repo.update_all` to avoid N+1 writes when the Done
  column contains many tasks. Returns `{:ok, count}` where `count` is
  the number of tasks archived.

  Emits a `[:kanban, :task, :bulk_archived]` telemetry event with
  `%{count: count}` measurements and `%{board_id: board_id}` metadata.

  Scoped strictly to the supplied board — completed tasks on other
  boards are never touched. Tasks whose `completed_at` is `nil` are
  also skipped (their age is unknown), as are tasks already archived
  or whose `status` is not `:completed`.

  When it archives at least one task, `{Kanban.Tasks, :tasks_bulk_archived,
  board_id}` is broadcast on the board's `"board:<id>"` topic so other open
  board, goal and archive views reload. It goes to every subscriber but the
  calling process, which already has the result.
  """
  def bulk_archive_completed_tasks_older_than(board_id, cutoff_days \\ 30)
      when is_integer(cutoff_days) and cutoff_days >= 0 do
    archived_at = DateTime.utc_now() |> DateTime.truncate(:second)
    cutoff = DateTime.add(archived_at, -cutoff_days * 86_400, :second)

    {count, tasks} =
      from(t in Task,
        join: c in assoc(t, :column),
        where: c.board_id == ^board_id,
        where: t.status == :completed,
        where: not is_nil(t.completed_at),
        where: t.completed_at < ^cutoff,
        where: is_nil(t.archived_at),
        select: struct(t, [:id, :type, :parent_id])
      )
      |> Repo.update_all(
        set: [
          archived_at: archived_at,
          archive_reason: :completed,
          # An archived task keeps no diff (W2987).
          changed_files: [],
          updated_at: archived_at
        ]
      )

    emit_bulk_archive_telemetry(count, board_id)
    broadcast_bulk_archive(count, board_id)
    # A completed task outside Done is in the count of its column until it goes.
    GoalProgressQueue.tasks_changed(tasks)

    {:ok, count}
  end

  defp broadcast_bulk_archive(0, _board_id), do: :ok

  defp broadcast_bulk_archive(_count, board_id) do
    Phoenix.PubSub.broadcast_from(
      Kanban.PubSub,
      self(),
      "board:#{board_id}",
      {Kanban.Tasks, :tasks_bulk_archived, board_id}
    )
  end

  defp emit_bulk_archive_telemetry(count, board_id) do
    Kanban.Telemetry.emit([:kanban, :task, :bulk_archived], %{count: count}, %{
      board_id: board_id
    })
  end
end
