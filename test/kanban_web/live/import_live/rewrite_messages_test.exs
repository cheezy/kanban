defmodule KanbanWeb.ImportLive.RewriteMessagesTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.Rewrite
  alias Kanban.Tasks.Task
  alias KanbanWeb.ImportLive.RewriteMessages
  alias KanbanWeb.ImportLive.RunMessages

  defp page(status, draft \\ "d1", bundle \\ "b1") do
    %{status: status, rewrite: %Rewrite{draft_sha256: draft, bundle_sha256: bundle}}
  end

  defp moved(before, now, leaving? \\ false), do: RewriteMessages.moved(before, now, leaving?)

  test "version/1 differs when the draft or the bundle does" do
    versions =
      for page <- [page(:drafted), page(:drafted, "d2"), page(:drafted, "d1", "b2")],
          do: RewriteMessages.version(page.rewrite)

    assert Enum.uniq(versions) == versions
    assert hd(versions) == "d1:b1"
  end

  describe "moved/3" do
    test "says nothing when neither the status nor what is shown changed" do
      for status <- Rewrite.statuses(), do: assert(moved(page(status), page(status)) == nil)
      # A pending rewrite's bundle may change with nothing to act on.
      assert moved(page(:pending), page(:pending, nil, "b2")) == nil
    end

    test "tells a new draft from a bundle built again" do
      assert moved(page(:drafted), page(:drafted, "d2", "b2")) ==
               {:error, RewriteMessages.draft_changed()}

      assert {:error, "The bundle was built again." <> _} =
               moved(page(:drafted), page(:drafted, "d1", "b2"))
    end

    test "says a bundle is being built, whatever dialog is open" do
      for from <- [:pending, :drafted], leaving? <- [true, false] do
        assert moved(page(from), page(:preparing), leaving?) ==
                 {:error, RewriteMessages.building()}
      end
    end

    test "says a bundle is ready, and what to check when there is a draft" do
      assert {:info, "The bundle is ready."} = moved(page(:preparing), page(:pending))

      assert {:info, "The bundle is ready. Check the issues" <> _} =
               moved(page(:preparing), page(:drafted))
    end

    test "says a draft was sent back or discarded, and nothing when the first draft arrives" do
      assert moved(page(:drafted), page(:pending)) ==
               {:error, "This draft was sent back or discarded by someone else."}

      assert moved(page(:pending), page(:drafted)) == nil
    end

    test "says a rewrite was closed, or that it is too late to leave it in Jira" do
      for from <- [:preparing, :pending, :drafted], to <- [:signed_off, :left_in_jira] do
        assert moved(page(from), page(to)) == {:error, "This rewrite was closed by someone else."}
        assert moved(page(from), page(to), true) == {:error, RunMessages.leave_too_late()}
      end
    end
  end

  test "each refusal has its own text" do
    refusals =
      for code <- ~w(not_signable unticked uncovered nothing_to_write goal_missing
                     no_backlog_column)a,
          do: RewriteMessages.refusal_text(code)

    errors =
      for code <- ~w(reason_required reason_too_long invalid_changes)a,
          do: RewriteMessages.text_error(code)

    texts = refusals ++ errors ++ [RewriteMessages.note_outdated()]
    assert Enum.uniq(texts) == texts
  end

  test "issues_gone/1 counts tasks from one, as the page does" do
    assert RewriteMessages.issues_gone(1) =~ "Task 2 cites only Jira issues"
  end

  test "invalid_task/2 names the fields and never the values" do
    changeset =
      {%{}, %{priority: :string}}
      |> Ecto.Changeset.cast(%{priority: "whenever"}, [:priority])
      |> Ecto.Changeset.add_error(:priority, "is invalid")

    assert RewriteMessages.invalid_task(0, changeset) ==
             "Task 1 cannot be written: priority: is invalid"

    assert RewriteMessages.invalid_task(:goal, changeset) ==
             "The goal cannot be written: priority: is invalid"

    # An embed's errors are nested, so the field alone is named.
    nested =
      %Task{}
      |> Ecto.Changeset.cast(%{key_files: [%{file_path: "/etc/passwd"}]}, [])
      |> Ecto.Changeset.cast_embed(:key_files)

    assert RewriteMessages.invalid_task(1, nested) == "Task 2 cannot be written: key_files"
  end
end
