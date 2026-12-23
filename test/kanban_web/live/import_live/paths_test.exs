defmodule KanbanWeb.ImportLive.PathsTest do
  # Feature flags are global application state.
  use KanbanWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.FeatureFlags
  alias Kanban.Imports.Fetch
  alias Kanban.Organizations
  alias Kanban.Repo

  @specs [
    %{key: "STRA-1", kind: "epic", title: "Billing"},
    %{key: "STRA-2", epic_key: "STRA-1"},
    %{key: "STRA-3", epic_key: "STRA-1"},
    %{key: "STRA-10", kind: "epic", title: "Search"},
    %{key: "STRA-11", epic_key: "STRA-10", status_category: "in_progress"},
    %{key: "STRA-12", epic_key: "STRA-10"},
    %{key: "STRA-20", kind: "epic", status_category: "done", title: "Login"},
    %{key: "STRA-21", epic_key: "STRA-20", status_category: "done"},
    %{key: "STRA-30"},
    %{key: "STRA-31", status_category: "in_progress"}
  ]

  defp switch(conn, workspace) do
    conn
    |> post(~p"/workspace/switch", %{"workspace_id" => workspace.id})
    |> recycle()
  end

  setup %{conn: conn} do
    organization = organization_fixture()
    org_admin = user_fixture(%{name: "Ana Admin"})
    organization_member_fixture(organization, org_admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization, name: "Platform")
    workspace_member_fixture(workspace, member, :member)

    for user <- [org_admin, member], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    connection = connection_fixture(workspace, org_admin)

    run =
      run_fixture(workspace, %{
        status: :fetched,
        connection_id: connection.id,
        created_by_id: org_admin.id,
        scope: %{"projects" => ["STRA"], "epics" => []}
      })

    stage_items(run, @specs)

    %{conn: conn, org_admin: org_admin, member: member, workspace: workspace, run: run}
  end

  defp logged_in(ctx, user), do: ctx.conn |> log_in_user(user) |> switch(ctx.workspace)

  defp open_page(ctx) do
    {:ok, view, _html} = live(logged_in(ctx, ctx.org_admin), ~p"/imports/#{ctx.run.id}/paths")
    view
  end

  defp left(run), do: Repo.reload!(run).options["left_in_jira"] || %{}

  defp update_run(run, attrs), do: run |> Ecto.Changeset.change(attrs) |> Repo.update!()

  describe "the split" do
    test "Paths page shows the split and confirms Leave in Jira", ctx do
      view = open_page(ctx)

      assert has_element?(view, "#paths-always-rewritten", "always rewritten")
      assert has_element?(view, "#paths-provider-note", "model provider")
      assert has_element?(view, "#paths-files-note", "After Import, Stride copies the files")

      # One row per epic and the no-epic group, with counts and the action.
      assert has_element?(view, "#path-STRA-1 .path-name", "STRA-1 Billing")
      assert has_element?(view, "#path-STRA-1 .path-counts", "2 not started")
      assert has_element?(view, "#path-STRA-1 .path-action", "Rewrite")
      assert has_element?(view, "#path-STRA-10[data-path=import_and_rewrite]")

      assert has_element?(
               view,
               "#path-STRA-10 .path-action",
               "Import started work, rewrite the rest"
             )

      assert has_element?(view, "#path-STRA-20 .path-action", "Import")
      refute has_element?(view, "#leave-STRA-20")
      assert has_element?(view, "#path-no_epic-STRA .path-name", "STRA: issues with no epic")
      refute render(view) =~ "Leave out"

      # The confirmation names the not-started issues; no reason is refused.
      view |> element("#leave-STRA-1") |> render_click()
      assert has_element?(view, "#leave-in-jira-modal")
      assert has_element?(view, "#leave-in-jira-issues li", "STRA-2")
      assert has_element?(view, "#leave-in-jira-issues li", "STRA-3")
      refute has_element?(view, "#leave-in-jira-more")

      view |> form("#leave-in-jira-form", leave: %{reason: "   "}) |> render_submit()
      assert has_element?(view, "#leave-in-jira-error", "Say why")
      assert left(ctx.run) == %{}

      view
      |> form("#leave-in-jira-form", leave: %{reason: "Never started, out of date"})
      |> render_submit()

      refute has_element?(view, "#leave-in-jira-modal")
      assert has_element?(view, "#path-STRA-1[data-left=true] .path-action", "Left in Jira")
      assert has_element?(view, "#path-STRA-1 .path-left", "Never started, out of date")
      assert has_element?(view, "#path-STRA-1 .path-left", "Left by Ana Admin on")
      assert %{"STRA-1" => %{"reason" => "Never started, out of date"}} = left(ctx.run)

      # Put back until Import is pressed.
      view |> element("#put-back-STRA-1") |> render_click()
      assert has_element?(view, "#path-STRA-1 .path-action", "Rewrite")
      assert has_element?(view, "#leave-STRA-1")
      assert left(ctx.run) == %{}
    end

    test "a mixed epic left in Jira still imports its started work", ctx do
      view = open_page(ctx)

      view |> element("#leave-STRA-10") |> render_click()
      assert has_element?(view, "#leave-in-jira-issues li", "STRA-12")
      refute has_element?(view, "#leave-in-jira-issues li", "STRA-11")

      view |> form("#leave-in-jira-form", leave: %{reason: "Later"}) |> render_submit()

      assert has_element?(
               view,
               "#path-STRA-10 .path-action",
               "Import started work, leave the rest in Jira"
             )
    end

    test "Cancel closes the confirmation and saves nothing", ctx do
      view = open_page(ctx)

      view |> element("#leave-STRA-1") |> render_click()
      view |> element("#cancel-leave-in-jira") |> render_click()

      refute has_element?(view, "#leave-in-jira-modal")
      assert left(ctx.run) == %{}
    end

    test "an epic with hundreds of not-started issues lists the first and counts the rest",
         ctx do
      specs =
        [%{key: "BIG-1", kind: "epic", title: "Backlog"}] ++
          for n <- 2..301, do: %{key: "BIG-#{n}", epic_key: "BIG-1"}

      stage_items(ctx.run, specs)
      view = open_page(ctx)

      assert has_element?(view, "#path-BIG-1 .path-counts", "300 not started")
      view |> element("#leave-BIG-1") |> render_click()

      max = KanbanWeb.ImportLive.Paths.confirm_list_max()
      html = view |> element("#leave-in-jira-issues") |> render()
      assert length(Regex.scan(~r/<li/, html)) == max
      # 300 issues and the epic's own row stay in Jira.
      assert has_element?(view, "#leave-in-jira-more", "and #{301 - max} more")
    end

    test "a forged row id opens nothing", ctx do
      view = open_page(ctx)

      for group <- ["STRA-20", "STRA-99", "STRA-2"] do
        render_click(view, "confirm_leave", %{"group" => group})
        refute has_element?(view, "#leave-in-jira-modal")
      end

      assert render_submit(view, "leave", %{"leave" => %{"reason" => "x"}})
      assert left(ctx.run) == %{}
    end

    test "a hand-made leave event with a malformed reason is refused, not crashed", ctx do
      view = open_page(ctx)
      view |> element("#leave-STRA-1") |> render_click()

      for params <- [%{"leave" => "x"}, %{"leave" => %{"reason" => %{"a" => "b"}}}, %{}] do
        render_submit(view, "leave", params)
        assert has_element?(view, "#leave-in-jira-error", "Say why")
      end

      assert left(ctx.run) == %{}
    end
  end

  describe "rights and state" do
    test "an org-admin demoted while the confirmation is open is refused", ctx do
      view = open_page(ctx)
      view |> element("#leave-STRA-1") |> render_click()

      ctx.org_admin
      |> Organizations.get_membership()
      |> Ecto.Changeset.change(role: :member)
      |> Repo.update!()

      workspace_member_fixture(ctx.workspace, ctx.org_admin, :member)

      view |> form("#leave-in-jira-form", leave: %{reason: "Stale"}) |> render_submit()

      flash = assert_redirect(view, "/imports")
      assert flash["error"] =~ "Only an org-admin"
      assert left(ctx.run) == %{}
    end

    test "a run that moves on while the confirmation is open becomes read-only", ctx do
      view = open_page(ctx)
      view |> element("#leave-STRA-1") |> render_click()

      moved = update_run(ctx.run, status: :importing)
      Fetch.broadcast(moved)

      refute has_element?(view, "#leave-in-jira-modal")
      assert has_element?(view, "#paths-read-only")
      refute has_element?(view, "#leave-STRA-1")
    end

    test "confirming on a run that moved on without a broadcast saves nothing", ctx do
      view = open_page(ctx)
      view |> element("#leave-STRA-1") |> render_click()
      update_run(ctx.run, status: :cancelled)

      view |> form("#leave-in-jira-form", leave: %{reason: "Stale"}) |> render_submit()

      assert render(view) =~ "This choice can no longer be changed."
      assert has_element?(view, "#paths-read-only")
      assert left(ctx.run) == %{}
    end

    test "a run that is not fetched shows its rows read-only", ctx do
      update_run(ctx.run, status: :importing)
      view = open_page(ctx)

      assert has_element?(view, "#paths-read-only")
      assert has_element?(view, "#path-STRA-1")
      refute has_element?(view, "#leave-STRA-1")
    end

    test "a member is redirected to Imports", ctx do
      conn = logged_in(ctx, ctx.member)

      assert {:ok, redirected} =
               conn |> live(~p"/imports/#{ctx.run.id}/paths") |> follow_redirect(conn, "/imports")

      assert Phoenix.Flash.get(redirected.assigns.flash, :error) ==
               "Imports are run by an org-admin of this Organization."
    end

    test "with the flag off the page redirects to the boards", ctx do
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.org_admin)

      assert {:error, {:redirect, %{to: "/boards"}}} =
               live(logged_in(ctx, ctx.org_admin), ~p"/imports/#{ctx.run.id}/paths")
    end

    test "a bad, unknown or other workspace's run id redirects to Imports", ctx do
      other_workspace = org_workspace_fixture(organization_fixture())
      foreign = run_fixture(other_workspace, %{status: :fetched})

      for id <- ["abc", "0", "999999999", "#{foreign.id}"] do
        assert {:error, {:redirect, %{to: "/imports"}}} =
                 live(logged_in(ctx, ctx.org_admin), "/imports/#{id}/paths")
      end
    end
  end
end
