defmodule Kanban.Imports.RewriteApiTest do
  # Feature flags and the rate limiter are application-wide.
  use Kanban.DataCase, async: false

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.ApiTokens
  alias Kanban.AuditLog
  alias Kanban.Boards.Board
  alias Kanban.FeatureFlags
  alias Kanban.Imports.RewriteApi
  alias Kanban.Organizations

  setup do
    previous = Application.fetch_env(:kanban, Kanban.RateLimit)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:kanban, Kanban.RateLimit, value)
        :error -> Application.delete_env(:kanban, Kanban.RateLimit)
      end
    end)

    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    workspace = org_workspace_fixture(organization)
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)

    board = ai_optimized_board_fixture(admin)

    {1, _} =
      Board |> where([b], b.id == ^board.id) |> Repo.update_all(set: [workspace_id: workspace.id])

    board = Repo.reload!(board)
    run = run_fixture(workspace, %{status: :imported, created_by_id: admin.id})

    {:ok, {token, _plain}} =
      ApiTokens.create_workspace_api_token(admin, workspace, %{
        name: "Rewrites",
        agent_capabilities: ["code_generation"]
      })

    %{admin: admin, workspace: workspace, board: board, run: run, token: load(token)}
  end

  # As the token plug assigns it: with the user, board and workspace.
  defp load(token), do: Repo.preload(token, [:user, :board, :workspace], force: true)

  describe "fetch/4" do
    test "returns the rewrite with its run, workspace, board and token id", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})

      assert {:ok, access} = RewriteApi.fetch(ctx.token, rewrite.id, :bundle)
      assert access.rewrite.id == rewrite.id
      assert access.run.id == ctx.run.id
      assert access.workspace.id == ctx.workspace.id
      assert access.board.id == ctx.board.id
      assert access.user.id == ctx.admin.id
      assert access.token_id == ctx.token.id
    end

    test "a missing or unparsed id is :not_found", ctx do
      assert {:error, :not_found} = RewriteApi.fetch(ctx.token, nil, :status)
      assert {:error, :not_found} = RewriteApi.fetch(ctx.token, 0, :status)
    end

    test "a board token for another board is :not_found", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})
      other = ai_optimized_board_fixture(ctx.admin)
      {:ok, {token, _}} = ApiTokens.create_api_token(ctx.admin, other, %{"name" => "Other"})

      assert {:error, :not_found} = token |> load() |> RewriteApi.fetch(rewrite.id, :status)
    end

    test "a board token for the board is :not_found once the board leaves the workspace", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})
      {:ok, {token, _}} = ApiTokens.create_api_token(ctx.admin, ctx.board, %{"name" => "Board"})
      assert {:ok, _} = token |> load() |> RewriteApi.fetch(rewrite.id, :status)

      elsewhere = org_workspace_fixture(organization_fixture())

      Board
      |> where([b], b.id == ^ctx.board.id)
      |> Repo.update_all(set: [workspace_id: elsewhere.id])

      assert {:error, :not_found} = token |> load() |> RewriteApi.fetch(rewrite.id, :status)
    end

    test "a demoted creator is :not_found and no import_action_refused row is written", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})

      ctx.admin
      |> Organizations.get_membership()
      |> Ecto.Changeset.change(role: :member)
      |> Repo.update!()

      assert {:error, :not_found} = RewriteApi.fetch(ctx.token, rewrite.id, :status)
      assert AuditLog.list_events([action: "import_action_refused"], order: :asc) == []
    end

    test "the flag off is :not_found", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.admin)

      assert {:error, :not_found} = RewriteApi.fetch(ctx.token, rewrite.id, :status)
    end

    test "preparing is :not_ready for the bundle and served for the status", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :preparing})

      assert {:error, :not_ready} = RewriteApi.fetch(ctx.token, rewrite.id, :bundle)
      assert {:ok, _} = RewriteApi.fetch(ctx.token, rewrite.id, :status)
    end

    test "a pending rewrite with no stored bundle is :not_ready for the bundle", ctx do
      rewrite =
        rewrite_fixture(ctx.run, ctx.board, %{
          status: :pending,
          bundle_json: nil,
          bundle_sha256: nil,
          bundle_ready_at: nil
        })

      assert {:error, :not_ready} = RewriteApi.fetch(ctx.token, rewrite.id, :bundle)
    end

    test "final statuses are :rewrite_closed for every purpose", ctx do
      for status <- [:signed_off, :left_in_jira], purpose <- [:status, :bundle, :draft] do
        rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: status})
        assert {:error, :rewrite_closed} = RewriteApi.fetch(ctx.token, rewrite.id, purpose)
      end
    end

    test "a draft is taken for pending and drafted, and refused while preparing", ctx do
      for status <- [:pending, :drafted] do
        rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: status})
        assert {:ok, %{rewrite: %{id: id}}} = RewriteApi.fetch(ctx.token, rewrite.id, :draft)
        assert id == rewrite.id
      end

      preparing = rewrite_fixture(ctx.run, ctx.board, %{status: :preparing})
      assert {:error, :not_ready} = RewriteApi.fetch(ctx.token, preparing.id, :draft)
    end

    test "a draft for a run that is not imported is :run_not_imported", ctx do
      for status <- [:importing, :undone] do
        run = run_fixture(ctx.workspace, %{status: status, created_by_id: ctx.admin.id})
        rewrite = rewrite_fixture(run, ctx.board, %{status: :pending})

        assert {:error, :run_not_imported} = RewriteApi.fetch(ctx.token, rewrite.id, :draft)
        # Only a draft needs the run imported.
        assert {:ok, _} = RewriteApi.fetch(ctx.token, rewrite.id, :bundle)
      end
    end

    test "a closed rewrite of a run that is not imported is :rewrite_closed", ctx do
      run = run_fixture(ctx.workspace, %{status: :undone, created_by_id: ctx.admin.id})
      rewrite = rewrite_fixture(run, ctx.board, %{status: :signed_off})

      assert {:error, :rewrite_closed} = RewriteApi.fetch(ctx.token, rewrite.id, :draft)
    end
  end

  describe "authorize/3" do
    test "rate-limits per token before the lookup", ctx do
      Application.put_env(:kanban, Kanban.RateLimit,
        enabled: true,
        import_rewrite: %{scale_ms: 60_000, id_limit: 1}
      )

      assert {:error, :not_found} = RewriteApi.authorize(ctx.token, nil)
      assert {:error, {:rate_limited, retry}} = RewriteApi.authorize(ctx.token, nil)
      assert is_integer(retry) and retry > 0
    end

    test "a flag-off token is refused without counting toward the limit", ctx do
      Application.put_env(:kanban, Kanban.RateLimit,
        enabled: true,
        import_rewrite: %{scale_ms: 60_000, id_limit: 1}
      )

      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.admin)
      assert {:error, :not_found} = RewriteApi.authorize(ctx.token, nil)
      assert {:error, :not_found} = RewriteApi.authorize(ctx.token, nil)

      :ok = FeatureFlags.enable_for_user(:jira_import, ctx.admin)
      assert {:error, :not_found} = RewriteApi.authorize(ctx.token, nil)
    end
  end

  describe "record_bundle_fetched/1" do
    test "writes the import_bundle_fetched row with the token's row id", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})
      {:ok, access} = RewriteApi.fetch(ctx.token, rewrite.id, :bundle)

      assert :ok = RewriteApi.record_bundle_fetched(access)

      assert [event] = AuditLog.list_events([action: "import_bundle_fetched"], order: :asc)
      assert event.organization_id == ctx.workspace.organization_id

      assert event.metadata == %{
               "user_id" => ctx.admin.id,
               "organization_id" => ctx.workspace.organization_id,
               "workspace_id" => ctx.workspace.id,
               "run_id" => ctx.run.id,
               "rewrite_id" => rewrite.id,
               "token_id" => ctx.token.id
             }
    end
  end

  describe "get_file/2" do
    setup ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})
      file = rewrite_file_fixture(rewrite)
      %{rewrite: rewrite, source: file, access: access(rewrite, [file.id])}
    end

    # The access fetch/4 returns, as far as get_file/2 reads it, with a bundle
    # that lists the files `ids`.
    defp access(rewrite, ids) do
      bundle = Jason.encode!(%{items: [], files: Enum.map(ids, &%{id: &1})})
      %{rewrite: %{rewrite | bundle_json: bundle}}
    end

    test "returns a file of the rewrite that its bundle lists", ctx do
      assert {:ok, found} = RewriteApi.get_file(ctx.access, ctx.source.id)
      assert found.id == ctx.source.id
      assert found.storage_key == ctx.source.storage_key
    end

    test "a held file the bundle does not list is :file_not_found", ctx do
      left_out = rewrite_file_fixture(ctx.rewrite)

      assert {:error, :file_not_found} = RewriteApi.get_file(ctx.access, left_out.id)
    end

    test "another rewrite's file is :file_not_found, even when listed", ctx do
      other = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})
      theirs = rewrite_file_fixture(other)

      access = access(ctx.rewrite, [theirs.id])

      assert {:error, :file_not_found} = RewriteApi.get_file(access, theirs.id)
    end

    test "an unknown or unparsed id is :file_not_found", ctx do
      missing = ctx.source.id + 1_000_000

      access = access(ctx.rewrite, [missing])

      assert {:error, :file_not_found} = RewriteApi.get_file(access, missing)
      assert {:error, :file_not_found} = RewriteApi.get_file(ctx.access, nil)
    end
  end

  describe "record_file_downloaded/2" do
    test "writes the import_rewrite_file_downloaded row with the file's and token's ids", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})
      file = rewrite_file_fixture(rewrite)
      {:ok, access} = RewriteApi.fetch(ctx.token, rewrite.id, :bundle)

      assert :ok = RewriteApi.record_file_downloaded(access, file)

      assert [event] =
               AuditLog.list_events([action: "import_rewrite_file_downloaded"], order: :asc)

      assert event.organization_id == ctx.workspace.organization_id

      assert event.metadata == %{
               "user_id" => ctx.admin.id,
               "organization_id" => ctx.workspace.organization_id,
               "workspace_id" => ctx.workspace.id,
               "run_id" => ctx.run.id,
               "rewrite_id" => rewrite.id,
               "file_id" => file.id,
               "token_id" => ctx.token.id
             }
    end
  end

  describe "record_draft_submitted/2" do
    test "writes the import_draft_submitted row with the token's row id and task count", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})
      {:ok, access} = RewriteApi.fetch(ctx.token, rewrite.id, :draft)

      assert :ok = RewriteApi.record_draft_submitted(access, 3)

      assert [event] = AuditLog.list_events([action: "import_draft_submitted"], order: :asc)
      assert event.organization_id == ctx.workspace.organization_id

      assert event.metadata == %{
               "user_id" => ctx.admin.id,
               "organization_id" => ctx.workspace.organization_id,
               "workspace_id" => ctx.workspace.id,
               "run_id" => ctx.run.id,
               "rewrite_id" => rewrite.id,
               "token_id" => ctx.token.id,
               "task_count" => 3
             }
    end
  end
end
