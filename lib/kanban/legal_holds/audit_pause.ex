defmodule Kanban.LegalHolds.AuditPause do
  @moduledoc """
  Which Organizations' audit retention is paused by a legal hold
  (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §6.8; D6): those with an
  active Organization-wide hold whose `pauses_audit_retention` is set. A
  workspace or board hold can never pause it (the changeset and a database
  check both refuse one), and audit events with no Organization are never
  paused.

  `Kanban.AuditLog.Retention.purge_organization_before/3` and
  `Kanban.AuditLog.purge_before/1` read it, so no caller in the application
  can purge a paused Organization's events. The database purge functions do
  not: they are operator tools.
  """

  import Ecto.Query, warn: false

  alias Kanban.LegalHolds.LegalHold
  alias Kanban.Repo

  @doc "The ids of the Organizations whose audit retention is paused, ordered by id."
  @spec paused_organization_ids() :: [pos_integer()]
  def paused_organization_ids do
    pausing_holds()
    |> distinct(true)
    |> order_by([h], h.organization_id)
    |> select([h], h.organization_id)
    |> Repo.all()
  end

  @doc "True while a legal hold pauses `organization_id`'s audit retention; false for `nil`."
  @spec paused?(pos_integer() | nil) :: boolean()
  def paused?(nil), do: false

  def paused?(organization_id) when is_integer(organization_id) do
    pausing_holds()
    |> where([h], h.organization_id == ^organization_id)
    |> Repo.exists?()
  end

  defp pausing_holds do
    from(h in LegalHold,
      where: is_nil(h.released_at),
      where: h.scope_type == :organization and h.pauses_audit_retention
    )
  end
end
