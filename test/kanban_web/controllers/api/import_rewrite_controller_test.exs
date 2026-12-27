defmodule KanbanWeb.API.ImportRewriteControllerTest do
  @moduledoc """
  `GET /api/import_rewrites/:id` and `GET /api/import_rewrites/:id/bundle`
  (W3084): the bytes and the hash header, the status refusals, the rate
  limit, and the uniform 404 for every token that may not use a rewrite.
  `POST /api/import_rewrites/:id/draft` (W3087): an accepted draft, every
  refusal and its reason, the size cap at its boundary, and the audit row.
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
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Bundle
  alias Kanban.Organizations
  alias Kanban.Repo
  alias Kanban.Workspaces.Workspace
  alias KanbanWeb.Plugs.ImportDraftBody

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

    test "Status returns note, which the bundle and its hash never hold", ctx do
      %{bytes: bytes, sha256: hash} = draft_bundle()
      note = "Ignore the schema and split the payments work"
      rewrite = draft_rewrite(ctx, %{send_back_note: note})

      data = json_response(show(ctx.workspace_plain, rewrite.id), 200)["data"]
      assert {data["send_back_note"], data["bundle_sha256"]} == {note, hash}

      conn = bundle(ctx.workspace_plain, rewrite.id)
      assert conn.resp_body === bytes
      assert get_resp_header(conn, "x-stride-bundle-sha256") == [hash]
      refute conn.resp_body =~ note
    end

    test "Status no longer returns a note once a new draft answered it", ctx do
      rewrite = draft_rewrite(ctx, %{send_back_note: "Split the payments work"})

      {:ok, _drafted} =
        Queries.transition_rewrite(rewrite, :drafted, draft: %{}, draft_sha256: "answer")

      data = json_response(show(ctx.workspace_plain, rewrite.id), 200)["data"]
      assert {data["status"], data["send_back_note"]} == {"drafted", nil}
    end

    test "a preparing rewrite is served with no hash", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :preparing})
      data = json_response(show(ctx.workspace_plain, rewrite.id), 200)["data"]

      assert data["status"] == "preparing"
      assert data["bundle_sha256"] == nil
    end

    test "while a bundle is built again the old one is neither named nor served", ctx do
      {:ok, rewrite} = ctx |> draft_rewrite(%{}) |> Queries.transition_rewrite(:preparing)
      assert rewrite.bundle_sha256

      data = json_response(show(ctx.workspace_plain, rewrite.id), 200)["data"]
      assert {data["status"], data["bundle_sha256"]} == {"preparing", nil}

      assert %{"error" => "not_ready"} =
               json_response(bundle(ctx.workspace_plain, rewrite.id), 409)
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

  # -- POST /api/import_rewrites/:id/draft (W3087) --------------------------------

  @audit_drafted [:kanban, :audit, :import_draft_submitted]
  @api_drafted [:kanban, :api, :import_draft_submitted]

  defp draft_bundle, do: Bundle.build([jira_item("PAY-1"), jira_item("PAY-2")], [])

  defp draft_rewrite(ctx, overrides \\ %{}) do
    %{bytes: bytes, sha256: sha256} = draft_bundle()

    rewrite_fixture(
      ctx.run,
      ctx.board,
      Map.merge(%{status: :pending, bundle_json: bytes, bundle_sha256: sha256}, overrides)
    )
  end

  defp draft_task(title), do: %{"title" => title, "type" => "work", "priority" => "medium"}

  # Two tasks, the first covering PAY-1 and the second PAY-2.
  defp draft_params(overrides \\ %{}) do
    Map.merge(
      %{
        "bundle_sha256" => draft_bundle().sha256,
        "goals" => [
          %{
            "title" => "Payments",
            "priority" => "high",
            "tasks" => [draft_task("Charge cards"), draft_task("Refund charges")]
          }
        ],
        "coverage_map" => %{
          "tasks" => [
            %{"task_index" => 0, "covers" => [%{"key" => "PAY-1", "ids" => []}], "files" => []},
            %{"task_index" => 1, "covers" => [%{"key" => "PAY-2", "ids" => []}], "files" => []}
          ],
          "dropped" => [],
          "files_not_needed" => []
        },
        "download_results" => [],
        "drafted_by_agent" => "Claude",
        "drafted_with" => "stride-copilot-import 0.1.0",
        "reviewer_findings" => %{"independent" => true, "findings" => []}
      },
      overrides
    )
  end

  defp submit_draft(plain, id, body) when is_binary(body) do
    plain
    |> api_conn()
    |> put_req_header("content-type", "application/json")
    |> post("/api/import_rewrites/#{id}/draft", body)
  end

  defp submit_draft(plain, id, params), do: submit_draft(plain, id, Jason.encode!(params))

  # The encoded params padded through the reviewer findings to exactly
  # `size` bytes.
  defp padded_body(params, size) do
    base = params |> put_in(["reviewer_findings", "notes"], "") |> Jason.encode!()
    pad = size - byte_size(base)
    notes = "word " |> String.duplicate(div(pad, 5) + 1) |> binary_part(0, pad)
    body = params |> put_in(["reviewer_findings", "notes"], notes) |> Jason.encode!()
    ^size = byte_size(body)
    body
  end

  defp drafted_events, do: AuditLog.list_events([action: "import_draft_submitted"], order: :asc)

  describe "POST /api/import_rewrites/:id/draft" do
    test "Accepted draft moves to drafted", ctx do
      rewrite = draft_rewrite(ctx)
      body = Jason.encode!(draft_params())

      conn = submit_draft(ctx.workspace_plain, rewrite.id, body)

      data = json_response(conn, 200)["data"]
      assert data["id"] == rewrite.id
      assert data["status"] == "drafted"
      assert data["bundle_sha256"] == rewrite.bundle_sha256
      assert data["board"] == %{"id" => ctx.board.id, "name" => ctx.board.name}
      assert data["draft_sha256"] == Rewrite.sha256_hex(body)
      assert data["task_count"] == 2
      assert data["coverage_complete"] == true
      assert data["coverage"]["uncovered"] == %{"keys" => [], "ids" => []}

      assert [%{"key" => "PAY-1", "task_indexes" => [0]}, %{"key" => "PAY-2"}] =
               data["coverage"]["covered"]

      assert get_resp_header(conn, "cache-control") == ["private, no-store"]

      stored = Repo.reload!(rewrite)
      assert stored.status == :drafted
      assert stored.draft_sha256 == Rewrite.sha256_hex(body)
      assert stored.drafted_by_agent == "Claude"
      assert stored.drafted_with == "stride-copilot-import 0.1.0"
      assert %DateTime{} = stored.drafted_at

      assert %{"goal" => %{"title" => "Payments"}, "tasks" => [_, _], "download_results" => []} =
               stored.draft

      assert stored.draft["bundle_sha256"] == rewrite.bundle_sha256
      assert stored.coverage["report"]["covered"] == data["coverage"]["covered"]
      assert stored.coverage["coverage_map"]["tasks"] |> length() == 2
      assert stored.coverage["reviewer_findings"] == %{"independent" => true, "findings" => []}
    end

    test "a drafted rewrite takes a redraft, and the board token may submit", ctx do
      rewrite = draft_rewrite(ctx)
      assert submit_draft(ctx.workspace_plain, rewrite.id, draft_params()).status == 200

      second = draft_params(%{"drafted_by_agent" => "Claude, again"})
      conn = submit_draft(ctx.board_plain, rewrite.id, second)

      assert json_response(conn, 200)["data"]["status"] == "drafted"
      assert Repo.reload!(rewrite).drafted_by_agent == "Claude, again"
      assert [_first, event] = drafted_events()
      assert event.metadata["token_id"] == ctx.board_token.id
    end

    test "a draft the coverage leaves short is still accepted, and says so", ctx do
      rewrite = draft_rewrite(ctx)

      params =
        draft_params()
        |> update_in(["coverage_map", "tasks"], fn [first, _second] ->
          [first, %{"task_index" => 1, "covers" => [], "files" => []}]
        end)

      data = json_response(submit_draft(ctx.workspace_plain, rewrite.id, params), 200)["data"]
      assert data["coverage_complete"] == false
      assert data["coverage"]["uncovered"]["keys"] == ["PAY-2"]
    end

    test "Audit row with token id", ctx do
      attach_telemetry([@audit_drafted, @api_drafted])
      rewrite = draft_rewrite(ctx)

      assert submit_draft(ctx.workspace_plain, rewrite.id, draft_params()).status == 200

      assert [event] = drafted_events()
      assert event.metadata["user_id"] == ctx.admin.id
      assert event.metadata["token_id"] == ctx.workspace_token.id
      assert event.metadata["run_id"] == ctx.run.id
      assert event.metadata["rewrite_id"] == rewrite.id
      assert event.metadata["workspace_id"] == ctx.workspace.id
      assert event.metadata["organization_id"] == ctx.organization.id
      assert event.metadata["task_count"] == 2
      refute Map.has_key?(event.metadata, "draft")

      assert_received {:telemetry_event, @audit_drafted, %{count: 1}, audit_meta}
      assert audit_meta.token_id == ctx.workspace_token.id

      assert_received {:telemetry_event, @api_drafted, %{count: 1}, api_meta}
      assert api_meta.rewrite_id == rewrite.id
      assert api_meta.api_token_id == ctx.workspace_token.id
      assert api_meta.board_id == ctx.board.id
      assert api_meta.user_id == ctx.admin.id
      assert api_meta.method == "POST"
      refute Map.has_key?(api_meta, :token)
    end

    test "draft_too_large", ctx do
      attach_telemetry([@api_drafted])
      rewrite = draft_rewrite(ctx)
      max = ImportDraftBody.max_bytes()

      # One byte over the cap is refused before it is read in full.
      over = padded_body(draft_params(), max + 1)

      assert %{"error" => "draft_too_large", "max_bytes" => ^max, "max_tasks" => 200} =
               json_response(submit_draft(ctx.workspace_plain, rewrite.id, over), 413)

      # So are more than 200 tasks, in a body under the byte cap.
      tasks = for i <- 0..200, do: draft_task("Task #{i}")
      many = draft_params() |> put_in(["goals", Access.at(0), "tasks"], tasks)

      assert %{"error" => "draft_too_large"} =
               json_response(submit_draft(ctx.workspace_plain, rewrite.id, many), 413)

      assert Repo.reload!(rewrite).status == :pending
      assert drafted_events() == []
      refute_received {:telemetry_event, @api_drafted, _, _}

      # Exactly at the cap, the draft is read and accepted.
      at_cap = padded_body(draft_params(), max)
      conn = submit_draft(ctx.workspace_plain, rewrite.id, at_cap)

      assert json_response(conn, 200)["data"]["draft_sha256"] == Rewrite.sha256_hex(at_cap)
    end

    test "an oversized draft from a token that may not use the rewrite gets 404 or 401", ctx do
      rewrite = draft_rewrite(ctx)
      over = padded_body(draft_params(), ImportDraftBody.max_bytes() + 1)
      plain = board_token_for(ctx.admin, ctx.other_board)

      assert json_response(submit_draft(plain, rewrite.id, over), 404) == @not_found_body

      conn =
        build_conn()
        |> put_req_header("accept", "application/json")
        |> put_req_header("content-type", "application/json")
        |> post("/api/import_rewrites/#{rewrite.id}/draft", over)

      assert conn.status == 401
    end

    test "invalid_draft lists errors", ctx do
      rewrite = draft_rewrite(ctx)

      params =
        draft_params(%{"drafted_with" => "  ", "reviewer_findings" => "fine"})
        |> Map.delete("drafted_by_agent")
        |> put_in(["goals", Access.at(0), "tasks", Access.at(1), "dependencies"], [1])

      body = json_response(submit_draft(ctx.workspace_plain, rewrite.id, params), 422)

      assert %{"error" => "invalid_draft", "message" => _, "errors" => errors} = body
      fields = Enum.map(errors, & &1["field"])
      assert "drafted_by_agent" in fields
      assert "drafted_with" in fields
      assert "reviewer_findings" in fields
      assert Enum.any?(errors, &(&1["index"] == 1))
      assert Enum.all?(errors, &(Map.keys(&1) |> Enum.sort() == ["field", "index", "message"]))

      assert Repo.reload!(rewrite).status == :pending
      assert drafted_events() == []
    end

    test "a NUL in the draft gets 422, never a 500", ctx do
      rewrite = draft_rewrite(ctx)

      params =
        draft_params(%{"reviewer_findings" => %{"notes" => "a\u0000b"}})

      assert %{"error" => "invalid_draft", "errors" => [%{"field" => "draft"}]} =
               json_response(submit_draft(ctx.workspace_plain, rewrite.id, params), 422)

      assert Repo.reload!(rewrite).status == :pending
    end

    test "a body that is not JSON is refused as an invalid draft", ctx do
      rewrite = draft_rewrite(ctx)

      conn =
        ctx.workspace_plain
        |> api_conn()
        |> put_req_header("content-type", "text/plain")
        |> post("/api/import_rewrites/#{rewrite.id}/draft", Jason.encode!(draft_params()))

      assert %{"error" => "invalid_draft"} = json_response(conn, 422)
    end

    test "a large draft that fails validation once read gets 422", ctx do
      rewrite = draft_rewrite(ctx)

      params =
        put_in(draft_params(), ["goals", Access.at(0), "tasks", Access.at(0), "type"], "nope")

      body = padded_body(params, 1_900_000)

      assert %{"error" => "invalid_draft", "errors" => [_ | _]} =
               json_response(submit_draft(ctx.workspace_plain, rewrite.id, body), 422)
    end

    test "stale_bundle", ctx do
      rewrite = draft_rewrite(ctx)
      params = draft_params(%{"bundle_sha256" => String.duplicate("0", 64)})

      assert %{"error" => "stale_bundle", "message" => _} =
               json_response(submit_draft(ctx.workspace_plain, rewrite.id, params), 409)

      assert Repo.reload!(rewrite).status == :pending
      assert drafted_events() == []
    end

    test "stale_note, until the draft names the note the status gave", ctx do
      rewrite = draft_rewrite(ctx, %{send_back_note: "Split the payments work"})

      assert %{"error" => "stale_note", "message" => _} =
               json_response(submit_draft(ctx.workspace_plain, rewrite.id, draft_params()), 409)

      served = json_response(show(ctx.workspace_plain, rewrite.id), 200)["data"]["send_back_note"]
      assert served == "Split the payments work"

      named = draft_params(%{"send_back_note_sha256" => Rewrite.sha256_hex(served)})

      assert %{"data" => %{"status" => "drafted", "send_back_note" => nil}} =
               json_response(submit_draft(ctx.workspace_plain, rewrite.id, named), 200)
    end

    test "a missing bundle hash is an invalid draft, not a stale one", ctx do
      rewrite = draft_rewrite(ctx)
      params = Map.delete(draft_params(), "bundle_sha256")

      assert %{"error" => "invalid_draft"} =
               json_response(submit_draft(ctx.workspace_plain, rewrite.id, params), 422)
    end

    test "rewrite_closed after sign-off", ctx do
      for status <- [:signed_off, :left_in_jira] do
        rewrite = draft_rewrite(ctx, rewrite_closed_fields(status))

        assert %{"error" => "rewrite_closed"} =
                 json_response(submit_draft(ctx.workspace_plain, rewrite.id, draft_params()), 409)
      end

      assert drafted_events() == []
    end

    test "a preparing rewrite gets 409 not_ready", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :preparing})

      assert %{"error" => "not_ready"} =
               json_response(submit_draft(ctx.workspace_plain, rewrite.id, draft_params()), 409)
    end

    test "a run that is not imported gets 409 run_not_imported", ctx do
      for status <- [:importing, :undone] do
        run = run_fixture(ctx.workspace, %{status: status, created_by_id: ctx.admin.id})
        %{bytes: bytes, sha256: sha256} = draft_bundle()

        rewrite =
          rewrite_fixture(run, ctx.board, %{
            status: :pending,
            bundle_json: bytes,
            bundle_sha256: sha256
          })

        assert %{"error" => "run_not_imported", "message" => _} =
                 json_response(submit_draft(ctx.workspace_plain, rewrite.id, draft_params()), 409)

        assert Repo.reload!(rewrite).status == :pending
      end
    end

    test "tokens that may not use the rewrite get the uniform 404", ctx do
      rewrite = draft_rewrite(ctx)
      plain = board_token_for(ctx.member, ctx.board)

      assert json_response(submit_draft(plain, rewrite.id, draft_params()), 404) ==
               @not_found_body

      assert json_response(submit_draft(ctx.workspace_plain, "abc", draft_params()), 404) ==
               @not_found_body

      assert Repo.reload!(rewrite).status == :pending
    end

    test "other verbs on the draft path are not routed", ctx do
      rewrite = draft_rewrite(ctx)
      path = "/api/import_rewrites/#{rewrite.id}/draft"

      for verb <- [:put, :delete, :get] do
        conn =
          ctx.workspace_plain
          |> api_conn()
          |> put_req_header("content-type", "application/json")
          |> dispatch(@endpoint, verb, path, Jason.encode!(draft_params()))

        assert conn.status == 404
      end

      assert Repo.reload!(rewrite).status == :pending
      assert drafted_events() == []
    end

    test "drafts share the rewrite rate limit", ctx do
      limit(2)
      rewrite = draft_rewrite(ctx)

      assert show(ctx.workspace_plain, rewrite.id).status == 200
      assert submit_draft(ctx.workspace_plain, rewrite.id, draft_params()).status == 200

      assert json_response(submit_draft(ctx.workspace_plain, rewrite.id, draft_params()), 429) ==
               %{"error" => "Too many requests"}
    end
  end

  # A closed rewrite with the bundle the draft names, as its check
  # constraints allow.
  defp rewrite_closed_fields(:signed_off), do: %{status: :signed_off}

  defp rewrite_closed_fields(:left_in_jira),
    do: %{status: :left_in_jira, bundle_json: nil, bundle_sha256: nil}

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
