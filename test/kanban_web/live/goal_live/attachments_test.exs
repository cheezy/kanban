defmodule KanbanWeb.GoalLive.AttachmentsTest do
  @moduledoc """
  The Attachments section on the goal page (W3444): the same section a task's
  details have, for the goal's own files.
  """
  # Not async: some tests change the Limits env or switch plan enforcement on.
  use KanbanWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.PlansHelpers

  alias Kanban.Accounts.Scope
  alias Kanban.Attachments
  alias Kanban.Attachments.Limits
  alias Kanban.Boards
  alias Kanban.Boards.BoardUser
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Comments
  alias KanbanWeb.TaskLive.AttachmentsComponent

  setup [:register_and_log_in_user, :goal_on_board]

  setup do
    previous = Application.get_env(:kanban, Limits)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:kanban, Limits, previous),
        else: Application.delete_env(:kanban, Limits)
    end)
  end

  defp goal_on_board(%{user: user}) do
    board = board_fixture(user)

    {:ok, %{goal: goal, child_tasks: [child]}} =
      board
      |> column_fixture(%{name: "Backlog"})
      |> Tasks.create_goal_with_tasks(
        %{"title" => "Goal with files", "created_by_id" => user.id},
        [%{"title" => "Child", "type" => "work", "created_by_id" => user.id}]
      )

    %{board: board, goal: goal, child: child}
  end

  defp member(ctx, access) do
    member = user_fixture()
    {:ok, _} = Boards.add_user_to_board(ctx.board, member, access, ctx.user)
    member
  end

  defp open_goal(ctx, user \\ nil) do
    conn = if user, do: log_in_user(build_conn(), user), else: ctx.conn
    {:ok, page, _html} = live(conn, ~p"/boards/#{ctx.board}/goals/#{ctx.goal.id}")
    page
  end

  defp section(ctx), do: "#" <> AttachmentsComponent.dom_id(:view, ctx.goal.id)
  defp form(ctx), do: section(ctx) <> "-upload-form"
  defp row(ctx, attachment), do: "#{section(ctx)}-attachment-#{attachment.id}"

  defp store(task, user, filename) do
    path = Path.join(System.tmp_dir!(), "goal-#{System.unique_integer([:positive])}")
    File.write!(path, "hello")
    on_exit(fn -> File.rm(path) end)

    {:ok, attachment} =
      user
      |> Scope.for_user()
      |> Attachments.create_attachment(task, %{
        path: path,
        filename: filename,
        content_type: "text/plain"
      })

    attachment
  end

  describe "the goal's files" do
    test "show on the goal page, above the history", ctx do
      attachment = attachment_fixture(ctx.goal, %{uploaded_by: ctx.user, filename: "plan.txt"})
      page = open_goal(ctx)

      assert has_element?(page, "[data-goal-attachments] #{row(ctx, attachment)}", "plan.txt")
      assert has_element?(page, "[data-goal-attachments] ~ [data-goal-activity]")
    end

    test "are the goal's own, not its children's", ctx do
      attachment_fixture(ctx.child, %{uploaded_by: ctx.user, filename: "child.txt"})
      page = open_goal(ctx)

      refute render(page) =~ "child.txt"
      assert has_element?(page, section(ctx) <> "-empty")
    end

    test "can be downloaded but not added to or deleted by a read-only member", ctx do
      attachment = attachment_fixture(ctx.goal, %{uploaded_by: ctx.user, filename: "plan.txt"})
      page = open_goal(ctx, member(ctx, :read_only))

      assert has_element?(
               page,
               "#{row(ctx, attachment)} a[href='/attachments/#{attachment.id}/download']"
             )

      refute has_element?(page, form(ctx))
      refute has_element?(page, "#{row(ctx, attachment)} [phx-click='delete']")
    end

    test "are not named to a viewer of a shared board who is no member", ctx do
      {:ok, _board} = Boards.update_board(ctx.board, %{read_only: true}, ctx.user)
      attachment_fixture(ctx.goal, %{uploaded_by: ctx.user, filename: "secret-plan.txt"})
      page = open_goal(ctx, user_fixture())

      assert has_element?(
               page,
               section(ctx) <> "-members-only",
               "Only board members can see these files."
             )

      refute render(page) =~ "secret-plan.txt"
    end

    test "are behind the plan on a board without attachments", ctx do
      enforce_plans()
      attachment_fixture(ctx.goal, %{uploaded_by: ctx.user, filename: "hidden.txt"})
      page = open_goal(ctx)

      assert has_element?(page, section(ctx) <> "-lock")
      refute render(page) =~ "hidden.txt"
    end
  end

  describe "uploading and deleting on the goal page" do
    test "a modify member uploads a file and is told so", ctx do
      page = open_goal(ctx, member(ctx, :modify))

      page
      |> file_input(form(ctx), :files, [
        %{name: "notes.txt", content: "hello", type: "text/plain"}
      ])
      |> render_upload("notes.txt")

      page |> element(form(ctx)) |> render_submit()

      assert {:ok, [%{filename: "notes.txt"} = attachment]} =
               ctx.user |> Scope.for_user() |> Attachments.list_task_attachments(ctx.goal)

      assert has_element?(page, row(ctx, attachment), "notes.txt")
      assert render(page) =~ "Uploaded 1 file"
    end

    test "the owner deletes a file", ctx do
      attachment = attachment_fixture(ctx.goal, %{uploaded_by: ctx.user, filename: "old.txt"})
      page = open_goal(ctx)

      page
      |> element("#{row(ctx, attachment)} [phx-click='delete']")
      |> render_click()

      refute has_element?(page, row(ctx, attachment))
      assert render(page) =~ "Attachment deleted"
    end
  end

  describe "an open goal page" do
    test "shows a file someone else adds, and drops one they delete", ctx do
      page = open_goal(ctx)

      attachment = store(ctx.goal, ctx.user, "from-elsewhere.txt")
      render(page)
      assert has_element?(page, row(ctx, attachment), "from-elsewhere.txt")

      {:ok, _} = ctx.user |> Scope.for_user() |> Attachments.delete_attachment(attachment)
      render(page)
      refute has_element?(page, row(ctx, attachment))
    end

    test "is not touched by a child's file", ctx do
      page = open_goal(ctx)
      # Written without a broadcast, so only a refresh could show it.
      attachment_fixture(ctx.goal, %{uploaded_by: ctx.user, filename: "quiet.txt"})

      store(ctx.child, ctx.user, "child.txt")
      render(page)

      refute render(page) =~ "quiet.txt"
    end

    test "counts its room again when a comment with files is deleted", ctx do
      Application.put_env(:kanban, Limits, max_files_per_task: 1)
      scope = Scope.for_user(ctx.user)
      {:ok, comment} = Comments.create_comment(scope, ctx.goal, %{"content" => "see file"})
      attachment_fixture(ctx.goal, %{comment: comment, filename: "on-comment.txt"})
      page = open_goal(ctx)
      assert has_element?(page, section(ctx) <> "-full")

      {:ok, _deleted} = Comments.delete_comment(scope, comment)
      render(page)

      refute has_element?(page, section(ctx) <> "-full")
    end

    # The access is changed quietly and the broadcast sent by hand: the person's
    # own notification of the change would draw the page again by itself.
    test "takes the upload box from a member who was made read-only", ctx do
      member = member(ctx, :modify)
      page = open_goal(ctx, member)
      assert has_element?(page, form(ctx))

      BoardUser
      |> Repo.get_by!(board_id: ctx.board.id, user_id: member.id)
      |> Ecto.Changeset.change(access: :read_only)
      |> Repo.update!()

      send(page.pid, {Boards, :members_changed, ctx.board.id})
      render(page)

      refute has_element?(page, form(ctx))
    end

    # A board that moves out of an Organization changes plan with this broadcast.
    test "locks the section when the board loses the plan", ctx do
      page = open_goal(ctx)
      refute has_element?(page, section(ctx) <> "-lock")

      enforce_plans()
      send(page.pid, {Boards, :members_changed, ctx.board.id})
      render(page)

      assert has_element?(page, section(ctx) <> "-lock")
      refute has_element?(page, form(ctx))
    end
  end
end
