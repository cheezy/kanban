defmodule KanbanWeb.AgentsChannelTest do
  @moduledoc """
  Tests for `KanbanWeb.AgentsChannel` on `me:agents` (W2766,
  docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md §7.7).
  """
  # async: false - tests switch the global :plans_enforced application env
  # and the coalescer interval on, and the channel process shares the test's
  # sandbox connection.
  use KanbanWeb.ChannelCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.AgentWorkflowHelpers, only: [set_review_status: 3, valid_complete_params: 0]
  import Kanban.BoardsFixtures
  import Kanban.DevicesFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.AgentActivity
  alias Kanban.Agents
  alias Kanban.Boards
  alias Kanban.Boards.AccessSignal
  alias Kanban.Columns
  alias Kanban.Devices
  alias Kanban.Notifications
  alias Kanban.Notifications.Notification
  alias Kanban.Organizations
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.AgentWorkflow
  alias Kanban.Workspaces
  alias KanbanWeb.AgentsChannel
  alias KanbanWeb.API.Me.AgentJSON
  alias KanbanWeb.Coalescer
  alias KanbanWeb.SocketToken
  alias KanbanWeb.UserSocket

  setup do
    previous = Application.fetch_env(:kanban, Coalescer)
    Application.put_env(:kanban, Coalescer, interval_ms: 20)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:kanban, Coalescer, value)
        :error -> Application.delete_env(:kanban, Coalescer)
      end
    end)

    user = user_fixture()
    scope = user_scope_fixture(user)
    {device, _issued} = device_with_tokens_fixture(scope, %{device_class: :phone})

    %{user: user, scope: scope, device: device}
  end

  defp columns(board), do: board |> Columns.list_columns() |> Map.new(&{&1.name, &1})

  defp with_board(%{user: user} = ctx) do
    board = ai_optimized_board_fixture(user)
    Map.merge(ctx, %{board: board, cols: columns(board)})
  end

  defp agent_task(column, attrs),
    do: task_fixture(column, Map.merge(%{created_by_agent: "Claude"}, attrs))

  defp join_result(device) do
    {token, _expires_at} = SocketToken.sign(device)
    {:ok, socket} = connect(UserSocket, %{"token" => token})
    subscribe_and_join(socket, AgentsChannel, "me:agents")
  end

  defp finish_now(task) do
    task
    |> Ecto.Changeset.change(status: :completed, completed_at: DateTime.utc_now(:second))
    |> Repo.update!()
  end

  # What is left of the channel's timer, or nil when it has none.
  defp remaining_ms(socket) do
    case :sys.get_state(socket.channel_pid).assigns.rebuild_timer do
      nil -> nil
      timer -> Process.read_timer(timer)
    end
  end

  defp join!(device) do
    {:ok, _reply, socket} = join_result(device)
    socket
  end

  defp expected(scope, timezone \\ nil),
    do:
      AgentJSON.index(%{
        overview: Agents.list_agents_for_app(scope, timezone: timezone),
        device: %{
          platform: :ios,
          app_version: "1.0.0 (42)",
          locale: "en-US",
          user_id: scope.user.id
        }
      })

  defp current_titles(%{data: %{agents: agents}}), do: Enum.map(agents, & &1.current_task.title)

  defp agent_names(%{data: %{agents: agents}}), do: Enum.map(agents, & &1.name)

  # A zone and a completion time on opposite sides of a midnight from UTC:
  # from 02:00 UTC, two hours ago in a zone whose midnight was an hour ago
  # (today in UTC, yesterday there); before it, 23:00 UTC yesterday in UTC+2
  # (today there, yesterday in UTC).
  defp zone_splitting_today(%DateTime{hour: hour} = now) when hour >= 2 do
    midnight_hour = DateTime.add(now, -3600).hour

    zone =
      if midnight_hour <= 12,
        do: "Etc/GMT+#{midnight_hour}",
        else: "Etc/GMT-#{24 - midnight_hour}"

    {zone, now |> DateTime.add(-7200) |> DateTime.truncate(:second)}
  end

  defp zone_splitting_today(now) do
    yesterday_23 = %{
      DateTime.add(now, -86_400)
      | hour: 23,
        minute: 0,
        second: 0,
        microsecond: {0, 0}
    }

    {"Etc/GMT-2", yesterday_23}
  end

  # Receives "agents" pushes until one satisfies `fun`, failing after 1s.
  defp assert_agents_until(fun) do
    assert_receive %Phoenix.Socket.Message{event: "agents", payload: payload}, 1_000
    if fun.(payload), do: payload, else: assert_agents_until(fun)
  end

  defp agents_topics(socket) do
    Kanban.PubSub |> Registry.keys(socket.channel_pid) |> Enum.filter(&(&1 =~ ~r/^agents:/))
  end

  defp board_topics(socket) do
    Kanban.PubSub |> Registry.keys(socket.channel_pid) |> Enum.filter(&(&1 =~ ~r/^board:/))
  end

  # A board in an Organization's workspace that `user` reaches only as an
  # org-admin, with no board_users row, so removing them from the
  # Organization ends the access without a board_access_changed notification.
  # The board's owner is a second org-admin, so `user` is not the last one.
  defp derived_org_board(user) do
    organization = organization_fixture()
    owner = user_fixture()
    organization_member_fixture(organization, owner, :org_admin)
    organization_member_fixture(organization, user, :org_admin)
    workspace = org_workspace_fixture(organization)

    board =
      owner
      |> ai_optimized_board_fixture()
      |> Ecto.Changeset.change(workspace_id: workspace.id)
      |> Repo.update!()

    agent_task(columns(board)["Doing"], %{created_by_agent: "Gemini"})
    {organization, board}
  end

  # An Organization where `user` and a second org-admin, `owner`, are
  # org-admins, its workspace, and a personal board of `owner`'s with a
  # Gemini task that `user` cannot see yet.
  defp org_with_personal_board(user) do
    organization = organization_fixture()
    owner = user_fixture()
    organization_member_fixture(organization, owner, :org_admin)
    organization_member_fixture(organization, user, :org_admin)
    workspace = org_workspace_fixture(organization)
    board = ai_optimized_board_fixture(owner)
    agent_task(columns(board)["Doing"], %{created_by_agent: "Gemini"})
    %{organization: organization, owner: owner, workspace: workspace, moved: board}
  end

  defp remove_org_admin!(organization, user),
    do: {:ok, _membership} = Organizations.remove_org_admin(admin_fixture(), organization, user)

  # Counts the :rebuild messages the channel process receives while `fun` runs
  # and until its coalescer has nothing pending.
  defp count_rebuilds(socket, fun) do
    :erlang.trace(socket.channel_pid, true, [:receive])
    fun.()
    assert_eventually(fn -> not pending?(socket) end)
    :erlang.trace(socket.channel_pid, false, [:receive])
    count_traced_rebuilds(socket.channel_pid, 0)
  end

  defp count_traced_rebuilds(pid, count) do
    receive do
      {:trace, ^pid, :receive, :rebuild} -> count_traced_rebuilds(pid, count + 1)
      {:trace, ^pid, :receive, _other} -> count_traced_rebuilds(pid, count)
    after
      0 -> count
    end
  end

  defp assert_eventually(fun, attempts \\ 50) do
    cond do
      fun.() ->
        true

      attempts == 0 ->
        flunk("condition never became true")

      true ->
        Process.sleep(20)
        assert_eventually(fun, attempts - 1)
    end
  end

  defp pending?(socket),
    do: :sys.get_state(socket.channel_pid).assigns.coalescer |> Coalescer.pending?()

  describe "join" do
    setup :with_board

    test "join pushes the roster and goal progress", ctx do
      goal = task_fixture(ctx.cols["Backlog"], %{type: :goal})
      agent_task(ctx.cols["Doing"], %{parent_id: goal.id, title: "Implement it"})
      task_fixture(ctx.cols["Ready"], %{parent_id: goal.id})

      socket = join!(ctx.device)

      assert_push "agents", payload
      assert payload == expected(ctx.scope)
      assert agent_names(payload) == ["Claude"]
      assert %{data: %{goals: [%{id: goal_id, counts: %{total: 2, doing: 1}}]}} = payload
      assert goal_id == goal.id
      assert agents_topics(socket) == ["agents:#{ctx.board.id}"]
      assert board_topics(socket) == ["board:#{ctx.board.id}"]
    end

    test "me:agents channel roster carries via (W3171)", ctx do
      agent_task(ctx.cols["Doing"], %{})
      agent_task(ctx.cols["Doing"], %{created_by_agent: "Claude Opus 5.5 (stride:task-runner)"})
      agent_task(ctx.cols["Doing"], %{created_by_agent: "Claude (stride:task-runner)"})

      join!(ctx.device)

      assert_push "agents", payload
      assert payload == expected(ctx.scope)
      assert agent_names(payload) == ["Claude", "Claude Opus 5.5"]

      vias = Map.new(payload.data.agents, &{&1.name, &1.via})

      assert vias == %{
               "Claude" => ["stride:task-runner"],
               "Claude Opus 5.5" => ["stride:task-runner"]
             }
    end

    test "GET /api/me/agents and the me:agents push return the same order", ctx do
      now = DateTime.utc_now(:second)
      agent_task(ctx.cols["Backlog"], %{created_by_agent: "A idle"})
      ctx.cols["Doing"] |> task_fixture() |> claim_task_fixture("B working", ctx.user)

      ctx.cols["Doing"]
      |> task_fixture()
      |> claim_task_fixture("C silent", ctx.user, %{
        claimed_at: DateTime.add(now, -3, :hour),
        last_signal_at: DateTime.add(now, -45, :minute)
      })

      join!(ctx.device)
      assert_push "agents", payload

      {_device, tokens} = device_with_tokens_fixture(ctx.scope, %{device_class: :phone})

      %{"data" => %{"agents" => from_api}} =
        Phoenix.ConnTest.build_conn()
        |> Plug.Conn.put_req_header("authorization", "Bearer " <> tokens.access_token)
        |> Phoenix.ConnTest.dispatch(KanbanWeb.Endpoint, :get, "/api/me/agents")
        |> Phoenix.ConnTest.json_response(200)

      assert agent_names(payload) == ["C silent", "B working", "A idle"]
      assert Enum.map(from_api, & &1["name"]) == agent_names(payload)
    end

    test "me:agents channel payload equals the API entry", ctx do
      ctx.cols["Doing"] |> task_fixture() |> claim_task_fixture("Claude", ctx.user)
      ctx.cols["Review"] |> task_fixture() |> claim_task_fixture("Claude", ctx.user)

      join!(ctx.device)

      assert_push "agents", payload
      assert payload == expected(ctx.scope)

      assert [%{current_tasks: [%{column: :doing}, %{column: :review}], via: []}] =
               payload.data.agents
    end

    test "A claim made during an open channel session updates current_tasks", ctx do
      ctx.cols["Doing"] |> task_fixture() |> claim_task_fixture("Claude", ctx.user)

      join!(ctx.device)
      assert_push "agents", %{data: %{agents: [%{current_tasks: [_one]}]}}

      # The agent claims a second task through the claim API: the claim's
      # broadcasts (agents and board topics alike) make the channel push the
      # rebuilt roster.
      ready = task_fixture(ctx.cols["Ready"])

      {:ok, claimed, _hook} =
        Kanban.Tasks.claim_next_task([], ctx.user, ctx.board.id, ready.identifier, "Claude")

      payload =
        assert_agents_until(fn %{data: %{agents: agents}} ->
          match?([%{current_tasks: [_, _]}], agents)
        end)

      assert payload == expected(ctx.scope)
      assert [%{current_tasks: held}] = payload.data.agents
      assert claimed.identifier in Enum.map(held, & &1.identifier)
      assert Enum.all?(held, &match?(%{column: :doing, claimed_at: %DateTime{}}, &1))
    end

    test "The channel pushes idle_until null after an idle agent claims a task", ctx do
      done = ctx.cols["Done"] |> agent_task(%{created_by_id: ctx.user.id}) |> finish_now()

      join!(ctx.device)
      assert_push "agents", %{data: %{agents: [%{status: :idle} = idle], idle_hours: 24}}
      assert idle.idle_until == DateTime.add(done.completed_at, 24, :hour)

      ready = task_fixture(ctx.cols["Ready"])

      {:ok, _claimed, _hook} =
        Kanban.Tasks.claim_next_task([], ctx.user, ctx.board.id, ready.identifier, "Claude")

      payload =
        assert_agents_until(&match?(%{data: %{agents: [%{status: :working}]}}, &1))

      assert [%{idle_until: nil}] = payload.data.agents
      assert payload == expected(ctx.scope)
    end

    # Edge case: a last activity with microseconds.
    test "Two builds of an unchanged roster give the same idle_until, so the channel pushes nothing",
         ctx do
      at = DateTime.add(DateTime.utc_now(), -2, :day)

      ctx.cols["Done"]
      |> agent_task(%{created_by_id: ctx.user.id})
      |> Ecto.Changeset.change(
        status: :completed,
        completed_at: DateTime.truncate(at, :second),
        last_signal_at: %{at | microsecond: {123_456, 6}}
      )
      |> Repo.update!()

      socket = join!(ctx.device)
      assert_push "agents", %{data: %{agents: [%{status: :idle, idle_until: until}]}} = payload
      assert until.microsecond == {123_456, 6}
      assert DateTime.before?(until, DateTime.utc_now())

      # Its hours have run out, and the body is the same at every later build.
      assert expected(ctx.scope) == payload

      send(socket.channel_pid, {:agent_event, %{kind: :claim, board_id: ctx.board.id}})
      assert pending?(socket)
      Process.sleep(60)
      refute pending?(socket)
      refute_push "agents", _payload, 50
    end

    test "archiving a claimed task takes it off an open channel's roster", ctx do
      ctx.cols["Doing"] |> task_fixture() |> claim_task_fixture("Claude", ctx.user)
      second = ctx.cols["Doing"] |> task_fixture() |> claim_task_fixture("Claude", ctx.user)

      join!(ctx.device)
      assert_push "agents", %{data: %{agents: [%{current_tasks: [_, _]}]}}

      {:ok, _} = Kanban.Tasks.archive_task(second)

      payload =
        assert_agents_until(fn %{data: %{agents: agents}} ->
          match?([%{current_tasks: [_one]}], agents)
        end)

      assert payload == expected(ctx.scope)
    end

    test "a task that returns to Doing after a review is in Doing on an open channel", ctx do
      task = task_fixture(ctx.cols["Ready"], %{needs_review: true})

      {:ok, claimed, _hook} =
        Kanban.Tasks.claim_next_task([], ctx.user, ctx.board.id, task.identifier, "Claude")

      {:ok, completed, _hooks} =
        AgentWorkflow.complete_task(claimed, ctx.user, valid_complete_params(), "Claude")

      sent_back = set_review_status(completed, :changes_requested, ctx.user)

      join!(ctx.device)
      assert_push "agents", %{data: %{agents: [%{current_tasks: [%{column: :review}]}]}}

      {:ok, _doing} = AgentWorkflow.mark_reviewed(sent_back, ctx.user)

      payload =
        assert_agents_until(fn %{data: %{agents: agents}} ->
          match?([%{current_tasks: [%{column: :doing}]}], agents)
        end)

      assert payload == expected(ctx.scope)
    end

    # D540: the channel hears the agents topic alone, not the board's own.
    test "a held task given to another person leaves its old holder on an open channel", ctx do
      task = task_fixture(ctx.cols["Ready"])

      {:ok, claimed, _hook} =
        Kanban.Tasks.claim_next_task([], ctx.user, ctx.board.id, task.identifier, "Claude")

      colleague = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, colleague, :modify, ctx.user)

      join!(ctx.device)
      assert_push "agents", %{data: %{agents: [%{current_tasks: [_held]}]}} = before
      assert before == expected(ctx.scope)

      {:ok, _} = Kanban.Tasks.update_task(claimed, %{assigned_to_id: colleague.id})

      payload = assert_agents_until(&(&1 != before))
      assert payload == expected(ctx.scope)
    end

    # D540: the next three were found by its exploratory session.
    test "a task an agent made enters and leaves an open channel with Doing", ctx do
      task = agent_task(ctx.cols["Backlog"], %{created_by_id: ctx.user.id})
      join!(ctx.device)
      assert_push "agents", before
      refute match?(%{data: %{agents: [%{current_tasks: [_held]}]}}, before)

      {:ok, moved} = Kanban.Tasks.move_task(task, ctx.cols["Doing"], 0)
      held = assert_agents_until(&match?(%{data: %{agents: [%{current_tasks: [_held]}]}}, &1))
      assert held == expected(ctx.scope)

      {:ok, _} = Kanban.Tasks.delete_task(moved, ctx.user)
      assert assert_agents_until(&(&1 != held)) == expected(ctx.scope)
    end

    test "a goal completed in its edit form leaves an open channel", ctx do
      goal = task_fixture(ctx.cols["Backlog"], %{type: :goal})
      agent_task(ctx.cols["Doing"], %{created_by_id: ctx.user.id, parent_id: goal.id})
      join!(ctx.device)
      assert_push "agents", %{data: %{goals: [%{identifier: _}]}}

      {:ok, _} = goal |> Repo.reload!() |> Kanban.Tasks.update_task(%{status: :completed})
      payload = assert_agents_until(&match?(%{data: %{goals: []}}, &1))
      assert payload == expected(ctx.scope)
    end

    test "a goal enters an open channel when its after-goal step fails and leaves when finished",
         ctx do
      goal =
        ctx.cols["Doing"]
        |> task_fixture(%{type: :goal})
        |> Ecto.Changeset.change(after_goal_status: :pending)
        |> Repo.update!()

      join!(ctx.device)
      assert_push "agents", %{data: %{goals: []}}

      {:ok, _goal} = Kanban.Tasks.report_after_goal(goal, %{"exit_code" => 1})
      payload = assert_agents_until(&match?(%{data: %{goals: [%{hook_failed: true}]}}, &1))
      assert payload == expected(ctx.scope)

      {:ok, _goal} = Kanban.Tasks.finish_failed_goal(ctx.scope, goal.id)
      assert assert_agents_until(&match?(%{data: %{goals: []}}, &1)) == expected(ctx.scope)
    end

    test "a failed goal made a task leaves an open channel", ctx do
      {goal, _tasks} = failed_goal_with_tasks(ctx)
      join!(ctx.device)
      assert_push "agents", %{data: %{goals: [_goal]}}

      {:ok, _task} = Kanban.Tasks.update_task(goal, %{type: :work})
      assert assert_agents_until(&match?(%{data: %{goals: []}}, &1)) == expected(ctx.scope)
    end

    test "a goal's counts follow a deleted task and one taken off it, on an open channel", ctx do
      {_goal, [first, second, _third]} = failed_goal_with_tasks(ctx)
      join!(ctx.device)
      assert_push "agents", %{data: %{goals: [%{counts: %{total: 3}}]}}

      {:ok, _task} = Kanban.Tasks.delete_task(first, ctx.user)
      assert_agents_until(&match?(%{data: %{goals: [%{counts: %{total: 2}}]}}, &1))

      {:ok, _task} = Kanban.Tasks.update_task(second, %{parent_id: nil})
      payload = assert_agents_until(&match?(%{data: %{goals: [%{counts: %{total: 1}}]}}, &1))
      assert payload == expected(ctx.scope)
    end

    test "a goal's counts follow a bulk change with one of its tasks first", ctx do
      {_goal, [first | _rest]} = failed_goal_with_tasks(ctx)
      other = task_fixture(ctx.cols["Backlog"])
      join!(ctx.device)
      assert_push "agents", %{data: %{goals: [%{counts: %{total: 3}}]}}

      Repo.delete!(first)
      Kanban.Tasks.Broadcaster.broadcast_tasks_changed([first, other])
      assert_agents_until(&match?(%{data: %{goals: [%{counts: %{total: 2}}]}}, &1))
    end

    # Three done tasks that no agent claimed, so none sends an agent event when it changes.
    defp failed_goal_with_tasks(ctx) do
      goal =
        ctx.cols["Doing"]
        |> task_fixture(%{type: :goal})
        |> Ecto.Changeset.change(after_goal_status: :pending)
        |> Repo.update!()

      tasks =
        for _n <- 1..3 do
          ctx.cols["Done"]
          |> task_fixture(%{parent_id: goal.id})
          |> Ecto.Changeset.change(status: :completed)
          |> Repo.update!()
        end

      {:ok, goal} = Kanban.Tasks.report_after_goal(goal, %{"exit_code" => 1})
      {goal, tasks}
    end

    test "a renamed owner has the new name on an open channel", ctx do
      agent_task(ctx.cols["Doing"], %{created_by_id: ctx.user.id})
      join!(ctx.device)
      assert_push "agents", before

      {:ok, _} = Kanban.Accounts.update_user_name(ctx.user, %{name: "Renamed Person"})
      payload = assert_agents_until(&(&1 != before))
      assert payload == expected(ctx.scope)
      assert %{data: %{agents: [%{owner: %{name: "Renamed Person"}}]}} = payload
    end

    test "the roster is taken in the device's time zone", ctx do
      # A completion that falls on today in one of UTC and the device's zone
      # and on yesterday in the other, so the zone changes the "today" count.
      {zone, completed_at} = zone_splitting_today(DateTime.utc_now())

      device = ctx.device |> Ecto.Changeset.change(time_zone: zone) |> Repo.update!()

      ctx.cols["Done"]
      |> agent_task(%{created_by_agent: "Codex"})
      |> Ecto.Changeset.change(status: :completed, completed_at: completed_at)
      |> Repo.update!()

      join!(device)

      assert_push "agents", payload
      assert payload == expected(ctx.scope, zone)
      refute payload == expected(ctx.scope, nil)
    end

    test "join is allowed without paid access, the app being open to every plan", ctx do
      enforce_plans()

      assert {:ok, _reply, _socket} = join_result(ctx.device)
      assert_push "agents", _payload
    end
  end

  test "a person with no boards joins with an empty roster", ctx do
    socket = join!(ctx.device)

    assert_push "agents", %{data: %{agents: [], goals: []}}
    assert agents_topics(socket) == []
    assert Notifications.topic(ctx.user) in Registry.keys(Kanban.PubSub, socket.channel_pid)
  end

  describe "access after the join" do
    setup :with_board

    test "a device revoked after joining gets no further push and the channel stops", ctx do
      socket = join!(ctx.device)
      assert_push "agents", _payload
      ref = Process.monitor(socket.channel_pid)

      ctx.device |> Ecto.Changeset.change(revoked_at: DateTime.utc_now(:second)) |> Repo.update!()
      send(socket.channel_pid, {:agent_event, %{kind: :claim, board_id: ctx.board.id}})

      assert_receive {:DOWN, ^ref, :process, _pid, :normal}, 1_000
      refute_push "agents", _payload, 50
    end

    test "an org-admin removal drops the lost board's agents topic and no further agents_changed push arrives for it",
         ctx do
      {organization, lost} = derived_org_board(ctx.user)
      socket = join!(ctx.device)
      assert_push "agents", payload
      assert "Gemini" in agent_names(payload)
      assert "agents:#{lost.id}" in agents_topics(socket)
      assert "board:#{lost.id}" in board_topics(socket)

      remove_org_admin!(organization, ctx.user)

      payload = assert_agents_until(&("Gemini" not in agent_names(&1)))
      assert payload == expected(ctx.scope)
      refute "agents:#{lost.id}" in agents_topics(socket)
      refute "board:#{lost.id}" in board_topics(socket)

      Phoenix.PubSub.broadcast(
        Kanban.PubSub,
        "agents:#{lost.id}",
        {:agent_event, %{kind: :claim, board_id: lost.id}}
      )

      agent_task(columns(lost)["Doing"], %{created_by_agent: "Codex"})

      refute pending?(socket)
      refute_push "agents", _payload, 100
    end

    test "a members_changed broadcast for a board the person keeps leaves the subscription in place",
         ctx do
      {organization, lost} = derived_org_board(ctx.user)
      socket = join!(ctx.device)
      assert_push "agents", _payload

      remove_org_admin!(organization, ctx.user)
      assert_agents_until(&("Gemini" not in agent_names(&1)))

      Phoenix.PubSub.broadcast(
        Kanban.PubSub,
        "board:#{ctx.board.id}",
        {Boards, :members_changed, ctx.board.id}
      )

      assert pending?(socket)
      assert_eventually(fn -> not pending?(socket) end)
      assert agents_topics(socket) == ["agents:#{ctx.board.id}"]
      assert board_topics(socket) == ["board:#{ctx.board.id}"]
      refute "agents:#{lost.id}" in agents_topics(socket)
      assert Process.alive?(socket.channel_pid)
    end
  end

  describe "rebuilds" do
    setup :with_board

    test "an agent event pushes an updated roster", ctx do
      agent_task(ctx.cols["Doing"], %{})
      join!(ctx.device)
      assert_push "agents", payload
      assert agent_names(payload) == ["Claude"]

      agent_task(ctx.cols["Doing"], %{created_by_agent: "Codex"})

      payload = assert_agents_until(&("Codex" in agent_names(&1)))
      assert payload == expected(ctx.scope)
    end

    test "GET /api/me/agents and the me:agents push give one device the same text", ctx do
      task = task_fixture(ctx.cols["Ready"], %{title: "Add the member table"})
      {:ok, held, _hook} = Tasks.claim_next_task([], ctx.user, ctx.board.id, task.identifier)
      held |> Ecto.Changeset.change(claimed_by_agent: "Claude") |> Repo.update!()

      report = fn event ->
        assert {:ok, _} =
                 AgentActivity.record_events(
                   ctx.scope,
                   held.id |> Tasks.get_task!() |> Repo.preload(:column, force: true),
                   %{"claim_id" => held.claim_id, "events" => [event]}
                 )
      end

      report.(%{"step" => "explorer", "state" => "started"})

      {device, tokens} =
        device_with_tokens_fixture(ctx.scope, %{app_version: "1.0.0", locale: "de_AT"})

      from_api = fn ->
        Phoenix.ConnTest.build_conn()
        |> Plug.Conn.put_req_header("authorization", "Bearer " <> tokens.access_token)
        |> Phoenix.ConnTest.dispatch(KanbanWeb.Endpoint, :get, "/api/me/agents")
        |> Phoenix.ConnTest.json_response(200)
      end

      join!(device)
      assert_push "agents", payload
      assert current_titles(payload) == ["Erkundet · Add the member table"]
      assert from_api.() == payload |> Jason.encode!() |> Jason.decode!()

      report.(%{"step" => "user_wait", "state" => "started", "kind" => "permission"})
      waits = ["Braucht Ihre Freigabe · Add the member table"]
      payload = assert_agents_until(&(current_titles(&1) == waits))
      assert from_api.() == payload |> Jason.encode!() |> Jason.decode!()

      # The app reports a version that reads the live fields.
      {:ok, _device} = Devices.update_current(ctx.scope, device, %{"app_version" => "1.1.0"})
      report.(%{"step" => "user_wait", "state" => "finished"})
      payload = assert_agents_until(&(current_titles(&1) == ["Add the member table"]))
      assert from_api.() == payload |> Jason.encode!() |> Jason.decode!()
    end

    test "a push carries the new fields and equals the API answer", ctx do
      task = task_fixture(ctx.cols["Ready"], %{title: "Add the member table"})
      {:ok, held, _hook} = Tasks.claim_next_task([], ctx.user, ctx.board.id, task.identifier)

      held
      |> Ecto.Changeset.change(claimed_by_agent: "Claude (stride:task-runner)")
      |> Repo.update!()

      report = fn event ->
        assert {:ok, _} =
                 AgentActivity.record_events(
                   ctx.scope,
                   held.id |> Tasks.get_task!() |> Repo.preload(:column, force: true),
                   %{"claim_id" => held.claim_id, "events" => [event]}
                 )
      end

      {device, tokens} = device_with_tokens_fixture(ctx.scope, %{app_version: "1.1.0"})

      from_api = fn ->
        Phoenix.ConnTest.build_conn()
        |> Plug.Conn.put_req_header("authorization", "Bearer " <> tokens.access_token)
        |> Phoenix.ConnTest.dispatch(KanbanWeb.Endpoint, :get, "/api/me/agents")
        |> Phoenix.ConnTest.json_response(200)
      end

      entry = fn payload -> hd(hd(payload.data.agents).current_tasks) end

      join!(device)
      assert_push "agents", payload
      assert %{via: "stride:task-runner", step: nil, waiting: nil} = entry.(payload)
      assert payload.data.signal_minutes == %{quiet: 2, silent: 30}

      report.(%{"step" => "planner", "state" => "started"})
      payload = assert_agents_until(&(entry.(&1).step == "planner"))
      assert %{step_started_at: %DateTime{}} = entry.(payload)
      assert from_api.() == payload |> Jason.encode!() |> Jason.decode!()

      report.(%{"step" => "user_wait", "state" => "started", "kind" => "question"})
      payload = assert_agents_until(&entry.(&1).waiting)
      assert %{kind: :question, started_at: %DateTime{}} = entry.(payload).waiting
      assert [%{signal: :waiting_for_you, live_reporting: true}] = payload.data.agents
      assert from_api.() == payload |> Jason.encode!() |> Jason.decode!()

      report.(%{"step" => "after_doing", "state" => "failed", "attempt" => 1})
      payload = assert_agents_until(&entry.(&1).failed_hook)
      assert %{failed_hook: "after_doing"} = entry.(payload)
      assert from_api.() == payload |> Jason.encode!() |> Jason.decode!()
    end

    test "an agent whose hook fails moves up on an open channel", ctx do
      claim = fn title ->
        task = task_fixture(ctx.cols["Ready"], %{title: title})
        {:ok, claimed, _hook} = Tasks.claim_next_task([], ctx.user, ctx.board.id, task.identifier)
        claimed
      end

      first = claim.("First")
      second = claim.("Second")

      for {task, name} <- [{first, "First"}, {second, "Second"}] do
        task |> Ecto.Changeset.change(claimed_by_agent: name) |> Repo.update!()
      end

      join!(ctx.device)
      assert_push "agents", payload
      assert agent_names(payload) == ["First", "Second"]

      held = second.id |> Tasks.get_task!() |> Repo.preload(:column, force: true)

      assert {:ok, _} =
               AgentActivity.record_events(ctx.scope, held, %{
                 "claim_id" => second.claim_id,
                 "events" => [%{"step" => "before_doing", "state" => "failed", "attempt" => 1}]
               })

      assert_agents_until(&(agent_names(&1) == ["Second", "First"]))
    end

    test "an unchanged rebuild pushes nothing", ctx do
      agent_task(ctx.cols["Doing"], %{})
      socket = join!(ctx.device)
      assert_push "agents", _payload

      send(socket.channel_pid, {:agent_event, %{kind: :claim, board_id: ctx.board.id}})

      # The event scheduled a rebuild, the rebuild ran and found nothing new.
      assert pending?(socket)
      Process.sleep(60)
      refute pending?(socket)
      refute_push "agents", _payload, 50
    end

    test "a session that appears or is swept schedules a rebuild (W3255)", ctx do
      alias Kanban.AgentActivity.Sessions

      socket = join!(ctx.device)
      assert_push "agents", _payload

      {:ok, {token, _plain}} =
        Kanban.ApiTokens.create_api_token(ctx.user, ctx.board, %{name: "s"})

      key = :sha256 |> :crypto.hash("channel") |> Base.encode16(case: :lower)
      {:ok, :inserted, _} = Sessions.record_signal(token, %{session_key: key})
      assert pending?(socket)

      Process.sleep(60)
      refute pending?(socket)

      later = DateTime.add(DateTime.utc_now(), 2, :hour)
      assert {:ok, 1} = Sessions.sweep_stale(now: later)
      assert pending?(socket)
    end

    test "me:agents pushes when a session starts or is swept", ctx do
      alias Kanban.AgentActivity.Sessions

      join!(ctx.device)
      assert_push "agents", %{data: %{agents: []}}

      token = Kanban.AgentSessionsFixtures.session_token_fixture(ctx.user, ctx.board)
      key = Kanban.AgentSessionsFixtures.session_key()

      Kanban.AgentSessionsFixtures.live_session_fixture(token, %{
        agent_name: "Claude",
        activity: "after_review",
        session_key: key
      })

      assert_push "agents", %{data: %{agents: [agent]}} = payload, 500

      assert [%{activity: "after_review", last_signal_at: %DateTime{}}] =
               agent.between_tasks

      # The push renders the REST keys and never the session key (section 13.4).
      assert Map.keys(agent) |> Enum.sort() ==
               AgentJSON.agent(%Kanban.Agents.Agent{}) |> Map.keys() |> Enum.sort()

      refute inspect(payload) =~ key
      refute inspect(payload) =~ "session_key"

      later = DateTime.add(DateTime.utc_now(), 2, :hour)
      assert {:ok, 1} = Sessions.sweep_stale(now: later)
      assert_push "agents", %{data: %{agents: []}}, 500
    end

    test "the me:agents push goes back to the idle row when a session between tasks ends", ctx do
      alias Kanban.AgentActivity.Sessions
      alias Kanban.AgentSessionsFixtures

      task_fixture(ctx.cols["Backlog"], %{
        created_by_agent: "Claude",
        created_by_id: ctx.user.id
      })

      join!(ctx.device)
      assert_push "agents", %{data: %{agents: [idle]}}
      assert %{status: :idle, current_task: nil, between_tasks: []} = idle

      token = AgentSessionsFixtures.session_token_fixture(ctx.user, ctx.board)
      session = %{agent_name: "Claude", activity: "after_goal"}
      AgentSessionsFixtures.live_session_fixture(token, session)

      assert_push "agents", %{data: %{agents: [between]}}, 500
      assert between.status == :working
      assert between.current_task == %{identifier: "Between tasks", title: "Running after_goal"}

      assert {:ok, 1} = Sessions.end_for_token(token)
      assert_push "agents", %{data: %{agents: [ended]}}, 500
      assert %{status: :idle, current_task: nil, between_tasks: []} = ended
    end

    test "a session ended on a claim schedules a rebuild and push", ctx do
      alias Kanban.AgentActivity.Sessions

      socket = join!(ctx.device)
      assert_push "agents", _payload

      token = Kanban.AgentSessionsFixtures.session_token_fixture(ctx.user, ctx.board)
      Kanban.AgentSessionsFixtures.live_session_fixture(token, %{agent_name: "Claude"})
      assert_push "agents", %{data: %{agents: [%{between_tasks: [_one]}]}}, 500

      # The claim path ends the token's sessions (TaskActions on claim, W3257).
      assert {:ok, 1} = Sessions.end_for_token(token)
      assert pending?(socket)
      assert_push "agents", %{data: %{agents: []}}, 500
    end

    test "what was finished today leaves at midnight in the device's time zone", ctx do
      ctx.device |> Ecto.Changeset.change(time_zone: "Asia/Tokyo") |> Repo.update!()
      task = ctx.cols["Done"] |> agent_task(%{created_by_id: ctx.user.id}) |> finish_now()

      socket = join!(ctx.device)
      assert_push "agents", %{data: %{agents: [%{current_task: finished}]}}
      assert finished == %{identifier: "Finished today", title: "1"}

      # The timer runs until then.
      now = DateTime.utc_now()
      midnight = Kanban.Timezone.next_local_midnight("Asia/Tokyo", now)
      left = DateTime.diff(midnight, now, :millisecond)
      assert_in_delta remaining_ms(socket), left, 5_000

      # The same as the day turning: the task was finished the day before.
      yesterday = :second |> DateTime.utc_now() |> DateTime.add(-1, :day)
      task |> Ecto.Changeset.change(completed_at: yesterday) |> Repo.update!()
      send(socket.channel_pid, :time_passed)

      assert_push "agents", %{data: %{agents: [%{current_task: nil, today: 0}]}}, 500
      assert remaining_ms(socket) == nil
    end

    test "a session that goes silent before midnight sets the timer, not the day", ctx do
      ctx.cols["Done"] |> agent_task(%{created_by_id: ctx.user.id}) |> finish_now()
      token = Kanban.AgentSessionsFixtures.session_token_fixture(ctx.user, ctx.board)
      silent_ms = Kanban.AgentSessionsFixtures.silent_seconds() * 1000
      signal_at = DateTime.add(DateTime.utc_now(), -silent_ms + 60_000, :millisecond)
      session = %{agent_name: "Claude"}
      Kanban.AgentSessionsFixtures.live_session_fixture(token, session, now: signal_at)

      socket = join!(ctx.device)
      assert_push "agents", _payload
      assert_in_delta remaining_ms(socket), 60_000, 5_000
    end

    test "a session that goes silent is pushed away with no broadcast", ctx do
      alias Kanban.AgentSessionsFixtures

      token = AgentSessionsFixtures.session_token_fixture(ctx.user, ctx.board)
      # Silent in about 1.5 seconds: the channel's timer rebuilds it away.
      silent_ms = AgentSessionsFixtures.silent_seconds() * 1000
      signal_at = DateTime.add(DateTime.utc_now(), -silent_ms + 1_500, :millisecond)

      AgentSessionsFixtures.live_session_fixture(token, %{agent_name: "Claude"}, now: signal_at)

      join!(ctx.device)
      assert_push "agents", %{data: %{agents: [%{between_tasks: [_one]}]}}
      assert_push "agents", %{data: %{agents: []}}, 5_000
    end

    test "a notification that is not an access change is ignored", ctx do
      socket = join!(ctx.device)
      assert_push "agents", _payload

      send(
        socket.channel_pid,
        {:notification_created, %Notification{event_type: :goal_completed}}
      )

      send(socket.channel_pid, {:notifications_read, 0})

      refute pending?(socket)
    end

    test "a burst of members_changed broadcasts coalesces into one rebuild", ctx do
      socket = join!(ctx.device)
      assert_push "agents", _payload

      rebuilds =
        count_rebuilds(socket, fn ->
          for _ <- 1..100 do
            send(socket.channel_pid, {Boards, :members_changed, ctx.board.id})
          end
        end)

      assert rebuilds == 1
    end

    test "other messages on the board topic are ignored", ctx do
      socket = join!(ctx.device)
      assert_push "agents", _payload

      send(socket.channel_pid, {Kanban.Tasks, :task_updated, %{id: 0}})

      refute pending?(socket)
    end

    test "a board deleted by its owner drops its agents and its topics", ctx do
      owner = user_fixture()
      shared = ai_optimized_board_fixture(owner)
      agent_task(columns(shared)["Doing"], %{created_by_agent: "Gemini"})
      {:ok, _member} = Boards.add_user_to_board(shared, ctx.user, :modify, owner)
      socket = join!(ctx.device)

      assert_push "agents", payload
      assert "Gemini" in agent_names(payload)

      {:ok, _deleted} = Boards.delete_board(shared, owner)

      assert_agents_until(&("Gemini" not in agent_names(&1)))
      refute "agents:#{shared.id}" in agents_topics(socket)
      refute "board:#{shared.id}" in board_topics(socket)
    end

    test "board_access_changed re-subscribes the agents topics", ctx do
      owner = user_fixture()
      gained = ai_optimized_board_fixture(owner)
      agent_task(columns(gained)["Doing"], %{created_by_agent: "Gemini"})
      socket = join!(ctx.device)
      assert_push "agents", payload
      refute "Gemini" in agent_names(payload)

      {:ok, _member} = Boards.add_user_to_board(gained, ctx.user, :read_only, owner)

      assert_agents_until(&("Gemini" in agent_names(&1)))
      assert "agents:#{gained.id}" in agents_topics(socket)
      assert "board:#{gained.id}" in board_topics(socket)

      {:ok, _removed} = Boards.remove_user_from_board(gained, ctx.user, owner)

      assert_agents_until(&("Gemini" not in agent_names(&1)))
      refute "agents:#{gained.id}" in agents_topics(socket)
      refute "board:#{gained.id}" in board_topics(socket)
    end
  end

  # D466: gains that send no board_access_changed notification.
  describe "access gained without a notification" do
    setup :with_board

    test "pushes a board gained through a board move", ctx do
      %{owner: owner, workspace: workspace, moved: moved} = org_with_personal_board(ctx.user)
      socket = join!(ctx.device)
      assert_push "agents", payload
      refute "Gemini" in agent_names(payload)
      refute "agents:#{moved.id}" in agents_topics(socket)

      {:ok, _board} = Workspaces.move_board_to_workspace(owner, moved, workspace)

      payload = assert_agents_until(&("Gemini" in agent_names(&1)))
      assert payload == expected(ctx.scope)
      assert "agents:#{moved.id}" in agents_topics(socket)
      assert "board:#{moved.id}" in board_topics(socket)
    end

    test "subscribes to the gained board topic", ctx do
      %{organization: organization, owner: owner, workspace: workspace, moved: moved} =
        org_with_personal_board(ctx.user)

      socket = join!(ctx.device)
      assert_push "agents", _payload

      {:ok, _board} = Workspaces.move_board_to_workspace(owner, moved, workspace)
      assert_agents_until(&("Gemini" in agent_names(&1)))
      assert_eventually(fn -> not pending?(socket) end)

      # A members_changed on the gained board's topic is now heard.
      Phoenix.PubSub.broadcast(
        Kanban.PubSub,
        "board:#{moved.id}",
        {Boards, :members_changed, moved.id}
      )

      assert pending?(socket)

      # Let that rebuild finish before the removal: one running across the
      # removal's commit read the boards before it and the agents after it,
      # pushing the loss while the board topic was still subscribed (seed
      # 897724, W2969).
      assert_eventually(fn -> not pending?(socket) end)

      # So is the loss it signals: removal from the Organization sends no
      # notification, only that broadcast (D460).
      remove_org_admin!(organization, ctx.user)

      assert_agents_until(&("Gemini" not in agent_names(&1)))
      refute "board:#{moved.id}" in board_topics(socket)
    end

    test "pushes the Organization's boards when the person becomes an org-admin", ctx do
      {organization, board} = derived_org_board(user_fixture())
      socket = join!(ctx.device)
      assert_push "agents", payload
      refute "Gemini" in agent_names(payload)

      {:ok, _membership} =
        Organizations.appoint_org_admin(admin_fixture(), organization, ctx.user)

      payload = assert_agents_until(&("Gemini" in agent_names(&1)))
      assert payload == expected(ctx.scope)
      assert "agents:#{board.id}" in agents_topics(socket)
      assert "board:#{board.id}" in board_topics(socket)
    end

    test "subscribes a board another org-admin creates in the Organization", ctx do
      %{owner: owner, workspace: workspace} = org_with_personal_board(ctx.user)
      socket = join!(ctx.device)
      assert_push "agents", _payload

      {:ok, created} = Boards.create_board(owner, %{name: "Shared board"}, workspace: workspace)

      assert created.workspace_id == workspace.id
      assert_eventually(fn -> "agents:#{created.id}" in agents_topics(socket) end)
      assert "board:#{created.id}" in board_topics(socket)
    end

    test "ignores a gain to an already covered board", ctx do
      socket = join!(ctx.device)
      assert_push "agents", _payload

      send(socket.channel_pid, {Boards, :access_gained, [ctx.board.id]})

      refute pending?(socket)
      assert agents_topics(socket) == ["agents:#{ctx.board.id}"]
      assert board_topics(socket) == ["board:#{ctx.board.id}"]
    end

    test "coalesces several gains", ctx do
      socket = join!(ctx.device)
      assert_push "agents", _payload
      uncovered = ai_optimized_board_fixture(user_fixture())

      rebuilds =
        count_rebuilds(socket, fn ->
          for _ <- 1..100 do
            send(socket.channel_pid, {Boards, :access_gained, [uncovered.id]})
          end
        end)

      assert rebuilds == 1
      # The rebuild re-reads access from the context, so a signal naming a
      # board the person cannot see never subscribes it.
      refute "board:#{uncovered.id}" in board_topics(socket)
    end

    test "a gain and a loss in one burst are both picked up", ctx do
      {organization, lost} = derived_org_board(ctx.user)
      gained = ai_optimized_board_fixture(user_fixture())
      agent_task(columns(gained)["Doing"], %{created_by_agent: "Codex"})
      socket = join!(ctx.device)
      assert_push "agents", payload
      assert "Gemini" in agent_names(payload)

      Repo.insert!(%Kanban.Boards.BoardUser{
        board_id: gained.id,
        user_id: ctx.user.id,
        access: :read_only
      })

      # The loss first, so the rebuild sees both. A loss during the rebuild that
      # a gain asks for is in its push, but keeps its topic until the next one.
      remove_org_admin!(organization, ctx.user)
      send(socket.channel_pid, {Boards, :access_gained, [gained.id]})

      payload =
        assert_agents_until(fn payload ->
          names = agent_names(payload)
          "Codex" in names and "Gemini" not in names
        end)

      assert payload == expected(ctx.scope)
      assert "board:#{gained.id}" in board_topics(socket)
      refute "board:#{lost.id}" in board_topics(socket)
    end

    # SCIM and SSO provisioning add the person through this same function
    # (Kanban.SSO.Provisioning), and plain membership grants no board access.
    test "joining an Organization as a plain member gains nothing", ctx do
      {organization, board} = derived_org_board(user_fixture())
      socket = join!(ctx.device)
      assert_push "agents", _payload
      AccessSignal.subscribe(ctx.user)

      assert {:ok, _membership} = Organizations.add_member(organization, ctx.user, :member)

      refute_receive {Boards, :access_gained, _board_ids}, 50
      refute pending?(socket)
      refute "board:#{board.id}" in board_topics(socket)
      assert board_topics(socket) == ["board:#{ctx.board.id}"]
    end

    test "subscribes to the person's board-access topic on join", ctx do
      socket = join!(ctx.device)
      assert_push "agents", _payload

      assert AccessSignal.topic(ctx.user) in Registry.keys(Kanban.PubSub, socket.channel_pid)
    end
  end
end
