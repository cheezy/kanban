defmodule KanbanWeb.ImportLive.RefusalTest do
  # Feature flags are global application state.
  use KanbanWeb.ConnCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures
  import Phoenix.LiveViewTest

  alias Kanban.FeatureFlags
  alias Kanban.Repo

  @message "Imports are run by an org-admin of this Organization."

  setup %{conn: conn} do
    organization = organization_fixture()
    [org_admin, member] = for _n <- 1..2, do: user_fixture()
    organization_member_fixture(organization, org_admin, :org_admin)
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization)
    workspace_member_fixture(workspace, member, :member)
    for user <- [org_admin, member], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    run = run_fixture(workspace, %{status: :fetched, created_by_id: org_admin.id})
    path = "/imports/#{run.id}"

    paths = [
      path,
      "#{path}/rewrites/1" | Enum.map(~w(scope paths mapping preview), &"#{path}/#{&1}")
    ]

    %{conn: conn, org_admin: org_admin, member: member, workspace: workspace, paths: paths}
  end

  defp in_workspace(ctx, user) do
    ctx.conn
    |> log_in_user(user)
    |> post(~p"/workspace/switch", %{"workspace_id" => ctx.workspace.id})
    |> recycle()
  end

  # What each page of the run says as it sends the person to the Imports page.
  defp refusals(conn, paths) do
    for path <- paths do
      assert {:error, {:redirect, %{to: "/imports"} = redirect}} = live(conn, path)
      redirect[:flash]["error"]
    end
  end

  test "a member is told on every page that an org-admin runs imports", ctx do
    said = ctx |> in_workspace(ctx.member) |> refusals(ctx.paths)
    assert Enum.uniq(said) == [@message]
  end

  test "an org-admin whose workspace is archived is not told to be one", ctx do
    conn = in_workspace(ctx, ctx.org_admin)

    ctx.workspace
    |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second))
    |> Repo.update!()

    assert conn |> refusals(ctx.paths) |> Enum.uniq() == [nil]
  end
end
