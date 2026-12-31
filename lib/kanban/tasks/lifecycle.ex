defmodule Kanban.Tasks.Lifecycle do
  @moduledoc """
  Task lifecycle operations: update, including the goal-to-children
  assignment cascade. Archiving lives in `Kanban.Tasks.Archiving`, and
  deleting in `Kanban.Tasks.Deletion`.
  """

  import Ecto.Query, warn: false

  alias Ecto.Multi
  alias Kanban.AgentActivity.UserWait
  alias Kanban.ChangesetText
  alias Kanban.LegalHolds.Actor
  alias Kanban.Notifications.Events
  alias Kanban.Organizations.CodeDiffPolicy
  alias Kanban.Repo
  alias Kanban.Tasks.Assignees
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.ChangedFilesRetention
  alias Kanban.Tasks.CompletionTime
  alias Kanban.Tasks.DbErrors
  alias Kanban.Tasks.Dependencies
  alias Kanban.Tasks.Goals
  alias Kanban.Tasks.GoalStatus
  alias Kanban.Tasks.History
  alias Kanban.Tasks.Reopening
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskHistory
  alias Kanban.Tasks.TaskTelemetry

  @doc """
  Updates a task.

  When the task is a goal AND the changeset includes `:assigned_to_id`, this
  function ALSO cascades the new assignment to every non-completed child task
  whose `assigned_to_id` differs from the new value. The cascade is atomic:
  goal update, child updates, and assignment_history rows all commit together
  in a single transaction. If any step fails, none persist.

  When the assignee changes, the new assignee is notified once after the
  write commits (`Kanban.Notifications.Events.task_assigned/2`) — once for a
  goal, never per cascaded child. `opts`:

    * `:actor` — the user making the change; assigning a task to yourself
      notifies nobody. Omitted, the change is treated as a system change and
      the assignee is notified. On a board under a legal hold, it is also
      recorded as who made any revision the write keeps
      (`Kanban.LegalHolds.Actor`); omitted, that is recorded as unknown.
    * `:telemetry` — `false` skips the `[:kanban, :task, :updated]` event.
      Only for internal bookkeeping writes that are not an edit, such as the
      position shifts after a delete. Defaults to `true`.
    * `:webhook` — `false` skips the task's webhook event (the board
      broadcast still happens). Same use as `:telemetry`. Defaults to `true`.
      A save that changed nothing never emits one.
    * `:goal_progress` — `false` queues no progress for the devices that follow
      its goal (`Kanban.Push.GoalProgressQueue`). Same use as `:telemetry`.
      Defaults to `true`.

  A saved change emits `[:kanban, :task, :updated]` with `source: :ui` once
  the write has committed (once for a goal, never per cascaded child).

  A new status sets or clears the completion time (`Kanban.Tasks.CompletionTime`),
  and the parent goal follows it (`Kanban.Tasks.GoalStatus`). One that reopens a
  completed task also clears its completion and review (`Kanban.Tasks.Reopening`).
  The parent goal is the stored one, also when `task` was read before it moved to
  another goal.

  Changing the assignee to a disabled account returns an error changeset on
  `:assigned_to_id` and writes nothing (`Kanban.Tasks.Assignees`). Keeping an
  assignee who was disabled later, or clearing the assignee, still saves.
  """
  def update_task(%Task{} = task, attrs, opts \\ []) do
    changeset = edit_changeset(task, attrs)
    assignment_changed? = Map.has_key?(changeset.changes, :assigned_to_id)

    result =
      if assignment_changed? and task.type == :goal do
        update_goal_with_cascade(task, changeset, Keyword.get(opts, :actor))
      else
        update_without_cascade(
          changeset,
          Keyword.take(opts, [:webhook, :goal_progress, :actor])
        )
      end

    result
    |> notify_assignment(assignment_changed?, opts)
    |> emit_updated(changeset, opts)
  end

  defp edit_changeset(task, attrs) do
    task
    |> CompletionTime.changeset(attrs)
    |> Assignees.validate_enabled_assignee()
    |> ChangedFilesRetention.on_move_to_done()
    |> UserWait.clear_on_edit()
    |> Reopening.on_update()
    |> validate_dependencies()
  end

  defp validate_dependencies(changeset) do
    changeset
    |> Dependencies.validate_dependencies_exist()
    |> Dependencies.validate_circular_dependencies()
  end

  defp emit_updated(result, changeset, opts) do
    if Keyword.get(opts, :telemetry, true),
      do: TaskTelemetry.updated(result, changeset, :ui, Keyword.get(opts, :actor)),
      else: result
  end

  defp notify_assignment({:ok, updated} = result, true, opts) do
    Events.task_assigned(updated, Keyword.get(opts, :actor))
    result
  end

  defp notify_assignment(result, _assignment_changed?, _opts), do: result

  @doc """
  API-safe update path for PATCH /api/tasks/:id.

  Uses `Task.api_update_changeset/2` which enforces a strict allow-list,
  blocking mass-assignment of workflow/audit fields (status, assigned_to_id,
  claimed_at, completed_*, reviewed_*, identifier, parent_id, time_spent_minutes,
  archived_at, …). Workflow endpoints (claim/complete/mark_reviewed) set those
  fields via their own internal paths that bypass this changeset.

  The cascade branch from `update_task/2` is unreachable here because
  `:assigned_to_id` is not in the allow-list — API callers cannot trigger a
  goal-to-children assignment cascade.

  `opts` takes `:actor`, the token's user, which the legal-hold revision
  trigger records as `changed_by_id`.
  """
  def api_update_task(%Task{} = task, attrs, opts \\ []) do
    changeset = task |> Task.api_update_changeset(attrs) |> validate_dependencies()

    changeset
    |> update_without_cascade(Keyword.take(opts, [:actor]))
    |> TaskTelemetry.updated(changeset, :api, nil)
  end

  @doc """
  Persists the per-file diff snapshot on a task without firing any side
  effects (no PubSub broadcast, no history rows, no preload chain). Used by
  `PUT /api/tasks/:id/changed_files`, where the agent uploads a diff
  snapshot independently of the completion request.

  Callers must pre-validate the list with
  `Kanban.Tasks.CompletionValidation.validate_changed_files/1`. Accepts a
  list only; `[]` is a legitimate explicit-clear value. `nil` is rejected
  at the function-clause level to prevent silent NULL writes. A NUL byte or
  invalid UTF-8 anywhere in an entry, which the `jsonb` column cannot hold, is
  refused as a changeset error on `:changed_files` (D383).

  The diff is stored only when the stored task has `needs_review: true`
  (W2985). A diff exists to support a human review, and some companies will
  not let code leave the company, so a task no human will review never has its
  diff persisted. For such a task the list is still validated — a malformed
  entry is the same `{:error, changeset}` either way, so the result never
  depends on review status — and then dropped: `{:discarded, task}` returns the
  task as loaded, without the uploaded list and with `needs_review: false`
  (the row did not need review when the write ran), and nothing is written.
  `[]` on a no-review task is therefore a no-op `{:discarded, task}`. The
  decision is never a client-sent value, and never the struct the caller
  loaded: the write is one `UPDATE ... WHERE needs_review = true`, so the flag
  is read when the row is written, and a change to it committed after the
  caller loaded the task still decides.

  An approved task (`review_status: :approved`) stores no diff either
  (W2986): the approval clears the diff, and a late or retried upload arriving
  afterwards is discarded the same way, so a Done task never gets a diff back.
  An upload to a task in a Done-stage column or to an archived task is
  discarded too (W2987): no review follows either, however the task got there.
  A task with changes requested or rejected still stores an upload, because
  the plugin uploads the resubmission's diff before the completion that resets
  the review; last-write-wins then replaces anything stored in between. A
  discarded task carries the row's stored `needs_review`, `review_status`
  and `changed_files`, so a diff cleared after the caller loaded the task is
  never returned.

  An upload to a board whose Organization's security policy refuses code
  diffs (`refuse_code_diffs`, W2991) is discarded too, even for a task that
  needs review (`Kanban.Organizations.CodeDiffPolicy`). A board with no
  Organization keeps the rules above.
  """
  @spec update_changed_files(Task.t(), list()) ::
          {:ok, Task.t()} | {:discarded, Task.t()} | {:error, Ecto.Changeset.t()}
  def update_changed_files(%Task{} = task, changed_files)
      when is_list(changed_files) do
    changeset =
      task
      |> Ecto.Changeset.change(changed_files: changed_files)
      |> ChangesetText.validate_storable([:changed_files])

    with {:ok, _applied} <- Ecto.Changeset.apply_action(changeset, :update) do
      store_if_needs_review(task, changed_files)
    end
  end

  # The stored flag is read by the UPDATE itself rather than from `task`, so a
  # needs_review change committed between the caller's load and this write
  # decides (W2985). An approved task keeps no diff either, so a late or
  # retried upload after the approval is discarded (W2986), and so is one
  # arriving after the task reached a Done column or was archived (W2987),
  # since no review can follow either, or one to a board whose Organization
  # refuses code diffs (W2991), under that Organization's row lock so turning
  # the policy on cannot miss it (Kanban.Organizations.CodeDiffPolicy). A
  # changes-requested task still stores: the plugin uploads the resubmission's diff in the
  # after_doing hook, before the completion resets the review. A discard
  # returns the task with the row's stored diff, never the uploaded list,
  # which would carry the diff back to the caller.
  defp store_if_needs_review(%Task{id: id} = task, changed_files) do
    now = NaiveDateTime.truncate(NaiveDateTime.utc_now(), :second)

    done_column_ids = ChangedFilesRetention.done_column_ids(id)

    {:ok, stored} =
      Repo.transact(fn ->
        CodeDiffPolicy.lock_organization_for_upload(id)

        {count, _} =
          from(t in Task,
            where: t.id == ^id and t.needs_review == true,
            where: is_nil(t.review_status) or t.review_status != :approved,
            where: is_nil(t.archived_at),
            where: t.column_id not in ^done_column_ids,
            where: t.column_id not in subquery(CodeDiffPolicy.refusing_column_ids_query())
          )
          |> Repo.update_all(set: [changed_files: changed_files, updated_at: now])

        {:ok, count}
      end)

    case stored do
      1 -> {:ok, %{task | changed_files: changed_files, needs_review: true, updated_at: now}}
      0 -> {:discarded, with_stored_review_state(task)}
    end
  end

  # A discard can come from any guard, so the returned task carries the
  # row's own needs_review, review_status and changed_files rather than a
  # guessed value: a diff cleared since the caller loaded the task (turning
  # refuse_code_diffs on, W2991) is never echoed back. A row gone since the
  # caller loaded it keeps the struct as loaded, without its diff.
  defp with_stored_review_state(%Task{id: id} = task) do
    from(t in Task,
      where: t.id == ^id,
      select: {t.needs_review, t.review_status, t.changed_files}
    )
    |> Repo.one()
    |> case do
      {needs_review, review_status, changed_files} ->
        %{
          task
          | needs_review: needs_review,
            review_status: review_status,
            changed_files: changed_files
        }

      nil ->
        %{task | changed_files: []}
    end
  end

  # Existing single-task update path. Preserves the original side-effect
  # ordering (priority/assignment/dependencies/status histories, then broadcast).
  defp update_without_cascade(changeset, opts) do
    {actor, broadcast_opts} = Keyword.pop(opts, :actor)
    %{data: task} = changeset = GoalStatus.with_stored_goal(changeset)

    # Wrap only the DB write: a 22001 on a bounded column without a per-field
    # validator becomes {:error, value_too_long_changeset} (a clean 422) rather
    # than a raised Postgrex.Error / HTTP 500. The success-path side effects run
    # outside the rescue so a history/broadcast error is never mis-attributed.
    # The write runs in its own transaction so the actor setting reaches the
    # legal-hold revision trigger and ends with it.
    write = fn ->
      Repo.transact(fn ->
        :ok = Actor.put(actor)
        Repo.update(changeset)
      end)
    end

    case DbErrors.translate_value_too_long(write, &{:error, &1}) do
      {:ok, updated_task} ->
        updated_task = fire_update_side_effects(task, updated_task, changeset)
        Broadcaster.broadcast_task_update(updated_task, changeset, broadcast_opts)

        {:ok, updated_task}

      error ->
        error
    end
  end

  defp fire_update_side_effects(task, updated_task, changeset) do
    if Map.has_key?(changeset.changes, :priority) do
      History.create_priority_change_history(
        task.priority,
        updated_task.priority,
        updated_task.id
      )
    end

    if Map.has_key?(changeset.changes, :assigned_to_id) do
      History.create_assignment_history(
        task.assigned_to_id,
        updated_task.assigned_to_id,
        updated_task.id
      )
    end

    updated_task = settle_blocked_status(updated_task, changeset)

    if Map.has_key?(changeset.changes, :parent_id) do
      recalculate_moved_task_parent_goals(task, updated_task)
    end

    if Map.has_key?(changeset.changes, :status), do: GoalStatus.follow_child(updated_task)

    if Map.has_key?(changeset.changes, :status) && updated_task.status == :completed do
      updated_task = Repo.preload(updated_task, :column)

      Dependencies.unblock_after_move(updated_task, updated_task.column.board_id)

      updated_task
    else
      updated_task
    end
  end

  # The callers broadcast and answer with the task this returns, so they show the
  # status the row now holds.
  defp settle_blocked_status(task, %{changes: %{dependencies: _deps}} = changeset),
    do: Dependencies.settle_after_edit(task, changeset)

  defp settle_blocked_status(task, _changeset), do: task

  # Recalculates the affected parent goals' column positions after a task's
  # `:parent_id` changes via the edit form (added to a goal, removed from a
  # goal, or moved between goals). Mirrors the D166 create-path recalc in
  # creation.ex so a Done goal that gains a non-Done child is pulled back onto
  # the board, and the goal a task left is advanced.
  #
  # Goes through `Goals.update_parent_goal_position_locked/2`, the locked entry
  # point creation.ex and agent_workflow.ex use too, so each goal is re-placed
  # while holding the locks of every column it writes to (D373). It no-ops for
  # a task whose parent is nil or not a goal, so no parent_id guard is needed.
  #
  # `updated_task` carries the NEW parent_id; `task` is the pre-update struct,
  # so its parent_id is still the OLD value — recalculating both covers moves
  # between goals and removals. Each goal takes its own locked pass. The goal a
  # task left may be finished by that, or in its place when it already lies in Done,
  # which unblocks what waits for it (D585); so may one that a completed task joined.
  defp recalculate_moved_task_parent_goals(task, updated_task) do
    Goals.update_parent_goal_position_locked(updated_task)
    Goals.update_parent_goal_position_locked(task)
    GoalStatus.finish_without_open_work(task.parent_id)
    Dependencies.unblock_completed_goal(updated_task.parent_id)
    Dependencies.unblock_completed_goal(task.parent_id)
  end

  # Atomic goal-with-cascade update path. Runs:
  #   1. Update the goal (Multi.update :goal)
  #   2. Insert the goal's own assignment_history row
  #   3. For each eligible child (non-completed, assigned_to_id != new):
  #        - Multi.update {:child, child.id} with the new assigned_to_id
  #        - Multi.insert {:child_history, child.id} for the child's history row
  # If any step fails, the whole transaction rolls back and the function
  # returns {:error, changeset}. After commit, the function broadcasts
  # task_update events for the goal AND each cascaded child.
  defp update_goal_with_cascade(goal, changeset, actor) do
    new_assigned_to_id = Ecto.Changeset.get_change(changeset, :assigned_to_id)
    children = fetch_eligible_children(goal.id, new_assigned_to_id)

    multi = build_cascade_multi(goal, changeset, new_assigned_to_id, children, actor)

    case Repo.transaction(multi) do
      {:ok, %{goal: saved_goal} = changes} ->
        updated_goal = settle_blocked_status(saved_goal, changeset)
        fire_concurrent_goal_side_effects(goal, updated_goal, changeset)

        Broadcaster.broadcast_task_update(updated_goal, changeset)

        Enum.each(children, fn child ->
          updated_child = Map.fetch!(changes, {:child, child.id})

          # Only its assignee changed, which no count of the goal depends on.
          Broadcaster.broadcast_task_change(updated_child, :task_updated,
            agent_event: :claimed_task_changed,
            goal_progress: false
          )
        end)

        {:ok, updated_goal}

      {:error, _step, failed_changeset, _changes_so_far} ->
        {:error, failed_changeset}
    end
  end

  # Names the actor to the legal-hold revision triggers for the rest of the
  # cascade's transaction.
  defp actor_multi(actor) do
    Multi.new()
    |> Multi.run(:actor, fn _repo, _changes -> {:ok, Actor.put(actor)} end)
  end

  defp build_cascade_multi(goal, changeset, new_assigned_to_id, children, actor) do
    multi =
      actor
      |> actor_multi()
      |> Multi.update(:goal, changeset)
      |> Multi.insert(
        :goal_history,
        build_assignment_history(goal.id, goal.assigned_to_id, new_assigned_to_id)
      )

    Enum.reduce(children, multi, fn child, acc ->
      acc
      |> Multi.update(
        {:child, child.id},
        Task.changeset(child, %{assigned_to_id: new_assigned_to_id})
      )
      |> Multi.insert(
        {:child_history, child.id},
        build_assignment_history(child.id, child.assigned_to_id, new_assigned_to_id)
      )
    end)
  end

  # Side effects for fields that may change in the same save as the assignment.
  # The goal's own assignment_history is already inserted by the Multi (as
  # :goal_history), so it is intentionally excluded here.
  defp fire_concurrent_goal_side_effects(goal, updated_goal, changeset) do
    if Map.has_key?(changeset.changes, :priority) do
      History.create_priority_change_history(
        goal.priority,
        updated_goal.priority,
        updated_goal.id
      )
    end

    if Map.has_key?(changeset.changes, :status) and updated_goal.status == :completed do
      preloaded = Repo.preload(updated_goal, :column)
      Dependencies.unblock_dependent_tasks(preloaded.identifier, preloaded.column.board_id)
    end
  end

  defp build_assignment_history(task_id, from_user_id, to_user_id) do
    TaskHistory.changeset(%TaskHistory{}, %{
      task_id: task_id,
      type: :assignment,
      from_user_id: from_user_id,
      to_user_id: to_user_id
    })
  end

  defp fetch_eligible_children(goal_id, new_assigned_to_id) do
    eligible_children_query(goal_id, new_assigned_to_id) |> Repo.all()
  end

  # Eligible children for the cascade: non-completed children of the goal
  # whose current assigned_to_id is not already equal to the new value.
  # Two clauses because the SQL predicate differs depending on whether the new
  # assignment is nil (unassign cascade) or a concrete user id.
  defp eligible_children_query(goal_id, nil) do
    from(t in Task,
      where: t.parent_id == ^goal_id,
      where: t.status != :completed,
      where: not is_nil(t.assigned_to_id)
    )
  end

  defp eligible_children_query(goal_id, new_assigned_to_id) do
    from(t in Task,
      where: t.parent_id == ^goal_id,
      where: t.status != :completed,
      where: t.assigned_to_id != ^new_assigned_to_id or is_nil(t.assigned_to_id)
    )
  end

  @doc """
  Returns the number of children that would be re-assigned if a cascade ran
  right now — non-completed children of `goal` whose `assigned_to_id` differs
  from `new_assigned_to_id`.

  Returns 0 when `goal.type` is not `:goal`. Used by UI components that need
  to surface a "N child tasks were also updated" affordance after the cascade.
  """
  def count_cascade_affected_children(%Task{type: :goal, id: id}, new_assigned_to_id) do
    eligible_children_query(id, new_assigned_to_id) |> Repo.aggregate(:count)
  end

  def count_cascade_affected_children(_task, _new_assigned_to_id), do: 0
end
