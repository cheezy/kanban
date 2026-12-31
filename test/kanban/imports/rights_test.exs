defmodule Kanban.Imports.RightsTest do
  # Plans enforcement and feature flags are global state.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.AdminManagement
  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Rights
  alias Kanban.Organizations
  alias Kanban.Repo

  # The org-admin holds no workspace member row, as an org-admin who made the
  # workspace does not: losing the role then loses the workspace too.
  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    organization_member_fixture(organization, user_fixture(), :org_admin)
    workspace = org_workspace_fixture(organization)
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)

    run =
      run_fixture(workspace, %{
        connection_id: connection_fixture(workspace, admin).id,
        created_by_id: admin.id,
        scope: %{"projects" => ["STRA"], "epics" => []}
      })

    %{
      organization: organization,
      workspace: workspace,
      admin: admin,
      scope: Scope.for_user(admin),
      site_admin: admin_fixture(),
      run: run
    }
  end

  defp remove(ctx),
    do: {:ok, _} = Organizations.remove_org_admin(ctx.site_admin, ctx.organization, ctx.admin)

  defp disable(ctx), do: {:ok, _} = AdminManagement.disable_user(ctx.admin, ctx.site_admin)

  defp refusals do
    [action: "import_action_refused"]
    |> AuditLog.list_events(order: :asc)
    |> Enum.map(& &1.metadata)
  end

  describe "recheck/4 for an enabled org-admin" do
    test "returns the person and the workspace as they are now, writing nothing", ctx do
      assert {:ok, %Scope{user: user}, workspace} =
               Rights.recheck(ctx.scope, ctx.workspace.id, :fetch)

      assert {user.id, workspace.id} == {ctx.admin.id, ctx.workspace.id}
      assert refusals() == []
    end
  end

  describe "recheck/4 for an org-admin who lost the role" do
    test "by being removed from the Organization writes one audit row", ctx do
      remove(ctx)

      assert Rights.recheck(ctx.scope, ctx.workspace.id, :fetch, surface: :oban, run_id: 7) ==
               {:error, :workspace_unreachable}

      assert [refused] = refusals()

      assert %{"action" => "fetch", "surface" => "oban", "run_id" => 7} = refused
      assert refused["user_id"] == ctx.admin.id
      assert refused["organization_id"] == ctx.organization.id
      assert refused["workspace_id"] == ctx.workspace.id
    end

    test "by being disabled writes one audit row", ctx do
      disable(ctx)

      assert Rights.recheck(ctx.scope, ctx.workspace.id, :undo) == {:error, :user_unavailable}

      assert [%{"action" => "undo", "surface" => "context"} = refused] = refusals()
      assert refused["user_id"] == ctx.admin.id
    end

    test "but still reaches the workspace is forbidden, with one audit row", ctx do
      remove(ctx)
      organization_member_fixture(ctx.organization, ctx.admin, :member)
      workspace_member_fixture(ctx.workspace, ctx.admin, :member)

      assert Rights.recheck(ctx.scope, ctx.workspace.id, :fetch) == {:error, :forbidden}
      assert [%{"action" => "fetch"}] = refusals()
    end

    test "is refused by each action on a run, with a row for each", ctx do
      imported =
        ctx.workspace
        |> run_fixture(%{connection_id: ctx.run.connection_id, created_by_id: ctx.admin.id})
        |> Ecto.Changeset.change(status: :imported)
        |> Repo.update!()

      remove(ctx)

      assert Imports.start_fetch(ctx.scope, ctx.run) == {:error, :workspace_unreachable}
      assert Imports.cancel_run(ctx.scope, ctx.run) == {:error, :workspace_unreachable}
      assert Imports.undo_run(ctx.scope, imported) == {:error, :workspace_unreachable}

      assert Enum.map(refusals(), &{&1["action"], &1["run_id"]}) == [
               {"fetch", ctx.run.id},
               {"start_run", ctx.run.id},
               {"undo", imported.id}
             ]
    end
  end

  describe "recheck/4 writes no audit row" do
    test "with the import flag off, as for everyone", ctx do
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.admin)
      remove(ctx)

      assert Rights.recheck(ctx.scope, ctx.workspace.id, :fetch) ==
               {:error, :workspace_unreachable}

      assert refusals() == []
    end

    test "when the plan is what refuses", ctx do
      enforce_plans()
      attach_telemetry([:kanban, :plan, :feature_refused])
      personal = personal_workspace_fixture(ctx.admin)
      disable(ctx)

      assert Rights.recheck(ctx.scope, personal.id, :fetch) == {:error, :user_unavailable}

      assert refusals() == []
      assert_received {:telemetry_event, [:kanban, :plan, :feature_refused], _measures, _meta}
    end

    test "with nobody to name, or no such workspace", ctx do
      assert Rights.recheck(nil, ctx.workspace.id, :fetch) == {:error, :user_unavailable}
      assert Rights.recheck(ctx.scope, -1, :fetch) == {:error, :workspace_unreachable}
      assert refusals() == []
    end
  end

  test "reload/2 refuses the same people and writes nothing", ctx do
    remove(ctx)

    assert Rights.reload(ctx.scope, ctx.workspace.id) == {:error, :workspace_unreachable}
    assert refusals() == []
  end
end
