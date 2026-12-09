defmodule KanbanWeb.BoardLive.LegalHoldTest do
  # Not async: the hold fixtures need the sandbox to themselves.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query, only: [from: 2]
  import Phoenix.LiveViewTest
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Repo
  alias Kanban.Tasks.Task

  @sentence "Deleting is turned off on this board by your Organization."
  @refusal "This can&#39;t be deleted: deleting is turned off on this board by your Organization."

  setup [:register_and_log_in_user]

  setup %{user: user} do
    board = board_fixture(user)
    used = column_fixture(board)
    empty = column_fixture(board)
    task = task_fixture(used)
    %{board: board, used: used, empty: empty, task: task}
  end

  defp hold!(%{board: board, user: user}), do: held_board_fixture(board, user)

  describe "a board no hold covers" do
    test "shows no hold notice and the usual Delete actions", ctx do
      {:ok, lv, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      refute has_element?(lv, "[data-hold-notice]")
      refute has_element?(lv, "[data-hold-disabled-delete]")
      assert has_element?(lv, "button[phx-click='delete_task'][phx-value-id='#{ctx.task.id}']")
    end
  end

  describe "a held board" do
    setup :hold!

    test "shows the hold sentence and disables every task Delete with a lock", ctx do
      {:ok, lv, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      assert lv |> element("[data-hold-notice]") |> render() =~ @sentence
      assert has_element?(lv, "#task-#{ctx.task.id}-delete-held button[disabled]")
      assert has_element?(lv, "#task-#{ctx.task.id}-delete-held .hero-lock-closed")
      refute has_element?(lv, "button[phx-click='delete_task']")
    end

    test "disables the Delete of a column holding a task, open or archived, but not of an empty one",
         ctx do
      archived_column = column_fixture(ctx.board)
      archived = task_fixture(archived_column)

      from(t in Task, where: t.id == ^archived.id)
      |> Repo.update_all(set: [archived_at: DateTime.utc_now(:second)])

      {:ok, lv, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      assert has_element?(lv, "#column-#{ctx.used.id}-delete-held button[disabled]")
      assert has_element?(lv, "#column-#{archived_column.id}-delete-held button[disabled]")
      refute has_element?(lv, "#column-#{ctx.empty.id}-delete-held")
    end

    test "an empty column still deletes", ctx do
      {:ok, lv, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      render_click(lv, "delete_column", %{"id" => to_string(ctx.empty.id)})
      assert lv |> element("[data-column-deletion-prompt]") |> render() =~ "Delete this column?"

      lv
      |> element("#delete-column-modal button[phx-click='confirm_delete_column']")
      |> render_click()

      refute Repo.get(Kanban.Columns.Column, ctx.empty.id)
    end

    test "a stale Delete on a column holding a task opens the hold sentence with no confirm button",
         ctx do
      {:ok, lv, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      render_click(lv, "delete_column", %{"id" => to_string(ctx.used.id)})

      assert lv |> element("[data-column-deletion-prompt]") |> render() =~ @sentence
      refute has_element?(lv, "#delete-column-modal button[phx-click='confirm_delete_column']")

      # A forced confirm is still refused by the context, with the refusal flash.
      assert render_click(lv, "confirm_delete_column", %{}) =~ @refusal
      assert Repo.get(Kanban.Columns.Column, ctx.used.id)
    end

    test "a stale task Delete is refused with the flash and the task kept", ctx do
      {:ok, lv, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      assert render_click(lv, "delete_task", %{"id" => to_string(ctx.task.id)}) =~ @refusal
      assert Repo.get(Task, ctx.task.id)
      assert has_element?(lv, "#task-#{ctx.task.id}-delete-held")
    end

    test "archiving, moving and editing a task still work, with no refusal", ctx do
      archived = task_fixture(ctx.used)
      {:ok, lv, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")

      html =
        render_hook(lv, "move_task", %{
          "task_id" => to_string(ctx.task.id),
          "old_column_id" => to_string(ctx.used.id),
          "new_column_id" => to_string(ctx.empty.id),
          "new_position" => 0
        })

      refute html =~ @refusal
      refute render_hook(lv, "archive_task", %{"id" => to_string(archived.id)}) =~ @refusal

      assert Repo.get(Task, ctx.task.id).column_id == ctx.empty.id
      refute Repo.get(Task, archived.id).archived_at == nil

      assert {:ok, edited} =
               Task
               |> Repo.get(ctx.task.id)
               |> Kanban.Tasks.update_task(%{title: "Edited on hold"})

      assert edited.title == "Edited on hold"
    end
  end

  describe "a hold placed after the page loaded" do
    test "a task Delete is refused and the row re-renders with Delete disabled", ctx do
      {:ok, lv, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")
      assert has_element?(lv, "button[phx-click='delete_task'][phx-value-id='#{ctx.task.id}']")

      hold!(ctx)

      assert lv
             |> element("button[phx-click='delete_task'][phx-value-id='#{ctx.task.id}']")
             |> render_click() =~ @refusal

      assert Repo.get(Task, ctx.task.id)
      assert has_element?(lv, "#task-#{ctx.task.id}-delete-held button[disabled]")
      assert has_element?(lv, "[data-hold-notice]")
    end

    test "opening a column's Delete shows the hold sentence", ctx do
      {:ok, lv, _html} = live(ctx.conn, ~p"/boards/#{ctx.board}")
      hold!(ctx)

      render_click(lv, "delete_column", %{"id" => to_string(ctx.used.id)})

      assert lv |> element("[data-column-deletion-prompt]") |> render() =~ @sentence
      refute has_element?(lv, "#delete-column-modal button[phx-click='confirm_delete_column']")
    end
  end

  describe "the board list" do
    test "a held board's card shows a locked Delete and the sentence; another board keeps its Delete",
         ctx do
      other = board_fixture(ctx.user)
      hold!(ctx)

      {:ok, lv, _html} = live(ctx.conn, ~p"/boards")

      assert has_element?(lv, "#boards-#{ctx.board.id}-delete-held button[disabled]")
      assert lv |> element("#boards-#{ctx.board.id}-hold-notice") |> render() =~ @sentence
      refute has_element?(lv, ~s(#boards-#{ctx.board.id} a[aria-label="Delete board"]))

      assert has_element?(lv, ~s(#boards-#{other.id} a[aria-label="Delete board"]))
      refute has_element?(lv, "#boards-#{other.id}-hold-notice")
    end

    test "a stale board Delete is refused with the flash and the board kept", ctx do
      {:ok, lv, _html} = live(ctx.conn, ~p"/boards")
      hold!(ctx)

      assert {:error, {:live_redirect, %{to: "/boards"}}} =
               redirect =
               lv
               |> element(~s(#boards-#{ctx.board.id} a[aria-label="Delete board"]))
               |> render_click()

      {:ok, lv, _html} = follow_redirect(redirect, ctx.conn)
      assert render(lv) =~ @refusal
      assert has_element?(lv, "#boards-#{ctx.board.id}-delete-held")
      assert Repo.get(Kanban.Boards.Board, ctx.board.id)
    end
  end
end
