defmodule Kanban.Imports.Rebuild do
  @moduledoc """
  **Rebuild bundle**: builds the bundle of a rewrite again from the run's
  staging, with the run's mapping as it is now
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 4 and 17).

  `rebuild/3` moves a `pending` or `drafted` rewrite to `preparing`, writes
  the `import_rewrite_rebuilt` audit row and enqueues
  `Kanban.Imports.Workers.RewriteFileWorker`, which copies any file the
  rewrite does not hold yet and freezes the new bundle in place of the old
  one. While that runs the rewrite API answers `:not_ready`, and a draft
  written from the old bundle is refused.

  The draft is kept. A rewrite that was `drafted` returns to `drafted` with
  its draft marked `stale` when the bundle has changed, and cannot be signed
  off until every new source id is covered or dropped
  (`Kanban.Imports.Rewrite.KeptDraft`). One that was `pending` returns to
  `pending`, with the draft and the note of a **Send back** if it has them.

  The group is read from staging before anything changes, so a rewrite whose
  issues are gone, cannot be read or no longer need a rewrite keeps the
  bundle it has. The job reads it again; when that has become true meanwhile,
  such as when the daily purge took the staging in between, it returns the
  rewrite to the bundle it had. Nothing is asked of Jira again but files.
  """

  import Ecto.Query, only: [from: 2, lock: 2]

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.Imports
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Review
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Freeze
  alias Kanban.Imports.Run
  alias Kanban.Imports.Workers.RewriteFileWorker
  alias Kanban.Repo
  alias Kanban.Telemetry.AfterCommit

  # The run statuses a bundle is built in.
  @rebuildable [:importing, :imported]

  @typedoc """
  Why a rebuild was refused: a run error (`t:Kanban.Imports.run_error/0`),
  where `:stale` means the rewrite moved, was drafted or had its bundle built
  again since the page loaded it, or its run was undone, and
  `:invalid_transition` that it is being built or is final; `:group_missing`
  when the staging no longer holds its issues (it is deleted 14 days after
  the import); `:undecodable` when one of them cannot be read back; or
  `:nothing_to_rewrite` when none of them needs a rewrite any more.
  """
  @type error ::
          Imports.run_error()
          | :group_missing
          | :undecodable
          | :nothing_to_rewrite

  @doc """
  Whether a run in `status` can have its rewrites' bundles built again. The
  agent's drafts are taken only once the run is `:imported`.
  """
  @spec run_open?(Run.status()) :: boolean()
  def run_open?(status), do: status in @rebuildable

  @doc """
  Has the bundle of `seen`, the rewrite the page loaded with its run, built
  again; see the moduledoc. The caller's role is read again now
  (`Kanban.Imports.Review.rights/3`). Returns `{:ok, rewrite}`, now
  `preparing`, or `{:error, reason}` with nothing changed. Options:
  `:surface` (default `:context`).
  """
  @spec rebuild(Scope.t() | nil, Rewrite.t(), keyword()) ::
          {:ok, Rewrite.t()} | {:error, error()}
  def rebuild(scope, %Rewrite{run: %Run{} = run} = seen, opts \\ []) do
    with {:ok, actor, workspace} <- Review.rights(scope, run, opts),
         {:ok, run} <- rebuildable_run(workspace, seen),
         do: in_transaction(fn -> move_audited(run, seen, workspace, actor) end)
  end

  defp in_transaction(fun), do: AfterCommit.after_commit(fn -> Repo.transact(fun) end)

  defp move_audited(run, seen, workspace, actor) do
    with {:ok, moved} <- move(run, seen) do
      :ok = audit(moved, workspace, actor)
      {:ok, moved}
    end
  end

  # The run as it is now, when `seen` still holds and its group can be built.
  defp rebuildable_run(workspace, seen) do
    with {:ok, run} <- current_run(workspace, seen.run),
         {:ok, rewrite} <- run |> stored(seen) |> current(seen),
         :ok <- check_group(run, rewrite),
         do: {:ok, run}
  end

  # The mapping and the status the bundle is built by are the run's as they
  # are now, not as the page loaded them.
  defp current_run(workspace, %Run{id: run_id}) do
    case Queries.get_run(workspace, run_id) do
      %Run{status: status} = run when status in @rebuildable -> {:ok, run}
      _undone_or_gone -> {:error, :stale}
    end
  end

  # The group was read outside the transaction, so the run and the rewrite are
  # checked again under their locks, the run first, as Undo takes them: of two
  # people pressing Rebuild, one wins.
  defp move(run, seen) do
    with :ok <- hold_run(run),
         {:ok, locked} <- run |> stored(seen) |> lock("FOR UPDATE") |> current(seen),
         {:ok, moved} <- Queries.transition_rewrite(locked, :preparing),
         {:ok, _job} <- RewriteFileWorker.enqueue(moved) do
      :ok = Review.broadcast_updated(moved)
      {:ok, moved}
    end
  end

  # Undo locks the run FOR UPDATE, which this waits for and then holds off.
  defp hold_run(%Run{id: run_id}) do
    from(r in Run,
      where: r.id == ^run_id and r.status in @rebuildable,
      select: true,
      lock: "FOR KEY SHARE"
    )
    |> Repo.one()
    |> case do
      true -> :ok
      nil -> {:error, :stale}
    end
  end

  defp audit(moved, workspace, actor) do
    AuditLog.event(:import_rewrite_rebuilt,
      user_id: actor.id,
      organization_id: workspace.organization_id,
      workspace_id: workspace.id,
      run_id: moved.run_id,
      rewrite_id: moved.id
    )
  end

  defp stored(%Run{id: run_id}, %Rewrite{id: id}),
    do: from(r in Rewrite, where: r.id == ^id and r.run_id == ^run_id)

  # The rewrite as it is now, when that is still what the page showed.
  defp current(query, seen) do
    case Repo.one(query) do
      %Rewrite{} = rewrite -> check_seen(rewrite, seen)
      nil -> {:error, :stale}
    end
  end

  defp check_seen(rewrite, seen) do
    cond do
      version(rewrite) != version(seen) -> {:error, :stale}
      Rewrite.allowed?(rewrite.status, :preparing) -> {:ok, rewrite}
      true -> {:error, :invalid_transition}
    end
  end

  defp version(%Rewrite{} = rewrite),
    do: {rewrite.status, rewrite.draft_sha256, rewrite.bundle_sha256}

  defp check_group(run, rewrite) do
    case Freeze.load(run, rewrite) do
      {:ok, %{rewrite: []}} -> {:error, :nothing_to_rewrite}
      {:ok, _group} -> :ok
      {:error, _code} = error -> error
    end
  end
end
