defmodule Kanban.Imports.AccountLocksTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures, only: [rewrite_file_fixture: 2]
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Imports.AccountLocks
  alias Kanban.Imports.Rewrite
  alias Kanban.Workspaces.Workspace

  # The table each locking query read and the ids it returned, in order.
  defp locked(fun) do
    attach_telemetry([:kanban, :repo, :query])
    assert {:ok, :ok} = Repo.transact(fn -> {:ok, fun.()} end)
    collect([])
  end

  defp collect(found) do
    receive do
      {:telemetry_event, [:kanban, :repo, :query], _measurements, %{query: query} = metadata} ->
        if query =~ "FOR KEY SHARE" do
          {:ok, %{rows: rows}} = metadata.result
          collect([{metadata.source, List.flatten(rows)} | found])
        else
          collect(found)
        end
    after
      0 -> Enum.reverse(found)
    end
  end

  describe "lock/2" do
    setup do
      owner = user_fixture()
      organization = organization_fixture()
      run = run_fixture(org_workspace_fixture(organization), %{status: :imported})
      board = board_fixture(owner)

      %{
        organization: organization,
        workspace: Repo.get!(Workspace, run.workspace_id),
        rewrite: rewrite_fixture(run, board, %{group_key: "PAY-1"}),
        other: rewrite_fixture(run, board, %{group_key: "PAY-2"}),
        users: Enum.sort([owner.id, user_fixture().id])
      }
    end

    test "locks the Organization, then the uploaders of those rewrites in id order", ctx do
      [first, second] = ctx.users
      stranger = user_fixture()

      for id <- [second, first, second, nil],
          do: rewrite_file_fixture(ctx.rewrite, %{uploaded_by_id: id})

      rewrite_file_fixture(ctx.other, %{uploaded_by_id: stranger.id})
      rewrites = from(r in Rewrite, where: r.id == ^ctx.rewrite.id)

      assert locked(fn -> AccountLocks.lock(ctx.workspace, rewrites) end) == [
               {"organizations", [ctx.organization.id]},
               {"users", [first, second]}
             ]
    end

    test "a workspace with no Organization, and rewrites with no files, lock nothing", ctx do
      workspace = %{ctx.workspace | organization_id: nil}
      assert locked(fn -> AccountLocks.lock(workspace, Rewrite) end) == [{"users", []}]
    end
  end
end
