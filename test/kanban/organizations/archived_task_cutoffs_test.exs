defmodule Kanban.Organizations.ArchivedTaskCutoffsTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Boards.Board
  alias Kanban.Organizations.ArchivedTaskCutoffs
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.Tasks.Task

  @day 24 * 60 * 60
  @now ~U[2026-12-07 03:47:00Z]

  defp ago(days, seconds \\ 0), do: DateTime.add(@now, -days * @day - seconds, :second)

  defp org_board(organization, joined_at \\ nil) do
    board = organization |> org_workspace_fixture() |> place_board_in_workspace()

    from(b in Board, where: b.id == ^board.id)
    |> Repo.update_all(set: [organization_joined_at: joined_at])

    board
  end

  defp put_period(organization, choice, days \\ nil) do
    Repo.insert!(%SecurityPolicy{
      organization_id: organization.id,
      archived_task_retention: choice,
      archived_task_retention_days: days
    })
  end

  describe "days_kept/2" do
    test "maps each choice to the days it keeps" do
      assert ArchivedTaskCutoffs.days_kept({:days, 30}, 90) == 30
      assert ArchivedTaskCutoffs.days_kept({:site, nil}, 90) == 90
      assert ArchivedTaskCutoffs.days_kept({:site, nil}, nil) == :infinity
      assert ArchivedTaskCutoffs.days_kept({:forever, nil}, 90) == :infinity
    end
  end

  describe "in_grace?/2 and board_days/4" do
    test "a board is in grace for less than 7 days, and never without a join time" do
      assert 6 |> ago() |> ArchivedTaskCutoffs.in_grace?(@now)
      assert 7 |> ago(-1) |> ArchivedTaskCutoffs.in_grace?(@now)
      refute 7 |> ago() |> ArchivedTaskCutoffs.in_grace?(@now)
      refute 8 |> ago() |> ArchivedTaskCutoffs.in_grace?(@now)
      refute ArchivedTaskCutoffs.in_grace?(nil, @now)
    end

    test "a board in grace keeps the longer of the site setting and the Organization's period" do
      assert ArchivedTaskCutoffs.board_days({:days, 30}, ago(6), 90, @now) == 90
      assert ArchivedTaskCutoffs.board_days({:days, 120}, ago(6), 90, @now) == 120
      assert ArchivedTaskCutoffs.board_days({:days, 30}, ago(6), nil, @now) == :infinity
      assert ArchivedTaskCutoffs.board_days({:forever, nil}, ago(6), 90, @now) == :infinity
      assert ArchivedTaskCutoffs.board_days({:days, 30}, ago(8), 90, @now) == 30
      assert ArchivedTaskCutoffs.board_days({:days, 30}, ago(7), 90, @now) == 30
      assert ArchivedTaskCutoffs.board_days({:days, 30}, nil, 90, @now) == 30
    end
  end

  describe "cutoff_groups/4 and count/1" do
    test "groups boards by cutoff and leaves out the ones that keep everything" do
      boards = [{3, nil}, {1, ago(2)}, {2, nil}]

      assert ArchivedTaskCutoffs.cutoff_groups(boards, {:days, 30}, 90, @now) == [
               {ago(30), [2, 3]},
               {ago(90), [1]}
             ]

      assert ArchivedTaskCutoffs.cutoff_groups(boards, {:days, 30}, nil, @now) == [
               {ago(30), [2, 3]}
             ]

      assert ArchivedTaskCutoffs.cutoff_groups(boards, {:forever, nil}, 90, @now) == []
      assert ArchivedTaskCutoffs.count([]) == 0
    end
  end

  describe "organization_plans/2 and outside_board_ids/0" do
    test "plans each Organization's boards by its period, archived workspaces included" do
      days_org = organization_fixture()
      put_period(days_org, :days, 30)
      board = org_board(days_org)

      archived_ws = org_workspace_fixture(days_org, %{archived_at: DateTime.utc_now(:second)})
      archived_board = place_board_in_workspace(archived_ws)

      forever_org = organization_fixture()
      put_period(forever_org, :forever)
      org_board(forever_org)

      no_policy_org = organization_fixture()
      unset_board = org_board(no_policy_org)

      plans = 90 |> ArchivedTaskCutoffs.organization_plans(@now) |> Map.new()

      assert plans[days_org.id] == [{ago(30), Enum.sort([board.id, archived_board.id])}]
      refute Map.has_key?(plans, forever_org.id)
      assert plans[no_policy_org.id] == [{ago(90), [unset_board.id]}]

      unset_plans = nil |> ArchivedTaskCutoffs.organization_plans(@now) |> Map.new()
      refute Map.has_key?(unset_plans, no_policy_org.id)
    end

    test "outside_board_ids/0 lists personal boards and never an Organization's" do
      personal = board_fixture(user_fixture())
      org_board = org_board(organization_fixture())

      ids = ArchivedTaskCutoffs.outside_board_ids()
      assert personal.id in ids
      refute org_board.id in ids
    end

    test "count/1 counts what a plan's purge would delete" do
      organization = organization_fixture()
      board = org_board(organization)
      grace_board = org_board(organization, ago(2))

      for {b, days_old} <- [{board, 60}, {board, 10}, {grace_board, 60}] do
        task = b |> column_fixture() |> task_fixture()

        from(t in Task, where: t.id == ^task.id)
        |> Repo.update_all(set: [archived_at: ago(days_old)])
      end

      groups = ArchivedTaskCutoffs.organization_groups(organization.id, {:days, 30}, 90, @now)
      assert ArchivedTaskCutoffs.count(groups) == 1
    end
  end
end
