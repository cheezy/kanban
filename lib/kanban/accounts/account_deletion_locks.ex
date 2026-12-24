defmodule Kanban.Accounts.AccountDeletionLocks do
  @moduledoc """
  The locks a transaction that deletes an account takes before it locks the
  user row: `Kanban.Accounts.AccountDeletion`, and the site admin's delete in
  `Kanban.Accounts.AdminManagement`.

  Account deletions run one at a time. Deleting a user clears them from every
  row that names them, on any board, and can give their boards to other people,
  so two deletions could each hold a row the other needs next, and Postgres
  would abort one with `40P01`. No order of row locks rules that out for all of
  those rows, so the first lock is an advisory one that every deletion takes.

  Account deletion, board deletion (`Kanban.Boards.DeletionLocks`), Undo import
  and SCIM deprovisioning then lock in one order: invitations, Organizations,
  users, boards. One that locked a user first and their Organization or
  invitations later could deadlock with another in the same way.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Accounts.User
  alias Kanban.Organizations.MembershipWrites
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Repo
  alias Kanban.Workspaces
  alias Kanban.Workspaces.Invitation
  alias Kanban.Workspaces.InvitationRevocation

  @lock_key "account_deletion"

  @doc """
  Inside the transaction that deletes `user`, before any other lock: waits for
  any other account deletion to end, then locks

    1. the invitations the deletion changes: the ones they sent or registered
       through, and the ones into their personal workspace or to its boards;
    2. the Organization they belong to and the one that manages their account,
       where the deletion can write an audit row
       (`Kanban.LegalHolds.record_custodian_removed/1`). A token mint, an
       org-admin check and SCIM deprovisioning lock an Organization before the
       user row too.
  """
  @spec lock(User.t()) :: :ok
  def lock(%User{id: user_id} = user) do
    Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [@lock_key])
    :ok = InvitationRevocation.lock([naming(user_id), Workspaces.personal_invitations(user)])

    # Organizations are never deleted, so each row is there to lock.
    for id <- organization_ids(user_id), do: :ok = MembershipWrites.lock_organization(id)
    :ok
  end

  defp naming(user_id) do
    from(i in Invitation, where: i.invited_by_id == ^user_id or i.registered_user_id == ^user_id)
  end

  defp organization_ids(user_id) do
    managed_by =
      from(u in User,
        where: u.id == ^user_id and not is_nil(u.managed_by_organization_id),
        select: u.managed_by_organization_id
      )

    from(m in OrganizationMember,
      where: m.user_id == ^user_id,
      select: m.organization_id,
      union: ^managed_by
    )
    |> Repo.all()
    |> Enum.sort()
  end
end
