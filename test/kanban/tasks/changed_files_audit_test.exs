defmodule Kanban.Tasks.ChangedFilesAuditTest do
  # DataCase: audit_review_bound_task/2 reads the board's Organization policy
  # (W2991) whenever a diff is missing.
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Organizations.SecurityPolicies

  alias Kanban.Tasks.ChangedFilesAudit
  alias Kanban.Tasks.Task

  describe "diff_missing?/1" do
    test "true when files were changed but changed_files is empty" do
      assert ChangedFilesAudit.diff_missing?(%Task{
               needs_review: true,
               actual_files_changed: "lib/foo.ex",
               changed_files: []
             })

      assert ChangedFilesAudit.diff_missing?(%Task{
               needs_review: true,
               actual_files_changed: "lib/a.ex, lib/b.ex",
               changed_files: nil
             })
    end

    test "false for a genuine no-op change (both empty)" do
      refute ChangedFilesAudit.diff_missing?(%Task{actual_files_changed: "", changed_files: []})
      refute ChangedFilesAudit.diff_missing?(%Task{actual_files_changed: nil, changed_files: []})

      refute ChangedFilesAudit.diff_missing?(%Task{
               actual_files_changed: "   ",
               changed_files: []
             })
    end

    test "false when a diff was uploaded" do
      refute ChangedFilesAudit.diff_missing?(%Task{
               actual_files_changed: "lib/foo.ex",
               changed_files: [%{"path" => "lib/foo.ex", "diff" => "patch"}]
             })
    end
  end

  describe "expects_diff?/1" do
    test "true for a task awaiting a review decision" do
      assert ChangedFilesAudit.expects_diff?(%Task{needs_review: true, status: :in_progress})

      assert ChangedFilesAudit.expects_diff?(%Task{
               needs_review: true,
               review_status: :pending,
               status: :in_progress
             })
    end

    test "false for a task that does not need review" do
      refute ChangedFilesAudit.expects_diff?(%Task{needs_review: false, status: :in_progress})
    end

    test "false for a decided review" do
      for review_status <- [:approved, :changes_requested, :rejected] do
        refute ChangedFilesAudit.expects_diff?(%Task{
                 needs_review: true,
                 review_status: review_status,
                 status: :in_progress
               })
      end
    end

    test "false for a completed task" do
      refute ChangedFilesAudit.expects_diff?(%Task{needs_review: true, status: :completed})
    end
  end

  describe "diff_missing?/1 for a diff absent on purpose" do
    test "false for a no-review, decided or completed task with no diff" do
      for attrs <- [
            [needs_review: false],
            [needs_review: true, review_status: :approved],
            [needs_review: true, status: :completed]
          ] do
        task = struct(Task, [actual_files_changed: "lib/foo.ex", changed_files: []] ++ attrs)
        refute ChangedFilesAudit.diff_missing?(task)
      end
    end
  end

  describe "audit_review_bound_task/2" do
    test "Audit still warns for a needs_review=true task reaching Review without diffs" do
      attach_telemetry([:kanban, :task, :changed_files_missing])

      task = %Task{
        id: 10,
        identifier: "W100",
        needs_review: true,
        status: :in_progress,
        actual_files_changed: "lib/foo.ex",
        changed_files: []
      }

      assert ChangedFilesAudit.audit_review_bound_task(task, 55) == task

      assert_received {:telemetry_event, [:kanban, :task, :changed_files_missing], %{count: 1},
                       %{task_id: 10, identifier: "W100", board_id: 55}}
    end

    test "Audit does not warn for a needs_review=false task with no diffs" do
      attach_telemetry([:kanban, :task, :changed_files_missing])

      task = %Task{
        id: 11,
        identifier: "W101",
        needs_review: false,
        actual_files_changed: "lib/foo.ex",
        changed_files: []
      }

      assert ChangedFilesAudit.audit_review_bound_task(task, 55) == task
      refute_received {:telemetry_event, _event, _measurements, _metadata}
    end

    test "does not warn for a decided review with no diffs" do
      attach_telemetry([:kanban, :task, :changed_files_missing])

      task = %Task{
        id: 12,
        identifier: "W102",
        needs_review: true,
        review_status: :approved,
        actual_files_changed: "lib/foo.ex",
        changed_files: []
      }

      assert ChangedFilesAudit.audit_review_bound_task(task, 55) == task
      refute_received {:telemetry_event, _event, _measurements, _metadata}
    end

    test "emits telemetry and returns the task unchanged when the diff is missing" do
      attach_telemetry([:kanban, :task, :changed_files_missing])

      task = %Task{
        needs_review: true,
        id: 7,
        identifier: "D999",
        actual_files_changed: "lib/foo.ex",
        changed_files: []
      }

      assert ChangedFilesAudit.audit_review_bound_task(task, 55) == task

      assert_received {:telemetry_event, [:kanban, :task, :changed_files_missing], %{count: 1},
                       %{task_id: 7, identifier: "D999", board_id: 55}}
    end

    test "does not warn for a board whose Organization refuses code diffs (W2991)" do
      attach_telemetry([:kanban, :task, :changed_files_missing])
      admin = user_fixture()
      org = organization_fixture()
      organization_member_fixture(org, admin, :org_admin)
      board = move_board_to_organization(board_fixture(admin), org)
      {:ok, _} = SecurityPolicies.update_policy(admin, %{"refuse_code_diffs" => "true"})

      task = %Task{
        id: 13,
        identifier: "W103",
        needs_review: true,
        status: :in_progress,
        actual_files_changed: "lib/foo.ex",
        changed_files: []
      }

      assert ChangedFilesAudit.audit_review_bound_task(task, board.id) == task
      refute_received {:telemetry_event, _event, _measurements, _metadata}
    end

    test "does not emit telemetry for a no-op change (both empty)" do
      attach_telemetry([:kanban, :task, :changed_files_missing])

      task = %Task{id: 8, identifier: "W888", actual_files_changed: nil, changed_files: []}
      assert ChangedFilesAudit.audit_review_bound_task(task, 55) == task
      refute_received {:telemetry_event, _event, _measurements, _metadata}
    end

    test "does not emit telemetry when a diff is present" do
      attach_telemetry([:kanban, :task, :changed_files_missing])

      task = %Task{
        id: 9,
        identifier: "D111",
        actual_files_changed: "lib/foo.ex",
        changed_files: [%{"path" => "lib/foo.ex", "diff" => "patch"}]
      }

      assert ChangedFilesAudit.audit_review_bound_task(task, 55) == task
      refute_received {:telemetry_event, _event, _measurements, _metadata}
    end
  end
end
