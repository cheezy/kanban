defmodule Kanban.Imports.Writer.LinksTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Writer.Links

  defp hash(text), do: :crypto.hash(:sha256, text) |> Base.encode16(case: :lower)

  defp entry(overrides \\ %{}) do
    Map.merge(
      %{
        external_id: "10001",
        external_key: "ACME-1",
        column: "Doing",
        unmapped: %{},
        attrs: %{
          title: "Pay invoices",
          description: nil,
          type: :work,
          priority: :high,
          status: :in_progress,
          complexity: :small
        }
      },
      overrides
    )
  end

  describe "snapshot/2" do
    test "hashes each field as written, holding no Jira text" do
      snapshot = Links.snapshot(entry(), ["Urgent", "Backend"])

      assert snapshot["v"] == 1

      assert snapshot["fields"] == %{
               "title" => hash("Pay invoices"),
               "description" => hash(""),
               "column" => hash("Doing"),
               "priority" => hash("high"),
               "type" => hash("work"),
               "status" => hash("in_progress"),
               "complexity" => hash("small"),
               "labels" => hash("Backend\nUrgent")
             }

      refute inspect(snapshot) =~ "Pay invoices"
    end

    test "is the same whatever order the labels come in" do
      assert Links.snapshot(entry(), ["a", "b"]) == Links.snapshot(entry(), ["b", "a"])
    end

    test "holds the ids of the comments, beside the same fields, when there are any" do
      without = Links.snapshot(entry(), [])
      refute Map.has_key?(without, "comments")

      assert Links.snapshot(entry(), [], %{"10231" => 512}) ==
               Map.put(without, "comments", %{"10231" => 512})
    end
  end

  describe "insert_links/3" do
    setup do
      workspace = org_workspace_fixture(organization_fixture())
      board = board_fixture(user_fixture())
      task = task_fixture(column_fixture(board))
      %{run: run_fixture(workspace), board: board, task: task}
    end

    defp context(run, board, task),
      do: %{
        board_id: board.id,
        run_id: run.id,
        source: :jira_cloud,
        source_site: "https://acme.atlassian.net",
        task_ids: %{"10001" => task.id},
        label_names: %{"10001" => ["Backend"]},
        comment_ids: %{"10001" => %{"10231" => 512}, "10002" => %{"10232" => 513}},
        now: DateTime.utc_now()
      }

    test "inserts a link per entry, with personal ids removed from unmapped data",
         %{run: run, board: board, task: task} do
      unmapped = %{"reporter" => %{"displayName" => "Ana", "accountId" => "5b10a"}}

      assert {:ok, 1} =
               Links.insert_links(Repo, [entry(%{unmapped: unmapped})], context(run, board, task))

      link = Repo.get_by!(TaskLink, board_id: board.id, external_id: "10001")
      assert link.task_id == task.id
      assert link.run_id == run.id
      assert link.key == "ACME-1"
      assert link.unmapped == %{"reporter" => %{"displayName" => "Ana"}}
      assert link.snapshot["fields"]["labels"] == hash("Backend")
      assert link.snapshot["comments"] == %{"10231" => 512}
    end

    test "inserts nothing when a link is refused", %{run: run, board: board, task: task} do
      # A NUL byte cannot be stored as text (Kanban.ChangesetText).
      bad = entry(%{external_key: "ACME-\0"})

      assert {:error, {:invalid_row, _key, %Ecto.Changeset{}}} =
               Links.insert_links(Repo, [bad], context(run, board, task))

      assert Repo.aggregate(TaskLink, :count) == 0
    end
  end
end
