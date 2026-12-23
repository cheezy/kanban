defmodule Kanban.Imports.Rewrite.SourceFilesTest do
  use ExUnit.Case, async: true

  import Kanban.ImportsFixtures

  alias Kanban.Attachments.Limits
  alias Kanban.Imports.Rewrite.SourceFiles
  alias Kanban.Imports.RewriteFile

  defp attachment(id, overrides \\ []) do
    Map.merge(
      %{
        external_id: id,
        filename: "file-#{id}.txt",
        url: nil,
        size: 3,
        mime_type: "text/plain",
        author: nil,
        created_at: ~U[2026-10-01 09:00:00Z],
        restricted?: false,
        comment_external_id: nil
      },
      Map.new(overrides)
    )
  end

  defp plan(attachments), do: SourceFiles.plan([jira_item("PAY-1", attachments: attachments)])

  describe "plan/1" do
    test "copies the oldest first, over every item, and an undated one last" do
      later = ~U[2026-10-02 09:00:00Z]

      items = [
        jira_item("PAY-1",
          attachments: [attachment("30", created_at: later), attachment("4", created_at: nil)]
        ),
        jira_item("PAY-2", attachments: [attachment("10"), attachment("9")])
      ]

      assert %{copy: copy, refused: refused} = SourceFiles.plan(items)

      assert Enum.map(copy, &{&1.key, &1.attachment.external_id}) ==
               [{"PAY-2", "9"}, {"PAY-2", "10"}, {"PAY-1", "30"}, {"PAY-1", "4"}]

      assert refused == %{}
    end

    test "refuses what the store would, without asking Jira" do
      refused = [
        attachment("1", restricted?: true),
        attachment("2", filename: nil),
        attachment("3", size: 0),
        attachment("4", mime_type: "application/zip", filename: "a.zip"),
        attachment("5", filename: "a.png"),
        attachment("6", size: Limits.max_file_bytes() + 1)
      ]

      assert plan([attachment("7", size: nil), attachment("8", size: Limits.max_file_bytes())]).copy
             |> length() == 2

      assert plan(refused) == %{
               copy: [],
               refused: %{
                 "1" => :restricted,
                 "2" => :bad_name,
                 "3" => :empty,
                 "4" => :type_not_stored,
                 "5" => :type_mismatch,
                 "6" => :too_large
               }
             }
    end

    test "judges the cleaned name, as the store does" do
      attachments = [
        attachment("1", filename: "a.txt "),
        attachment("2", filename: "b.txt\u200B")
      ]

      assert %{copy: [_, _], refused: refused} = plan(attachments)
      assert refused == %{}
    end
  end

  describe "classify/1" do
    test "Jira's answers" do
      for {reason, verdict} <- [
            {{:retry_after, 42}, {:snooze, 42}},
            {:unauthorized, {:stop, :failed}},
            {:token_missing, {:stop, :failed}},
            {:body_too_large, {:refused, :too_large}},
            {:unsafe_url, :transient},
            {:unwritable, :transient},
            {{:transport, :timeout}, :transient},
            {:incomplete, :transient},
            {{:http_status, 408}, :transient},
            {{:http_status, 425}, :transient},
            {{:http_status, 500}, :transient},
            {{:http_status, 303}, {:refused, :failed}},
            {{:http_status, 404}, {:refused, :failed}},
            {:forbidden, {:refused, :failed}}
          ] do
        assert SourceFiles.classify({:jira, reason}) == verdict, inspect(reason)
      end
    end

    test "the store's answers" do
      for {reason, verdict} <- [
            {:rewrite_closed, :closed},
            {{:plan_required, :attachments}, {:stop, :plan}},
            {:quota_exceeded, {:stop, :quota}},
            {:too_large, {:refused, :too_large}},
            {:type_not_allowed, {:refused, :type_not_stored}},
            {:type_mismatch, {:refused, :type_mismatch}},
            {:empty, {:refused, :empty}},
            {:storage_unavailable, :transient},
            {:unreadable, :transient},
            {:not_found, :transient}
          ] do
        assert SourceFiles.classify({:store, reason}) == verdict, inspect(reason)
      end
    end

    test "a refused row: held already, a bad name, or anything else" do
      for {field, verdict} <- [
            {:external_id, :held},
            {:filename, {:refused, :bad_name}},
            {:external_key, {:refused, :failed}}
          ] do
        changeset =
          %RewriteFile{} |> Ecto.Changeset.change() |> Ecto.Changeset.add_error(field, "no")

        assert SourceFiles.classify({:store, changeset}) == verdict
      end
    end
  end
end
