defmodule Kanban.LegalHolds.HeldDataExportTest do
  @moduledoc """
  Export held data (W2883): `Kanban.LegalHolds.export_held_data/2` starts one
  workspace export per workspace a hold covers, and the export worker writes
  a format version 3 archive limited to the hold's boards, with the hold's
  record and the revisions kept for it.

  Not async: hold rows can never be deleted, the released-hold fixture takes
  a table lock, and tmp_export_dir/0 points the global :export_dir at its own
  directory.
  """
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query, only: [from: 2]
  import Kanban.AccountsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.WorkspaceExportFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.AuditLog
  alias Kanban.Boards
  alias Kanban.LegalHolds
  alias Kanban.Repo
  alias Kanban.Tasks.Goals
  alias Kanban.Workspaces.Export
  alias Kanban.Workspaces.Export.Importer
  alias Kanban.Workspaces.Export.Worker
  alias Kanban.Workspaces.Export.WorkspaceExport

  @action "legal_hold_export_requested"

  setup do
    ctx = export_org_fixture()

    {:ok, alpha} =
      Boards.create_board(ctx.member, %{name: "Alpha board"}, workspace: ctx.workspace)

    {:ok, beta} = Boards.create_board(ctx.member, %{name: "Beta board"}, workspace: ctx.workspace)

    second = org_workspace_fixture(ctx.organization, name: "Second workspace")
    {:ok, gamma} = Boards.create_board(ctx.org_admin, %{name: "Gamma board"}, workspace: second)

    ctx
    |> Map.merge(%{alpha: alpha, beta: beta, second: second, gamma: gamma})
    |> Map.put(:export_dir, tmp_export_dir())
    |> Map.put(:scope, user_scope_fixture(ctx.org_admin))
  end

  defp hold(ctx, attrs \\ %{}), do: legal_hold_fixture(ctx.organization, ctx.org_admin, attrs)

  defp board_hold(ctx, board), do: hold(ctx, %{scope_type: :board, scope_id: board.id})

  defp hold_exports(hold) do
    from(e in WorkspaceExport, where: e.legal_hold_id == ^hold.id, order_by: e.workspace_id)
    |> Repo.all()
  end

  defp events, do: AuditLog.list_events([action: @action], order: :asc)

  defp archive(export) do
    %{success: _} = Oban.drain_queue(queue: :workspace_exports)
    export = Repo.get!(WorkspaceExport, export.id)
    assert export.status == "succeeded"
    {export, read_archive(export.file_path)}
  end

  describe "export_held_data/2" do
    test "an Organization hold starts one export per covered workspace with one legal_hold_export_requested event",
         ctx do
      hold = hold(ctx)

      assert {:ok, exports} = LegalHolds.export_held_data(ctx.scope, hold.id)

      assert Enum.map(exports, & &1.workspace_id) |> Enum.sort() ==
               Enum.sort([ctx.workspace.id, ctx.second.id])

      for export <- hold_exports(hold) do
        assert export.status == "pending"
        assert export.board_ids == []
        assert export.requested_by_id == ctx.org_admin.id
      end

      jobs = all_enqueued(worker: Worker)
      assert length(jobs) == 2
      assert Enum.all?(jobs, &(&1.args["legal_hold_id"] == hold.id))
      refute Enum.any?(jobs, &Map.has_key?(&1.args, "board_ids"))

      assert [event] = events()
      assert event.actor_user_id == ctx.org_admin.id
      assert event.organization_id == ctx.organization.id
      assert event.metadata["hold_id"] == hold.id

      assert Enum.sort(event.metadata["workspace_ids"]) ==
               Enum.sort([ctx.workspace.id, ctx.second.id])

      assert Enum.sort(event.metadata["board_ids"]) ==
               Enum.sort([ctx.alpha.id, ctx.beta.id, ctx.gamma.id])

      refute inspect(event.metadata) =~ hold.matter_name
      refute inspect(event.metadata) =~ hold.reason
      refute Enum.any?(jobs, &(inspect(&1.args) =~ hold.matter_name))
    end

    test "a board hold exports only that board's workspace, limited to the board", ctx do
      hold = board_hold(ctx, ctx.beta)

      assert {:ok, [export]} = LegalHolds.export_held_data(ctx.scope, hold.id)
      assert export.workspace_id == ctx.workspace.id
      assert export.board_ids == [ctx.beta.id]
      assert [%{metadata: %{"board_ids" => [beta_id]}}] = events()
      assert beta_id == ctx.beta.id
    end

    test "a workspace hold exports only that workspace", ctx do
      hold = hold(ctx, %{scope_type: :workspace, scope_id: ctx.second.id})

      assert {:ok, [export]} = LegalHolds.export_held_data(ctx.scope, hold.id)
      assert export.workspace_id == ctx.second.id
      assert export.board_ids == []
    end

    test "a second request for the same hold while one is running is refused for every workspace and starts none",
         ctx do
      hold = hold(ctx)
      assert {:ok, [first | _]} = LegalHolds.export_held_data(ctx.scope, hold.id)

      from(e in WorkspaceExport, where: e.id == ^first.id)
      |> Repo.update_all(set: [status: "running"])

      assert {:error, {:already_running, workspace}} =
               LegalHolds.export_held_data(ctx.scope, hold.id)

      assert workspace.id in [ctx.workspace.id, ctx.second.id]
      assert length(hold_exports(hold)) == 2
      assert length(all_enqueued(worker: Worker)) == 2
      assert length(events()) == 1
    end

    test "a refusal for one workspace starts none of the others", ctx do
      hold = hold(ctx)

      ctx.second.id
      |> WorkspaceExport.hold_changeset(ctx.org_admin.id, hold.id, [])
      |> Repo.insert!()

      assert {:error, {:already_running, workspace}} =
               LegalHolds.export_held_data(ctx.scope, hold.id)

      assert workspace.id == ctx.second.id
      assert [%{workspace_id: second_id}] = hold_exports(hold)
      assert second_id == ctx.second.id
      assert all_enqueued(worker: Worker) == []
      assert events() == []
    end

    test "a hold's export and an ordinary export of one workspace run side by side", ctx do
      hold = hold(ctx)
      other = board_hold(ctx, ctx.alpha)

      assert {:ok, ordinary} = Export.request_export(ctx.org_admin, ctx.workspace)
      assert {:ok, [_]} = LegalHolds.export_held_data(ctx.scope, other.id)
      assert {:ok, [_, _]} = LegalHolds.export_held_data(ctx.scope, hold.id)
      assert length(all_enqueued(worker: Worker)) == 4

      # The settings card lists only the ordinary export.
      assert [%{id: ordinary_id}] = Export.list_exports(ctx.org_admin, ctx.workspace)
      assert ordinary_id == ordinary.id

      assert {:error, :already_running} = Export.request_export(ctx.org_admin, ctx.workspace)
    end

    test "the workspace settings export list leaves out a hold's exports", ctx do
      hold = board_hold(ctx, ctx.alpha)
      {:ok, [_export]} = LegalHolds.export_held_data(ctx.scope, hold.id)

      assert Export.list_exports(ctx.org_admin, ctx.workspace) == []
    end

    test "the database refuses a second active export row for the same workspace and hold", ctx do
      hold = hold(ctx)
      changeset = WorkspaceExport.hold_changeset(ctx.workspace.id, ctx.org_admin.id, hold.id, [])

      assert {:ok, _first} = Repo.insert(changeset)
      assert {:error, refused} = Repo.insert(changeset)
      assert %{workspace_id: ["an export is already in progress"]} = errors_on(refused)

      # Another hold's slot and the ordinary slot stay free.
      other = board_hold(ctx, ctx.alpha)

      assert {:ok, _other} =
               ctx.workspace.id
               |> WorkspaceExport.hold_changeset(ctx.org_admin.id, other.id, [])
               |> Repo.insert()

      assert {:ok, _ordinary} = Export.request_export(ctx.org_admin, ctx.workspace)
    end

    test "a released hold can still be exported", ctx do
      hold = released_legal_hold_fixture(ctx.organization, ctx.org_admin)
      assert {:ok, [_, _]} = LegalHolds.export_held_data(ctx.scope, hold.id)
    end

    test "a hold that covers no workspace has nothing to export", ctx do
      elsewhere = org_workspace_fixture(organization_fixture())
      hold = hold(ctx, %{scope_type: :workspace, scope_id: elsewhere.id})

      assert {:error, :nothing_to_export} = LegalHolds.export_held_data(ctx.scope, hold.id)
      assert all_enqueued(worker: Worker) == []
      assert events() == []
    end

    test "insert_hold_exports/3 reports a refusal other than a running export as export_failed",
         ctx do
      hold = hold(ctx)
      gone = %Kanban.Accounts.User{id: -1}

      assert {:error, :export_failed} =
               Repo.transaction(fn ->
                 Repo.rollback(
                   case Export.insert_hold_exports(gone, hold.id, [{ctx.workspace, []}]) do
                     {:error, reason} -> reason
                     other -> other
                   end
                 )
               end)
    end

    test "an Organization hold on an Organization with no workspaces has nothing to export" do
      admin = user_fixture()
      organization = organization_fixture()
      organization_member_fixture(organization, admin, :org_admin)
      hold = legal_hold_fixture(organization, admin)

      assert {:error, :nothing_to_export} =
               admin |> user_scope_fixture() |> LegalHolds.export_held_data(hold.id)

      assert all_enqueued(worker: Worker) == []
    end

    test "refuses anyone but an org-admin, and another Organization's hold", ctx do
      hold = hold(ctx)

      assert {:error, :unauthorized} = LegalHolds.export_held_data(nil, hold.id)

      assert {:error, :unauthorized} =
               ctx.member |> user_scope_fixture() |> LegalHolds.export_held_data(hold.id)

      other_admin = user_fixture()
      other_org = organization_fixture()
      organization_member_fixture(other_org, other_admin, :org_admin)

      assert {:error, :not_found} =
               other_admin |> user_scope_fixture() |> LegalHolds.export_held_data(hold.id)

      assert {:error, :not_found} = LegalHolds.export_held_data(ctx.scope, "not an id")
      assert hold_exports(hold) == []
      assert all_enqueued(worker: Worker) == []
      assert events() == []
    end
  end

  describe "list_held_data_exports/2" do
    test "lists the hold's exports and the workspaces it covers, for org-admins only", ctx do
      hold = board_hold(ctx, ctx.alpha)
      {:ok, [export]} = LegalHolds.export_held_data(ctx.scope, hold.id)
      {:ok, _ordinary} = Export.request_export(ctx.org_admin, ctx.workspace)

      assert {:ok, %{exports: [listed], workspace_ids: [workspace_id]}} =
               LegalHolds.list_held_data_exports(ctx.scope, hold.id)

      assert listed.id == export.id
      assert listed.workspace.id == ctx.workspace.id
      assert listed.requested_by.id == ctx.org_admin.id
      assert workspace_id == ctx.workspace.id

      assert {:error, :unauthorized} =
               ctx.member |> user_scope_fixture() |> LegalHolds.list_held_data_exports(hold.id)
    end
  end

  describe "the archive" do
    test "a board hold's export holds only that board, with legal_hold.json and legal_hold_revisions.json",
         ctx do
      hold = board_hold(ctx, ctx.beta)
      other = hold(ctx)
      request = release_request_fixture(hold, ctx.member)

      kept = revision_fixture([hold.id, other.id], ctx.beta.id)
      _other_hold = revision_fixture([other.id], ctx.beta.id)
      _other_board = revision_fixture([hold.id], ctx.alpha.id)

      {:ok, [export]} = LegalHolds.export_held_data(ctx.scope, hold.id)
      {_export, files} = archive(export)

      assert files["manifest.json"]["format_version"] == 3
      assert files["manifest.json"]["counts"]["legal_hold"] == 1
      assert files["manifest.json"]["counts"]["legal_hold_revisions"] == 1
      assert Enum.map(files["boards.json"], & &1["id"]) == [ctx.beta.id]

      assert [record] = files["legal_hold.json"]
      assert record["id"] == hold.id
      assert record["matter_name"] == hold.matter_name
      refute Map.has_key?(record, "reason")
      refute inspect(files) =~ "Preserve every record"

      assert [%{"id" => request_id, "note" => "The matter has closed."}] =
               record["release_requests"]

      assert request_id == request.id

      assert [revision] = files["legal_hold_revisions.json"]
      assert revision["id"] == kept
      refute Map.has_key?(revision, "hold_ids")

      user_ids = Enum.map(files["users.json"], & &1["id"])
      assert ctx.org_admin.id in user_ids
      assert ctx.member.id in user_ids
    end

    # The database keeps the earlier attempts of a goal on a held board (D596).
    test "legal_hold_revisions.json holds a goal's earlier attempts without their output", ctx do
      goal =
        ctx.beta |> column_fixture() |> task_fixture(%{title: "Held goal", type: :goal})

      hold = board_hold(ctx, ctx.beta)

      for exit_code <- [3, 4] do
        Goals.record_after_goal_failure(goal, %{
          "exit_code" => exit_code,
          "output" => "D596 output marker",
          "duration_ms" => 5
        })
      end

      {:ok, [export]} = LegalHolds.export_held_data(ctx.scope, hold.id)
      {_export, files} = archive(export)

      earlier = Enum.map(files["legal_hold_revisions.json"], & &1["before"])
      attempt = %{"exit_code" => 3, "duration_ms" => 5}

      assert Enum.any?(earlier, &(&1["after_goal_result"] == attempt))
      assert Enum.any?(earlier, &(&1["after_goal_attempts"] == [attempt]))
      refute inspect(files, limit: :infinity, printable_limit: :infinity) =~ "output marker"
    end

    test "legal_hold.json holds only this hold and its release requests, without the reason",
         ctx do
      hold = board_hold(ctx, ctx.alpha)
      other = hold(ctx, %{matter_name: "Other matter"})
      release_request_fixture(other, ctx.org_admin, DateTime.utc_now(), %{note: "Other note."})

      {:ok, [export]} = LegalHolds.export_held_data(ctx.scope, hold.id)
      {_export, files} = archive(export)

      assert [record] = files["legal_hold.json"]
      assert record["id"] == hold.id
      assert record["release_requests"] == []
      refute Map.has_key?(record, "reason")

      # The signature and README are raw bytes; every other file is JSON.
      for {name, data} <- files, name != "attachments" do
        text = if is_binary(data), do: data, else: Jason.encode!(data)
        refute text =~ hold.reason, "#{name} holds the reason"
        refute text =~ "Other matter", "#{name} holds another hold"
        refute text =~ "Other note.", "#{name} holds another hold's request"
      end
    end

    test "a hold with no revisions exports an empty legal_hold_revisions.json array", ctx do
      hold = board_hold(ctx, ctx.alpha)
      {:ok, [export]} = LegalHolds.export_held_data(ctx.scope, hold.id)
      {_export, files} = archive(export)

      assert files["legal_hold_revisions.json"] == []
      assert files["manifest.json"]["counts"]["legal_hold_revisions"] == 0
      assert "legal_hold_revisions.json" in files["manifest.json"]["files"]
    end

    test "a workspace deleted after the request takes only its own export; the others still run",
         ctx do
      # A third, empty workspace: deleting it touches no held board.
      empty = org_workspace_fixture(ctx.organization, name: "Empty workspace")
      hold = hold(ctx)
      {:ok, [_, _, _]} = LegalHolds.export_held_data(ctx.scope, hold.id)

      Repo.delete!(empty)

      assert %{success: 3, failure: 0} = Oban.drain_queue(queue: :workspace_exports)

      statuses = hold |> hold_exports() |> Map.new(&{&1.workspace_id, &1.status})
      assert statuses == %{ctx.workspace.id => "succeeded", ctx.second.id => "succeeded"}
    end

    test "the Worker reads the board filter from the export row, not from its job args", ctx do
      hold = board_hold(ctx, ctx.alpha)
      {:ok, [export]} = LegalHolds.export_held_data(ctx.scope, hold.id)

      assert :ok =
               perform_job(Worker, %{
                 "export_id" => export.id,
                 "workspace_id" => ctx.workspace.id,
                 "legal_hold_id" => nil,
                 "board_ids" => [ctx.beta.id]
               })

      export = Repo.get!(WorkspaceExport, export.id)
      files = read_archive(export.file_path)
      assert files["manifest.json"]["format_version"] == 3
      assert Enum.map(files["boards.json"], & &1["id"]) == [ctx.alpha.id]
    end

    test "a board id of another workspace in the row is never exported", ctx do
      hold = hold(ctx)

      export =
        ctx.workspace.id
        |> WorkspaceExport.hold_changeset(ctx.org_admin.id, hold.id, [ctx.gamma.id])
        |> Repo.insert!()

      assert :ok =
               perform_job(Worker, %{"export_id" => export.id, "workspace_id" => ctx.workspace.id})

      files = Repo.get!(WorkspaceExport, export.id).file_path |> read_archive()
      assert files["boards.json"] == []
    end

    test "a hold of another Organization fails the export", ctx do
      other_org = organization_fixture()
      foreign = legal_hold_fixture(other_org, ctx.org_admin)

      export =
        ctx.workspace.id
        |> WorkspaceExport.hold_changeset(ctx.org_admin.id, foreign.id, [])
        |> Repo.insert!()

      perform_job(Worker, %{"export_id" => export.id, "workspace_id" => ctx.workspace.id})

      export = Repo.get!(WorkspaceExport, export.id)
      assert export.status == "failed"
      assert is_nil(export.file_path)
    end

    test "an ordinary export is unchanged: version 2, no hold files, every board", ctx do
      {:ok, export} = Export.request_export(ctx.org_admin, ctx.workspace)
      {_export, files} = archive(export)

      assert files["manifest.json"]["format_version"] == 2
      refute Map.has_key?(files, "legal_hold.json")
      refute Map.has_key?(files, "legal_hold_revisions.json")
      assert length(files["boards.json"]) == 2
    end

    test "the importer accepts a version 3 archive and ignores the two hold files, and still reads versions 1 and 2",
         ctx do
      hold = board_hold(ctx, ctx.beta)
      revision_fixture([hold.id], ctx.beta.id)
      {:ok, [export]} = LegalHolds.export_held_data(ctx.scope, hold.id)
      {export, _files} = archive(export)

      holds_before = Repo.aggregate(Kanban.LegalHolds.LegalHold, :count)
      revisions_before = Repo.aggregate(Kanban.LegalHolds.Revision, :count)

      assert {:ok, report} = Importer.import_archive(export.file_path, ctx.org_admin.email)
      assert report.counts[:boards] == 1
      refute Map.has_key?(report.counts, :legal_hold)

      assert Repo.aggregate(Kanban.LegalHolds.LegalHold, :count) == holds_before
      assert Repo.aggregate(Kanban.LegalHolds.Revision, :count) == revisions_before
    end
  end
end
