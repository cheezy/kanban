defmodule Kanban.Imports.AttachmentLinkTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures, only: [attachment_fixture: 1]
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ImportsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Imports.AttachmentLink
  alias Kanban.Workspaces.Workspace

  @site "https://acme.atlassian.net"

  setup do
    board = board_fixture(user_fixture())
    run = run_fixture(Repo.get!(Workspace, board.workspace_id))
    column = column_fixture(board)
    task = task_fixture(column)

    fields = [
      task_attachment_id: attachment_fixture(task).id,
      task_id: task.id,
      board_id: board.id,
      run_id: run.id
    ]

    %{board: board, column: column, run: run, task: task, fields: fields}
  end

  defp insert(fields, attrs \\ %{}) do
    %AttachmentLink{}
    |> struct!(fields)
    |> AttachmentLink.changeset(
      Map.merge(%{source_site: @site, external_id: "10019"}, Map.new(attrs))
    )
    |> Repo.insert()
  end

  describe "changeset/2" do
    test "links a Jira file to its attachment", ctx do
      assert {:ok, link} = insert(ctx.fields)
      assert Repo.reload!(link).external_id == "10019"
      assert link.deleted_in_stride_at == nil
    end

    test "does not cast ids", ctx do
      attrs = %{task_id: 1, board_id: 1, run_id: 1, task_attachment_id: 1, comment_id: 1}
      changeset = %AttachmentLink{} |> struct!(ctx.fields) |> AttachmentLink.changeset(attrs)

      for field <- Map.keys(attrs), do: refute(Map.has_key?(changeset.changes, field))
    end

    test "needs the site, the file, the task, the board and the attachment" do
      assert {:error, changeset} = insert([], source_site: nil, external_id: nil)

      assert changeset |> errors_on() |> Map.keys() |> Enum.sort() ==
               ~w(board_id external_id source_site task_attachment_id task_id)a
    end

    test "takes a file once per task, and once more on another task", ctx do
      assert {:ok, _link} = insert(ctx.fields)
      again = Keyword.put(ctx.fields, :task_attachment_id, attachment_fixture(ctx.task).id)
      assert {:error, changeset} = insert(again)
      assert %{external_id: ["has already been taken"]} = errors_on(changeset)

      other = task_fixture(ctx.column)

      assert {:ok, _link} =
               ctx.fields
               |> Keyword.merge(
                 task_id: other.id,
                 task_attachment_id: attachment_fixture(other).id
               )
               |> insert()
    end

    test "an attachment has one link", ctx do
      assert {:ok, _link} = insert(ctx.fields)
      assert {:error, changeset} = insert(ctx.fields, external_id: "10020")
      assert %{task_attachment_id: ["has already been taken"]} = errors_on(changeset)
    end
  end

  describe "the row" do
    test "outlives its attachment and says when it was removed", ctx do
      {:ok, link} = insert(ctx.fields)
      TaskAttachment |> Repo.get!(link.task_attachment_id) |> Repo.delete!()

      assert %{task_attachment_id: nil, deleted_in_stride_at: %DateTime{} = at} =
               Repo.reload!(link)

      assert abs(DateTime.diff(at, DateTime.utc_now())) < 60
    end

    test "outlives its run, and goes with its task", ctx do
      {:ok, link} = insert(ctx.fields)
      Repo.delete!(ctx.run)

      assert %{run_id: nil, deleted_in_stride_at: nil} = Repo.reload!(link)

      Repo.delete!(ctx.task)
      assert Repo.reload(link) == nil
    end
  end
end
