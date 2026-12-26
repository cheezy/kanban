defmodule Kanban.Tasks.ClaimReleaseCommitTest do
  @moduledoc """
  Every removal that ends a member's place in a workspace places the goals of
  the tasks it releases once it has committed (D532). Inside its transaction the
  placement could not wait for a column another move holds, so the goal would
  stay in Doing.
  """
  # Not async: the placement's test seam is application env.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.SCIMFixtures
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Boards.Board
  alias Kanban.Columns
  alias Kanban.Organizations
  alias Kanban.Organizations.MemberRemoval
  alias Kanban.Repo
  alias Kanban.SCIM.Groups
  alias Kanban.SCIM.Lifecycle
  alias Kanban.Tasks.LockedGoalPlacement
  alias Kanban.Workspaces

  setup do
    original = Application.get_env(:kanban, LockedGoalPlacement)
    on_exit(fn -> restore_env(original) end)

    organization = organization_fixture()
    admin = user_fixture()
    member = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    workspace = org_workspace_fixture(organization)
    workspace_member_fixture(workspace, member)

    board = ai_optimized_board_fixture(user_fixture())
    Board |> where([b], b.id == ^board.id) |> Repo.update_all(set: [workspace_id: workspace.id])
    columns = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})

    goal = task_fixture(columns["Doing"], %{type: :goal})
    task = task_fixture(columns["Doing"], %{parent_id: goal.id})
    now = DateTime.utc_now(:second)

    task
    |> Ecto.Changeset.change(
      status: :in_progress,
      claimed_at: now,
      claim_expires_at: DateTime.add(now, 3600),
      assigned_to_id: member.id
    )
    |> Repo.update!()

    test_pid = self()

    Application.put_env(:kanban, LockedGoalPlacement,
      after_column_read: fn _task ->
        send(test_pid, {:placing, in_transaction: Repo.in_transaction?()})
      end
    )

    %{
      organization: organization,
      admin: admin,
      member: member,
      workspace: workspace,
      goal: goal,
      ready: columns["Ready"]
    }
  end

  defp restore_env(nil), do: Application.delete_env(:kanban, LockedGoalPlacement)
  defp restore_env(original), do: Application.put_env(:kanban, LockedGoalPlacement, original)

  defp join(ctx, role \\ :member),
    do: organization_member_fixture(ctx.organization, ctx.member, role)

  defp assert_placed_after_commit(ctx) do
    assert_received {:placing, in_transaction: false}
    assert Repo.reload!(ctx.goal).column_id == ctx.ready.id
  end

  test "removing a workspace member", ctx do
    join(ctx)
    assert {:ok, _} = Workspaces.remove_member(ctx.admin, ctx.workspace, ctx.member)
    assert_placed_after_commit(ctx)
  end

  test "removing an Organization member", ctx do
    join(ctx)
    assert {:ok, _} = MemberRemoval.remove_member(ctx.admin, ctx.organization.id, ctx.member.id)
    assert_placed_after_commit(ctx)
  end

  test "removing an org-admin", ctx do
    join(ctx, :org_admin)

    assert {:ok, _} =
             Organizations.remove_org_admin(admin_fixture(), ctx.organization, ctx.member)

    assert_placed_after_commit(ctx)
  end

  test "removing a member from a SCIM Group", ctx do
    join(ctx)
    {token, _plain} = scim_token_fixture(ctx.organization)
    remove = %{"op" => "remove", "path" => ~s(members[value eq "#{ctx.member.id}"])}

    body = %{
      "schemas" => ["urn:ietf:params:scim:api:messages:2.0:PatchOp"],
      "Operations" => [remove]
    }

    assert :ok = Groups.patch(token, to_string(ctx.workspace.id), body)
    assert_placed_after_commit(ctx)
  end

  test "deprovisioning a SCIM user", ctx do
    join(ctx)
    {token, _plain} = scim_token_fixture(ctx.organization)
    assert {:ok, _} = Lifecycle.deprovision(token, ctx.member, :deactivated)
    assert_placed_after_commit(ctx)
  end
end
