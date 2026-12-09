defmodule Kanban.LegalHolds.ReleaseEstimateTest do
  @moduledoc """
  The estimate shown before a legal hold is released (W2882, design §6.6):
  archived tasks past the period in force on the boards only this hold
  covers, and `ArchivedTaskRetention.estimate_deletable/4`, which counts them.

  Not async: hold rows can never be deleted, so they live in the sandbox, and
  the policy row is shared with the retention tests' assumptions.
  """
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.LegalHolds
  alias Kanban.LegalHolds.Coverage
  alias Kanban.LegalHolds.ReleaseEstimate
  alias Kanban.Organizations.ArchivedTaskRetention
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.Tasks.Task

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)

    board_a = organization |> org_workspace_fixture() |> place_board_in_workspace()
    board_b = organization |> org_workspace_fixture() |> place_board_in_workspace()
    column_a = column_fixture(board_a)
    column_b = column_fixture(board_b)

    now = DateTime.utc_now(:second)
    archive(task_fixture(column_a), DateTime.add(now, -60, :day))
    archive(task_fixture(column_a), DateTime.add(now, -45, :day))
    archive(task_fixture(column_a), DateTime.add(now, -1, :day))
    archive(task_fixture(column_b), DateTime.add(now, -60, :day))
    task_fixture(column_a)

    Repo.insert!(%SecurityPolicy{
      organization_id: organization.id,
      archived_task_retention: :days,
      archived_task_retention_days: 30
    })

    %{
      organization: organization,
      admin: admin,
      scope: user_scope_fixture(admin),
      board_a: board_a,
      board_b: board_b,
      now: now
    }
  end

  defp archive(task, at) do
    from(t in Task, where: t.id == ^task.id) |> Repo.update_all(set: [archived_at: at])
  end

  test "estimates the archived tasks past the period that become deletable, leaving out boards another active hold covers",
       ctx do
    organization_hold = legal_hold_fixture(ctx.organization, ctx.admin)

    board_hold =
      legal_hold_fixture(ctx.organization, ctx.admin, %{
        scope_type: :board,
        scope_id: ctx.board_b.id
      })

    release_at = DateTime.add(ctx.now, 7, :day)

    # Board B stays held by the board hold, so only board A's two old tasks.
    assert Coverage.released_board_ids(ctx.organization.id, organization_hold) == [
             ctx.board_a.id
           ]

    assert ReleaseEstimate.count(ctx.organization.id, organization_hold, release_at) == 2

    # Releasing the board hold releases nothing: the Organization hold covers board B.
    assert Coverage.released_board_ids(ctx.organization.id, board_hold) == []
    assert ReleaseEstimate.count(ctx.organization.id, board_hold, release_at) == 0

    # A released other hold no longer keeps its board.
    released =
      released_legal_hold_fixture(ctx.organization, ctx.admin, %{
        scope_type: :board,
        scope_id: ctx.board_a.id
      })

    assert Coverage.released_board_ids(ctx.organization.id, released) == []

    assert {:ok, %{release_at: at, estimated_count: 2}} =
             LegalHolds.release_estimate(ctx.scope, organization_hold.id, ctx.now)

    assert at == DateTime.add(ctx.now, 7, :day)
  end

  test "release_estimate/3 uses the pending release's date and refuses others", ctx do
    hold = legal_hold_fixture(ctx.organization, ctx.admin)
    {:ok, request} = LegalHolds.request_release(ctx.scope, hold.id, %{note: "Settled"})

    assert {:ok, %{release_at: release_at}} = LegalHolds.release_estimate(ctx.scope, hold.id)
    assert release_at == request.effective_at

    other_admin = user_fixture()
    organization_member_fixture(organization_fixture(), other_admin, :org_admin)

    other_scope = user_scope_fixture(other_admin)
    assert LegalHolds.release_estimate(other_scope, hold.id) == {:error, :not_found}

    assert LegalHolds.release_estimate(ctx.scope, "abc") == {:error, :not_found}
    assert LegalHolds.release_estimate(nil, hold.id) == {:error, :unauthorized}
  end

  describe "ArchivedTaskRetention.estimate_deletable/4" do
    test "counts archived tasks older than the period before the date on the given boards",
         ctx do
      at = ctx.now
      boards = [ctx.board_a.id, ctx.board_b.id]

      assert ArchivedTaskRetention.estimate_deletable({:days, 30}, at, nil, boards) == 3
      assert ArchivedTaskRetention.estimate_deletable({:days, 50}, at, nil, boards) == 2
      assert ArchivedTaskRetention.estimate_deletable({:days, 30}, at, nil, [ctx.board_b.id]) == 1
      assert ArchivedTaskRetention.estimate_deletable({:days, 30}, at, nil, []) == 0
      assert ArchivedTaskRetention.estimate_deletable({:forever, nil}, at, 30, boards) == 0
      assert ArchivedTaskRetention.estimate_deletable({:site, nil}, at, nil, boards) == 0
      assert ArchivedTaskRetention.estimate_deletable({:site, nil}, at, 50, boards) == 2
    end
  end
end
