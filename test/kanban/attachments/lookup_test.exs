defmodule Kanban.Attachments.LookupTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Attachments.Lookup
  alias Kanban.Boards
  alias Kanban.Repo
  alias Kanban.Tasks.TaskComment

  @not_found {:error, :not_found}

  setup do
    owner = user_fixture()
    board = board_fixture(owner)
    task = board |> column_fixture() |> task_fixture()

    %{owner: owner, board: board, task: task, attachment: attachment_fixture(task)}
  end

  describe "the board of a row" do
    test "is the one its task is on", ctx do
      comment = Repo.insert!(%TaskComment{task_id: ctx.task.id, content: "Hello"})

      assert Lookup.board_id_for_task(ctx.task.id) == {:ok, ctx.board.id}
      assert Lookup.board_id_for_comment(comment.id) == {:ok, ctx.board.id}
      assert Lookup.board_id_for_attachment(ctx.attachment.id) == {:ok, ctx.board.id}
    end

    test "is not_found for a row that is gone" do
      assert Lookup.board_id_for_task(-1) == @not_found
      assert Lookup.board_id_for_comment(-1) == @not_found
      assert Lookup.board_id_for_attachment(-1) == @not_found
    end
  end

  describe "fetch/1" do
    test "finds an attachment on any task, and not one that is gone", ctx do
      assert {:ok, found} = Lookup.fetch(ctx.attachment.id)
      assert found.id == ctx.attachment.id

      Repo.delete!(ctx.attachment)
      assert Lookup.fetch(ctx.attachment.id) == @not_found
    end
  end

  describe "fetch_on_task/4" do
    defp fetch_on_task(ctx, changes \\ %{}) do
      %{attachment: attachment, task: task, board: board, owner: reader} = Map.merge(ctx, changes)
      Lookup.fetch_on_task(attachment.id, task.id, board.id, reader.id)
    end

    test "finds the task's attachment for a reader of its board", ctx do
      assert {:ok, found} = fetch_on_task(ctx)
      assert found.id == ctx.attachment.id
    end

    test "finds it for an org-admin, who has no row on the board", ctx do
      organization = organization_fixture()
      admin = user_fixture()
      organization_member_fixture(organization, admin, :org_admin)
      workspace = org_workspace_fixture(organization)
      ctx.board |> Ecto.Changeset.change(workspace_id: workspace.id) |> Repo.update!()

      assert {:ok, _found} = fetch_on_task(ctx, %{owner: admin})
    end

    test "is not_found under another task, even on the same board", ctx do
      other = ctx.board |> column_fixture() |> task_fixture()
      assert fetch_on_task(ctx, %{task: other}) == @not_found
    end

    test "is not_found under another board, even one the reader owns", ctx do
      assert fetch_on_task(ctx, %{board: board_fixture(ctx.owner)}) == @not_found
    end

    test "is not_found for someone who cannot read the board", ctx do
      assert fetch_on_task(ctx, %{owner: user_fixture()}) == @not_found
    end

    test "is not_found once the reader has left the board", ctx do
      member = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, member, :read_only, ctx.owner)
      assert {:ok, _found} = fetch_on_task(ctx, %{owner: member})

      {:ok, _} = Boards.remove_user_from_board(ctx.board, member, ctx.owner)
      assert fetch_on_task(ctx, %{owner: member}) == @not_found
    end

    test "is not_found once the task has moved to another board", ctx do
      column = ctx.owner |> board_fixture() |> column_fixture()
      ctx.task |> Ecto.Changeset.change(column_id: column.id) |> Repo.update!()

      assert fetch_on_task(ctx) == @not_found
    end
  end
end
