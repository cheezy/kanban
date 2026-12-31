defmodule KanbanWeb.AgentsChannelActivityTest do
  @moduledoc """
  What an agent's reports and its silence push on `me:agents` (W3415): a step gathered
  for five intervals, a failed hook and a wait for the user within one, and a task in
  Doing that goes Silent or Stuck with no event at all.
  """
  # async: false - the coalescer interval is global, and the channel process shares
  # the test's sandbox connection.
  use KanbanWeb.ChannelCase, async: false

  import Ecto.Query, only: [from: 2]
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.DevicesFixtures
  import Kanban.TasksFixtures

  alias Kanban.AgentActivity
  alias Kanban.ApiTokens
  alias Kanban.Boards
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias KanbanWeb.AgentsChannel
  alias KanbanWeb.Coalescer
  alias KanbanWeb.SocketToken
  alias KanbanWeb.UserSocket

  @title "Add the member table"
  @silent_seconds 30 * 60
  @stuck_seconds 60 * 60

  setup do
    previous = Application.fetch_env(:kanban, Coalescer)
    set_interval(20)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:kanban, Coalescer, value)
        :error -> Application.delete_env(:kanban, Coalescer)
      end
    end)

    user = user_fixture()
    scope = user_scope_fixture(user)
    {device, _tokens} = device_with_tokens_fixture(scope, %{app_version: "1.0.0", locale: "en"})
    board = ai_optimized_board_fixture(user)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})

    %{user: user, scope: scope, device: device, board: board, cols: cols}
  end

  defp set_interval(ms), do: Application.put_env(:kanban, Coalescer, interval_ms: ms)

  defp seconds_ago(seconds), do: DateTime.add(DateTime.utc_now(), -seconds, :second)

  # A task claimed three hours ago whose agent last sent a signal ten seconds ago.
  defp held_task(ctx, attrs \\ %{}) do
    task = task_fixture(ctx.cols["Ready"], %{title: @title})
    {:ok, held, _hook} = Tasks.claim_next_task([], ctx.user, ctx.board.id, task.identifier)

    fields = %{
      claimed_by_agent: "Claude",
      claimed_at: 10_800 |> seconds_ago() |> DateTime.truncate(:second),
      last_signal_at: seconds_ago(10)
    }

    held |> Ecto.Changeset.change(Map.merge(fields, attrs)) |> Repo.update!()
  end

  defp report(ctx, held, events) do
    task = held.id |> Tasks.get_task!() |> Repo.preload(:column, force: true)
    params = %{"claim_id" => held.claim_id, "events" => List.wrap(events)}
    assert {:ok, _} = AgentActivity.record_events(ctx.scope, task, params)
  end

  defp step(name, state \\ "started"), do: %{"step" => name, "state" => state}

  defp heartbeat, do: %{"step" => "heartbeat"}

  defp wait(kind), do: "user_wait" |> step() |> Map.put("kind", kind)
  defp failed_hook, do: "after_doing" |> step("failed") |> Map.put("attempt", 1)

  defp join!(device) do
    {token, _expires_at} = SocketToken.sign(device)
    {:ok, socket} = connect(UserSocket, %{"token" => token})
    {:ok, _reply, socket} = subscribe_and_join(socket, AgentsChannel, "me:agents")
    socket
  end

  # Joins, and gives the first push with it.
  defp joined(device) do
    socket = join!(device)
    assert_push "agents", payload
    {socket, payload}
  end

  defp assigns(socket), do: :sys.get_state(socket.channel_pid).assigns

  # The time until the rebuild that is asked for, or nil when none is.
  defp rebuild_in_ms(socket) do
    if timer = assigns(socket).coalescer.timer, do: Process.read_timer(timer)
  end

  # The time until the channel reads the roster again by itself, or nil.
  defp checks_in_ms(socket) do
    if timer = assigns(socket).rebuild_timer, do: Process.read_timer(timer)
  end

  defp titles(%{data: %{agents: agents}}), do: Enum.map(agents, & &1.current_task.title)

  defp only_agent(%{data: %{agents: [agent]}}), do: agent

  defp count_rebuilds(socket, fun) do
    :erlang.trace(socket.channel_pid, true, [:receive])
    fun.()
    Process.sleep(300)
    :erlang.trace(socket.channel_pid, false, [:receive])
    rebuilds(socket.channel_pid)
  end

  defp rebuilds(pid) do
    receive do
      {:trace, ^pid, :receive, :rebuild} -> 1 + rebuilds(pid)
    after
      0 -> 0
    end
  end

  describe "a report" do
    test "a step event pushes the new state", ctx do
      held = held_task(ctx)
      {_socket, _payload} = joined(ctx.device)

      report(ctx, held, step("explorer"))

      assert_push "agents", payload, 1_000
      assert titles(payload) == ["Exploring · " <> @title]
    end

    test "an activity report through POST /api/tasks/:id/activity reaches a joined me:agents channel",
         ctx do
      held = held_task(ctx)
      {_socket, _payload} = joined(ctx.device)
      {:ok, {_token, plain}} = ApiTokens.create_api_token(ctx.user, ctx.board, %{"name" => "A"})
      params = %{"claim_id" => held.claim_id, "events" => [step("implementation")]}

      assert %{"accepted" => 1} =
               Phoenix.ConnTest.build_conn()
               |> Plug.Conn.put_req_header("authorization", "Bearer " <> plain)
               |> Phoenix.ConnTest.dispatch(
                 KanbanWeb.Endpoint,
                 :post,
                 "/api/tasks/#{held.id}/activity",
                 params
               )
               |> Phoenix.ConnTest.json_response(202)

      assert_push "agents", payload, 1_000
      assert titles(payload) == ["Implementing · " <> @title]
    end

    test "the start and the end of a wait for the user each push", ctx do
      held = held_task(ctx)
      report(ctx, held, step("explorer"))
      {_socket, _payload} = joined(ctx.device)

      report(ctx, held, wait("permission"))
      assert_push "agents", payload, 1_000
      assert titles(payload) == ["Needs your permission · " <> @title]

      report(ctx, held, step("user_wait", "finished"))
      assert_push "agents", payload, 1_000
      assert titles(payload) == ["Exploring · " <> @title]
    end

    test "an event that changes nothing in the body pushes nothing", ctx do
      held_task(ctx)
      {socket, _payload} = joined(ctx.device)

      event = {:agent_activity, %{step: "explorer", state: "started"}}
      assert count_rebuilds(socket, fn -> send(socket.channel_pid, event) end) == 1
      refute_push "agents", _payload, 0
    end

    test "a heartbeat asks for no rebuild", ctx do
      held = held_task(ctx)
      {socket, _payload} = joined(ctx.device)

      report(ctx, held, %{"step" => "heartbeat"})

      assert rebuild_in_ms(socket) == nil
    end

    # Edge case: many events at once.
    test "twenty step events close together make one rebuild", ctx do
      # A wait too long to end during the test, however slow the computer is.
      set_interval(60_000)
      held = held_task(ctx)
      {socket, _payload} = joined(ctx.device)

      timers =
        for n <- 1..20 do
          report(ctx, held, step(Enum.at(["explorer", "planner"], rem(n, 2))))
          assigns(socket).coalescer.timer
        end

      # The first report's timer still runs after the last, so one rebuild follows them all.
      assert [timer] = Enum.uniq(timers)
      assert Process.read_timer(timer) > 0

      send(socket.channel_pid, :rebuild)
      assert_push "agents", payload, 1_000
      assert titles(payload) == ["Planning · " <> @title]
      assert rebuild_in_ms(socket) == nil
    end
  end

  describe "how long a change waits" do
    setup do
      set_interval(1_000)
    end

    test "a step waits up to five seconds", ctx do
      held = held_task(ctx)
      {socket, _payload} = joined(ctx.device)

      report(ctx, held, step("explorer"))
      assert rebuild_in_ms(socket) in 3_000..5_000
    end

    test "a hook outcome that came with a completion waits as long as a step", ctx do
      {socket, _payload} = joined(ctx.device)

      send(socket.channel_pid, {:agent_activity, %{step: "after_doing", state: "finished"}})
      assert rebuild_in_ms(socket) in 3_000..5_000
    end

    test "a failed hook pushes within the short time", ctx do
      held = held_task(ctx)
      {socket, _payload} = joined(ctx.device)

      report(ctx, held, failed_hook())
      assert rebuild_in_ms(socket) in 0..1_000
    end

    test "a failed hook that came with a completion pushes within the short time", ctx do
      {socket, _payload} = joined(ctx.device)

      send(socket.channel_pid, {:agent_activity, %{step: "after_doing", state: "failed"}})
      assert rebuild_in_ms(socket) in 0..1_000
    end

    # Edge case: an urgent event while a longer wait runs.
    test "a wait for the user does not wait for the steps before it", ctx do
      held = held_task(ctx)
      {socket, _payload} = joined(ctx.device)

      report(ctx, held, step("explorer"))
      assert rebuild_in_ms(socket) > 1_000

      report(ctx, held, wait("question"))
      assert rebuild_in_ms(socket) in 0..1_000

      # A step after it does not put it off again.
      report(ctx, held, step("planner"))
      assert rebuild_in_ms(socket) in 0..1_000
    end
  end

  describe "a quiet agent heard again (W3441)" do
    # Ten tasks, each held by its own agent, that went Quiet three minutes ago.
    defp ten_quiet(ctx) do
      for n <- 1..10,
          do: held_task(ctx, %{claimed_by_agent: "Agent #{n}", last_signal_at: seconds_ago(180)})
    end

    defp signals(%{data: %{agents: agents}}) do
      Map.new(agents, fn %{current_tasks: [task]} = agent ->
        {agent.name, {agent.signal, task.signal, task.last_signal_at}}
      end)
    end

    test "the push after a quiet spell carries the new last_signal_at", ctx do
      held = held_task(ctx, %{last_signal_at: seconds_ago(180)})
      {_socket, payload} = joined(ctx.device)
      assert %{signal: :quiet, current_tasks: [%{last_signal_at: before}]} = only_agent(payload)
      assert before == held.last_signal_at

      report(ctx, held, heartbeat())

      assert_push "agents", payload, 1_000
      assert %{signal: :active, current_tasks: [%{last_signal_at: at}]} = only_agent(payload)
      assert at == Tasks.get_task!(held.id).last_signal_at
      assert DateTime.after?(at, before)
    end

    test "waits up to five seconds, and an urgent change brings it forward", ctx do
      set_interval(1_000)
      held = held_task(ctx, %{last_signal_at: seconds_ago(180)})
      {socket, _payload} = joined(ctx.device)

      report(ctx, held, heartbeat())
      assert rebuild_in_ms(socket) in 3_000..5_000

      report(ctx, held, failed_hook())
      assert rebuild_in_ms(socket) in 0..1_000
    end

    # Edge case: many agents that turn Active in the same second.
    test "ten updates within five seconds make one push", ctx do
      # A wait too long to end during the test, however slow the computer is.
      set_interval(60_000)
      held = ten_quiet(ctx)
      {socket, _payload} = joined(ctx.device)

      timers =
        for task <- held do
          report(ctx, task, heartbeat())
          assigns(socket).coalescer.timer
        end

      # All ten wait on the timer the first one set.
      assert [timer] = Enum.uniq(timers)
      assert Process.read_timer(timer) > 60_000

      send(socket.channel_pid, :rebuild)
      assert_push "agents", _payload, 1_000
      assert rebuild_in_ms(socket) == nil
      refute_push "agents", _payload, 0
    end

    test "the one push carries every agent's new time", ctx do
      set_interval(60_000)
      held = ten_quiet(ctx)
      {socket, payload} = joined(ctx.device)

      assert signals(payload) ==
               Map.new(held, &{&1.claimed_by_agent, {:quiet, :quiet, &1.last_signal_at}})

      for task <- held, do: report(ctx, task, heartbeat())
      assert rebuild_in_ms(socket) in 60_000..300_000
      send(socket.channel_pid, :rebuild)

      assert_push "agents", payload, 1_000

      assert signals(payload) ==
               Map.new(held, fn task ->
                 at = Tasks.get_task!(task.id).last_signal_at
                 assert DateTime.after?(at, task.last_signal_at)
                 {task.claimed_by_agent, {:active, :active, at}}
               end)
    end

    test "nine agents heard inside the limit ask for nothing, and the tenth's push has all ten",
         ctx do
      set_interval(60_000)
      [quiet | active] = ten_quiet(ctx)

      active =
        for task <- active,
            do: task |> Ecto.Changeset.change(last_signal_at: seconds_ago(60)) |> Repo.update!()

      {socket, _payload} = joined(ctx.device)

      for task <- active, do: report(ctx, task, heartbeat())
      assert rebuild_in_ms(socket) == nil

      report(ctx, quiet, heartbeat())
      assert rebuild_in_ms(socket) in 60_000..300_000
      send(socket.channel_pid, :rebuild)

      assert_push "agents", payload, 1_000

      for task <- [quiet | active] do
        at = Tasks.get_task!(task.id).last_signal_at
        assert {:active, :active, ^at} = signals(payload)[task.claimed_by_agent]
      end
    end
  end

  describe "silence" do
    test "a Doing task that passes its silent limit pushes with no event", ctx do
      held_task(ctx, %{last_signal_at: seconds_ago(@silent_seconds - 1)})
      {_socket, payload} = joined(ctx.device)
      assert %{stuck: false} = only_agent(payload)

      assert_push "agents", payload, 5_000
      assert %{stuck: true, current_task: %{title: "Silent · " <> @title}} = only_agent(payload)
    end

    test "a Doing task that never sent a signal is Stuck an hour after its claim", ctx do
      claimed_at = (@stuck_seconds - 1) |> seconds_ago() |> DateTime.truncate(:second)
      held_task(ctx, %{claimed_at: claimed_at, last_signal_at: nil})
      {_socket, payload} = joined(ctx.device)
      assert %{stuck: false} = only_agent(payload)

      assert_push "agents", payload, 5_000
      assert %{stuck: true} = only_agent(payload)
    end

    # Edge case: the claim runs out while the agent waits for its user.
    test "a wait whose claim runs out pushes with no event", ctx do
      held_task(ctx, %{
        last_signal_at: seconds_ago(7_200),
        user_wait_kind: :question,
        user_wait_started_at: seconds_ago(7_200),
        claim_expires_at: -1 |> seconds_ago() |> DateTime.truncate(:second)
      })

      {_socket, payload} = joined(ctx.device)
      assert %{stuck: false, current_task: %{title: waits}} = only_agent(payload)
      assert waits == "Has a question for you · " <> @title

      assert_push "agents", payload, 5_000
      assert %{stuck: true, current_task: %{title: "Silent · " <> @title}} = only_agent(payload)
    end

    test "a task that signals before its limit is not shown as Silent when the timer fires",
         ctx do
      held = held_task(ctx, %{last_signal_at: seconds_ago(60)})
      {socket, first} = joined(ctx.device)
      assert checks_in_ms(socket) in 1_730_000..1_742_000

      report(ctx, held, heartbeat())
      assert rebuild_in_ms(socket) == nil
      send(socket.channel_pid, :time_passed)

      # Only the time of its last signal is newer.
      assert_push "agents", payload, 1_000

      [before, now] = Enum.map([first, payload], &only_agent/1)
      changed = [:last_active_at, :current_tasks]

      assert Map.drop(now, changed) == Map.drop(before, changed)
      assert [was] = before.current_tasks
      assert [is] = now.current_tasks
      assert DateTime.after?(is.last_signal_at, was.last_signal_at)
      assert Map.delete(is, :last_signal_at) == Map.delete(was, :last_signal_at)
      assert checks_in_ms(socket) in 1_790_000..1_802_000
    end

    # Edge case: a signal just before the silent limit.
    test "a task heard a minute before its silent limit is pushed Active, and then is not Silent",
         ctx do
      held = held_task(ctx, %{last_signal_at: seconds_ago(@silent_seconds - 60)})
      {socket, payload} = joined(ctx.device)
      assert %{signal: :quiet, stuck: false} = only_agent(payload)
      assert checks_in_ms(socket) in 50_000..61_000

      report(ctx, held, heartbeat())
      assert_push "agents", payload, 1_000
      assert %{signal: :active, stuck: false} = only_agent(payload)
      assert checks_in_ms(socket) in 1_790_000..1_802_000
    end

    test "nothing is pushed when the timer fires and no signal came", ctx do
      held_task(ctx)
      {socket, _payload} = joined(ctx.device)

      assert count_rebuilds(socket, fn -> send(socket.channel_pid, :time_passed) end) == 1
      refute_push "agents", _payload, 0
    end

    test "a heartbeat after a silence pushes that the agent is back", ctx do
      held = held_task(ctx, %{last_signal_at: seconds_ago(@silent_seconds + 60)})
      {socket, payload} = joined(ctx.device)
      assert %{stuck: true} = only_agent(payload)
      assert checks_in_ms(socket) == nil

      report(ctx, held, %{"step" => "heartbeat"})

      assert_push "agents", payload, 1_000
      assert %{stuck: false} = only_agent(payload)
    end

    test "the first heartbeat of a claim brings its limit forward", ctx do
      claimed_at = 60 |> seconds_ago() |> DateTime.truncate(:second)
      held = held_task(ctx, %{claimed_at: claimed_at, last_signal_at: nil})
      {socket, _payload} = joined(ctx.device)
      assert checks_in_ms(socket) in 3_530_000..3_542_000

      report(ctx, held, %{"step" => "heartbeat"})

      assert_push "agents", _payload, 1_000
      assert checks_in_ms(socket) in 1_790_000..1_802_000
    end

    # Edge case: no Doing task.
    test "a roster with no Doing task sets no timer", ctx do
      ctx.cols["Review"]
      |> task_fixture()
      |> claim_task_fixture("Claude", ctx.user, %{last_signal_at: seconds_ago(60)})

      {socket, payload} = joined(ctx.device)

      assert %{status: :waiting} = only_agent(payload)
      assert checks_in_ms(socket) == nil
    end

    test "a task already Silent sets no timer", ctx do
      held_task(ctx, %{last_signal_at: seconds_ago(@silent_seconds + 60)})
      {socket, _payload} = joined(ctx.device)

      assert checks_in_ms(socket) == nil
    end
  end

  # Edge case: the rights change while events wait.
  describe "access lost while an event waits" do
    test "an event of a board the person lost pushes nothing about it", ctx do
      other = user_fixture()
      board = ai_optimized_board_fixture(other)
      {:ok, _member} = Boards.add_user_to_board(board, ctx.user, :modify, other)
      column = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Doing"))
      column |> task_fixture() |> claim_task_fixture("Codex", other)

      set_interval(100)
      {socket, payload} = joined(ctx.device)
      assert %{name: "Codex"} = only_agent(payload)

      step = %{kind: :step, board_id: board.id}
      send(socket.channel_pid, {:agent_event, step})

      member = from(m in BoardUser, where: m.user_id == ^ctx.user.id and m.board_id == ^board.id)
      Repo.delete_all(member)

      assert_push "agents", %{data: %{agents: []}}, 2_000

      # Its topic is dropped, so a later event asks for nothing.
      Phoenix.PubSub.broadcast(Kanban.PubSub, "agents:#{board.id}", {:agent_event, step})
      assert rebuild_in_ms(socket) == nil
    end

    test "a device revoked before the rebuild stops the channel", ctx do
      held = held_task(ctx)
      {socket, _payload} = joined(ctx.device)
      ref = Process.monitor(socket.channel_pid)

      report(ctx, held, step("explorer"))
      ctx.device |> Ecto.Changeset.change(revoked_at: DateTime.utc_now(:second)) |> Repo.update!()

      assert_receive {:DOWN, ^ref, :process, _pid, :normal}, 1_000
      refute_push "agents", _payload, 0
    end
  end
end
