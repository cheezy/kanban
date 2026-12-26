defmodule KanbanWeb.OrganizationRoleOnMountTest do
  @moduledoc """
  The sidebar of an open page follows the viewer's org-admin role (D533).
  """
  use KanbanWeb.ConnCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Accounts.Scope
  alias Kanban.Boards
  alias Kanban.Organizations
  alias Kanban.Organizations.RoleSignal
  alias Kanban.Workspaces
  alias KanbanWeb.OrganizationRoleOnMount
  alias Phoenix.LiveView.Socket

  @link ~s(nav a[href="/org"])
  @current "[data-workspace-current]"
  # A page of each kind that shows the sidebar to a member.
  @pages ["/agents", "/boards", "/metrics", "/review", "/resources", "/users/settings"]

  setup :register_and_log_in_user

  setup do
    organization = organization_fixture()
    first = org_workspace_fixture(organization, %{name: "Alpha team"})
    second = org_workspace_fixture(organization, %{name: "Beta team"})
    %{admin: admin_fixture(), organization: organization, first: first, second: second}
  end

  defp appoint(ctx),
    do: {:ok, _} = Organizations.appoint_org_admin(ctx.admin, ctx.organization, ctx.user)

  defp remove(ctx),
    do: {:ok, _} = Organizations.remove_org_admin(ctx.admin, ctx.organization, ctx.user)

  defp switch(workspace), do: "#workspace-switch-#{workspace.id}"

  for path <- @pages do
    test "#{path}: the Organization link and the workspaces follow the role", ctx do
      {:ok, view, _html} = live(ctx.conn, unquote(path))
      refute has_element?(view, @link)
      refute has_element?(view, switch(ctx.first))

      appoint(ctx)

      assert has_element?(view, @link)
      assert has_element?(view, switch(ctx.first))
      assert has_element?(view, switch(ctx.second))

      remove(ctx)

      refute has_element?(view, @link)
      refute has_element?(view, switch(ctx.first))
      refute has_element?(view, @current)
    end
  end

  test "a page keeps the workspace it is in", ctx do
    organization_member_fixture(ctx.organization, ctx.user)
    workspace_member_fixture(ctx.second, ctx.user)
    conn = Plug.Conn.put_session(ctx.conn, :current_workspace_id, ctx.second.id)
    {:ok, view, _html} = live(conn, ~p"/agents")
    assert has_element?(view, @current, "Beta team")
    refute has_element?(view, switch(ctx.first))

    appoint(ctx)

    assert has_element?(view, switch(ctx.first))
    assert has_element?(view, @current, "Beta team")
  end

  # Pages save into `current_scope.workspace`, so the signal must not change where.
  describe "a page stays in the workspace it was opened in" do
    # Opens the form in `workspace`, runs `change`, saves and gives the board's workspace.
    defp save_board_after(ctx, workspace, change) do
      conn = Plug.Conn.put_session(ctx.conn, :current_workspace_id, workspace && workspace.id)
      {:ok, view, _html} = live(conn, ~p"/boards/new")
      if workspace, do: assert(has_element?(view, @current, workspace.name))

      change.()

      view |> form("#board-form", board: %{name: "My own plans"}) |> render_submit()
      assert [%{name: "My own plans", workspace_id: id}] = Boards.list_boards(ctx.user)
      id
    end

    defp personal(user), do: Workspaces.get_personal_workspace(user).id

    test "a new board form opened in none still saves to the personal workspace after a gain",
         ctx do
      saved_in = save_board_after(ctx, nil, fn -> appoint(ctx) end)
      assert saved_in == personal(ctx.user)
    end

    # Losing the role ends the membership too, so only another Organization can offer
    # the page another workspace.
    test "a new board form saves to no workspace of an Organization joined after a loss",
         ctx do
      other = organization_fixture()
      org_workspace_fixture(other, %{name: "Elsewhere"})
      appoint(ctx)

      saved_in =
        save_board_after(ctx, ctx.second, fn ->
          remove(ctx)
          appoint(%{ctx | organization: other})
        end)

      assert saved_in == personal(ctx.user)
    end

    test "a new board form is back in its workspace once the role is", ctx do
      appoint(ctx)

      saved_in =
        save_board_after(ctx, ctx.second, fn ->
          remove(ctx)
          appoint(ctx)
        end)

      assert saved_in == ctx.second.id
    end

    test "the boards page opened in none keeps its one list after a gain", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards")
      appoint(ctx)
      send(view.pid, :refresh_metrics)

      assert has_element?(view, @current, "Choose a workspace")
      refute has_element?(view, "#workspace-boards")
    end
  end

  test "an open Organization page survives the loss of the role, and its next click is refused",
       ctx do
    appoint(ctx)
    {:ok, view, _html} = live(ctx.conn, ~p"/org")
    assert has_element?(view, @link)

    remove(ctx)

    refute has_element?(view, @link)
    render_patch(view, ~p"/org?page=2")
    assert_redirect(view, ~p"/boards")
  end

  test "a visitor's page follows no role" do
    {:ok, view, _html} = live(build_conn(), ~p"/resources")

    topics = Registry.keys(Kanban.PubSub, view.pid)
    refute Enum.any?(topics, &String.ends_with?(&1, ":organization_role"))
  end

  describe "handle_message/3" do
    test "halts the signal and passes every other message on", %{user: user} do
      socket = %Socket{assigns: %{__changed__: %{}, current_scope: Scope.for_user(user)}}

      assert {:halt, %Socket{}} =
               OrganizationRoleOnMount.handle_message({Organizations, :role_changed}, socket, nil)

      assert OrganizationRoleOnMount.handle_message({:other, 1}, socket, nil) == {:cont, socket}
    end

    test "a page with no clause for the signal lives through it", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/boards")
      RoleSignal.changed(ctx.user.id)
      assert has_element?(view, ~s(nav a[href="/boards"]))
    end
  end
end
