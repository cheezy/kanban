defmodule KanbanWeb.TaskLive.CommentDraftsTest do
  use ExUnit.Case, async: true

  alias Kanban.Tasks.TaskComment
  alias KanbanWeb.TaskLive.CommentDrafts

  defp form(content), do: Phoenix.Component.to_form(%{"content" => content}, as: "task_comment")

  defp assigns(extra) do
    Map.merge(
      %{can_comment: true, comment_form: form(""), editing_id: nil, edit_form: nil, entries: []},
      Map.new(extra)
    )
  end

  defp editing(stored, typed) do
    assigns(
      editing_id: 1,
      edit_form: form(typed),
      entries: [%{comment: %TaskComment{id: 1, content: stored}}]
    )
  end

  defp dirty?(extra), do: extra |> assigns() |> CommentDrafts.dirty?()

  defp composed(content), do: dirty?(comment_form: form(content))

  defp staged(entries), do: dirty?(uploads: %{comment_attachments: %{entries: entries}})

  defp edited?(stored, typed), do: stored |> editing(typed) |> CommentDrafts.dirty?()

  describe "dirty?/1" do
    test "is false with nothing typed, staged or edited" do
      refute dirty?([])
      refute composed(" \r\n ")
      refute staged([])
    end

    test "is true with text in the composer or a staged file" do
      assert composed("Half")
      assert staged([%{}])
    end

    test "has nothing to lose in a composer the viewer is not shown" do
      refute dirty?(can_comment: false, comment_form: form("Half"))
    end

    test "compares an edit with the stored text, whatever the line breaks" do
      refute edited?("one\ntwo", "one\r\ntwo")
      assert edited?("one\ntwo", "one\ntwo three")
      assert edited?("one", "")
    end
  end
end
