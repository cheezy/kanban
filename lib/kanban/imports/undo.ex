defmodule Kanban.Imports.Undo do
  @moduledoc """
  **Undo import** of an `imported` Jira run
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 4, 13.7, 16.3 and 19).

  `preview/2` is what the run page's confirmation shows: the boards the run
  created, with their task counts, and what has changed in Stride on them
  since the import (`Kanban.Imports.Undo.Changes`), the tasks moved to another
  board, which stay there, included. When anything has, the
  confirmation asks for the name of the first board listed (`confirm_name`).

  `undo/3` re-reads the person's account and role first
  (`Kanban.Imports.reload/2` and `authorize/4`, as the `:undo` action),
  outside any transaction, so a refusal's audit row is kept. Who may undo is
  an org-admin of the destination workspace's Organization, whoever owns the
  boards now: `Kanban.Boards.delete_board/2` refuses anyone but the owner, so
  undo deletes the boards itself. Then, in one transaction, it:

    1. locks the invitations to the run's boards, then key-share locks the
       workspace's Organization and then the users who uploaded the run's
       source files or are named on its boards
       (`Kanban.Imports.AccountLocks`), so an account deletion, which takes
       those in that order and then clears the user from the boards' rows,
       finishes first or waits instead of deadlocking with the board deletes.
       Then it locks the run and refuses unless it is still `imported`;
    2. refuses with `:legal_hold` when a legal hold covers one of the boards
       it would delete (`Kanban.Imports.Undo.Refusal`), before a job is
       cancelled or a name is asked for;
    3. cancels the run's queued and running jobs (`ImportWorker`,
       `FetchWorker`, `AttachmentWorker`, `RewriteFileWorker` and
       `TaskFileWorker`, by the run id in their args), before anything is
       deleted. An `AttachmentWorker` storing a file holds the run's row
       until it commits, so the undo waited for it, and later ones find the
       run undone (`Kanban.Attachments.ImportFile`);
    4. locks the run's boards, its rewrites, and then everything on the
       boards (`Kanban.Imports.Undo.Locks`), so a sign-off writing to one of
       the boards finishes first and its tasks are deleted with the board,
       and a later one finds its rewrite gone (`:stale`). Someone deleting,
       moving or adding a file to one of the tasks, or deleting a board,
       finishes first or waits, instead of deadlocking with the deletes
       below. Once it has the rewrites it cancels the jobs once more, for
       the `TaskFileWorker` such a sign-off enqueued;
    5. counts the changes again under those locks, and refuses with
       `:confirmation_required` when there are some and `:confirm_name` is
       not the name the preview asked for;
    6. moves the run from `imported` to `undone` with a compare-and-set
       update (`Kanban.Imports.Queries.transition_run/3`), so of two Undo
       clicks one wins and the other gets `:stale`;
    7. enqueues the refresh of the daily throughput the import wrote, and the
       forecasts of the targets that had a goal on one of the boards
       (`Kanban.Imports.ThroughputRefresh.enqueue_undo/2`), while the links
       and the goals that name them are still there. Both jobs exist only once
       the undo commits;
    8. deletes the run's `import_source_links` (through its rewrites) and
       `import_task_links` rows (the review's H3: a link left behind would
       make a re-import of the same scope write nothing), then each board
       the run created and everything on it, through
       `Kanban.LegalHolds.Enforcement.guard/2`, so a hold placed since step 2
       still refuses the whole undo with `:legal_hold`. No other board is
       touched.
       The files copied onto the tasks and the source files the rewrites
       still hold go with their board, and the `AFTER DELETE` trigger of each
       table queues their blobs for removal
       (`Kanban.Attachments.BlobDeletion`). Nothing is queued to copy them
       again, and a retry of the failed ones finds the run undone;
    9. purges what is left of the run's staging, deletes what its report kept
       of it (`Kanban.Imports.Report.Ledger`) and its archive
       (`Kanban.Imports.Archive`), whose file is then queued for removal in
       the same way, and writes the `import_run_undone` audit row.

  After commit, and only then, the run's page is told the run moved, each
  deleted board's page is told it changed, and `[:kanban, :import,
  :run_undone]` and `[:kanban, :board, :deleted]` go out. No notification,
  email, push or webhook is sent.

  A refusal for a legal hold rolls all of that back, the cancelled jobs
  included, and is then recorded on the run and in the audit log
  (`Kanban.Imports.Undo.Refusal.refuse/4`).
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.AuditLog
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardTelemetry
  alias Kanban.Imports
  alias Kanban.Imports.AccountLocks
  alias Kanban.Imports.Archive
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Report.Ledger
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Run
  alias Kanban.Imports.RunBoard
  alias Kanban.Imports.SourceLink
  alias Kanban.Imports.Staging
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.ThroughputRefresh
  alias Kanban.Imports.Undo.Changes
  alias Kanban.Imports.Undo.Locks
  alias Kanban.Imports.Undo.Refusal
  alias Kanban.Imports.Workers.AttachmentWorker
  alias Kanban.Imports.Workers.FetchWorker
  alias Kanban.Imports.Workers.ImportWorker
  alias Kanban.Imports.Workers.RewriteFileWorker
  alias Kanban.Imports.Workers.TaskFileWorker
  alias Kanban.LegalHolds.Enforcement
  alias Kanban.Repo
  alias Kanban.Telemetry.AfterCommit
  alias Kanban.Workspaces.Workspace

  @source :jira_cloud

  @workers [ImportWorker, FetchWorker, AttachmentWorker, RewriteFileWorker, TaskFileWorker]

  @typedoc """
  What the confirmation shows: the boards the run created, what has changed
  on them in Stride since, and the name to type when anything has (nil when
  nothing has).
  """
  @type preview :: %{
          boards: [Changes.board()],
          changes: Changes.counts(),
          confirm_name: String.t() | nil
        }

  @typedoc "Why an undo did not happen, beyond a run error."
  @type error :: Imports.run_error() | :confirmation_required | :legal_hold

  @doc """
  What undoing `run` would delete, for the confirmation: see the moduledoc.

  Returns `{:ok, preview}`, `{:error, :invalid_transition}` for a run that
  is not `imported`, or `{:error, :not_found}` when the scope may not undo
  imports into the run's workspace now. Writes nothing.
  """
  @spec preview(Scope.t() | nil, Run.t()) ::
          {:ok, preview()} | {:error, :invalid_transition | :not_found}
  def preview(scope, %Run{} = run) do
    with :ok <- imported(run),
         {:ok, fresh, workspace} <- visible(scope, run),
         true <- Imports.can_import?(fresh, workspace) || {:error, :not_found} do
      {:ok, build_preview(run)}
    end
  end

  @doc """
  Undoes the import of an `imported` run: see the moduledoc.

  Returns `{:ok, run}` with the run now `undone`, or `{:error, reason}`:
  `:confirmation_required` when Stride-side changes were made and
  `:confirm_name` does not match the preview's `confirm_name`, `:legal_hold`
  when a board is under a legal hold (nothing is cancelled or deleted, and the
  refusal is recorded), or a run error
  (`t:Kanban.Imports.run_error/0`: a refusal, `:invalid_transition` for a run
  that is not `imported`, `:stale` when another request moved it first, or
  `:workspace_archived`). Options: `:surface` (default `:context`) and
  `:confirm_name`.
  """
  @spec undo(Scope.t() | nil, Run.t(), keyword()) :: {:ok, Run.t()} | {:error, error()}
  def undo(scope, %Run{} = run, opts \\ []) do
    with :ok <- imported(run),
         {:ok, actor, workspace} <- rights(scope, run, opts) do
      transact_undo(run, actor, workspace, opts)
    end
  end

  defp transact_undo(run, actor, workspace, opts) do
    fn -> undo_locked(run, actor, workspace, opts) end
    |> in_transaction()
    |> settle(run, actor, workspace)
  end

  # After the transaction: a refusal written inside it would roll back with it.
  defp settle({:ok, undone}, _run, _actor, _workspace) do
    Fetch.broadcast(undone)
    {:ok, undone}
  end

  defp settle({:error, {:held, _refusal} = held}, run, actor, workspace),
    do: Refusal.refuse(held, run, actor, workspace)

  defp settle({:error, :legal_hold}, run, actor, workspace),
    do: Refusal.refuse(:legal_hold, run, actor, workspace)

  defp settle({:error, _reason} = error, _run, _actor, _workspace), do: error

  defp imported(%Run{status: :imported}), do: :ok
  defp imported(_run), do: {:error, :invalid_transition}

  defp visible(scope, run) do
    case Imports.reload(scope, run.workspace_id) do
      {:ok, fresh, workspace} -> {:ok, fresh, workspace}
      {:error, _unreachable} -> {:error, :not_found}
    end
  end

  defp rights(scope, run, opts) do
    with {:ok, fresh, workspace} <- Imports.reload(scope, run.workspace_id),
         :ok <-
           Imports.authorize(fresh, workspace, :undo,
             surface: Keyword.get(opts, :surface, :context),
             run_id: run.id
           ) do
      {:ok, fresh.user, workspace}
    end
  end

  defp build_preview(run) do
    boards = Changes.boards(run)
    changes = Changes.counts(run, Enum.map(boards, & &1.id))
    %{boards: boards, changes: changes, confirm_name: confirm_name(boards, changes)}
  end

  defp confirm_name([%{name: name} | _rest], changes) do
    if Changes.any?(changes), do: name
  end

  defp confirm_name([], _changes), do: nil

  defp undo_locked(run, actor, workspace, opts) do
    with :ok <- lock_accounts(run, workspace),
         {:ok, locked} <- lock_imported(run),
         :ok <- Refusal.check_holds(locked, actor),
         :ok <- stop_work(locked),
         preview = build_preview(locked),
         :ok <- confirmed(preview, Keyword.get(opts, :confirm_name)) do
      remove(locked, preview.boards, actor, workspace)
    end
  end

  # The compare-and-set first, then the deletes, under the locks already held.
  defp remove(locked, boards, actor, workspace) do
    with {:ok, undone} <- Queries.transition_run(locked, :undone),
         :ok <- ThroughputRefresh.enqueue_undo(undone, boards),
         :ok <- delete_links(undone),
         :ok <- delete_boards(boards, actor),
         :ok <- delete_jira_data(undone) do
      audit(undone, actor, workspace, boards)
      {:ok, undone}
    end
  end

  defp delete_jira_data(undone) do
    with {:ok, _purged} <- Staging.purge(undone),
         {:ok, _kept} <- Ledger.delete(undone),
         {:ok, _archives} <- Archive.delete(undone),
         do: :ok
  end

  defp lock_accounts(%Run{id: run_id}, workspace) do
    rewrites = from(r in Rewrite, where: r.run_id == ^run_id)
    boards = from(b in RunBoard, where: b.run_id == ^run_id, select: b.board_id)

    AccountLocks.lock(workspace, rewrites, Repo.all(boards))
  end

  defp lock_imported(run) do
    case Queries.lock_run(run.workspace_id, run.id) do
      %Run{status: :imported} = locked -> {:ok, locked}
      %Run{} -> {:error, :stale}
      nil -> {:error, :stale}
    end
  end

  # Steps 3 and 4 of the moduledoc: a sign-off the lock waited for enqueued a
  # job after the first cancel.
  defp stop_work(run) do
    with :ok <- cancel_jobs(run),
         :ok <- Locks.boards(run),
         :ok <- Locks.rewrites(run),
         :ok <- cancel_jobs(run),
         do: Locks.contents(run)
  end

  # Inside the transaction: a job cancelled here stays cancelled only if the
  # undo commits.
  defp cancel_jobs(%Run{id: run_id}) do
    workers = Enum.map(@workers, &Oban.Worker.to_string/1)

    from(j in Oban.Job,
      where: j.worker in ^workers and fragment("(?->>'run_id')::bigint", j.args) == ^run_id
    )
    |> Oban.cancel_all_jobs()

    :ok
  end

  defp confirmed(%{confirm_name: nil}, _typed), do: :ok

  defp confirmed(%{confirm_name: name}, typed) when is_binary(typed) do
    if String.trim(typed) == name, do: :ok, else: {:error, :confirmation_required}
  end

  defp confirmed(_preview, _typed), do: {:error, :confirmation_required}

  defp delete_links(%Run{id: run_id}) do
    rewrite_ids = from(r in Rewrite, where: r.run_id == ^run_id, select: r.id)

    from(s in SourceLink, where: s.rewrite_id in subquery(rewrite_ids))
    |> Repo.delete_all()

    from(l in TaskLink, where: l.run_id == ^run_id)
    |> Repo.delete_all()

    :ok
  end

  defp delete_boards(boards, %User{} = actor) do
    Enum.reduce_while(boards, :ok, fn %{id: id}, :ok ->
      case delete_board(id, actor) do
        {:ok, _board} -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp delete_board(board_id, actor) do
    board_id
    |> Refusal.context(actor)
    |> Enforcement.guard(fn -> Repo.delete(%Board{id: board_id}) end)
    |> tap(&after_board_deleted(&1, actor))
  end

  defp after_board_deleted({:ok, %Board{id: board_id}} = result, actor) do
    AfterCommit.defer(fn ->
      BoardTelemetry.deleted(result, actor)

      Phoenix.PubSub.broadcast(
        Kanban.PubSub,
        "board:#{board_id}",
        {Kanban.Boards, :members_changed, board_id}
      )
    end)
  end

  defp after_board_deleted(_refused, _actor), do: :ok

  defp audit(%Run{} = run, %User{id: user_id}, %Workspace{} = workspace, boards) do
    board_count = length(boards)
    task_count = boards |> Enum.map(& &1.task_count) |> Enum.sum()

    :ok =
      AuditLog.event(:import_run_undone,
        user_id: user_id,
        organization_id: workspace.organization_id,
        workspace_id: workspace.id,
        run_id: run.id,
        board_count: board_count,
        task_count: task_count
      )

    AfterCommit.defer(fn ->
      Kanban.Telemetry.emit(
        [:kanban, :import, :run_undone],
        %{count: 1, boards: board_count, tasks: task_count},
        %{source: @source, run_id: run.id}
      )
    end)
  end

  defp in_transaction(fun),
    do: AfterCommit.after_commit(fn -> Repo.transact(fun, timeout: :infinity) end)
end
