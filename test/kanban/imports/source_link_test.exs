defmodule Kanban.Imports.SourceLinkTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Imports.SourceLink

  setup do
    workspace = org_workspace_fixture(organization_fixture())
    run = run_fixture(workspace, status: :imported)
    board = board_fixture(user_fixture())
    rewrite = rewrite_fixture(run, board, status: :signed_off)
    task = task_fixture(column_fixture(board))

    %{rewrite: rewrite, task: task}
  end

  defp changeset(rewrite, task, overrides) do
    attrs =
      Map.merge(
        %{
          external_id: "10088",
          external_key: "PAY-88",
          external_url: "https://acme.atlassian.net/browse/PAY-88",
          covered_lines: ["description", "comment-1"]
        },
        Map.new(overrides)
      )

    SourceLink.changeset(%SourceLink{task_id: task.id, rewrite_id: rewrite.id}, attrs)
  end

  test "links a task to the issue it covers", %{rewrite: rewrite, task: task} do
    assert {:ok, link} = rewrite |> changeset(task, %{}) |> Repo.insert()

    assert %SourceLink{external_key: "PAY-88", covered_lines: ["description", "comment-1"]} =
             link

    assert {link.task_id, link.rewrite_id} == {task.id, rewrite.id}
  end

  test "requires the task, rewrite and issue id", %{rewrite: rewrite, task: task} do
    changeset = SourceLink.changeset(%SourceLink{}, %{})
    assert %{task_id: [_], rewrite_id: [_], external_id: [_]} = errors_on(changeset)

    assert %{external_id: [_]} = errors_on(changeset(rewrite, task, %{external_id: nil}))
  end

  test "a task names each issue once", %{rewrite: rewrite, task: task} do
    source_link_fixture(rewrite, task)

    assert {:error, changeset} = rewrite |> changeset(task, %{}) |> Repo.insert()
    assert %{external_id: ["has already been taken"]} = errors_on(changeset)

    assert {:ok, _other} =
             rewrite |> changeset(task, %{external_id: "10089"}) |> Repo.insert()
  end

  test "the issue URL must be http or https", %{rewrite: rewrite, task: task} do
    for url <- ["javascript:alert(1)", "ftp://acme.example/x", "not a url", "https://"] do
      assert %{external_url: ["must be an http or https URL"]} =
               errors_on(changeset(rewrite, task, %{external_url: url}))
    end

    assert changeset(rewrite, task, %{external_url: "http://jira.acme.example/browse/X-1"}).valid?
  end

  test "unstorable text is refused", %{rewrite: rewrite, task: task} do
    assert %{external_key: [_]} = errors_on(changeset(rewrite, task, %{external_key: "a\0b"}))
    assert %{covered_lines: [_]} = errors_on(changeset(rewrite, task, %{covered_lines: ["\0"]}))
  end

  test "the link stays without its task when the task is deleted", ctx do
    link = source_link_fixture(ctx.rewrite, ctx.task)
    Repo.delete!(ctx.task)

    assert %SourceLink{task_id: nil, external_key: key} = Repo.get(SourceLink, link.id)
    assert key == link.external_key
  end

  test "the link goes with its rewrite", %{rewrite: rewrite, task: task} do
    link = source_link_fixture(rewrite, task)
    Repo.delete!(rewrite)

    refute Repo.get(SourceLink, link.id)
  end
end
