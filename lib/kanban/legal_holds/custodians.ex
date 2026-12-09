defmodule Kanban.LegalHolds.Custodians do
  @moduledoc """
  Records who wrote held content when their account is deleted
  (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §6.7, D5).

  Deleting an account clears its author columns on held boards, so before the
  user row goes each account-deletion path calls `record_removed/1` inside
  its deleting transaction. It writes one `legal_hold_custodian_removed`
  audit event for every Organization with at least one active hold that the
  person belongs to: their current membership and, for a managed account,
  the managing Organization, which a SCIM-deprovisioned account still has
  after its membership row is gone.

  The event carries no `user_id`: the actor link would be cleared with the
  account, so `removed_user_id` keeps the id in the metadata. The name and
  email stay in the audit row only; `Kanban.AuditLog` keeps both out of
  telemetry and out of the log line. A hold never blocks the deletion.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Accounts.User
  alias Kanban.AuditLog
  alias Kanban.LegalHolds.LegalHold
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Repo

  @doc """
  Writes one `legal_hold_custodian_removed` event per Organization with an
  active hold that `user` belongs to, and nothing when there is none. Call it
  inside the deleting transaction, before the user row is deleted. Takes no
  scope: only the account-deletion paths call it.
  """
  @spec record_removed(User.t()) :: :ok
  def record_removed(%User{} = user) do
    user.id
    |> held_organization_ids()
    |> Enum.each(&record(user, &1))
  end

  # Membership and the managing Organization are both read from the database,
  # under the deleting transaction, so a stale struct can't miss either.
  defp held_organization_ids(user_id) do
    member_of =
      from(m in OrganizationMember, where: m.user_id == ^user_id, select: m.organization_id)

    managed_by =
      from(u in User, where: u.id == ^user_id, select: u.managed_by_organization_id)

    from(h in LegalHold,
      where:
        is_nil(h.released_at) and
          (h.organization_id in subquery(member_of) or
             h.organization_id in subquery(managed_by)),
      distinct: true,
      order_by: h.organization_id,
      select: h.organization_id
    )
    |> Repo.all()
  end

  defp record(user, organization_id) do
    AuditLog.event(:legal_hold_custodian_removed,
      organization_id: organization_id,
      removed_user_id: user.id,
      removed_user_name: user.name,
      email: user.email
    )
  end
end
