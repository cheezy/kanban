defmodule Kanban.ImportsTest do
  # Plans enforcement is global application env.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Organizations
  alias Kanban.Repo

  defp scope_with_membership(user) do
    user
    |> Scope.for_user()
    |> Scope.put_organization_membership(Organizations.get_membership(user))
  end

  setup do
    organization = organization_fixture()
    workspace = org_workspace_fixture(organization)
    admin = user_fixture(%{name: "Ada Admin"})
    organization_member_fixture(organization, admin, :org_admin)
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)
    %{organization: organization, workspace: workspace, admin: admin}
  end

  describe "enabled?/1" do
    test "follows the :jira_import flag for the scope", %{admin: admin} do
      assert admin |> Scope.for_user() |> Imports.enabled?()
      refute user_fixture() |> Scope.for_user() |> Imports.enabled?()
      refute Imports.enabled?(nil)
    end
  end

  describe "destination_workspace/1" do
    test "is the current workspace, else the personal workspace, else nil", ctx do
      user = user_fixture()

      assert Imports.destination_workspace(%Scope{
               Scope.for_user(user)
               | workspace: ctx.workspace
             }) ==
               ctx.workspace

      assert %{personal: true} = user |> Scope.for_user() |> Imports.destination_workspace()
      assert Imports.destination_workspace(nil) == nil
    end
  end

  describe "page_state/2" do
    test "is :admin for an org-admin and :member for anyone else in the Organization", ctx do
      member = user_fixture()
      organization_member_fixture(ctx.organization, member, :member)

      assert ctx.admin |> Scope.for_user() |> Imports.page_state(ctx.workspace) == :admin
      assert member |> Scope.for_user() |> Imports.page_state(ctx.workspace) == :member
    end

    test "is :locked for a free user's personal workspace, or none, with plans enforced" do
      enforce_plans()
      user = user_fixture()
      scope = Scope.for_user(user)

      assert Imports.page_state(scope, Imports.destination_workspace(scope)) == :locked
      assert Imports.page_state(scope, nil) == :locked
    end

    test "is :organization_only for a personal workspace with plans not enforced" do
      scope = Scope.for_user(user_fixture())

      assert Imports.page_state(scope, Imports.destination_workspace(scope)) ==
               :organization_only
    end

    test "is :organization_only, not the paywall, for an Organization member in their personal workspace",
         ctx do
      enforce_plans()
      scope = scope_with_membership(ctx.admin)

      assert Imports.page_state(scope, Kanban.Workspaces.get_personal_workspace(ctx.admin)) ==
               :organization_only
    end
  end

  describe "org_admin_names/2" do
    test "lists the enabled org-admins, by name or else email, to someone in the Organization",
         ctx do
      unnamed = user_fixture(%{name: nil})
      organization_member_fixture(ctx.organization, unnamed, :org_admin)

      disabled = user_fixture(%{name: "Gone Admin"})
      organization_member_fixture(ctx.organization, disabled, :org_admin)
      disabled |> Ecto.Changeset.change(disabled_at: DateTime.utc_now(:second)) |> Repo.update!()

      member = user_fixture()
      organization_member_fixture(ctx.organization, member, :member)

      assert member |> scope_with_membership() |> Imports.org_admin_names(ctx.workspace) ==
               ["Ada Admin", unnamed.email]
    end

    test "is empty for another Organization's member, a free user, nil and a personal workspace",
         ctx do
      outsider = user_fixture()
      organization_member_fixture(organization_fixture(), outsider, :org_admin)
      member_scope = scope_with_membership(ctx.admin)

      assert outsider |> scope_with_membership() |> Imports.org_admin_names(ctx.workspace) == []
      assert user_fixture() |> Scope.for_user() |> Imports.org_admin_names(ctx.workspace) == []
      assert Imports.org_admin_names(nil, ctx.workspace) == []

      assert Imports.org_admin_names(
               member_scope,
               Kanban.Workspaces.get_personal_workspace(ctx.admin)
             ) == []
    end
  end

  describe "reload/2" do
    test "re-reads the user with their membership, and the workspace", ctx do
      assert {:ok, scope, workspace} =
               ctx.admin |> Scope.for_user() |> Imports.reload(ctx.workspace.id)

      assert scope.user.id == ctx.admin.id
      assert scope.organization_membership.role == :org_admin
      assert workspace.id == ctx.workspace.id
    end

    test "gives the reason for an unreachable workspace, a disabled user and a nil scope", ctx do
      outsider = user_fixture()

      assert outsider |> Scope.for_user() |> Imports.reload(ctx.workspace.id) ==
               {:error, :workspace_unreachable}

      ctx.admin |> Ecto.Changeset.change(disabled_at: DateTime.utc_now(:second)) |> Repo.update!()

      assert ctx.admin |> Scope.for_user() |> Imports.reload(ctx.workspace.id) ==
               {:error, :user_unavailable}

      assert Imports.reload(nil, ctx.workspace.id) == {:error, :user_unavailable}
    end
  end
end
