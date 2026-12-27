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
      edit_opened: stored,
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

    test "counts the text kept after the composer went" do
      for reason <- [:task_gone, :no_access] do
        assert dirty?(can_comment: false, unsent: reason, comment_form: form("Half"))
        refute dirty?(can_comment: false, unsent: reason, comment_form: form(" \r\n "))
      end
    end

    test "counts the text kept from an edit that closed" do
      assert dirty?(unsent_edit: %{text: "Half", reason: :comment_gone})
      refute dirty?(unsent_edit: nil)
    end

    test "compares an edit with the text it started from, whatever the line breaks" do
      refute edited?("one\ntwo", "one\r\ntwo")
      assert edited?("one\ntwo", "one\ntwo three")
      assert edited?("one", "")
    end
  end

  defp socket(extra \\ []) do
    %Phoenix.LiveView.Socket{
      assigns: Map.merge(%{__changed__: %{}, id: "thread"}, Map.new(extra))
    }
  end

  describe "put/2 and put_changeset/2" do
    test "put/2 keeps the text and shows no errors" do
      form = CommentDrafts.put(socket(), %{"content" => ""}).assigns.comment_form
      assert form.id == "thread-composer"
      assert form.errors == []

      form = CommentDrafts.put(socket(), %{"content" => "Half"}).assigns.comment_form
      assert CommentDrafts.text(form) == "Half"
    end

    test "put_changeset/2 shows the errors of a refused comment" do
      {:error, refused} =
        %TaskComment{} |> TaskComment.changeset(%{}) |> Ecto.Changeset.apply_action(:insert)

      form = CommentDrafts.put_changeset(socket(), refused).assigns.comment_form
      assert Keyword.has_key?(form.errors, :content)
    end
  end

  describe "text/1" do
    test "is the text as written, and empty for blanks or a forged value" do
      text = fn value -> value |> form() |> CommentDrafts.text() end
      assert text.(" Half\n") == " Half\n"
      for value <- [nil, "", " \r\n ", %{"a" => "b"}, 7], do: assert(text.(value) == "")
    end
  end

  describe "file_names/1" do
    test "lists the staged files under the names they would be stored as" do
      entries = [%{client_name: "a.txt"}, %{client_name: "dir/b.txt"}]
      assigns = %{uploads: %{comment_attachments: %{entries: entries}}}

      assert CommentDrafts.file_names(assigns) == ["a.txt", "b.txt"]
      assert CommentDrafts.file_names(%{}) == []
    end
  end

  describe "reset/1" do
    test "starts with nothing written, edited or kept" do
      kept = %{text: "Half", reason: :task_gone}

      reset =
        [comment_form: form("Half"), unsent: :task_gone, unsent_edit: kept, editing_id: 1]
        |> socket()
        |> CommentDrafts.reset()

      assert %{unsent: nil, unsent_edit: nil, editing_id: nil, edit_form: nil} = reset.assigns
      assert CommentDrafts.text(reset.assigns.comment_form) == ""
    end
  end

  describe "before_load/1" do
    test "sees a composer, or the box that replaced it" do
      composer? = fn assigns ->
        assigns |> Map.new() |> CommentDrafts.before_load() |> Map.fetch!(:composer?)
      end

      assert composer?.(can_comment: true, unsent: nil)
      assert composer?.(can_comment: false, unsent: :task_gone)
      refute composer?.(can_comment: false, unsent: nil)
      refute composer?.([])
    end

    test "has the text of an edit only when it was changed" do
      edit = fn stored, typed ->
        stored |> editing(typed) |> CommentDrafts.before_load() |> Map.fetch!(:edit)
      end

      assert edit.("one", "two") == "two"
      assert edit.("one", "one") == ""
      assert edit.("one", " ") == ""
      assert %{edit: ""} = CommentDrafts.before_load(%{})
    end
  end

  describe "keep_unsent/3 and discard_edit/1" do
    @gone {:error, :not_found}
    @refused {:ok, %{can_comment: false}}
    @allowed {:ok, %{can_comment: true}}

    defp keep(before, result, extra \\ []) do
      [editing_id: nil, unsent_edit: nil]
      |> Keyword.merge(extra)
      |> socket()
      |> CommentDrafts.keep_unsent(Map.merge(%{composer?: false, edit: ""}, before), result)
      |> Map.fetch!(:assigns)
    end

    test "names why the composer went, only for a viewer who had one" do
      assert keep(%{composer?: true}, @gone).unsent == :task_gone
      assert keep(%{composer?: true}, @refused).unsent == :no_access
      assert keep(%{composer?: true}, @allowed).unsent == nil

      for result <- [@gone, @refused, @allowed],
          do: assert(keep(%{composer?: false}, result).unsent == nil)
    end

    test "keeps the text of an edit the load closed, and why" do
      for {result, reason} <- [
            {@gone, :task_gone},
            {@refused, :no_access},
            {@allowed, :comment_gone}
          ] do
        assert keep(%{edit: "Typed"}, result).unsent_edit == %{text: "Typed", reason: reason}
      end

      assert keep(%{edit: "Typed"}, @allowed, editing_id: 1).unsent_edit == nil
      assert keep(%{edit: ""}, @gone).unsent_edit == nil
    end

    test "a second edit that closes is kept below the first" do
      first = %{text: "First", reason: :comment_gone}

      assert keep(%{edit: "Second"}, @gone, unsent_edit: first).unsent_edit ==
               %{text: "First\n\nSecond", reason: :task_gone}
    end

    test "a later load keeps what is already kept, until it is discarded" do
      kept = %{text: "Typed", reason: :comment_gone}
      assert keep(%{}, @allowed, unsent_edit: kept).unsent_edit == kept

      discarded = [unsent_edit: kept] |> socket() |> CommentDrafts.discard_edit()
      assert discarded.assigns.unsent_edit == nil
    end
  end

  describe "report_unsaved/1" do
    defp report(extra) do
      form = %Phoenix.LiveComponent.CID{cid: 1}

      [host_form: form]
      |> Keyword.merge(extra)
      |> assigns()
      |> socket()
      |> CommentDrafts.report_unsaved()
    end

    test "tells the task form only when it changes" do
      reported = report(comment_form: form("Half"))
      assert_received {:phoenix, :send_update, {%{cid: 1}, %{unsaved_comment?: true}}}

      CommentDrafts.report_unsaved(reported)
      refute_received {:phoenix, :send_update, _update}

      reported.assigns.comment_form
      |> put_in([Access.key!(:params), "content"], "")
      |> then(&%{reported | assigns: %{reported.assigns | comment_form: &1}})
      |> CommentDrafts.report_unsaved()

      assert_received {:phoenix, :send_update, {%{cid: 1}, %{unsaved_comment?: false}}}
    end

    test "says nothing without a task form, or for a viewer who can finish nothing" do
      report(host_form: nil, comment_form: form("Half"))
      report(can_comment: false, unsent: :no_access, comment_form: form("Half"))

      refute_received {:phoenix, :send_update, _update}
    end
  end
end
