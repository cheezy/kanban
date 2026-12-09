defmodule Kanban.LegalHolds.AccessTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures

  alias Kanban.LegalHolds.Access
  alias Kanban.LegalHolds.LegalHold
  alias Kanban.Repo

  setup do
    user = user_fixture()
    organization = organization_fixture()
    hold = legal_hold_fixture(organization, user)
    %{organization: organization, hold: hold}
  end

  describe "fetch_hold/3" do
    test "leaves the reason unloaded by default, with or without the lock", ctx do
      assert {:ok, %LegalHold{} = hold} = Access.fetch_hold(ctx.organization.id, ctx.hold.id)
      assert hold.id == ctx.hold.id
      assert hold.matter_name == ctx.hold.matter_name
      assert hold.reason == nil

      {:ok, locked} =
        Repo.transact(fn -> Access.fetch_hold(ctx.organization.id, ctx.hold.id, lock: true) end)

      assert locked.id == ctx.hold.id
      assert locked.reason == nil
    end

    test "loads and decrypts the reason with include_reason: true", ctx do
      assert {:ok, hold} =
               Access.fetch_hold(ctx.organization.id, ctx.hold.id, include_reason: true)

      assert hold.reason == ctx.hold.reason
    end

    test "is :not_found for another Organization's hold or an id that cannot exist", ctx do
      other = organization_fixture()

      assert {:error, :not_found} = Access.fetch_hold(other.id, ctx.hold.id)
      assert {:error, :not_found} = Access.fetch_hold(ctx.organization.id, "nope")
      assert {:error, :not_found} = Access.fetch_hold(ctx.organization.id, -1)
    end
  end
end
