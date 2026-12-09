defmodule KanbanWeb.ArchiveLive.RowWithMenuTest do
  use Kanban.DataCase, async: true

  import Phoenix.LiveViewTest

  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Tasks.Task
  alias KanbanWeb.ArchiveLive.RowWithMenu

  defp task, do: %Task{id: 7, identifier: "W7", title: "Old work", type: :work}

  defp file(id, name),
    do: %TaskAttachment{
      id: id,
      task_id: 7,
      filename: name,
      content_type: "text/plain",
      byte_size: 2048,
      inserted_at: ~N[2026-10-01 10:00:00]
    }

  defp render_row(attachments),
    do: render_component(&RowWithMenu.row_with_menu/1, task: task(), attachments: attachments)

  test "renders no file list when the task has no files" do
    html = render_row([])
    assert html =~ "Old work"
    refute html =~ "archive-files-7"
  end

  test "lists the files read-only, with a download link and a pluralised count" do
    html = render_row([file(1, "a.txt"), file(2, "b.txt")])

    assert html =~ ~s(id="archive-files-7")
    assert html =~ "2 files"
    assert html =~ "/attachments/1/download"
    assert html =~ "Download b.txt"
    refute html =~ "Delete a.txt"
  end

  test "the count is translated" do
    Gettext.with_locale(KanbanWeb.Gettext, "de", fn ->
      assert render_row([file(1, "a.txt")]) =~ "1 Datei"
    end)
  end

  describe "held" do
    defp render_held(held),
      do:
        render_component(&RowWithMenu.row_with_menu/1,
          task: task(),
          held: held,
          can_modify: true,
          menu_open_for: "7"
        )

    test "a held row shows On hold, a disabled Delete forever with the sentence, and Restore" do
      html = render_held(true)

      assert html =~ ~s(data-archive-row-state="on_hold")
      assert html =~ "On hold"
      assert html =~ "data-archive-menu-delete-held"
      assert html =~ "Deleting is turned off on this board by your Organization."
      refute html =~ ~s(phx-click="delete")
      assert html =~ "data-archive-menu-restore"
    end

    test "a row that is not held keeps Delete forever and shows no state" do
      html = render_held(false)

      refute html =~ "data-archive-row-state"
      refute html =~ "data-archive-menu-delete-held"
      assert html =~ ~s(phx-click="delete")
    end

    test "row_state/2 is :on_hold while held, before any retention state, else the retention state" do
      date = ~U[2027-01-01 00:00:00Z]
      assert RowWithMenu.row_state(true, {:deleted_after, date}) == :on_hold
      assert RowWithMenu.row_state(true, nil) == :on_hold
      assert RowWithMenu.row_state(false, {:deleted_after, date}) == {:deleted_after, date}
      assert RowWithMenu.row_state(false, nil) == nil
    end
  end
end
