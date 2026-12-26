defmodule Kanban.Notifications.AgentWaitingWorkerTest do
  # async: false - one test switches paid plans on for the whole application.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.PlansHelpers
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.AgentFollows.AgentFollow
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Notifications
  alias Kanban.Notifications.AgentWaitingWorker
  alias Kanban.Notifications.EmailWorker
  alias Kanban.Notifications.Notification
  alias Kanban.Plans
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias KanbanWeb.AgentKey

  setup do
    owner = user_fixture()
    follower = user_fixture()
    board = ai_optimized_board_fixture(owner)
    {:ok, _} = Boards.add_user_to_board(board, follower, :read_only, owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    ctx = %{owner: owner, follower: follower, board: board, cols: cols}

    Map.put(ctx, :task, claim(ctx, "Claude"))
  end

  defp claim(ctx, agent) do
    task = task_fixture(ctx.cols["Ready"], %{title: "Ship the inbox"})
    {:ok, claimed, _hook} = Tasks.claim_next_task([], ctx.owner, ctx.board.id, task.identifier)
    claimed |> Ecto.Changeset.change(claimed_by_agent: agent) |> Repo.update!()
    claimed
  end

  defp follow(ctx, name \\ "Claude", user \\ nil) do
    Repo.insert!(%AgentFollow{
      user_id: (user || ctx.follower).id,
      agent_name: name,
      owner_key: Integer.to_string(ctx.owner.id)
    })
  end

  # The report a plugin sends, received `seconds_ago`.
  defp report(ctx, task, events, seconds_ago) do
    now = DateTime.add(DateTime.utc_now(), -seconds_ago, :second)
    held = Task |> Repo.get!(task.id) |> Repo.preload(:column)
    params = %{"claim_id" => task.claim_id, "events" => events}

    assert {:ok, _} =
             ctx.owner |> Scope.for_user() |> AgentActivity.record_events(held, params, now: now)
  end

  defp started(kind), do: %{"step" => "user_wait", "state" => "started", "kind" => kind}
  defp finished, do: %{"step" => "user_wait", "state" => "finished"}

  defp wait(ctx, kind \\ "permission", seconds_ago \\ 120),
    do: report(ctx, ctx.task, [started(kind)], seconds_ago)

  # Oldest first.
  defp jobs, do: [worker: AgentWaitingWorker] |> all_enqueued() |> Enum.reverse()

  defp run(%Oban.Job{args: args}), do: perform_job(AgentWaitingWorker, args)

  defp run_all, do: Enum.each(jobs(), &assert(run(&1) == :ok))

  defp rows, do: Notification |> where(event_type: :agent_waiting) |> order_by(:id) |> Repo.all()

  test "a follower is told two minutes into a wait", ctx do
    follow(ctx)
    wait(ctx)
    assert rows() == []

    run_all()

    assert [row] = rows()
    assert row.user_id == ctx.follower.id
    assert row.board_id == ctx.board.id
    assert row.task_id == ctx.task.id
    assert row.title == "#{ctx.task.identifier}: Ship the inbox"
    assert row.body == nil
    assert row.actor_name == nil

    key = AgentKey.encode({"Claude", Integer.to_string(ctx.owner.id)})
    assert row.url_path == "/agents/live/#{key}"
    started_at = Repo.get!(Task, ctx.task.id).user_wait_started_at

    assert row.metadata == %{
             "kind" => "permission",
             "started_at" => DateTime.to_iso8601(started_at)
           }

    assert row.dedupe_key ==
             "agent_waiting:#{ctx.task.claim_id}:#{DateTime.to_unix(started_at, :microsecond)}"

    assert_enqueued(worker: EmailWorker, args: %{notification_id: row.id})
  end

  test "a wait that ended before the job runs sends nothing", ctx do
    follow(ctx)
    wait(ctx)
    report(ctx, ctx.task, [finished()], 1)

    run_all()
    assert rows() == []
  end

  test "a retried job does not notify twice", ctx do
    follow(ctx)
    wait(ctx)

    run_all()
    run_all()
    assert [_one] = rows()
  end

  test "an agent with no follower sends nothing", ctx do
    wait(ctx)

    run_all()
    assert rows() == []
  end

  test "a wait replaced by a newer one is not notified by the old job", ctx do
    follow(ctx)
    wait(ctx, "permission", 130)
    report(ctx, ctx.task, [finished(), started("question")], 5)

    assert [old, new] = jobs()
    assert run(old) == :ok
    assert rows() == []

    assert run(new) == :ok
    assert [%{metadata: %{"kind" => "question"}}] = rows()
  end

  test "a second wait has its own notification", ctx do
    follow(ctx)
    wait(ctx, "permission", 600)
    run_all()

    report(ctx, ctx.task, [finished()], 400)
    wait(ctx, "permission", 130)
    run_all()

    assert [first, second] = rows()
    refute first.dedupe_key == second.dedupe_key
  end

  test "a wait that changed its kind is notified once, with the kind it has now", ctx do
    follow(ctx)
    wait(ctx, "permission", 130)
    wait(ctx, "question", 60)

    run_all()
    assert [%{metadata: %{"kind" => "question"}}] = rows()
  end

  test "a task released before the job runs sends nothing", ctx do
    follow(ctx)
    wait(ctx)

    {:ok, _} =
      Task
      |> Repo.get!(ctx.task.id)
      |> Repo.preload(:column)
      |> Tasks.unclaim_task(ctx.owner, nil)

    run_all()
    assert rows() == []
  end

  test "a task that left Doing before the job runs sends nothing", ctx do
    follow(ctx)
    wait(ctx)
    {:ok, _} = Task |> Repo.get!(ctx.task.id) |> Tasks.move_task(ctx.cols["Review"], 0)

    run_all()
    assert rows() == []
  end

  test "a claim that ran out before the job runs sends nothing", ctx do
    follow(ctx)
    wait(ctx)

    Task
    |> where(id: ^ctx.task.id)
    |> Repo.update_all(set: [claim_expires_at: :second |> DateTime.utc_now() |> DateTime.add(-5)])

    run_all()
    assert rows() == []
  end

  test "a task deleted before the job runs sends nothing and logs nothing", ctx do
    follow(ctx)
    wait(ctx)
    [job] = jobs()
    Task |> Repo.get!(ctx.task.id) |> Repo.delete!()

    assert capture_log([level: :warning], fn -> assert run(job) == :ok end) == ""
    assert rows() == []
  end

  test "a follower who left the board is not told", ctx do
    follow(ctx)
    wait(ctx)
    {:ok, _} = Boards.remove_user_from_board(ctx.board, ctx.follower, ctx.owner)

    run_all()
    assert rows() == []
  end

  test "followers on a free board are told", ctx do
    follow(ctx)
    wait(ctx)
    enforce_plans()
    refute Plans.board_unlocked?(ctx.board.id)

    run_all()
    assert [%{user_id: user_id}] = rows()
    assert user_id == ctx.follower.id
  end

  test "someone who follows an agent of the same name under another owner is not told", ctx do
    Repo.insert!(%AgentFollow{
      user_id: ctx.follower.id,
      agent_name: "Claude",
      owner_key: Integer.to_string(ctx.follower.id)
    })

    wait(ctx)
    run_all()
    assert rows() == []
  end

  test "a follower who turned in-app and email off gets nothing", ctx do
    follow(ctx)

    {:ok, _} =
      ctx.follower
      |> Scope.for_user()
      |> Notifications.update_preference(:agent_waiting, %{in_app: false, email: false})

    wait(ctx)
    run_all()
    assert rows() == []
  end

  test "a subagent's wait opens its parent agent's details", ctx do
    follow(ctx)
    task = claim(ctx, "Claude (stride:task-runner)")
    report(ctx, task, [started("question")], 120)

    run_all()
    assert [row] = rows()
    assert row.task_id == task.id

    assert "/agents/live/" <> key = row.url_path
    assert AgentKey.decode(key) == {:ok, {"Claude", Integer.to_string(ctx.owner.id)}}
  end

  test "an agent whose name makes its path too long opens the task", ctx do
    name = String.duplicate("あ", 60)
    follow(ctx, name)
    task = claim(ctx, name)
    report(ctx, task, [started("question")], 120)

    run_all()
    assert [row] = rows()
    assert row.url_path == "/boards/#{ctx.board.id}/tasks/#{task.id}/edit"
  end

  test "a credential in the task's title is redacted", ctx do
    follow(ctx)
    token = "ghp_" <> String.duplicate("a1B2", 9)

    Task
    |> Repo.get!(ctx.task.id)
    |> Ecto.Changeset.change(title: "Rotate #{token}")
    |> Repo.update!()

    wait(ctx)
    run_all()

    assert [row] = rows()
    refute row.title =~ token
    assert row.title =~ "Rotate [redacted: "
  end

  test "a job with an unreadable time is cancelled", ctx do
    assert {:cancel, _reason} =
             perform_job(AgentWaitingWorker, %{task_id: ctx.task.id, started_at: "yesterday"})
  end

  describe "schedule/2" do
    test "schedules one job two minutes after the start, however often it is called", ctx do
      started_at = DateTime.utc_now()

      assert {:ok, %{conflict?: false} = job} =
               AgentWaitingWorker.schedule(ctx.task.id, started_at)

      assert DateTime.diff(job.scheduled_at, started_at, :microsecond) == 120_000_000
      assert {:ok, %{conflict?: true}} = AgentWaitingWorker.schedule(ctx.task.id, started_at)

      later = DateTime.add(started_at, 1, :microsecond)
      assert {:ok, %{conflict?: false}} = AgentWaitingWorker.schedule(ctx.task.id, later)
    end

    test "a finished job still keeps the same wait from having a second", ctx do
      started_at = DateTime.utc_now()
      {:ok, job} = AgentWaitingWorker.schedule(ctx.task.id, started_at)
      job |> Ecto.Changeset.change(state: "completed") |> Repo.update!()

      assert {:ok, %{conflict?: true}} = AgentWaitingWorker.schedule(ctx.task.id, started_at)
    end
  end
end
