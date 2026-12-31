defmodule Kanban.Imports.Rewrite.Writer do
  @moduledoc """
  Signs off a drafted rewrite: writes its goal and tasks to the board's
  Backlog in one transaction, as the person signing saw them
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.7, 16.4, 16.5 and
  21.2).

  `sign_off/3` checks the caller's rights first (an org-admin, re-read now:
  `Kanban.Imports.Review.rights/3`), then, in one transaction run with
  `timeout: :infinity`:

    1. key-share locks the Organization and the users who uploaded the
       rewrite's source files (`Kanban.Imports.AccountLocks`), since step 7
       writes to several of those files, which an account deletion clears in
       an order of its own. Then it locks the rewrite row and refuses with
       `:stale` unless it is still `drafted` with the draft and the bundle the
       page loaded (`draft_sha256` and `bundle_sha256`;
       `Kanban.Imports.Review.lock/2`). A rewrite already signed off, a
       redraft or a rebuilt bundle since the page loaded, and a board deleted
       since (the rewrite goes with it) are all `:stale`, so a double sign-off
       writes once;
    2. works out what to write (`Kanban.Imports.Rewrite.Writer.Plan`):
       coverage computed again against the bundle stored now, with the
       person's marks, must leave nothing uncovered (`:uncovered`), every
       issue must be ticked (`:unticked`), and the tasks left out are
       skipped (`:nothing_to_write` when all are);
    3. takes every column lock of the board
       (`Kanban.Tasks.ColumnLocks.lock_board_columns/1`), then the board's
       identifier lock, the order `Kanban.Tasks.GoalCreation` and
       `Kanban.Tasks.Creation` take them in, so a task created on the board
       at the same time waits rather than deadlocks;
    4. finds the Backlog column (`:no_backlog_column`) and, for a split
       epic, the goal the import already wrote for it, which must still be a
       live goal on the board (`:goal_missing`);
    5. pre-generates every identifier in one call, then writes
       (`Kanban.Imports.Rewrite.Writer.Rows`) the goal in Backlog (none for
       a split epic), the kept tasks in Backlog under it with the draft's
       dependencies and those its Jira *blocks* links add, the labels the
       draft names (found on the board or created) attached to them, and one
       source link per Jira issue each task covers;
    6. re-places the goal under the held locks without announcing it
       (`Kanban.Tasks.Goals.update_parent_goal_position_locked/2` with
       `announce: false`): a split epic's goal comes to Backlog with its new
       tasks;
    7. writes down which tasks each source file goes to, deletes the files
       that go to none, and enqueues the job that copies the rest
       (`Kanban.Imports.Rewrite.TaskFiles.assign/3`);
    8. moves the rewrite to `signed_off` (a compare-and-set,
       `Kanban.Imports.Queries.transition_rewrite/3`) and writes the
       `import_rewrite_signed_off` audit row.

  Any refusal rolls everything back and leaves the rewrite `drafted`; a task
  the changeset refuses comes back as `{:invalid_task, index, changeset}`,
  so the page can show it on that task. After commit, and only then, the
  board is reloaded once (`{Kanban.Columns, :columns_changed, board_id}` on
  `"board:<id>"`), the run's Rewrite page is told the rewrite changed, and
  the audit row's telemetry and `[:kanban, :import, :rewrite_decided]`
  (`Kanban.Imports.RewriteEvents`) go out (`Kanban.Telemetry.AfterCommit`).
  No broadcaster, notification, email, push, webhook or WIP-limit code runs:
  the tasks land in Backlog quietly and nothing is put in Ready.

  No file is copied here. The job copies them once this has committed, and
  retries: `Kanban.Imports.Workers.TaskFileWorker`. A source file is deleted,
  and its blob queued for removal, when its last copy is made. A file a task
  cites but the agent never downloaded is not copied; the coverage report
  flags it.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.AuditLog
  alias Kanban.Columns
  alias Kanban.Imports
  alias Kanban.Imports.AccountLocks
  alias Kanban.Imports.Connection
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Review
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.TaskFiles
  alias Kanban.Imports.Rewrite.Writer.Plan
  alias Kanban.Imports.Rewrite.Writer.Rows
  alias Kanban.Imports.RewriteEvents
  alias Kanban.Imports.Run
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.TaskLink.Display
  alias Kanban.Push.GoalProgressQueue
  alias Kanban.Repo
  alias Kanban.Tasks.ColumnLocks
  alias Kanban.Tasks.Goals
  alias Kanban.Tasks.Identifiers
  alias Kanban.Tasks.Positioning
  alias Kanban.Tasks.Task
  alias Kanban.Telemetry.AfterCommit
  alias Kanban.Workspaces.Workspace

  @typedoc "What a sign-off wrote."
  @type summary :: %{
          rewrite: Rewrite.t(),
          goal_id: integer(),
          task_ids: %{non_neg_integer() => integer()},
          labels: non_neg_integer(),
          source_links: non_neg_integer()
        }

  @typedoc """
  Why a sign-off wrote nothing. See the moduledoc. An `:invalid_task`
  changeset can hold agent text: show it on the task, never log it.
  """
  @type error ::
          Imports.run_error()
          | Plan.refusal()
          | :goal_missing
          | :no_backlog_column
          | Rows.refusal()

  @doc """
  Signs off `seen`, the rewrite as the Rewrite page loaded it (with its run
  set, as `Kanban.Imports.Review.View` gives it), as the scope's user. See
  the moduledoc. Options: `:surface` (default `:context`), for the refusal
  audit row.

  Returns `{:ok, summary}`, or `{:error, error}` with nothing written.
  """
  @spec sign_off(Scope.t() | nil, Rewrite.t(), keyword()) :: {:ok, summary()} | {:error, error()}
  def sign_off(scope, %Rewrite{run: %Run{} = run} = seen, opts \\ []) do
    with {:ok, actor, workspace} <- Review.rights(scope, run, opts) do
      fn -> Repo.transact(fn -> write(run, seen, actor, workspace) end, timeout: :infinity) end
      |> AfterCommit.after_commit()
    end
  end

  defp write(run, seen, actor, workspace) do
    with {:ok, locked, plan} <- lock_and_plan(run, seen, workspace),
         {:ok, written} <- write_board(locked, plan, run, actor),
         {:ok, moved} <- Queries.transition_rewrite(locked, :signed_off, by: actor) do
      :ok = RewriteEvents.decided(locked, :signed_off)
      finish(moved, written, plan, actor, workspace)
    end
  end

  defp lock_and_plan(run, seen, workspace) do
    with :ok <- run_of(run, workspace),
         :ok <- AccountLocks.lock(workspace, from(r in Rewrite, where: r.id == ^seen.id)),
         {:ok, locked} <- Review.lock(run, seen),
         {:ok, plan} <- Plan.build(locked),
         do: {:ok, locked, plan}
  end

  # The rights were checked in the workspace the caller's run names; the run
  # row itself must be in that workspace, so a run struct from elsewhere can
  # never reach a rewrite the caller has no rights to.
  defp run_of(%Run{id: run_id}, %Workspace{id: workspace_id}) do
    if from(r in Run, where: r.id == ^run_id and r.workspace_id == ^workspace_id)
       |> Repo.exists?(),
       do: :ok,
       else: {:error, :stale}
  end

  # Every column lock of the board first; the identifier lock comes after,
  # in write_tasks/3.
  defp write_board(locked, plan, run, actor) do
    columns = ColumnLocks.lock_board_columns(locked.board_id)

    with {:ok, backlog} <- backlog(columns),
         {:ok, goal} <- existing_goal(locked),
         {:ok, written} <- write_rows(plan, goal, context(locked, run, backlog, actor)),
         :ok <- place_goal(written, columns) do
      assign_files(locked, plan, written)
    end
  end

  defp assign_files(locked, plan, written) do
    with :ok <- TaskFiles.assign(locked, plan.files, written.task_ids), do: {:ok, written}
  end

  defp context(rewrite, run, backlog, actor) do
    %{
      rewrite: rewrite,
      run: run,
      column: backlog,
      actor_id: actor.id,
      now: DateTime.utc_now(:second)
    }
  end

  # -- the board -----------------------------------------------------------------

  defp backlog(columns) do
    case Columns.first_named(columns, "Backlog") do
      nil -> {:error, :no_backlog_column}
      column -> {:ok, column}
    end
  end

  # A split epic's goal, written by the import: still a live goal on the
  # rewrite's board. Nil when the draft brings its own goal.
  defp existing_goal(%Rewrite{goal_id: nil}), do: {:ok, nil}

  defp existing_goal(%Rewrite{goal_id: goal_id, board_id: board_id}) do
    from(t in Task,
      join: c in assoc(t, :column),
      where:
        t.id == ^goal_id and t.type == :goal and is_nil(t.archived_at) and
          c.board_id == ^board_id
    )
    |> Repo.one()
    |> case do
      %Task{} = goal -> {:ok, goal}
      nil -> {:error, :goal_missing}
    end
  end

  # -- the rows ------------------------------------------------------------------

  defp write_rows(plan, goal, context) do
    with {:ok, goal_id, task_ids} <- write_tasks(plan, goal, context),
         {:ok, labels} <- label_tasks(plan, {goal, goal_id}, task_ids, context),
         {:ok, links} <- link_tasks(plan, task_ids, context) do
      {:ok, %{goal_id: goal_id, task_ids: task_ids, labels: labels, source_links: links}}
    end
  end

  # The labels the draft names, found or created on the board, attached to
  # the tasks, and to the goal only when this sign-off wrote it. Returns the
  # number of labels used.
  defp label_tasks(plan, {goal, goal_id}, task_ids, context) do
    new_goal_id = if is_nil(goal), do: goal_id

    with {:ok, label_ids} <- Rows.labels(Repo, context.rewrite.board_id, plan),
         {:ok, _count} <-
           Rows.insert_task_labels(Repo, plan, new_goal_id, task_ids, label_ids, context.now),
         do: {:ok, map_size(label_ids)}
  end

  defp link_tasks(plan, task_ids, %{rewrite: rewrite, run: run, now: now}),
    do: Rows.insert_source_links(Repo, plan, rewrite, task_ids, browse_url(run), now)

  defp write_tasks(plan, goal, context) do
    identifiers = identifiers(context.rewrite.board_id, plan, goal)
    base = Positioning.get_next_position_locked(context.column)

    with {:ok, goal_id, first} <- goal_row(plan, goal, identifiers, base, context),
         {:ok, task_ids} <- Rows.insert_tasks(Repo, plan, identifiers, goal_id, first, context) do
      {:ok, goal_id, task_ids}
    end
  end

  # One call for the goal and every kept task, under the board's identifier
  # lock, taken after the column locks.
  defp identifiers(board_id, %Plan{} = plan, goal) do
    owners = if is_nil(goal), do: [{:goal, %{"type" => "goal"}} | plan.tasks], else: plan.tasks
    types = Enum.map(owners, fn {_owner, attrs} -> %{"type" => Map.get(attrs, "type")} end)

    owners
    |> Enum.map(&elem(&1, 0))
    |> Enum.zip(Identifiers.pregenerate_task_identifiers(board_id, types))
    |> Map.new()
  end

  # The new goal at the bottom of Backlog, its tasks after it; or a split
  # epic's goal, its tasks at the bottom of Backlog.
  defp goal_row(_plan, %Task{id: goal_id}, _identifiers, base, _context),
    do: {:ok, goal_id, base}

  defp goal_row(%Plan{goal: attrs}, nil, identifiers, base, context) when is_map(attrs) do
    with {:ok, goal_id} <-
           Rows.insert_goal(Repo, attrs, Map.fetch!(identifiers, :goal), base, context) do
      {:ok, goal_id, base + 1}
    end
  end

  defp goal_row(%Plan{goal: nil}, nil, _identifiers, _base, _context),
    do: {:error, :goal_missing}

  # The Jira page of an issue key on the run's connection site, or nil when
  # the connection is gone. Only the site is read, never the credential.
  defp browse_url(%Run{connection_id: nil}), do: fn _key -> nil end

  defp browse_url(%Run{connection_id: id}) do
    site = from(c in Connection, where: c.id == ^id, select: c.site_url) |> Repo.one()
    &Display.browse_url(%TaskLink{source_site: site, key: &1})
  end

  # Under the column locks already held: a split epic's goal comes to its
  # new tasks' column, without the :task_moved broadcast.
  defp place_goal(%{task_ids: task_ids, goal_id: goal_id}, columns) do
    task_id = task_ids |> Map.values() |> Enum.min()

    Goals.update_parent_goal_position_locked(%Task{id: task_id, parent_id: goal_id},
      held: Enum.map(columns, & &1.id),
      announce: false
    )
  end

  # -- after the write -----------------------------------------------------------

  defp finish(moved, written, plan, actor, workspace) do
    :ok = audit(moved, plan, actor, workspace)
    :ok = announce(moved)
    :ok = GoalProgressQueue.goals_changed([written.goal_id])
    {:ok, Map.put(written, :rewrite, moved)}
  end

  defp audit(%Rewrite{} = moved, %Plan{dropped: dropped}, %User{} = actor, %Workspace{} = ws) do
    AuditLog.event(:import_rewrite_signed_off,
      user_id: actor.id,
      organization_id: ws.organization_id,
      workspace_id: ws.id,
      run_id: moved.run_id,
      rewrite_id: moved.id,
      dropped_count: length(dropped),
      dropped_issues: dropped |> Enum.map(& &1["key"]) |> Enum.uniq()
    )
  end

  # Held back until the commit: one reload of the board, and the run's
  # Rewrite page is told the rewrite changed.
  defp announce(%Rewrite{board_id: board_id} = moved) do
    :ok =
      AfterCommit.defer(fn ->
        Phoenix.PubSub.broadcast(
          Kanban.PubSub,
          "board:#{board_id}",
          {Kanban.Columns, :columns_changed, board_id}
        )
      end)

    Review.broadcast_updated(moved)
  end
end
