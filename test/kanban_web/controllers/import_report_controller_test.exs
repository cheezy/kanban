defmodule KanbanWeb.ImportReportControllerTest do
  # Feature flags are global state.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query, only: [from: 2]
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Repo

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization, name: "Platform")
    workspace_member_fixture(workspace, member, :member)

    for user <- [admin, member], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    run = run_fixture(workspace, %{status: :imported, created_by_id: admin.id})
    stage_items(run, [%{key: "PAY-1", title: "=1+1"}, %{key: "PAY-2", title: "Pay by card"}])

    %{organization: organization, admin: admin, member: member, workspace: workspace, run: run}
  end

  defp signed_in(ctx, user) do
    build_conn()
    |> log_in_user(user)
    |> post(~p"/workspace/switch", %{"workspace_id" => ctx.workspace.id})
    |> recycle()
  end

  defp download(ctx, user, id, format \\ "csv"),
    do: ctx |> signed_in(user) |> get("/imports/#{id}/report.#{format}")

  defp downloads, do: AuditLog.list_events([action: "import_report_downloaded"], order: :asc)

  describe "GET /imports/:id/report.csv and report.json" do
    test "send the report as a file that no cache keeps", ctx do
      for {format, type} <- [{"csv", "text/csv"}, {"json", "application/json"}] do
        conn = download(ctx, ctx.admin, ctx.run.id, format)
        assert response(conn, 200) =~ "Pay by card"

        assert get_resp_header(conn, "content-type") == ["#{type}; charset=utf-8"]
        assert get_resp_header(conn, "cache-control") == ["private, no-store"]
        assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
        assert [disposition] = get_resp_header(conn, "content-disposition")

        assert disposition =~
                 ~s(attachment; filename="stride-jira-import-report-#{ctx.run.id}.#{format}")
      end
    end

    test "the CSV has a row per issue, its formula made text", ctx do
      assert [header, first, second] =
               ctx |> download(ctx.admin, ctx.run.id) |> response(200) |> String.split("\r\n")

      assert header =~ "kind,issue_key,title"
      assert first =~ "issue,PAY-1,'=1+1,"
      assert second =~ "issue,PAY-2,Pay by card,"
    end

    test "the JSON names the run and lists its issues", ctx do
      body = ctx |> download(ctx.admin, ctx.run.id, "json") |> json_response(200)

      assert body["run_id"] == ctx.run.id
      assert for(issue <- body["issues"], do: issue["title"]) == ["=1+1", "Pay by card"]
    end

    test "each download is audited once, with its format and no Jira text", ctx do
      for format <- ~w(csv json), do: download(ctx, ctx.admin, ctx.run.id, format)

      rows = downloads()
      assert Enum.map(rows, & &1.metadata["format"]) == ~w(csv json)

      for %{metadata: metadata} <- rows do
        assert Map.take(metadata, ~w(user_id organization_id workspace_id run_id)) == %{
                 "user_id" => ctx.admin.id,
                 "organization_id" => ctx.organization.id,
                 "workspace_id" => ctx.workspace.id,
                 "run_id" => ctx.run.id
               }

        refute inspect(metadata) =~ "PAY-"
      end
    end

    test "HEAD gets the same headers, nothing of the report, and is not audited", ctx do
      got = download(ctx, ctx.admin, ctx.run.id)
      assert [_one] = downloads()

      headed = ctx |> signed_in(ctx.admin) |> head(~p"/imports/#{ctx.run.id}/report.csv")

      assert response(headed, 200) == ""

      for name <- ~w(content-type content-disposition cache-control),
          do: assert(get_resp_header(headed, name) == get_resp_header(got, name))

      assert [_one] = downloads()
    end

    test "every refusal is the same 404 and writes no download row", ctx do
      outsider = user_fixture()
      other_admin = user_fixture()
      organization_member_fixture(organization_fixture(), other_admin, :org_admin)

      for user <- [outsider, other_admin],
          do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

      sibling = run_fixture(org_workspace_fixture(ctx.organization), %{status: :imported})

      # A run with no report: before Import is pressed, cancelled or undone.
      without =
        for status <- [:draft, :fetching, :fetched, :cancelled, :undone],
            do: {ctx.admin, run_fixture(ctx.workspace, %{status: status}).id}

      refusals =
        without ++
          [
            {ctx.member, ctx.run.id},
            {outsider, ctx.run.id},
            {other_admin, ctx.run.id},
            {ctx.admin, sibling.id},
            {ctx.admin, ctx.run.id + 100_000},
            {ctx.admin, "abc"},
            {ctx.admin, "0"},
            {ctx.admin, "99999999999999999999"}
          ]

      refused =
        for {user, id} <- refusals, format <- ~w(csv json) do
          conn = download(ctx, user, id, format)
          assert get_resp_header(conn, "content-disposition") == []
          assert [message] = Regex.run(~r/<h1.*Go Home/s, html_response(conn, 404))
          message
        end

      assert length(Enum.uniq(refused)) == 1
      assert downloads() == []
    end

    test "a former org-admin who started the import gets the 404", ctx do
      from(m in OrganizationMember, where: m.user_id == ^ctx.admin.id)
      |> Repo.update_all(set: [role: :member])

      workspace_member_fixture(ctx.workspace, ctx.admin, :member)

      assert ctx |> download(ctx.admin, ctx.run.id) |> html_response(404)
      assert [_refused] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
    end

    test "with the flag off it is a 404", ctx do
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.admin)
      assert ctx |> download(ctx.admin, ctx.run.id) |> html_response(404)
    end

    test "a run being imported and one that failed have a report", ctx do
      for status <- [:importing, :failed] do
        run = run_fixture(ctx.workspace, %{status: status})
        assert ctx |> download(ctx.admin, run.id) |> response(200) =~ "kind,issue_key"
      end
    end

    test "a signed-out visitor is sent to log in", ctx do
      conn = get(build_conn(), ~p"/imports/#{ctx.run.id}/report.json")
      assert redirected_to(conn) == ~p"/users/log-in"
    end
  end
end
