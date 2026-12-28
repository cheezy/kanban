defmodule KanbanWeb.ImportArchiveControllerTest do
  # Feature flags, the storage root and the storage adapter are global state.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query, only: [from: 2]
  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.AttachmentHookStorage, only: [use_hook_storage: 0]
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.RunArchiveFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Attachments.Storage
  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Organizations.OrgWorkspaces
  alias Kanban.Repo
  alias KanbanWeb.AttachmentResponse
  alias KanbanWeb.AttachmentStream.IncompleteTransfer

  @moduletag :tmp_dir

  @items [%{"external_id" => "10001", "title" => "Éclair"}, %{"external_id" => "10002"}]

  setup :archive_storage

  setup do
    use_hook_storage()
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization, name: "Platform")
    workspace_member_fixture(workspace, member, :member)

    for user <- [admin, member], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    run = run_fixture(workspace, %{status: :imported, created_by_id: admin.id})

    %{
      organization: organization,
      admin: admin,
      member: member,
      workspace: workspace,
      run: run,
      archive: stored_archive_fixture(run, @items)
    }
  end

  defp signed_in(ctx, user) do
    build_conn()
    |> log_in_user(user)
    |> post(~p"/workspace/switch", %{"workspace_id" => ctx.workspace.id})
    |> recycle()
  end

  defp download(ctx, user, id), do: ctx |> signed_in(user) |> get("/imports/#{id}/archive")

  defp downloads, do: AuditLog.list_events([action: "import_archive_downloaded"], order: :asc)

  describe "GET /imports/:id/archive" do
    test "Download streams the archive", ctx do
      conn = download(ctx, ctx.admin, ctx.run.id)

      assert response(conn, 200) == archive_bytes(ctx.archive)
      assert conn.resp_body |> :zlib.gunzip() |> decode_lines() == @items

      assert get_resp_header(conn, "content-length") == ["#{ctx.archive.byte_size}"]
      # Unpacked by the browser, it would not be the .gz file it is named.
      assert get_resp_header(conn, "content-encoding") == []

      for {name, value} <- AttachmentResponse.response_headers(ctx.archive, :attachment),
          do: assert(get_resp_header(conn, name) == [value])
    end

    test "is audited once, without a key, a title or a file name", ctx do
      download(ctx, ctx.admin, ctx.run.id)

      assert [%{metadata: metadata}] = downloads()

      assert Map.take(metadata, ~w(user_id organization_id workspace_id run_id)) == %{
               "user_id" => ctx.admin.id,
               "organization_id" => ctx.organization.id,
               "workspace_id" => ctx.workspace.id,
               "run_id" => ctx.run.id
             }

      refute inspect(metadata) =~ ctx.archive.storage_key
    end

    test "HEAD gets the same headers and is not audited", ctx do
      got = download(ctx, ctx.admin, ctx.run.id)
      assert [_one] = downloads()

      headed = ctx |> signed_in(ctx.admin) |> head(~p"/imports/#{ctx.run.id}/archive")

      assert response(headed, 200) == ""

      for name <- ~w(content-type content-disposition content-length cache-control),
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
      stored_archive_fixture(sibling, @items)
      older = run_fixture(ctx.workspace, %{status: :imported})

      refused =
        for {user, id} <- [
              {ctx.member, ctx.run.id},
              {outsider, ctx.run.id},
              {other_admin, ctx.run.id},
              {ctx.admin, sibling.id},
              {ctx.admin, older.id},
              {ctx.admin, ctx.run.id + 100_000},
              {ctx.admin, "abc"},
              {ctx.admin, "0"},
              {ctx.admin, "99999999999999999999"}
            ] do
          conn = download(ctx, user, id)
          assert get_resp_header(conn, "content-disposition") == []
          # What the page says, without its header, its URL and its tokens.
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

    # Documented in docs/imports.md: the file is kept, but nobody can reach it.
    test "once its workspace is archived it is a 404", ctx do
      conn = signed_in(ctx, ctx.admin)
      path = "/imports/#{ctx.run.id}/archive"
      assert conn |> get(path) |> response(200)

      assert {:ok, _archived} = OrgWorkspaces.archive_workspace(ctx.admin, ctx.workspace.id)

      assert conn |> get(path) |> html_response(404)
      assert Storage.exists(ctx.archive.storage_key) == {:ok, true}
    end

    test "with the flag off it is a 404", ctx do
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.admin)
      assert ctx |> download(ctx.admin, ctx.run.id) |> html_response(404)
    end

    test "a stored file that is missing or unreachable is a 404, and not audited", ctx do
      Process.put(:on_stream, fn _key -> {:error, :storage_unavailable} end)

      log =
        capture_log(fn ->
          assert ctx |> download(ctx.admin, ctx.run.id) |> html_response(404)
        end)

      assert log =~ "import_archive_id=#{ctx.archive.id}"
      refute log =~ ctx.archive.storage_key

      Process.delete(:on_stream)
      :ok = Storage.delete(ctx.archive.storage_key)
      assert ctx |> download(ctx.admin, ctx.run.id) |> html_response(404)
      assert downloads() == []
    end

    test "a stored file shorter than recorded breaks the download off", ctx do
      Process.put(:on_stream, fn _key -> {:ok, ["short"]} end)

      capture_log(fn ->
        error =
          assert_raise IncompleteTransfer, fn -> download(ctx, ctx.admin, ctx.run.id) end

        assert Exception.message(error) =~ "import archive #{ctx.archive.id}"
        refute Exception.message(error) =~ ctx.archive.storage_key
      end)
    end

    test "a signed-out visitor is sent to log in", ctx do
      conn = get(build_conn(), ~p"/imports/#{ctx.run.id}/archive")
      assert redirected_to(conn) == ~p"/users/log-in"
    end
  end
end
