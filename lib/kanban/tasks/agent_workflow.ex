defmodule Kanban.Tasks.AgentWorkflow do
  @moduledoc """
  Agent task lifecycle operations: claim, complete, review, unclaim, and mark done.

  Handles the workflow for AI agents interacting with tasks, including
  moving tasks between columns and integrating with the hook system.

  ## Module organization (W2355)

  This module is the single public entry point for the agent task lifecycle.
  The work lives in six focused siblings under `Kanban.Tasks.AgentWorkflow.*`,
  which it calls internally; callers outside the agent workflow keep calling
  this module, never a sibling.

    * `Kanban.Tasks.AgentWorkflow.Support` — the helpers shared by more than one
      lifecycle path: `board_write_access?/2` (the live board-write check on
      claim, unclaim, complete and review), `get_column_by_name/2` (every column
      move), `finalize_completion/5` (the post-Done side effects shared by the
      auto-done and approved-review paths) and `maybe_schedule_after_goal_grace/2`
      (the after_goal grace-window scheduling on a goal's last child). One copy
      of each, so the after_goal logic is never forked between paths (W491).
    * `Kanban.Tasks.AgentWorkflow.Claiming` — the claim lifecycle:
      `claim_next_task/6` (the board-write check, next-or-specific task
      lookup, the atomic claim transaction and its zero-row disambiguation,
      and the `task.claimed` telemetry piped from the claim's result) and
      `unclaim_task/3` (the refusal checks, the release transaction back to
      Ready, and the unclaim notification, webhook and telemetry), with all
      their private helpers.
    * `Kanban.Tasks.AgentWorkflow.OwnerRelease` — a board owner releasing
      another member's claim (`release_task_as_owner/3`): the live owner and
      claim-state refusals, the audit row and the assignee's notification,
      around `Claiming`'s own unclaim transaction and side effects.
    * `Kanban.Tasks.AgentWorkflow.Review` — the review and done transitions:
      `mark_reviewed/3` (the approved branch to Done, scheduling the after_goal
      grace window, then `Support.finalize_completion/5`, then the goal
      telemetry; the changes-requested and rejected branch back to Doing),
      `mark_done/2` (the deprecated straight-to-Done path) and
      `authorized_reviewer?/2` (the board-write check both run first, and
      `Kanban.Reviews` reuses on the request-changes path, D138), with all
      their private helpers. `GoalCompletion.finalize_child/2` stays the only
      last-child check on the approved branch (W490/W491).
    * `Kanban.Tasks.AgentWorkflow.NamedClaim` — `check/3`, the refusal of a
      completion that names a claim that is over (D506), which `Completion` runs
      before its other refusals and again under the task's row lock.
    * `Kanban.Tasks.AgentWorkflow.Completion` — the completion transition:
      `complete_task/4` (the named-claim, status, board-write and assignee
      refusals, the detect-only credential audits, and the move to Review in one
      transaction; then either the needs_review stop at Review or the separate
      auto-Done transaction through `GoalCompletion.finalize_child/2`, then
      `Support.finalize_completion/5` after it commits) and
      `reported_changeset/2` (the cast
      completion fields, the W398 payload validators and the D239
      `workflow_steps` shape check), with all their private helpers.

  What stays here is only the public API — claim, complete, review, unclaim,
  owner release, mark done, `authorized_reviewer?/2`, `reviewable_board_ids/2` and
  `claim_duration_seconds/0`, with the defaults and documentation of each.
  `claim_next_task`, `unclaim_task`
  and `claim_duration_seconds` pass every argument through to `Claiming`,
  `complete_task` to `Completion`, `release_task_as_owner` to `OwnerRelease`,
  and `mark_reviewed`, `mark_done`, `authorized_reviewer?` and
  `reviewable_board_ids` to `Review`.
  """

  alias Kanban.Tasks.AgentWorkflow.Claiming
  alias Kanban.Tasks.AgentWorkflow.Completion
  alias Kanban.Tasks.AgentWorkflow.OwnerRelease
  alias Kanban.Tasks.AgentWorkflow.Review

  @doc """
  Atomically claims the next available task for an AI agent, or a specific task by identifier.

  Updates the task status to "in_progress", sets claimed_at, claim_expires_at,
  assigned_to, and moves it to the "Doing" column. It records the claiming
  agent as `claimed_by_agent` (`claimed_by`, else `agent_name`, made storable
  by `Kanban.Tasks.AgentName.sanitize/1`, so a missing name is `"Unknown"`)
  and sets `last_signal_at` to the claim time. The claim is also recorded
  in the task's claim history (`Kanban.Tasks.TaskClaim`) in the same
  transaction, which outlives the claim. Ready and Doing are found by name,
  ignoring case and surrounding whitespace (`Kanban.Columns.named?/2`).

  Executes the before_doing hook before moving the task.

  Returns {:ok, task, hook_info} if successful, {:error, reason} if unsuccessful.
  """
  def claim_next_task(
        agent_capabilities \\ [],
        user,
        board_id,
        task_identifier \\ nil,
        agent_name \\ "Unknown",
        claimed_by \\ nil
      ),
      do:
        Claiming.claim_next_task(
          agent_capabilities,
          user,
          board_id,
          task_identifier,
          agent_name,
          claimed_by
        )

  @doc """
  Releases a claimed task that is not completed back to the "Ready" column.
  Its status becomes "open", or "blocked" while it waits for a dependency
  (`Kanban.Tasks.Dependencies.status_when_released/2`).

  Clears claimed_at, claim_expires_at, assigned_to, claimed_by_agent and
  last_signal_at, and sends an `:unclaim` agent event. The claim's
  row in `Kanban.Tasks.TaskClaim` is kept.
  Optionally accepts a reason for analytics.

  Returns {:ok, task} if successful, {:error, reason} otherwise. A `reason`
  holding a NUL byte or invalid UTF-8, which the unclaim notification's body
  could not store, is refused with `{:error, changeset}` carrying an error on
  `:reason`, and the task stays claimed (D383); it is never stripped.
  """
  def unclaim_task(task, user, reason \\ nil), do: Claiming.unclaim_task(task, user, reason)

  @doc """
  Releases a task held in Doing back to Ready for the owner of its board,
  whoever holds the claim. `scope` names the caller; `task` only its id.

  The owner access is read live from the board of the task's column. The move
  and its side effects are those of `unclaim_task/3`. Releasing another
  member's claim also writes a `task_released_by_owner` audit row and tells
  the assignee the board owner released it; an owner releasing their own
  claim does an ordinary unclaim, with no audit row.

  A task in Review is refused, although its status is still `:in_progress`:
  only a task held in Doing is released.

  `confirmed` is the claim the owner was shown, as the live panel's cards hold
  it: a map with its `:claimed_at` and `:assigned_to_id`, which is nil when
  nobody was assigned. A task claimed again, or given to someone else, since is
  then refused, so confirming the release of one holder does not release the
  next. `nil`, the default, releases whatever claim the task has.

  Returns `{:ok, task}`, `{:error, :not_authorized}` (not this board's owner,
  or no such task, so existence is not revealed), `{:error, :not_claimed}`
  (not held in Doing), `{:error, :claim_changed}` (held under another
  claim, or by another assignee, than the one confirmed or first read)
  or `{:error, :column_not_found}` (no Ready column).
  """
  defdelegate release_task_as_owner(scope, task, confirmed \\ nil), to: OwnerRelease

  @doc """
  Completes a task by moving it to the Review column with completion summary.

  Stores completion details (summary, actual complexity, files changed, time spent)
  and moves the task from Doing to Review. Status remains "in_progress" - final
  completion (moving to Done with status="completed") is handled by mark_done.

  Returns `{:ok, task, hooks}`, or `{:already_completed, task, hooks}` when the
  task is still in Review with this same completion: nothing is written or
  announced, so the caller must not record it a second time either.

  `params` may name the claim the work was done under as `"claim_id"`, the id
  the claim returned. A named claim that is over or not `user`'s (released,
  claimed again, finished or expired) is refused with
  `{:error, :not_claim_holder}`, whoever holds the task now, and nothing
  changes (D506). Without it, or with `nil`, only the assignee and the status
  are checked.
  """
  def complete_task(task, user, params, agent_name \\ "Unknown"),
    do: Completion.complete_task(task, user, params, agent_name)

  @doc """
  Processes a reviewed task based on its review status.

  If review_status is "approved", moves the task from Review to Done column,
  sets status to :completed, and sets completed_at timestamp.

  If review_status is "changes_requested" or "rejected", moves the task from
  Review back to Doing column and keeps status as :in_progress.

  Only tasks in the Review column can be marked as reviewed.

  `webhook: false` skips the task's webhook event; `Kanban.Reviews` passes it
  because it calls this inside its own transaction and emits after commit.
  """
  defdelegate mark_reviewed(task, user, opts \\ []), to: Review

  @doc """
  Marks a task as done by moving it from Review to Done column.

  DEPRECATED: Use mark_reviewed/2 instead.

  Sets status to :completed, sets completed_at timestamp,
  and moves the task to the Done column. This is the final step in the task workflow.

  Only tasks in the Review column can be marked as done.
  """
  defdelegate mark_done(task, user), to: Review

  @doc """
  Returns `true` when `user` currently holds board-write access (`:owner` or
  `:modify`) on `board_id` — the authorization required to record or advance a
  review decision.

  Exposed so the `Kanban.Reviews` context can enforce the same check on the
  request-changes path, which does not route through `mark_reviewed/2` and
  would otherwise let a read-only member write review fields (D138).
  """
  defdelegate authorized_reviewer?(board_id, user), to: Review

  @doc """
  The ids among `board_ids` that `authorized_reviewer?/2` accepts for `user`, as a
  set from one query.
  """
  defdelegate reviewable_board_ids(board_ids, user), to: Review

  @doc """
  Returns how long a claim lasts, in seconds (60 minutes): a claim's
  `claim_expires_at` is this long after the claim, and each heartbeat the
  claim holder sends (`Kanban.AgentActivity`) moves it to this long after the
  heartbeat. While the agent waits for its user, `waiting_claim_seconds/0`
  counts instead.
  """
  @spec claim_duration_seconds() :: pos_integer()
  defdelegate claim_duration_seconds(), to: Claiming

  @doc """
  Returns how long a claim lasts from the start of a wait for the user, in
  seconds (four hours). Nothing reported during the wait moves that end
  (`Kanban.AgentActivity.UserWait`).
  """
  @spec waiting_claim_seconds() :: pos_integer()
  defdelegate waiting_claim_seconds(), to: Claiming
end
