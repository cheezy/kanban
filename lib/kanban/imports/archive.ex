defmodule Kanban.Imports.Archive do
  @moduledoc """
  The Jira data archive: everything a run fetched, in one gzip file of JSON
  lines, which outlives the run's staging
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 4, 16.1 and 17). It is
  what **Download all Jira data** on the run page sends.

  ## Written once, at the end of the fetch

  `store/2` is the fetch job's last step. Staging then holds every page, also
  those an earlier attempt of the job fetched, and nothing has purged it yet.
  It is never built later: after a purge there is nothing to build it from,
  and a run fetched before archives existed has none.

    1. `Kanban.Imports.Archive.Builder` writes the staged issues to a file,
       without what a restricted Jira comment hides
       (`Kanban.Imports.Archive.Line`).
    2. The file is stored under a new key, covered by a pending tombstone
       (`Kanban.Attachments.PendingBlob`), so an attempt killed at any point
       leaves nothing behind for good.
    3. In one transaction the run moves to `fetched` and its row
       (`Kanban.Imports.RunArchive`) is inserted. So a run cancelled
       meanwhile has no archive, and a `fetched` run always has its own. Of
       two attempts that overlap the first to commit wins; the other discards
       only the file it stored itself.

  When the file cannot be written or stored the run stays `fetching` and the
  job tries again; it never goes on without the archive. The file counts in
  the Organization's storage (`Kanban.Attachments.Usage`), but a full quota
  does not refuse it.

  ## How long it is kept

  Until the import is undone, whatever happens to staging: `delete/1` runs in
  the transaction that cancels, fails or undoes the run, and `purge_ended/0`
  is the daily sweep of any such run it missed. The `AFTER DELETE` trigger of
  the table queues the file for removal.

  ## Who may download it

  `fetch_for_download/2` re-reads the person's account and role on every
  request and asks `Kanban.Imports.Policy`; having started the import gives
  nobody a right to it. `record_downloaded/1` writes the
  `import_archive_downloaded` audit row.
  """

  import Ecto.Query, only: [from: 2, where: 3]

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Attachments.PendingBlob
  alias Kanban.Attachments.Storage
  alias Kanban.AuditLog
  alias Kanban.Imports
  alias Kanban.Imports.Archive.Builder
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Run
  alias Kanban.Imports.RunArchive
  alias Kanban.Repo
  alias Kanban.Telemetry.AfterCommit
  alias Kanban.Workspaces.Workspace

  # An archive can be hundreds of megabytes, far more than any attachment. At
  # most three tries of this fit in the fetch job's 30 minutes.
  @upload_timeout to_timeout(minute: 5)
  @content_type "application/gzip"
  # A run that ended in one of these keeps no archive.
  @ended [:failed, :cancelled, :undone]

  @typedoc "A run's archive, and who may download it for which workspace."
  @type access :: %{archive: RunArchive.t(), user: User.t(), workspace: Workspace.t()}

  @doc """
  Builds and stores the archive of `run`, then calls `move` and inserts the
  row in one transaction. `move` moves the run on and returns `{:ok, run}`;
  its error is returned as it is, and leaves no archive.

  `{:error, :archive_unavailable}` means the file could not be written or
  stored, or staging changed meanwhile: worth another attempt.
  """
  @spec store(Run.t(), (-> {:ok, Run.t()} | {:error, reason})) ::
          {:ok, Run.t()} | {:error, reason | :archive_unavailable}
        when reason: term()
  def store(%Run{} = run, move) when is_function(move, 0),
    do: Builder.with_file(run, &store_file(run, move, &1))

  defp store_file(run, move, built) do
    key = "imports/#{run.id}/#{Ecto.UUID.generate()}"
    PendingBlob.park!(key)

    opts = [content_type: @content_type, request_timeout: @upload_timeout]

    case Storage.put(key, {:file, built.path}, opts) do
      :ok ->
        run |> commit(move, built, key) |> discard_on_error(key)

      # The store may still finish a put that timed out here.
      {:error, _reason} ->
        PendingBlob.abandon(key)
        {:error, :archive_unavailable}
    end
  end

  defp discard_on_error({:ok, _moved} = result, _key), do: result

  defp discard_on_error({:error, _reason} = error, key) do
    PendingBlob.discard(key)
    error
  end

  # The move locks the run's row, and staging a page takes that lock first,
  # so nothing is staged between the check and the commit.
  defp commit(run, move, built, key) do
    AfterCommit.after_commit(fn ->
      Repo.transact(fn ->
        with {:ok, moved} <- move.(),
             :ok <- still_whole(run, built),
             {:ok, _archive} <- insert(run, built, key),
             :ok <- release(key) do
          {:ok, moved}
        end
      end)
    end)
  end

  defp still_whole(run, built) do
    if Builder.unchanged?(run, built), do: :ok, else: {:error, :archive_unavailable}
  end

  defp insert(run, built, key) do
    %RunArchive{run_id: run.id}
    |> RunArchive.create_changeset(Map.put(built, :storage_key, key))
    |> Repo.insert()
    |> case do
      {:ok, archive} -> {:ok, archive}
      {:error, _changeset} -> {:error, :archive_unavailable}
    end
  end

  defp release(key) do
    case PendingBlob.release(key) do
      :ok -> :ok
      {:error, :storage_unavailable} -> {:error, :archive_unavailable}
    end
  end

  @doc "The archive of `run`, or nil. The caller has loaded the run for its own scope."
  @spec get(Run.t()) :: RunArchive.t() | nil
  def get(%Run{id: run_id}), do: Repo.get_by(RunArchive, run_id: run_id)

  @doc """
  Deletes the archive of `run`, if it has one, and returns how many rows went.
  For the transaction that ends the run.
  """
  @spec delete(Run.t()) :: {:ok, non_neg_integer()}
  def delete(%Run{id: run_id}) do
    {count, _rows} = RunArchive |> where([a], a.run_id == ^run_id) |> Repo.delete_all()
    {:ok, count}
  end

  @doc """
  Deletes the archive of every failed, cancelled or undone run, and returns
  how many went. An imported run keeps its own until it is undone.
  """
  @spec purge_ended() :: non_neg_integer()
  def purge_ended do
    ended = from(r in Run, where: r.status in ^@ended, select: r.id)

    {count, _rows} =
      RunArchive |> where([a], a.run_id in subquery(ended)) |> Repo.delete_all()

    count
  end

  @doc """
  The archive of the run `run_id` for a download by the scope's user.

  The run must be in the scope's destination workspace and not have failed,
  been cancelled or been undone, and the user, read again from the database,
  must be allowed to see it there (`Kanban.Imports.Policy`, the `:view`
  action). Everything else is `{:error, :not_found}`, so a refused person
  cannot tell whether a run exists. A person who still reaches the workspace
  but may not import into it leaves an audit row of the refusal.
  """
  @spec fetch_for_download(Scope.t() | nil, integer()) :: {:ok, access()} | {:error, :not_found}
  def fetch_for_download(scope, run_id) when is_integer(run_id) do
    with %Run{} = run <- destination_run(scope, run_id),
         {:ok, user, workspace} <- viewer(scope, run),
         %RunArchive{} = archive <- get(run) do
      {:ok, %{archive: archive, user: user, workspace: workspace}}
    else
      _refused -> {:error, :not_found}
    end
  end

  defp destination_run(scope, run_id) do
    with %Workspace{} = destination <- Imports.destination_workspace(scope),
         %Run{status: status} = run when status not in @ended <-
           Queries.get_run(destination, run_id) do
      run
    else
      _none_or_ended -> nil
    end
  end

  defp viewer(scope, run) do
    with {:ok, fresh, workspace} <- Imports.reload(scope, run.workspace_id),
         :ok <-
           Imports.authorize(fresh, workspace, :view, surface: :controller, run_id: run.id),
         do: {:ok, fresh.user, workspace}
  end

  @doc "Writes the audit row of a download, once the file is open."
  @spec record_downloaded(access()) :: :ok
  def record_downloaded(%{archive: archive, user: user, workspace: workspace}) do
    AuditLog.event(:import_archive_downloaded,
      user_id: user.id,
      organization_id: workspace.organization_id,
      workspace_id: workspace.id,
      run_id: archive.run_id
    )
  end
end
