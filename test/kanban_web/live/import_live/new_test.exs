defmodule KanbanWeb.ImportLive.NewTest do
  # Plans enforcement and feature flags are global application state.
  use KanbanWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Imports.Connection
  alias Kanban.Imports.Sources.JiraCloud.Client
  alias Kanban.JiraFixtures
  alias Kanban.Organizations
  alias Kanban.Repo

  @token "jira-tok-W3060-page-do-not-leak"
  @site "https://example-site.atlassian.net"
  @email "importer@example.com"

  defp switch(conn, workspace) do
    conn
    |> post(~p"/workspace/switch", %{"workspace_id" => workspace.id})
    |> recycle()
  end

  setup %{conn: conn} do
    organization = organization_fixture()
    org_admin = user_fixture(%{name: "Ada Admin"})
    admin_membership = organization_member_fixture(organization, org_admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization, name: "Platform")
    workspace_member_fixture(workspace, member, :member)

    for user <- [org_admin, member], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    %{
      conn: conn,
      organization: organization,
      org_admin: org_admin,
      admin_membership: admin_membership,
      member: member,
      workspace: workspace
    }
  end

  defp logged_in(ctx, user), do: ctx.conn |> log_in_user(user) |> switch(ctx.workspace)

  defp view_as(ctx, user) do
    {:ok, view, _html} = live(logged_in(ctx, user), ~p"/imports/new")
    view
  end

  defp stub_jira do
    Req.Test.stub(Client, fn conn ->
      case conn.request_path do
        "/rest/api/3/myself" -> Req.Test.json(conn, JiraFixtures.load!("myself"))
        "/rest/api/3/serverInfo" -> Req.Test.json(conn, JiraFixtures.load!("server_info"))
      end
    end)
  end

  defp stub_status(status) do
    Req.Test.stub(Client, fn conn ->
      conn |> Plug.Conn.put_status(status) |> Req.Test.json(%{"errorMessages" => ["no"]})
    end)
  end

  defp fill(view, intent, params \\ %{}) do
    params = Map.merge(%{site_url: @site, email: @email, api_token: @token}, params)

    view
    |> form("#connection-form", connection: params)
    |> put_submitter("#" <> intent <> "-connection")
    |> render_submit()
  end

  # The token must not be in the page, nor anywhere in the LiveView's assigns.
  defp assert_token_not_held(view) do
    refute render(view) =~ @token
    assigns = :sys.get_state(view.pid).socket.assigns
    assert assigns |> :erlang.term_to_binary() |> :binary.match(@token) == :nomatch
  end

  describe "an org-admin" do
    test "sees the form, the agent notice, the token help and no saved connections", ctx do
      view = view_as(ctx, ctx.org_admin)

      assert has_element?(view, "#import-connect-title", "Connect to Jira")

      assert has_element?(
               view,
               "#import-agent-notice",
               "Supported agents: Claude Code, Codex CLI, GitHub Copilot CLI, Gemini CLI, OpenCode, Pi."
             )

      assert has_element?(view, "#import-agent-notice", "only started and done work")
      assert has_element?(view, "#connection_api_token_0[type=password]")

      assert has_element?(
               view,
               ~s(#atlassian-token-link[href="https://id.atlassian.com/manage-profile/security/api-tokens"])
             )

      assert has_element?(view, "#no-connections")
    end

    test "tests, saves and deletes a connection with Req.Test stubs", ctx do
      stub_jira()

      attach_telemetry([
        [:kanban, :audit, :import_connection_created],
        [:kanban, :audit, :import_connection_deleted]
      ])

      view = view_as(ctx, ctx.org_admin)

      fill(view, "test")
      render_async(view)

      assert has_element?(
               view,
               "#connection-test-result[data-test-result=ok]",
               "Connected to Jira as Test Importer."
             )

      assert Repo.all(Connection) == []
      assert_token_not_held(view)

      fill(view, "save")

      assert has_element?(view, "#flash-info", "Connection saved.")
      assert [connection] = Repo.all(Connection)
      assert connection.created_by_id == ctx.org_admin.id
      assert has_element?(view, "#connection-#{connection.id}", "example-site.atlassian.net")
      assert has_element?(view, "#connection-#{connection.id}", "A token is saved.")

      assert has_element?(
               view,
               "#connection-#{connection.id}",
               "No runs use this connection yet."
             )

      # The token field is a fresh element after the save, rendered empty.
      assert has_element?(view, "#connection_api_token_1[type=password]")
      refute has_element?(view, "#connection_api_token_0")
      assert has_element?(view, "#connection_site_url[value='']")
      assert_token_not_held(view)

      assert [_created] = AuditLog.list_events([action: "import_connection_created"], order: :asc)

      assert_receive {:telemetry_event, [:kanban, :audit, :import_connection_created], _m,
                      %{connection_id: connection_id}}

      assert connection_id == connection.id

      view |> element("#delete-connection-#{connection.id}") |> render_click()

      assert has_element?(view, "#flash-info", "Stored credential deleted.")
      refute has_element?(view, "#connection-#{connection.id}")
      assert has_element?(view, "#no-connections")
      assert Repo.all(Connection) == []
      assert [deleted] = AuditLog.list_events([action: "import_connection_deleted"], order: :asc)
      assert deleted.metadata["reason"] == "by_user"

      assert_receive {:telemetry_event, [:kanban, :audit, :import_connection_deleted], _m,
                      %{reason: "by_user"}}
    end

    test "tests a saved connection with its stored token", ctx do
      connection =
        connection_fixture(ctx.workspace, ctx.org_admin, %{
          site_url: @site,
          email: @email,
          api_token: @token
        })

      stub_jira()
      view = view_as(ctx, ctx.org_admin)

      view |> element("#test-connection-#{connection.id}") |> render_click()
      render_async(view)

      assert has_element?(view, "#connection-test-result", "Connected to Jira as Test Importer.")
      assert_token_not_held(view)
    end

    test "a failed test shows the translated error without the token", ctx do
      stub_status(401)
      view = view_as(ctx, ctx.org_admin)

      fill(view, "test")
      render_async(view)

      assert has_element?(
               view,
               "#connection-test-result[data-test-result=error]",
               "use a classic API token"
             )

      assert_token_not_held(view)
    end

    test "a failed test is shown translated in de", ctx do
      stub_status(401)

      conn = ctx |> logged_in(ctx.org_admin) |> Plug.Test.init_test_session(%{"locale" => "de"})
      {:ok, view, _html} = live(conn, ~p"/imports/new")

      fill(view, "test")
      render_async(view)

      assert has_element?(view, "#import-connect-title", "Mit Jira verbinden")
      assert has_element?(view, "#connection-test-result", "klassisches API-Token")
      refute render(view) =~ @token
    end

    test "an invalid save shows field errors, keeps the site and email, and drops the token",
         ctx do
      view = view_as(ctx, ctx.org_admin)

      fill(view, "save", %{site_url: "https://evil.example"})

      assert has_element?(view, "#connection-form", "must be a Jira Cloud address")
      assert has_element?(view, "#connection_email[value='#{@email}']")
      assert Repo.all(Connection) == []
      assert_token_not_held(view)
    end

    test "demoted between test and save, is refused and sent back to Imports", ctx do
      # Also a workspace member, so the demoted user can still reach it.
      workspace_member_fixture(ctx.workspace, ctx.org_admin, :member)
      stub_jira()
      view = view_as(ctx, ctx.org_admin)

      fill(view, "test")
      render_async(view)

      ctx.admin_membership |> Ecto.Changeset.change(role: :member) |> Repo.update!()

      result = fill(view, "save")
      assert {:error, {:live_redirect, %{to: "/imports"}}} = result

      {:ok, index, _html} = follow_redirect(result, logged_in(ctx, ctx.org_admin))
      assert has_element?(index, "#flash-error", "Only an org-admin can connect Jira.")
      assert Repo.all(Connection) == []

      assert [refused] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert refused.metadata["action"] == "manage_connection"
    end

    test "a connection deleted in another tab is reported gone on test and on delete", ctx do
      connection = connection_fixture(ctx.workspace, ctx.org_admin)
      view = view_as(ctx, ctx.org_admin)
      assert has_element?(view, "#connection-#{connection.id}")

      Repo.delete!(connection)

      view |> element("#test-connection-#{connection.id}") |> render_click()
      render_async(view)

      assert has_element?(view, "#flash-error", "That connection no longer exists.")
      refute has_element?(view, "#connection-#{connection.id}")
      assert AuditLog.list_events([action: "import_connection_deleted"], order: :asc) == []
    end

    test "a crash in an event is contained and logs neither the payload nor the token", ctx do
      view = view_as(ctx, ctx.org_admin)

      # A form payload that is not a map makes Map.take/2 raise BadMapError,
      # whose message quotes the term: here, the token.
      log =
        capture_log(fn ->
          render_hook(view, "submit", %{"connection" => @token, "intent" => "test"})
        end)

      assert has_element?(view, "#flash-error", "Something went wrong. Please try again.")
      assert log =~ "Import connect submit failed: BadMapError"
      refute log =~ @token
      assert_token_not_held(view)
    end

    test "a test whose task crashes shows that the connection could not be tested", ctx do
      Req.Test.stub(Client, fn _conn -> raise "stub crashed" end)
      view = view_as(ctx, ctx.org_admin)

      log =
        capture_log(fn ->
          fill(view, "test")
          render_async(view)
        end)

      assert has_element?(
               view,
               "#connection-test-result[data-test-result=error]",
               "The connection could not be tested. Please try again."
             )

      refute log =~ @token
      assert_token_not_held(view)
    end

    test "deleting a connection already deleted elsewhere is reported gone", ctx do
      connection = connection_fixture(ctx.workspace, ctx.org_admin)
      view = view_as(ctx, ctx.org_admin)

      Repo.delete!(connection)
      view |> element("#delete-connection-#{connection.id}") |> render_click()

      assert has_element?(view, "#flash-error", "That connection no longer exists.")
      assert AuditLog.list_events([action: "import_connection_deleted"], order: :asc) == []
    end
  end

  # D533: an open page reads the role again when it changes. The page must stay in the
  # workspace it was opened in, since a connection is saved there.
  describe "an org-admin whose role changes while the page is open" do
    setup ctx do
      organization_member_fixture(ctx.organization, user_fixture(), :org_admin)
      # Listed after "Platform", so it is never the first workspace.
      later = org_workspace_fixture(ctx.organization, name: "Reporting")
      conn = ctx.conn |> log_in_user(ctx.org_admin) |> switch(later)
      {:ok, view, _html} = live(conn, ~p"/imports/new")
      %{view: view, later: later, admin: admin_fixture()}
    end

    test "a connection saved after losing and regaining the role goes to the page's workspace",
         ctx do
      {:ok, _} = Organizations.remove_org_admin(ctx.admin, ctx.organization, ctx.org_admin)
      {:ok, _} = Organizations.appoint_org_admin(ctx.admin, ctx.organization, ctx.org_admin)

      fill(ctx.view, "save")

      assert [%Connection{workspace_id: saved_in}] = Repo.all(Connection)
      assert saved_in == ctx.later.id
    end

    test "nothing is saved in another Organization that the person moved to", ctx do
      other = organization_fixture()
      org_workspace_fixture(other, name: "Elsewhere")
      Repo.delete!(ctx.admin_membership)
      {:ok, _} = Organizations.appoint_org_admin(ctx.admin, other, ctx.org_admin)

      fill(ctx.view, "save")

      assert Repo.all(Connection) == []
    end
  end

  describe "anyone else" do
    test "a member cannot reach the page, and nothing is audited", ctx do
      assert {:error,
              {:redirect,
               %{to: "/imports", flash: %{"error" => "Only an org-admin can connect Jira."}}}} =
               live(logged_in(ctx, ctx.member), ~p"/imports/new")

      assert AuditLog.list_events([action: "import_action_refused"], order: :asc) == []
    end

    test "an org-admin in their personal workspace is sent to Imports, not told they are no org-admin",
         %{conn: conn} do
      org_admin = user_fixture()
      organization_member_fixture(organization_fixture(), org_admin, :org_admin)
      :ok = FeatureFlags.enable_for_user(:jira_import, org_admin)

      assert {:error, {:redirect, redirect}} =
               conn |> log_in_user(org_admin) |> live(~p"/imports/new")

      assert redirect.to == "/imports"
      assert Map.get(redirect, :flash, %{}) == %{}
    end

    test "with the flag off the page redirects to the boards", ctx do
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.org_admin)

      assert {:error, {:redirect, %{to: "/boards"}}} =
               live(logged_in(ctx, ctx.org_admin), ~p"/imports/new")
    end

    test "a member's crafted delete event is refused and the connection stays", ctx do
      workspace_member_fixture(ctx.workspace, ctx.org_admin, :member)
      connection = connection_fixture(ctx.workspace, ctx.org_admin)
      view = view_as(ctx, ctx.org_admin)

      ctx.admin_membership |> Ecto.Changeset.change(role: :member) |> Repo.update!()

      assert {:error, {:live_redirect, %{to: "/imports"}}} =
               render_click(view, "delete", %{"id" => to_string(connection.id)})

      assert Repo.get(Connection, connection.id)
    end
  end
end
