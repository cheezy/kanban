defmodule Kanban.Imports.TaskLinkTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Imports.TaskLink

  @site "https://acme.atlassian.net"

  setup do
    workspace = org_workspace_fixture(organization_fixture())
    run = run_fixture(workspace)
    board = board_fixture(user_fixture())
    task = task_fixture(column_fixture(board))

    %{run: run, board: board, task: task}
  end

  defp link_attrs(overrides) do
    Map.merge(
      %{source: :jira_cloud, source_site: @site, external_id: "10001", key: "ACME-1"},
      Map.new(overrides)
    )
  end

  defp insert_link(board, attrs, fields \\ []) do
    %TaskLink{board_id: board.id}
    |> struct!(fields)
    |> TaskLink.changeset(link_attrs(attrs))
    |> Repo.insert()
  end

  describe "changeset/2" do
    test "inserts a link from an issue to its task", %{run: run, board: board, task: task} do
      assert {:ok, %TaskLink{} = link} =
               insert_link(board, %{}, task_id: task.id, run_id: run.id)

      assert link.task_id == task.id
      assert link.board_id == board.id
      assert link.run_id == run.id
      assert link.source == :jira_cloud
      assert link.key == "ACME-1"
      assert link.unmapped == %{}
      assert link.snapshot == %{}
      assert link.deleted_in_stride_at == nil
    end

    test "a link with no task is allowed", %{board: board} do
      assert {:ok, link} = insert_link(board, %{})
      assert link.task_id == nil
    end

    test "requires the board and the issue's identity" do
      changeset = TaskLink.changeset(%TaskLink{}, %{source: nil})

      assert %{
               board_id: ["can't be blank"],
               source: ["can't be blank"],
               source_site: ["can't be blank"],
               external_id: ["can't be blank"]
             } = errors_on(changeset)
    end

    test "refuses a source no connection can read from", %{board: board} do
      changeset =
        TaskLink.changeset(%TaskLink{board_id: board.id}, link_attrs(%{source: "jira_dc"}))

      assert %{source: ["is invalid"]} = errors_on(changeset)
    end

    test "refuses an external id holding a NUL byte", %{board: board} do
      changeset =
        TaskLink.changeset(%TaskLink{board_id: board.id}, link_attrs(%{external_id: "10\u00001"}))

      assert %{external_id: [_message]} = errors_on(changeset)
    end

    test "jsonb unmapped data and snapshot round-trip", %{board: board} do
      unmapped = %{
        "components" => ["API", "Web"],
        "story_points" => 5,
        "changelog" => [%{"field" => "status", "from" => "To Do", "to" => "Done"}]
      }

      snapshot = %{"summary" => "Fix login", "labels" => [], "estimate" => nil}

      {:ok, link} = insert_link(board, %{unmapped: unmapped, snapshot: snapshot})

      reloaded = Repo.get!(TaskLink, link.id)
      assert reloaded.unmapped == unmapped
      assert reloaded.snapshot == snapshot
    end
  end

  describe "Jira email addresses and account ids (section 12)" do
    test "unmapped data holding a nested email address is refused", %{board: board} do
      unmapped = %{
        "changelog" => [
          %{"field" => "assignee", "author" => %{"displayName" => "Ana", "emailAddress" => "x"}}
        ]
      }

      changeset =
        TaskLink.changeset(%TaskLink{board_id: board.id}, link_attrs(%{unmapped: unmapped}))

      assert %{unmapped: ["must not hold Jira email addresses or account ids"]} =
               errors_on(changeset)
    end

    test "a snapshot holding an account id is refused", %{board: board} do
      snapshot = %{reporter: %{display_name: "Ana", account_id: "5b10a2844c20165700ede21g"}}

      changeset =
        TaskLink.changeset(%TaskLink{board_id: board.id}, link_attrs(%{snapshot: snapshot}))

      assert %{snapshot: ["must not hold Jira email addresses or account ids"]} =
               errors_on(changeset)
    end

    test "people kept as display names only are allowed", %{board: board} do
      people = %{"assignee" => %{"displayName" => "Ana Lopez"}, "watchers" => ["Ben"]}

      assert {:ok, link} = insert_link(board, %{unmapped: people, snapshot: people})
      assert Repo.get!(TaskLink, link.id).unmapped == people
    end
  end

  describe "strip_personal_ids/1" do
    test "removes account ids and email addresses at any depth, keeping display names",
         %{board: board} do
      unmapped = %{
        "assignee" => %{"displayName" => "Ana", "accountId" => "5b10a", "emailAddress" => "x"},
        "changelog" => [%{"author" => %{"displayName" => "Ben", "account_id" => "1"}}],
        :email_address => "y",
        "count" => 2
      }

      stripped = TaskLink.strip_personal_ids(unmapped)

      assert stripped == %{
               "assignee" => %{"displayName" => "Ana"},
               "changelog" => [%{"author" => %{"displayName" => "Ben"}}],
               "count" => 2
             }

      assert {:ok, _link} = insert_link(board, %{unmapped: stripped})
    end

    test "keeps values with nothing personal as they are" do
      assert TaskLink.strip_personal_ids(%{"a" => [1, "b"]}) == %{"a" => [1, "b"]}
      assert TaskLink.strip_personal_ids("text") == "text"
      assert TaskLink.strip_personal_ids(~U[2026-10-01 09:00:00Z]) == ~U[2026-10-01 09:00:00Z]
    end
  end

  describe "the (board_id, source, source_site, external_id) unique index" do
    test "a second link for the same issue on the same board is refused", %{board: board} do
      assert {:ok, _first} = insert_link(board, %{})

      assert {:error, changeset} = insert_link(board, %{key: "ACME-1-renamed"})

      assert %{external_id: ["has already been taken"]} = errors_on(changeset)
      assert Repo.aggregate(TaskLink, :count) == 1
    end

    test "the same issue on two different boards is allowed", %{board: board} do
      other_board = board_fixture(user_fixture())

      assert {:ok, first} = insert_link(board, %{})
      assert {:ok, second} = insert_link(other_board, %{})

      assert first.external_id == second.external_id
      assert first.board_id != second.board_id
    end

    test "the same id from another site on the same board is allowed", %{board: board} do
      assert {:ok, _} = insert_link(board, %{})
      assert {:ok, _} = insert_link(board, %{source_site: "https://other.atlassian.net"})
    end

    test "a second link for the same task is refused", %{board: board, task: task} do
      assert {:ok, _} = insert_link(board, %{}, task_id: task.id)

      assert {:error, changeset} = insert_link(board, %{external_id: "10002"}, task_id: task.id)

      assert %{task_id: ["has already been taken"]} = errors_on(changeset)
    end
  end

  describe "deletion" do
    test "task deletion nilifies the link", %{run: run, board: board, task: task} do
      {:ok, link} = insert_link(board, %{}, task_id: task.id, run_id: run.id)

      Repo.delete!(task)

      reloaded = Repo.get!(TaskLink, link.id)
      assert reloaded.task_id == nil
      assert reloaded.board_id == board.id
      assert reloaded.external_id == "10001"
    end

    test "run deletion nilifies the link", %{run: run, board: board} do
      {:ok, link} = insert_link(board, %{}, run_id: run.id)

      Repo.delete!(run)

      assert Repo.get!(TaskLink, link.id).run_id == nil
    end

    test "the link goes with its board", %{board: board, task: task} do
      {:ok, link} = insert_link(board, %{}, task_id: task.id)

      Repo.delete!(board)

      refute Repo.get(TaskLink, link.id)
    end
  end
end
