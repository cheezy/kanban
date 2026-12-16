defmodule Kanban.AgentActivityTest do
  # Not async: the telemetry handler is global and the PubSub refutes must
  # not see another test's board.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.Boards
  alias Kanban.Columns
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

  describe "record_events/3 validation" do
    test "refuses a step other than heartbeat as invalid_event", ctx do
      params =
        heartbeat(ctx.claim_id, %{"events" => [%{"step" => "explorer", "state" => "started"}]})

      assert %{
               "events.0.step" => ["must be heartbeat; step events are not accepted yet"],
               "events.0.state" => ["must be empty for a heartbeat"]
             } = invalid(ctx.owner, ctx.task, params)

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
