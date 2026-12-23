defmodule KanbanWeb.API.ImportRewriteFilesTest do
  @moduledoc """
  `GET /api/import_rewrites/:id/files/:file_id` (W3193): the bytes and the
  headers, inline only for raster images, one 404 for every file the
  rewrite's bundle does not list, the rewrite checks it shares with the
  bundle endpoint, the shared rate limit, and the audit row and event.
  """
  # Not async: tests toggle feature flags, turn the rate limiter back on and
  # point the storage adapter and local storage root at their own, all
  # application-wide.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.ApiTokens
  alias Kanban.Attachments.Storage
  alias Kanban.Attachments.Storage.Local
  alias Kanban.AuditLog
  alias Kanban.Boards.Board
  alias Kanban.FeatureFlags
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Bundle
  alias Kanban.Organizations
  alias Kanban.Organizations.OrgWorkspaces
  alias Kanban.Repo
  alias Kanban.Workspaces.Workspace
  alias KanbanWeb.AttachmentStream.IncompleteTransfer

  @moduletag :tmp_dir
  @moduletag capture_log: true

  @rewrite_not_found %{"error" => "Rewrite not found"}
  @file_not_found %{"error" => "File not found"}
  @audit_downloaded [:kanban, :audit, :import_rewrite_file_downloaded]
  @api_downloaded [:kanban, :api, :import_rewrite_file_downloaded]

  defmodule StreamAdapter do
    @moduledoc false
    # Delegates to the local adapter, letting a test replace the result of
    # stream/1. The controller runs in the test process under ConnTest, so
    # the process dictionary is the test's own.
    @behaviour Kanban.Attachments.Storage

    alias Kanban.Attachments.Storage.Local

    @impl true
    def put(key, source, opts), do: Local.put(key, source, opts)

    @impl true
    def stream(key), do: Process.get(:stream_result) || Local.stream(key)

    @impl true
    def delete(key), do: Local.delete(key)

    @impl true
    def exists(key), do: Local.exists(key)
  end

  setup %{tmp_dir: tmp_dir} do
    for key <- [Storage, Local, Kanban.RateLimit], do: restore_env_on_exit(key)
    Application.put_env(:kanban, Storage, adapter: StreamAdapter)
    Application.put_env(:kanban, Local, root: Path.join(tmp_dir, "root"))

    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization)

    for user <- [admin, member], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    board = workspace_board(admin, workspace)
    run = run_fixture(workspace, %{status: :imported, created_by_id: admin.id})
    rewrite = rewrite_fixture(run, board, %{status: :pending})

    {:ok, {workspace_token, workspace_plain}} =
      ApiTokens.create_workspace_api_token(admin, workspace, %{
        name: "Rewrites",
        agent_capabilities: ["code_generation"]
      })

    attach_telemetry([@audit_downloaded, @api_downloaded])

    %{
      organization: organization,
      admin: admin,
      member: member,
      workspace: workspace,
      board: board,
      run: run,
      rewrite: rewrite,
      token: workspace_token,
      plain: workspace_plain
    }
  end

  defp restore_env_on_exit(key) do
    previous = Application.fetch_env(:kanban, key)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:kanban, key, value)
        :error -> Application.delete_env(:kanban, key)
      end
    end)
  end

  defp workspace_board(owner, workspace) do
    board = ai_optimized_board_fixture(owner)

    {1, _} =
      Board |> where([b], b.id == ^board.id) |> Repo.update_all(set: [workspace_id: workspace.id])

    Repo.reload!(board)
  end

  defp limit(id_limit) do
    Application.put_env(:kanban, Kanban.RateLimit,
      enabled: true,
      import_rewrite: %{scale_ms: 60_000, id_limit: id_limit}
    )
  end

  # A file the rewrite holds, with its bytes in storage and its entry in the
  # bundle.
  defp listed_file(rewrite, bytes, attrs \\ %{}) do
    file = stored_rewrite_file_fixture(rewrite, bytes, attrs)
    put_bundle(rewrite, Jason.encode!(%{items: [], files: [%{id: file.id}]}))
    file
  end

  defp put_bundle(rewrite, bytes) do
    {1, _} =
      Rewrite
      |> where([r], r.id == ^rewrite.id)
      |> Repo.update_all(set: [bundle_json: bytes, bundle_sha256: Rewrite.sha256_hex(bytes)])
  end

  defp api_conn(plain) do
    build_conn()
    |> put_req_header("accept", "application/json")
    |> put_req_header("authorization", "Bearer #{plain}")
  end

  defp file_path(rewrite_id, file_id), do: "/api/import_rewrites/#{rewrite_id}/files/#{file_id}"

  defp download(plain, rewrite_id, file_id),
    do: plain |> api_conn() |> get(file_path(rewrite_id, file_id))

  defp board_token_for(user, board) do
    {:ok, {token, plain}} = ApiTokens.create_api_token(user, board, %{"name" => "Board"})
    {token, plain}
  end

  defp audit_rows,
    do: AuditLog.list_events([action: "import_rewrite_file_downloaded"], order: :asc)

  defp assert_nothing_recorded do
    assert audit_rows() == []
    refute_received {:telemetry_event, @audit_downloaded, _, _}
    refute_received {:telemetry_event, @api_downloaded, _, _}
  end

  describe "a file the bundle lists" do
    test "Image served inline with nosniff", ctx do
      bytes = tiny_png()

      file =
        listed_file(ctx.rewrite, bytes, filename: "capture é.png", content_type: "image/png")

      conn = download(ctx.plain, ctx.rewrite.id, file.id)

      assert conn.status == 200
      assert conn.resp_body === bytes
      assert get_resp_header(conn, "content-type") == ["image/png"]

      assert get_resp_header(conn, "content-disposition") == [
               ~s(inline; filename="capture _.png"; filename*=UTF-8''capture%20%C3%A9.png)
             ]

      assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]

      assert get_resp_header(conn, "content-security-policy") == [
               "default-src 'none'; frame-ancestors 'none'; sandbox"
             ]

      assert get_resp_header(conn, "cache-control") == ["private, no-store"]
      assert get_resp_header(conn, "content-length") == ["#{byte_size(bytes)}"]
    end

    test "PDF served as attachment", ctx do
      file =
        listed_file(ctx.rewrite, "%PDF-1.7 x", filename: "a.pdf", content_type: "application/pdf")

      conn = download(ctx.plain, ctx.rewrite.id, file.id)

      assert conn.status == 200
      assert conn.resp_body == "%PDF-1.7 x"
      assert get_resp_header(conn, "content-type") == ["application/pdf"]

      assert [~s(attachment; filename="a.pdf") <> _] =
               get_resp_header(conn, "content-disposition")

      assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
    end

    test "a type outside the allow-list is sent as a download of unknown type", ctx do
      file =
        listed_file(ctx.rewrite, "<svg/>", filename: "a.svg", content_type: "image/svg+xml")

      conn = download(ctx.plain, ctx.rewrite.id, file.id)

      assert get_resp_header(conn, "content-type") == ["application/octet-stream"]
      assert ["attachment; " <> _] = get_resp_header(conn, "content-disposition")
    end

    test "the download_url the bundle builds serves the file", ctx do
      file = stored_rewrite_file_fixture(ctx.rewrite, "notes", external_id: "10020")

      item =
        jira_item("PAY-1",
          attachments: [
            %{
              external_id: "10020",
              filename: file.filename,
              url: "https://example-site.atlassian.net/rest/api/3/attachment/content/10020",
              size: 5,
              mime_type: "text/plain",
              author: nil,
              created_at: ~U[2026-10-01 09:00:00Z],
              restricted?: false,
              comment_external_id: nil
            }
          ]
        )

      sources = %{rewrite_id: ctx.rewrite.id, stored: %{"10020" => file}, reasons: %{}}
      %{bytes: bundle} = Bundle.build([item], [], sources)
      put_bundle(ctx.rewrite, bundle)
      assert [%{"download_url" => url, "sha256" => sha256}] = Jason.decode!(bundle)["files"]

      conn = ctx.plain |> api_conn() |> get(url)

      assert conn.status == 200
      assert conn.resp_body == "notes"
      assert sha256_hex(conn.resp_body) == sha256
    end

    test "the destination board's token is served, and a workspace token needs no board header",
         ctx do
      file = listed_file(ctx.rewrite, "bytes")
      {token, plain} = board_token_for(ctx.admin, ctx.board)

      assert download(ctx.plain, ctx.rewrite.id, file.id).status == 200
      assert download(plain, ctx.rewrite.id, file.id).status == 200

      assert Enum.map(audit_rows(), & &1.metadata["token_id"]) == [ctx.token.id, token.id]
    end

    test "any Accept header is served, and an error stays JSON", ctx do
      file = listed_file(ctx.rewrite, "bytes")

      for accept <- ["application/octet-stream", "image/png", "text/html", "*/*"] do
        conn =
          ctx.plain
          |> api_conn()
          |> put_req_header("accept", accept)
          |> get(file_path(ctx.rewrite.id, file.id))

        assert conn.status == 200, accept
        assert conn.resp_body == "bytes", accept
      end

      conn =
        ctx.plain
        |> api_conn()
        |> put_req_header("accept", "image/png")
        |> get(file_path(ctx.rewrite.id, file.id + 1_000_000))

      assert json_response(conn, 404) == @file_not_found
    end

    test "a _format other than json gets 406", ctx do
      file = listed_file(ctx.rewrite, "bytes")

      assert {406, _headers, _body} =
               assert_error_sent(406, fn ->
                 ctx.plain
                 |> api_conn()
                 |> get(file_path(ctx.rewrite.id, file.id) <> "?_format=xml")
               end)
    end
  end

  describe "the audit row and the event" do
    test "Audit row written", ctx do
      file = listed_file(ctx.rewrite, "bytes", filename: "payroll.txt")

      assert download(ctx.plain, ctx.rewrite.id, file.id).status == 200

      assert [row] = audit_rows()
      assert row.organization_id == ctx.organization.id

      assert row.metadata == %{
               "user_id" => ctx.admin.id,
               "organization_id" => ctx.organization.id,
               "workspace_id" => ctx.workspace.id,
               "run_id" => ctx.run.id,
               "rewrite_id" => ctx.rewrite.id,
               "file_id" => file.id,
               "token_id" => ctx.token.id
             }

      assert_received {:telemetry_event, @audit_downloaded, %{count: 1}, %{file_id: file_id}}
      assert file_id == file.id

      assert_received {:telemetry_event, @api_downloaded, %{count: 1}, metadata}

      assert Map.take(
               metadata,
               ~w(rewrite_id file_id api_token_id board_id user_id path method)a
             ) == %{
               rewrite_id: ctx.rewrite.id,
               file_id: file.id,
               api_token_id: ctx.token.id,
               board_id: ctx.board.id,
               user_id: ctx.admin.id,
               path: file_path(ctx.rewrite.id, file.id),
               method: "GET"
             }

      refute inspect(metadata) =~ "payroll"
      refute_received {:telemetry_event, @api_downloaded, _, _}
    end

    test "a HEAD gets the headers, no body and no audit row", ctx do
      file = listed_file(ctx.rewrite, "bytes")

      conn = ctx.plain |> api_conn() |> head(file_path(ctx.rewrite.id, file.id))

      assert conn.status == 200
      assert conn.resp_body == ""
      assert get_resp_header(conn, "content-length") == ["5"]
      assert ["attachment; " <> _] = get_resp_header(conn, "content-disposition")
      assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
      assert_nothing_recorded()
    end

    test "other verbs on the file path are not routed", ctx do
      file = listed_file(ctx.rewrite, "bytes")

      for verb <- [:post, :put, :patch, :delete] do
        conn =
          ctx.plain
          |> api_conn()
          |> put_req_header("content-type", "application/json")
          |> dispatch(@endpoint, verb, file_path(ctx.rewrite.id, file.id), "{}")

        assert conn.status == 404, "#{verb}"
        refute conn.resp_body == "bytes"
      end

      assert_nothing_recorded()
    end
  end

  describe "a file that is not one of the bundle's" do
    test "Another rewrite's file is 404", ctx do
      other = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})
      file = listed_file(other, "theirs")
      # Listed in this rewrite's bundle too, so only the row's owner decides.
      put_bundle(ctx.rewrite, Jason.encode!(%{files: [%{id: file.id}]}))

      conn = download(ctx.plain, ctx.rewrite.id, file.id)

      assert json_response(conn, 404) == @file_not_found
      assert get_resp_header(conn, "content-disposition") == []
      assert_nothing_recorded()

      assert download(ctx.plain, other.id, file.id).resp_body == "theirs"
    end

    test "a stored file the bundle leaves out is 404", ctx do
      _listed = listed_file(ctx.rewrite, "listed")
      left_out = stored_rewrite_file_fixture(ctx.rewrite, "restricted")

      conn = download(ctx.plain, ctx.rewrite.id, left_out.id)

      assert json_response(conn, 404) == @file_not_found
      assert_nothing_recorded()
    end

    test "an unknown or malformed file id gets the same 404", ctx do
      file = listed_file(ctx.rewrite, "bytes")

      for id <- [file.id + 1_000_000, "abc", "1.5", "-1", "0", "99999999999999999999"] do
        assert json_response(download(ctx.plain, ctx.rewrite.id, id), 404) == @file_not_found,
               "#{id}"
      end

      assert_nothing_recorded()
    end

    test "a storage key in place of the id gets the same 404", ctx do
      file = listed_file(ctx.rewrite, "bytes")
      key = URI.encode_www_form(file.storage_key)

      assert json_response(download(ctx.plain, ctx.rewrite.id, key), 404) == @file_not_found
      assert_nothing_recorded()
    end

    test "a file whose stored bytes are missing gets the same 404, and logs no key", ctx do
      file = listed_file(ctx.rewrite, "bytes")
      :ok = Storage.delete(file.storage_key)

      log =
        capture_log(fn ->
          conn = download(ctx.plain, ctx.rewrite.id, file.id)
          assert json_response(conn, 404) == @file_not_found
        end)

      assert log =~ " rewrite_file_id=#{file.id} reason=:not_found"
      refute log =~ file.storage_key
      assert_nothing_recorded()
    end
  end

  describe "storage failures" do
    test "a failure before the first byte is 503, and names no key", ctx do
      file = listed_file(ctx.rewrite, "bytes")
      Process.put(:stream_result, {:error, :storage_unavailable})

      log =
        capture_log(fn ->
          conn = download(ctx.plain, ctx.rewrite.id, file.id)

          assert json_response(conn, 503) == %{
                   "error" => "Attachment storage is unavailable. Try again later."
                 }

          assert get_resp_header(conn, "content-disposition") == []
        end)

      assert log =~ " rewrite_file_id=#{file.id} reason=:storage_unavailable"
      refute log =~ file.storage_key
      assert_nothing_recorded()
    end

    test "a blob shorter than its recorded size aborts the response", ctx do
      file = listed_file(ctx.rewrite, "bytes")
      Process.put(:stream_result, {:ok, ["by"]})

      log =
        capture_log(fn ->
          error =
            assert_raise IncompleteTransfer, fn ->
              download(ctx.plain, ctx.rewrite.id, file.id)
            end

          assert Exception.message(error) =~ "rewrite file #{file.id} ended"
          refute Exception.message(error) =~ file.storage_key
        end)

      assert log =~ " rewrite_file_id=#{file.id} reason=:incomplete"
    end
  end

  describe "the rewrite's status" do
    test "preparing gets 409 not_ready", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :preparing})
      file = stored_rewrite_file_fixture(rewrite, "bytes")

      assert %{"error" => "not_ready"} =
               json_response(download(ctx.plain, rewrite.id, file.id), 409)

      assert_nothing_recorded()
    end

    test "a drafted rewrite's file is served", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :drafted})
      file = listed_file(rewrite, "bytes")

      assert download(ctx.plain, rewrite.id, file.id).status == 200
    end

    test "signed_off and left_in_jira get 409 rewrite_closed", ctx do
      for status <- [:signed_off, :left_in_jira] do
        rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: status})
        file = stored_rewrite_file_fixture(rewrite, "bytes")

        assert %{"error" => "rewrite_closed"} =
                 json_response(download(ctx.plain, rewrite.id, file.id), 409)
      end

      assert_nothing_recorded()
    end
  end

  describe "tokens that may not use the rewrite" do
    setup ctx, do: %{source: listed_file(ctx.rewrite, "bytes")}

    defp assert_rewrite_not_found(plain, rewrite_id, file_id) do
      # The same body for a file that exists and one that does not.
      for id <- [file_id, file_id + 1_000_000] do
        assert json_response(download(plain, rewrite_id, id), 404) == @rewrite_not_found
      end

      assert_nothing_recorded()
    end

    test "a token for another board gets 404", ctx do
      {_token, plain} =
        board_token_for(ctx.admin, workspace_board(ctx.admin, ctx.workspace))

      assert_rewrite_not_found(plain, ctx.rewrite.id, ctx.source.id)
    end

    test "a workspace token for another workspace gets 404", ctx do
      {:ok, {_token, plain}} =
        ApiTokens.create_workspace_api_token(
          ctx.admin,
          org_workspace_fixture(ctx.organization),
          %{name: "Elsewhere", agent_capabilities: ["code_generation"]}
        )

      assert_rewrite_not_found(plain, ctx.rewrite.id, ctx.source.id)
    end

    test "a member's token on the destination board gets 404", ctx do
      {_token, plain} = board_token_for(ctx.member, ctx.board)
      assert_rewrite_not_found(plain, ctx.rewrite.id, ctx.source.id)
    end

    test "a demoted creator gets 404", ctx do
      ctx.admin
      |> Organizations.get_membership()
      |> Ecto.Changeset.change(role: :member)
      |> Repo.update!()

      assert_rewrite_not_found(ctx.plain, ctx.rewrite.id, ctx.source.id)
    end

    test "a rewrite in an archived workspace gets 404", ctx do
      {_token, plain} = board_token_for(ctx.admin, ctx.board)

      {1, _} =
        Workspace
        |> where([w], w.id == ^ctx.workspace.id)
        |> Repo.update_all(set: [archived_at: DateTime.utc_now(:second)])

      assert_rewrite_not_found(plain, ctx.rewrite.id, ctx.source.id)
    end

    test "the creator with the flag off gets 404", ctx do
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.admin)
      assert_rewrite_not_found(ctx.plain, ctx.rewrite.id, ctx.source.id)
    end

    test "a missing or malformed rewrite id gets 404", ctx do
      for id <- [ctx.rewrite.id + 1_000_000, "abc", "0"],
          do: assert_rewrite_not_found(ctx.plain, id, ctx.source.id)
    end

    test "no token gets 401", ctx do
      conn = get(build_conn(), file_path(ctx.rewrite.id, ctx.source.id))
      assert %{"error" => _} = json_response(conn, 401)
      assert_nothing_recorded()
    end

    defp assert_revoked(plain, ctx) do
      conn = download(plain, ctx.rewrite.id, ctx.source.id)
      assert json_response(conn, 401) == %{"error" => "Invalid API token"}
      assert_nothing_recorded()
    end

    # Both actions revoke the token, so it never reaches the 404 above.
    test "archiving the workspace revokes its token, which gets 401", ctx do
      empty = org_workspace_fixture(ctx.organization)

      {:ok, {_token, plain}} =
        ApiTokens.create_workspace_api_token(ctx.admin, empty, %{
          name: "Archived",
          agent_capabilities: ["code_generation"]
        })

      {:ok, _workspace} = OrgWorkspaces.archive_workspace(ctx.admin, empty.id)
      assert_revoked(plain, ctx)
    end

    test "removing the creator as an org-admin revokes their tokens, which get 401", ctx do
      {_token, board_plain} = board_token_for(ctx.admin, ctx.board)
      other = user_fixture()
      organization_member_fixture(ctx.organization, other, :org_admin)

      {:ok, _membership} =
        Organizations.remove_org_admin(admin_fixture(), ctx.organization, ctx.admin)

      for plain <- [ctx.plain, board_plain], do: assert_revoked(plain, ctx)
    end
  end

  describe "the :import_rewrite rate limit" do
    test "Rate limit 429", ctx do
      file = listed_file(ctx.rewrite, "bytes")
      limit(2)

      # Shared with the other rewrite routes, and a refused request counts.
      status = ctx.plain |> api_conn() |> get("/api/import_rewrites/#{ctx.rewrite.id}")
      assert status.status == 200
      assert download(ctx.plain, ctx.rewrite.id, "abc").status == 404

      conn = download(ctx.plain, ctx.rewrite.id, file.id)

      assert json_response(conn, 429) == %{"error" => "Too many requests"}
      assert [retry_after] = get_resp_header(conn, "retry-after")
      assert String.to_integer(retry_after) in 1..61
      assert_nothing_recorded()

      # Per token: the board token has its own bucket.
      {_token, plain} = board_token_for(ctx.admin, ctx.board)
      assert download(plain, ctx.rewrite.id, file.id).status == 200
    end
  end
end
