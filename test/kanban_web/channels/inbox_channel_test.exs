defmodule KanbanWeb.InboxChannelTest do
  @moduledoc """
  Tests for `KanbanWeb.InboxChannel` on `me:inbox` (W2766,
  docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md §7.7).
  """
  # async: false - tests switch the global :plans_enforced application env
  # and the coalescer interval on, and the channel process shares the test's
  # sandbox connection.
  use KanbanWeb.ChannelCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.DevicesFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Boards
  alias Kanban.Boards.AccessSignal
  alias Kanban.Columns
  alias Kanban.Decisions
  alias Kanban.Devices
  alias Kanban.Devices.Device
  alias Kanban.Notifications
  alias Kanban.Notifications.Notification
  alias Kanban.Organizations
  alias Kanban.Repo
  alias Kanban.Reviews
  alias Kanban.Tasks
  alias Kanban.Workspaces
  alias KanbanWeb.API.Me.DecisionJSON
  alias KanbanWeb.Coalescer
  alias KanbanWeb.InboxChannel
  alias KanbanWeb.SocketToken
  alias KanbanWeb.UserSocket

  @built [:kanban, :decisions, :built]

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
    board = ai_optimized_board_fixture(user)

    %{user: user, scope: scope, device: device, board: board, cols: columns(board)}
  end

  defp columns(board), do: board |> Columns.list_columns() |> Map.new(&{&1.name, &1})

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)

  defp pending_task!(column) do
    task =
      column
      |> task_fixture()
      |> Ecto.Changeset.change(
        needs_review: true,
        completed_at: now(),
        completed_by_agent: "Claude",
        review_requested_at: DateTime.add(now(), -600)
      )
      |> Repo.update!()

    task
  end

  defp connect!(device) do
    {token, _expires_at} = SocketToken.sign(device)
    {:ok, socket} = connect(UserSocket, %{"token" => token})
    socket
  end

  defp join!(device) do
    {:ok, _reply, socket} = device |> connect!() |> subscribe_and_join(InboxChannel, "me:inbox")
    socket
  end

  defp expected(scope, device \\ %Device{device_class: :phone}) do
    DecisionJSON.index(%{decisions: Decisions.build_with_summary(scope, device: device)})
  end

  defp item_ids(%{data: %{items: items}}), do: Enum.map(items, & &1.id)

  # Receives "decisions" pushes until one satisfies `fun`, failing after 1s.
  defp assert_decisions_until(fun) do
    assert_receive %Phoenix.Socket.Message{event: "decisions", payload: payload}, 1_000

    if fun.(payload), do: payload, else: assert_decisions_until(fun)
  end

  defp topics(socket), do: Registry.keys(Kanban.PubSub, socket.channel_pid)

  defp board_topics(socket), do: socket |> topics() |> Enum.filter(&(&1 =~ ~r/^board:/))

  # Waits for the channel process to finish what it is handling.
  defp settle(socket), do: :sys.get_state(socket.channel_pid)

  # Lets every rebuild already asked for run, then drops the `@built` events
  # they emitted, so a later refute sees only rebuilds the test causes. One
  # change can send the channel several messages (a removal sends
  # members_changed and a board_access_changed notification); when the
  # coalescer fires between them, the last one asks for a second rebuild that
  # would emit after the refute starts (W3016). Needs `@built` attached first.
  defp drain_rebuilds(socket) do
    settle(socket)

    if socket.channel_pid
       |> :sys.get_state()
       |> then(& &1.assigns.coalescer)
       |> Coalescer.pending?() do
      assert_receive {:telemetry_event, @built, _measurements, %{source: :channel}}, 1_000
      drain_rebuilds(socket)
    else
      flush_built()
    end
  end

  defp flush_built do
    receive do
      {:telemetry_event, @built, _measurements, _metadata} -> flush_built()
    after
      0 -> :ok
    end
  end

  describe "join" do
    test "join pushes the full decisions list", ctx do
      review = pending_task!(ctx.cols["Review"])
      attach_telemetry(@built, any_process: true)

      join!(ctx.device)

      assert_push "decisions", payload
      assert payload == expected(ctx.scope)
      assert item_ids(payload) == ["review:task:#{review.id}"]
      assert %{data: %{summary: %{waiting: 1}}} = payload
      assert_receive {:telemetry_event, @built, %{count: 1}, %{source: :channel}}
    end

    test "the list follows the Organization's limits, and a rebuild a check taken away", ctx do
      organization = organization_fixture()
      organization_member_fixture(organization, ctx.user)
      security_policy_fixture(organization, %{phone_max_files: 40})
      move_board_to_organization(ctx.board, organization)

      task =
        ctx.cols["Review"]
        |> pending_task!()
        |> Ecto.Changeset.change(
          actual_files_changed: Enum.map_join(1..11, ", ", &"lib/f#{&1}.ex")
        )
        |> Repo.update!()

      checked = check_device_fixture(ctx.device)
      join!(checked)

      assert_push "decisions", payload
      assert payload == expected(ctx.scope, checked)
      assert %{data: %{items: [%{task_id: task_id, actions: actions}]}} = payload
      assert task_id == task.id
      assert approve?(actions)

      # Taking the check away pushes nothing by itself; the next rebuild reads it.
      uncheck_device_fixture(checked)
      pending_task!(ctx.cols["Review"])

      payload = assert_decisions_until(&(length(&1.data.items) == 2))
      item = Enum.find(payload.data.items, &(&1.task_id == task.id))
      refute approve?(item.actions)
    end

    defp approve?(actions), do: "approve" in Enum.map(actions, &to_string/1)

    test "subscribes to the person's notifications and every board they can see", ctx do
      other = ai_optimized_board_fixture(ctx.user)
      stranger_board = ai_optimized_board_fixture(user_fixture())

      socket = join!(ctx.device)
      assert_push "decisions", _payload

      assert Notifications.topic(ctx.user) in topics(socket)

      assert socket |> board_topics() |> Enum.sort() ==
               Enum.sort(["board:#{ctx.board.id}", "board:#{other.id}"])

      refute "board:#{stranger_board.id}" in topics(socket)
    end

    test "join is allowed without paid access, the app being open to every plan", ctx do
      enforce_plans()
      attach_telemetry([:kanban, :plan, :feature_refused], any_process: true)

      assert {:ok, _reply, _socket} =
               ctx.device |> connect!() |> subscribe_and_join(InboxChannel, "me:inbox")

      assert_push "decisions", _payload
      refute_receive {:telemetry_event, [:kanban, :plan, :feature_refused], _, _}, 50
    end

    test "a device revoked after connecting cannot join", ctx do
      socket = connect!(ctx.device)
      {:ok, _revoked} = Devices.revoke_device(ctx.scope, ctx.device)

      assert {:error, %{reason: "unauthorized"}} =
               subscribe_and_join(socket, InboxChannel, "me:inbox")
    end

    test "boards outside the plan are subscribed too, the app being open to all", ctx do
      organization = organization_fixture()
      organization_member_fixture(organization, ctx.user)
      workspace = org_workspace_fixture(organization)

      paid =
        ctx.user
        |> ai_optimized_board_fixture()
        |> Ecto.Changeset.change(workspace_id: workspace.id)
        |> Repo.update!()

      free_review = pending_task!(ctx.cols["Review"])
      paid_review = pending_task!(columns(paid)["Review"])
      enforce_plans()

      socket = join!(ctx.device)

      assert_push "decisions", payload

      assert payload |> item_ids() |> Enum.sort() ==
               Enum.sort(["review:task:#{paid_review.id}", "review:task:#{free_review.id}"])

      assert socket |> board_topics() |> Enum.sort() ==
               Enum.sort(["board:#{ctx.board.id}", "board:#{paid.id}"])
    end
  end

  describe "access after the join" do
    test "a user disabled after joining gets no further push and the channel stops", ctx do
      socket = join!(ctx.device)
      assert_push "decisions", _payload
      ref = Process.monitor(socket.channel_pid)

      ctx.user |> Ecto.Changeset.change(disabled_at: now()) |> Repo.update!()
      send(socket.channel_pid, {Kanban.Tasks, :task_updated, pending_task!(ctx.cols["Review"])})

      assert_receive {:DOWN, ^ref, :process, _pid, :normal}, 1_000
      refute_push "decisions", _payload, 50
    end
  end

  describe "rebuilds" do
    test "a new review pushes an updated list", ctx do
      first = pending_task!(ctx.cols["Review"])
      join!(ctx.device)
      assert_push "decisions", _payload

      {:ok, second} =
        ctx.cols["Review"]
        |> task_fixture()
        |> Tasks.update_task(%{
          needs_review: true,
          completed_at: now(),
          completed_by_agent: "Claude"
        })

      payload =
        assert_decisions_until(&("review:task:#{second.id}" in item_ids(&1)))

      assert "review:task:#{first.id}" in item_ids(payload)
    end

    test "a request for changes pushes the list without the decided review", ctx do
      decided = pending_task!(ctx.cols["Review"])
      waiting = pending_task!(ctx.cols["Review"])
      join!(ctx.device)
      assert_push "decisions", payload
      assert "review:task:#{decided.id}" in item_ids(payload)

      assert {:ok, _task} =
               Reviews.request_changes_review(ctx.scope, decided, review_notes: "Add a test")

      payload = assert_decisions_until(&("review:task:#{decided.id}" not in item_ids(&1)))

      assert item_ids(payload) == ["review:task:#{waiting.id}"]
      assert payload == expected(ctx.scope)
    end

    test "an unchanged rebuild pushes nothing", ctx do
      task = pending_task!(ctx.cols["Review"])
      join!(ctx.device)
      assert_push "decisions", _payload
      attach_telemetry(@built, any_process: true)

      Phoenix.PubSub.broadcast(
        Kanban.PubSub,
        "board:#{ctx.board.id}",
        {Kanban.Tasks, :task_updated, task}
      )

      assert_receive {:telemetry_event, @built, _measurements, %{source: :channel}}, 1_000
      refute_push "decisions", _payload, 100
    end

    test "a burst of 100 events rebuilds and pushes once", ctx do
      task = pending_task!(ctx.cols["Review"])
      socket = join!(ctx.device)
      assert_push "decisions", _payload
      attach_telemetry(@built, any_process: true)

      for _ <- 1..100 do
        send(socket.channel_pid, {Kanban.Tasks, :task_updated, task})
      end

      task |> Ecto.Changeset.change(title: "Renamed while bursting") |> Repo.update!()

      assert_receive {:telemetry_event, @built, _measurements, %{source: :channel}}, 1_000
      assert_push "decisions", %{data: %{items: [%{summary: %{title: "Renamed while bursting"}}]}}
      refute_receive {:telemetry_event, @built, _measurements, _metadata}, 100
      refute_push "decisions", _payload, 50
    end

    test "a read notification asks for a rebuild", ctx do
      socket = join!(ctx.device)
      assert_push "decisions", _payload
      attach_telemetry(@built, any_process: true)

      Notifications.Broadcaster.broadcast(ctx.user.id, {:notifications_read, 0})

      assert_receive {:telemetry_event, @built, _measurements, %{source: :channel}}, 1_000
      settle(socket)
    end

    test "web and app open at once each get the change", ctx do
      {tablet, _issued} = device_with_tokens_fixture(ctx.scope, %{device_class: :tablet})
      phone = join!(ctx.device)
      assert_push "decisions", _payload
      tablet_socket = join!(tablet)
      assert_push "decisions", _payload

      # The web's own subscriber on the same board topic.
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")
      review = pending_task!(ctx.cols["Review"])

      Phoenix.PubSub.broadcast(
        Kanban.PubSub,
        "board:#{ctx.board.id}",
        {Kanban.Tasks, :task_updated, review}
      )

      assert_receive {Kanban.Tasks, :task_updated, _task}

      for socket <- [phone, tablet_socket] do
        assert_receive %Phoenix.Socket.Message{
                         event: "decisions",
                         topic: "me:inbox",
                         payload: payload
                       },
                       1_000

        assert item_ids(payload) == ["review:task:#{review.id}"]
        settle(socket)
      end
    end
  end

  describe "access changes" do
    setup ctx do
      owner = user_fixture()
      shared = ai_optimized_board_fixture(owner)
      {:ok, _member} = Boards.add_user_to_board(shared, ctx.user, :modify, owner)
      %{owner: owner, shared: shared}
    end

    test "board_access_changed re-subscribes and drops the old board", ctx do
      shared_review = pending_task!(columns(ctx.shared)["Review"])
      socket = join!(ctx.device)

      assert_push "decisions", payload
      assert "review:task:#{shared_review.id}" in item_ids(payload)
      assert "board:#{ctx.shared.id}" in board_topics(socket)

      {:ok, _removed} = Boards.remove_user_from_board(ctx.shared, ctx.user, ctx.owner)

      assert_decisions_until(&("review:task:#{shared_review.id}" not in item_ids(&1)))
      attach_telemetry(@built, any_process: true)
      drain_rebuilds(socket)
      refute "board:#{ctx.shared.id}" in board_topics(socket)

      # A change on the dropped board no longer reaches the channel.
      Phoenix.PubSub.broadcast(
        Kanban.PubSub,
        "board:#{ctx.shared.id}",
        {Kanban.Tasks, :task_updated, shared_review}
      )

      refute_receive {:telemetry_event, @built, _measurements, _metadata}, 100
    end

    test "a board deleted by its owner drops its items and its topic", ctx do
      shared_review = pending_task!(columns(ctx.shared)["Review"])
      socket = join!(ctx.device)

      assert_push "decisions", payload
      assert "review:task:#{shared_review.id}" in item_ids(payload)

      {:ok, _deleted} = Boards.delete_board(ctx.shared, ctx.owner)

      assert_decisions_until(&("review:task:#{shared_review.id}" not in item_ids(&1)))
      settle(socket)
      refute "board:#{ctx.shared.id}" in board_topics(socket)
    end

    test "a board_access_changed notification subscribes a board the person gained", ctx do
      socket = join!(ctx.device)
      assert_push "decisions", _payload
      gained = ai_optimized_board_fixture(ctx.owner)
      gained_review = pending_task!(columns(gained)["Review"])

      {:ok, _member} = Boards.add_user_to_board(gained, ctx.user, :read_only, ctx.owner)

      assert_decisions_until(&("review:task:#{gained_review.id}" in item_ids(&1)))
      assert "board:#{gained.id}" in board_topics(socket)
    end

    test "a notification of an access change sent directly triggers the re-read", ctx do
      socket = join!(ctx.device)
      assert_push "decisions", _payload
      gained = ai_optimized_board_fixture(ctx.owner)

      Repo.insert!(%Kanban.Boards.BoardUser{
        board_id: gained.id,
        user_id: ctx.user.id,
        access: :read_only
      })

      send(
        socket.channel_pid,
        {:notification_created, %Notification{event_type: :board_access_changed}}
      )

      assert_eventually(fn -> "board:#{gained.id}" in board_topics(socket) end)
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

  # D466: gains that send no board_access_changed notification.
  describe "access gained without a notification" do
    setup do
      organization = organization_fixture()
      owner = user_fixture()
      organization_member_fixture(organization, owner, :org_admin)
      workspace = org_workspace_fixture(organization)
      %{organization: organization, owner: owner, workspace: workspace}
    end

    test "becoming an org-admin rebuilds with the Organization's boards' items", ctx do
      {:ok, org_board} =
        Boards.create_ai_optimized_board(ctx.owner, %{name: "Org board"},
          workspace: ctx.workspace
        )

      assert org_board.workspace_id == ctx.workspace.id
      review = pending_task!(columns(org_board)["Review"])
      socket = join!(ctx.device)
      assert_push "decisions", payload
      refute "review:task:#{review.id}" in item_ids(payload)

      {:ok, _membership} =
        Organizations.appoint_org_admin(admin_fixture(), ctx.organization, ctx.user)

      payload = assert_decisions_until(&("review:task:#{review.id}" in item_ids(&1)))
      assert payload == expected(ctx.scope)
      assert "board:#{org_board.id}" in board_topics(socket)
    end

    test "a board moved into the person's Organization is subscribed", ctx do
      organization_member_fixture(ctx.organization, ctx.user, :org_admin)
      moved = ai_optimized_board_fixture(ctx.owner)
      review = pending_task!(columns(moved)["Review"])
      socket = join!(ctx.device)
      assert_push "decisions", payload
      refute "review:task:#{review.id}" in item_ids(payload)

      {:ok, _board} = Workspaces.move_board_to_workspace(ctx.owner, moved, ctx.workspace)

      assert_decisions_until(&("review:task:#{review.id}" in item_ids(&1)))
      assert "board:#{moved.id}" in board_topics(socket)
    end

    test "a gain to a board the channel already covers asks for no rebuild", ctx do
      socket = join!(ctx.device)
      assert_push "decisions", _payload
      attach_telemetry(@built, any_process: true)

      send(socket.channel_pid, {Boards, :access_gained, [ctx.board.id]})
      settle(socket)

      refute :sys.get_state(socket.channel_pid).assigns.coalescer |> Coalescer.pending?()
      refute_receive {:telemetry_event, @built, _measurements, _metadata}, 100
    end

    test "subscribes to the person's board-access topic on join", ctx do
      socket = join!(ctx.device)
      assert_push "decisions", _payload

      assert AccessSignal.topic(ctx.user) in topics(socket)
    end
  end
end
