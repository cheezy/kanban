defmodule Kanban.Retention.PurgeWorkerLegalHoldsTest do
  @moduledoc """
  The legal hold steps of `Kanban.Retention.PurgeWorker`: due releases
  applied first, each in its own transaction, archived-task retention
  skipping held boards and stopping when a hold lands mid-run, the per
  Organization held counts, and the revision purge 30 days after release.

  Not async: the tests change the worker's application config, which is
  global, and the hold fixtures and test triggers take table locks held
  until the sandbox rolls back.
  """
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.LegalHoldsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.AuditLog.AuditEvent
  alias Kanban.Boards.Board
  alias Kanban.LegalHolds
  alias Kanban.LegalHolds.LegalHold
  alias Kanban.LegalHolds.ReleaseRequest
  alias Kanban.LegalHolds.Revision
  alias Kanban.Notifications.LegalHoldEmailWorker
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.Retention.PurgeWorker
  alias Kanban.Tasks.Task

  @archived_event [:kanban, :retention, :archived_tasks_purged]
  @released_event [:kanban, :legal_hold, :released]

  setup do
    original = Application.get_env(:kanban, PurgeWorker)

    on_exit(fn ->
      if original,
        do: Application.put_env(:kanban, PurgeWorker, original),
        else: Application.delete_env(:kanban, PurgeWorker)
    end)

    Application.put_env(:kanban, PurgeWorker, [])
    :ok
  end

  defp run, do: perform_job(PurgeWorker, %{"now" => DateTime.to_iso8601(DateTime.utc_now())})

  defp days_ago(days), do: :second |> DateTime.utc_now() |> DateTime.add(-days, :day)

  # An Organization with one enabled org-admin and archived tasks kept `days`.
  defp organization(days \\ 30) do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)

    Repo.insert!(%SecurityPolicy{
      organization_id: organization.id,
      archived_task_retention: :days,
      archived_task_retention_days: days
    })

    %{organization: organization, admin: admin}
  end

  # A board in one of the Organization's workspaces, joined long enough ago
  # that the join grace does not apply.
  defp org_board(organization) do
    workspace = org_workspace_fixture(organization)
    board = board_fixture(user_fixture())

    from(b in Board, where: b.id == ^board.id)
    |> Repo.update_all(set: [workspace_id: workspace.id, organization_joined_at: days_ago(365)])

    {board, column_fixture(board)}
  end

  defp archived(column, days_old) do
    task = task_fixture(column)

    from(t in Task, where: t.id == ^task.id)
    |> Repo.update_all(set: [archived_at: days_ago(days_old)])

    task
  end

  defp exists?(task), do: Repo.get(Task, task.id) != nil

  defp purge_event do
    from(e in AuditEvent, where: e.action == "retention_purge", order_by: [desc: e.id], limit: 1)
    |> Repo.one!()
  end

  defp released_events do
    from(e in AuditEvent, where: e.action == "legal_hold_released", order_by: e.id)
    |> Repo.all()
  end

  defp email_jobs(kind) do
    from(j in Oban.Job, where: j.worker == "Kanban.Notifications.LegalHoldEmailWorker")
    |> Repo.all()
    |> Enum.filter(&(&1.args["kind"] == kind))
  end

  defp board_hold(ctx, board),
    do: legal_hold_fixture(ctx.organization, ctx.admin, scope_type: :board, scope_id: board.id)

  describe "due releases" do
    test "a release past its effective date is applied in one transaction with released_at, applied_at, legal_hold_released and the took-effect email" do
      ctx = organization()
      other_admin = user_fixture()
      organization_member_fixture(ctx.organization, other_admin, :org_admin)
      {board, _column} = org_board(ctx.organization)
      hold = board_hold(ctx, board)
      request = due_release_request_fixture(hold, ctx.admin)

      assert :ok = run()

      released = Repo.get!(LegalHold, hold.id)
      applied = Repo.get!(ReleaseRequest, request.id)
      assert released.released_at
      assert applied.applied_at == released.released_at

      assert [event] = released_events()
      assert event.organization_id == ctx.organization.id
      assert event.actor_user_id == nil

      assert event.metadata == %{
               "organization_id" => ctx.organization.id,
               "hold_id" => hold.id,
               "release_request_id" => request.id,
               "scope_type" => "board",
               "scope_id" => board.id
             }

      jobs = email_jobs("release_applied")
      assert length(jobs) == 2

      assert jobs |> Enum.map(& &1.args["user_id"]) |> Enum.sort() ==
               Enum.sort([ctx.admin.id, other_admin.id])

      for job <- jobs do
        assert job.args["actor_id"] == nil
        assert job.args["details"] == %{"hold_id" => hold.id, "release_request_id" => request.id}
        refute inspect(job.args) =~ hold.matter_name
        refute inspect(job.args) =~ request.note
      end

      assert purge_event().metadata["failed_steps"] == []
    end

    test "the released telemetry carries count, duration_days and scope_type" do
      ctx = organization()

      hold =
        %LegalHold{organization_id: ctx.organization.id, placed_by_id: ctx.admin.id}
        |> LegalHold.create_changeset(
          valid_legal_hold_attributes(scope_id: ctx.organization.id),
          days_ago(40)
        )
        |> Repo.insert!()

      due_release_request_fixture(hold, ctx.admin)
      attach_telemetry(@released_event)

      assert :ok = run()

      assert_receive {:telemetry_event, @released_event, measurements, metadata}
      assert measurements == %{count: 1, duration_days: 40}
      assert metadata == %{scope_type: :organization}
    end

    test "a release not yet due and a cancelled request are left alone" do
      ctx = organization()
      not_due = legal_hold_fixture(ctx.organization, ctx.admin)
      release_request_fixture(not_due, ctx.admin)

      scope = user_scope_fixture(ctx.admin)
      cancelled = legal_hold_fixture(ctx.organization, ctx.admin, scope_type: :workspace)
      due_release_request_fixture(cancelled, ctx.admin)
      {:ok, _cancelled} = LegalHolds.cancel_release(scope, cancelled.id)
      Repo.delete_all(Oban.Job)

      # Cancelled and asked again: only the new, not yet due request counts.
      re_requested = legal_hold_fixture(ctx.organization, ctx.admin, scope_type: :board)
      due_release_request_fixture(re_requested, ctx.admin)
      {:ok, _} = LegalHolds.cancel_release(scope, re_requested.id)
      release_request_fixture(re_requested, ctx.admin)
      Repo.delete_all(Oban.Job)

      attach_telemetry(@released_event)

      assert :ok = run()

      assert Repo.get!(LegalHold, not_due.id).released_at == nil
      assert Repo.get!(LegalHold, cancelled.id).released_at == nil
      assert Repo.get!(LegalHold, re_requested.id).released_at == nil
      assert released_events() == []
      assert email_jobs("release_applied") == []
      refute_receive {:telemetry_event, @released_event, _measurements, _metadata}
    end

    test "a release whose transaction fails leaves the hold active, emails nobody, is listed in failed_steps and is applied the next night" do
      ctx = organization()
      failing = legal_hold_fixture(ctx.organization, ctx.admin)
      due_release_request_fixture(failing, ctx.admin)
      {board, _column} = org_board(ctx.organization)
      other = board_hold(ctx, board)
      due_release_request_fixture(other, ctx.admin)

      # The email jobs cannot be inserted, so the failing release rolls back.
      # The name is one Oban's changeset declares, so the insert returns an
      # error rather than raising.
      Repo.query!("""
      ALTER TABLE oban_jobs ADD CONSTRAINT priority_range
        CHECK (worker <> 'Kanban.Notifications.LegalHoldEmailWorker' OR args->'details'->>'hold_id' <> '#{failing.id}') NOT VALID
      """)

      log = capture_log(fn -> assert :ok = run() end)

      assert log =~ "retention purge failed"
      assert Repo.get!(LegalHold, failing.id).released_at == nil
      assert Repo.get!(LegalHold, other.id).released_at
      assert released_events() |> Enum.map(& &1.metadata["hold_id"]) == [other.id]

      assert "release_applied"
             |> email_jobs()
             |> Enum.all?(&(&1.args["details"]["hold_id"] == other.id))

      assert purge_event().metadata["failed_steps"] == ["legal_hold_release:#{failing.id}"]

      Repo.query!("ALTER TABLE oban_jobs DROP CONSTRAINT priority_range")
      assert :ok = run()

      assert Repo.get!(LegalHold, failing.id).released_at
      assert purge_event().metadata["failed_steps"] == []
    end

    test "after a release the same run deletes that board's archived tasks past the period" do
      ctx = organization(30)
      {board, column} = org_board(ctx.organization)
      old = archived(column, 60)
      newer = archived(column, 10)
      hold = board_hold(ctx, board)
      due_release_request_fixture(hold, ctx.admin)

      assert :ok = run()

      refute exists?(old)
      assert exists?(newer)

      assert purge_event().metadata["archived_task_counts"] == [
               %{
                 "organization_id" => ctx.organization.id,
                 "archived_count" => 1,
                 "held_count" => 0
               }
             ]
    end

    test "the took-effect email job is a LegalHoldEmailWorker job" do
      ctx = organization()
      hold = legal_hold_fixture(ctx.organization, ctx.admin)
      due_release_request_fixture(hold, ctx.admin)

      assert :ok = run()

      assert_enqueued(
        worker: LegalHoldEmailWorker,
        args: %{"kind" => "release_applied", "user_id" => ctx.admin.id}
      )
    end
  end

  describe "failed legal hold steps" do
    test "a failure listing due releases is named legal_hold_releases and the other steps still run" do
      ctx = organization(30)
      {_board, column} = org_board(ctx.organization)
      old = archived(column, 60)
      Repo.query!("ALTER TABLE legal_hold_release_requests RENAME TO w2880_gone")

      log = capture_log(fn -> assert :ok = run() end)

      assert log =~ "step=:legal_hold_releases"
      refute exists?(old)
      assert "legal_hold_releases" in purge_event().metadata["failed_steps"]
    end

    test "a failure purging revisions is named legal_hold_revisions" do
      ctx = organization()

      ctx.organization
      |> legal_hold_fixture(ctx.admin)
      |> release_legal_hold_fixture(ctx.admin, days_ago(40))

      Repo.query!("ALTER TABLE legal_hold_revisions RENAME TO w2880_gone")

      log = capture_log(fn -> assert :ok = run() end)

      assert log =~ "step=:legal_hold_revisions"
      assert purge_event().metadata["failed_steps"] == ["legal_hold_revisions"]
    end
  end

  describe "archived-task retention under holds" do
    test "archived_task_counts entries carry held_count and the archived_tasks_purged event carries held" do
      ctx = organization(30)
      {held_board, held_column} = org_board(ctx.organization)
      {_free_board, free_column} = org_board(ctx.organization)
      kept = for _ <- 1..2, do: archived(held_column, 60)
      recent_on_held = archived(held_column, 10)
      gone = archived(free_column, 60)
      board_hold(ctx, held_board)
      attach_telemetry(@archived_event)

      assert :ok = run()

      assert Enum.all?(kept, &exists?/1)
      assert exists?(recent_on_held)
      refute exists?(gone)

      assert purge_event().metadata["archived_task_counts"] == [
               %{
                 "organization_id" => ctx.organization.id,
                 "archived_count" => 1,
                 "held_count" => 2
               }
             ]

      assert_receive {:telemetry_event, @archived_event, %{count: 1, tasks: 1, held: 2}, metadata}
      assert metadata == %{}
    end

    test "an Organization whose only old tasks are held still gets an entry" do
      ctx = organization(30)
      {board, column} = org_board(ctx.organization)
      task = archived(column, 60)
      legal_hold_fixture(ctx.organization, ctx.admin)

      assert :ok = run()

      assert exists?(task)

      assert purge_event().metadata["archived_task_counts"] == [
               %{
                 "organization_id" => ctx.organization.id,
                 "archived_count" => 0,
                 "held_count" => 1
               }
             ]

      assert board.id
    end

    test "a hold placed during a run stops that Organization's later deletes and the other Organizations continue" do
      Application.put_env(:kanban, PurgeWorker, batch_size: 1)
      stopped = organization(30)
      {_board, column} = org_board(stopped.organization)
      [first, refused, never] = for _ <- 1..3, do: archived(column, 60)
      other = organization(30)
      {_other_board, other_column} = org_board(other.organization)
      other_tasks = for _ <- 1..2, do: archived(other_column, 60)

      # Stands in for the delete guard of a hold placed after the run selected
      # the tasks: the second delete is refused with the hold SQLSTATE.
      Repo.query!("""
      CREATE FUNCTION w2880_refuse_delete() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN RAISE EXCEPTION 'held' USING ERRCODE = 'KLH01'; END
      $$
      """)

      Repo.query!(
        "CREATE TRIGGER w2880_refuse_delete BEFORE DELETE ON tasks " <>
          "FOR EACH ROW WHEN (OLD.id = #{refused.id}) EXECUTE FUNCTION w2880_refuse_delete()"
      )

      log = capture_log(fn -> assert :ok = run() end)

      assert log =~ "a legal hold covers a board it was deleting"
      refute exists?(first)
      assert exists?(refused)
      assert exists?(never)
      refute Enum.any?(other_tasks, &exists?/1)

      counts = purge_event().metadata["archived_task_counts"]

      assert %{
               "organization_id" => stopped.organization.id,
               "archived_count" => 1,
               "held_count" => 0
             } in counts

      assert %{
               "organization_id" => other.organization.id,
               "archived_count" => 2,
               "held_count" => 0
             } in counts

      assert purge_event().metadata["failed_steps"] == []
    end
  end

  describe "revisions" do
    test "deletes revisions 30 days after their last hold is released and not before, and keeps one while any of its holds is active" do
      ctx = organization()
      released_31 = legal_hold_fixture(ctx.organization, ctx.admin)
      released_29 = legal_hold_fixture(ctx.organization, ctx.admin, scope_type: :workspace)
      released_40 = legal_hold_fixture(ctx.organization, ctx.admin, scope_type: :board)
      active = legal_hold_fixture(ctx.organization, ctx.admin, scope_type: :board, scope_id: 1)

      release_legal_hold_fixture(released_31, ctx.admin, days_ago(31))
      release_legal_hold_fixture(released_29, ctx.admin, days_ago(29))
      release_legal_hold_fixture(released_40, ctx.admin, days_ago(40))

      gone = revision_fixture([released_31.id])
      kept_29 = revision_fixture([released_29.id])
      kept_by_later = revision_fixture([released_31.id, released_29.id])
      kept_by_active = revision_fixture([released_40.id, active.id])
      gone_two = revision_fixture([released_31.id, released_40.id])

      assert :ok = run()

      remaining = from(r in Revision, select: r.id) |> Repo.all() |> MapSet.new()
      refute gone in remaining
      refute gone_two in remaining
      assert kept_29 in remaining
      assert kept_by_later in remaining
      assert kept_by_active in remaining
      assert purge_event().metadata["failed_steps"] == []
    end
  end
end
