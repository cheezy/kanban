defmodule Kanban.Imports.RewriteMappingChangeTest do
  @moduledoc """
  A rewrite whose run's mapping has changed since its bundle was built needs a
  rebuild. A mapping cannot be saved after Import yet
  (`Kanban.Imports.MappingChoice`), so these tests set the version a save
  would store.
  """

  # Feature flags are global state.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Freeze
  alias Kanban.Imports.Writer

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    workspace = org_workspace_fixture(organization)
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)

    # Saved four times on the Mapping page, before Import.
    run =
      run_fixture(workspace, %{status: :imported, created_by_id: admin.id, mapping_version: 4})

    %{
      admin: admin,
      scope: %Scope{user: admin, workspace: workspace},
      run: run,
      board: board_fixture(admin)
    }
  end

  defp rewrite(ctx, status),
    do: rewrite_fixture(ctx.run, ctx.board, %{status: status, bundle_mapping_version: 4})

  defp change_mapping(run) do
    run
    |> Ecto.Changeset.change(mapping_version: run.mapping_version + 1)
    |> Repo.update!()
  end

  # The ids of the run's rewrites that the run page flags.
  defp flagged(%{scope: scope, run: run}) do
    {:ok, %{rewrites: rewrites}} = Imports.list_rewrites(scope, run.id)
    for %{rebuild_needed: true, id: id} <- rewrites, do: id
  end

  describe "a mapping change after Import" do
    test "Pending flagged, and drafted", ctx do
      pending = rewrite(ctx, :pending)
      drafted = rewrite(ctx, :drafted)
      assert flagged(ctx) == []

      change_mapping(ctx.run)
      assert flagged(ctx) == [pending.id, drafted.id]
    end

    test "Signed off not flagged, nor left in Jira, nor one with no bundle yet", ctx do
      for status <- [:signed_off, :left_in_jira, :preparing], do: rewrite(ctx, status)

      change_mapping(ctx.run)
      assert flagged(ctx) == []
    end

    test "two changes in a row keep the flag", ctx do
      pending = rewrite(ctx, :pending)

      ctx.run |> change_mapping() |> change_mapping()
      assert flagged(ctx) == [pending.id]
    end

    test "a draft, or a draft sent back, does not clear the flag", ctx do
      rewrite = rewrite(ctx, :pending)
      change_mapping(ctx.run)

      {:ok, drafted} =
        Queries.transition_rewrite(rewrite, :drafted, draft: %{}, draft_sha256: "draft")

      assert flagged(ctx) == [rewrite.id]

      {:ok, _pending} = Queries.transition_rewrite(drafted, :pending, send_back_note: "Again")
      assert flagged(ctx) == [rewrite.id]
    end

    test "flags only the rewrites of its own run", ctx do
      rewrite(ctx, :pending)
      other = run_fixture(ctx.scope.workspace, %{status: :imported, mapping_version: 4})

      change_mapping(other)
      assert flagged(ctx) == []
    end
  end

  describe "a bundle" do
    setup ctx do
      connection = connection_fixture(ctx.scope.workspace, ctx.admin)

      run =
        run_fixture(ctx.scope.workspace, %{
          status: :importing,
          connection_id: connection.id,
          created_by_id: ctx.admin.id,
          mapping_version: 4
        })

      stage_full_items(run, [
        jira_epic("STRA-50", jira_status(:todo)),
        jira_item("STRA-51", jira_under("STRA-50"))
      ])

      {:ok, %{board: board}} = Writer.write_board(run, "STRA", ctx.admin)
      %{run: run, board: board}
    end

    test "built after the mapping was changed before Import is not flagged", ctx do
      assert %{frozen: 1} = Freeze.freeze_board(ctx.run, ctx.board.id)

      assert %{status: :pending, bundle_mapping_version: 4} =
               Repo.get_by!(Rewrite, run_id: ctx.run.id)

      assert flagged(ctx) == []
    end

    test "is stamped with the version its issues were split by, not a later one", ctx do
      rewrite = Repo.get_by!(Rewrite, run_id: ctx.run.id)
      {:ok, group} = Freeze.load(ctx.run, rewrite)

      change_mapping(ctx.run)
      assert :ok = Freeze.freeze(rewrite, group)
      assert flagged(ctx) == [rewrite.id]
    end
  end

  describe "rebuild_needed?/3" do
    test "is true only for a pending or drafted rewrite at another version" do
      statuses = Rewrite.statuses()

      assert Enum.filter(statuses, &Rewrite.rebuild_needed?(&1, 0, 1)) == [:pending, :drafted]
      refute Enum.any?(statuses, &Rewrite.rebuild_needed?(&1, 1, 1))
    end
  end
end
