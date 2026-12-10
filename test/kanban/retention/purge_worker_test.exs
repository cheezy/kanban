defmodule Kanban.Retention.PurgeWorkerTest do
  # Not async: the tests change the worker's application config, which is
  # global, and replace the database purge function in one test.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.AuditStreamFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.AuditLog.AuditEvent
  alias Kanban.AuditStream.Cursor
  alias Kanban.AuditStream.Destination
  alias Kanban.AuditStream.Gap
  alias Kanban.AuditStream.Lease
  alias Kanban.Boards.Board
  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.Retention.PurgeWorker
  alias Kanban.Retention.Step
  alias Kanban.Tasks.Task

  @day 24 * 60 * 60
  @archived_event [:kanban, :retention, :archived_tasks_purged]

  setup do
    original = Application.get_env(:kanban, PurgeWorker)
    on_exit(fn -> restore_config(original) end)
    put_config([])
    :ok
  end

  defp restore_config(nil), do: Application.delete_env(:kanban, PurgeWorker)
  defp restore_config(config), do: Application.put_env(:kanban, PurgeWorker, config)

  defp put_config(config), do: Application.put_env(:kanban, PurgeWorker, config)

  # The database floor is measured from the real now(), so the job runs at the
  # real current time too.
  defp days_ago(days), do: DateTime.add(DateTime.utc_now(), -days * @day, :second)

  defp run, do: perform_job(PurgeWorker, %{"now" => DateTime.to_iso8601(DateTime.utc_now())})

  defp audit_at!(days_old, organization_id \\ nil) do
    {1, [%{id: id}]} =
      Repo.insert_all(
        AuditEvent,
        [
          %{
            action: "backdated",
            metadata: %{},
            inserted_at: days_ago(days_old),
            organization_id: organization_id
          }
        ],
        returning: [:id]
      )

    id
  end

  defp audit_ids do
    from(e in AuditEvent, where: e.action == "backdated", order_by: e.id, select: e.id)
    |> Repo.all()
  end

  defp purge_events do
    from(e in AuditEvent, where: e.action == "retention_purge", order_by: e.id)
    |> Repo.all()
  end

  defp org_with_retention(days) do
    org = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(org, admin, :org_admin)

    {:ok, _} =
      SecurityPolicies.update_policy(admin, %{"audit_retention_days" => to_string(days)})

    org
  end

  defp column do
    user_fixture() |> board_fixture() |> column_fixture()
  end

  defp archive!(%Task{} = task, days_old) do
    from(t in Task, where: t.id == ^task.id)
    |> Repo.update_all(set: [archived_at: days_old |> days_ago() |> DateTime.truncate(:second)])

    task
  end

  defp task_exists?(task), do: Repo.get(Task, task.id) != nil

  describe "cron configuration" do
    test "runs daily on the :maintenance queue" do
      plugins = :kanban |> Application.fetch_env!(Oban) |> Keyword.fetch!(:plugins)
      {Oban.Plugins.Cron, opts} = List.keyfind(plugins, Oban.Plugins.Cron, 0)

      assert {"47 3 * * *", PurgeWorker} in Keyword.fetch!(opts, :crontab)
      assert PurgeWorker.__opts__()[:queue] == :maintenance
    end

    test "config.exs keeps site audit events for the 90 days /privacy promises, and archived tasks for ever" do
      config =
        "config/config.exs" |> Config.Reader.read!(env: :prod) |> get_in([:kanban, PurgeWorker])

      assert config[:site_audit_retention_days] == 90
      assert config[:archived_task_retention_days] == nil
      assert config[:batch_size] == 1_000
    end
  end

  describe "Organization audit retention" do
    test "removes each Organization's events older than its retention and nothing else" do
      org = org_with_retention(120)
      keep_forever = organization_fixture()
      old = audit_at!(200, org.id)
      recent = audit_at!(100, org.id)
      other_old = audit_at!(200, keep_forever.id)
      site_old = audit_at!(400)

      assert :ok = run()

      assert audit_ids() == Enum.sort([recent, other_old, site_old])
      refute old in audit_ids()

      assert [event] = purge_events()
      assert event.metadata["organization_counts"] == %{to_string(org.id) => 1}
      assert event.metadata["site_count"] == nil
      assert event.metadata["archived_task_count"] == nil
      assert event.metadata["failed_steps"] == []
      assert event.metadata["audit_stream_skipped"] == []
    end

    test "removes in batches until a batch comes back short" do
      put_config(batch_size: 2)
      # 91, not the 90-day floor: the sandbox transaction pins the database's
      # now() to the start of the test, a moment before the job's own clock.
      org = org_with_retention(91)
      for _ <- 1..5, do: audit_at!(200, org.id)

      assert :ok = run()
      assert audit_ids() == []
      assert hd(purge_events()).metadata["organization_counts"] == %{to_string(org.id) => 5}
    end

    test "running twice in a row removes nothing the second time" do
      put_config(site_audit_retention_days: 91, archived_task_retention_days: 30)
      org = org_with_retention(91)
      audit_at!(200, org.id)
      audit_at!(200)
      task = column() |> task_fixture() |> archive!(60)

      assert :ok = run()
      refute task_exists?(task)
      assert :ok = run()

      [_first, second] = purge_events()
      assert second.metadata["organization_counts"] == %{to_string(org.id) => 0}
      assert second.metadata["site_count"] == 0
      assert second.metadata["archived_task_count"] == 0
    end

    test "a failing step is recorded and the other steps still run" do
      put_config(site_audit_retention_days: 91)
      org = org_with_retention(91)
      audit_at!(200, org.id)
      site_old = audit_at!(200)

      Repo.query!(
        "ALTER FUNCTION audit_events_purge_organization(bigint, timestamp with time zone, integer) " <>
          "RENAME TO audit_events_purge_organization_gone"
      )

      log = capture_log(fn -> assert :ok = run() end)

      assert log =~ "retention purge failed"
      assert site_old in audit_ids()
      [event] = purge_events()
      assert event.metadata["failed_steps"] == ["organization:#{org.id}", "site"]
    end
  end

  describe "Organizations with audit stream destinations" do
    setup do
      original = Application.get_env(:kanban, Kanban.AuditStream.Retention)
      Application.put_env(:kanban, Kanban.AuditStream.Retention, lease_wait_ms: 0)

      on_exit(fn ->
        if original,
          do: Application.put_env(:kanban, Kanban.AuditStream.Retention, original),
          else: Application.delete_env(:kanban, Kanban.AuditStream.Retention)
      end)

      :ok
    end

    defp gaps(destination),
      do: from(g in Gap, where: g.destination_id == ^destination.id) |> Repo.all()

    defp lease_token(destination), do: Repo.get!(Cursor, destination.id).lease_token

    test "a destination behind the cutoff gets a gap and the purge runs as before" do
      org = org_with_retention(120)
      destination = destination_fixture(org, :https)
      old = audit_at!(200, org.id)

      assert :ok = run()

      refute old in audit_ids()
      assert [%Gap{reason: :retention, events: 1}] = gaps(destination)
      assert lease_token(destination) == nil
      [event] = purge_events()
      assert event.metadata["organization_counts"] == %{to_string(org.id) => 1}
      assert event.metadata["audit_stream_skipped"] == []
    end

    test "lease held by a running dispatch skips that Organization" do
      held = org_with_retention(120)
      held_destination = destination_fixture(held, :https)
      {:ok, _token} = Lease.take(held_destination.id)
      other = org_with_retention(120)
      other_destination = destination_fixture(other, :https)
      held_old = audit_at!(200, held.id)
      other_old = audit_at!(200, other.id)
      site_old = audit_at!(400)
      put_config(site_audit_retention_days: 91)

      log = capture_log(fn -> assert :ok = run() end)

      assert log =~ "retention purge skipped organization_id=#{held.id}"
      assert held_old in audit_ids()
      refute other_old in audit_ids()
      refute site_old in audit_ids()
      assert gaps(held_destination) == []
      assert [%Gap{events: 1}] = gaps(other_destination)

      [event] = purge_events()
      assert event.metadata["audit_stream_skipped"] == [held.id]
      assert event.metadata["organization_counts"] == %{to_string(other.id) => 1}
      assert event.metadata["failed_steps"] == []
      assert event.metadata["site_count"] == 1
    end

    test "a purge the database refuses records no gap" do
      org = org_with_retention(91)
      destination = destination_fixture(org, :https)
      old = audit_at!(200, org.id)
      # A run far ahead of the database's clock puts the cutoff inside its floor.
      future = DateTime.add(DateTime.utc_now(), 100 * @day, :second)

      log =
        capture_log(fn ->
          assert :ok = perform_job(PurgeWorker, %{"now" => DateTime.to_iso8601(future)})
        end)

      assert log =~ "refused a cutoff inside the floor"
      assert old in audit_ids()
      assert gaps(destination) == []
      assert hd(purge_events()).metadata["organization_counts"] == %{to_string(org.id) => 0}
    end

    test "a failed purge records no gap and releases the lease" do
      org = org_with_retention(120)
      destination = destination_fixture(org, :https)
      audit_at!(200, org.id)

      Repo.query!(
        "ALTER FUNCTION audit_events_purge_organization(bigint, timestamp with time zone, integer) " <>
          "RENAME TO audit_events_purge_organization_gone"
      )

      log = capture_log(fn -> assert :ok = run() end)

      assert log =~ "retention purge failed"
      assert gaps(destination) == []
      assert lease_token(destination) == nil
      assert hd(purge_events()).metadata["failed_steps"] == ["organization:#{org.id}"]
    end

    test "a purge that fails after a batch is deleted still records the gap and releases the lease" do
      put_config(batch_size: 1)
      org = org_with_retention(120)
      destination = destination_fixture(org, :https)
      deleted = audit_at!(300, org.id)
      kept = audit_at!(200, org.id)

      # The first batch deletes `deleted`; the second fails on `kept`.
      Repo.query!("""
      CREATE FUNCTION fail_second_purge_batch() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN RAISE EXCEPTION 'second purge batch failed'; END
      $$
      """)

      Repo.query!(
        "CREATE TRIGGER fail_second_purge_batch BEFORE DELETE ON audit_events " <>
          "FOR EACH ROW WHEN (OLD.id = #{kept}) EXECUTE FUNCTION fail_second_purge_batch()"
      )

      log = capture_log(fn -> assert :ok = run() end)

      assert log =~ "retention purge failed"
      refute deleted in audit_ids()
      assert kept in audit_ids()
      assert [%Gap{reason: :retention, events: 1}] = gaps(destination)
      assert lease_token(destination) == nil
      assert hd(purge_events()).metadata["failed_steps"] == ["organization:#{org.id}"]
    end

    test "a mid-purge batch failure bounds a late destination's gap" do
      put_config(batch_size: 1)
      org = org_with_retention(120)
      destination = destination_fixture(org, :https)
      deleted = audit_at!(300, org.id)
      kept = audit_at!(200, org.id)
      newest = audit_at!(180, org.id)

      # Deleting `deleted` creates a destination from everything, as one
      # created while the purge runs; the second batch then fails on `kept`.
      # The purge function runs as its own owner with a pinned search_path,
      # so this test-only function, rolled back with the sandbox, runs as the
      # role that owns the audit stream tables, with its own search_path.
      Repo.query!("""
      CREATE FUNCTION create_late_destination() RETURNS trigger LANGUAGE plpgsql
      SECURITY DEFINER SET search_path = public, pg_catalog AS $$
      DECLARE created_id bigint;
      BEGIN
        INSERT INTO audit_stream_destinations (organization_id, kind, name, inserted_at, updated_at)
        VALUES (OLD.organization_id, 'https', 'late', now(), now())
        RETURNING id INTO created_id;
        INSERT INTO audit_stream_cursors (destination_id, last_txid, last_event_id, updated_at)
        VALUES (created_id, 0, 0, now());
        RETURN OLD;
      END
      $$
      """)

      Repo.query!(
        "CREATE TRIGGER create_late_destination BEFORE DELETE ON audit_events " <>
          "FOR EACH ROW WHEN (OLD.id = #{deleted}) EXECUTE FUNCTION create_late_destination()"
      )

      Repo.query!("""
      CREATE FUNCTION fail_second_purge_batch() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN RAISE EXCEPTION 'second purge batch failed'; END
      $$
      """)

      Repo.query!(
        "CREATE TRIGGER fail_second_purge_batch BEFORE DELETE ON audit_events " <>
          "FOR EACH ROW WHEN (OLD.id = #{kept}) EXECUTE FUNCTION fail_second_purge_batch()"
      )

      log = capture_log(fn -> assert :ok = run() end)

      assert log =~ "retention purge failed"
      assert log =~ "audit stream destination created during retention"
      refute deleted in audit_ids()
      assert kept in audit_ids()
      assert newest in audit_ids()
      assert [%Gap{events: 1}] = gaps(destination)

      late = Repo.get_by!(Destination, organization_id: org.id, name: "late")
      assert [%Gap{reason: :retention, events: 1} = gap] = gaps(late)
      assert abs(DateTime.diff(gap.first_occurred_at, days_ago(300))) <= 5
      # Bounded by the first event left, not the newest one before the cutoff.
      assert abs(DateTime.diff(gap.last_occurred_at, Repo.get!(AuditEvent, kept).inserted_at)) <=
               1

      assert lease_token(destination) == nil
      assert hd(purge_events()).metadata["failed_steps"] == ["organization:#{org.id}"]
    end

    test "an error in the gap steps is logged and never stops the purge or the other steps" do
      put_config(site_audit_retention_days: 91)
      org = org_with_retention(120)
      destination = destination_fixture(org, :https)
      old = audit_at!(200, org.id)
      site_old = audit_at!(400)
      Repo.query!("ALTER TABLE audit_stream_gaps RENAME TO audit_stream_gaps_gone")

      log = capture_log(fn -> assert :ok = run() end)

      Repo.query!("ALTER TABLE audit_stream_gaps_gone RENAME TO audit_stream_gaps")
      assert log =~ "audit stream gap not recorded"
      refute old in audit_ids()
      refute site_old in audit_ids()
      assert lease_token(destination) == nil

      [event] = purge_events()
      assert event.metadata["organization_counts"] == %{to_string(org.id) => 1}
      assert event.metadata["failed_steps"] == []
    end
  end

  describe "site-level audit retention" do
    test "keeps rows with no Organization when the setting is unset" do
      site_old = audit_at!(400)
      assert :ok = run()
      assert audit_ids() == [site_old]
    end

    test "removes rows with no Organization older than the setting" do
      put_config(site_audit_retention_days: 180)
      org = organization_fixture()
      site_old = audit_at!(200)
      site_recent = audit_at!(100)
      org_old = audit_at!(200, org.id)

      assert :ok = run()
      assert audit_ids() == Enum.sort([site_recent, org_old])
      refute site_old in audit_ids()
      assert hd(purge_events()).metadata["site_count"] == 1
    end

    test "a 90-day setting removes rows past the floor even when the app's clock runs ahead" do
      put_config(site_audit_retention_days: 90)
      site_old = audit_at!(91)
      site_recent = audit_at!(89)

      # Ten seconds ahead of the database: a cutoff of exactly now - 90 days
      # would be inside the database's floor and refused.
      ahead = DateTime.utc_now() |> DateTime.add(10, :second) |> DateTime.to_iso8601()

      log = capture_log(fn -> assert :ok = perform_job(PurgeWorker, %{"now" => ahead}) end)

      refute log =~ "refused"
      assert audit_ids() == [site_recent]
      refute site_old in audit_ids()
    end

    test "a setting below the 90-day floor or not an integer removes nothing and warns" do
      site_old = audit_at!(400)

      for bad <- [30, "180", -1] do
        put_config(site_audit_retention_days: bad)
        log = capture_log(fn -> assert :ok = run() end)
        assert log =~ "site_audit_retention_days"
      end

      assert audit_ids() == [site_old]
    end
  end

  describe "archived-task retention" do
    test "keeps every archived task when the setting is unset" do
      task = column() |> task_fixture() |> archive!(1_000)
      assert :ok = run()
      assert task_exists?(task)
    end

    test "removes archived tasks older than the setting in batches, keeping newer and live ones" do
      put_config(archived_task_retention_days: 30, batch_size: 2)
      col = column()
      old = for _ <- 1..5, do: col |> task_fixture() |> archive!(60)
      newer = col |> task_fixture() |> archive!(10)
      live = task_fixture(col)

      assert :ok = run()

      refute Enum.any?(old, &task_exists?/1)
      assert task_exists?(newer)
      assert task_exists?(live)
      assert hd(purge_events()).metadata["archived_task_count"] == 5
    end

    test "an invalid setting removes nothing and warns" do
      put_config(archived_task_retention_days: 0)
      task = column() |> task_fixture() |> archive!(1_000)

      log = capture_log(fn -> assert :ok = run() end)
      assert log =~ "archived_task_retention_days"
      assert task_exists?(task)
    end
  end

  describe "archived-task telemetry and per-Organization counts" do
    test "a run that deletes tasks emits archived_tasks_purged once with tasks as the total" do
      put_config(archived_task_retention_days: 30)
      org = org_with_archived_period(30)
      for _ <- 1..2, do: org |> org_column() |> task_fixture() |> archive!(60)
      for _ <- 1..3, do: column() |> task_fixture() |> archive!(60)
      attach_telemetry(@archived_event)

      assert :ok = run()

      assert_receive {:telemetry_event, @archived_event, %{count: 1, tasks: 5, held: 0},
                      _metadata}

      refute_receive {:telemetry_event, @archived_event, _measurements, _metadata}
    end

    test "the event carries no organization id" do
      org = org_with_archived_period(30)
      org |> org_column() |> task_fixture() |> archive!(60)
      attach_telemetry(@archived_event)

      assert :ok = run()

      assert_receive {:telemetry_event, @archived_event, measurements, metadata}
      assert measurements == %{count: 1, tasks: 1, held: 0}
      assert metadata == %{}
    end

    test "archived_task_count is 0, not nil, when boards had a period but nothing was old enough" do
      put_config(archived_task_retention_days: 30)
      kept = column() |> task_fixture() |> archive!(10)
      attach_telemetry(@archived_event)

      assert :ok = run()

      assert task_exists?(kept)
      metadata = hd(purge_events()).metadata
      assert metadata["archived_task_count"] == 0
      assert metadata["archived_task_counts"] == []

      assert_receive {:telemetry_event, @archived_event, %{count: 1, tasks: 0, held: 0},
                      _metadata}
    end

    test "a rerun the same night deletes nothing and reports 0" do
      put_config(archived_task_retention_days: 30)
      column() |> task_fixture() |> archive!(60)

      assert :ok = run()
      assert :ok = run()

      assert Enum.map(purge_events(), & &1.metadata["archived_task_count"]) == [1, 0]
    end

    test "archived_task_count is nil and no event is emitted when no board had a period" do
      task = column() |> task_fixture() |> archive!(1_000)
      attach_telemetry(@archived_event)

      assert :ok = run()

      assert task_exists?(task)
      metadata = hd(purge_events()).metadata
      assert metadata["archived_task_count"] == nil
      assert metadata["archived_task_counts"] == []
      refute_receive {:telemetry_event, @archived_event, _measurements, _metadata}
    end

    test "archived_task_count totals the boards inside and outside Organizations" do
      put_config(archived_task_retention_days: 30)
      org = org_with_archived_period(30)
      org |> org_column() |> task_fixture() |> archive!(60)
      for _ <- 1..2, do: column() |> task_fixture() |> archive!(60)

      assert :ok = run()

      assert hd(purge_events()).metadata["archived_task_count"] == 3
    end

    test "archived_task_counts has one entry per Organization that had tasks deleted" do
      first = org_with_archived_period(30)
      second = org_with_archived_period(30)
      nothing_old = org_with_archived_period(30)
      for _ <- 1..2, do: first |> org_column() |> task_fixture() |> archive!(60)
      second |> org_column() |> task_fixture() |> archive!(60)
      nothing_old |> org_column() |> task_fixture() |> archive!(10)

      assert :ok = run()

      metadata = hd(purge_events()).metadata

      assert metadata["archived_task_counts"] == [
               %{"organization_id" => first.id, "archived_count" => 2, "held_count" => 0},
               %{"organization_id" => second.id, "archived_count" => 1, "held_count" => 0}
             ]

      assert metadata["organization_counts"] == %{}
    end

    test "only boards outside an Organization had a period: no entries and a total" do
      put_config(archived_task_retention_days: 30)
      column() |> task_fixture() |> archive!(60)

      assert :ok = run()

      metadata = hd(purge_events()).metadata
      assert metadata["archived_task_counts"] == []
      assert metadata["archived_task_count"] == 1
    end

    test "a failed Organization step still reports the other Organizations' counts and the event" do
      failing = org_with_archived_period(30)
      other = org_with_archived_period(30)
      stuck = failing |> org_column() |> task_fixture() |> archive!(60)
      other |> org_column() |> task_fixture() |> archive!(60)
      fail_delete_of(stuck)
      attach_telemetry(@archived_event)

      log = capture_log(fn -> assert :ok = run() end)

      assert log =~ "retention purge failed"
      metadata = hd(purge_events()).metadata
      assert metadata["failed_steps"] == ["archived_tasks:#{failing.id}"]

      assert metadata["archived_task_counts"] == [
               %{"organization_id" => other.id, "archived_count" => 1, "held_count" => 0}
             ]

      assert metadata["archived_task_count"] == 1

      assert_receive {:telemetry_event, @archived_event, %{count: 1, tasks: 1, held: 0},
                      _metadata}
    end

    test "every Organization step failed: the total counts what the outside step deleted" do
      put_config(archived_task_retention_days: 30)
      failing = org_with_archived_period(30)
      stuck = failing |> org_column() |> task_fixture() |> archive!(60)
      for _ <- 1..2, do: column() |> task_fixture() |> archive!(60)
      fail_delete_of(stuck)

      capture_log(fn -> assert :ok = run() end)

      metadata = hd(purge_events()).metadata
      assert metadata["archived_task_counts"] == []
      assert metadata["archived_task_count"] == 2
    end

    test "a failed outside-Organization step with no Organization period: the total is 0, not nil" do
      put_config(archived_task_retention_days: 30)
      stuck = column() |> task_fixture() |> archive!(60)
      fail_delete_of(stuck)
      attach_telemetry(@archived_event)

      capture_log(fn -> assert :ok = run() end)

      assert task_exists?(stuck)
      metadata = hd(purge_events()).metadata
      assert metadata["failed_steps"] == ["archived_tasks"]
      assert metadata["archived_task_count"] == 0

      assert_receive {:telemetry_event, @archived_event, %{count: 1, tasks: 0, held: 0},
                      _metadata}
    end

    test "a failed outside-Organization step reports the rows its earlier batches removed" do
      put_config(archived_task_retention_days: 30, batch_size: 2)
      outside = column()
      [first, second, stuck] = for _ <- 1..3, do: outside |> task_fixture() |> archive!(60)
      fail_delete_of(stuck)
      attach_telemetry(@archived_event)

      log = capture_log(fn -> assert :ok = run() end)

      assert log =~ "retention purge failed step=:archived_tasks reason=raise_exception"
      refute task_exists?(first)
      refute task_exists?(second)
      assert task_exists?(stuck)
      metadata = hd(purge_events()).metadata
      assert metadata["failed_steps"] == ["archived_tasks"]
      assert metadata["archived_task_count"] == 2
      assert metadata["archived_task_counts"] == []

      assert_receive {:telemetry_event, @archived_event, %{count: 1, tasks: 2, held: 0},
                      _metadata}
    end

    test "every Organization step failed with no site setting: the total is 0, not nil" do
      failing = org_with_archived_period(30)
      stuck = failing |> org_column() |> task_fixture() |> archive!(60)
      fail_delete_of(stuck)
      attach_telemetry(@archived_event)

      capture_log(fn -> assert :ok = run() end)

      metadata = hd(purge_events()).metadata
      assert metadata["failed_steps"] == ["archived_tasks:#{failing.id}"]
      assert metadata["archived_task_counts"] == []
      assert metadata["archived_task_count"] == 0

      assert_receive {:telemetry_event, @archived_event, %{count: 1, tasks: 0, held: 0},
                      _metadata}
    end
  end

  # An Organization whose archived tasks are kept `days` days.
  defp org_with_archived_period(days) do
    org = organization_fixture()

    Repo.insert!(%SecurityPolicy{
      organization_id: org.id,
      archived_task_retention: :days,
      archived_task_retention_days: days
    })

    org
  end

  # A column on a board in one of the Organization's workspaces, joined long
  # enough ago that the join grace does not apply.
  defp org_column(org) do
    workspace = org_workspace_fixture(org)
    board = board_fixture(user_fixture())

    from(b in Board, where: b.id == ^board.id)
    |> Repo.update_all(set: [workspace_id: workspace.id, organization_joined_at: days_ago(365)])

    column_fixture(board)
  end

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

  describe "the failure reason in the log" do
    test "logs a custom SQLSTATE as the failure reason" do
      org = org_with_retention(120)
      kept = audit_at!(200, org.id)

      # Postgrex names no `code` for a custom SQLSTATE; it is only in `pg_code`.
      Repo.query!("""
      CREATE FUNCTION refuse_audit_delete() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN RAISE EXCEPTION 'refused row detail' USING ERRCODE = 'KLH01'; END
      $$
      """)

      Repo.query!(
        "CREATE TRIGGER refuse_audit_delete BEFORE DELETE ON audit_events " <>
          "FOR EACH ROW WHEN (OLD.id = #{kept}) EXECUTE FUNCTION refuse_audit_delete()"
      )

      log = capture_log(fn -> assert :ok = run() end)

      assert log =~ "retention purge failed step={:organization, #{org.id}} reason=KLH01"
      refute log =~ "refused row detail"
      assert kept in audit_ids()
      assert hd(purge_events()).metadata["failed_steps"] == ["organization:#{org.id}"]
    end

    test "logs the module when no SQLSTATE is present" do
      for postgres <- [nil, %{code: nil, pg_code: nil}] do
        error = %Postgrex.Error{message: "row detail", postgres: postgres}

        log = capture_log(fn -> assert Step.run(:site, fn -> raise error end) == :error end)

        assert log =~ "retention purge failed step=:site reason=Postgrex.Error\n"
        refute log =~ "row detail"
      end
    end
  end

  describe "unconfirmed release-list signups" do
    test "removes pending subscribers whose confirmation link expired and records the count" do
      old = ~U[2020-01-01 00:00:00Z]

      {:ok, stale} =
        Kanban.Repo.insert(%Kanban.Subscribers.Subscriber{
          email: "stale-#{System.unique_integer([:positive])}@example.test",
          locale: "en",
          consent_text: "consent",
          consented_at: old
        })

      assert :ok = run()

      assert Kanban.Repo.get(Kanban.Subscribers.Subscriber, stale.id) == nil
      assert hd(purge_events()).metadata["release_signup_count"] == 1
      assert hd(purge_events()).metadata["failed_steps"] == []
    end
  end

  describe "expired SAML sign-in state" do
    test "removes expired SAML requests and assertion IDs in batches and keeps live ones" do
      put_config(batch_size: 2)

      connection =
        Kanban.SSOFixtures.saml_connection_fixture(
          organization_fixture(),
          Kanban.SAMLTestHelpers.idp().pem
        )

      now = DateTime.utc_now(:second)

      for n <- 1..3 do
        insert_saml_rows(connection, "expired-#{n}", DateTime.add(now, -60))
      end

      insert_saml_rows(connection, "live", DateTime.add(now, 600))

      assert :ok = run()

      assert saml_ids(Kanban.SSO.SAML.Request) == ["live"]
      assert saml_ids(Kanban.SSO.SAML.AssertionID) == ["live"]
      assert hd(purge_events()).metadata["saml_count"] == 6
      assert hd(purge_events()).metadata["failed_steps"] == []
    end
  end

  defp insert_saml_rows(connection, id, expires_at) do
    connection
    |> Kanban.SSO.SAML.Request.new_changeset(%{
      request_id: id,
      relay_token: id,
      return_to: nil,
      expires_at: expires_at
    })
    |> Repo.insert!()

    connection
    |> Kanban.SSO.SAML.AssertionID.new_changeset(id, expires_at)
    |> Repo.insert!()
  end

  defp saml_ids(Kanban.SSO.SAML.Request = schema),
    do: from(r in schema, select: r.request_id) |> Repo.all()

  defp saml_ids(schema), do: from(r in schema, select: r.assertion_id) |> Repo.all()
end
