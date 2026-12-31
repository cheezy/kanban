defmodule Kanban.Push.FollowPushTest do
  @moduledoc """
  The pushes for a silent agent and a failed hook (W3417), from the event that
  tells the followers (`Kanban.Notifications.Events`) to what
  `Kanban.Push.PushWorker` sends or drops. `Kanban.Push.PushWorkerTest` covers
  the push of a waiting agent and the checks every push goes through.
  """
  # async: false - the telemetry handlers hear every push sent meanwhile.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Mox
  import Kanban.AccountsFixtures
  import Kanban.AgentActivityFixtures
  import Kanban.BoardsFixtures
  import Kanban.DevicesFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Accounts.Scope
  alias Kanban.AgentFollows.AgentFollow
  alias Kanban.Agents
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Notifications
  alias Kanban.Notifications.Events
  alias Kanban.Notifications.Notification
  alias Kanban.Notifications.PushSettings
  alias Kanban.Push.APNsMock
  alias Kanban.Push.PushWorker
  alias Kanban.Tasks.AfterGoalAttempt
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim

  @sent [:kanban, :push, :sent]
  @held [:kanban, :push, :held]
  @fail %{"exit_code" => 1, "output" => "SECRET", "duration_ms" => 1}

  setup :verify_on_exit!

  setup do
    owner = user_fixture()
    follower = user_fixture()
    board = ai_optimized_board_fixture(owner)
    {:ok, _} = Boards.add_user_to_board(board, follower, :read_only, owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})

    Repo.insert!(%AgentFollow{
      user_id: follower.id,
      agent_name: "Claude",
      owner_key: Integer.to_string(owner.id)
    })

    ctx = %{owner: owner, follower: follower, board: board, cols: cols}
    device_fixture(Scope.for_user(follower), %{push_token: "ios-follower"})
    switch(follower, :agent_silent, true)
    switch(follower, :agent_hook_failed, true)
    attach_telemetry([@sent, @held])
    ctx
  end

  defp switch(user, type, on) do
    {:ok, _view} =
      user
      |> Scope.for_user()
      |> Notifications.update_push_settings(%{"switches" => %{Atom.to_string(type) => on}},
        via: :web,
        feature: :notifications
      )
  end

  # Claimed two hours ago by the followed agent.
  defp claimed_task(ctx, attrs \\ %{}) do
    claimed_at = ago(2 * 60 * 60)

    task =
      ctx.cols["Doing"]
      |> task_fixture(%{title: "SECRET title"})
      |> claim_task_fixture("Claude", ctx.owner, Map.put(attrs, :claimed_at, claimed_at))

    {:ok, _claim_id} = TaskClaim.record(task.id, claimed_at)
    task
  end

  defp ago(seconds), do: :second |> DateTime.utc_now() |> DateTime.add(-seconds)

  defp set(%Task{id: id}, fields),
    do: Task |> where(id: ^id) |> Repo.update_all(set: fields)

  defp only(type) do
    assert [%Notification{} = n] = Notification |> where(event_type: ^type) |> Repo.all()
    n
  end

  defp perform(n), do: perform_job(PushWorker, %{notification_id: n.id})

  defp assert_sent(n, title) do
    test_pid = self()

    expect(APNsMock, :send, fn _device, payload ->
      send(test_pid, {:payload, payload})
      :ok
    end)

    assert :ok = perform(n)
    assert_received {:payload, payload}
    assert {payload.title, payload.body, payload.data.route} == {title, nil, "agents"}
    refute inspect(payload) =~ "SECRET"
    assert_received {:telemetry_event, @sent, _, %{event_type: type}}
    assert type == n.event_type
  end

  # The mock refuses a send nobody expected, so this also proves none was made.
  defp assert_dropped(n) do
    assert :ok = perform(n)
    assert_received {:telemetry_event, @held, _, %{event_type: type, reason: :resolved}}
    assert type == n.event_type
    refute_received {:telemetry_event, @sent, _, _}
  end

  defp quiet!(user, on) do
    clock = fn seconds ->
      "Europe/London"
      |> DateTime.now!()
      |> DateTime.add(seconds)
      |> DateTime.to_time()
      |> Time.truncate(:second)
    end

    {1, _} =
      PushSettings
      |> where(user_id: ^user.id)
      |> Repo.update_all(
        set: [
          quiet_hours_enabled: on,
          quiet_start: clock.(-3600),
          quiet_end: clock.(3600),
          time_zone: "Europe/London"
        ]
      )
  end

  describe "a silent agent" do
    setup ctx do
      silent_for = Agents.signal_thresholds().silent_minutes * 60 + 60
      last = DateTime.add(DateTime.utc_now(), -silent_for)
      task = claimed_task(ctx, %{last_signal_at: last, claim_expires_at: ago(60)})
      :ok = Events.agent_silent(task)

      %{task: task, n: only(:agent_silent), title: "No signal from the agent on "}
    end

    test "pushes while it is silent, its claim run out or not", ctx do
      assert_sent(ctx.n, ctx.title <> ctx.task.identifier)
    end

    test "a silence that ended before the send is dropped as resolved", ctx do
      set(ctx.task, last_signal_at: DateTime.utc_now())
      assert_dropped(ctx.n)
    end

    test "an earlier silence is dropped when the agent has gone silent again since", ctx do
      later = DateTime.add(ctx.task.last_signal_at, 30)
      set(ctx.task, last_signal_at: later)
      assert_dropped(ctx.n)
    end

    test "is dropped once the task has left Doing", ctx do
      set(ctx.task, column_id: ctx.cols["Review"].id)
      assert_dropped(ctx.n)
    end

    test "is dropped once the task is archived", ctx do
      set(ctx.task, archived_at: ago(0))
      assert_dropped(ctx.n)
    end

    test "is dropped when it does not say since when", ctx do
      ctx.n |> Ecto.Changeset.change(metadata: %{}) |> Repo.update!()
      assert_dropped(ctx.n)
    end

    test "is dropped when it cannot be read since when", ctx do
      ctx.n |> Ecto.Changeset.change(metadata: %{"silent_since" => "soon"}) |> Repo.update!()
      assert_dropped(ctx.n)
    end

    test "waits for quiet hours to end and is sent if it is still on", ctx do
      quiet!(ctx.follower, true)
      assert {:snooze, _seconds} = perform(ctx.n)

      quiet!(ctx.follower, false)
      assert_sent(ctx.n, ctx.title <> ctx.task.identifier)
    end

    test "that ended in quiet hours is dropped after them", ctx do
      quiet!(ctx.follower, true)
      assert {:snooze, _seconds} = perform(ctx.n)

      quiet!(ctx.follower, false)
      set(ctx.task, last_signal_at: DateTime.utc_now())
      assert_dropped(ctx.n)
    end

    test "a task deleted before the send drops the push without an error", ctx do
      Repo.delete!(ctx.task)

      assert :ok = perform(ctx.n)
      refute_received {:telemetry_event, @sent, _, _}
    end

    test "is not sent to a follower who left the board", ctx do
      {:ok, _} = Boards.remove_user_from_board(ctx.board, ctx.follower, ctx.owner)

      assert :ok = perform(ctx.n)
      refute_received {:telemetry_event, @sent, _, _}
    end
  end

  describe "a failed hook" do
    setup ctx do
      task = claimed_task(ctx)
      %{task: task, n: fail_hook(task, "after_doing")}
    end

    defp report(task, hook, state, seconds_ago, attrs \\ %{}) do
      activity_event_fixture(
        task,
        Map.merge(
          %{
            step: hook,
            state: state,
            occurred_at: DateTime.add(DateTime.utc_now(), -seconds_ago)
          },
          Map.merge(%{reason: nil, reason_code: nil, attempt: 1}, attrs)
        )
      )
    end

    defp fail_hook(task, hook) do
      report(task, hook, "failed", 60, %{failed_command: "SECRET command"})
      :ok = Events.agent_hook_failed(task, %{step: hook, attempt: 1})
      only(:agent_hook_failed)
    end

    test "pushes the hook's name and the task's identifier", ctx do
      assert_sent(ctx.n, "The after_doing hook failed on #{ctx.task.identifier}")
    end

    test "is dropped once its next attempt has started", ctx do
      report(ctx.task, "after_doing", "started", 30, %{attempt: 2})
      assert_dropped(ctx.n)
    end

    test "is dropped once its next attempt has passed", ctx do
      report(ctx.task, "after_doing", "finished", 30, %{attempt: 2})
      assert_dropped(ctx.n)
    end

    test "is dropped once its next attempt has failed, which has a push of its own", ctx do
      report(ctx.task, "after_doing", "failed", 30, %{attempt: 2})
      assert_dropped(ctx.n)
    end

    test "is dropped once the task was sent back to Doing", ctx do
      set(ctx.task, returned_to_doing_at: ago(10), reviewed_at: ago(10))
      assert_dropped(ctx.n)
    end

    test "is dropped once the task has left Doing with the failure still stored", ctx do
      set(ctx.task, column_id: ctx.cols["Review"].id)
      assert_dropped(ctx.n)
    end

    test "is dropped once a new claim has failed the same hook and attempt", ctx do
      {:ok, _claim_id} = TaskClaim.record(ctx.task.id, ago(40))
      report(ctx.task, "after_doing", "failed", 20)
      assert_dropped(ctx.n)
    end

    test "is sent beside an earlier claim's outcome that a clock ahead dated after it", ctx do
      ctx.task
      |> report("after_doing", "finished", -120, %{attempt: 2})
      |> Ecto.Changeset.change(inserted_at: DateTime.add(DateTime.utc_now(), -3, :hour))
      |> Repo.update!()

      assert_sent(ctx.n, "The after_doing hook failed on #{ctx.task.identifier}")
    end

    test "is dropped once the task is archived", ctx do
      set(ctx.task, archived_at: ago(0))
      assert_dropped(ctx.n)
    end

    test "is dropped when it does not say which attempt failed", ctx do
      ctx.n |> Ecto.Changeset.change(metadata: %{"hook" => "after_doing"}) |> Repo.update!()
      assert_dropped(ctx.n)
    end
  end

  describe "a failed hook of a finished task" do
    for hook <- ~w(before_review after_review) do
      test "#{hook} pushes with the task in Done", ctx do
        task = claimed_task(ctx)
        set(task, column_id: ctx.cols["Done"].id, status: :completed)
        n = fail_hook(task, unquote(hook))

        assert_sent(n, "The #{unquote(hook)} hook failed on #{task.identifier}")
      end
    end
  end

  describe "a goal's failed after-goal step" do
    setup ctx do
      goal =
        ctx.cols["Doing"]
        |> task_fixture(%{type: :goal, title: "SECRET goal", created_by_id: ctx.owner.id})
        |> Ecto.Changeset.change(
          after_goal_status: :pending,
          after_goal_result: @fail,
          after_goal_attempts: [@fail]
        )
        |> Repo.update!()

      ctx.cols["Done"]
      |> task_fixture(%{parent_id: goal.id})
      |> Ecto.Changeset.change(
        status: :completed,
        completed_at: ago(60),
        completed_by_id: ctx.owner.id,
        completed_by_agent: "Claude"
      )
      |> Repo.update!()

      :ok = Events.after_goal_failed(goal, @fail)
      %{goal: goal, n: only(:agent_hook_failed)}
    end

    defp report_goal(goal, status, result, attempts) do
      set(goal,
        after_goal_status: status,
        after_goal_result: result,
        after_goal_attempts: attempts
      )
    end

    test "pushes once to a follower, as the hook", ctx do
      assert [job] = all_enqueued(worker: PushWorker)
      assert job.args == %{"notification_id" => ctx.n.id}
      assert_sent(ctx.n, "The after_goal hook failed on #{ctx.goal.identifier}")
    end

    test "sends its creator, who follows the agent too, one push and not two", ctx do
      goal = ctx.goal
      Repo.delete_all(Notification)
      Repo.delete_all(Oban.Job)

      Repo.insert!(%AgentFollow{
        user_id: ctx.owner.id,
        agent_name: "Claude",
        owner_key: Integer.to_string(ctx.owner.id)
      })

      device_fixture(Scope.for_user(ctx.owner), %{push_token: "ios-owner"})
      switch(ctx.owner, :agent_hook_failed, true)

      :ok = Events.after_goal_failed(goal, @fail)

      ids = for job <- all_enqueued(worker: PushWorker), do: job.args["notification_id"]
      pushed = Notification |> where([n], n.id in ^ids) |> Repo.all()

      assert pushed |> Enum.map(&{&1.user_id, &1.event_type}) |> Enum.sort() ==
               Enum.sort([
                 {ctx.owner.id, :after_goal_failed},
                 {ctx.follower.id, :agent_hook_failed}
               ])
    end

    test "still pushes when it failed again in the same run of failures", ctx do
      report_goal(ctx.goal, :pending, @fail, [@fail, @fail])
      assert_sent(ctx.n, "The after_goal hook failed on #{ctx.goal.identifier}")
    end

    test "is dropped once a later attempt succeeded", ctx do
      ok = %{"exit_code" => 0}
      report_goal(ctx.goal, :succeeded, ok, [@fail, ok])
      assert_dropped(ctx.n)
    end

    test "is dropped once a person closed the goal", ctx do
      closed = AfterGoalAttempt.by_person(ctx.owner.id)
      report_goal(ctx.goal, :succeeded, closed, [@fail, closed])
      assert_dropped(ctx.n)
    end

    test "is dropped when it failed again after a success", ctx do
      report_goal(ctx.goal, :pending, @fail, [@fail, %{"exit_code" => 0}, @fail])
      assert_dropped(ctx.n)
    end

    test "is dropped once the goal is archived", ctx do
      set(ctx.goal, archived_at: ago(0))
      assert_dropped(ctx.n)
    end
  end

  test "neither pushes to a follower who has not turned it on", ctx do
    switch(ctx.follower, :agent_silent, false)
    switch(ctx.follower, :agent_hook_failed, false)
    task = claimed_task(ctx, %{last_signal_at: ago(3000)})

    :ok = Events.agent_silent(task)
    :ok = Events.agent_hook_failed(task, %{step: "after_doing", attempt: 1})

    assert %Notification{} = only(:agent_silent)
    assert %Notification{} = only(:agent_hook_failed)
    assert all_enqueued(worker: PushWorker) == []
  end
end
