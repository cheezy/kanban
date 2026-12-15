defmodule Kanban.Imports.SourceLink.DisplayTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Imports.SourceLink.Display
  alias Kanban.Tasks

  doctest Display

  setup do
    workspace = org_workspace_fixture(organization_fixture())
    run = run_fixture(workspace, status: :imported)
    board = board_fixture(user_fixture())
    rewrite = rewrite_fixture(run, board, status: :signed_off)
    task = board |> column_fixture() |> task_fixture()

    %{run: run, board: board, rewrite: rewrite, task: Tasks.get_task_for_view(task.id)}
  end

  defp cite(rewrite, task, key, id, lines) do
    source_link_fixture(rewrite, task,
      external_id: id,
      external_key: key,
      external_url: "https://acme.atlassian.net/browse/" <> key,
      covered_lines: lines
    )
  end

  describe "source_links_for/2" do
    test "lists the task's issues by key, with their URL and cited line count", ctx do
      cite(ctx.rewrite, ctx.task, "PAY-91", "10091", [])
      cite(ctx.rewrite, ctx.task, "PAY-88", "10088", ["description", "p-1"])

      assert Display.source_links_for(nil, ctx.task) == [
               %{key: "PAY-88", url: "https://acme.atlassian.net/browse/PAY-88", line_count: 2},
               %{key: "PAY-91", url: "https://acme.atlassian.net/browse/PAY-91", line_count: 0}
             ]
    end

    test "leaves out links of a rewrite of another board", ctx do
      other = rewrite_fixture(ctx.run, board_fixture(user_fixture()), status: :signed_off)
      cite(other, ctx.task, "PAY-88", "10088", ["p"])

      assert Display.source_links_for(nil, ctx.task) == []
    end

    test "is empty for a task with no links, without its column, or anything else", ctx do
      assert Display.source_links_for(nil, ctx.task) == []

      cite(ctx.rewrite, ctx.task, "PAY-88", "10088", ["p"])
      bare = Kanban.Repo.get!(Kanban.Tasks.Task, ctx.task.id)

      assert Display.source_links_for(nil, bare) == []
      assert Display.source_links_for(nil, nil) == []
    end
  end

  describe "safe_url/1" do
    test "keeps only an http or https URL with a host" do
      assert Display.safe_url("http://acme.atlassian.net/browse/PAY-1") ==
               "http://acme.atlassian.net/browse/PAY-1"

      assert Display.safe_url("javascript:alert(1)") == nil
      assert Display.safe_url("https://") == nil
      assert Display.safe_url("//acme.atlassian.net/browse/PAY-1") == nil
      assert Display.safe_url("data:text/html,hi") == nil
      assert Display.safe_url(nil) == nil
    end
  end
end
