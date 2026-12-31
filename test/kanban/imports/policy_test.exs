defmodule Kanban.Imports.PolicyTest do
  # Plans enforcement is global application env, and audit rows are read back
  # by action, so this module runs alone.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Policy
  alias Kanban.Repo

  setup do
    organization = organization_fixture()
    workspace = org_workspace_fixture(organization)
    admin = user_fixture()
    admin_membership = organization_member_fixture(organization, admin, :org_admin)
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)

    %{
      organization: organization,
      workspace: workspace,
      admin: admin,
      admin_membership: admin_membership
    }
  end

  defp refusals, do: AuditLog.list_events([action: "import_action_refused"], order: :asc)

  defp with_flag(user) do
    :ok = FeatureFlags.enable_for_user(:jira_import, user)
    Scope.for_user(user)
  end

  describe "an enabled org-admin" do
    test "is allowed, writing nothing", %{admin: admin, workspace: workspace} do
      scope = Scope.for_user(admin)

      assert Policy.authorize(scope, workspace, :start_run) == :ok
      assert Policy.can_import?(scope, workspace)
      assert refusals() == []
    end

    test "is allowed through the Kanban.Imports context", %{admin: admin, workspace: workspace} do
      scope = Scope.for_user(admin)

      assert Imports.authorize(scope, workspace, :view) == :ok
      assert Imports.can_import?(scope, workspace)
    end

    test "is allowed with plans enforced, on an Organization workspace", ctx do
      enforce_plans()

      assert ctx.admin |> Scope.for_user() |> Policy.authorize(ctx.workspace, :fetch) == :ok
    end
  end

  describe "refusals by role" do
    test "refuse a member and a guest, writing the audit row", ctx do
      member = user_fixture()
      organization_member_fixture(ctx.organization, member, :member)
      workspace_member_fixture(ctx.workspace, member, :member)

      guest = user_fixture()
      organization_member_fixture(ctx.organization, guest, :member)
      workspace_member_fixture(ctx.workspace, guest, :guest)

      for user <- [member, guest] do
        scope = with_flag(user)

        assert Policy.authorize(scope, ctx.workspace, :import) == {:error, :forbidden}
        refute Policy.can_import?(scope, ctx.workspace)
      end

      assert [first, second] = refusals()
      assert first.actor_user_id == member.id
      assert second.actor_user_id == guest.id
    end

    test "refuse a disabled org-admin", ctx do
      ctx.admin
      |> Ecto.Changeset.change(disabled_at: DateTime.utc_now(:second))
      |> Repo.update!()

      assert ctx.admin |> Scope.for_user() |> Policy.authorize(ctx.workspace, :view) ==
               {:error, :forbidden}
    end

    test "refuse someone who has left the Organization", ctx do
      Repo.delete!(ctx.admin_membership)

      assert ctx.admin |> Scope.for_user() |> Policy.authorize(ctx.workspace, :view) ==
               {:error, :forbidden}
    end

    test "an org-admin demoted between two calls is refused on the second", ctx do
      scope = Scope.for_user(ctx.admin)
      assert Policy.authorize(scope, ctx.workspace, :sign_off) == :ok

      ctx.admin_membership
      |> Ecto.Changeset.change(role: :member)
      |> Repo.update!()

      assert Policy.authorize(scope, ctx.workspace, :sign_off) == {:error, :forbidden}
      refute Policy.can_import?(scope, ctx.workspace)
    end

    test "refuse an org-admin of another Organization", ctx do
      outsider = user_fixture()
      organization_member_fixture(organization_fixture(), outsider, :org_admin)

      assert outsider |> with_flag() |> Policy.authorize(ctx.workspace, :view) ==
               {:error, :forbidden}
    end

    test "refuse a personal workspace, whose owner is no org-admin", %{admin: admin} do
      scope = Scope.for_user(admin)
      personal = personal_workspace_fixture(admin)

      for action <- Policy.actions() do
        assert {action, Policy.authorize(scope, personal, action)} ==
                 {action, {:error, :forbidden}}
      end

      refute Policy.can_import?(scope, personal)

      assert Enum.sort(for r <- refusals(), do: r.metadata["action"]) ==
               Policy.actions() |> Enum.map(&Atom.to_string/1) |> Enum.sort()

      for refusal <- refusals() do
        assert refusal.actor_user_id == admin.id
        assert refusal.organization_id == nil
        assert refusal.metadata["workspace_id"] == personal.id
      end
    end

    test "refuse a nil scope when the flag is on for everyone", ctx do
      :ok = FeatureFlags.enable_for_everyone(:jira_import)

      assert Policy.authorize(nil, ctx.workspace, :view) == {:error, :forbidden}
      refute Policy.can_import?(nil, ctx.workspace)
      assert [event] = refusals()
      assert event.actor_user_id == nil
    end
  end

  describe "a refusal writes the audit row" do
    test "with the action name, the run, the workspace and the Organization, and no free text",
         ctx do
      member = user_fixture()
      organization_member_fixture(ctx.organization, member, :member)

      assert member |> with_flag() |> Policy.authorize(ctx.workspace, :undo, run_id: 42) ==
               {:error, :forbidden}

      assert [event] = refusals()
      assert event.actor_user_id == member.id
      assert event.organization_id == ctx.organization.id

      assert event.metadata == %{
               "action" => "undo",
               "organization_id" => ctx.organization.id,
               "run_id" => 42,
               "surface" => "context",
               "user_id" => member.id,
               "workspace_id" => ctx.workspace.id
             }

      member |> with_flag() |> Policy.authorize(ctx.workspace, :undo, surface: :live_view)
      assert ["context", "live_view"] = Enum.sort(for r <- refusals(), do: r.metadata["surface"])
    end

    test "emits the catalogued audit telemetry", ctx do
      attach_telemetry([:kanban, :audit, :import_action_refused])
      member = user_fixture()
      organization_member_fixture(ctx.organization, member, :member)

      member |> with_flag() |> Policy.authorize(ctx.workspace, :fetch)

      assert_received {:telemetry_event, [:kanban, :audit, :import_action_refused], _measures,
                       %{action: "fetch"}}
    end
  end

  describe "the order of the checks" do
    test "the flag comes first: off, even an org-admin is refused, with no audit row or plan event",
         ctx do
      attach_telemetry([:kanban, :plan, :feature_refused])
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.admin)
      enforce_plans()
      personal = personal_workspace_fixture(ctx.admin)

      for workspace <- [ctx.workspace, personal] do
        assert ctx.admin |> Scope.for_user() |> Policy.authorize(workspace, :view) ==
                 {:error, :not_found}
      end

      refute ctx.admin |> Scope.for_user() |> Policy.can_import?(ctx.workspace)
      assert refusals() == []
      refute_received {:telemetry_event, [:kanban, :plan, :feature_refused], _measures, _meta}
    end

    test "the plan gate comes before the role, and writes no audit row" do
      attach_telemetry([:kanban, :plan, :feature_refused])
      enforce_plans()
      member = user_fixture()
      personal = personal_workspace_fixture(member)

      assert member |> with_flag() |> Policy.authorize(personal, :view, surface: :live_view) ==
               {:error, {:plan_required, :imports}}

      assert_received {:telemetry_event, [:kanban, :plan, :feature_refused], %{count: 1},
                       %{feature: :imports, surface: :live_view}}

      assert refusals() == []
    end

    test "an org-admin's personal workspace is a plan refusal for every action with plans enforced",
         %{admin: admin} do
      enforce_plans()
      scope = Scope.for_user(admin)
      personal = personal_workspace_fixture(admin)

      for action <- Policy.actions() do
        assert {action, Policy.authorize(scope, personal, action)} ==
                 {action, {:error, {:plan_required, :imports}}}
      end

      refute Policy.can_import?(scope, personal)
      assert refusals() == []
    end
  end

  describe "run_id" do
    test "authorize/4 raises for a run_id that is not an integer or nil", ctx do
      assert_raise ArgumentError, ~r/:run_id must be an integer/, fn ->
        ctx.admin |> Scope.for_user() |> Policy.authorize(ctx.workspace, :view, run_id: "PAY-12")
      end
    end
  end

  describe "actions" do
    test "authorize/4 raises for an action outside actions/0", ctx do
      assert :start_run in Policy.actions()

      assert_raise ArgumentError, ~r/unknown import action/, fn ->
        ctx.admin |> Scope.for_user() |> Policy.authorize(ctx.workspace, :delete_everything)
      end
    end
  end
end
