defmodule KanbanWeb.TaskLive.Components.CommentComposerTest do
  use KanbanWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Kanban.Tasks.TaskComment
  alias KanbanWeb.TaskLive.Components.CommentComposer

  defp composer(extra \\ []) do
    form =
      %TaskComment{}
      |> TaskComment.changeset(%{"content" => "Half a thought"})
      |> Phoenix.Component.to_form(id: "thread-composer")

    render_component(
      &CommentComposer.composer/1,
      Keyword.merge([thread_id: "thread", form: form, target: "#thread"], extra)
    )
  end

  defp unsent(assigns),
    do: render_component(&CommentComposer.unsent/1, [thread_id: "thread"] ++ assigns)

  defp find(html, selector),
    do: html |> LazyHTML.from_fragment() |> LazyHTML.query(selector)

  defp count(html, selector), do: html |> find(selector) |> Enum.count()

  test "composer/1 sends its text as it is typed, with or without files" do
    html = composer()

    assert count(html, "form#thread-composer[phx-change='validate'][phx-submit='add_comment']") ==
             1

    assert html |> find("#thread-composer_content") |> LazyHTML.text() =~ "Half a thought"
    assert count(html, "button[type='submit']:not([disabled])") == 1
    assert count(html, "input[type='file']") == 0
    assert count(html, "#thread-attach-lock") == 0
  end

  test "composer/1 shows the locked notice on a board without attachments" do
    assert count(composer(attach_locked?: true), "#thread-attach-lock") == 1
  end

  test "unsent/1 shows the reason and the text to copy, and nothing to send with" do
    html = unsent(reason: :task_gone, text: "<b>Half</b> a thought")

    assert html |> find("#thread-unsent [role='alert']") |> LazyHTML.text() =~
             "This task was deleted."

    assert html |> find("textarea#thread-unsent-text[readonly]") |> LazyHTML.text() =~
             "<b>Half</b> a thought"

    assert count(html, "form, button") == 0
    refute html =~ "Files that were not sent"
  end

  test "unsent_edit/1 shows the reason, the text to copy and Dismiss" do
    for {reason, message} <- [
          comment_gone: "This comment no longer exists",
          task_gone: "This task was deleted.",
          no_access: "You must be a board member to comment on this task"
        ] do
      html =
        render_component(&CommentComposer.unsent_edit/1,
          thread_id: "thread",
          reason: reason,
          text: "Rewritten",
          target: "#thread"
        )

      assert html |> find("#thread-unsent-edit [role='alert']") |> LazyHTML.text() =~ message

      assert html |> find("textarea#thread-unsent-edit-text[readonly]") |> LazyHTML.text() =~
               "Rewritten"

      assert count(html, "button[type='button'][phx-click='dismiss_edit']") == 1
    end
  end

  test "unsent/1 names the files that were not sent, even without a text" do
    html = unsent(reason: :no_access, files: ["a.txt", "b.txt"])

    assert html =~ "You must be a board member to comment on this task"
    assert html =~ "Files that were not sent: a.txt, b.txt"
    assert count(html, "textarea") == 0
    refute html =~ "Your comment was not sent."
  end
end
