defmodule Kanban.LegalHolds.HeldDataExport do
  @moduledoc """
  Export held data: an org-admin's export of everything a legal hold covers
  (W2883, `docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` sections 6.5, 8,
  9.5 and 11.2, D8 and D19), behind `Kanban.LegalHolds.export_held_data/2`
  and `Kanban.LegalHolds.list_held_data_exports/2`.

  A request starts one workspace export (`Kanban.Workspaces.Export`) for every
  workspace the hold covers now, limited to the hold's board for a board hold
  and taking every board otherwise, each in the export slot of that workspace
  and hold. The workspaces and boards are worked out here from the hold, never
  taken from the caller. It is all or nothing, in one transaction holding the
  Organization and hold row locks: if this hold already has a pending or
  running export of any of them, nothing starts and the refusal names that
  workspace. A released hold can still be exported, since its revisions stay
  30 days after the release.

  Each request records one `legal_hold_export_requested` audit event,
  however many workspaces it covers, with the hold, workspace and board ids
  only — never the matter name or reason.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.LegalHolds.Access
  alias Kanban.LegalHolds.Coverage
  alias Kanban.LegalHolds.LegalHold
  alias Kanban.Repo
  alias Kanban.Telemetry.AfterCommit
  alias Kanban.Workspaces.Export
  alias Kanban.Workspaces.Export.WorkspaceExport
  alias Kanban.Workspaces.Workspace

  @type error ::
          :unauthorized
          | :not_found
          | :nothing_to_export
          | :export_failed
          | {:already_running, Workspace.t()}

  @doc """
  Starts an export of `hold_id`'s data for the scope's Organization.

  Returns `{:ok, exports}`, one pending export per covered workspace, or
  `{:error, reason}`: `:unauthorized` unless the scope's user is an enabled
  org-admin, `:not_found` for a hold outside their Organization,
  `:nothing_to_export` when the hold covers no workspace,
  `{:already_running, workspace}` when this hold's export of `workspace` is
  still pending or running, or `:export_failed`.
  """
  @spec request(Scope.t() | nil, term()) :: {:ok, [WorkspaceExport.t()]} | {:error, error()}
  def request(scope, hold_id) do
    with {:ok, actor, organization_id} <- Access.authorize(scope),
         {:ok, exports} <- in_transaction(fn -> start(actor, organization_id, hold_id) end) do
      Export.broadcast_exports(exports)
      {:ok, exports}
    end
  end

  # The rights are read again under the Organization lock, and the hold row is
  # locked too, so two requests for one hold run one after the other.
  defp start(actor, organization_id, hold_id) do
    with :ok <- Access.authorize_locked(actor, organization_id),
         {:ok, hold} <- Access.fetch_hold(organization_id, hold_id, lock: true),
         {:ok, targets} <- targets(organization_id, hold),
         {:ok, exports} <- Export.insert_hold_exports(actor, hold.id, targets) do
      record_requested(actor, hold, targets)
      {:ok, exports}
    end
  end

  defp targets(organization_id, hold) do
    case Coverage.covered_workspaces(organization_id, hold) do
      [] -> {:error, :nothing_to_export}
      targets -> {:ok, targets}
    end
  end

  @doc """
  The hold's exports for the scope's Organization, newest first, with their
  workspace and requester, and the ids of the workspaces the hold covers now:
  `{:ok, %{exports: [...], workspace_ids: [...]}}`, or `{:error, reason}`
  with `:unauthorized` or `:not_found`.
  """
  @spec list(Scope.t() | nil, term()) ::
          {:ok, %{exports: [WorkspaceExport.t()], workspace_ids: [pos_integer()]}}
          | {:error, :unauthorized | :not_found}
  def list(scope, hold_id) do
    with {:ok, _actor, organization_id} <- Access.authorize(scope),
         {:ok, hold} <- Access.fetch_hold(organization_id, hold_id) do
      exports = Export.list_hold_exports(organization_id, hold.id)
      {:ok, %{exports: exports, workspace_ids: workspace_ids(organization_id, hold, exports)}}
    end
  end

  # The workspaces covered now and those an earlier export of the hold came from.
  defp workspace_ids(organization_id, hold, exports) do
    organization_id
    |> Coverage.covered_workspaces(hold)
    |> Enum.map(fn {workspace, _board_ids} -> workspace.id end)
    |> Enum.concat(Enum.map(exports, & &1.workspace_id))
    |> Enum.uniq()
  end

  defp record_requested(actor, %LegalHold{} = hold, targets) do
    AuditLog.event(:legal_hold_export_requested,
      user_id: actor.id,
      organization_id: hold.organization_id,
      hold_id: hold.id,
      workspace_ids: Enum.map(targets, fn {workspace, _board_ids} -> workspace.id end),
      board_ids: Coverage.covered_board_ids(hold.organization_id, hold)
    )
  end

  defp in_transaction(fun), do: AfterCommit.after_commit(fn -> Repo.transact(fun) end)
end
