defmodule Kanban.Organizations.CodeDiffPolicyTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Organizations.CodeDiffPolicy
  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Tasks.Task

  @entry %{"path" => "lib/foo.ex", "diff" => "@@ -1 +1 @@\n-old\n+new"}

  setup do
    org = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(org, admin, :org_admin)
    org_board = move_board_to_organization(board_fixture(admin), org)
    personal_board = board_fixture(admin)
    %{org: org, admin: admin, org_board: org_board, personal_board: personal_board}
  end

  defp refuse(admin, value),
    do: {:ok, _} = SecurityPolicies.update_policy(admin, %{"refuse_code_diffs" => value})

  defp store_diff(task) do
    {1, _} =
      from(t in Task, where: t.id == ^task.id)
      |> Repo.update_all(set: [changed_files: [@entry]])

    task
  end

  describe "refuses_code_diffs?/1" do
    test "is true only for a board of an Organization with the policy on", %{
      admin: admin,
      org_board: org_board,
      personal_board: personal_board
    } do
      refute CodeDiffPolicy.refuses_code_diffs?(org_board.id)

      refuse(admin, "true")
      assert CodeDiffPolicy.refuses_code_diffs?(org_board.id)
      refute CodeDiffPolicy.refuses_code_diffs?(personal_board.id)
      refute CodeDiffPolicy.refuses_code_diffs?(nil)

      refuse(admin, "false")
      refute CodeDiffPolicy.refuses_code_diffs?(org_board.id)
    end

    test "is false for another Organization's board", %{admin: admin} do
      refuse(admin, "true")
      other = move_board_to_organization(board_fixture(user_fixture()), organization_fixture())

      refute CodeDiffPolicy.refuses_code_diffs?(other.id)
    end
  end

  describe "refusing_board_ids/1" do
    test "returns the refusing boards among those given", %{
      admin: admin,
      org_board: org_board,
      personal_board: personal_board
    } do
      assert CodeDiffPolicy.refusing_board_ids([]) == MapSet.new()
      assert CodeDiffPolicy.refusing_board_ids([org_board.id]) == MapSet.new()

      refuse(admin, "true")

      assert CodeDiffPolicy.refusing_board_ids([org_board.id, personal_board.id, org_board.id]) ==
               MapSet.new([org_board.id])
    end
  end

  describe "refusing_column_ids_query/0" do
    test "lists the columns of refusing boards only", %{
      admin: admin,
      org_board: org_board,
      personal_board: personal_board
    } do
      org_column = column_fixture(org_board)
      _personal_column = column_fixture(personal_board)
      refuse(admin, "true")

      assert Repo.all(CodeDiffPolicy.refusing_column_ids_query()) == [org_column.id]
    end
  end

  describe "clear_organization_diffs/1" do
    test "clears every diff on the Organization's boards and returns the count", %{
      org: org,
      org_board: org_board,
      personal_board: personal_board
    } do
      review = column_fixture(org_board, %{name: "Review"})
      in_review = store_diff(task_fixture(review, %{needs_review: true}))
      no_diff = task_fixture(review)
      personal = store_diff(task_fixture(column_fixture(personal_board)))

      assert CodeDiffPolicy.clear_organization_diffs(org.id) == 1
      assert Repo.reload!(in_review).changed_files == []
      assert Repo.reload!(no_diff).changed_files in [nil, []]
      assert Repo.reload!(personal).changed_files == [@entry]
    end
  end

  describe "clear_organization_diffs/1 and code_diffs_cleared_at" do
    test "stamps the policy only when it cleared a diff", %{
      org: org,
      admin: admin,
      org_board: org_board
    } do
      # Turning it on with no diff stored clears nothing and stamps nothing.
      refuse(admin, "true")
      assert CodeDiffPolicy.clear_organization_diffs(org.id) == 0
      assert SecurityPolicies.policy_for_organization(org.id).code_diffs_cleared_at == nil

      store_diff(task_fixture(column_fixture(org_board), %{needs_review: true}))
      assert CodeDiffPolicy.clear_organization_diffs(org.id) == 1
      assert %DateTime{} = SecurityPolicies.policy_for_organization(org.id).code_diffs_cleared_at
    end
  end

  describe "clear_board_diffs_if_refused/1" do
    test "clears a board's diffs only while its Organization refuses them", %{
      admin: admin,
      org_board: org_board,
      personal_board: personal_board
    } do
      org_task = store_diff(task_fixture(column_fixture(org_board)))
      personal_task = store_diff(task_fixture(column_fixture(personal_board)))

      assert CodeDiffPolicy.clear_board_diffs_if_refused(org_board.id) == 0
      assert Repo.reload!(org_task).changed_files == [@entry]

      # Turning the policy on clears it; store another as a board moved in later would.
      refuse(admin, "true")
      store_diff(org_task)

      assert CodeDiffPolicy.clear_board_diffs_if_refused(org_board.id) == 1
      assert Repo.reload!(org_task).changed_files == []
      assert CodeDiffPolicy.clear_board_diffs_if_refused(personal_board.id) == 0
      assert Repo.reload!(personal_task).changed_files == [@entry]
    end
  end

  describe "diffs_cleared_at_by_board/1, removed_by_policy?/2 and removed_by_policy_task_ids_query/0" do
    test "read when the policy last deleted diffs", %{
      admin: admin,
      org_board: org_board,
      personal_board: personal_board
    } do
      column = column_fixture(org_board)
      before = column |> task_fixture(%{needs_review: true}) |> store_diff()
      past = seconds_from_now(-60)
      set_review_requested_at(before, past)

      assert CodeDiffPolicy.diffs_cleared_at_by_board([]) == %{}
      assert CodeDiffPolicy.diffs_cleared_at_by_board([org_board.id]) == %{}

      refuse(admin, "true")
      refuse(admin, "false")

      later = task_fixture(column, %{needs_review: true})
      set_review_requested_at(later, seconds_from_now(60))

      cleared = CodeDiffPolicy.diffs_cleared_at_by_board([org_board.id, personal_board.id])

      assert %DateTime{} = cleared[org_board.id]
      refute Map.has_key?(cleared, personal_board.id)

      assert before |> with_column(past) |> CodeDiffPolicy.removed_by_policy?(cleared)

      refute later
             |> with_column(seconds_from_now(60))
             |> CodeDiffPolicy.removed_by_policy?(cleared)

      refute CodeDiffPolicy.removed_by_policy?(%{review_requested_at: nil}, cleared)

      assert Repo.all(CodeDiffPolicy.removed_by_policy_task_ids_query()) == [before.id]
    end
  end

  describe "refresh_cleared_diff/1,2" do
    test "re-reads the diff only for a task the policy may have cleared since it loaded", %{
      admin: admin,
      org_board: org_board,
      personal_board: personal_board
    } do
      column = column_fixture(org_board)
      task = column |> task_fixture(%{needs_review: true}) |> store_diff()
      set_review_requested_at(task, seconds_from_now(-60))
      loaded = task |> Repo.reload!() |> Repo.preload(:column)
      assert loaded.changed_files == [@entry]

      # No clear yet: returned as loaded.
      assert CodeDiffPolicy.refresh_cleared_diff(loaded) == loaded

      refuse(admin, "true")
      refuse(admin, "false")

      assert CodeDiffPolicy.refresh_cleared_diff(loaded).changed_files == []

      # A task that entered Review after the clear keeps what it loaded.
      later = %{loaded | review_requested_at: seconds_from_now(60)}
      assert CodeDiffPolicy.refresh_cleared_diff(later) == later

      # A personal board and a task with no column are left alone.
      personal =
        personal_board
        |> column_fixture()
        |> task_fixture()
        |> store_diff()
        |> Repo.preload(:column)

      assert CodeDiffPolicy.refresh_cleared_diff(personal) == personal
      assert CodeDiffPolicy.refresh_cleared_diff(%{id: 1}) == %{id: 1}
    end
  end

  defp set_review_requested_at(task, at) do
    {1, _} =
      from(t in Task, where: t.id == ^task.id)
      |> Repo.update_all(set: [review_requested_at: at])
  end

  defp seconds_from_now(seconds), do: :second |> DateTime.utc_now() |> DateTime.add(seconds)

  defp with_column(task, at) do
    %{column: %{board_id: board_id}} = Repo.preload(task, :column)
    %{review_requested_at: at, column: %{board_id: board_id}}
  end

  describe "lock_organization_for_upload/1 and lock_organization/1" do
    test "lock inside a transaction and do nothing for a personal board or a missing task", %{
      org: org,
      org_board: org_board,
      personal_board: personal_board
    } do
      org_task = task_fixture(column_fixture(org_board))
      personal_task = task_fixture(column_fixture(personal_board))

      assert {:ok, :done} =
               Repo.transact(fn ->
                 :ok = CodeDiffPolicy.lock_organization_for_upload(org_task.id)
                 :ok = CodeDiffPolicy.lock_organization_for_upload(personal_task.id)
                 :ok = CodeDiffPolicy.lock_organization_for_upload(-1)
                 :ok = CodeDiffPolicy.lock_organization(org.id)
                 {:ok, :done}
               end)
    end
  end
end
