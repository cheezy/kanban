defmodule Kanban.Tasks.ChangedFilesAuditScanTest do
  @moduledoc """
  DB-backed tests for `ChangedFilesAudit.scan_missing_diffs/0` — the standing
  sweep + alert over review tasks missing their diff (W1660).
  """
  use Kanban.DataCase

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Tasks
  alias Kanban.Tasks.ChangedFilesAudit

  setup do
    user = user_fixture()
    board = board_fixture(user)
    review = column_fixture(board, %{name: "Review", position: 1})
    doing = column_fixture(board, %{name: "Doing", position: 2})

    ref = attach_missing_diff_telemetry()

    %{board: board, review: review, doing: doing, ref: ref}
  end

  defp attach_missing_diff_telemetry do
    ref = make_ref()
    test_pid = self()

    :telemetry.attach(
      "scan-missing-#{inspect(ref)}",
      [:kanban, :task, :changed_files_missing],
      fn _event, measurements, metadata, _config ->
        send(test_pid, {:telemetry, ref, measurements, metadata})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach("scan-missing-#{inspect(ref)}") end)
    ref
  end

  # A review-bound task by default; pass `needs_review: false` to override.
  defp task_in(column, attrs) do
    {:ok, task} =
      column |> task_fixture() |> Tasks.update_task(Map.merge(%{needs_review: true}, attrs))

    task
  end

  test "returns and alerts on a review task whose diff is missing", %{
    review: review,
    board: board,
    ref: ref
  } do
    task =
      task_in(review, %{
        identifier: "D110",
        actual_files_changed: "lib/a.ex",
        changed_files: []
      })

    assert [%{id: id}] = ChangedFilesAudit.scan_missing_diffs()
    assert id == task.id

    assert_received {:telemetry, ^ref, %{count: 1},
                     %{task_id: ^id, identifier: "D110", board_id: board_id}}

    assert board_id == board.id
  end

  test "skips a review task on a board whose Organization refuses code diffs (W2991)", %{
    review: review,
    ref: ref
  } do
    admin = user_fixture()
    org = organization_fixture()
    organization_member_fixture(org, admin, :org_admin)
    org_board = move_board_to_organization(board_fixture(admin), org)
    org_review = column_fixture(org_board, %{name: "Review", position: 1})
    {:ok, _} = SecurityPolicies.update_policy(admin, %{"refuse_code_diffs" => "true"})

    _refused = task_in(org_review, %{actual_files_changed: "lib/a.ex", changed_files: []})
    kept = task_in(review, %{actual_files_changed: "lib/a.ex", changed_files: []})

    assert [%{id: id}] = ChangedFilesAudit.scan_missing_diffs()
    assert id == kept.id
    assert_received {:telemetry, ^ref, _measurements, %{task_id: ^id}}
    refute_received {:telemetry, ^ref, _measurements, _metadata}
  end

  test "skips a review task whose diff the refuse_code_diffs policy deleted (W2991)", %{
    review: review
  } do
    admin = user_fixture()
    org = organization_fixture()
    organization_member_fixture(org, admin, :org_admin)
    org_board = move_board_to_organization(board_fixture(admin), org)
    org_review = column_fixture(org_board, %{name: "Review", position: 1})

    cleared =
      task_in(org_review, %{
        actual_files_changed: "lib/a.ex",
        changed_files: [%{"path" => "lib/a.ex", "diff" => "+x"}]
      })

    entered = :second |> DateTime.utc_now() |> DateTime.add(-60)

    {1, _} =
      from(t in Kanban.Tasks.Task, where: t.id == ^cleared.id)
      |> Repo.update_all(set: [review_requested_at: entered])

    {:ok, _} = SecurityPolicies.update_policy(admin, %{"refuse_code_diffs" => "true"})
    {:ok, _} = SecurityPolicies.update_policy(admin, %{"refuse_code_diffs" => "false"})

    kept = task_in(review, %{actual_files_changed: "lib/a.ex", changed_files: []})

    assert [%{id: id}] = ChangedFilesAudit.scan_missing_diffs()
    assert id == kept.id
  end

  test "scans a Review column named in another case or padded", %{review: review} do
    review = review |> Ecto.Changeset.change(name: " review\n") |> Repo.update!()
    task = task_in(review, %{actual_files_changed: "lib/a.ex", changed_files: []})

    assert [%{id: id}] = ChangedFilesAudit.scan_missing_diffs()
    assert id == task.id
  end

  test "ignores a review task that already has a diff", %{review: review, ref: ref} do
    task_in(review, %{
      actual_files_changed: "lib/a.ex",
      changed_files: [%{"path" => "lib/a.ex", "diff" => "+ x"}]
    })

    assert ChangedFilesAudit.scan_missing_diffs() == []
    refute_received {:telemetry, ^ref, _measurements, _metadata}
  end

  test "ignores a diff-missing task that is not in the Review column", %{doing: doing, ref: ref} do
    task_in(doing, %{actual_files_changed: "lib/a.ex", changed_files: []})

    assert ChangedFilesAudit.scan_missing_diffs() == []
    refute_received {:telemetry, ^ref, _measurements, _metadata}
  end

  test "ignores a genuine no-op review task (nothing changed)", %{review: review, ref: ref} do
    task_in(review, %{actual_files_changed: "", changed_files: []})

    assert ChangedFilesAudit.scan_missing_diffs() == []
    refute_received {:telemetry, ^ref, _measurements, _metadata}
  end

  test "ignores a decided review whose diff the decision cleared", %{review: review, ref: ref} do
    for status <- [:changes_requested, :approved, :rejected] do
      review
      |> task_in(%{actual_files_changed: "lib/a.ex", changed_files: []})
      |> Ecto.Changeset.change(review_status: status)
      |> Repo.update!()
    end

    assert ChangedFilesAudit.scan_missing_diffs() == []
    refute_received {:telemetry, ^ref, _measurements, _metadata}
  end

  test "still alerts on a pending review whose diff is missing", %{review: review} do
    task =
      review
      |> task_in(%{actual_files_changed: "lib/a.ex", changed_files: []})
      |> Ecto.Changeset.change(review_status: :pending)
      |> Repo.update!()

    assert [%{id: id}] = ChangedFilesAudit.scan_missing_diffs()
    assert id == task.id
  end

  test "Audit skips a task in Review whose needs_review was turned off", %{
    review: review,
    ref: ref
  } do
    review
    |> task_in(%{actual_files_changed: "lib/a.ex", changed_files: []})
    |> Ecto.Changeset.change(needs_review: false)
    |> Repo.update!()

    assert ChangedFilesAudit.scan_missing_diffs() == []
    refute_received {:telemetry, ^ref, _measurements, _metadata}
  end

  test "Scan does not list no-review or decided tasks", %{review: review, ref: ref} do
    task_in(review, %{needs_review: false, actual_files_changed: "lib/a.ex", changed_files: []})

    review
    |> task_in(%{actual_files_changed: "lib/b.ex", changed_files: []})
    |> Ecto.Changeset.change(status: :completed)
    |> Repo.update!()

    review
    |> task_in(%{actual_files_changed: "lib/c.ex", changed_files: []})
    |> Ecto.Changeset.change(review_status: :approved)
    |> Repo.update!()

    awaiting = task_in(review, %{actual_files_changed: "lib/d.ex", changed_files: []})

    assert [%{id: id}] = ChangedFilesAudit.scan_missing_diffs()
    assert id == awaiting.id
    assert_received {:telemetry, ^ref, %{count: 1}, %{task_id: ^id}}
    refute_received {:telemetry, ^ref, _measurements, _metadata}
  end
end
