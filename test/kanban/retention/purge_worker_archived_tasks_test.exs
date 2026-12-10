defmodule Kanban.Retention.PurgeWorkerArchivedTasksTest do
  @moduledoc """
  The nightly archived-task step of `Kanban.Retention.PurgeWorker` per
  Organization: due changes applied first, each Organization's period in
  force, the 7-day join grace, the site setting for boards outside every
  Organization, and one Organization's failure leaving the others running.

  Not async: the tests change the worker's application config, which is
  global, and some alter tables inside their sandbox transaction.
  """
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Attachments.BlobDeletion
  alias Kanban.AuditLog.AuditEvent
  alias Kanban.Boards.Board
  alias Kanban.Notifications.LegalHoldEmailWorker
  alias Kanban.Organizations.ArchivedTaskRetention
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.Retention.PurgeWorker
  alias Kanban.Tasks.Task

  @day 24 * 60 * 60
  @week 7 * @day
  @archived_event [:kanban, :retention, :archived_tasks_purged]

  setup do
    original = Application.get_env(:kanban, PurgeWorker)

    on_exit(fn ->
      if original,
        do: Application.put_env(:kanban, PurgeWorker, original),
        else: Application.delete_env(:kanban, PurgeWorker)
    end)

    put_site_days(nil)
    :ok
  end

  defp put_site_days(days),
    do: Application.put_env(:kanban, PurgeWorker, archived_task_retention_days: days)

  defp now, do: DateTime.utc_now(:second)
  defp ago(days), do: DateTime.add(now(), -days * @day, :second)

  defp run, do: perform_job(PurgeWorker, %{"now" => DateTime.to_iso8601(DateTime.utc_now())})

  # An Organization with an org-admin and, unless `period` is :none, a policy
  # row whose period in force is `period`.
  defp organization(period) do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    put_period(organization, admin, period)
    %{organization: organization, admin: admin}
  end

  defp put_period(_organization, _admin, :none), do: :ok

  defp put_period(organization, _admin, {choice, days}) do
    Repo.insert!(%SecurityPolicy{
      organization_id: organization.id,
      archived_task_retention: choice,
      archived_task_retention_days: days
    })
  end

  # A change to `days` scheduled 7 days before `due_at`, so it is due then.
  defp schedule_change(%{admin: admin}, days, due_at) do
    {:ok, _} =
      ArchivedTaskRetention.set(
        admin,
        %{"archived_task_retention" => "days", "archived_task_retention_days" => "#{days}"},
        DateTime.add(due_at, -@week, :second)
      )

    Repo.delete_all(Oban.Job)
  end

  # A column on a board in one of the Organization's workspaces, which
  # joined it at `joined_at` (nil: no join time recorded).
  defp org_column(organization, joined_at \\ nil) do
    workspace = org_workspace_fixture(organization)
    board = board_fixture(user_fixture())

    from(b in Board, where: b.id == ^board.id)
    |> Repo.update_all(set: [workspace_id: workspace.id, organization_joined_at: joined_at])

    column_fixture(board)
  end

  defp outside_column, do: user_fixture() |> board_fixture() |> column_fixture()

  defp archived(column, days_old) do
    task = task_fixture(column)

    from(t in Task, where: t.id == ^task.id)
    |> Repo.update_all(set: [archived_at: ago(days_old)])

    task
  end

  defp exists?(task), do: Repo.get(Task, task.id) != nil

  # Makes the delete of `task` fail, so the batch that reaches it raises.
  defp fail_delete_of(task) do
    Repo.query!("""
    CREATE FUNCTION fail_archived_task_delete() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN RAISE EXCEPTION 'archived task delete failed'; END
    $$
    """)

    Repo.query!(
      "CREATE TRIGGER fail_archived_task_delete BEFORE DELETE ON tasks " <>
        "FOR EACH ROW WHEN (OLD.id = #{task.id}) EXECUTE FUNCTION fail_archived_task_delete()"
    )
  end

  defp purge_event do
    from(e in AuditEvent, where: e.action == "retention_purge", order_by: e.id)
    |> Repo.all()
    |> List.last()
  end

  defp applied_events do
    from(e in AuditEvent,
      where: e.action == "archived_task_retention_change_applied",
      order_by: e.id
    )
    |> Repo.all()
  end

  defp policy(organization), do: Repo.get_by(SecurityPolicy, organization_id: organization.id)

  defp email_jobs, do: all_enqueued(worker: LegalHoldEmailWorker)

  describe "each Organization's period in force" do
    test "an Organization's days period deletes its boards' tasks archived before the cutoff only" do
      %{organization: org} = organization({:days, 30})
      column = org_column(org)
      old = archived(column, 60)
      newer = archived(column, 10)
      live = task_fixture(column)
      outside = archived(outside_column(), 60)

      assert :ok = run()

      refute exists?(old)
      assert exists?(newer)
      assert exists?(live)
      assert exists?(outside)
      assert purge_event().metadata["archived_task_count"] == 1
    end

    test "an Organization with no policy row follows the site setting" do
      %{organization: org} = organization(:none)
      column = org_column(org)
      old = archived(column, 60)

      assert :ok = run()
      assert exists?(old)

      put_site_days(30)
      assert :ok = run()
      refute exists?(old)
    end

    test "follow the site setting deletes at the site period, and keeps everything when it is unset" do
      %{organization: org} = organization({:site, nil})
      column = org_column(org)
      old = archived(column, 60)
      newer = archived(column, 10)

      assert :ok = run()
      assert exists?(old)
      assert purge_event().metadata["archived_task_count"] == nil

      put_site_days(30)
      assert :ok = run()
      refute exists?(old)
      assert exists?(newer)
    end

    test "forever deletes nothing, whatever the site setting" do
      put_site_days(30)
      %{organization: org} = organization({:forever, nil})
      old = archived(org_column(org), 1_000)

      assert :ok = run()
      assert exists?(old)
    end

    test "boards outside every Organization keep the site setting" do
      put_site_days(30)
      %{organization: org} = organization({:days, 120})
      outside = outside_column()
      old = archived(outside, 60)
      newer = archived(outside, 10)
      org_task = archived(org_column(org), 60)

      assert :ok = run()

      refute exists?(old)
      assert exists?(newer)
      assert exists?(org_task)
      assert purge_event().metadata["archived_task_count"] == 1
    end
  end

  describe "the join grace" do
    test "a board that joined 6 days ago uses the longer period and one that joined 8 days ago uses the Organization's" do
      put_site_days(90)
      %{organization: org} = organization({:days, 30})
      in_grace = archived(org_column(org, ago(6)), 60)
      past_grace = archived(org_column(org, ago(8)), 60)

      assert :ok = run()

      assert exists?(in_grace)
      refute exists?(past_grace)
    end

    test "a board with no organization_joined_at gets no grace" do
      put_site_days(90)
      %{organization: org} = organization({:days, 30})
      task = archived(org_column(org, nil), 60)

      assert :ok = run()
      refute exists?(task)
    end
  end

  describe "applying due changes" do
    test "a due change is applied before the archived-task step in the same run" do
      ctx = organization({:site, nil})
      ctx2 = organization({:site, nil})
      run_at = now()
      schedule_change(ctx, 30, run_at)
      old = archived(org_column(ctx.organization), 60)
      later = archived(org_column(ctx2.organization), 60)
      schedule_change(ctx2, 30, DateTime.add(run_at, @day, :second))

      assert :ok = run()

      refute exists?(old)
      assert exists?(later)

      saved = policy(ctx.organization)
      assert {saved.archived_task_retention, saved.archived_task_retention_days} == {:days, 30}
      assert saved.pending_archived_task_retention == nil

      # A change not yet due is left pending.
      assert policy(ctx2.organization).pending_archived_task_retention == :days

      assert [event] = applied_events()
      assert event.actor_user_id == nil
      assert event.organization_id == ctx.organization.id
      assert event.id < purge_event().id

      assert [job] = email_jobs()
      assert job.args["user_id"] == ctx.admin.id
      assert job.args["kind"] == "retention_change_applied"
      assert job.args["details"]["estimated_count"] == 1
      assert purge_event().metadata["failed_steps"] == []
    end

    test "the run's now in args drives both the due check and the cutoffs" do
      ctx = organization({:site, nil})
      run_at = DateTime.add(now(), 10 * @day, :second)
      schedule_change(ctx, 30, run_at)
      # 25 days old by the wall clock, 35 by the run's now.
      task = archived(org_column(ctx.organization), 25)

      assert :ok = perform_job(PurgeWorker, %{"now" => DateTime.to_iso8601(run_at)})

      assert [_event] = applied_events()
      refute exists?(task)
      assert purge_event().metadata["archived_task_count"] == 1
    end

    test "two overlapping runs apply a due change once" do
      ctx = organization({:site, nil})
      schedule_change(ctx, 30, now())

      assert :ok = run()
      assert :ok = run()

      assert [_event] = applied_events()
      assert [_job] = email_jobs()
      assert purge_event().metadata["failed_steps"] == []
    end

    test "a failing apply rolls back the policy, the audit event and the email jobs and names the step in failed_steps" do
      ctx = organization({:site, nil})
      schedule_change(ctx, 30, now())
      task = archived(org_column(ctx.organization), 60)
      before = policy(ctx.organization)

      Repo.query!("""
      ALTER TABLE oban_jobs ADD CONSTRAINT priority_range
        CHECK (worker <> 'Kanban.Notifications.LegalHoldEmailWorker') NOT VALID
      """)

      log = capture_log(fn -> assert :ok = run() end)

      assert log =~ "retention purge failed"
      assert policy(ctx.organization) == before
      assert applied_events() == []
      assert email_jobs() == []
      # The period in force stays: follow the site setting, unset.
      assert exists?(task)

      assert purge_event().metadata["failed_steps"] == [
               "archived_task_retention_change:#{ctx.organization.id}"
             ]
    end
  end

  describe "failures and side effects" do
    test "one Organization's failed step leaves the others running" do
      %{organization: failing} = organization({:days, 30})
      %{organization: other} = organization({:days, 30})
      stuck = archived(org_column(failing), 60)
      gone = archived(org_column(other), 60)
      fail_delete_of(stuck)

      log = capture_log(fn -> assert :ok = run() end)

      assert log =~ "retention purge failed"
      assert exists?(stuck)
      refute exists?(gone)
      assert purge_event().metadata["failed_steps"] == ["archived_tasks:#{failing.id}"]
      assert purge_event().metadata["archived_task_count"] == 1
    end

    test "reports rows removed before a failing batch" do
      Application.put_env(:kanban, PurgeWorker, batch_size: 2)
      %{organization: org} = organization({:days, 30})
      column = org_column(org)
      # The first batch of two deletes `first` and `second`; the next fails.
      [first, second, stuck] = for _ <- 1..3, do: archived(column, 60)
      fail_delete_of(stuck)
      attach_telemetry(@archived_event)

      log = capture_log(fn -> assert :ok = run() end)

      assert log =~
               "retention purge failed step={:archived_tasks, #{org.id}} reason=raise_exception"

      refute log =~ "archived task delete failed"
      refute exists?(first)
      refute exists?(second)
      assert exists?(stuck)

      metadata = purge_event().metadata
      assert metadata["failed_steps"] == ["archived_tasks:#{org.id}"]
      assert metadata["archived_task_count"] == 2

      assert metadata["archived_task_counts"] == [
               %{"organization_id" => org.id, "archived_count" => 2, "held_count" => 0}
             ]

      assert_receive {:telemetry_event, @archived_event, %{count: 1, tasks: 2, held: 0},
                      _metadata}
    end

    test "reports 0 when the first batch fails" do
      Application.put_env(:kanban, PurgeWorker, batch_size: 2)
      %{organization: org} = organization({:days, 30})
      column = org_column(org)
      [stuck, second, third] = for _ <- 1..3, do: archived(column, 60)
      fail_delete_of(stuck)
      attach_telemetry(@archived_event)

      log = capture_log(fn -> assert :ok = run() end)

      assert log =~ "retention purge failed step={:archived_tasks, #{org.id}}"
      assert Enum.all?([stuck, second, third], &exists?/1)

      metadata = purge_event().metadata
      assert metadata["failed_steps"] == ["archived_tasks:#{org.id}"]
      assert metadata["archived_task_count"] == 0
      assert metadata["archived_task_counts"] == []

      assert_receive {:telemetry_event, @archived_event, %{count: 1, tasks: 0, held: 0},
                      _metadata}
    end

    test "files are queued for deletion for deleted tasks only" do
      %{organization: org} = organization({:days, 30})
      column = org_column(org)
      old = archived(column, 60)
      newer = archived(column, 10)
      deleted_file = attachment_fixture(old)
      kept_file = attachment_fixture(newer)

      assert :ok = run()

      keys =
        from(d in BlobDeletion,
          where: d.storage_key in ^[deleted_file.storage_key, kept_file.storage_key],
          select: d.storage_key
        )
        |> Repo.all()

      assert keys == [deleted_file.storage_key]
    end

    test "retention_purge keeps organization_counts, failed_steps and audit_stream_skipped unchanged" do
      %{organization: org} = organization({:days, 30})
      archived(org_column(org), 60)

      assert :ok = run()

      metadata = purge_event().metadata

      assert Map.keys(metadata) |> Enum.sort() ==
               Enum.sort(~w(organization_counts site_count archived_task_count
                            archived_task_counts saml_count release_signup_count failed_steps
                            audit_stream_skipped))

      assert metadata["organization_counts"] == %{}
      assert metadata["failed_steps"] == []
      assert metadata["audit_stream_skipped"] == []
      assert metadata["archived_task_count"] == 1
    end
  end
end
