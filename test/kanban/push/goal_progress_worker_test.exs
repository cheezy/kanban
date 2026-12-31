defmodule Kanban.Push.GoalProgressWorkerTest do
  @moduledoc """
  What a device that follows a goal is sent while the goal's tasks move, and
  when the follow ends. Messages only ever reach the `Kanban.Push.APNsMock` and
  `Kanban.Push.FCMMock` doubles. `Kanban.Push.GoalProgressQueueTest` has one
  test for each way a task can change.
  """
  # async: false - the plan tests switch the global :plans_enforced application
  # env on through Kanban.PlansHelpers.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.DevicesFixtures
  import Kanban.GoalProgressFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import Mox, only: [verify_on_exit!: 1]

  alias Kanban.Accounts.Scope
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Devices
  alias Kanban.Organizations.SecurityPolicies
  alias Kanban.Push.GoalProgress
  alias Kanban.Push.GoalProgressFollower
  alias Kanban.Push.GoalProgressWorker
  alias Kanban.Tasks
  alias Kanban.Tasks.Task

  @progress [:kanban, :push, :goal_progress_attempted]

  setup :verify_on_exit!

  # A goal of the owner's board with three open tasks, which `member` follows on
  # an iPhone.
  setup do
    owner = user_fixture()
    member = user_fixture()
    board = ai_optimized_board_fixture(owner)
    {:ok, _} = Boards.add_user_to_board(board, member, :modify, owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    goal = task_fixture(cols["Ready"], %{type: :goal, title: "Ship the apps"})
    scope = Scope.for_user(member)
    answer_progress()

    %{
      owner: owner,
      member: member,
      scope: scope,
      board: board,
      cols: cols,
      goal: goal,
      tasks: for(_ <- 1..3, do: task_fixture(cols["Ready"], %{parent_id: goal.id})),
      iphone: device_fixture(scope, %{push_token: "device-token"})
    }
  end

  # -- helpers -------------------------------------------------------------------

  defp activity(token), do: %{"activity_token" => token, "environment" => "production"}

  # Follows the goal and lets its first message go out.
  defp follow!(ctx, device, goal, now \\ DateTime.utc_now()) do
    {:ok, follower} =
      GoalProgress.follow(ctx.scope, device, goal.id, activity("live-#{goal.id}"), now)

    run_progress_jobs()
    sent_progress()
    follower
  end

  defp android!(ctx) do
    device_fixture(ctx.scope, %{
      client_id: "stride-android",
      platform: :android,
      name: "Test Pixel",
      push_token: "android-token"
    })
  end

  defp move!(ctx, task, column) do
    {:ok, task} = task.id |> Tasks.get_task!() |> Tasks.move_task(ctx.cols[column], 0)
    task
  end

  defp finish!(ctx, tasks), do: Enum.each(tasks, &move!(ctx, &1, "Done"))

  defp payloads, do: Enum.map(sent_progress(), &elem(&1, 1))

  @no_counts %{total: 0, completed: 0, doing: 0, review: 0, blocked: 0}

  defp counts(payload), do: Map.take(payload, Map.keys(@no_counts))

  defp only_payload do
    assert [payload] = payloads()
    payload
  end

  # The jobs whose args hold `key`.
  defp jobs(key),
    do: [worker: GoalProgressWorker] |> all_enqueued() |> Enum.filter(&is_map_key(&1.args, key))

  # Runs the goals' jobs, so that the follows have their turn or their end.
  defp give_turns, do: Oban.drain_queue(queue: :push)

  # Runs what waits once, without what that queues for later.
  defp run_once, do: Oban.drain_queue(queue: :push, with_scheduled: true)

  defp hours_ago(hours), do: :second |> DateTime.utc_now() |> DateTime.add(-hours, :hour)

  defp started!(follower, at),
    do: follower |> reload_follow() |> Ecto.Changeset.change(started_at: at) |> Repo.update!()

  defp hide_titles!(member) do
    admin = user_fixture()
    org = organization_fixture()
    organization_member_fixture(org, admin, :org_admin)
    organization_member_fixture(org, member, :member)

    {:ok, _policy} =
      SecurityPolicies.update_policy(admin, %{"hide_titles_in_notifications" => "true"})
  end

  # A message that says only that the progress is over.
  defp assert_nothing_told(payload, goal) do
    assert %{event: :end, title: nil, finished: false} = payload
    assert payload.identifier == "##{goal.id}"
    assert counts(payload) == @no_counts
    assert payload.dismiss_at == payload.at
  end

  # -- updates -------------------------------------------------------------------

  describe "an update" do
    test "following a goal sends its counts, so none changed meanwhile is missed", ctx do
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("a"))
      run_progress_jobs()

      assert %{event: :update, total: 3, completed: 0} = only_payload()
    end

    test "a moved task sends the new counts", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      [task | _] = ctx.tasks

      move!(ctx, task, "Doing")
      run_progress_jobs()

      payload = only_payload()
      assert %{event: :update, goal_id: goal_id, title: "Ship the apps"} = payload
      assert goal_id == ctx.goal.id
      assert counts(payload) == %{@no_counts | doing: 1, total: 3}
    end

    test "every follower is sent them, on both platforms", ctx do
      android = android!(ctx)
      follow!(ctx, ctx.iphone, ctx.goal)
      follow!(ctx, android, ctx.goal)

      ctx |> move!(hd(ctx.tasks), "Review")
      run_progress_jobs()

      sent = sent_progress()
      assert sent |> Enum.map(&elem(&1, 0)) |> Enum.sort() == [ctx.iphone.id, android.id]
      assert Enum.map(sent, fn {_device, payload} -> payload.review end) == [1, 1]
    end

    test "unchanged counts send nothing", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)

      {:ok, _} = ctx.tasks |> hd() |> Tasks.update_task(%{"title" => "Another name"})
      assert jobs("goal_id") != []
      run_progress_jobs()

      assert payloads() == []
    end

    test "a change that is taken back before the message goes sends nothing", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)

      move!(ctx, hd(ctx.tasks), "Doing")
      move!(ctx, hd(ctx.tasks), "Ready")
      run_progress_jobs()

      assert payloads() == []
    end

    test "the old goal's counts go down", ctx do
      other = task_fixture(ctx.cols["Ready"], %{type: :goal})
      follow!(ctx, ctx.iphone, ctx.goal)

      {:ok, _} = ctx.tasks |> hd() |> Tasks.update_task(%{"parent_id" => other.id})
      run_progress_jobs()

      assert %{total: 2} = only_payload()
    end

    test "the new goal's counts go up", ctx do
      other = task_fixture(ctx.cols["Ready"], %{type: :goal})
      _its_own = task_fixture(ctx.cols["Ready"], %{parent_id: other.id})
      follow!(ctx, ctx.iphone, other)

      {:ok, _} = ctx.tasks |> hd() |> Tasks.update_task(%{"parent_id" => other.id})
      run_progress_jobs()

      assert %{total: 2} = only_payload()
    end

    test "a task moved between two followed goals updates both", ctx do
      other = task_fixture(ctx.cols["Ready"], %{type: :goal})
      _its_own = task_fixture(ctx.cols["Ready"], %{parent_id: other.id})
      follow!(ctx, ctx.iphone, ctx.goal)
      follow!(ctx, ctx.iphone, other)

      {:ok, _} = ctx.tasks |> hd() |> Tasks.update_task(%{"parent_id" => other.id})
      run_progress_jobs()

      sent = Map.new(payloads(), &{&1.goal_id, &1.total})
      assert sent == %{ctx.goal.id => 2, other.id => 2}
    end

    test "a task taken out of its goal updates that goal", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)

      {:ok, _} = ctx.tasks |> hd() |> Tasks.update_task(%{"parent_id" => nil})
      run_progress_jobs()

      assert %{total: 2} = only_payload()
    end

    test "a goal nobody follows queues nothing", ctx do
      Repo.delete_all(Oban.Job)

      move!(ctx, hd(ctx.tasks), "Doing")
      finish!(ctx, ctx.tasks)

      assert all_enqueued(worker: GoalProgressWorker) == []
    end

    test "a task finished from a copy read before it changed goals ends the right follow", ctx do
      other = task_fixture(ctx.cols["Ready"], %{type: :goal})
      moved = task_fixture(ctx.cols["Ready"], %{parent_id: other.id})
      old_copy = Tasks.get_task!(moved.id)
      follow!(ctx, ctx.iphone, ctx.goal)
      {:ok, _} = Tasks.update_task(moved, %{"parent_id" => ctx.goal.id})
      finish!(ctx, ctx.tasks)
      run_progress_jobs()
      assert %{event: :update, completed: 3, total: 4} = only_payload()

      {:ok, _} = Tasks.update_task(old_copy, %{"status" => "completed"})
      run_progress_jobs()

      assert %{event: :end, finished: true, completed: 4} = only_payload()
    end

    test "a goal that is followed no more queues nothing", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      :ok = GoalProgress.stop(ctx.scope, ctx.iphone, ctx.goal.id)

      move!(ctx, hd(ctx.tasks), "Doing")

      assert all_enqueued(worker: GoalProgressWorker) == []
    end
  end

  describe "changes in quick succession" do
    test "ten quick changes send one message", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      [first, second, third] = ctx.tasks

      for task <- [first, second, third],
          column <- ["Doing", "Review", "Doing"],
          do: move!(ctx, task, column)

      move!(ctx, first, "Done")
      run_progress_jobs()

      assert [_only] = payloads()
    end

    test "that message carries the last counts", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      [first, second, third] = ctx.tasks

      for task <- [first, second, third],
          column <- ["Doing", "Review", "Doing"],
          do: move!(ctx, task, column)

      move!(ctx, first, "Done")
      run_progress_jobs()

      assert counts(only_payload()) == %{@no_counts | completed: 1, doing: 2, total: 3}
    end

    test "ten tasks finished within a second send one message with all ten", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      ten = for _ <- 1..10, do: task_fixture(ctx.cols["Ready"], %{parent_id: ctx.goal.id})

      finish!(ctx, ten)
      run_progress_jobs()

      assert %{completed: 10, total: 13} = only_payload()
    end

    test "changes whose jobs run one by one still wait for one turn", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)

      for task <- ctx.tasks do
        move!(ctx, task, "Doing")
        give_turns()
      end

      assert [_only] = jobs("follower_id")
    end

    test "a message is due 25 seconds after the first change", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      Repo.update_all(GoalProgressFollower, set: [last_turn_at: hours_ago(1)])

      changed_at = DateTime.utc_now()
      move!(ctx, hd(ctx.tasks), "Doing")
      give_turns()

      assert [job] = jobs("follower_id")
      assert job.args == %{"follower_id" => follower.id}
      assert_in_delta DateTime.diff(job.scheduled_at, changed_at, :millisecond), 25_000, 4_000
      assert reload_follow(follower).message_due_at == job.scheduled_at
    end

    test "the next message waits until 30 seconds after the last one", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      last = reload_follow(follower).last_turn_at

      move!(ctx, hd(ctx.tasks), "Doing")
      give_turns()

      assert [job] = jobs("follower_id")
      assert DateTime.diff(job.scheduled_at, last, :microsecond) == 30_000_000
    end

    test "following again does not bring the next message forward", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      last = reload_follow(follower).last_turn_at

      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("again"))
      give_turns()

      assert [job] = jobs("follower_id")
      assert DateTime.diff(job.scheduled_at, last, :microsecond) == 30_000_000
    end

    test "a change made while a message is sent gets a message of its own", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      [first, second | _] = ctx.tasks

      # The second change is there before Apple has answered the first message.
      answer_next_progress(fn _follower ->
        move!(ctx, second, "Doing")
        :ok
      end)

      move!(ctx, first, "Doing")
      run_progress_jobs()

      assert Enum.map(payloads(), & &1.doing) == [1, 2]
    end

    test "a change whose job ran while a message is sent gets a turn of its own", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      [first, second | _] = ctx.tasks

      answer_next_progress(fn _follower ->
        move!(ctx, second, "Doing")
        :ok = perform_job(GoalProgressWorker, %{goal_id: ctx.goal.id})
      end)

      move!(ctx, first, "Doing")
      give_turns()
      run_once()

      assert %{last_turn_at: taken_at, message_due_at: due_at} = reload_follow(follower)
      assert DateTime.diff(due_at, taken_at, :microsecond) == 30_000_000
      assert [%{scheduled_at: ^due_at}] = jobs("follower_id")
    end

    test "a turn whose job was lost is given again after ten minutes", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      due_at = DateTime.add(DateTime.utc_now(), -11, :minute)
      follower |> reload_follow() |> change(message_due_at: due_at) |> Repo.update!()

      move!(ctx, hd(ctx.tasks), "Doing")
      run_progress_jobs()

      assert %{doing: 1} = only_payload()
    end

    test "a second job for the same turn sends nothing", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      move!(ctx, hd(ctx.tasks), "Doing")
      run_progress_jobs()
      assert [_sent] = payloads()
      move!(ctx, List.last(ctx.tasks), "Doing")

      assert :ok = perform_job(GoalProgressWorker, %{follower_id: follower.id})
      assert payloads() == []
    end

    test "a job that failed after it took its turn sends the message when it is tried again",
         ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      move!(ctx, hd(ctx.tasks), "Doing")
      Repo.delete_all(Oban.Job)

      assert :ok = perform_job(GoalProgressWorker, %{follower_id: follower.id}, attempt: 2)

      assert %{doing: 1} = only_payload()
    end
  end

  # -- what is read when the message is sent -----------------------------------------

  describe "what is checked just before sending" do
    test "a person who lost the board gets an end message and no counts", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      move!(ctx, hd(ctx.tasks), "Doing")
      give_turns()

      # Their turn waits while they are removed.
      {:ok, _} = Boards.remove_user_from_board(ctx.board, ctx.member, ctx.owner)
      run_progress_jobs()

      assert_nothing_told(only_payload(), ctx.goal)
      assert %{ended_at: %DateTime{}, activity_token: nil} = reload_follow(follower)
    end

    test "access that went without a word still ends the follow at its turn", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      move!(ctx, hd(ctx.tasks), "Doing")

      Kanban.Boards.BoardUser
      |> Repo.get_by!(board_id: ctx.board.id, user_id: ctx.member.id)
      |> Repo.delete!()

      run_progress_jobs()

      assert_nothing_told(only_payload(), ctx.goal)
    end

    test "another member keeps their follow and gets the counts", ctx do
      owner_scope = Scope.for_user(ctx.owner)
      phone = device_fixture(owner_scope)
      {:ok, _} = GoalProgress.follow(owner_scope, phone, ctx.goal.id, activity("owner"))
      follow!(ctx, ctx.iphone, ctx.goal)

      {:ok, _} = Boards.remove_user_from_board(ctx.board, ctx.member, ctx.owner)
      move!(ctx, hd(ctx.tasks), "Doing")
      run_progress_jobs()

      sent = Map.new(sent_progress())
      assert_nothing_told(sent[ctx.iphone.id], ctx.goal)
      assert %{event: :update, doing: 1, total: 3} = sent[phone.id]
    end

    test "a plan that no longer allows pushes gets nothing, and the counts later", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      enforce_plans()
      move!(ctx, hd(ctx.tasks), "Doing")
      run_progress_jobs()

      assert payloads() == []
      assert %{ended_at: nil, last_state: %{"doing" => 0}} = reload_follow(follower)

      Application.put_env(:kanban, :plans_enforced, false)
      {:ok, _} = ctx.tasks |> hd() |> Tasks.update_task(%{"title" => "Any change"})
      run_progress_jobs()

      assert %{doing: 1} = only_payload()
    end

    test "a disabled person gets nothing", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      ctx.member |> change(disabled_at: DateTime.utc_now(:second)) |> Repo.update!()

      move!(ctx, hd(ctx.tasks), "Doing")
      run_progress_jobs()

      assert payloads() == []
    end

    test "titles hidden since the follow are left out of updates and of the end", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      hide_titles!(ctx.member)

      move!(ctx, hd(ctx.tasks), "Doing")
      run_progress_jobs()
      assert %{event: :update, title: nil, doing: 1} = only_payload()

      finish!(ctx, ctx.tasks)
      run_progress_jobs()
      assert %{event: :end, title: nil, completed: 3} = only_payload()
    end

    test "an Android device without a push token gets nothing and keeps its follow", ctx do
      android = android!(ctx)
      follower = follow!(ctx, android, ctx.goal)
      android |> change(push_token: nil) |> Repo.update!()

      move!(ctx, hd(ctx.tasks), "Doing")
      run_progress_jobs()

      assert payloads() == []
      assert is_nil(reload_follow(follower).ended_at)
    end
  end

  # -- the end ---------------------------------------------------------------------

  describe "the end of a follow" do
    test "a finished goal sends one end message", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)

      finish!(ctx, ctx.tasks)
      run_progress_jobs()

      payload = only_payload()
      assert %{event: :end, finished: true, title: "Ship the apps"} = payload
      assert counts(payload) == %{@no_counts | completed: 3, total: 3}
      assert DateTime.diff(payload.dismiss_at, payload.at, :hour) == 4

      assert %{ended_at: %DateTime{}, message_due_at: nil, activity_token: nil} =
               reload_follow(follower)
    end

    test "an update that still waited is not sent beside the end", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      move!(ctx, hd(ctx.tasks), "Doing")
      give_turns()
      assert [_waiting] = jobs("follower_id")

      finish!(ctx, ctx.tasks)
      run_progress_jobs()

      assert %{event: :end} = only_payload()
    end

    test "an end waits for no turn", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)

      finish!(ctx, ctx.tasks)
      give_turns()

      # No scheduled job had to run: the end job was due at once.
      Oban.drain_queue(queue: :push)
      assert %{event: :end} = only_payload()
    end

    test "an archived goal sends its last counts and is removed at once", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)

      {:ok, _} = ctx.goal.id |> Tasks.get_task!() |> Tasks.archive_task()
      run_progress_jobs()

      payload = only_payload()
      assert %{event: :end, finished: false, title: "Ship the apps"} = payload
      assert payload.dismiss_at == payload.at
    end

    test "a deleted goal's followers get an end message", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)

      # Deleting the last task deletes its goal.
      for task <- ctx.tasks,
          do: {:ok, _} = task.id |> Tasks.get_task!() |> Tasks.delete_task(ctx.owner)

      assert is_nil(Repo.get(Task, ctx.goal.id))
      run_progress_jobs()

      assert_nothing_told(only_payload(), ctx.goal)
      assert is_nil(Repo.get(GoalProgressFollower, follower.id))
    end

    test "a waiting job for a deleted goal ends quietly", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      move!(ctx, hd(ctx.tasks), "Doing")
      give_turns()
      assert [job] = jobs("follower_id")

      Task |> Repo.get!(ctx.goal.id) |> Repo.delete!()

      # The turn finds no goal: it sends no counts and leaves the rest to the end.
      assert :ok =
               perform_job(GoalProgressWorker, job.args, scheduled_at: job.scheduled_at)

      assert payloads() == []
      assert [_end] = jobs("ended_follower_id")
    end

    test "a goal's job that runs after the goal is gone ends its follows", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      move!(ctx, hd(ctx.tasks), "Doing")
      Task |> Repo.get!(ctx.goal.id) |> Repo.delete!()

      run_progress_jobs()

      assert_nothing_told(only_payload(), ctx.goal)
    end

    test "losing the board ends every device of that person, once each", ctx do
      android = android!(ctx)
      follow!(ctx, ctx.iphone, ctx.goal)
      follow!(ctx, android, ctx.goal)

      {:ok, _} = Boards.remove_user_from_board(ctx.board, ctx.member, ctx.owner)
      run_progress_jobs()

      sent = sent_progress()
      assert sent |> Enum.map(&elem(&1, 0)) |> Enum.sort() == [ctx.iphone.id, android.id]
      assert [{_one, first}, {_other, second}] = sent
      assert_nothing_told(first, ctx.goal)
      assert_nothing_told(second, ctx.goal)
    end

    test "a lost board says nothing about the goal, even after the person comes back", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      {:ok, _} = Boards.remove_user_from_board(ctx.board, ctx.member, ctx.owner)
      run_progress_jobs()
      assert [_end] = payloads()

      {:ok, _} = Boards.add_user_to_board(ctx.board, ctx.member, :modify, ctx.owner)
      move!(ctx, hd(ctx.tasks), "Doing")
      run_progress_jobs()

      assert payloads() == []
    end

    test "a plan lost before the end tells only that it is over", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      finish!(ctx, ctx.tasks)
      enforce_plans()

      run_progress_jobs()

      assert_nothing_told(only_payload(), ctx.goal)
    end

    test "a goal with a sixth follow in its place gets its end", ctx do
      follow!(ctx, ctx.iphone, ctx.goal, hours_ago(1))
      # Four more, so the finished goal's place is needed for the next one.
      for _ <- 1..4,
          do: follow!(ctx, ctx.iphone, task_fixture(ctx.cols["Ready"], %{type: :goal}))

      ctx.goal |> change(archived_at: DateTime.utc_now(:second)) |> Repo.update!()
      sixth = task_fixture(ctx.cols["Ready"], %{type: :goal})
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, sixth.id, activity("sixth"))
      run_progress_jobs()

      assert [%{goal_id: goal_id}] = Enum.filter(payloads(), &(&1.event == :end))
      assert goal_id == ctx.goal.id
    end

    test "stopping, signing out and revoking say nothing", ctx do
      stopped = follow!(ctx, ctx.iphone, ctx.goal)
      :ok = GoalProgress.stop(ctx.scope, ctx.iphone, ctx.goal.id)
      android = android!(ctx)
      revoked = follow!(ctx, android, ctx.goal)
      {:ok, _} = Devices.revoke_device(ctx.scope, android)

      finish!(ctx, ctx.tasks)
      run_progress_jobs()

      assert payloads() == []
      assert %{ended_at: %DateTime{}, activity_token: nil} = reload_follow(stopped)
      assert %{ended_at: %DateTime{}} = reload_follow(revoked)
    end

    test "a device signed out before its end message is sent gets none", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      finish!(ctx, ctx.tasks)
      give_turns()

      # give_turns/0 ran the goal's job; the end message waits.
      assert %{message_due_at: %DateTime{}} = ended = reload_follow(follower)
      {:ok, _} = Devices.revoke_device(ctx.scope, ctx.iphone)
      run_progress_jobs()

      assert payloads() == []

      assert %{activity_token: nil, message_due_at: nil, ended_at: ended_at} =
               reload_follow(follower)

      assert ended_at == ended.ended_at
    end

    test "the end job sent twice sends one message", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      finish!(ctx, ctx.tasks)
      run_progress_jobs()
      assert [_end] = payloads()

      assert :ok = perform_job(GoalProgressWorker, %{ended_follower_id: follower.id})
      assert payloads() == []
    end
  end

  describe "a goal that is finished and then reopened" do
    test "a reopened goal after its end sends nothing more", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      finish!(ctx, ctx.tasks)
      run_progress_jobs()
      assert %{event: :end} = only_payload()

      move!(ctx, hd(ctx.tasks), "Doing")
      assert Repo.get!(Task, ctx.goal.id).status != :completed
      run_progress_jobs()

      assert payloads() == []
    end

    test "following it again works", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      finish!(ctx, ctx.tasks)
      run_progress_jobs()
      move!(ctx, hd(ctx.tasks), "Doing")
      sent_progress()

      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("again"))
      run_progress_jobs()

      assert %{event: :update, doing: 1, completed: 2} = only_payload()
    end

    test "reopened before its jobs ran, it goes on as if nothing happened", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)

      finish!(ctx, ctx.tasks)
      move!(ctx, hd(ctx.tasks), "Doing")
      run_progress_jobs()

      assert %{event: :update, doing: 1, completed: 2} = only_payload()
      assert is_nil(reload_follow(follower).ended_at)
    end

    test "reopened while its end message waits, it still ends once", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      finish!(ctx, ctx.tasks)
      give_turns()

      move!(ctx, hd(ctx.tasks), "Doing")
      run_progress_jobs()

      payload = only_payload()
      assert %{event: :end, finished: false, completed: 2} = payload
      assert payload.dismiss_at == payload.at
    end

    test "followed again before the old end message went, the new follow gets no end", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      finish!(ctx, ctx.tasks)
      give_turns()
      move!(ctx, hd(ctx.tasks), "Doing")

      {:ok, again} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("again"))
      run_progress_jobs()

      assert %{event: :update} = only_payload()
      assert %{ended_at: nil, activity_token: "again"} = reload_follow(again)
    end
  end

  # -- 12 hours and the sweep ---------------------------------------------------------

  describe "the sweep" do
    defp sweep, do: perform_job(GoalProgressWorker, %{})

    test "a follow older than 12 hours is ended", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      started!(follower, hours_ago(13))

      assert :ok = sweep()
      run_progress_jobs()

      payload = only_payload()
      assert %{event: :end, finished: false, total: 3} = payload
      assert payload.dismiss_at == payload.at
      assert %{ended_at: %DateTime{}, activity_token: nil} = reload_follow(follower)
    end

    test "a follow is over at exactly 12 hours and not a minute before", ctx do
      other = task_fixture(ctx.cols["Ready"], %{type: :goal})
      over_at = hours_ago(12)
      ctx |> follow!(ctx.iphone, ctx.goal) |> started!(over_at)
      ctx |> follow!(ctx.iphone, other) |> started!(DateTime.add(over_at, 60))

      assert :ok = sweep()

      assert GoalProgressFollower |> where([f], is_nil(f.ended_at)) |> Repo.all() |> length() == 1
      assert [_one] = jobs("ended_follower_id")
    end

    test "a change after 12 hours ends the follow without waiting for the sweep", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      started!(follower, hours_ago(12))

      move!(ctx, hd(ctx.tasks), "Doing")
      run_progress_jobs()

      assert %{event: :end, doing: 1} = only_payload()
    end

    test "a goal that went with its board ends its follows", ctx do
      follower = ctx |> follow!(ctx.iphone, ctx.goal) |> started!(hours_ago(1))
      {:ok, _} = Boards.delete_board(ctx.board, ctx.owner)

      assert :ok = sweep()
      run_progress_jobs()

      assert_nothing_told(only_payload(), ctx.goal)
      assert is_nil(Repo.get(GoalProgressFollower, follower.id))
    end

    test "a goal that was over before anything looked is ended", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      ctx.goal |> change(status: :completed, completed_at: hours_ago(1)) |> Repo.update!()

      # A follow of this very second is left to the next sweep.
      Repo.update_all(GoalProgressFollower, set: [started_at: hours_ago(1)])
      assert :ok = sweep()
      run_progress_jobs()

      assert %{event: :end, finished: true} = only_payload()
    end

    test "a follow that still runs is left alone", ctx do
      follower = ctx |> follow!(ctx.iphone, ctx.goal) |> started!(hours_ago(1))

      assert :ok = sweep()

      assert %{ended_at: nil, activity_token: "live-" <> _} = reload_follow(follower)
      assert all_enqueued(worker: GoalProgressWorker) == []
    end

    test "an end message that never went is given up after two hours", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      finish!(ctx, ctx.tasks)
      give_turns()
      Repo.delete_all(Oban.Job)

      assert :ok = sweep()

      assert %{activity_token: "live-" <> _, message_due_at: %DateTime{}} =
               reload_follow(follower)

      Repo.update_all(GoalProgressFollower, set: [ended_at: hours_ago(3)])
      assert :ok = sweep()

      assert %{activity_token: nil, message_due_at: nil} = reload_follow(follower)
      assert payloads() == []
    end

    test "the ended rows of a goal deleted later are deleted", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      :ok = GoalProgress.stop(ctx.scope, ctx.iphone, ctx.goal.id)
      assert :ok = sweep()
      assert reload_follow(follower)

      Task |> Repo.get!(ctx.goal.id) |> Repo.delete!()
      assert :ok = sweep()

      assert is_nil(Repo.get(GoalProgressFollower, follower.id))
    end

    test "it runs every five minutes" do
      crontab =
        :kanban
        |> Application.fetch_env!(Oban)
        |> Keyword.fetch!(:plugins)
        |> Keyword.fetch!(Oban.Plugins.Cron)
        |> Keyword.fetch!(:crontab)

      assert {"*/5 * * * *", GoalProgressWorker} in crontab
    end
  end

  # -- slow-downs and dead tokens --------------------------------------------------------

  describe "an answer that messages come too fast" do
    test "a slow-down answer is retried later", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      answer_next_progress({:error, :rate_limited})
      move!(ctx, hd(ctx.tasks), "Doing")
      give_turns()
      run_once()
      assert [_refused] = payloads()

      assert [%{state: "scheduled", scheduled_at: at}] = jobs("follower_id")
      assert_in_delta DateTime.diff(at, DateTime.utc_now(), :millisecond), 30_000, 4_000
      assert %{ended_at: nil, last_state: %{"doing" => 0}} = reload_follow(follower)

      run_progress_jobs()
      assert %{doing: 1} = only_payload()
    end

    test "the retry sends the newest counts", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      answer_next_progress({:error, :rate_limited})
      [first, second | _] = ctx.tasks
      move!(ctx, first, "Doing")
      give_turns()
      run_once()
      assert [%{doing: 1}] = payloads()

      move!(ctx, second, "Doing")
      run_progress_jobs()

      assert %{doing: 2} = only_payload()
    end

    test "an unavailable service is retried like a slow-down", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      answer_next_progress({:error, :service_unavailable})
      move!(ctx, hd(ctx.tasks), "Doing")

      run_progress_jobs()

      assert [%{doing: 1}, %{doing: 1}] = payloads()
    end

    test "a message that was not answered may have arrived, so the counts before it go again",
         ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      answer_next_progress({:error, :timeout})
      move!(ctx, hd(ctx.tasks), "Doing")
      give_turns()
      run_once()
      assert [%{doing: 1}] = payloads()

      move!(ctx, hd(ctx.tasks), "Ready")
      run_progress_jobs()

      assert %{doing: 0} = only_payload()
    end

    test "a message that was refused did not arrive, so the counts before it stay unsent", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      answer_next_progress({:error, :rate_limited})
      move!(ctx, hd(ctx.tasks), "Doing")
      give_turns()
      run_once()
      assert [%{doing: 1}] = payloads()

      move!(ctx, hd(ctx.tasks), "Ready")
      run_progress_jobs()

      assert payloads() == []
    end

    test "a later change that already has its turn takes over from the retry", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      [first, second | _] = ctx.tasks

      answer_next_progress(fn _follower ->
        move!(ctx, second, "Doing")
        :ok = perform_job(GoalProgressWorker, %{goal_id: ctx.goal.id})
        {:error, :rate_limited}
      end)

      move!(ctx, first, "Doing")
      give_turns()
      run_once()
      assert [%{doing: 1}] = payloads()
      assert [_the_later_one] = jobs("follower_id")

      run_progress_jobs()
      assert %{doing: 2} = only_payload()
    end

    test "each wait is twice as long, and never more than ten minutes", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      answer_progress({:error, :rate_limited})
      move!(ctx, hd(ctx.tasks), "Doing")
      due_at = DateTime.utc_now()

      waits =
        for snoozed <- 0..7 do
          follower |> reload_follow() |> change(message_due_at: due_at) |> Repo.update!()

          {:snooze, seconds} =
            perform_job(GoalProgressWorker, %{follower_id: follower.id},
              meta: %{"snoozed" => snoozed}
            )

          seconds
        end

      assert waits == [30, 60, 120, 240, 480, 600, 600, 600]
    end

    test "an update is given up after 8 waits, and the next change is sent", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      answer_progress({:error, :rate_limited})
      move!(ctx, hd(ctx.tasks), "Doing")
      run_progress_jobs()

      assert length(payloads()) == 9
      assert jobs("follower_id") == []
      assert %{ended_at: nil, message_due_at: nil} = reload_follow(follower)

      answer_progress(:ok)
      move!(ctx, List.last(ctx.tasks), "Doing")
      run_progress_jobs()
      assert %{doing: 2} = only_payload()
    end

    test "an end message is retried with the newest counts too", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      answer_next_progress({:error, :rate_limited})
      finish!(ctx, ctx.tasks)

      run_progress_jobs()

      assert [%{event: :end, completed: 3}, %{event: :end, completed: 3}] = payloads()
    end

    test "an end message is given up after 8 waits, and the token cleared", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      answer_progress({:error, :rate_limited})
      finish!(ctx, ctx.tasks)

      run_progress_jobs()

      assert length(payloads()) == 9
      assert %{activity_token: nil, message_due_at: nil} = reload_follow(follower)
    end

    test "an answer that will not change is not retried", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      answer_next_progress({:error, :bad_topic})
      move!(ctx, hd(ctx.tasks), "Doing")

      run_progress_jobs()

      assert [_refused] = payloads()
      assert %{ended_at: nil, last_state: %{"doing" => 0}} = reload_follow(follower)
    end
  end

  describe "a dead token" do
    test "a dead activity token ends that follow only", ctx do
      other = task_fixture(ctx.cols["Ready"], %{type: :goal})
      dead = follow!(ctx, ctx.iphone, ctx.goal)
      alive = follow!(ctx, ctx.iphone, other)
      answer_next_progress(:unregistered)

      move!(ctx, hd(ctx.tasks), "Doing")
      run_progress_jobs()

      assert [_refused] = payloads()

      assert %{ended_at: %DateTime{}, activity_token: nil, message_due_at: nil} =
               reload_follow(dead)

      assert is_nil(reload_follow(alive).ended_at)
      assert Repo.reload!(ctx.iphone).push_token == "device-token"
    end

    test "a token replaced while the message was sent keeps the follow", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)

      answer_next_progress(fn _follower ->
        {:ok, _} =
          GoalProgress.replace_token(ctx.scope, ctx.iphone, ctx.goal.id, activity("newer"))

        :unregistered
      end)

      move!(ctx, hd(ctx.tasks), "Doing")
      run_progress_jobs()

      assert %{ended_at: nil, activity_token: "newer"} = reload_follow(follower)
    end

    test "a message to a token that was replaced meanwhile is sent to the new one", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      test_pid = self()

      answer_next_progress(fn _follower ->
        {:ok, _} =
          GoalProgress.replace_token(ctx.scope, ctx.iphone, ctx.goal.id, activity("newer"))

        :ok
      end)

      answer_next_progress(fn follower ->
        send(test_pid, {:sent_to, follower.activity_token})
        :ok
      end)

      move!(ctx, hd(ctx.tasks), "Doing")
      run_progress_jobs()

      assert_received {:sent_to, "newer"}
      assert [%{doing: 1}, %{doing: 1}] = payloads()
    end

    test "a dead Android token is cleared from the device, which keeps its follow", ctx do
      android = android!(ctx)
      follower = follow!(ctx, android, ctx.goal)
      answer_progress(:unregistered)

      move!(ctx, hd(ctx.tasks), "Doing")
      run_progress_jobs()

      assert is_nil(Repo.reload!(android).push_token)
      assert is_nil(reload_follow(follower).ended_at)
    end

    test "a dead token at the end closes the follow", ctx do
      android = android!(ctx)
      iphone_follow = follow!(ctx, ctx.iphone, ctx.goal)
      android_follow = follow!(ctx, android, ctx.goal)
      answer_progress(:unregistered)

      finish!(ctx, ctx.tasks)
      run_progress_jobs()

      assert %{activity_token: nil, message_due_at: nil} = reload_follow(iphone_follow)
      assert %{message_due_at: nil, ended_at: %DateTime{}} = reload_follow(android_follow)
      assert is_nil(Repo.reload!(android).push_token)
    end
  end

  # -- telemetry and secrets --------------------------------------------------------------

  describe "telemetry" do
    setup do
      attach_telemetry(@progress)
      :ok
    end

    test "a sent message has its platform and result and nothing else", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)

      assert_received {:telemetry_event, @progress, %{count: 1}, metadata}
      assert metadata == %{platform: :ios, result: :sent}
    end

    test "a refused message has a bounded reason", ctx do
      follow!(ctx, android!(ctx), ctx.goal)
      assert_received {:telemetry_event, @progress, _count, %{result: :sent}}
      answer_progress({:error, "a text Google sent"})

      move!(ctx, hd(ctx.tasks), "Doing")
      run_progress_jobs()

      assert_received {:telemetry_event, @progress, %{count: 1}, metadata}
      assert metadata == %{platform: :android, result: :rejected}
    end

    test "a last message to a dead token is counted too", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      assert_received {:telemetry_event, @progress, _count, %{result: :sent}}
      answer_progress(:unregistered)

      finish!(ctx, ctx.tasks)
      run_progress_jobs()

      assert_received {:telemetry_event, @progress, _count, %{result: :unregistered}}
    end

    test "a message that was not needed emits nothing", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      assert_received {:telemetry_event, @progress, _count, _metadata}

      {:ok, _} = ctx.tasks |> hd() |> Tasks.update_task(%{"title" => "Another name"})
      run_progress_jobs()

      refute_received {:telemetry_event, @progress, _count, _metadata}
    end
  end

  describe "secrets" do
    test "every job holds ids only", ctx do
      follower = follow!(ctx, ctx.iphone, ctx.goal)
      move!(ctx, hd(ctx.tasks), "Doing")
      finish!(ctx, ctx.tasks)
      run_progress_jobs()

      args = from(j in Oban.Job, where: j.queue == "push", select: j.args) |> Repo.all()

      assert args |> Enum.uniq() |> Enum.sort() ==
               Enum.sort([
                 %{"goal_id" => ctx.goal.id},
                 %{"follower_id" => follower.id},
                 %{"ended_follower_id" => follower.id}
               ])
    end

    test "a refused message logs no token, title or count", ctx do
      follow!(ctx, ctx.iphone, ctx.goal)
      answer_next_progress({:error, "live-#{ctx.goal.id} Ship the apps"})
      move!(ctx, hd(ctx.tasks), "Doing")

      log = capture_log(fn -> run_progress_jobs() end)

      assert log =~ "goal progress not sent"
      assert log =~ "rejected"
      refute log =~ "live-#{ctx.goal.id}"
      refute log =~ "Ship the apps"
    end
  end
end
