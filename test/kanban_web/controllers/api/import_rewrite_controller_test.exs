defmodule KanbanWeb.API.ImportRewriteControllerTest do
  @moduledoc """
  `GET /api/import_rewrites/:id` and `GET /api/import_rewrites/:id/bundle`
  (W3084): the bytes and the hash header, the status refusals, the rate
  limit, and the uniform 404 for every token that may not use a rewrite.
  """
  # Not async: tests toggle feature flags, switch plan enforcement on and
  # turn the rate limiter back on, all application-wide.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.ApiTokens
  alias Kanban.AuditLog
  alias Kanban.Boards.Board
  alias Kanban.Columns
  alias Kanban.FeatureFlags
  alias Kanban.Imports.Rewrite
  alias Kanban.Organizations
  alias Kanban.Repo
  alias Kanban.Workspaces.Workspace

  @moduletag capture_log: true

  @not_found_body %{"error" => "Rewrite not found"}
  @audit_fetched [:kanban, :audit, :import_bundle_fetched]
  @api_fetched [:kanban, :api, :import_bundle_fetched]
  @plan_refused [:kanban, :plan, :feature_refused]

  setup do
    restore_env_on_exit(Kanban.RateLimit)

    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization)

    for user <- [admin, member], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    board = workspace_board(admin, workspace)
    other_board = workspace_board(admin, workspace)
    run = run_fixture(workspace, %{status: :imported, created_by_id: admin.id})
    rewrite = rewrite_fixture(run, board, %{status: :pending})

    {:ok, {workspace_token, workspace_plain}} =
      ApiTokens.create_workspace_api_token(admin, workspace, %{
        name: "Rewrites",
        agent_capabilities: ["code_generation"]
      })

    {:ok, {board_token, board_plain}} =
      ApiTokens.create_api_token(admin, board, %{"name" => "Destination board"})

    %{
      organization: organization,
      admin: admin,
      member: member,
      workspace: workspace,
      board: board,
      other_board: other_board,
      run: run,
      rewrite: rewrite,
      workspace_token: workspace_token,
      workspace_plain: workspace_plain,
      board_token: board_token,
      board_plain: board_plain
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

  defp api_conn(plain) do
    build_conn()
    |> put_req_header("accept", "application/json")
    |> put_req_header("authorization", "Bearer #{plain}")
  end

  defp show(plain, id), do: plain |> api_conn() |> get("/api/import_rewrites/#{id}")
  defp bundle(plain, id), do: plain |> api_conn() |> get("/api/import_rewrites/#{id}/bundle")

  defp board_token_for(user, board) do
    {:ok, {_token, plain}} = ApiTokens.create_api_token(user, board, %{"name" => "Other"})
    plain
  end

  defp demote(user) do
    user
    |> Organizations.get_membership()
    |> Ecto.Changeset.change(role: :member)
    |> Repo.update!()
  end

  defp fetched_events, do: AuditLog.list_events([action: "import_bundle_fetched"], order: :asc)

  describe "GET /api/import_rewrites/:id" do
    test "show returns status, hash and board", ctx do
      conn = show(ctx.workspace_plain, ctx.rewrite.id)

      assert json_response(conn, 200) == %{
               "data" => %{
                 "id" => ctx.rewrite.id,
                 "status" => "pending",
                 "bundle_sha256" => ctx.rewrite.bundle_sha256,
                 "board" => %{"id" => ctx.board.id, "name" => ctx.board.name},
                 "goal" => nil,
                 "send_back_note" => nil
               }
             }

      assert get_resp_header(conn, "cache-control") == ["private, no-store"]
    end

    test "a workspace token needs no X-Stride-Board header, and one naming another board is ignored",
         ctx do
      # A board outside the token's workspace: a board-bound route would
      # answer 404 Board not found for this selector.
      elsewhere = ai_optimized_board_fixture(ctx.admin)

      conn =
        ctx.workspace_plain
        |> api_conn()
        |> put_req_header("x-stride-board", to_string(elsewhere.id))
        |> get("/api/import_rewrites/#{ctx.rewrite.id}")

      assert json_response(conn, 200)["data"]["board"]["id"] == ctx.board.id
    end

    test "the destination board's token is served", ctx do
      assert json_response(show(ctx.board_plain, ctx.rewrite.id), 200)["data"]["id"] ==
               ctx.rewrite.id
    end

    test "names the split epic's goal and the send-back note", ctx do
      ready = ctx.board |> Columns.list_columns() |> hd()
      goal = task_fixture(ready, %{type: :goal, title: "Billing"})

      rewrite =
        rewrite_fixture(ctx.run, ctx.board, %{
          status: :pending,
          goal_id: goal.id,
          send_back_note: "Split the payments work"
        })

      data = json_response(show(ctx.workspace_plain, rewrite.id), 200)["data"]
      assert data["goal"] == %{"id" => goal.id, "identifier" => goal.identifier}
      assert data["send_back_note"] == "Split the payments work"
    end

    test "a preparing rewrite is served with no hash", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :preparing})
      data = json_response(show(ctx.workspace_plain, rewrite.id), 200)["data"]

      assert data["status"] == "preparing"
      assert data["bundle_sha256"] == nil
    end

    test "signed_off and left_in_jira give 409 rewrite_closed", ctx do
      for status <- [:signed_off, :left_in_jira] do
        rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: status})

        assert %{"error" => "rewrite_closed"} =
                 json_response(show(ctx.workspace_plain, rewrite.id), 409)
      end
    end
  end

  describe "GET /api/import_rewrites/:id/bundle" do
    test "bundle returns exact bytes with the hash header", ctx do
      attach_telemetry([@audit_fetched, @api_fetched])
      # Not what a JSON encoder would write: spacing, key order, a newline
      # and a non-ASCII character all have to survive untouched.
      bytes = ~s({"b": 1,  "a":[ "é" ]}\n)
      hash = Rewrite.sha256_hex(bytes)

      rewrite =
        rewrite_fixture(ctx.run, ctx.board, %{
          status: :pending,
          bundle_json: bytes,
          bundle_sha256: hash
        })

      conn = bundle(ctx.workspace_plain, rewrite.id)

      assert conn.status == 200
      assert conn.resp_body === bytes
      assert get_resp_header(conn, "x-stride-bundle-sha256") == [hash]
      assert Rewrite.sha256_hex(conn.resp_body) == hash
      assert [content_type] = get_resp_header(conn, "content-type")
      assert content_type =~ "application/json"
      assert get_resp_header(conn, "cache-control") == ["private, no-store"]
      assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]

      assert [event] = fetched_events()
      assert event.metadata["user_id"] == ctx.admin.id
      assert event.metadata["token_id"] == ctx.workspace_token.id
      assert event.metadata["run_id"] == ctx.run.id
      assert event.metadata["rewrite_id"] == rewrite.id
      assert event.metadata["workspace_id"] == ctx.workspace.id
      assert event.metadata["organization_id"] == ctx.organization.id

      assert_received {:telemetry_event, @audit_fetched, %{count: 1}, audit_meta}
      assert audit_meta.token_id == ctx.workspace_token.id

      assert_received {:telemetry_event, @api_fetched, %{count: 1}, api_meta}
      assert api_meta.rewrite_id == rewrite.id
      assert api_meta.api_token_id == ctx.workspace_token.id
      assert api_meta.board_id == ctx.board.id
      assert api_meta.user_id == ctx.admin.id
      refute Map.has_key?(api_meta, :token)
    end

    test "the destination board's token is served and audited with its id", ctx do
      conn = bundle(ctx.board_plain, ctx.rewrite.id)

      assert conn.resp_body === ctx.rewrite.bundle_json
      assert [event] = fetched_events()
      assert event.metadata["token_id"] == ctx.board_token.id
    end

    test "a drafted rewrite's bundle is served", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :drafted})
      assert bundle(ctx.workspace_plain, rewrite.id).status == 200
    end

    test "preparing gets 409 not_ready", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :preparing})

      assert %{"error" => "not_ready", "message" => _} =
               json_response(bundle(ctx.workspace_plain, rewrite.id), 409)

      assert fetched_events() == []
    end

    test "signed_off and left_in_jira give 409 rewrite_closed", ctx do
      for status <- [:signed_off, :left_in_jira] do
        rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: status})

        assert %{"error" => "rewrite_closed"} =
                 json_response(bundle(ctx.workspace_plain, rewrite.id), 409)
      end

      assert fetched_events() == []
    end

    test "a HEAD gets the headers, no body and no audit row", ctx do
      conn =
        ctx.workspace_plain
        |> api_conn()
        |> head("/api/import_rewrites/#{ctx.rewrite.id}/bundle")

      assert conn.status == 200
      assert conn.resp_body == ""
      assert get_resp_header(conn, "x-stride-bundle-sha256") == [ctx.rewrite.bundle_sha256]
      assert fetched_events() == []
    end
  end

  describe "tokens that may not use the rewrite" do
    test "Wrong board token gets 404", ctx do
      plain = board_token_for(ctx.admin, ctx.other_board)

      assert json_response(show(plain, ctx.rewrite.id), 404) == @not_found_body
      assert json_response(bundle(plain, ctx.rewrite.id), 404) == @not_found_body
      assert fetched_events() == []
    end

    test "a workspace token for another workspace gets 404", ctx do
      other_workspace = org_workspace_fixture(ctx.organization)

      {:ok, {_token, plain}} =
        ApiTokens.create_workspace_api_token(ctx.admin, other_workspace, %{
          name: "Elsewhere",
          agent_capabilities: ["code_generation"]
        })

      assert json_response(show(plain, ctx.rewrite.id), 404) == @not_found_body
      assert json_response(bundle(plain, ctx.rewrite.id), 404) == @not_found_body
    end

    test "a member's token on the destination board gets 404", ctx do
      plain = board_token_for(ctx.member, ctx.board)

      assert json_response(show(plain, ctx.rewrite.id), 404) == @not_found_body
      assert json_response(bundle(plain, ctx.rewrite.id), 404) == @not_found_body
      assert AuditLog.list_events([action: "import_action_refused"], order: :asc) == []
    end

    test "Demoted creator gets 404", ctx do
      assert show(ctx.board_plain, ctx.rewrite.id).status == 200

      demote(ctx.admin)

      assert json_response(show(ctx.board_plain, ctx.rewrite.id), 404) == @not_found_body
      assert json_response(bundle(ctx.board_plain, ctx.rewrite.id), 404) == @not_found_body
      assert fetched_events() == []
    end

    test "a demoted creator's workspace token gets the same 404", ctx do
      assert show(ctx.workspace_plain, ctx.rewrite.id).status == 200

      demote(ctx.admin)

      assert json_response(show(ctx.workspace_plain, ctx.rewrite.id), 404) == @not_found_body
    end

    test "a rewrite in an archived workspace gets 404", ctx do
      {1, _} =
        Workspace
        |> where([w], w.id == ^ctx.workspace.id)
        |> Repo.update_all(set: [archived_at: DateTime.utc_now(:second)])

      assert json_response(show(ctx.board_plain, ctx.rewrite.id), 404) == @not_found_body
      assert json_response(bundle(ctx.board_plain, ctx.rewrite.id), 404) == @not_found_body
      assert fetched_events() == []
    end

    test "the creator with the flag off gets 404", ctx do
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.admin)

      assert json_response(show(ctx.workspace_plain, ctx.rewrite.id), 404) == @not_found_body
      assert json_response(bundle(ctx.workspace_plain, ctx.rewrite.id), 404) == @not_found_body
    end

    test "a missing or malformed id gets 404", ctx do
      missing = ctx.rewrite.id + 1_000_000

      for id <- [missing, "abc", "-1", "0", "99999999999999999999"] do
        assert json_response(show(ctx.workspace_plain, id), 404) == @not_found_body
        assert json_response(bundle(ctx.workspace_plain, id), 404) == @not_found_body
      end
    end

    test "a rewrite in a personal workspace gets 404 under plan enforcement, never 403", ctx do
      attach_telemetry(@plan_refused)
      enforce_plans()

      personal_board = ai_optimized_board_fixture(ctx.admin)
      personal = Repo.preload(personal_board, :workspace).workspace
      run = run_fixture(personal, %{status: :imported, created_by_id: ctx.admin.id})
      rewrite = rewrite_fixture(run, personal_board, %{status: :pending})
      plain = board_token_for(ctx.admin, personal_board)

      assert json_response(show(plain, rewrite.id), 404) == @not_found_body
      assert json_response(bundle(plain, rewrite.id), 404) == @not_found_body
      refute_received {:telemetry_event, @plan_refused, _, _}
    end

    test "the destination workspace is served under plan enforcement", ctx do
      enforce_plans()
      assert show(ctx.workspace_plain, ctx.rewrite.id).status == 200
    end
  end

  describe "the :import_rewrite rate limit" do
    test "Rate limit gives 429", ctx do
      limit(2)

      assert show(ctx.workspace_plain, ctx.rewrite.id).status == 200
      assert bundle(ctx.workspace_plain, ctx.rewrite.id).status == 200

      conn = show(ctx.workspace_plain, ctx.rewrite.id)

      assert json_response(conn, 429) == %{"error" => "Too many requests"}
      assert [retry_after] = get_resp_header(conn, "retry-after")
      assert String.to_integer(retry_after) in 1..61

      # Per token: the board token has its own bucket.
      assert show(ctx.board_plain, ctx.rewrite.id).status == 200
    end

    test "refused requests count, so probing ids is limited too", ctx do
      limit(2)
      missing = ctx.rewrite.id + 1_000_000

      assert show(ctx.workspace_plain, missing).status == 404
      assert show(ctx.workspace_plain, missing).status == 404
      assert show(ctx.workspace_plain, ctx.rewrite.id).status == 429
    end

    test "the flag is checked first, so a flag-off token gets 404, not 429", ctx do
      limit(1)
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.admin)

      for _ <- 1..3 do
        assert json_response(show(ctx.workspace_plain, ctx.rewrite.id), 404) == @not_found_body
      end
    end
  end
end
