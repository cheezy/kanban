defmodule Kanban.ImportsTest do
  # Plans enforcement is global application env.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Connection
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Sources.JiraCloud.Client
  alias Kanban.JiraFixtures
  alias Kanban.Organizations
  alias Kanban.Repo

  @token "jira-tok-W3060-do-not-leak"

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

  describe "connections" do
    setup ctx do
      member = user_fixture()
      organization_member_fixture(ctx.organization, member, :member)
      workspace_member_fixture(ctx.workspace, member, :member)
      :ok = FeatureFlags.enable_for_user(:jira_import, member)

      %{
        member: member,
        admin_scope: workspace_scope(ctx.admin, ctx.workspace),
        member_scope: workspace_scope(member, ctx.workspace)
      }
    end

    test "create_connection/2 saves for an org-admin and audits it", ctx do
      attach_telemetry([:kanban, :audit, :import_connection_created])

      assert {:ok, connection} = Imports.create_connection(ctx.admin_scope, connection_params())
      assert connection.api_token == nil
      assert connection.token_saved
      assert connection.created_by_id == ctx.admin.id
      assert connection.workspace_id == ctx.workspace.id

      assert {:ok, stored} = Queries.load_credential(ctx.workspace, connection.id)
      assert stored.api_token == @token

      assert [event] = AuditLog.list_events([action: "import_connection_created"], order: :asc)
      assert event.metadata["connection_id"] == connection.id
      assert event.metadata["workspace_id"] == ctx.workspace.id

      assert_receive {:telemetry_event, [:kanban, :audit, :import_connection_created],
                      %{count: 1}, metadata}

      assert metadata.connection_id == connection.id
      assert metadata.user_id == ctx.admin.id
      refute inspect(metadata) =~ @token
      refute inspect(metadata) =~ "importer@example.com"
      refute inspect(event.metadata) =~ @token
    end

    test "create_connection/2 refuses a member", ctx do
      assert Imports.create_connection(ctx.member_scope, connection_params()) ==
               {:error, :forbidden}

      assert Queries.list_connections(ctx.workspace) == []
      assert AuditLog.list_events([action: "import_connection_created"], order: :asc) == []
      assert [refused] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert refused.metadata["action"] == "manage_connection"
    end

    test "create_connection/2 returns a changeset for invalid attrs and audits nothing", ctx do
      assert {:error, %Ecto.Changeset{} = changeset} =
               Imports.create_connection(ctx.admin_scope, %{"site_url" => "http://evil.example"})

      assert %{site_url: [_], email: ["can't be blank"], api_token: ["can't be blank"]} =
               errors_on(changeset)

      assert AuditLog.list_events([action: "import_connection_created"], order: :asc) == []
    end

    test "create_connection/2 is hidden with the flag off", ctx do
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.admin)

      assert Imports.create_connection(ctx.admin_scope, connection_params()) ==
               {:error, :not_found}
    end

    test "delete_connection/2 removes the credential and audits it", ctx do
      connection = connection_fixture(ctx.workspace, ctx.admin)
      attach_telemetry([:kanban, :audit, :import_connection_deleted])

      assert Imports.delete_connection(ctx.admin_scope, connection.id) == :ok
      assert Repo.get(Connection, connection.id) == nil
      assert Queries.load_credential(ctx.workspace, connection.id) == {:error, :not_found}

      assert [event] = AuditLog.list_events([action: "import_connection_deleted"], order: :asc)
      assert event.metadata["connection_id"] == connection.id
      assert event.metadata["reason"] == "by_user"

      assert_receive {:telemetry_event, [:kanban, :audit, :import_connection_deleted],
                      %{count: 1}, %{reason: "by_user", connection_id: connection_id}}

      assert connection_id == connection.id
    end

    test "delete_connection/2 says a connection already gone is gone, and audits nothing", ctx do
      connection = connection_fixture(ctx.workspace, ctx.admin)
      Repo.delete!(connection)

      assert Imports.delete_connection(ctx.admin_scope, connection.id) ==
               {:error, :connection_not_found}

      assert AuditLog.list_events([action: "import_connection_deleted"], order: :asc) == []
    end

    test "delete_connection/2 refuses a member and keeps the connection", ctx do
      connection = connection_fixture(ctx.workspace, ctx.admin)

      assert Imports.delete_connection(ctx.member_scope, connection.id) == {:error, :forbidden}
      assert Repo.get(Connection, connection.id)
    end

    test "delete_connection/2 cannot reach another workspace's connection", ctx do
      other_workspace = org_workspace_fixture(ctx.organization)
      connection = connection_fixture(other_workspace, ctx.admin)

      assert Imports.delete_connection(ctx.admin_scope, connection.id) ==
               {:error, :connection_not_found}

      assert Repo.get(Connection, connection.id)
    end

    test "test_connection/2 tests typed attrs and saves nothing", ctx do
      stub_jira()

      assert Imports.test_connection(ctx.admin_scope, connection_params()) ==
               {:ok, %{site: "Jira", account: "Test Importer"}}

      assert Queries.list_connections(ctx.workspace) == []
    end

    test "test_connection/2 tests a saved connection with its stored token", ctx do
      connection =
        connection_fixture(ctx.workspace, ctx.admin, %{
          site_url: "https://example-site.atlassian.net",
          email: "importer@example.com",
          api_token: @token
        })

      test_pid = self()

      Req.Test.stub(Client, fn conn ->
        send(test_pid, {:auth, Plug.Conn.get_req_header(conn, "authorization")})
        jira_answer(conn)
      end)

      assert {:ok, %{account: "Test Importer"}} =
               Imports.test_connection(ctx.admin_scope, connection.id)

      assert_received {:auth, ["Basic " <> encoded]}
      assert Base.decode64!(encoded) == "importer@example.com:" <> @token
    end

    test "test_connection/2 wraps a Jira refusal", ctx do
      Req.Test.stub(Client, fn conn ->
        conn |> Plug.Conn.put_status(401) |> Req.Test.json(%{"errorMessages" => ["no"]})
      end)

      assert Imports.test_connection(ctx.admin_scope, connection_params()) ==
               {:error, {:source, :unauthorized}}
    end

    test "test_connection/2 returns a changeset for invalid attrs", ctx do
      assert {:error, %Ecto.Changeset{}} =
               Imports.test_connection(ctx.admin_scope, %{"site_url" => "https://x.example"})
    end

    test "test_connection/2 says a deleted connection is gone", ctx do
      connection = connection_fixture(ctx.workspace, ctx.admin)
      Repo.delete!(connection)

      assert Imports.test_connection(ctx.admin_scope, connection.id) ==
               {:error, :connection_not_found}
    end

    test "test_connection/2 refuses a member before any request is made", ctx do
      test_pid = self()

      Req.Test.stub(Client, fn conn ->
        send(test_pid, :requested)
        jira_answer(conn)
      end)

      assert Imports.test_connection(ctx.member_scope, connection_params()) ==
               {:error, :forbidden}

      refute_received :requested
    end

    test "list_connections/2 lists for an org-admin only, without tokens", ctx do
      connection = connection_fixture(ctx.workspace, ctx.admin)

      assert [listed] = Imports.list_connections(ctx.admin_scope, ctx.workspace)
      assert listed.id == connection.id
      assert listed.api_token == nil
      assert listed.token_saved

      assert Imports.list_connections(ctx.member_scope, ctx.workspace) == []
      assert Imports.list_connections(ctx.admin_scope, nil) == []
    end
  end

  defp workspace_scope(user, workspace) do
    user |> scope_with_membership() |> Scope.put_workspace(workspace)
  end

  defp connection_params do
    %{
      "site_url" => "https://example-site.atlassian.net",
      "email" => "importer@example.com",
      "api_token" => @token
    }
  end

  defp stub_jira, do: Req.Test.stub(Client, &jira_answer/1)

  defp jira_answer(conn) do
    case conn.request_path do
      "/rest/api/3/myself" -> Req.Test.json(conn, JiraFixtures.load!("myself"))
      "/rest/api/3/serverInfo" -> Req.Test.json(conn, JiraFixtures.load!("server_info"))
    end
  end
end
