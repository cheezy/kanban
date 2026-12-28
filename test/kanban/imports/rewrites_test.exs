defmodule Kanban.Imports.RewritesTest do
  # Feature flags are global state.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures, only: [rewrite_file_fixture: 1, rewrite_file_fixture: 2]
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Attachments.BlobDeletion
  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Paths
  alias Kanban.Imports.Rewrite
  alias Kanban.Organizations

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization)
    workspace_member_fixture(workspace, member, :member)

    for user <- [admin, member], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    run = run_fixture(workspace, %{status: :imported, created_by_id: admin.id})
    board = board_fixture(admin, %{name: "STRA (from Jira)"})

    stage_items(run, [
      %{key: "STRA-1", kind: "epic", title: "Billing"},
      %{key: "STRA-2", epic_key: "STRA-1", parent_key: "STRA-1"},
      %{key: "STRA-3", epic_key: "STRA-1", parent_key: "STRA-1"}
    ])

    %{
      admin: admin,
      member: member,
      admin_scope: Scope.for_user(admin),
      member_scope: Scope.for_user(member),
      workspace: workspace,
      run: run,
      board: board
    }
  end

  # The run page's scope: the user with the destination workspace.
  defp page_scope(ctx, user \\ nil) do
    (user || ctx.admin)
    |> Scope.for_user()
    |> Scope.put_organization_membership(Organizations.get_membership(user || ctx.admin))
    |> Scope.put_workspace(ctx.workspace)
  end

  defp demote(ctx) do
    ctx.admin
    |> Organizations.get_membership()
    |> Ecto.Changeset.change(role: :member)
    |> Repo.update!()

    workspace_member_fixture(ctx.workspace, ctx.admin, :member)
  end

  # The SQL and the result of every query since the telemetry was attached, in
  # order.
  defp queries(found \\ []) do
    receive do
      {:telemetry_event, [:kanban, :repo, :query], _measurements, metadata} ->
        queries([{metadata.query, metadata.result} | found])
    after
      0 -> Enum.reverse(found)
    end
  end

  defp tombstoned_keys,
    do: BlobDeletion |> Repo.all() |> Enum.map(& &1.storage_key) |> Enum.sort()

  describe "list_rewrites/2" do
    test "lists the run's rewrites with their epic and board", ctx do
      epic = rewrite_fixture(ctx.run, ctx.board, %{status: :pending, group_key: "STRA-1"})

      epic =
        epic |> Ecto.Changeset.change(epic_external_key: "STRA-1") |> Repo.update!()

      group =
        rewrite_fixture(ctx.run, ctx.board, %{status: :left_in_jira, group_key: "no_epic:OPS"})

      scope = page_scope(ctx)

      assert {:ok, %{rewrites: [first, second], groups: groups}} =
               Imports.list_rewrites(scope, ctx.run.id)

      assert groups["STRA-1"].not_started == ["STRA-1", "STRA-2", "STRA-3"]

      assert first.id == epic.id
      assert first.status == :pending
      assert first.board_name == "STRA (from Jira)"
      assert first.epic_title == "Billing"
      assert first.project == "STRA"
      assert first.not_started == ["STRA-1", "STRA-2", "STRA-3"]

      # Not in staging: the project from its key, nothing to name.
      assert second.id == group.id
      assert second.project == "OPS"
      assert second.not_started == []

      refute Map.has_key?(first, :bundle_json)
      refute Map.has_key?(first, :left_in_jira_reason)
    end

    test "reads staging only for groups the caller does not already hold", ctx do
      rewrite_fixture(ctx.run, ctx.board, %{status: :pending, group_key: "STRA-1"})
      scope = page_scope(ctx)
      {:ok, %{groups: groups}} = Imports.list_rewrites(scope, ctx.run.id)

      # Staging gone: the groups passed back still name the keys.
      Repo.delete_all(Kanban.Imports.StagedItem)

      assert {:ok, %{rewrites: [again], groups: ^groups}} =
               Imports.list_rewrites(scope, ctx.run.id, groups)

      assert again.not_started == ["STRA-1", "STRA-2", "STRA-3"]

      # A new group is read from staging, here gone: project from its key.
      rewrite_fixture(ctx.run, ctx.board, %{status: :pending, group_key: "no_epic:OPS"})

      assert {:ok, %{rewrites: [_, new], groups: more}} =
               Imports.list_rewrites(scope, ctx.run.id, groups)

      assert new.project == "OPS" and new.not_started == []
      assert more["STRA-1"] == groups["STRA-1"]
    end

    test "reads staging again when the run's mapping has changed", ctx do
      rewrite_fixture(ctx.run, ctx.board, %{status: :pending, group_key: "STRA-1"})
      scope = page_scope(ctx)
      {:ok, %{groups: groups}} = Imports.list_rewrites(scope, ctx.run.id)

      # As a mapping that moves STRA-3 to another list would.
      from(s in Kanban.Imports.StagedItem, where: s.key == "STRA-3") |> Repo.delete_all()
      ctx.run |> Ecto.Changeset.change(mapping_version: 1) |> Repo.update!()

      assert {:ok, %{rewrites: [moved], groups: now}} =
               Imports.list_rewrites(scope, ctx.run.id, groups)

      assert moved.not_started == ["STRA-1", "STRA-2"]
      assert {groups["STRA-1"].mapping_version, now["STRA-1"].mapping_version} == {0, 1}
    end

    test "says which actions each rewrite takes, and the version they are about", ctx do
      for status <- [:preparing, :pending, :drafted, :signed_off, :left_in_jira],
          do: rewrite_fixture(ctx.run, ctx.board, %{status: status})

      scope = page_scope(ctx)

      offers = fn ->
        {:ok, %{rewrites: rows}} = Imports.list_rewrites(scope, ctx.run.id)

        {for(r <- rows, r.rebuildable, do: r.status), for(r <- rows, r.discardable, do: r.status)}
      end

      assert offers.() == {[], [:drafted]}

      run = ctx.run |> Ecto.Changeset.change(mapping_version: 1) |> Repo.update!()
      assert offers.() == {[:pending, :drafted], [:drafted]}

      {:ok, %{rewrites: rows}} = Imports.list_rewrites(scope, ctx.run.id)
      drafted = Repo.get_by!(Kanban.Imports.Rewrite, run_id: ctx.run.id, status: :drafted)
      row = Enum.find(rows, &(&1.id == drafted.id))

      assert {row.draft_sha256, row.bundle_sha256, row.stale} ==
               {drafted.draft_sha256, drafted.bundle_sha256, false}

      run |> Ecto.Changeset.change(status: :failed) |> Repo.update!()
      assert offers.() == {[], []}
    end

    test "is not_found for a member", ctx do
      scope = page_scope(ctx, ctx.member)
      assert Imports.list_rewrites(scope, ctx.run.id) == {:error, :not_found}
    end
  end

  describe "leave_rewrite_in_jira/5" do
    test "Leave in Jira on pending clears the bundle", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})

      assert {:ok, %Rewrite{} = left} =
               Imports.leave_rewrite_in_jira(
                 ctx.admin_scope,
                 ctx.run,
                 rewrite.id,
                 "  Owned by payments  "
               )

      stored = Repo.reload!(left)
      assert stored.status == :left_in_jira
      assert stored.left_in_jira_reason == "Owned by payments"
      assert stored.left_in_jira_by_id == ctx.admin.id
      assert %DateTime{} = stored.left_in_jira_at
      assert is_nil(stored.bundle_json)
      assert is_nil(stored.bundle_sha256)
      assert is_nil(stored.draft)

      assert [event] = AuditLog.list_events([action: "import_rewrite_left_in_jira"], order: :asc)
      assert event.metadata["user_id"] == ctx.admin.id
      assert event.metadata["rewrite_id"] == rewrite.id
      assert event.metadata["run_id"] == ctx.run.id
      assert event.metadata["organization_id"] == ctx.workspace.organization_id
      assert event.metadata["left_in_jira_reason"] == "Owned by payments"
    end

    test "keeps the keys the bundle held out, though not the bundle", ctx do
      bundle = Jason.encode!(%{"items" => [%{"key" => "PAY-1"}], "held_out" => ["PAY-2"]})

      rewrite =
        rewrite_fixture(ctx.run, ctx.board, %{
          status: :drafted,
          bundle_json: bundle,
          bundle_sha256: Rewrite.sha256_hex(bundle)
        })

      assert {:ok, left} =
               Imports.leave_rewrite_in_jira(ctx.admin_scope, ctx.run, rewrite.id, "Not needed")

      assert %Rewrite{bundle_json: nil, held_out_keys: ["PAY-2"]} = Repo.reload!(left)
    end

    test "left_in_jira_reason is absent from telemetry", ctx do
      attach_telemetry([:kanban, :audit, :import_rewrite_left_in_jira])
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})

      assert {:ok, _left} =
               Imports.leave_rewrite_in_jira(ctx.admin_scope, ctx.run, rewrite.id, "Not needed")

      assert_receive {:telemetry_event, [:kanban, :audit, :import_rewrite_left_in_jira], _m,
                      metadata}

      assert metadata.rewrite_id == rewrite.id
      refute Map.has_key?(metadata, :left_in_jira_reason)
      refute metadata |> Map.values() |> Enum.member?("Not needed")
    end

    test "emits rewrite_decided with outcome left_in_jira", ctx do
      attach_telemetry([:kanban, :import, :rewrite_decided])
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})

      assert {:ok, _left} =
               Imports.leave_rewrite_in_jira(ctx.admin_scope, ctx.run, rewrite.id, "Not needed")

      assert_receive {:telemetry_event, [:kanban, :import, :rewrite_decided], measurements,
                      metadata}

      assert metadata == %{
               source: :jira_cloud,
               run_id: ctx.run.id,
               rewrite_id: rewrite.id,
               outcome: :left_in_jira
             }

      # Never drafted, so no hours since a draft.
      assert measurements == %{count: 1, tasks: 0, dropped: 0, left_out: 0}
    end

    test "tells the open pages of the run, but only when it was left", ctx do
      signed_off = rewrite_fixture(ctx.run, ctx.board, %{status: :signed_off})
      %{id: id} = rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})
      :ok = ctx |> page_scope() |> Imports.subscribe_run(ctx.run.id)

      for {rewrite_id, reason} <- [{signed_off.id, "Too late"}, {rewrite.id, " "}] do
        assert {:error, _reason} =
                 Imports.leave_rewrite_in_jira(ctx.admin_scope, ctx.run, rewrite_id, reason)
      end

      refute_received {:import_rewrite_updated, _update}

      assert {:ok, _left} =
               Imports.leave_rewrite_in_jira(ctx.admin_scope, ctx.run, rewrite.id, "Stale")

      assert_received {:import_rewrite_updated, %{id: ^id}}
    end

    test "leaves a drafted rewrite and clears its draft", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :drafted})

      assert {:ok, _left} =
               Imports.leave_rewrite_in_jira(ctx.admin_scope, ctx.run, rewrite.id, "Stale")

      stored = Repo.reload!(rewrite)
      assert stored.status == :left_in_jira
      assert is_nil(stored.draft) and is_nil(stored.draft_sha256) and is_nil(stored.coverage)
    end

    test "deletes the rewrite's files, leaving a tombstone for each blob", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :drafted})
      other = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})
      deleted = for _n <- 1..2, do: rewrite_file_fixture(rewrite)
      kept = rewrite_file_fixture(other)

      assert {:ok, _left} =
               Imports.leave_rewrite_in_jira(ctx.admin_scope, ctx.run, rewrite.id, "Stale")

      assert Enum.map(deleted, &Repo.reload/1) == [nil, nil]
      assert Repo.reload(kept)

      assert tombstoned_keys() == deleted |> Enum.map(& &1.storage_key) |> Enum.sort()
    end

    test "locks the files' uploaders before the rewrite and its files", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})
      rewrite_file_fixture(rewrite, %{uploaded_by_id: ctx.member.id})
      attach_telemetry([:kanban, :repo, :query])

      assert {:ok, _left} =
               Imports.leave_rewrite_in_jira(ctx.admin_scope, ctx.run, rewrite.id, "Stale")

      queries = queries()
      index = fn pattern -> Enum.find_index(queries, fn {sql, _result} -> sql =~ pattern end) end
      lock = index.(~r/FROM "users".*FOR KEY SHARE/s)
      move = index.(~s|UPDATE "import_rewrites"|)
      delete = index.(~s|DELETE FROM "import_rewrite_files"|)

      assert is_integer(lock) and is_integer(move) and is_integer(delete)
      assert lock < move and move < delete

      assert {_sql, {:ok, %{rows: [[uploader_id]]}}} = Enum.at(queries, lock)
      assert uploader_id == ctx.member.id
    end

    test "a refused leave keeps the files", ctx do
      signed_off = rewrite_fixture(ctx.run, ctx.board, %{status: :signed_off})
      pending = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})
      files = Enum.map([signed_off, pending], &rewrite_file_fixture/1)

      assert {:error, :invalid_transition} =
               Imports.leave_rewrite_in_jira(ctx.admin_scope, ctx.run, signed_off.id, "No")

      assert {:error, :forbidden} =
               Imports.leave_rewrite_in_jira(ctx.member_scope, ctx.run, pending.id, "No")

      assert Enum.all?(files, &Repo.reload/1)
      assert tombstoned_keys() == []
    end

    test "refuses a preparing or final rewrite, and a second leave", ctx do
      preparing = rewrite_fixture(ctx.run, ctx.board, %{status: :preparing})
      signed_off = rewrite_fixture(ctx.run, ctx.board, %{status: :signed_off})
      pending = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})

      for rewrite <- [preparing, signed_off] do
        assert Imports.leave_rewrite_in_jira(ctx.admin_scope, ctx.run, rewrite.id, "No") ==
                 {:error, :invalid_transition}
      end

      assert {:ok, _left} =
               Imports.leave_rewrite_in_jira(ctx.admin_scope, ctx.run, pending.id, "No")

      assert Imports.leave_rewrite_in_jira(ctx.admin_scope, ctx.run, pending.id, "No") ==
               {:error, :invalid_transition}

      assert [_one] = AuditLog.list_events([action: "import_rewrite_left_in_jira"], order: :asc)
    end

    test "refuses a member with an import_action_refused row", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})

      assert Imports.leave_rewrite_in_jira(ctx.member_scope, ctx.run, rewrite.id, "No") ==
               {:error, :forbidden}

      assert Repo.reload!(rewrite).status == :pending
      assert [refused] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert refused.metadata["action"] == "sign_off"
      assert refused.metadata["run_id"] == ctx.run.id
    end

    test "re-reads the role, so a demoted org-admin is refused", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})
      demote(ctx)

      assert Imports.leave_rewrite_in_jira(ctx.admin_scope, ctx.run, rewrite.id, "No") ==
               {:error, :forbidden}

      assert Repo.reload!(rewrite).status == :pending
      assert AuditLog.list_events([action: "import_rewrite_left_in_jira"], order: :asc) == []
    end

    test "refuses a blank or too long reason", ctx do
      rewrite = rewrite_fixture(ctx.run, ctx.board, %{status: :pending})
      too_long = String.duplicate("a", Paths.reason_max() + 1)

      for {reason, error} <-
            [{nil, :reason_required}, {"   ", :reason_required}] ++
              [{too_long, :reason_too_long}] do
        assert Imports.leave_rewrite_in_jira(ctx.admin_scope, ctx.run, rewrite.id, reason) ==
                 {:error, error}
      end

      assert Repo.reload!(rewrite).status == :pending
    end

    test "is not_found for a rewrite of another run", ctx do
      other_run = run_fixture(ctx.workspace, %{status: :imported, created_by_id: ctx.admin.id})
      other = rewrite_fixture(other_run, ctx.board, %{status: :pending})

      assert Imports.leave_rewrite_in_jira(ctx.admin_scope, ctx.run, other.id, "No") ==
               {:error, :not_found}

      assert Repo.reload!(other).status == :pending
    end
  end
end
