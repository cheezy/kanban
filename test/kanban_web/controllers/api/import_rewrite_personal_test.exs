defmodule KanbanWeb.API.ImportRewritePersonalTest do
  @moduledoc """
  Jira imports are Organization-only, whether or not plans are enforced
  (W3225, design sections 16.6 and 19): a rewrite in a personal workspace is
  the uniform `404` on all four rewrite endpoints for its own board's token,
  and the same rewrite in an Organization workspace is served. The app cannot
  make a run in a personal workspace, so these are made by fixtures.
  """
  # Not async: tests toggle feature flags, switch plan enforcement on and
  # point the local storage root at their own, all application-wide.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.ApiTokens
  alias Kanban.Attachments.Storage.Local
  alias Kanban.AuditLog
  alias Kanban.Boards.Board
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Bundle
  alias Kanban.Repo

  @moduletag :tmp_dir
  @moduletag capture_log: true

  @not_found_body %{"error" => "Rewrite not found"}
  @plan_refused [:kanban, :plan, :feature_refused]
  @file_bytes "notes from Jira"
  @audit_actions ~w(import_bundle_fetched import_rewrite_file_downloaded
                    import_draft_submitted import_action_refused)

  setup %{tmp_dir: tmp_dir} do
    previous = Application.fetch_env!(:kanban, Local)
    on_exit(fn -> Application.put_env(:kanban, Local, previous) end)
    Application.put_env(:kanban, Local, root: Path.join(tmp_dir, "root"))

    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)
    workspace = org_workspace_fixture(organization)

    # The board of an org-admin's own personal workspace: only the workspace
    # tells it from the Organization's board.
    %{
      admin: admin,
      workspace: workspace,
      personal_board: ai_optimized_board_fixture(admin),
      org_board: workspace_board(admin, workspace)
    }
  end

  defp workspace_board(owner, workspace) do
    board = ai_optimized_board_fixture(owner)

    {1, _} =
      Board |> where([b], b.id == ^board.id) |> Repo.update_all(set: [workspace_id: workspace.id])

    Repo.reload!(board)
  end

  # An imported run into `board`'s workspace with a rewrite to draft, another
  # whose bundle lists a stored file, and a token for the board.
  defp destination(owner, board) do
    workspace = Repo.preload(board, :workspace).workspace
    run = run_fixture(workspace, %{status: :imported, created_by_id: owner.id})
    %{bytes: bytes, sha256: sha256} = Bundle.build(payment_items(), [])

    rewrite =
      rewrite_fixture(run, board, %{status: :pending, bundle_json: bytes, bundle_sha256: sha256})

    with_file = rewrite_fixture(run, board, %{status: :pending})
    file = stored_rewrite_file_fixture(with_file, @file_bytes)
    list_file(with_file, file)

    %{
      run: run,
      rewrite: rewrite,
      with_file: with_file,
      file: file,
      board_plain: board_token(owner, board)
    }
  end

  defp list_file(rewrite, file) do
    bytes = Jason.encode!(%{items: [], files: [%{id: file.id}]})

    {1, _} =
      Rewrite
      |> where([r], r.id == ^rewrite.id)
      |> Repo.update_all(set: [bundle_json: bytes, bundle_sha256: Rewrite.sha256_hex(bytes)])
  end

  defp board_token(user, board) do
    {:ok, {_token, plain}} = ApiTokens.create_api_token(user, board, %{"name" => "Board"})
    plain
  end

  defp workspace_token(user, workspace) do
    {:ok, {_token, plain}} =
      ApiTokens.create_workspace_api_token(user, workspace, %{
        name: "Rewrites",
        agent_capabilities: ["code_generation"]
      })

    plain
  end

  defp api_conn(plain) do
    build_conn()
    |> put_req_header("accept", "application/json")
    |> put_req_header("content-type", "application/json")
    |> put_req_header("authorization", "Bearer #{plain}")
  end

  # Every rewrite endpoint, the draft last because it changes the rewrite.
  defp call_all(plain, %{rewrite: rewrite, with_file: with_file, file: file}) do
    path = "/api/import_rewrites/#{rewrite.id}"

    [
      show: plain |> api_conn() |> get(path),
      bundle: plain |> api_conn() |> get(path <> "/bundle"),
      file: plain |> api_conn() |> get("/api/import_rewrites/#{with_file.id}/files/#{file.id}"),
      draft: plain |> api_conn() |> post(path <> "/draft", draft_body(rewrite))
    ]
  end

  defp draft_body(rewrite) do
    %{"items" => [%{"description" => [%{"id" => first_id} | _]} | _]} =
      Jason.decode!(rewrite.bundle_json)

    rewrite.bundle_sha256 |> draft_params(first_id) |> Jason.encode!()
  end

  defp assert_all_not_found(plain, destination) do
    for {endpoint, conn} <- call_all(plain, destination) do
      assert {endpoint, json_response(conn, 404)} == {endpoint, @not_found_body}
    end

    assert Repo.reload!(destination.rewrite).status == :pending
  end

  defp assert_nothing_recorded do
    for action <- @audit_actions do
      assert {action, AuditLog.list_events([action: action], order: :asc)} == {action, []}
    end
  end

  describe "a personal workspace" do
    test "Personal workspace path works as decided", ctx do
      attach_telemetry(@plan_refused)
      personal = destination(ctx.admin, ctx.personal_board)

      assert_all_not_found(personal.board_plain, personal)
      enforce_plans()
      assert_all_not_found(personal.board_plain, personal)

      assert_nothing_recorded()
      refute_received {:telemetry_event, @plan_refused, _, _}
    end

    test "Plans become enforced while a personal run is open", ctx do
      %{run: run} = personal = destination(ctx.admin, ctx.personal_board)
      scope = Scope.for_user(ctx.admin)

      assert Imports.undo_run(scope, run) == {:error, :forbidden}

      enforce_plans()

      assert Imports.undo_run(scope, run) == {:error, {:plan_required, :imports}}
      assert_all_not_found(personal.board_plain, personal)
      assert Repo.reload!(run).status == :imported
      assert Repo.reload(ctx.personal_board)
    end

    test "its board's token does not reach an Organization's rewrite", ctx do
      org = destination(ctx.admin, ctx.org_board)

      assert_all_not_found(board_token(ctx.admin, ctx.personal_board), org)
      assert_nothing_recorded()
    end
  end

  describe "an Organization workspace" do
    test "Organization path unchanged", ctx do
      assert_both_tokens_served(ctx)
      enforce_plans()
      assert_both_tokens_served(ctx)
    end
  end

  # The workspace's token and the destination board's token, each on rewrites
  # of its own.
  defp assert_both_tokens_served(ctx) do
    org = destination(ctx.admin, ctx.org_board)
    assert_served(workspace_token(ctx.admin, ctx.workspace), org)

    org = destination(ctx.admin, ctx.org_board)
    assert_served(org.board_plain, org)
  end

  defp assert_served(plain, destination) do
    conns = call_all(plain, destination)

    assert Enum.map(conns, fn {endpoint, conn} -> {endpoint, conn.status} end) ==
             [show: 200, bundle: 200, file: 200, draft: 200]

    assert conns[:bundle].resp_body == destination.rewrite.bundle_json
    assert conns[:file].resp_body == @file_bytes
    assert Repo.reload!(destination.rewrite).status == :drafted
  end
end
