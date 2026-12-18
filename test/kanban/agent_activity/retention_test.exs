defmodule Kanban.AgentActivity.RetentionTest do
  # Not async: the PubSub refutes must not see another test's board, and the
  # tests change the worker's application env.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.AgentActivityFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.AgentSession
  alias Kanban.AgentActivity.Retention
  alias Kanban.AgentActivity.Sessions
  alias Kanban.ApiTokens

  @event [:kanban, :agent_activity, :retention_swept]
  @day 24 * 60 * 60

  setup do
    original = Application.get_env(:kanban, Retention)
    on_exit(fn -> restore_config(original) end)

    owner = user_fixture()
    board = board_fixture(owner)
    task = board |> column_fixture() |> task_fixture()
    {:ok, {token, _plain}} = ApiTokens.create_api_token(owner, board, %{name: "retention"})
    Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{board.id}")
    %{token: token, board: board, task: task, now: DateTime.utc_now()}
  end

  defp restore_config(nil), do: Application.delete_env(:kanban, Retention)
  defp restore_config(config), do: Application.put_env(:kanban, Retention, config)
  defp put_config(config), do: Application.put_env(:kanban, Retention, config)

  defp key(n), do: :sha256 |> :crypto.hash("key-#{n}") |> Base.encode16(case: :lower)
  defp silent_seconds, do: Kanban.Agents.signal_thresholds().silent_minutes * 60

  defp seed(token, n, at) do
    {:ok, :inserted, session} =
      Sessions.record_signal(token, %{session_key: key(n), agent_name: "A#{n}"}, now: at)

    assert_receive {:agent_event, %{kind: :session_started}}
    session
  end

  defp event!(task, inserted_at) do
    event = activity_event_fixture(task)

    from(e in ActivityEvent, where: e.id == ^event.id)
    |> Repo.update_all(set: [inserted_at: inserted_at])

    event.id
  end

  defp ago(now, seconds), do: DateTime.add(now, -seconds, :second)
  defp event_ids, do: ActivityEvent |> Repo.all() |> Enum.map(& &1.id) |> Enum.sort()

  defp run(now), do: perform_job(Retention, %{"now" => DateTime.to_iso8601(now)})

  describe "activity events" do
    test "Retention deletes events older than 30 days and keeps the one at the cutoff", ctx do
      cutoff = ago(ctx.now, 30 * @day)
      _past = event!(ctx.task, DateTime.add(cutoff, -1, :second))
      at_cutoff = event!(ctx.task, cutoff)
      fresh = event!(ctx.task, ctx.now)

      assert :ok = run(ctx.now)

      assert event_ids() == Enum.sort([at_cutoff, fresh])
    end

    test "uses the configured retention_days", ctx do
      put_config(retention_days: 5)
      _old = event!(ctx.task, ago(ctx.now, 6 * @day))
      kept = event!(ctx.task, ago(ctx.now, 4 * @day))

      assert :ok = run(ctx.now)

      assert event_ids() == [kept]
    end

    test "Retention with an invalid retention_days deletes no events and logs a warning", ctx do
      attach_telemetry(@event)
      old = event!(ctx.task, ago(ctx.now, 400 * @day))
      _stale = seed(ctx.token, 1, ago(ctx.now, silent_seconds() + 60))

      for config <- [[], [retention_days: 0], [retention_days: -1], [retention_days: "30"]] do
        put_config(config)

        log = capture_log(fn -> assert :ok = run(ctx.now) end)

        assert log =~ "agent activity retention skipped"
        assert event_ids() == [old]
        assert_receive {:telemetry_event, @event, %{events: 0}, %{}}
      end

      # The session sweep does not depend on retention_days.
      assert Repo.aggregate(AgentSession, :count) == 0
    end

    test "deletes across several batches and keeps newer rows", ctx do
      put_config(retention_days: 30, batch_size: 2)
      for _ <- 1..5, do: event!(ctx.task, ago(ctx.now, 31 * @day))
      kept = event!(ctx.task, ctx.now)

      assert :ok = run(ctx.now)

      assert event_ids() == [kept]
    end

    test "a batch size larger than the backlog deletes it in one batch", ctx do
      put_config(retention_days: 30, batch_size: 50)
      for _ <- 1..3, do: event!(ctx.task, ago(ctx.now, 31 * @day))

      assert :ok = run(ctx.now)

      assert event_ids() == []
    end

    test "an invalid batch_size falls back to the default", ctx do
      put_config(retention_days: 30, batch_size: 0)
      _old = event!(ctx.task, ago(ctx.now, 31 * @day))

      assert :ok = run(ctx.now)

      assert event_ids() == []
    end

    test "never touches audit_events", ctx do
      put_config(retention_days: 1)
      old = ago(ctx.now, 1_000 * @day)

      Repo.insert_all("audit_events", [%{action: "login_failed", metadata: %{}, inserted_at: old}])

      _event = event!(ctx.task, old)
      audit_count = Repo.aggregate("audit_events", :count)

      assert :ok = run(ctx.now)

      assert event_ids() == []
      assert Repo.aggregate("audit_events", :count) == audit_count
    end

    test "a board deleted before the run leaves nothing for it to delete", ctx do
      attach_telemetry(@event)
      _old = event!(ctx.task, ago(ctx.now, 31 * @day))
      Repo.delete!(ctx.board)

      assert :ok = run(ctx.now)

      assert_receive {:telemetry_event, @event, %{events: 0}, %{}}
      assert event_ids() == []
    end
  end

  describe "delete_events_before/2" do
    test "returns the number of events deleted and keeps the one at the cutoff", ctx do
      cutoff = ago(ctx.now, @day)
      for _ <- 1..3, do: event!(ctx.task, DateTime.add(cutoff, -1, :second))
      kept = event!(ctx.task, cutoff)

      assert Retention.delete_events_before(cutoff, 2) == 3
      assert event_ids() == [kept]
    end

    test "returns 0 on an empty table", ctx do
      assert Retention.delete_events_before(ctx.now, 10) == 0
    end
  end

  describe "agent sessions" do
    test "Retention deletes sessions past the Silent threshold and keeps newer ones", ctx do
      edge = ago(ctx.now, silent_seconds())
      live = seed(ctx.token, 1, ctx.now)
      at_edge = seed(ctx.token, 2, edge)
      _stale = seed(ctx.token, 3, DateTime.add(edge, -1, :microsecond))

      assert :ok = run(ctx.now)

      assert AgentSession |> Repo.all() |> Enum.map(& &1.id) |> Enum.sort() ==
               Enum.sort([live.id, at_edge.id])

      board_id = ctx.board.id

      assert_receive {:agent_event,
                      %{kind: :session_swept, board_id: ^board_id, agent_name: "A3"}}

      refute_receive {:agent_event, _}
    end

    test "with no stale rows deletes nothing and broadcasts nothing", ctx do
      seed(ctx.token, 1, ctx.now)

      assert :ok = run(ctx.now)
      assert Repo.aggregate(AgentSession, :count) == 1
      refute_receive {:agent_event, _}
    end
  end

  describe "telemetry" do
    test "Retention emits retention_swept with events and sessions counts", ctx do
      attach_telemetry(@event)
      for _ <- 1..2, do: event!(ctx.task, ago(ctx.now, 31 * @day))
      _fresh = event!(ctx.task, ctx.now)
      _stale = seed(ctx.token, 1, ago(ctx.now, silent_seconds() + 60))
      _live = seed(ctx.token, 2, ctx.now)

      assert :ok = run(ctx.now)

      assert_receive {:telemetry_event, @event, measurements, metadata}
      assert measurements == %{events: 2, sessions: 1}
      assert metadata == %{}
    end

    test "Retention on empty tables reports zero events and zero sessions", ctx do
      attach_telemetry(@event)

      assert :ok = run(ctx.now)

      assert_receive {:telemetry_event, @event, %{events: 0, sessions: 0}, %{}}
    end
  end

  describe "overlapping runs" do
    # Under the shared SQL sandbox both runs use one connection, so their
    # batches interleave but their transactions never contend: this checks
    # that each row is deleted and counted once across interleaved batches,
    # not the FOR UPDATE SKIP LOCKED path between two real connections.
    test "Two Retention runs at once delete each row once", ctx do
      put_config(retention_days: 30, batch_size: 2)
      attach_telemetry(@event, any_process: true)
      for _ <- 1..7, do: event!(ctx.task, ago(ctx.now, 31 * @day))
      for n <- 1..3, do: seed(ctx.token, n, ago(ctx.now, silent_seconds() + 60))

      [:ok, :ok] =
        1..2
        |> Enum.map(fn _ -> Task.async(fn -> run(ctx.now) end) end)
        |> Task.await_many()

      assert_receive {:telemetry_event, @event, first, %{}}
      assert_receive {:telemetry_event, @event, second, %{}}
      assert first.events + second.events == 7
      assert first.sessions + second.sessions == 3
      assert event_ids() == []
      assert Repo.aggregate(AgentSession, :count) == 0
    end
  end

  test "runs without a now argument" do
    assert :ok = perform_job(Retention, %{})
  end

  test "an invalid now argument falls back to the current time" do
    assert :ok = perform_job(Retention, %{"now" => "not a time"})
  end

  describe "cron configuration" do
    defp crontab do
      plugins = :kanban |> Application.fetch_env!(Oban) |> Keyword.fetch!(:plugins)
      {Oban.Plugins.Cron, opts} = List.keyfind(plugins, Oban.Plugins.Cron, 0)
      Keyword.fetch!(opts, :crontab)
    end

    test "The Oban crontab schedules Kanban.AgentActivity.Retention and no separate session job" do
      workers = Enum.map(crontab(), &elem(&1, 1))

      assert {"*/5 * * * *", Retention} in crontab()
      assert Enum.count(workers, &(&1 == Retention)) == 1

      other_agent_jobs =
        Enum.filter(workers, fn worker ->
          name = inspect(worker)

          worker != Retention and
            (String.starts_with?(name, "Kanban.AgentActivity.") or name =~ ~r/Session|Stale/)
        end)

      assert other_agent_jobs == []
    end

    test "the worker runs on the maintenance queue" do
      assert Retention.__opts__()[:queue] == :maintenance
    end

    test "config sets a 30-day retention" do
      assert Application.fetch_env!(:kanban, Retention)[:retention_days] == 30
    end
  end
end
