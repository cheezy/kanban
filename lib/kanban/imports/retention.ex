defmodule Kanban.Imports.Retention do
  @moduledoc """
  What the import keeps, and for how long
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 5.3 and 17), applied
  by `Kanban.Imports.Workers.CleanupWorker`.

    * `purge_staging/2` deletes the staged items of a run imported more than
      `keep_days` ago, unless a rewrite's bundle is being built from them
      (`Kanban.Imports.Staging.expired_runs/1`), and of any failed, cancelled
      or undone run. What the report of an imported run counts is kept, in the
      same transaction (`Kanban.Imports.Report.Ledger`), so neither goes
      without the other.
    * `purge_failed_reports/2` deletes what the report of a failed run counts,
      once it is `keep_days` old. That run has no board, so there is no undo to
      delete it.
    * `purge_archives/0` deletes the Jira data archive of any failed,
      cancelled or undone run (`Kanban.Imports.Archive.purge_ended/0`). Every
      other archive is kept, whatever its age.
    * `expire_credentials/2` deletes the stored API token of every connection
      not used for `idle_days`, keeping the connection, and writes one
      `import_connection_deleted` audit event per connection with reason
      `expired` and no user: Stride did it. The token is never loaded.
  """

  alias Kanban.AuditLog
  alias Kanban.Imports.Archive
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Report.Ledger
  alias Kanban.Imports.Run
  alias Kanban.Imports.Staging
  alias Kanban.Repo
  alias Kanban.Telemetry.AfterCommit

  require Logger

  @doc """
  Purges the staging runs no longer need; returns the rows deleted.

  Each imported run is purged in a transaction of its own. One that fails keeps
  its staging for the next day and does not stop the others.
  """
  @spec purge_staging(DateTime.t(), pos_integer()) :: non_neg_integer()
  def purge_staging(%DateTime{} = now, keep_days) when is_integer(keep_days) and keep_days > 0 do
    cutoff = DateTime.add(now, -keep_days, :day)
    imported = cutoff |> Staging.expired_runs() |> Enum.map(&purge_imported(&1, cutoff))

    Enum.sum(imported) + Staging.purge_ended()
  end

  # A run with every issue it fetched can take longer than the 15 seconds a
  # transaction gets by default.
  defp purge_imported(%Run{} = run, cutoff) do
    {:ok, count} = Repo.transact(fn -> purge_locked(run, cutoff) end, timeout: :infinity)
    count
  rescue
    # The run and the kind of error only: its message can hold Jira text.
    error ->
      Logger.error("Jira import run #{run.id}: staging not purged: #{inspect(error.__struct__)}")
      0
  end

  # Read again under the lock: the run may have been undone, or a rewrite of it
  # sent to be rebuilt, since it was listed.
  defp purge_locked(run, cutoff) do
    with %Run{} = locked <- Queries.lock_run(run.workspace_id, run.id),
         true <- Staging.expired?(locked, cutoff),
         {:ok, _kept} <- Ledger.write(locked) do
      Staging.purge(locked)
    else
      _gone_or_needed -> {:ok, 0}
    end
  end

  @doc """
  Deletes what the reports of failed runs keep once it is `keep_days` old;
  returns the rows deleted.
  """
  @spec purge_failed_reports(DateTime.t(), pos_integer()) :: non_neg_integer()
  def purge_failed_reports(%DateTime{} = now, keep_days)
      when is_integer(keep_days) and keep_days > 0,
      do: now |> DateTime.add(-keep_days, :day) |> Ledger.purge_failed()

  @doc "Deletes the archives of runs that ended without an import; returns how many."
  @spec purge_archives() :: non_neg_integer()
  def purge_archives, do: Archive.purge_ended()

  @doc """
  Deletes the credentials idle for `idle_days` and audits each; returns how
  many it deleted.
  """
  @spec expire_credentials(DateTime.t(), pos_integer()) :: non_neg_integer()
  def expire_credentials(%DateTime{} = now, idle_days)
      when is_integer(idle_days) and idle_days > 0 do
    cutoff = DateTime.add(now, -idle_days, :day)

    {:ok, count} =
      AfterCommit.after_commit(fn ->
        Repo.transact(fn ->
          expired = Queries.expire_idle_credentials(cutoff)
          Enum.each(expired, &audit_expiry/1)
          {:ok, length(expired)}
        end)
      end)

    count
  end

  defp audit_expiry(%{id: id, workspace_id: workspace_id, organization_id: organization_id}) do
    :ok =
      AuditLog.event(:import_connection_deleted,
        organization_id: organization_id,
        workspace_id: workspace_id,
        connection_id: id,
        reason: "expired"
      )
  end
end
