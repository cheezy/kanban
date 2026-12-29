defmodule Kanban.Tasks.Goals do
  @moduledoc """
  Goal hierarchy, promotion, parent tracking, and tree queries.

  The app's cross-board Goals list and Goal screen (W2762) are
  `list_goals_for_app/2`, `get_goal_detail_for_app/3` and
  `parse_goal_filter/1`, implemented in `Kanban.Tasks.AppGoals`; the app's
  Target screen (W2763) reads its goal rows through `goal_rows_for_app/1`.
  """

  import Ecto.Query, warn: false

  alias Kanban.Columns
  alias Kanban.Columns.Column
  alias Kanban.Notifications.Events
  alias Kanban.Repo
  alias Kanban.Tasks.AfterGoalAttempt
  alias Kanban.Tasks.AfterGoalLock
  alias Kanban.Tasks.AppGoals
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.Dependencies
  alias Kanban.Tasks.GoalPlacement
  alias Kanban.Tasks.GoalTargetColumn
  alias Kanban.Tasks.GoalTelemetry
  alias Kanban.Tasks.History
  alias Kanban.Tasks.LockedGoalPlacement
  alias Kanban.Tasks.Positioning
  alias Kanban.Tasks.Queries
  alias Kanban.Tasks.Task

  @doc """
  Gets a task with hierarchical tree structure, scoped to a board.

  Returns a map with the task, children, and counts. Returns `nil` if the
  task does not exist on the supplied board — closes the cross-board IDOR
  that the previous 1-arity variant left open (W397).
  """
  def get_task_tree(task_id, board_id) when is_integer(task_id) and is_integer(board_id) do
    case Queries.get_task_for_board(task_id, board_id) do
      nil ->
        nil

      task ->
        task =
          Repo.preload(task, [
            :column,
            :assigned_to,
            :created_by,
            :completed_by,
            :reviewed_by,
            :labels
          ])

        children =
          if task.type == :goal,
            do: fetch_scoped_children(task_id, board_id, preload: true),
            else: []

        build_task_tree_result(task, children)
    end
  end

  defp fetch_scoped_children(parent_task_id, board_id, opts) do
    preload? = Keyword.get(opts, :preload, false)
    include_archived? = Keyword.get(opts, :include_archived, false)

    base =
      from(t in Task,
        join: c in assoc(t, :column),
        where: t.parent_id == ^parent_task_id and c.board_id == ^board_id,
        order_by: [asc: t.position]
      )
      |> exclude_archived_unless(include_archived?)

    if preload? do
      base
      |> preload([:column, :assigned_to, :created_by, :completed_by, :reviewed_by, :labels])
      |> Repo.all()
    else
      Repo.all(base)
    end
  end

  # Board/flow views exclude archived children (the default); only the target
  # progress path opts in to archived children so it can credit archived-
  # completed work. See D124.
  defp exclude_archived_unless(query, true), do: query

  defp exclude_archived_unless(query, false),
    do: from(t in query, where: is_nil(t.archived_at))

  defp build_task_tree_result(task, children) do
    total_count = 1 + length(children)

    completed_count =
      if(task.status == :completed, do: 1, else: 0) +
        Enum.count(children, &(&1.status == :completed))

    blocked_count =
      if(task.status == :blocked, do: 1, else: 0) +
        Enum.count(children, &(&1.status == :blocked))

    %{
      task: task,
      children: children,
      counts: %{
        total: total_count,
        completed: completed_count,
        blocked: blocked_count
      }
    }
  end

  @doc """
  Gets all child tasks for a given parent task (goal), scoped to a board.

  Returns `[]` for children on other boards — closes the cross-board IDOR that
  the previous 1-arity variant left open (W397).
  """
  def get_task_children(parent_task_id, board_id) do
    fetch_scoped_children(parent_task_id, board_id, preload: false)
  end

  @doc """
  Like `get_task_children/2` but INCLUDES archived children, board-scoped.

  Used only by the target progress path (`Kanban.Targets`), which must credit
  archived-but-completed work toward a goal's completion instead of silently
  dropping it. Board columns and flow views keep using `get_task_children/2`
  (archived excluded), so this does not resurface archived tasks there. See D124.
  """
  def get_task_children_including_archived(parent_task_id, board_id) do
    fetch_scoped_children(parent_task_id, board_id, preload: false, include_archived: true)
  end

  @doc """
  Batched form of `get_task_children_including_archived/2`.

  Given a list of `{goal_id, board_id}` pairs (typically a delivery target's
  member goals, each with its own board), returns a map of
  `goal_id => [child Task]` (archived children included, per D124), fetching all
  children with **one query per distinct board** instead of one per goal. Each
  child is board-scoped to its goal's board exactly as the per-goal variant, so
  the W397 cross-board IDOR closure is preserved. A goal with no children is
  simply absent from the map — callers use `Map.get(map, goal_id, [])`.

  This bounds the per-goal N+1 the target rollup (`Kanban.Targets.DeliveryRollup`)
  used to fire on every /agents refresh (D125): query count is now O(boards),
  not O(goals).
  """
  def get_children_including_archived_by_parent(goal_board_pairs) do
    goal_board_pairs
    |> Enum.group_by(fn {_goal_id, board_id} -> board_id end, fn {goal_id, _board_id} ->
      goal_id
    end)
    |> Enum.flat_map(fn {board_id, goal_ids} ->
      from(t in Task,
        join: c in assoc(t, :column),
        where: t.parent_id in ^goal_ids and c.board_id == ^board_id,
        order_by: [asc: t.position]
      )
      |> Repo.all()
    end)
    |> Enum.group_by(& &1.parent_id)
  end

  @doc """
  Moves a goal and all of its children that are in the Backlog column to the Ready column.

  Both columns are found as `Kanban.Columns.get_column_by_name/2` finds them
  (case and surrounding whitespace ignored); a board missing either answers
  `{:error, :column_not_found}`.
  """
  def promote_goal_to_ready(%Task{type: :goal} = goal, board_id) do
    with {:ok, backlog_column} <- find_column_by_name(board_id, "Backlog"),
         {:ok, ready_column} <- find_column_by_name(board_id, "Ready") do
      goal
      |> collect_backlog_tasks(backlog_column)
      |> execute_promotion(ready_column)
      |> GoalTelemetry.promoted_to_ready(goal, board_id)
    end
  end

  def promote_goal_to_ready(%Task{}, _board_id), do: {:error, :not_a_goal}

  @doc """
  Returns the goal awaiting its `after_goal` for a completing task on `board_id`,
  or `nil` when no after_goal is armed. Read-only — performs no state transition.

  An after_goal is "armed" when the relevant goal's `after_goal_status` is
  `:pending`: its last child has completed and the agent-run `## after_goal`
  section is awaited (the `/after_goal` PATCH or the grace worker later flips it
  to `:succeeded`, after which this returns `nil`). Accepts either the completing
  child task — resolving its parent goal — or a goal task directly. The `board_id`
  scopes the derived-parent lookup exactly like the sibling `get_task_tree/2`, so
  a goal on another board can never be surfaced.

  Backs `GET /api/tasks/:id/after_goal_status` so the Stride hook can decide
  whether to run `## after_goal` without parsing the large, truncatable
  `/complete` response.
  """
  def after_goal_armed_goal(%Task{type: :goal, after_goal_status: :pending} = goal, _board_id),
    do: goal

  def after_goal_armed_goal(%Task{parent_id: parent_id}, board_id) when is_integer(parent_id) do
    case Queries.get_task_for_board(parent_id, board_id) do
      %Task{type: :goal, after_goal_status: :pending} = goal -> goal
      _ -> nil
    end
  end

  def after_goal_armed_goal(%Task{}, _board_id), do: nil

  @doc """
  Marks a goal's after_goal lifecycle as `:succeeded` and promotes the
  goal to its Done column. Called by `PATCH /api/tasks/:goal_id/after_goal`
  when the agent reports `exit_code: 0`, also after an earlier attempt
  failed. `promote_after_grace_window/2` is the grace worker's way in.

  A goal that gained open work while it waited (a child added, or one
  moved out of Done) records the success but stays where it is, and moves
  to Done when that work is finished.

  Idempotent — calling against an already-`:succeeded` goal is a no-op
  with `{:ok, goal}` so duplicate reports and report-after-Done
  scenarios both succeed cleanly per W493's acceptance criteria.

  The attempt's output is redacted and cut before it is stored
  (`Kanban.Tasks.AfterGoalAttempt.clean/1`).
  """
  def mark_after_goal_succeeded_and_promote(%Task{type: :goal} = goal, attempt) do
    attempt = AfterGoalAttempt.clean(attempt)

    fn ->
      AfterGoalLock.lock_columns(goal.id)
      goal.id |> AfterGoalLock.lock_goal!() |> store_after_goal_success(attempt)
    end
    |> Repo.transaction()
    |> announce_after_goal_success(attempt)
  end

  @doc """
  Promotes goal `goal_id` as `mark_after_goal_succeeded_and_promote/2` does,
  with the grace worker's synthetic `attempt`, but only when no agent has
  reported (D519).

  Decided on the goal as it stands under its row lock, so a report that
  arrives while the worker runs is never overwritten. Otherwise nothing is
  written and the answer is `{:skipped, reason}`: the goal is gone
  (`:not_found`), waits for no report (`:not_waiting`), has already succeeded
  (`:already_succeeded`), or its last attempt failed (`:attempt_failed`, by
  `Kanban.Tasks.AfterGoalAttempt.failed?/1`) and it waits for a success
  or for a person to close it.
  """
  def promote_after_grace_window(goal_id, attempt),
    do: promote_unless(goal_id, attempt, &grace_skip_reason/1)

  @doc """
  Promotes goal `goal_id` with `attempt`, unless `skip_reason` gives a reason
  not to. It is called with the goal as it stands under its row lock, or `nil`
  when it is gone, in the transaction that then writes. A reason writes nothing
  and is answered as `{:skipped, reason}`. The caller owns that decision and any
  authorization: a person goes through `Kanban.Tasks.FailedGoalFinish`.
  """
  def promote_unless(goal_id, attempt, skip_reason) when is_function(skip_reason, 1) do
    fn ->
      AfterGoalLock.lock_columns(goal_id)
      goal = AfterGoalLock.lock_goal(goal_id)

      case skip_reason.(goal) do
        nil -> store_after_goal_success(goal, attempt)
        reason -> {:skipped, reason}
      end
    end
    |> Repo.transaction()
    |> announce_after_goal_success(attempt)
  end

  defp grace_skip_reason(nil), do: :not_found
  defp grace_skip_reason(%Task{after_goal_status: nil}), do: :not_waiting
  defp grace_skip_reason(%Task{after_goal_status: :succeeded}), do: :already_succeeded

  defp grace_skip_reason(%Task{after_goal_status: :pending} = goal),
    do: if(AfterGoalAttempt.failed?(goal), do: :attempt_failed)

  # Idempotent: a goal that already succeeded only gets the attempt in its
  # audit log. It is not promoted again.
  defp store_after_goal_success(%Task{after_goal_status: :succeeded} = goal, attempt),
    do: {:idempotent, append_after_goal_attempt(goal, attempt)}

  defp store_after_goal_success(goal, attempt),
    do: {:promoted, flip_to_succeeded_and_promote(goal, attempt)}

  # Runs post-commit, so subscribed LiveViews (the board) that re-query on
  # the broadcast always observe the persisted move to Done. A goal that gained
  # open work meanwhile is not completed and unblocks nothing (D588).
  defp announce_after_goal_success({:ok, {:promoted, updated_goal}}, attempt) do
    done_goal = updated_goal.id |> Queries.get_task!() |> Repo.preload(:column)
    Broadcaster.broadcast_task_change(done_goal, :task_moved)
    Events.goal_completed(done_goal)
    GoalTelemetry.after_goal_succeeded(done_goal, attempt)
    Dependencies.unblock_dependent_tasks(done_goal.identifier, done_goal.column.board_id)

    {:ok, updated_goal}
  end

  defp announce_after_goal_success({:ok, {:idempotent, updated_goal}}, _attempt),
    do: {:ok, updated_goal}

  defp announce_after_goal_success({:ok, {:skipped, _reason} = skipped}, _attempt), do: skipped
  defp announce_after_goal_success({:error, _reason} = error, _attempt), do: error

  defp flip_to_succeeded_and_promote(goal, attempt) do
    attrs = %{
      after_goal_status: :succeeded,
      after_goal_result: attempt,
      after_goal_attempts: (goal.after_goal_attempts || []) ++ [attempt]
    }

    {:ok, updated_goal} =
      goal
      |> Ecto.Changeset.change(attrs)
      |> Repo.update()

    # Promote to Done, unless the goal gained open work while it waited.
    # With after_goal_status now :succeeded, the gate in
    # GoalTargetColumn.resolve/1 lets that work's last completion move it.
    promote_goal_to_done_column(updated_goal)
    updated_goal
  end

  @doc """
  Appends a non-successful after_goal report (exit_code != 0) to the
  goal's audit log without flipping status. Goal stays In Progress, past the
  grace window too, and the agent can retry. The goal's row is locked while
  the attempt is stored, so two reports at once both stay in the log. The
  attempt's output is redacted and cut first
  (`Kanban.Tasks.AfterGoalAttempt.clean/1`).
  """
  def record_after_goal_failure(%Task{type: :goal} = goal, attempt) do
    attempt = AfterGoalAttempt.clean(attempt)

    {:ok, updated} =
      Repo.transaction(fn ->
        goal.id |> AfterGoalLock.lock_goal!() |> append_after_goal_attempt(attempt)
      end)

    Events.after_goal_failed(updated, attempt)
    GoalTelemetry.after_goal_failed({:ok, updated}, attempt)
  end

  defp append_after_goal_attempt(goal, attempt) do
    {:ok, updated} =
      goal
      |> Ecto.Changeset.change(%{
        after_goal_result: attempt,
        after_goal_attempts: (goal.after_goal_attempts || []) ++ [attempt]
      })
      |> Repo.update()

    updated
  end

  defp promote_goal_to_done_column(goal) do
    parent_column = Columns.get_column!(goal.column_id)

    all_columns =
      from(c in Column,
        where: c.board_id == ^parent_column.board_id,
        order_by: [asc: c.position]
      )
      |> Repo.all()

    case GoalTargetColumn.find_done_column(all_columns) do
      nil ->
        :ok

      done_column when done_column.id == goal.column_id ->
        :ok

      done_column ->
        if not GoalTargetColumn.open_work?(goal.id, done_column),
          do: move_task_to_column(goal, done_column, DateTime.utc_now(:second))

        :ok
    end
  end

  @doc """
  Updates the parent goal's column position based on where its children are.

  `now` is the whole-second UTC `updated_at` stamped on the goal and on any
  sibling shifted to make room; a caller inside a larger move passes its own
  so every row touched by one operation shares one value.
  """
  def update_parent_goal_position(
        moving_task,
        _task_old_column_id,
        _task_new_column_id,
        now \\ DateTime.utc_now(:second)
      ) do
    with {:ok, parent_goal, target_column} <- GoalTargetColumn.resolve(moving_task),
         {:ok, _} <- move_goal_if_needed(parent_goal, target_column, now) do
      :ok
    else
      _ -> :ok
    end
  end

  @doc """
  Re-places `moving_task`'s parent goal while holding the advisory locks of
  every column the re-placement can write to (D373). The entry point for
  every caller except `Kanban.Tasks.Positioning`, which already holds them and
  calls `update_parent_goal_position/4`. See `Kanban.Tasks.LockedGoalPlacement`.
  """
  defdelegate update_parent_goal_position_locked(moving_task, opts \\ []),
    to: LockedGoalPlacement,
    as: :place

  @doc "The app's Goals list. See `Kanban.Tasks.AppGoals.list/2`."
  defdelegate list_goals_for_app(scope, opts \\ []), to: AppGoals, as: :list

  @doc "The app's Goal screen. See `Kanban.Tasks.AppGoals.detail/3`."
  defdelegate get_goal_detail_for_app(scope, goal, board), to: AppGoals, as: :detail

  @doc "Reads the Goals list's filter. See `Kanban.Tasks.AppGoals.parse_filter/1`."
  defdelegate parse_goal_filter(value), to: AppGoals, as: :parse_filter

  @doc "Goal rows for goals already read. See `Kanban.Tasks.AppGoals.rows/1`."
  defdelegate goal_rows_for_app(goals), to: AppGoals, as: :rows

  defp collect_backlog_tasks(goal, backlog_column) do
    children =
      from(t in Task,
        where: t.parent_id == ^goal.id and t.column_id == ^backlog_column.id,
        where: is_nil(t.archived_at),
        order_by: [asc: t.position]
      )
      |> Repo.all()

    if goal.column_id == backlog_column.id do
      [goal | children]
    else
      children
    end
  end

  defp execute_promotion(tasks_to_move, ready_column) do
    result =
      Repo.transaction(fn ->
        now = DateTime.utc_now(:second)
        Enum.each(tasks_to_move, &move_task_to_column(&1, ready_column, now))
        length(tasks_to_move)
      end)

    case result do
      {:ok, count} ->
        Enum.each(tasks_to_move, fn task ->
          Broadcaster.broadcast_task_change(%{task | column_id: ready_column.id}, :task_moved)
        end)

        {:ok, count}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Bulk writes bypass autogenerated timestamps, so updated_at is set here
  # (D357; see Kanban.Tasks.Positioning). The row is re-read first because an
  # earlier move in the same promotion may have closed up its column, so the
  # struct's position can be stale; the gap it leaves is then closed (D372).
  defp move_task_to_column(stale_task, target_column, now) do
    task = Repo.get!(Task, stale_task.id)
    next_pos = Positioning.get_next_position_locked(target_column)
    status_updates = Positioning.determine_status_for_column(target_column, task)

    updates =
      Map.merge(
        %{column_id: target_column.id, position: next_pos, updated_at: now},
        status_updates
      )

    Task
    |> where([t], t.id == ^task.id)
    |> Repo.update_all(set: Map.to_list(updates))

    GoalPlacement.close_up_column_left_by(task, now)

    old_column = Columns.get_column!(task.column_id)

    task.id
    |> Queries.get_task!()
    |> History.create_move_history(old_column.name, target_column.name)
  end

  # Matched as `Kanban.Columns.named?/2` matches a name: case and surrounding
  # whitespace ignored, the lowest-positioned match when names repeat.
  defp find_column_by_name(board_id, name) do
    board_id
    |> Columns.get_column_by_name(name)
    |> case do
      nil -> {:error, :column_not_found}
      column -> {:ok, column}
    end
  end

  defp move_goal_if_needed(parent_goal, target_column, now) do
    if target_column.id != parent_goal.column_id do
      GoalPlacement.move_goal_to_top_with_other_goals(parent_goal, target_column, now)
    else
      {:ok, :no_change}
    end
  end
end
