defmodule Kanban.AgentActivityTest do
  # Not async: the telemetry handler is global and the PubSub refutes must
  # not see another test's board.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.AgentWorkflowHelpers, only: [valid_complete_params: 0]
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Notifications.AgentWaitingWorker
  alias Kanban.Notifications.Notification
  alias Kanban.Tasks
  alias Kanban.Tasks.ClaimRelease
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim
  alias Kanban.Tasks.TaskHistory

  @event [:kanban, :api, :agent_activity_recorded]
  @old_signal ~U[2020-01-01 00:00:00.000000Z]

  setup do
    owner = user_fixture()
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    task = task_fixture(cols["Ready"])

    {:ok, claimed, _hook} = Tasks.claim_next_task([], owner, board.id, task.identifier)
    age_signal(claimed)

    %{owner: owner, board: board, cols: cols, task: claimed, claim_id: claimed.claim_id}
  end

  defp age_signal(task) do
    {1, _} =
      from(t in Task, where: t.id == ^task.id)
      |> Repo.update_all(set: [last_signal_at: @old_signal])
  end

  defp fresh(task) do
    from(t in Task, where: t.id == ^task.id, preload: :column)
    |> Repo.one!()
  end

  defp history_count(task) do
    from(h in TaskHistory, where: h.task_id == ^task.id)
    |> Repo.aggregate(:count)
  end

  defp unclaim(ctx) do
    {:ok, _} = ctx.task |> fresh() |> Tasks.unclaim_task(ctx.owner, nil)
  end

  defp record_stale(user, stale, params) do
    user
    |> Scope.for_user()
    |> AgentActivity.record_events(stale, params)
  end

  defp heartbeat(claim_id, extra \\ %{}) do
    Map.merge(%{"claim_id" => claim_id, "events" => [%{"step" => "heartbeat"}]}, extra)
  end

  defp record(user, task, params), do: record_stale(user, fresh(task), params)

  # The fixtures send emails to the test process; drop them so a refute
  # sees only what the report sends.
  defp drain_mailbox do
    receive do
      _ -> drain_mailbox()
    after
      0 -> :ok
    end
  end

  defp invalid(user, task, params) do
    assert {:error, {:invalid_event, errors}} = record(user, task, params)
    errors
  end

  describe "record_events/3 for the claim holder" do
    test "accepts a heartbeat from the claim holder and moves last_signal_at", ctx do
      before = DateTime.utc_now()

      assert {:ok, %{accepted: 1, directive: nil}} =
               record(ctx.owner, ctx.task, heartbeat(ctx.claim_id))

      signal = fresh(ctx.task).last_signal_at
      assert DateTime.compare(signal, before) != :lt
      assert DateTime.compare(signal, DateTime.utc_now()) != :gt
    end

    test "uses the server's receive time, never the client's at", ctx do
      params =
        heartbeat(ctx.claim_id, %{
          "events" => [%{"step" => "heartbeat", "at" => "2030-01-01T00:00:00Z"}]
        })

      assert {:ok, _} = record(ctx.owner, ctx.task, params)
      assert fresh(ctx.task).last_signal_at.year < 2030
    end

    test "never moves last_signal_at backwards", ctx do
      later = DateTime.add(DateTime.utc_now(), 3600, :second)

      {1, _} =
        from(t in Task, where: t.id == ^ctx.task.id)
        |> Repo.update_all(set: [last_signal_at: later])

      assert {:ok, _} = record(ctx.owner, ctx.task, heartbeat(ctx.claim_id))
      assert DateTime.compare(fresh(ctx.task).last_signal_at, later) == :eq
    end

    test "accepts 20 events and counts them", ctx do
      events = List.duplicate(%{"step" => "heartbeat"}, 20)

      assert {:ok, %{accepted: 20}} =
               record(ctx.owner, ctx.task, heartbeat(ctx.claim_id, %{"events" => events}))
    end

    test "accepts a different agent_name with the right claim_id", ctx do
      params = heartbeat(ctx.claim_id, %{"agent_name" => "Some other subagent"})
      assert {:ok, %{accepted: 1}} = record(ctx.owner, ctx.task, params)
    end

    test "accepts a heartbeat on a task in Review", ctx do
      {1, _} =
        from(t in Task, where: t.id == ^ctx.task.id)
        |> Repo.update_all(set: [column_id: ctx.cols["Review"].id])

      assert {:ok, %{accepted: 1}} = record(ctx.owner, ctx.task, heartbeat(ctx.claim_id))
    end

    test "ignores unknown fields and stores nothing from the body", ctx do
      params =
        heartbeat(ctx.claim_id, %{
          "foo" => "bar",
          "client" => %{"plugin" => "stride", "version" => "1.94.0"},
          "events" => [%{"step" => "heartbeat", "extra" => true}]
        })

      assert {:ok, %{accepted: 1}} = record(ctx.owner, ctx.task, params)
    end
  end

  describe "record_events/3 side effects" do
    test "leaves updated_at unchanged", ctx do
      # An old updated_at, so a write that bumps it within this second still fails.
      {1, _} =
        from(t in Task, where: t.id == ^ctx.task.id)
        |> Repo.update_all(set: [updated_at: ~N[2020-01-01 00:00:00]])

      before = fresh(ctx.task)

      assert {:ok, _} = record(ctx.owner, ctx.task, heartbeat(ctx.claim_id))

      after_report = fresh(ctx.task)
      assert after_report.updated_at == before.updated_at
      assert after_report.last_signal_at != before.last_signal_at
    end

    test "sends no board broadcast and writes no history row", ctx do
      # Heard from since its claim: the first signal of a claim tells the apps.
      ctx.task
      |> Ecto.Changeset.change(
        claimed_at: DateTime.utc_now(:second) |> DateTime.add(-1, :hour),
        last_signal_at: DateTime.utc_now() |> DateTime.add(-1, :minute)
      )
      |> Repo.update!()

      drain_mailbox()
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")
      Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{ctx.board.id}")
      history = history_count(ctx.task)

      assert {:ok, _} = record(ctx.owner, ctx.task, heartbeat(ctx.claim_id))

      refute_receive _, 100

      assert history_count(ctx.task) == history
    end

    test "emits agent_activity_recorded without names", ctx do
      attach_telemetry([@event])
      params = heartbeat(ctx.claim_id, %{"agent_name" => "Secret Agent Name"})

      assert {:ok, _} = record(ctx.owner, ctx.task, params)

      assert_receive {:telemetry_event, @event, %{count: 1}, metadata}
      assert metadata == %{step: :heartbeat, state: :none}
    end

    test "emits nothing for a refused report", ctx do
      attach_telemetry([@event])

      assert {:error, :not_claim_holder} = record(ctx.owner, ctx.task, heartbeat(nil))

      refute_receive {:telemetry_event, @event, _, _}
    end
  end

  describe "record_events/4 a quiet agent heard again (W3441)" do
    setup ctx do
      Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{ctx.board.id}")
      %{now: DateTime.utc_now()}
    end

    # Its last signal came `seconds` before `now`, or never, for nil.
    defp last_heard(task, now, seconds, attrs \\ %{}) do
      fields = %{
        claimed_at: now |> DateTime.add(-3, :hour) |> DateTime.truncate(:second),
        last_signal_at: seconds && DateTime.add(now, -seconds, :second)
      }

      task |> fresh() |> Ecto.Changeset.change(Map.merge(fields, attrs)) |> Repo.update!()
      drain_mailbox()
    end

    defp heartbeat_at(ctx, now),
      do: assert({:ok, _} = record_at(ctx.owner, ctx.task, heartbeat(ctx.claim_id), now))

    defp limit, do: Kanban.Agents.signal_thresholds().active_minutes * 60

    test "a heartbeat after three quiet minutes broadcasts", ctx do
      last_heard(ctx.task, ctx.now, 180)
      heartbeat_at(ctx, ctx.now)

      assert_received {:agent_event, %{kind: :heard} = event}
      assert event.task_id == ctx.task.id
      refute_received {:agent_event, _}

      # Ids only, and the agent's name: no step, title or report text goes on the topic.
      assert event |> Map.keys() |> Enum.sort() == [:agent_name, :at, :board_id, :kind, :task_id]
    end

    test "a heartbeat after one minute does not broadcast", ctx do
      last_heard(ctx.task, ctx.now, 60)
      heartbeat_at(ctx, ctx.now)
      refute_received {:agent_event, _}
    end

    test "heartbeats a minute apart never broadcast", ctx do
      last_heard(ctx.task, ctx.now, 60)
      for minute <- 0..5, do: heartbeat_at(ctx, DateTime.add(ctx.now, minute, :minute))
      refute_received {:agent_event, _}
    end

    test "a heartbeat that ends Silent still broadcasts once", ctx do
      for seconds <- [30 * 60 + 1, 50 * 60] do
        last_heard(ctx.task, ctx.now, seconds)
        heartbeat_at(ctx, ctx.now)
        assert_received {:agent_event, %{kind: :heard}}

        heartbeat_at(ctx, DateTime.add(ctx.now, 1, :second))
        refute_received {:agent_event, _}
      end
    end

    # Edge case: a claim that never sent a signal, Stuck or not.
    test "the first signal of a claim still broadcasts once", ctx do
      last_heard(ctx.task, ctx.now, nil)
      heartbeat_at(ctx, ctx.now)
      assert_received {:agent_event, %{kind: :heard}}

      heartbeat_at(ctx, DateTime.add(ctx.now, 1, :second))
      refute_received {:agent_event, _}
    end

    # Edge case: exactly at the active limit.
    test "a signal at exactly two minutes counts as active", ctx do
      last_heard(ctx.task, ctx.now, limit())
      heartbeat_at(ctx, ctx.now)
      refute_received {:agent_event, _}
    end

    test "a signal one second inside the limit does not broadcast", ctx do
      last_heard(ctx.task, ctx.now, limit() - 1)
      heartbeat_at(ctx, ctx.now)
      refute_received {:agent_event, _}
    end

    test "a signal one second over the limit broadcasts", ctx do
      last_heard(ctx.task, ctx.now, limit() + 1)
      heartbeat_at(ctx, ctx.now)
      assert_received {:agent_event, %{kind: :heard}}
    end

    test "the limit is the configured one", ctx do
      previous = Application.fetch_env!(:kanban, Kanban.Agents)
      on_exit(fn -> Application.put_env(:kanban, Kanban.Agents, previous) end)
      Application.put_env(:kanban, Kanban.Agents, Keyword.put(previous, :active_minutes, 5))

      last_heard(ctx.task, ctx.now, 300)
      heartbeat_at(ctx, ctx.now)
      refute_received {:agent_event, _}

      last_heard(ctx.task, ctx.now, 301)
      heartbeat_at(ctx, ctx.now)
      assert_received {:agent_event, %{kind: :heard}}
    end

    test "a heartbeat while the agent waits for its user changes no light and sends none", ctx do
      wait = %{
        user_wait_kind: :question,
        user_wait_started_at: DateTime.add(ctx.now, -5, :minute)
      }

      last_heard(ctx.task, ctx.now, 180, wait)
      heartbeat_at(ctx, ctx.now)
      refute_received {:agent_event, _}
    end
  end

  describe "record_events/3 claim-holder check" do
    test "refuses a missing, zero, negative or other task's claim_id as not_claim_holder", ctx do
      other = task_fixture(ctx.cols["Ready"])
      {:ok, other_claim, _} = Tasks.claim_next_task([], ctx.owner, ctx.board.id, other.identifier)

      for claim_id <- [nil, 0, -1, other_claim.claim_id] do
        assert {:error, :not_claim_holder} =
                 record(ctx.owner, ctx.task, heartbeat(claim_id)),
               "claim_id #{inspect(claim_id)}"
      end

      assert {:error, :not_claim_holder} =
               record(ctx.owner, ctx.task, %{"events" => [%{"step" => "heartbeat"}]})
    end

    test "refuses an earlier claim_id as not_claim_holder", ctx do
      unclaim(ctx)
      {:ok, _again, _} = Tasks.claim_next_task([], ctx.owner, ctx.board.id, ctx.task.identifier)

      assert {:error, :not_claim_holder} = record(ctx.owner, ctx.task, heartbeat(ctx.claim_id))
    end

    test "refuses a heartbeat after unclaim as claim_released", ctx do
      unclaim(ctx)

      assert {:error, :claim_released} = record(ctx.owner, ctx.task, heartbeat(ctx.claim_id))
    end

    test "refuses a released claim as claim_released", ctx do
      assert [_] = ClaimRelease.release(ctx.owner.id, [ctx.board.id])

      assert {:error, :claim_released} = record(ctx.owner, ctx.task, heartbeat(ctx.claim_id))
    end

    test "refuses a completed task in Done as claim_released", ctx do
      {1, _} =
        from(t in Task, where: t.id == ^ctx.task.id)
        |> Repo.update_all(set: [status: :completed, column_id: ctx.cols["Done"].id])

      assert {:error, :claim_released} = record(ctx.owner, ctx.task, heartbeat(ctx.claim_id))
    end

    test "refuses a task moved out of Doing and Review as claim_released", ctx do
      {1, _} =
        from(t in Task, where: t.id == ^ctx.task.id)
        |> Repo.update_all(set: [column_id: ctx.cols["Ready"].id])

      assert {:error, :claim_released} = record(ctx.owner, ctx.task, heartbeat(ctx.claim_id))
    end

    test "refuses a completed task still in Review as claim_released", ctx do
      {1, _} =
        from(t in Task, where: t.id == ^ctx.task.id)
        |> Repo.update_all(set: [status: :completed, column_id: ctx.cols["Review"].id])

      assert {:error, :claim_released} = record(ctx.owner, ctx.task, heartbeat(ctx.claim_id))
    end

    test "refuses another user's report with the holder's claim_id as not_claim_holder", ctx do
      member = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, member, :modify, ctx.owner)

      assert {:error, :not_claim_holder} = record(member, ctx.task, heartbeat(ctx.claim_id))
    end

    test "refuses a read-only member or a user without access as not_authorized_write", ctx do
      reader = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, reader, :read_only, ctx.owner)

      assert {:error, :not_authorized_write} = record(reader, ctx.task, heartbeat(ctx.claim_id))

      assert {:error, :not_authorized_write} =
               record(user_fixture(), ctx.task, heartbeat(ctx.claim_id))
    end

    test "answers with the task's state when the claim ends between the check and the write",
         ctx do
      # The struct read before the claim ended still passes the check, so the
      # write is what finds the claim gone.
      stale = fresh(ctx.task)

      {1, _} =
        from(t in Task, where: t.id == ^stale.id)
        |> Repo.update_all(set: [assigned_to_id: nil, claimed_at: nil, status: :open])

      assert {:error, :claim_released} =
               record_stale(ctx.owner, stale, heartbeat(ctx.claim_id))

      assert fresh(ctx.task).last_signal_at == @old_signal
    end

    test "a reclaim between the check and the write refuses as not_claim_holder", ctx do
      stale = fresh(ctx.task)
      {:ok, _} = Tasks.unclaim_task(stale, ctx.owner, nil)
      {:ok, _again, _} = Tasks.claim_next_task([], ctx.owner, ctx.board.id, ctx.task.identifier)

      assert {:error, :not_claim_holder} =
               record_stale(ctx.owner, stale, heartbeat(ctx.claim_id))
    end
  end

  describe "record_events/4 claim extension and expiry" do
    defp set_expiry(task, expires_at) do
      {1, _} =
        from(t in Task, where: t.id == ^task.id)
        |> Repo.update_all(set: [claim_expires_at: expires_at])
    end

    defp record_at(user, task, params, now) do
      user
      |> Scope.for_user()
      |> AgentActivity.record_events(fresh(task), params, now: now)
    end

    defp duration, do: Tasks.AgentWorkflow.claim_duration_seconds()

    test "the claim lasts 60 minutes", _ctx do
      assert duration() == 60 * 60
    end

    test "extends claim_expires_at by 60 minutes on a heartbeat", ctx do
      now = DateTime.utc_now()
      set_expiry(ctx.task, DateTime.add(now, 5 * 60, :second) |> DateTime.truncate(:second))

      assert {:ok, %{accepted: 1}} = record_at(ctx.owner, ctx.task, heartbeat(ctx.claim_id), now)

      expected = now |> DateTime.truncate(:second) |> DateTime.add(duration(), :second)
      assert fresh(ctx.task).claim_expires_at == expected
      assert fresh(ctx.task).last_signal_at == now
    end

    test "heartbeat at the exact expiry instant", ctx do
      expires = DateTime.utc_now() |> DateTime.add(5 * 60, :second) |> DateTime.truncate(:second)

      # At the expiry second the claim query does not yet free the task
      # (claim_expires_at < now), so the heartbeat is still accepted.
      for now <- [expires, DateTime.add(expires, 500, :millisecond)] do
        set_expiry(ctx.task, expires)

        assert {:ok, _} = record_at(ctx.owner, ctx.task, heartbeat(ctx.claim_id), now)
        assert fresh(ctx.task).claim_expires_at == DateTime.add(expires, duration(), :second)
      end

      set_expiry(ctx.task, expires)
      age_signal(ctx.task)
      one_second_later = DateTime.add(expires, 1, :second)

      assert {:error, :claim_expired} =
               record_at(ctx.owner, ctx.task, heartbeat(ctx.claim_id), one_second_later)

      assert fresh(ctx.task).claim_expires_at == expires
      assert fresh(ctx.task).last_signal_at == @old_signal
    end

    test "refuses a heartbeat after expiry as claim_expired and changes nothing", ctx do
      expired = DateTime.utc_now() |> DateTime.add(-60, :second) |> DateTime.truncate(:second)
      set_expiry(ctx.task, expired)
      before = fresh(ctx.task)
      attach_telemetry([@event])

      assert {:error, :claim_expired} = record(ctx.owner, ctx.task, heartbeat(ctx.claim_id))

      after_report = fresh(ctx.task)
      assert after_report.claim_expires_at == expired
      assert after_report.last_signal_at == @old_signal
      assert after_report.updated_at == before.updated_at
      refute_receive {:telemetry_event, @event, _, _}
    end

    test "refuses as claim_expired when the claim expires between the check and the write",
         ctx do
      # The struct read before the expiry still passes the check, so the SQL
      # guard is what refuses the write.
      stale = fresh(ctx.task)
      expired = DateTime.utc_now() |> DateTime.add(-60, :second) |> DateTime.truncate(:second)
      set_expiry(ctx.task, expired)

      assert {:error, :claim_expired} = record_stale(ctx.owner, stale, heartbeat(ctx.claim_id))
      assert fresh(ctx.task).claim_expires_at == expired
      assert fresh(ctx.task).last_signal_at == @old_signal
    end

    test "answers not_claim_holder after another agent reclaims", ctx do
      expire_and_reopen(ctx)

      {:ok, again, _} =
        Tasks.claim_next_task([], ctx.owner, ctx.board.id, ctx.task.identifier, "Other agent")

      assert {:error, :not_claim_holder} = record(ctx.owner, ctx.task, heartbeat(ctx.claim_id))
      assert {:ok, _} = record(ctx.owner, ctx.task, heartbeat(again.claim_id))

      # Once the new claim has expired too, the old claim_id is still not
      # the holder, and only the new one is told its claim expired.
      set_expiry(ctx.task, :second |> DateTime.utc_now() |> DateTime.add(-60, :second))
      assert {:error, :not_claim_holder} = record(ctx.owner, ctx.task, heartbeat(ctx.claim_id))
      assert {:error, :claim_expired} = record(ctx.owner, ctx.task, heartbeat(again.claim_id))
    end

    test "a heartbeat racing a reclaim leaves one holder", ctx do
      # The earlier holder read the task after its claim expired, then the
      # reclaim landed before its report: the stale claim_id is answered
      # not_claim_holder, not claim_expired.
      expire_and_reopen(ctx)
      stale = fresh(ctx.task)

      {:ok, again, _} =
        Tasks.claim_next_task([], ctx.owner, ctx.board.id, ctx.task.identifier, "Other agent")

      claimed = fresh(ctx.task)

      # The earlier holder's report, from a struct read before the reclaim,
      # neither moves the new claim's expiry nor its signal.
      assert {:error, :not_claim_holder} =
               record_stale(ctx.owner, stale, heartbeat(ctx.claim_id))

      after_race = fresh(ctx.task)
      assert TaskClaim.latest_id(ctx.task.id) == again.claim_id
      assert after_race.claimed_by_agent == "Other agent"
      assert after_race.claim_expires_at == claimed.claim_expires_at
      assert after_race.last_signal_at == claimed.last_signal_at
    end

    test "extends the claim on a task in Review", ctx do
      {1, _} =
        from(t in Task, where: t.id == ^ctx.task.id)
        |> Repo.update_all(set: [column_id: ctx.cols["Review"].id])

      # The claim made in setup already ends an hour from now, so start it
      # nearer for the extension to show.
      now = DateTime.utc_now()
      set_expiry(ctx.task, now |> DateTime.add(5 * 60, :second) |> DateTime.truncate(:second))

      assert {:ok, _} = record_at(ctx.owner, ctx.task, heartbeat(ctx.claim_id), now)

      assert fresh(ctx.task).claim_expires_at ==
               now |> DateTime.truncate(:second) |> DateTime.add(duration(), :second)
    end

    test "refuses as claim_expired a heartbeat written after the expiry it was received in",
         ctx do
      # Received in the expiry second, but the database clock at the write is
      # past it: the expiry sweep may already have reported the claim.
      expires = DateTime.utc_now() |> DateTime.add(-2, :second) |> DateTime.truncate(:second)
      set_expiry(ctx.task, expires)
      age_signal(ctx.task)
      received = DateTime.add(expires, 500, :millisecond)

      assert {:error, :claim_expired} =
               record_at(ctx.owner, ctx.task, heartbeat(ctx.claim_id), received)

      assert fresh(ctx.task).claim_expires_at == expires
      assert fresh(ctx.task).last_signal_at == @old_signal
    end

    test "refuses a report whose claim was replaced while the write waited", ctx do
      # A claim committed while the write waits on the row lock is invisible
      # to the latest-claim subquery, but its new claimed_at is not.
      stale = fresh(ctx.task)

      set_expiry(
        ctx.task,
        DateTime.utc_now() |> DateTime.add(5 * 60, :second) |> DateTime.truncate(:second)
      )

      before = fresh(ctx.task)

      {1, _} =
        from(t in Task, where: t.id == ^stale.id)
        |> Repo.update_all(set: [claimed_at: DateTime.add(stale.claimed_at, 1, :second)])

      assert {:error, _} = record_stale(ctx.owner, stale, heartbeat(ctx.claim_id))
      assert fresh(ctx.task).claim_expires_at == before.claim_expires_at
      assert fresh(ctx.task).last_signal_at == before.last_signal_at
    end

    test "two sessions on one claim never move the expiry backwards", ctx do
      now = DateTime.utc_now()
      later = DateTime.add(now, 30, :second)

      assert {:ok, _} = record_at(ctx.owner, ctx.task, heartbeat(ctx.claim_id), later)
      assert {:ok, _} = record_at(ctx.owner, ctx.task, heartbeat(ctx.claim_id), now)

      assert fresh(ctx.task).claim_expires_at ==
               later |> DateTime.truncate(:second) |> DateTime.add(duration(), :second)
    end

    # An expired claim left in Ready, as the claim query finds it free.
    defp expire_and_reopen(ctx) do
      expired = DateTime.utc_now() |> DateTime.add(-60, :second) |> DateTime.truncate(:second)

      {1, _} =
        from(t in Task, where: t.id == ^ctx.task.id)
        |> Repo.update_all(set: [claim_expires_at: expired, column_id: ctx.cols["Ready"].id])
    end
  end

  describe "record_events/3 validation" do
    test "refuses a hook field on a non-hook step or an unknown step as invalid_event", ctx do
      params =
        heartbeat(ctx.claim_id, %{
          "events" => [
            %{"step" => "explorer", "state" => "started", "attempt" => 1},
            %{"step" => "deploy", "state" => "started"},
            %{"step" => "heartbeat", "state" => "started"}
          ]
        })

      assert %{
               "events.0.attempt" => ["is only allowed on a hook step"],
               "events.1.step" => [
                 "must be one of heartbeat, user_wait, claim, before_doing, explorer, planner, implementation, reviewer, after_doing, complete, before_review, review_gate, after_review"
               ],
               "events.2.state" => ["must be empty for a heartbeat"]
             } = invalid(ctx.owner, ctx.task, params)

      assert fresh(ctx.task).last_signal_at == @old_signal

      assert %{"events.0.step" => ["can't be blank"]} =
               invalid(ctx.owner, ctx.task, heartbeat(ctx.claim_id, %{"events" => [%{}]}))

      assert %{"events.0" => ["must be an object"]} =
               invalid(ctx.owner, ctx.task, heartbeat(ctx.claim_id, %{"events" => ["heartbeat"]}))
    end

    test "refuses an empty and a 21-event list", ctx do
      message = ["must be a list of 1 to 20 events"]

      for events <- [[], List.duplicate(%{"step" => "heartbeat"}, 21), nil, "heartbeat"] do
        assert %{"events" => ^message} =
                 invalid(ctx.owner, ctx.task, heartbeat(ctx.claim_id, %{"events" => events}))
      end

      assert fresh(ctx.task).last_signal_at == @old_signal
    end

    test "refuses over-long agent_name and client fields, all in one answer", ctx do
      params =
        heartbeat(ctx.claim_id, %{
          "agent_name" => String.duplicate("a", 256),
          "client" => %{"plugin" => String.duplicate("p", 41), "version" => 7}
        })

      assert invalid(ctx.owner, ctx.task, params) == %{
               "agent_name" => ["must be a string of at most 255 characters"],
               "client.plugin" => ["must be a string of at most 40 characters"],
               "client.version" => ["must be a string of at most 40 characters"]
             }

      assert %{"client" => ["must be an object"]} =
               invalid(ctx.owner, ctx.task, heartbeat(ctx.claim_id, %{"client" => "stride"}))
    end

    test "accepts fields at their limits", ctx do
      params =
        heartbeat(ctx.claim_id, %{
          "agent_name" => String.duplicate("a", 255),
          "client" => %{
            "plugin" => String.duplicate("p", 40),
            "version" => String.duplicate("v", 40)
          }
        })

      assert {:ok, _} = record(ctx.owner, ctx.task, params)
    end

    test "counts field lengths in code points, as the OpenAPI maxLength does", ctx do
      # "e" plus a combining accent is one grapheme but two code points.
      combining = "é"

      params =
        heartbeat(ctx.claim_id, %{
          "agent_name" => String.duplicate(combining, 128),
          "client" => %{"plugin" => String.duplicate(combining, 21)}
        })

      assert {:error, {:invalid_event, errors}} = record(ctx.owner, ctx.task, params)
      assert Map.keys(errors) |> Enum.sort() == ["agent_name", "client.plugin"]

      at_limit = heartbeat(ctx.claim_id, %{"client" => %{"plugin" => String.duplicate("é", 40)}})
      assert {:ok, _} = record(ctx.owner, ctx.task, at_limit)
    end

    test "refuses a JSON array body as a body error", ctx do
      params = %{"_json" => [heartbeat(ctx.claim_id)]}

      assert {:error, {:invalid_event, %{"body" => ["must be a JSON object"]}}} =
               record(ctx.owner, ctx.task, params)
    end

    test "refuses a claim_id that is not an integer", ctx do
      for claim_id <- [Integer.to_string(ctx.claim_id), 1.5, true, %{}] do
        assert %{"claim_id" => ["must be an integer"]} =
                 invalid(ctx.owner, ctx.task, heartbeat(claim_id))
      end
    end
  end

  describe "record_events/4 waits for the user" do
    defp started(kind, extra \\ %{}),
      do: Map.merge(%{"step" => "user_wait", "state" => "started", "kind" => kind}, extra)

    defp finished, do: %{"step" => "user_wait", "state" => "finished"}

    defp events(ctx, events), do: heartbeat(ctx.claim_id, %{"events" => events})

    defp record_wait(ctx, events), do: record(ctx.owner, ctx.task, events(ctx, events))

    # A start ten minutes ago, so a second one cannot land on the same time.
    defp start_earlier(ctx, kind) do
      earlier = DateTime.add(DateTime.utc_now(), -600, :second)
      assert {:ok, _} = record_at(ctx.owner, ctx.task, events(ctx, [started(kind)]), earlier)
      earlier
    end

    defp stored_events(ctx) do
      ctx.owner |> Scope.for_user() |> AgentActivity.list_for_task(fresh(ctx.task))
    end

    defp wait_of(task) do
      %Task{user_wait_kind: kind, user_wait_started_at: at} = fresh(task)
      {kind, at}
    end

    test "a waiting report stores the kind and the time, and its end clears them", ctx do
      for kind <- [:permission, :question] do
        now = DateTime.utc_now()

        assert {:ok, %{accepted: 1, directive: nil}} =
                 record_at(ctx.owner, ctx.task, events(ctx, [started(to_string(kind))]), now)

        assert wait_of(ctx.task) == {kind, now}
        assert fresh(ctx.task).last_signal_at == now

        assert {:ok, %{accepted: 1}} = record_wait(ctx, [finished()])
        assert wait_of(ctx.task) == {nil, nil}
      end
    end

    test "a second start keeps the first start time", ctx do
      earlier = start_earlier(ctx, "permission")

      assert {:ok, _} = record_wait(ctx, [started("permission")])
      assert wait_of(ctx.task) == {:permission, earlier}

      assert {:ok, _} = record_wait(ctx, [started("question")])
      assert wait_of(ctx.task) == {:question, earlier}
    end

    defp notices, do: all_enqueued(worker: AgentWaitingWorker)

    test "a waiting report schedules one job", ctx do
      Repo.delete_all(Notification)
      earlier = start_earlier(ctx, "permission")

      assert [job] = notices()
      assert job.args == %{"task_id" => ctx.task.id, "started_at" => DateTime.to_iso8601(earlier)}
      assert DateTime.diff(job.scheduled_at, earlier, :microsecond) == 120_000_000

      # The request that reports the wait tells no one itself.
      assert Repo.all(Notification) == []

      assert {:ok, _} = record_wait(ctx, [started("permission")])
      assert {:ok, _} = record_wait(ctx, [started("question")])
      assert {:ok, _} = record_wait(ctx, [started("permission"), started("question")])
      assert {:ok, _} = record_wait(ctx, [%{"step" => "heartbeat"}])
      assert [%{id: id}] = notices()
      assert id == job.id
    end

    test "each new wait schedules its own job", ctx do
      start_earlier(ctx, "question")
      assert {:ok, _} = record_wait(ctx, [finished(), started("question")])
      assert length(notices()) == 2

      assert {:ok, _} = record_wait(ctx, [finished()])
      assert length(notices()) == 2
    end

    test "a report that leaves no wait schedules no job", ctx do
      assert {:ok, _} = record_wait(ctx, [finished()])
      assert {:ok, _} = record_wait(ctx, [started("question"), finished()])
      assert {:ok, _} = record_wait(ctx, [%{"step" => "heartbeat"}])
      assert {:ok, _} = record_wait(ctx, [%{"step" => "planner", "state" => "started"}])

      stale = fresh(ctx.task)
      set_expiry(ctx.task, :second |> DateTime.utc_now() |> DateTime.add(-60))
      assert {:error, :claim_expired} = record_wait(ctx, [started("question")])

      assert {:error, :claim_expired} =
               record_stale(ctx.owner, stale, events(ctx, [started("question")]))

      assert notices() == []
    end

    test "an unknown kind is refused and nothing is stored", ctx do
      for kind <- ["coffee", "Permission", "", 1, ["question"]],
          state <- ["started", "finished"] do
        event = %{started(kind) | "state" => state}

        assert %{"events.0.kind" => ["must be one of permission, question"]} ==
                 invalid(ctx.owner, ctx.task, events(ctx, [event]))
      end

      assert %{"events.0.kind" => ["can't be blank"]} ==
               invalid(ctx.owner, ctx.task, events(ctx, [started(nil)]))

      assert wait_of(ctx.task) == {nil, nil}
      assert fresh(ctx.task).last_signal_at == @old_signal
    end

    test "an end with no wait on is accepted and changes nothing", ctx do
      assert {:ok, %{accepted: 1}} = record_wait(ctx, [finished()])
      assert wait_of(ctx.task) == {nil, nil}
    end

    test "a heartbeat during a wait does not end it", ctx do
      earlier = start_earlier(ctx, "question")

      assert {:ok, _} = record_wait(ctx, [%{"step" => "heartbeat"}])
      assert wait_of(ctx.task) == {:question, earlier}

      assert {:ok, _} = record_wait(ctx, [%{"step" => "explorer", "state" => "finished"}])
      assert wait_of(ctx.task) == {:question, earlier}
    end

    test "a start and an end in one report leave no wait", ctx do
      assert {:ok, %{accepted: 2}} = record_wait(ctx, [started("question"), finished()])
      assert wait_of(ctx.task) == {nil, nil}
    end

    test "an end and a start in one report begin a new wait", ctx do
      earlier = start_earlier(ctx, "question")

      assert {:ok, %{accepted: 2}} = record_wait(ctx, [finished(), started("permission")])

      assert {:permission, at} = wait_of(ctx.task)
      assert DateTime.after?(at, earlier)
    end

    test "a waiting report on an expired claim is refused", ctx do
      a_minute_ago = :second |> DateTime.utc_now() |> DateTime.add(-60, :second)
      set_expiry(ctx.task, a_minute_ago)

      assert {:error, :claim_expired} = record_wait(ctx, [started("question")])
      assert wait_of(ctx.task) == {nil, nil}
    end

    test "a waiting report from anyone but the claim holder is refused", ctx do
      other = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, other, :modify, ctx.owner)
      params = events(ctx, [started("question")])

      assert {:error, :not_claim_holder} = record(other, ctx.task, params)

      assert {:error, :not_claim_holder} =
               record(ctx.owner, ctx.task, Map.delete(params, "claim_id"))

      assert wait_of(ctx.task) == {nil, nil}
    end

    test "a prompt text in the report is never stored", ctx do
      attach_telemetry([@event])
      secret = "rm -rf the-secret-path"

      extra =
        Map.new(
          ~w(prompt text command tool_name reason failed_command output),
          &{&1, secret}
        )

      assert {:ok, %{accepted: 1}} = record_wait(ctx, [started("permission", extra)])

      assert {:permission, _at} = wait_of(ctx.task)
      refute inspect(fresh(ctx.task), limit: :infinity) =~ secret
      assert stored_events(ctx) == []

      assert_receive {:telemetry_event, @event, %{count: 1}, metadata}
      assert metadata == %{step: :user_wait, state: :started}
    end

    test "a waiting report on a task in Review stores nothing", ctx do
      {1, _} =
        from(t in Task, where: t.id == ^ctx.task.id)
        |> Repo.update_all(set: [column_id: ctx.cols["Review"].id])

      assert {:ok, %{accepted: 1}} = record_wait(ctx, [started("question")])

      assert wait_of(ctx.task) == {nil, nil}
      assert notices() == []
      assert fresh(ctx.task).last_signal_at != @old_signal
    end

    test "a report read before the task left Doing stores no wait", ctx do
      stale = fresh(ctx.task)
      {:ok, _} = Tasks.move_task(stale, ctx.cols["Review"], 0)

      assert {:ok, _} = record_stale(ctx.owner, stale, events(ctx, [started("question")]))
      assert wait_of(ctx.task) == {nil, nil}
    end

    test "a wait beside a step event stores both", ctx do
      step = %{"step" => "planner", "state" => "started"}
      assert {:ok, %{accepted: 2}} = record_wait(ctx, [step, started("question")])

      assert {:question, _at} = wait_of(ctx.task)

      assert [%{step: "planner"}] = stored_events(ctx)
    end

    # Each struct is read before the wait starts, as a request that raced it reads it.
    test "completing, releasing and claiming again each clear the wait", ctx do
      claim_again = fn ->
        {:ok, claimed, _} =
          Tasks.claim_next_task([], ctx.owner, ctx.board.id, ctx.task.identifier)

        %{ctx | claim_id: claimed.claim_id}
      end

      before_wait = fresh(ctx.task)
      start_earlier(ctx, "question")
      {:ok, _} = Tasks.unclaim_task(before_wait, ctx.owner, nil)
      assert wait_of(ctx.task) == {nil, nil}

      # A wait left on a task in Ready, which no other write does today.
      {1, _} =
        from(t in Task, where: t.id == ^ctx.task.id)
        |> Repo.update_all(set: [user_wait_kind: :question, user_wait_started_at: @old_signal])

      ctx = claim_again.()
      assert wait_of(ctx.task) == {nil, nil}

      before_wait = fresh(ctx.task)
      start_earlier(ctx, "permission")

      {:ok, _, _} =
        Tasks.complete_task(before_wait, ctx.owner, valid_complete_params(), "Test Agent")

      assert wait_of(ctx.task) == {nil, nil}
    end
  end

  describe "record_events/4 the claim while the agent waits for the user" do
    setup do
      %{now: DateTime.utc_now()}
    end

    defp seconds(at, seconds), do: DateTime.add(at, seconds, :second)
    defp to_second(at), do: DateTime.truncate(at, :second)
    defp four_hours_after(at), do: at |> to_second() |> seconds(4 * 60 * 60)
    defp an_hour_after(at), do: at |> to_second() |> seconds(60 * 60)
    defp claim_end(ctx), do: fresh(ctx.task).claim_expires_at

    # The seconds by which the claim ends later than an hour after the test began.
    defp past_an_hour(ctx), do: ctx |> claim_end() |> DateTime.diff(an_hour_after(ctx.now))

    # The wait started at `at`; the claim the setup made is still held.
    defp start_at(ctx, at, kind \\ "question") do
      assert {:ok, _} = record_at(ctx.owner, ctx.task, events(ctx, [started(kind)]), at)
    end

    # The claim query looks for a task in Ready.
    defp put_in_ready(ctx) do
      {1, _} =
        from(t in Task, where: t.id == ^ctx.task.id)
        |> Repo.update_all(set: [column_id: ctx.cols["Ready"].id])
    end

    defp claim_as(ctx, agent),
      do: Tasks.claim_next_task([], ctx.owner, ctx.board.id, ctx.task.identifier, agent)

    test "a waiting claim lasts four hours" do
      assert Tasks.AgentWorkflow.waiting_claim_seconds() == 4 * 60 * 60
    end

    test "a waiting task is not handed out after 60 minutes", ctx do
      an_hour_ago = seconds(ctx.now, -61 * 60)
      start_at(ctx, an_hour_ago)
      assert claim_end(ctx) == four_hours_after(an_hour_ago)

      put_in_ready(ctx)
      assert {:error, :no_tasks_available} = claim_as(ctx, "Other agent")
      assert TaskClaim.latest_id(ctx.task.id) == ctx.claim_id
    end

    test "the claim holds at four hours and has run out one second later", ctx do
      start_at(ctx, ctx.now)
      last = four_hours_after(ctx.now)
      assert claim_end(ctx) == last

      report = &record_at(ctx.owner, ctx.task, heartbeat(ctx.claim_id), &1)
      assert {:ok, _} = report.(last)
      assert claim_end(ctx) == last
      assert {:error, :claim_expired} = last |> seconds(1) |> report.()
      assert claim_end(ctx) == last
    end

    test "an agent that never ends its wait loses the claim after four hours", ctx do
      started_at = seconds(ctx.now, -(4 * 60 * 60 + 2))
      start_at(ctx, started_at)
      assert claim_end(ctx) == four_hours_after(started_at)

      assert {:error, :claim_expired} = record_wait(ctx, [started("question")])
      assert {:error, :claim_expired} = record_wait(ctx, [finished()])

      put_in_ready(ctx)
      assert {:ok, claimed, _} = claim_as(ctx, "Other agent")
      assert claimed.claimed_by_agent == "Other agent"
      assert wait_of(ctx.task) == {nil, nil}
      assert {:error, :not_claim_holder} = record_wait(ctx, [started("question")])
    end

    test "a claim with no wait still runs out after 60 minutes", ctx do
      report = &record_at(ctx.owner, ctx.task, heartbeat(ctx.claim_id), &1)
      assert {:ok, _} = report.(ctx.now)

      last = an_hour_after(ctx.now)
      assert claim_end(ctx) == last
      assert {:error, :claim_expired} = last |> seconds(1) |> report.()
      assert claim_end(ctx) == last
    end

    test "a claim attempt while the wait ends gives the task to one agent only", ctx do
      race = fn ->
        [fn -> record_wait(ctx, [finished()]) end, fn -> claim_as(ctx, "Other agent") end]
        |> Enum.map(&Elixir.Task.async/1)
        |> Elixir.Task.await_many()
      end

      # The wait is on: the holder ends it and keeps the task.
      start_at(ctx, seconds(ctx.now, -61 * 60))
      assert [{:ok, _}, {:error, :no_tasks_available}] = race.()
      assert TaskClaim.latest_id(ctx.task.id) == ctx.claim_id
      assert past_an_hour(ctx) in 0..5

      # The four hours have passed and the task is in Ready: the claim gets it,
      # and the late end neither keeps the task nor moves the new claim's end.
      start_at(ctx, seconds(ctx.now, -(4 * 60 * 60 + 2)))
      put_in_ready(ctx)
      assert [{:error, _}, {:ok, claimed, _}] = race.()
      assert TaskClaim.latest_id(ctx.task.id) == claimed.claim_id
      assert fresh(ctx.task).claimed_by_agent == "Other agent"
      assert claim_end(ctx) == claimed.claim_expires_at
    end

    test "a heartbeat during a wait does not shorten the claim", ctx do
      # So far into the wait that 60 minutes from now is past its four hours:
      # nothing a helper reports may shorten the claim or push it on.
      for {ago, name} <- [{60, "early"}, {210 * 60, "late"}],
          event <- [%{"step" => "heartbeat"}, %{"step" => "explorer", "state" => "started"}] do
        assert {:ok, _} = record_wait(ctx, [finished()])
        started_at = seconds(ctx.now, -ago)
        start_at(ctx, started_at)

        assert {:ok, _} = record_wait(ctx, [event])
        assert claim_end(ctx) == four_hours_after(started_at), name
      end
    end

    test "a repeated start does not extend the four hours", ctx do
      started_at = seconds(ctx.now, -210 * 60)
      start_at(ctx, started_at)

      for kind <- ["question", "question", "permission"], minutes <- [90, 0] do
        start_at(ctx, seconds(ctx.now, -minutes * 60), kind)
        assert claim_end(ctx) == four_hours_after(started_at)
      end

      # Nor at the last moment of the four hours.
      last = four_hours_after(started_at)
      start_at(ctx, last)
      assert claim_end(ctx) == last
    end

    test "the end of a wait brings the claim back to 60 minutes from then", ctx do
      for ago <- [1, 239 * 60] do
        start_at(ctx, seconds(ctx.now, -ago))
        assert {:ok, _} = record_at(ctx.owner, ctx.task, events(ctx, [finished()]), ctx.now)
        assert claim_end(ctx) == an_hour_after(ctx.now)
      end
    end

    test "an end with no wait on does not shorten the claim", ctx do
      assert {:ok, _} = record_at(ctx.owner, ctx.task, heartbeat(ctx.claim_id), ctx.now)
      earlier = seconds(ctx.now, -600)

      for events <- [[finished()], [started("question"), finished()]] do
        assert {:ok, _} = record_at(ctx.owner, ctx.task, events(ctx, events), earlier)
        assert claim_end(ctx) == an_hour_after(ctx.now)
      end
    end

    test "a second wait gets its own four hours", ctx do
      start_at(ctx, seconds(ctx.now, -210 * 60))
      later = seconds(ctx.now, -60)
      assert {:ok, _} = record_at(ctx.owner, ctx.task, events(ctx, [finished()]), later)
      start_at(ctx, ctx.now)
      assert claim_end(ctx) == four_hours_after(ctx.now)
    end

    test "an end and a start in one report begin four new hours", ctx do
      start_at(ctx, seconds(ctx.now, -210 * 60))
      events = events(ctx, [finished(), started("permission")])
      assert {:ok, _} = record_at(ctx.owner, ctx.task, events, ctx.now)
      assert claim_end(ctx) == four_hours_after(ctx.now)
    end

    test "a wait stored with the claim's 60 minutes gets its four hours from the next heartbeat",
         ctx do
      start_at(ctx, ctx.now)
      set_expiry(ctx.task, an_hour_after(ctx.now))
      assert {:ok, _} = record(ctx.owner, ctx.task, heartbeat(ctx.claim_id))
      assert claim_end(ctx) == four_hours_after(ctx.now)
    end

    test "a waiting report on a task in Review keeps the 60 minutes", ctx do
      {:ok, _} = ctx.task |> fresh() |> Tasks.move_task(ctx.cols["Review"], 0)

      assert {:ok, _} =
               record_at(ctx.owner, ctx.task, events(ctx, [started("question")]), ctx.now)

      assert past_an_hour(ctx) in 0..5
    end

    test "completing the task brings the claim back, from a task read before the wait", ctx do
      before_wait = fresh(ctx.task)
      start_at(ctx, seconds(ctx.now, -60))

      assert {:ok, _, _} =
               Tasks.complete_task(before_wait, ctx.owner, valid_complete_params(), "Test Agent")

      assert wait_of(ctx.task) == {nil, nil}
      assert past_an_hour(ctx) in 0..5
    end

    test "a released task can be claimed at once", ctx do
      start_at(ctx, seconds(ctx.now, -60))
      unclaim(ctx)
      assert {claim_end(ctx), wait_of(ctx.task)} == {nil, {nil, nil}}

      member = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, member, :modify, ctx.owner)
      {:ok, theirs, _} = Tasks.claim_next_task([], member, ctx.board.id, ctx.task.identifier)

      theirs = %{ctx | owner: member, claim_id: theirs.claim_id}
      start_at(theirs, seconds(ctx.now, -60))
      assert claim_end(ctx) == ctx.now |> seconds(-60) |> four_hours_after()

      # The board's owner releases it while the member's agent waits.
      assert {:ok, _} =
               ctx.owner |> Scope.for_user() |> Tasks.release_task_as_owner(fresh(ctx.task))

      assert {:ok, claimed, _} = claim_as(ctx, "Other agent")
      assert claimed.claimed_by_agent == "Other agent"
      assert past_an_hour(ctx) in 0..5
    end
  end

  describe "TaskClaim.latest_id/1" do
    test "is nil for a task never claimed and the newest claim after a reclaim", ctx do
      assert TaskClaim.latest_id(task_fixture(ctx.cols["Ready"]).id) == nil
      assert TaskClaim.latest_id(ctx.task.id) == ctx.claim_id

      unclaim(ctx)
      {:ok, again, _} = Tasks.claim_next_task([], ctx.owner, ctx.board.id, ctx.task.identifier)

      assert TaskClaim.latest_id(ctx.task.id) == again.claim_id
      assert again.claim_id > ctx.claim_id
    end
  end
end
