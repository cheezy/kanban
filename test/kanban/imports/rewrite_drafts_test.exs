defmodule Kanban.Imports.RewriteDraftsTest do
  # Feature flags are application-wide.
  use Kanban.DataCase, async: false

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.ApiTokens
  alias Kanban.AuditLog
  alias Kanban.Boards.Board
  alias Kanban.FeatureFlags
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Bundle
  alias Kanban.Imports.RewriteApi
  alias Kanban.Imports.RewriteDrafts
  alias Kanban.Imports.Run

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    workspace = org_workspace_fixture(organization)
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)

    board = ai_optimized_board_fixture(admin)

    {1, _} =
      Board |> where([b], b.id == ^board.id) |> Repo.update_all(set: [workspace_id: workspace.id])

    run = run_fixture(workspace, %{status: :imported, created_by_id: admin.id})
    %{bytes: bytes, sha256: sha256} = bundle()

    rewrite =
      rewrite_fixture(run, Repo.reload!(board), %{
        status: :pending,
        bundle_json: bytes,
        bundle_sha256: sha256
      })

    {:ok, {token, _plain}} =
      ApiTokens.create_workspace_api_token(admin, workspace, %{
        name: "Rewrites",
        agent_capabilities: ["code_generation"]
      })

    token = Repo.preload(token, [:user, :board, :workspace], force: true)
    {:ok, access} = RewriteApi.fetch(token, rewrite.id, :draft)

    %{admin: admin, run: run, rewrite: rewrite, token: token, access: access}
  end

  defp bundle, do: Bundle.build([jira_item("PAY-1")], [])

  defp params(overrides \\ %{}) do
    Map.merge(
      %{
        "bundle_sha256" => bundle().sha256,
        "goals" => [
          %{
            "title" => "Payments",
            "priority" => "high",
            "tasks" => [%{"title" => "Charge cards", "type" => "work", "priority" => "medium"}]
          }
        ],
        "coverage_map" => %{
          "tasks" => [
            %{"task_index" => 0, "covers" => [%{"key" => "PAY-1", "ids" => []}], "files" => []}
          ],
          "dropped" => [],
          "files_not_needed" => []
        },
        "download_results" => [],
        "drafted_by_agent" => "Claude",
        "drafted_with" => "stride-copilot-import 0.1.0"
      },
      overrides
    )
  end

  defp drafted_events, do: AuditLog.list_events([action: "import_draft_submitted"], order: :asc)

  defp set_rewrite(rewrite, fields) do
    {1, _} = Rewrite |> where([r], r.id == ^rewrite.id) |> Repo.update_all(set: fields)
  end

  describe "submit/3" do
    test "stores the draft and coverage with string keys and returns the report", ctx do
      assert {:ok, result} = RewriteDrafts.submit(ctx.access, params(), draft_sha256: "f00d")

      assert result.task_count == 1
      assert result.complete == true
      assert result.rewrite.status == :drafted
      assert result.rewrite.board.id == ctx.access.board.id

      stored = Repo.reload!(ctx.rewrite)
      assert stored.status == :drafted
      assert stored.draft_sha256 == "f00d"

      assert Map.keys(stored.draft) |> Enum.sort() ==
               ~w(bundle_sha256 download_results goal tasks)

      assert stored.draft["goal"]["type"] == "goal"
      assert [%{"title" => "Charge cards"}] = stored.draft["tasks"]
      refute Map.has_key?(stored.draft, "jira_dependencies")

      assert Map.keys(stored.coverage) |> Enum.sort() ==
               ~w(coverage_map report reviewer_findings)

      assert stored.coverage["reviewer_findings"] == nil
      assert stored.coverage["report"]["uncovered"] == %{"keys" => [], "ids" => []}

      assert [event] = drafted_events()
      assert event.metadata["task_count"] == 1
    end

    test "emits rewrite_drafted accepted with the draft's counts, and refused for a refusal",
         ctx do
      attach_telemetry([:kanban, :import, :rewrite_drafted])
      metadata = %{source: :jira_cloud, run_id: ctx.rewrite.run_id, rewrite_id: ctx.rewrite.id}

      stale = params(%{"bundle_sha256" => String.duplicate("0", 64)})
      assert {:error, :stale_bundle} = RewriteDrafts.submit(ctx.access, stale)

      assert_receive {:telemetry_event, [:kanban, :import, :rewrite_drafted], measurements,
                      refused}

      assert refused == Map.put(metadata, :outcome, :refused)
      assert measurements == %{count: 1, tasks: 0, issues: 0, uncovered: 0, warnings: 0}

      assert {:ok, result} = RewriteDrafts.submit(ctx.access, params())

      assert_receive {:telemetry_event, [:kanban, :import, :rewrite_drafted], measurements,
                      accepted}

      assert accepted == Map.put(metadata, :outcome, :accepted)

      assert %{count: 1, tasks: 1, uncovered: 0, warnings: warnings, issues: issues} =
               measurements

      assert warnings == length(result.report.warnings)
      assert issues >= 1
    end

    test "without a body hash, the draft hash is of the params encoded again", ctx do
      assert {:ok, _result} = RewriteDrafts.submit(ctx.access, params())

      assert Repo.reload!(ctx.rewrite).draft_sha256 ==
               params() |> Jason.encode!() |> Rewrite.sha256_hex()
    end

    test "the endpoint's own keys are checked, and their errors join Draft's", ctx do
      bad = params(%{"drafted_by_agent" => 7, "drafted_with" => String.duplicate("v", 256)})

      assert {:error, {:invalid_draft, errors}} = RewriteDrafts.submit(ctx.access, bad)

      assert Enum.sort_by(errors, & &1.field) == [
               %{index: nil, field: "drafted_by_agent", message: "must be a string"},
               %{index: nil, field: "drafted_with", message: "must be at most 255 characters"}
             ]

      both = bad |> put_in(["goals", Access.at(0), "tasks", Access.at(0), "title"], "")
      assert {:error, {:invalid_draft, errors}} = RewriteDrafts.submit(ctx.access, both)
      assert Enum.any?(errors, &(&1.index == 0))
      assert Enum.any?(errors, &(&1.field == "drafted_with"))

      assert Repo.reload!(ctx.rewrite).status == :pending
      assert drafted_events() == []
    end

    test "a size or hash refusal wins over the endpoint's own keys", ctx do
      stale = params(%{"bundle_sha256" => String.duplicate("0", 64), "drafted_with" => nil})
      assert {:error, :stale_bundle} = RewriteDrafts.submit(ctx.access, stale)
    end

    test "a sign-off that wins the race closes the rewrite to this draft", ctx do
      user = ctx.admin
      set_rewrite(ctx.rewrite, status: :signed_off, signed_off_by_id: user.id)

      assert {:error, :rewrite_closed} = RewriteDrafts.submit(ctx.access, params())
      assert drafted_events() == []
    end

    test "a bundle rebuilt since the checks makes the draft stale", ctx do
      other = Bundle.build([Kanban.ImportsFixtures.jira_item("PAY-9")], [])
      set_rewrite(ctx.rewrite, bundle_json: other.bytes, bundle_sha256: other.sha256)

      assert {:error, :stale_bundle} = RewriteDrafts.submit(ctx.access, params())
      assert Repo.reload!(ctx.rewrite).status == :pending
    end

    test "a draft that does not name the note is refused, and the note is kept", ctx do
      set_rewrite(ctx.rewrite, send_back_note: "Split the refund work out")
      {:ok, access} = RewriteApi.fetch(ctx.token, ctx.rewrite.id, :draft)
      earlier = %{"send_back_note_sha256" => Rewrite.sha256_hex("Cover PAY-1")}

      for body <- [params(), params(earlier)],
          do: assert({:error, :stale_note} = RewriteDrafts.submit(access, body))

      assert %{status: :pending, draft: nil, send_back_note: "Split the refund work out"} =
               Repo.reload!(ctx.rewrite)

      assert drafted_events() == []
    end

    test "a note sent back since the checks is not deleted unread", ctx do
      set_rewrite(ctx.rewrite, send_back_note: "Split the refund work out")

      assert {:error, :stale_note} = RewriteDrafts.submit(ctx.access, params())

      assert %{status: :pending, draft: nil, send_back_note: "Split the refund work out"} =
               Repo.reload!(ctx.rewrite)
    end

    test "a draft written with the note is taken, and answers it", ctx do
      note = "Split the refund work out: \"façade\" ✓"
      set_rewrite(ctx.rewrite, send_back_note: note)
      {:ok, access} = RewriteApi.fetch(ctx.token, ctx.rewrite.id, :draft)

      assert {:ok, _result} =
               RewriteDrafts.submit(
                 access,
                 params(%{"send_back_note_sha256" => Rewrite.sha256_hex(note)})
               )

      assert %{status: :drafted, send_back_note: nil} = Repo.reload!(ctx.rewrite)
    end

    test "a run undone since the checks refuses the draft", ctx do
      {1, _} = Run |> where([r], r.id == ^ctx.run.id) |> Repo.update_all(set: [status: :undone])

      assert {:error, :run_not_imported} = RewriteDrafts.submit(ctx.access, params())
      assert Repo.reload!(ctx.rewrite).status == :pending
    end

    test "a NUL anywhere in what is stored is an invalid draft", ctx do
      with_nul = params(%{"reviewer_findings" => ["a\u0000b"]})

      assert {:error, {:invalid_draft, [%{field: "draft"}]}} =
               RewriteDrafts.submit(ctx.access, with_nul)

      assert Repo.reload!(ctx.rewrite).status == :pending
    end
  end
end
