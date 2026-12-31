defmodule KanbanWeb.ImportLive.IndexTest do
  # Plans enforcement is global application env.
  use KanbanWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Repo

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

  defp view_as(ctx, user) do
    conn = ctx.conn |> log_in_user(user) |> switch(ctx.workspace)
    {:ok, view, html} = live(conn, ~p"/imports")
    {view, html}
  end

  describe "an org-admin with the flag on" do
    test "sees the page, the empty runs list and the New import button", ctx do
      {view, html} = view_as(ctx, ctx.org_admin)

      assert has_element?(view, "#imports-title", "Imports")
      assert has_element?(view, "#import-runs #no-imports")
      assert has_element?(view, "#new-import")
      refute has_element?(view, "#new-import[disabled]")
      refute has_element?(view, "#imports-member-note")
      refute has_element?(view, "#imports-locked")
      assert html =~ ~s(href="/imports")
    end

    test "New import opens the Connect page, and nothing is audited", ctx do
      {view, _html} = view_as(ctx, ctx.org_admin)

      assert {:error, {:live_redirect, %{to: "/imports/new"}}} =
               view |> element("#new-import") |> render_click()

      assert AuditLog.list_events([action: "import_action_refused"], order: :asc) == []
    end

    test "demoted while the page is open, is refused on the next event", ctx do
      # Also a workspace member, so the demoted user can still reach it.
      workspace_member_fixture(ctx.workspace, ctx.org_admin, :member)
      second_admin = user_fixture(%{name: "Grace Admin"})
      organization_member_fixture(ctx.organization, second_admin, :org_admin)

      {view, _html} = view_as(ctx, ctx.org_admin)
      assert has_element?(view, "#new-import")

      ctx.admin_membership |> Ecto.Changeset.change(role: :member) |> Repo.update!()

      assert render_hook(view, "new_import", %{}) =~
               "Only an org-admin can start an import here."

      refute has_element?(view, "#new-import")
      assert has_element?(view, "#imports-org-admins", "Grace Admin")

      assert [event] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert event.metadata["action"] == "start_run"
    end

    test "losing reach to the workspace while the page is open redirects on the next event",
         ctx do
      {view, _html} = view_as(ctx, ctx.org_admin)

      Repo.delete!(ctx.admin_membership)

      assert {:error, {:redirect, %{to: "/boards"}}} = render_hook(view, "new_import", %{})

      assert [event] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert %{"action" => "start_run", "surface" => "live_view"} = event.metadata
    end
  end

  describe "a member with the flag on" do
    test "sees the note naming the org-admins, and no New import button", ctx do
      {view, _html} = view_as(ctx, ctx.member)

      assert has_element?(view, "#imports-member-note", "run by an org-admin")
      assert has_element?(view, "#imports-org-admins", "Ada Admin")
      refute has_element?(view, "#new-import")
      refute has_element?(view, "#import-runs")
    end

    test "viewing the page writes no audit row", ctx do
      view_as(ctx, ctx.member)

      assert AuditLog.list_events([action: "import_action_refused"], order: :asc) == []
    end
  end

  describe "a plan refusal on an event" do
    test "shows the plan prompt, not the org-admin message", %{conn: conn} do
      user = user_fixture()
      :ok = FeatureFlags.enable_for_user(:jira_import, user)
      {:ok, view, _html} = conn |> log_in_user(user) |> live(~p"/imports")
      assert has_element?(view, "#imports-organization-only")

      enforce_plans()
      html = render_hook(view, "new_import", %{})

      assert has_element?(view, "#imports-locked")
      refute html =~ "Only an org-admin can start an import here."
    end
  end

  describe "outside an Organization" do
    test "sees LockedFeature with plans enforced", %{conn: conn} do
      enforce_plans()
      user = user_fixture()
      :ok = FeatureFlags.enable_for_user(:jira_import, user)

      {:ok, view, _html} = conn |> log_in_user(user) |> live(~p"/imports")

      assert has_element?(view, "#imports-locked")
      refute has_element?(view, "#new-import")
    end

    test "sees that imports are for Organization workspaces with plans not enforced", %{
      conn: conn
    } do
      user = user_fixture()
      :ok = FeatureFlags.enable_for_user(:jira_import, user)

      {:ok, view, _html} = conn |> log_in_user(user) |> live(~p"/imports")

      assert has_element?(view, "#imports-organization-only")
      refute has_element?(view, "#imports-locked")
    end

    # Nobody is switched to their personal workspace while their switcher lists
    # another, so "switch to one" alone would be advice they cannot follow.
    test "an org-admin with no Organization workspace is told how to get one", %{conn: conn} do
      org_admin = user_fixture()
      organization_member_fixture(organization_fixture(), org_admin, :org_admin)
      :ok = FeatureFlags.enable_for_user(:jira_import, org_admin)

      {:ok, view, _html} = conn |> log_in_user(org_admin) |> live(~p"/imports")

      assert has_element?(
               view,
               "#imports-organization-only",
               "If you have none, an org-admin can create one or add you to one."
             )
    end
  end

  describe "with the flag off" do
    test "the route redirects to the boards with a flash", ctx do
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.org_admin)
      conn = ctx.conn |> log_in_user(ctx.org_admin) |> switch(ctx.workspace)

      assert {:error,
              {:redirect, %{to: "/boards", flash: %{"error" => "Imports are not available."}}}} =
               live(conn, ~p"/imports")
    end

    test "an event after the flag is turned off redirects too", ctx do
      {view, _html} = view_as(ctx, ctx.org_admin)
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.org_admin)

      assert {:error, {:redirect, %{to: "/boards"}}} = render_hook(view, "new_import", %{})
    end
  end

  describe "translations" do
    test "the page renders translated in de with the locale session set", ctx do
      conn =
        ctx.conn
        |> log_in_user(ctx.org_admin)
        |> switch(ctx.workspace)
        |> Plug.Test.init_test_session(%{"locale" => "de"})

      {:ok, view, _html} = live(conn, ~p"/imports")

      assert has_element?(view, "#imports-title", "Importe")
      refute has_element?(view, "#imports-title", "Imports")
    end
  end
end
