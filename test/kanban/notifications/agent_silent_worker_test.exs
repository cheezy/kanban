defmodule Kanban.Notifications.AgentSilentWorkerTest do
  # async: false - two tests switch global application env.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.AgentActivityFixtures
  import Kanban.BoardsFixtures
  import Kanban.DevicesFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.AgentFollows.AgentFollow
  alias Kanban.Agents
  alias Kanban.Agents.LivePanel
  alias Kanban.Agents.LiveRoster
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Notifications
  alias Kanban.Notifications.AgentSilentWorker
  alias Kanban.Notifications.Events
  alias Kanban.Notifications.Notification
  alias Kanban.Push.PushWorker
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim

  @lookback 2 * 60 * 60

  setup do
    owner = user_fixture()
    follower = user_fixture()
    board = ai_optimized_board_fixture(owner)
    {:ok, _} = Boards.add_user_to_board(board, follower, :read_only, owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    follow(follower, "Claude", owner)

    # A signal is stored in microseconds, so the clock keeps that precision.
    now = %{DateTime.utc_now() | microsecond: {0, 6}}

    %{
      owner: owner,
      follower: follower,
      board: board,
      cols: cols,
      now: now,
      threshold: Agents.signal_thresholds().silent_minutes * 60
    }
  end

  defp follow(user, name, owner) do
    Repo.insert!(%AgentFollow{
      user_id: user.id,
      agent_name: name,
      owner_key: Integer.to_string(owner.id)
    })
  end

  # A task claimed four hours ago whose last heartbeat was `silent_seconds`
  # before the sweep.
  defp held_task(ctx, silent_seconds, opts \\ []) do
    {column, opts} = Keyword.pop(opts, :column, "Doing")
    {agent, opts} = Keyword.pop(opts, :agent, "Claude")
    claimed_at = ctx.now |> ago(4 * 60 * 60) |> DateTime.truncate(:second)

    attrs =
      Map.merge(
        %{claimed_at: claimed_at, last_signal_at: ago(ctx.now, silent_seconds)},
        Map.new(opts)
      )

    task =
      ctx.cols[column]
      |> task_fixture(%{type: :work})
      |> claim_task_fixture(agent, ctx.owner, attrs)

    {:ok, _claim_id} = TaskClaim.record(task.id, claimed_at)
    task
  end

  defp ago(now, seconds), do: DateTime.add(now, -seconds, :second)

  defp update_task(task, fields),
    do: Task |> where(id: ^task.id) |> Repo.update_all(set: fields)

  defp listed(ctx, lookback \\ @lookback),
    do: ctx.now |> AgentActivity.list_newly_silent_tasks(lookback) |> Enum.map(& &1.id)

  defp sweep(%{now: now}), do: sweep(now)

  defp sweep(%DateTime{} = now),
    do: perform_job(AgentSilentWorker, %{"now" => DateTime.to_iso8601(now)})

  defp rows, do: Notification |> where(event_type: :agent_silent) |> order_by(:id) |> Repo.all()

  defp put_env_for_test(key, value) do
    original = Application.get_env(:kanban, key)
    on_exit(fn -> Application.put_env(:kanban, key, original) end)
    Application.put_env(:kanban, key, value)
  end

  # config/test.exs drops everything under a warning.
  defp allow_info_log do
    Logger.put_module_level(AgentSilentWorker, :info)
    on_exit(fn -> Logger.delete_module_level(AgentSilentWorker) end)
  end

  describe "AgentActivity.list_newly_silent_tasks/2" do
    test "AgentActivity lists tasks newly past the Silent threshold", ctx do
      _at_threshold = held_task(ctx, ctx.threshold)
      past = held_task(ctx, ctx.threshold + 1)
      oldest_in_window = held_task(ctx, ctx.threshold + @lookback)
      _before_window = held_task(ctx, ctx.threshold + @lookback + 1)
      _active = held_task(ctx, 10)

      assert listed(ctx) == [oldest_in_window.id, past.id]
    end

    test "AgentActivity never lists a Review task as Silent", ctx do
      held_task(ctx, ctx.threshold + 60, column: "Review")

      assert listed(ctx) == []
      assert :ok = sweep(ctx)
      assert rows() == []
    end

    test "no silence notice is sent for a waiting task", ctx do
      silent = ctx.threshold + 60
      now = DateTime.truncate(ctx.now, :second)

      task =
        held_task(ctx, silent,
          user_wait_kind: :permission,
          user_wait_started_at: ago(ctx.now, silent),
          claim_expires_at: now
        )

      assert listed(ctx) == []
      assert :ok = sweep(ctx)
      assert rows() == []

      # Once its claim has run out it is Silent like any other.
      update_task(task, claim_expires_at: DateTime.add(now, -1))
      assert listed(ctx) == [task.id]
    end

    test "never lists a task whose claim sent no heartbeat", ctx do
      task = held_task(ctx, ctx.threshold + 60)
      signal = %{ago(ctx.now, ctx.threshold + 60) | microsecond: {900_000, 6}}

      # The claim itself writes last_signal_at, in the claim's own second.
      update_task(task, claimed_at: DateTime.truncate(signal, :second), last_signal_at: signal)
      assert listed(ctx) == []

      update_task(task, last_signal_at: nil)
      assert listed(ctx) == []
    end

    test "leaves out archived, completed, released and goal tasks", ctx do
      silent = ctx.threshold + 60
      held_task(ctx, silent, archived_at: DateTime.truncate(ctx.now, :second))
      held_task(ctx, silent, status: :completed)
      held_task(ctx, silent, assigned_to_id: nil)
      held_task(ctx, silent, type: :goal)

      assert listed(ctx) == []
    end

    test "counts silence from the return from Review, not from the older signal", ctx do
      task = held_task(ctx, ctx.threshold + 600)

      just_now = ctx.now |> ago(60) |> DateTime.truncate(:second)
      update_task(task, reviewed_at: just_now)
      assert listed(ctx) == []

      returned = ctx.now |> ago(ctx.threshold + 60) |> DateTime.truncate(:second)
      before_window = ago(ctx.now, ctx.threshold + @lookback + 60)
      update_task(task, last_signal_at: before_window, reviewed_at: returned)
      assert listed(ctx) == [task.id]
    end

    test "loads no title, identifier, agent name or owner", ctx do
      held_task(ctx, ctx.threshold + 60)

      assert [listed] = AgentActivity.list_newly_silent_tasks(ctx.now, @lookback)

      assert {nil, nil, nil, nil} =
               {listed.title, listed.identifier, listed.claimed_by_agent, listed.assigned_to_id}
    end

    test "lists a task whose hook failed before it went quiet", ctx do
      task = held_task(ctx, ctx.threshold + 60)

      activity_event_fixture(
        task,
        %{
          step: "after_doing",
          state: "failed",
          attempt: 1,
          occurred_at: ago(ctx.now, ctx.threshold + 60)
        },
        ctx.owner
      )

      assert listed(ctx) == [task.id]
    end

    test "finds a Doing column named in another case or padded", ctx do
      task = held_task(ctx, ctx.threshold + 60)
      ctx.cols["Doing"] |> Ecto.Changeset.change(name: " doing ") |> Repo.update!()

      assert listed(ctx) == [task.id]
    end

    test "follows the configured Silent threshold", ctx do
      task = held_task(ctx, 6 * 60)
      assert listed(ctx) == []

      config = Application.get_env(:kanban, Agents)
      put_env_for_test(Agents, Keyword.put(config, :silent_minutes, 5))
      assert listed(ctx) == [task.id]
    end
  end

  describe "AgentActivity.silent_since?/3" do
    setup ctx do
      since = ago(ctx.now, ctx.threshold + 60)
      %{task: held_task(ctx, ctx.threshold + 60), since: since}
    end

    test "holds for the silence counted from the last signal", ctx do
      assert AgentActivity.silent_since?(ctx.task.id, ctx.since, ctx.now)
    end

    test "is over at the Silent threshold itself", ctx do
      at_threshold = DateTime.add(ctx.since, ctx.threshold)
      refute AgentActivity.silent_since?(ctx.task.id, ctx.since, at_threshold)
    end

    test "is over for a silence from another signal", ctx do
      refute AgentActivity.silent_since?(ctx.task.id, DateTime.add(ctx.since, -1), ctx.now)
    end

    test "is over once the agent waits for its user", ctx do
      expires = ctx.now |> DateTime.truncate(:second) |> DateTime.add(60)

      update_task(ctx.task,
        user_wait_kind: :question,
        user_wait_started_at: ctx.since,
        claim_expires_at: expires
      )

      refute AgentActivity.silent_since?(ctx.task.id, ctx.since, ctx.now)
    end

    test "is over for a task that is gone", ctx do
      refute AgentActivity.silent_since?(-1, ctx.since, ctx.now)
    end
  end

  describe "a push for a silence" do
    setup ctx do
      device_fixture(Scope.for_user(ctx.follower), %{push_token: "ios-follower"})
      held_task(ctx, ctx.threshold + 60)
      :ok
    end

    defp switch_on(ctx) do
      {:ok, _view} =
        ctx.follower
        |> Scope.for_user()
        |> Notifications.update_push_settings(%{"switches" => %{"agent_silent" => true}},
          via: :web,
          feature: :notifications
        )
    end

    test "a silent sweep enqueues one push for a follower who switched it on", ctx do
      switch_on(ctx)
      assert :ok = sweep(ctx)

      assert [%Notification{id: id}] = rows()
      assert [%{args: %{"notification_id" => ^id}}] = all_enqueued(worker: PushWorker)
    end

    test "two sweeps over one silence enqueue one push", ctx do
      switch_on(ctx)
      assert :ok = sweep(ctx)
      assert :ok = ctx.now |> DateTime.add(5 * 60) |> sweep()

      assert [_one] = all_enqueued(worker: PushWorker)
    end

    test "a sweep enqueues none for a follower who has not switched it on", ctx do
      assert :ok = sweep(ctx)

      assert [%Notification{}] = rows()
      assert all_enqueued(worker: PushWorker) == []
    end
  end

  describe "perform/1" do
    test "registers the sweeper every five minutes with one attempt" do
      plugins = :kanban |> Application.fetch_env!(Oban) |> Keyword.fetch!(:plugins)
      {Oban.Plugins.Cron, opts} = List.keyfind(plugins, Oban.Plugins.Cron, 0)

      assert {"*/5 * * * *", AgentSilentWorker} in Keyword.fetch!(opts, :crontab)

      assert %{queue: "notifications", max_attempts: 1} =
               AgentSilentWorker.new(%{}) |> Ecto.Changeset.apply_changes()
    end

    test "AgentSilentWorker notifies once per silence", ctx do
      task = held_task(ctx, ctx.threshold + 60)

      assert :ok = sweep(ctx)
      assert :ok = sweep(ctx)
      assert :ok = ctx.now |> DateTime.add(5 * 60, :second) |> sweep()

      assert [%Notification{} = row] = rows()
      assert {row.user_id, row.task_id, row.board_id} == {ctx.follower.id, task.id, ctx.board.id}

      # The agent reports again, then goes quiet a second time.
      update_task(task, last_signal_at: ctx.now)
      assert :ok = ctx.now |> DateTime.add(60, :second) |> sweep()
      assert length(rows()) == 1

      assert :ok = ctx.now |> DateTime.add(ctx.threshold + 60, :second) |> sweep()
      assert length(rows()) == 2
    end

    test "AgentSilentWorker with no Silent tasks does nothing", ctx do
      allow_info_log()
      held_task(ctx, 10)

      log =
        capture_log([level: :info], fn ->
          assert :ok = sweep(ctx)
          assert :ok = perform_job(AgentSilentWorker, %{})
        end)

      refute log =~ "agent silent sweep"
      assert rows() == []
    end

    test "Two overlapping sweeps notify one silence once", ctx do
      held_task(ctx, ctx.threshold + 60)

      results =
        1..2
        |> Enum.map(fn _ -> Elixir.Task.async(fn -> sweep(ctx) end) end)
        |> Elixir.Task.await_many()

      assert results == [:ok, :ok]
      assert length(rows()) == 1
    end

    test "falls back to the current time for an invalid now argument", ctx do
      held_task(ctx, ctx.threshold + 60)

      assert :ok = perform_job(AgentSilentWorker, %{"now" => "not-a-time"})
      assert [%Notification{}] = rows()
    end

    test "honours a configured lookback window", ctx do
      held_task(ctx, ctx.threshold + 10 * 60)
      put_env_for_test(AgentSilentWorker, lookback_seconds: 5 * 60)

      assert :ok = sweep(ctx)
      assert rows() == []

      put_env_for_test(AgentSilentWorker, lookback_seconds: 15 * 60)
      assert :ok = sweep(ctx)
      assert [%Notification{}] = rows()
    end

    test "a subagent's claim notifies the parent agent's followers", ctx do
      held_task(ctx, ctx.threshold + 60, agent: "Claude (stride:task-runner)")

      assert :ok = sweep(ctx)
      assert [%Notification{user_id: user_id}] = rows()
      assert user_id == ctx.follower.id
    end

    test "a follower on another board only is told nothing", ctx do
      elsewhere = user_fixture()
      _their_board = ai_optimized_board_fixture(elsewhere)
      follow(elsewhere, "Claude", ctx.owner)
      held_task(ctx, ctx.threshold + 60)

      assert :ok = sweep(ctx)
      assert Enum.map(rows(), & &1.user_id) == [ctx.follower.id]
    end

    test "a second silence after a return from Review notifies again, with no signal between",
         ctx do
      task = held_task(ctx, ctx.threshold + 60)
      assert :ok = sweep(ctx)

      update_task(task, reviewed_at: DateTime.truncate(ctx.now, :second))
      assert :ok = ctx.now |> DateTime.add(60, :second) |> sweep()
      assert length(rows()) == 1

      assert :ok = ctx.now |> DateTime.add(ctx.threshold + 60, :second) |> sweep()
      assert length(rows()) == 2
    end

    test "AgentSilentWorker sends nothing until the Silent threshold after a late return to Doing",
         ctx do
      # Both the signal and the verdict are far older than the threshold.
      verdict = ctx.now |> ago(ctx.threshold + 600) |> DateTime.truncate(:second)
      task = held_task(ctx, ctx.threshold + 900, column: "Review", reviewed_at: verdict)
      assert {:ok, _} = task |> Repo.reload!() |> Tasks.move_task(ctx.cols["Doing"], 0)

      update_task(task, returned_to_doing_at: ctx.now)

      for seconds <- [0, 60, ctx.threshold] do
        assert :ok = ctx.now |> DateTime.add(seconds, :second) |> sweep()
        assert rows() == []
      end

      assert :ok = ctx.now |> DateTime.add(ctx.threshold + 1, :second) |> sweep()
      assert [%Notification{task_id: task_id}] = rows()
      assert task_id == task.id
    end

    test "a task whose signal and verdict are past the lookback is found by its return", ctx do
      task = held_task(ctx, ctx.threshold + @lookback + 600)
      update_task(task, returned_to_doing_at: ago(ctx.now, ctx.threshold + 60))

      assert listed(ctx) == [task.id]
      assert :ok = sweep(ctx)
      assert [%Notification{}] = rows()
    end

    test "the roster, the live panel and the sweep agree on a returned task", ctx do
      scope = Scope.for_user(ctx.owner)
      identity = {"Claude", to_string(ctx.owner.id)}
      task = held_task(ctx, ctx.threshold + 900)

      states = fn ->
        [agent] = scope |> LiveRoster.fetch() |> LiveRoster.agents("Etc/UTC")
        {:ok, panel} = LivePanel.build(scope, identity)
        {agent.signal, panel.header.signal, listed(%{ctx | now: DateTime.utc_now()})}
      end

      assert states.() == {:silent, :silent, [task.id]}

      # The board moves it, so this is the stamp the board writes.
      update_task(task, column_id: ctx.cols["Review"].id)
      assert {:ok, _} = task |> Repo.reload!() |> Tasks.move_task(ctx.cols["Doing"], 0)
      assert states.() == {:active, :active, []}

      update_task(task, returned_to_doing_at: ago(ctx.now, ctx.threshold + 60))
      assert states.() == {:silent, :silent, [task.id]}
    end

    test "an agent whose task returns after weeks in Review is on the roster the sweep speaks of",
         ctx do
      day = 24 * 60 * 60
      claimed_at = ctx.now |> ago(16 * day) |> DateTime.truncate(:second)
      task = held_task(ctx, 15 * day, claimed_at: claimed_at)

      dormant = fn ->
        sets = ctx.owner |> Scope.for_user() |> LiveRoster.fetch()
        for agent <- LiveRoster.agents(sets, "Etc/UTC"), do: agent.dormant
      end

      # Weeks with no activity: dormant, so off the page.
      assert dormant.() == []

      update_task(task, returned_to_doing_at: ago(ctx.now, ctx.threshold + 60))
      assert listed(ctx) == [task.id]
      assert dormant.() == [false]
    end

    test "a task returned from Review between the query and the notification sends nothing",
         ctx do
      task = held_task(ctx, ctx.threshold + 60)
      assert [listed] = AgentActivity.list_newly_silent_tasks(ctx.now, @lookback)
      update_task(task, returned_to_doing_at: ctx.now)

      assert :ok = Events.agent_silent(listed)
      assert rows() == []
    end

    test "a task that signalled or moved between the query and the notification sends nothing",
         ctx do
      signalled = held_task(ctx, ctx.threshold + 120)
      moved = held_task(ctx, ctx.threshold + 60)
      assert [first, second] = AgentActivity.list_newly_silent_tasks(ctx.now, @lookback)
      assert {first.id, second.id} == {signalled.id, moved.id}

      update_task(signalled, last_signal_at: ctx.now)
      update_task(moved, column_id: ctx.cols["Review"].id)

      assert :ok = Events.agent_silent(first)
      assert :ok = Events.agent_silent(second)
      assert rows() == []
    end

    test "a task deleted between the query and the notification sends nothing", ctx do
      held_task(ctx, ctx.threshold + 60)
      assert [listed] = AgentActivity.list_newly_silent_tasks(ctx.now, @lookback)
      Task |> where(id: ^listed.id) |> Repo.delete_all()

      assert :ok = Events.agent_silent(listed)
      assert rows() == []
    end

    test "logs how many tasks were silent, without a name or a title", ctx do
      allow_info_log()
      task = held_task(ctx, ctx.threshold + 60)

      log = capture_log([level: :info], fn -> assert :ok = sweep(ctx) end)

      assert log =~ "agent silent sweep: 1 silent task(s)"
      refute log =~ "Claude"
      refute log =~ task.title
    end
  end
end
