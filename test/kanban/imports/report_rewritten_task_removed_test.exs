defmodule Kanban.Imports.ReportRewrittenTaskRemovedTest do
  @moduledoc """
  An issue stays "rewritten into tasks" in the import report after the task
  written from it is deleted or purged.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.RetentionFixtures, only: [archive_at!: 2]
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Archives
  alias Kanban.Imports.Report

  # An epic and its story, each cited by its own task of a signed-off rewrite.
  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    board = board_fixture(admin)

    run =
      organization
      |> org_workspace_fixture()
      |> run_fixture(%{
        status: :imported,
        created_by_id: admin.id,
        progress: %{
          "boards" => [
            %{"key" => "PROJ", "status" => "written", "board_id" => board.id, "error" => nil}
          ]
        }
      })

    stage_items(run, [
      %{key: "PROJ-30", kind: "epic", title: "Epic"},
      %{key: "PROJ-31", epic_key: "PROJ-30", parent_key: "PROJ-30"}
    ])

    rewrite = rewrite_fixture(run, board, %{status: :signed_off, group_key: "PROJ-30"})
    column = column_fixture(board)
    goal = task_fixture(column, %{type: :goal})
    task = task_fixture(column, %{parent_id: goal.id})

    for {cited, key} <- [{goal, "PROJ-30"}, {task, "PROJ-31"}],
        do: source_link_fixture(rewrite, cited, %{external_id: "id-" <> key, external_key: key})

    # Both issues are reported as rewritten before a task is removed.
    assert_rewritten(run)

    %{run: run, board: board, task: task}
  end

  defp days_ago(days), do: :second |> DateTime.utc_now() |> DateTime.add(-days, :day)

  defp assert_rewritten(run) do
    report = Report.build(run)

    assert Map.new(report.issues, &{&1.key, &1.outcome}) ==
             %{"PROJ-30" => :rewritten, "PROJ-31" => :rewritten}

    assert report.counts.rewritten == 2
    assert report.not_written == []
  end

  test "an issue stays rewritten after its task is deleted", ctx do
    Repo.delete!(ctx.task)

    assert_rewritten(ctx.run)
  end

  test "an issue stays rewritten after its task is purged", ctx do
    archive_at!(ctx.task, days_ago(60))
    cutoff = days_ago(30)
    assert Archives.purge_archived_before(cutoff, 100, [ctx.board.id]) == {1, 1}
    assert Repo.reload(ctx.task) == nil

    assert_rewritten(ctx.run)
  end
end
