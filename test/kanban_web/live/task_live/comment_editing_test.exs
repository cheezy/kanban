defmodule KanbanWeb.TaskLive.CommentEditingTest do
  use ExUnit.Case, async: true

  alias Kanban.Tasks.TaskComment
  alias KanbanWeb.TaskLive.CommentEditing

  defp comment(id), do: %TaskComment{id: id, task_id: 1, content: "Stored #{id}"}
  defp entry(id, can_edit), do: %{comment: comment(id), can_edit: can_edit}

  defp socket(entries) do
    %Phoenix.LiveView.Socket{
      assigns: %{
        __changed__: %{},
        id: "thread",
        entries: entries,
        editing_id: nil,
        edit_form: nil
      }
    }
  end

  test "open/2 opens the edit with the stored text, and close/1 closes it" do
    opened = [entry(5, true)] |> socket() |> CommentEditing.open(comment(5))

    assert opened.assigns.editing_id == 5
    assert opened.assigns.edit_form.id == "thread-edit-5"
    assert opened.assigns.edit_form[:content].value == "Stored 5"

    closed = CommentEditing.close(opened)
    assert %{editing_id: nil, edit_form: nil} = closed.assigns
  end

  test "put_changeset/2 keeps the typed text in the open edit" do
    typed = 5 |> comment() |> TaskComment.changeset(%{"content" => "Typed"})

    socket =
      [entry(5, true)]
      |> socket()
      |> CommentEditing.open(comment(5))
      |> CommentEditing.put_changeset(typed)

    assert socket.assigns.edit_form.id == "thread-edit-5"
    assert socket.assigns.edit_form[:content].value == "Typed"
  end

  test "entry/1 finds the loaded entry being edited" do
    entries = [entry(4, true), entry(5, true)]

    assert %{comment: %{id: 5}} = CommentEditing.entry(%{editing_id: 5, entries: entries})
    assert CommentEditing.entry(%{editing_id: nil, entries: entries}) == nil
    assert CommentEditing.entry(%{editing_id: 9, entries: entries}) == nil
  end

  test "find_entry/2 finds a loaded entry by the id a client sent, and nothing for junk" do
    assigns = %{entries: [entry(4, true), entry(5, true)]}

    assert %{comment: %{id: 5}} = CommentEditing.find_entry(assigns, "5")
    for raw <- ["9", "5x", "", nil, 5], do: assert(CommentEditing.find_entry(assigns, raw) == nil)
  end

  test "put/2 keeps the typed text of the open edit, and does nothing without one" do
    socket = socket([entry(5, true)])
    assert CommentEditing.put(socket, %{"content" => "Typed"}) == socket

    typed = socket |> CommentEditing.open(comment(5)) |> CommentEditing.put(%{"content" => "New"})
    assert typed.assigns.edit_form[:content].value == "New"
  end

  test "changed?/1 is true once the text differs from the stored one" do
    opened = [entry(5, true)] |> socket() |> CommentEditing.open(comment(5))

    refute CommentEditing.changed?(socket([entry(5, true)]).assigns)
    refute CommentEditing.changed?(opened.assigns)

    for {text, changed?} <- [{"Stored 5", false}, {"New", true}, {"", true}, {%{}, true}] do
      put = CommentEditing.put(opened, %{"content" => text})
      assert CommentEditing.changed?(put.assigns) == changed?
    end
  end

  test "close_unless_editable/1 keeps only an edit of a comment that may still be edited" do
    after_load = fn entries ->
      entries
      |> socket()
      |> CommentEditing.open(comment(5))
      |> CommentEditing.close_unless_editable()
      |> then(& &1.assigns.editing_id)
    end

    assert after_load.([entry(5, true)]) == 5
    assert after_load.([entry(5, false)]) == nil
    assert after_load.([entry(4, true)]) == nil
    assert after_load.([]) == nil
  end
end
