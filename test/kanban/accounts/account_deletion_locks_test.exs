defmodule Kanban.Accounts.AccountDeletionLocksTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.RowLockHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.AccountDeletionLocks

  describe "lock/1" do
    test "locks the invitations the deletion changes, then both Organizations, in id order" do
      user = user_fixture()
      [managing, member_of] = [organization_fixture(), organization_fixture()]
      organization_member_fixture(member_of, user)

      user =
        user |> Ecto.Changeset.change(managed_by_organization_id: managing.id) |> Repo.update!()

      workspace = org_workspace_fixture(member_of)
      personal = personal_workspace_fixture(user)
      personal_board = board_fixture(user)

      changed = [
        invitation_fixture(workspace, invited_by_id: user.id),
        invitation_fixture(workspace, registered_user_id: user.id),
        invitation_fixture(personal),
        invitation_fixture(workspace, board_id: personal_board.id, board_access: :modify)
      ]

      invitation_fixture(workspace, invited_by_id: user_fixture().id)

      assert row_locks(fn -> AccountDeletionLocks.lock(user) end) ==
               {:ok,
                [
                  {"workspace_invitations", "FOR UPDATE", Enum.map(changed, & &1.id)},
                  {"organizations", "FOR UPDATE", [managing.id]},
                  {"organizations", "FOR UPDATE", [member_of.id]}
                ]}
    end

    test "locks an Organization once when it is both" do
      organization = organization_fixture()
      user = user_fixture()
      organization_member_fixture(organization, user)
      changeset = Ecto.Changeset.change(user, managed_by_organization_id: organization.id)

      assert row_locks(fn -> changeset |> Repo.update!() |> AccountDeletionLocks.lock() end) ==
               {:ok, [{"organizations", "FOR UPDATE", [organization.id]}]}
    end

    test "locks nothing for someone with no invitations and no Organization" do
      user = user_fixture()
      assert row_locks(fn -> AccountDeletionLocks.lock(user) end) == {:ok, []}
    end
  end
end
