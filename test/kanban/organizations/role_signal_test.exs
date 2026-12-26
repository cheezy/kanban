defmodule Kanban.Organizations.RoleSignalTest do
  @moduledoc """
  The per-user signal of a gained or lost org-admin role (D533), and the writes that
  send it.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.OrganizationsFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Organizations
  alias Kanban.Organizations.RoleSignal
  alias Kanban.Telemetry.AfterCommit

  @changed {Kanban.Organizations, :role_changed}

  setup do
    user = user_fixture()
    :ok = user |> Scope.for_user() |> RoleSignal.subscribe()
    %{user: user, admin: admin_fixture(), organization: organization_fixture()}
  end

  test "topic/1 names one user's topic from a scope or an id", %{user: user} do
    assert RoleSignal.topic(user.id) == "user:#{user.id}:organization_role"
    assert user |> Scope.for_user() |> RoleSignal.topic() == RoleSignal.topic(user.id)
  end

  test "changed/1 reaches that user only", %{user: user, admin: admin} do
    assert RoleSignal.changed(admin.id) == :ok
    refute_received @changed

    assert RoleSignal.changed(user.id) == :ok
    assert_received @changed
  end

  test "changed/1 waits for the outer commit", %{user: user} do
    AfterCommit.after_commit(fn ->
      RoleSignal.changed(user.id)
      refute_received @changed
      {:ok, :done}
    end)

    assert_received @changed
  end

  test "an appointment signals a new org-admin, whose Organization has no board", ctx do
    {:ok, _} = Organizations.appoint_org_admin(ctx.admin, ctx.organization, ctx.user)
    assert_received @changed
  end

  test "an appointment signals a promoted member once, and not again", ctx do
    organization_member_fixture(ctx.organization, ctx.user)

    {:ok, _} = Organizations.appoint_org_admin(ctx.admin, ctx.organization, ctx.user)
    assert_received @changed

    {:ok, _} = Organizations.appoint_org_admin(ctx.admin, ctx.organization, ctx.user)
    refute_received @changed
  end

  test "a removal signals, and a refused one does not", ctx do
    organization_member_fixture(ctx.organization, ctx.user, :org_admin)
    other = user_fixture()
    organization_member_fixture(ctx.organization, other)

    {:error, :last_org_admin} =
      Organizations.remove_org_admin(ctx.admin, ctx.organization, ctx.user)

    refute_received @changed

    {:ok, _} = Organizations.appoint_org_admin(ctx.admin, ctx.organization, other)
    {:ok, _} = Organizations.remove_org_admin(ctx.admin, ctx.organization, ctx.user)
    assert_received @changed
  end
end
