defmodule Kanban.Imports.Retention do
  @moduledoc """
  What the import keeps, and for how long
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 5.3 and 17), applied
  by `Kanban.Imports.Workers.CleanupWorker`.

    * `purge_staging/2` deletes the staged items of a run imported more than
      `keep_days` ago, unless a rewrite's bundle is being built from them, and
      of any failed, cancelled or undone run
      (`Kanban.Imports.Staging.purge_expired/1`).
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
  alias Kanban.Imports.Staging
  alias Kanban.Repo
  alias Kanban.Telemetry.AfterCommit

  @doc "Purges the staging runs no longer need; returns the rows deleted."
  @spec purge_staging(DateTime.t(), pos_integer()) :: non_neg_integer()
  def purge_staging(%DateTime{} = now, keep_days) when is_integer(keep_days) and keep_days > 0,
    do: now |> DateTime.add(-keep_days, :day) |> Staging.purge_expired()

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
