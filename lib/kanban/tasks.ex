defmodule Kanban.Tasks do
  @moduledoc """
  The Tasks context.

  Thin facade that delegates to focused submodules:
  - `Tasks.Queries` - Read-only task queries
  - `Tasks.Creation` - Task creation
  - `Tasks.GoalCreation` - Goal creation with nested child tasks
  - `Tasks.CreationSupport` - Helpers shared by the two creation paths
  - `Tasks.Lifecycle` - Update, assignment cascade
  - `Tasks.Deletion` - `delete_task/2`, under legal-hold enforcement
  - `Tasks.Archiving` - Archive, unarchive, bulk archive
  - `Tasks.ChangedFilesPurge` - One-time purge of diffs on tasks not awaiting review
  - `Tasks.Positioning` - Movement, reordering, WIP limits
  - `Tasks.Dependencies` - Blocking, circular deps, dependency tree
  - `Tasks.Goals` - Goal hierarchy, promotion, parent tracking
  - `Tasks.AgentQueries` - Agent task discovery queries
  - `Tasks.AgentWorkflow` - Agent claim, complete, review, unclaim
  - `Tasks.GoalCompletion` - Transactional last-child-completion detection
  - `Tasks.Broadcaster` - PubSub broadcasting
  - `Tasks.Comments` - Task comments, authorized by `Tasks.CommentPolicy`
  - `Tasks.Identifiers` - Identifier generation
  - `Tasks.History` - Move/priority/assignment history
  - `Tasks.MyWork` - Cross-board queue of tasks assigned to the current user
  - `Tasks.BulkActions` - Board-scoped bulk move, assign, label and archive
  - `Tasks.Promote` - The app's promote of several Backlog tasks to Ready
  - `Tasks.MoveToBacklog` - The app's move of a released or expired task back to Backlog
  - `Tasks.AppTasks` - The app's task and goal lookup and quick capture into Backlog
  - `Tasks.AfterGoalAttempt` - A goal's last `after_goal` attempt, as the app reads it
  """

  alias Kanban.AgentActivity
  alias Kanban.Tasks.AgentQueries
  alias Kanban.Tasks.AgentWorkflow
  alias Kanban.Tasks.AppTasks
  alias Kanban.Tasks.Archiving
  alias Kanban.Tasks.BoardLookup
  alias Kanban.Tasks.BulkActions
  alias Kanban.Tasks.ChangedFilesPurge
  alias Kanban.Tasks.Comments
  alias Kanban.Tasks.Creation
  alias Kanban.Tasks.Deletion
  alias Kanban.Tasks.Dependencies
  alias Kanban.Tasks.FailedGoalFinish
  alias Kanban.Tasks.GoalCompletion
  alias Kanban.Tasks.GoalCreation
  alias Kanban.Tasks.GoalGrouping
  alias Kanban.Tasks.Goals
  alias Kanban.Tasks.Interventions
  alias Kanban.Tasks.Lifecycle
  alias Kanban.Tasks.MoveToBacklog
  alias Kanban.Tasks.MyWork
  alias Kanban.Tasks.NextTaskWaiter
  alias Kanban.Tasks.Positioning
  alias Kanban.Tasks.Promote
  alias Kanban.Tasks.Queries
  alias Kanban.Tasks.Task

  # ── Query delegations ──────────────────────────────────────────────

  def list_tasks(column, opts \\ []), do: Queries.list_tasks(column, opts)

  def list_tasks_by_columns(columns, opts \\ []),
    do: Queries.list_tasks_by_columns(columns, opts)

  defdelegate list_board_tasks_page(board_id, filters, opts), to: Queries
  defdelegate list_column_page(scope, column, opts \\ []), to: Queries

  defdelegate sort_by_goal_hierarchy(tasks), to: GoalGrouping
  defdelegate group_rows_by_goal(tasks), to: GoalGrouping
  defdelegate list_children_for_goal(user, goal_id), to: Queries
  defdelegate list_goal_choices_for_board(board_id, exclude_task_id), to: Queries
  defdelegate get_task_with_comments!(id), to: Queries

  def list_assigned_tasks(scope, opts \\ []), do: MyWork.list_assigned_tasks(scope, opts)

  defdelegate group_tasks_by_board(tasks), to: MyWork, as: :group_by_board

  def create_comment(scope, task, attrs, opts \\ []),
    do: Comments.create_comment(scope, task, attrs, opts)

  defdelegate update_comment(scope, comment, attrs, opts \\ []), to: Comments
  defdelegate delete_comment(scope, comment), to: Comments
  defdelegate get_comment!(id), to: Comments
  defdelegate list_comments(task), to: Comments
  defdelegate list_recent_comments(task, limit), to: Comments
  defdelegate list_comment_thread(scope, task), to: Comments
  defdelegate search_mentionable_members(scope, task, query, limit), to: Comments

  defdelegate completed_task_counts_by_agent, to: Queries
  defdelegate list_archived_tasks(column), to: Queries
  defdelegate list_archived_tasks_for_board(board_id), to: Queries
  defdelegate get_archived_task_for_board(id, board_id), to: Queries
  defdelegate get_task_for_board(id, board_id), to: Queries
  defdelegate get_task!(id), to: Queries
  defdelegate get_task_with_history!(id), to: Queries
  defdelegate get_task_for_view!(id), to: Queries
  defdelegate get_task_for_view(id), to: Queries
  defdelegate get_task_by_identifier_for_view(identifier, column_ids), to: Queries
  defdelegate get_task_with_column(id, board_id), to: BoardLookup
  defdelegate get_task_by_identifier_with_column(identifier, board_id), to: BoardLookup

  # ── Creation delegations ───────────────────────────────────────────

  def create_task(column, attrs \\ %{}), do: Creation.create_task(column, attrs)

  def create_goal_with_tasks(column, goal_attrs, child_tasks_attrs \\ []),
    do: GoalCreation.create_goal_with_tasks(column, goal_attrs, child_tasks_attrs)

  def api_create_task(column, attrs, opts \\ []),
    do: Creation.api_create_task(column, attrs, opts)

  def api_create_goal_with_tasks(column, goal_attrs, child_tasks_attrs \\ [], opts \\ []),
    do: GoalCreation.api_create_goal_with_tasks(column, goal_attrs, child_tasks_attrs, opts)

  # ── Lifecycle delegations ──────────────────────────────────────────

  defdelegate update_task(task, attrs), to: Lifecycle
  defdelegate update_task(task, attrs, opts), to: Lifecycle
  defdelegate api_update_task(task, attrs, opts \\ []), to: Lifecycle
  defdelegate update_changed_files(task, changed_files), to: Lifecycle
  defdelegate purge_reviewed_diffs(opts \\ []), to: ChangedFilesPurge, as: :purge
  defdelegate count_cascade_affected_children(task, new_assigned_to_id), to: Lifecycle

  # ── Deletion delegation ────────────────────────────────────────────

  defdelegate delete_task(task, user), to: Deletion

  # ── Archiving delegations ──────────────────────────────────────────

  defdelegate archive_task(task), to: Archiving
  defdelegate archive_task(task, attrs), to: Archiving
  defdelegate bulk_archive_completed_tasks_older_than(board_id), to: Archiving
  defdelegate bulk_archive_completed_tasks_older_than(board_id, cutoff_days), to: Archiving
  defdelegate unarchive_task(task), to: Archiving

  # ── Positioning delegations ────────────────────────────────────────

  defdelegate move_task(task, new_column, new_position), to: Positioning
  defdelegate reorder_tasks(column, task_ids), to: Positioning
  defdelegate can_add_task?(column), to: Positioning

  # ── Bulk action delegations ────────────────────────────────────────

  defdelegate bulk_move_tasks(scope, board, task_ids, column_id), to: BulkActions, as: :move
  defdelegate bulk_assign_tasks(scope, board, task_ids, user_id), to: BulkActions, as: :assign
  defdelegate bulk_add_label(scope, board, task_ids, label_id), to: BulkActions, as: :add_label

  defdelegate bulk_remove_label(scope, board, task_ids, label_id),
    to: BulkActions,
    as: :remove_label

  defdelegate bulk_archive_tasks(scope, board, task_ids), to: BulkActions, as: :archive

  defdelegate promote_to_ready(scope, board, task_ids, opts \\ []), to: Promote, as: :promote
  defdelegate move_to_backlog(scope, board, task), to: MoveToBacklog, as: :move
  defdelegate get_task_for_app(scope, id), to: AppTasks
  defdelegate get_goal_for_app(scope, id), to: AppTasks
  defdelegate capture_task(scope, board, attrs, opts \\ []), to: AppTasks

  # ── Dependency delegations ─────────────────────────────────────────

  defdelegate update_task_blocking_status(task), to: Dependencies
  defdelegate unblock_dependent_tasks(completed_task_identifier, board_id), to: Dependencies
  defdelegate validate_circular_dependencies(changeset), to: Dependencies
  defdelegate get_dependency_tree(task), to: Dependencies
  defdelegate get_dependent_tasks(task), to: Dependencies

  # ── Goal delegations ───────────────────────────────────────────────

  defdelegate after_goal_armed_goal(task, board_id), to: Goals
  defdelegate get_task_tree(task_id, board_id), to: Goals
  defdelegate get_task_children(parent_task_id, board_id), to: Goals
  defdelegate get_task_children_including_archived(parent_task_id, board_id), to: Goals
  defdelegate get_children_including_archived_by_parent(goal_board_pairs), to: Goals
  defdelegate promote_goal_to_ready(goal, board_id), to: Goals
  defdelegate update_parent_goal_position(moving_task, old_column_id, new_column_id), to: Goals
  defdelegate list_goals_for_app(scope, opts \\ []), to: Goals
  defdelegate get_goal_detail_for_app(scope, goal, board), to: Goals
  defdelegate goal_rows_for_app(goals), to: Goals
  defdelegate parse_goal_filter(value), to: Goals

  # ── Agent query delegations ────────────────────────────────────────

  defdelegate get_tasks_modifying_file(board_id, file_path), to: AgentQueries
  defdelegate get_tasks_requiring_technology(board_id, tech), to: AgentQueries
  defdelegate get_tasks_with_automated_verification(board_id), to: AgentQueries

  def get_next_task(agent_capabilities \\ [], board_id, user_id \\ nil, opts \\ []),
    do: AgentQueries.get_next_task(agent_capabilities, board_id, user_id, opts)

  @doc """
  Long-polls for the next claimable task (W3010); see
  `Kanban.Tasks.NextTaskWaiter.await/4` for the options and return values.
  """
  def await_next_task(agent_capabilities, board_id, user_id, opts),
    do: NextTaskWaiter.await(agent_capabilities, board_id, user_id, opts)

  # ── Agent workflow delegations ─────────────────────────────────────

  def claim_next_task(
        agent_capabilities \\ [],
        user,
        board_id,
        task_identifier \\ nil,
        agent_name \\ "Unknown",
        claimed_by \\ nil
      ),
      do:
        AgentWorkflow.claim_next_task(
          agent_capabilities,
          user,
          board_id,
          task_identifier,
          agent_name,
          claimed_by
        )

  def unclaim_task(task, user, reason \\ nil),
    do: AgentWorkflow.unclaim_task(task, user, reason)

  defdelegate release_task_as_owner(scope, task, confirmed \\ nil), to: AgentWorkflow

  def complete_task(task, user, params, agent_name \\ "Unknown"),
    do: AgentWorkflow.complete_task(task, user, params, agent_name)

  defdelegate mark_reviewed(task, user, opts \\ []), to: AgentWorkflow
  defdelegate mark_done(task, user), to: AgentWorkflow

  # ── Goal completion delegations ────────────────────────────────────

  def finalize_child_and_check_goal_complete(task, attrs \\ %{}),
    do: GoalCompletion.finalize_child_and_check_goal_complete(task, attrs)

  @doc """
  Reports an after_goal hook execution result against a goal (W493).
  Successful runs (`exit_code == 0`) flip the goal's after_goal_status
  to `:succeeded` and promote it to Done. Non-successful runs append
  to the audit log and leave the goal in its current column for retry.

  Every stored report is also recorded as an after_goal hook outcome on the
  goal, from its exit code and duration only, never its output
  (`Kanban.AgentActivity.record_result_outcome/4`). `opts[:agent]` is the name and
  the user id of the agent that sent the report, for display only.
  """
  def report_after_goal(%Task{type: :goal} = goal, attempt, opts \\ []) when is_map(attempt) do
    with {:ok, updated} = reported <- store_after_goal(goal, attempt) do
      AgentActivity.record_result_outcome(updated, "after_goal", attempt, opts)
      reported
    end
  end

  defp store_after_goal(goal, %{"exit_code" => 0} = attempt),
    do: Goals.mark_after_goal_succeeded_and_promote(goal, attempt)

  defp store_after_goal(goal, attempt), do: Goals.record_after_goal_failure(goal, attempt)

  @doc """
  Closes a goal whose after-goal step failed, for the person of `scope`. See
  `Kanban.Tasks.FailedGoalFinish.finish/3`.
  """
  defdelegate finish_failed_goal(scope, goal_id, shown \\ nil), to: FailedGoalFinish, as: :finish

  # ── Intervention delegations ───────────────────────────────────────

  defdelegate can_intervene?(scope, goal), to: Interventions
  defdelegate reassign_preview(scope, goal), to: Interventions
  defdelegate reprioritize_preview(scope, goal), to: Interventions
  defdelegate reassign_goal_unstarted(scope, goal, new_assigned_to_id), to: Interventions
  defdelegate reprioritize_goal_unstarted(scope, goal, new_priority), to: Interventions
  defdelegate undo_reassignment(scope, goal, restorations), to: Interventions
  defdelegate undo_reprioritization(scope, goal, restorations), to: Interventions
end
