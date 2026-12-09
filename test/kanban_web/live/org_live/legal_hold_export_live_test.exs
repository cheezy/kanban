defmodule KanbanWeb.OrgLive.LegalHoldExportLiveTest do
  @moduledoc """
  The Export held data section of `/org/legal-holds/:id` (W2883): the
  button, the list of the hold's exports, live status updates, the download
  link and the refusals.

  Not async: hold rows can never be deleted, and tmp_export_dir/0 points the
  global :export_dir at its own directory.
  """
  use KanbanWeb.ConnCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspaceExportFixtures

  alias Kanban.Boards
  alias Kanban.LegalHolds
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Repo
  alias Kanban.Workspaces.Export.Worker
  alias Kanban.Workspaces.Export.WorkspaceExport

  setup %{conn: conn} do
    ctx = export_org_fixture()

    {:ok, board} =
      Boards.create_board(ctx.member, %{name: "Held board"}, workspace: ctx.workspace)

    hold =
      legal_hold_fixture(ctx.organization, ctx.org_admin, %{
        matter_name: "Acme v. Initech",
        scope_type: :board,
        scope_id: board.id
      })

    _dir = tmp_export_dir()

    ctx
    |> Map.merge(%{conn: log_in_user(conn, ctx.org_admin), hold: hold, board: board})
  end

  defp path(hold), do: ~p"/org/legal-holds/#{hold.id}"

  test "shows the button and an empty list", ctx do
    {:ok, lv, _html} = live(ctx.conn, path(ctx.hold))

    assert has_element?(lv, "#legal-hold-export-request")
    refute has_element?(lv, "#legal-hold-export-request[disabled]")
    assert has_element?(lv, "#legal-hold-exports-empty")
  end

  test "Export held data starts the export, lists it and follows it to a download link", ctx do
    {:ok, lv, _html} = live(ctx.conn, path(ctx.hold))

    lv |> element("#legal-hold-export-request") |> render_click()

    assert [export] = Repo.all(WorkspaceExport)
    assert export.legal_hold_id == ctx.hold.id
    assert render(lv) =~ "Export started for 1 workspace."
    assert has_element?(lv, "#legal-hold-export-#{export.id}", ctx.workspace.name)
    assert has_element?(lv, "#legal-hold-export-status-#{export.id}", "Pending")
    assert has_element?(lv, "#legal-hold-export-request[disabled]")
    assert has_element?(lv, "#legal-hold-export-in-progress")
    refute has_element?(lv, "#download-legal-hold-export-#{export.id}")
    refute render(lv) =~ "Initech contract"

    %{success: 1} = Oban.drain_queue(queue: :workspace_exports)

    assert has_element?(lv, "#legal-hold-export-#{export.id}[data-export-status='succeeded']")

    assert has_element?(
             lv,
             "#download-legal-hold-export-#{export.id}[href='/workspace/exports/#{export.id}/download']"
           )

    refute has_element?(lv, "#legal-hold-export-request[disabled]")
  end

  test "a second request from a stale page names the workspace and starts nothing", ctx do
    {:ok, stale, _html} = live(ctx.conn, path(ctx.hold))
    {:ok, fresh, _html} = live(ctx.conn, path(ctx.hold))

    fresh |> element("#legal-hold-export-request") |> render_click()
    stale |> render_click("export_held_data", %{})

    assert render(stale) =~ "An export of this hold&#39;s data from #{ctx.workspace.name}"
    assert length(all_enqueued(worker: Worker)) == 1
  end

  test "a hold that covers no workspace says there is nothing to export", ctx do
    hold =
      legal_hold_fixture(ctx.organization, ctx.org_admin, %{
        scope_type: :workspace,
        scope_id: System.unique_integer([:positive])
      })

    {:ok, lv, _html} = live(ctx.conn, path(hold))
    lv |> element("#legal-hold-export-request") |> render_click()

    assert render(lv) =~ "This hold covers no workspace"
    assert Repo.all(WorkspaceExport) == []
  end

  test "an org-admin demoted while the page is open is refused and nothing starts", ctx do
    {:ok, lv, _html} = live(ctx.conn, path(ctx.hold))

    Repo.get_by!(OrganizationMember,
      organization_id: ctx.organization.id,
      user_id: ctx.org_admin.id
    )
    |> Ecto.Changeset.change(role: :member)
    |> Repo.update!()

    assert {:error, {:redirect, %{to: "/boards"}}} =
             lv |> element("#legal-hold-export-request") |> render_click()

    assert Repo.all(WorkspaceExport) == []
  end

  test "Export held data lists the hold's exports and refuses a member", ctx do
    {:ok, [export]} =
      ctx.org_admin |> user_scope_fixture() |> LegalHolds.export_held_data(ctx.hold.id)

    %{success: 1} = Oban.drain_queue(queue: :workspace_exports)

    {:ok, lv, _html} = live(ctx.conn, path(ctx.hold))
    assert has_element?(lv, "#download-legal-hold-export-#{export.id}")

    # The org-admin downloads it; a member of the workspace gets the same 404
    # as for a missing export, and can't open the hold's page at all.
    assert ctx.conn |> get(~p"/workspace/exports/#{export.id}/download") |> response(200)

    member_conn = log_in_user(build_conn(), ctx.member)
    assert member_conn |> get(~p"/workspace/exports/#{export.id}/download") |> response(404)
    assert {:error, {:redirect, %{to: "/boards"}}} = live(member_conn, path(ctx.hold))
  end

  test "the export list's statuses and dates read in every supported locale", ctx do
    {:ok, [export]} =
      ctx.org_admin |> user_scope_fixture() |> LegalHolds.export_held_data(ctx.hold.id)

    checks = [
      {"#legal-hold-export h2, #legal-hold-export h3", "Export held data"},
      {"#legal-hold-export-status-#{export.id}", "Pending"},
      {"#legal-hold-exports-empty, #legal-hold-exports", "Exports of this hold"}
    ]

    for locale <- ~w(de en es fr ja pt zh) do
      {:ok, lv, _html} =
        ctx.conn |> Plug.Test.init_test_session(%{"locale" => locale}) |> live(path(ctx.hold))

      for {selector, msgid} <- checks do
        translated =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            Gettext.gettext(KanbanWeb.Gettext, msgid)
          end)

        if locale != "en", do: assert(translated != msgid, "#{locale} lacks #{msgid}")
        assert has_element?(lv, selector, translated), "#{locale}: #{msgid}"
      end

      assert has_element?(lv, "#legal-hold-export-#{export.id} time")
    end
  end

  test "another org-admin's export of the hold shows up live", ctx do
    {:ok, lv, _html} = live(ctx.conn, path(ctx.hold))

    other_admin = user_fixture()
    organization_member_fixture(ctx.organization, other_admin, :org_admin)

    {:ok, [export]} =
      other_admin |> user_scope_fixture() |> LegalHolds.export_held_data(ctx.hold.id)

    assert has_element?(lv, "#legal-hold-export-#{export.id}")
  end
end
