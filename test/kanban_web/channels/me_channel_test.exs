defmodule KanbanWeb.MeChannelTest do
  @moduledoc """
  `KanbanWeb.MeChannel.sync_boards/2`, and a board lost or deleted while a channel
  joins (D554).

  The order is forced: a handler on the repo's query event runs the change in the
  reading process, right after its read of the boards or the reviews, before its next step.
  """
  # Not async: the query handler is global, and the channel reads the test's connection.
  use KanbanWeb.ChannelCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.DevicesFixtures
  import Kanban.TasksFixtures

  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Repo
  alias KanbanWeb.AgentsChannel
  alias KanbanWeb.InboxChannel
  alias KanbanWeb.MeChannel
  alias KanbanWeb.SocketToken
  alias KanbanWeb.UserSocket

  @prefixes ["agents", "board"]

  setup do
    user = user_fixture()
    owner = user_fixture()
    [kept, lost] = for _ <- 1..2, do: ai_optimized_board_fixture(owner)
    ctx = %{user: user, owner: owner, scope: user_scope_fixture(user), kept: kept, lost: lost}
    Enum.each([kept, lost], &add(ctx, &1))
    ctx
  end

  defp add(ctx, board),
    do: {:ok, _} = Boards.add_user_to_board(board, ctx.user, :read_only, ctx.owner)

  defp remove(ctx, board),
    do: {:ok, _} = Boards.remove_user_from_board(board, ctx.user, ctx.owner)

  # The query of `Kanban.Boards.list_app_board_ids/1`.
  @board_read ~r/^SELECT DISTINCT s0\."board_id" FROM \(/
  # The task query of `Kanban.Reviews.list_pending_reviews/1`.
  @review_read ~r/ FROM "tasks" AS .+ ORDER BY COALESCE\(t0\."review_requested_at"/

  defp after_board_reads(changes, in_channel? \\ false),
    do: after_reads(@board_read, changes, in_channel?)

  # Runs the nth of `changes` right after the nth query that matches `read` in the
  # test's own process, or in the channel's when `in_channel?`. `ran/1` checks that each
  # one ran, as a handler that raises is only logged and detached.
  defp after_reads(read, changes, in_channel?) do
    ref = make_ref()
    left = start_supervised!({Agent, fn -> Enum.with_index(changes, 1) end}, id: ref)
    config = %{test: self(), ref: ref, left: left, read: read, in_channel?: in_channel?}

    :ok = :telemetry.attach(ref, [:kanban, :repo, :query], &__MODULE__.on_query/4, config)
    on_exit(fn -> :telemetry.detach(ref) end)
    {ref, length(changes)}
  end

  @doc false
  def on_query(_event, _measurements, %{query: query}, config) do
    if self() != config.test == config.in_channel? and query =~ config.read, do: run_next(config)
  end

  defp run_next(%{test: test, ref: ref, left: left}) do
    with {change, n} <- Agent.get_and_update(left, &pop/1) do
      change.()
      send(test, {ref, n})
    end
  end

  defp pop([]), do: {nil, []}
  defp pop([next | rest]), do: {next, rest}

  defp ran({ref, count}) do
    for n <- 1..count, do: assert_receive({^ref, ^n}, 2_000)
    :telemetry.detach(ref)
  end

  defp new_socket(ctx),
    do: %Phoenix.Socket{assigns: %{current_scope: ctx.scope, board_ids: MapSet.new()}}

  defp covered(socket), do: Enum.sort(socket.assigns.board_ids)

  # The board topics `pid` is subscribed to, each as often as it is.
  defp topics(pid \\ self()) do
    Kanban.PubSub
    |> Registry.keys(pid)
    |> Enum.filter(&(&1 =~ ~r/^(agents|board):/))
    |> Enum.sort()
  end

  defp both(board), do: Enum.map(@prefixes, &"#{&1}:#{board.id}")

  describe "sync_boards/2" do
    # Edge case: several topic prefixes for one board.
    test "sync_boards: every prefix of a lost board is left", ctx do
      socket = ctx |> new_socket() |> MeChannel.sync_boards(@prefixes)
      assert topics() == Enum.sort(both(ctx.kept) ++ both(ctx.lost))

      remove(ctx, ctx.lost)
      socket = MeChannel.sync_boards(socket, @prefixes)

      assert covered(socket) == [ctx.kept.id]
      assert topics() == both(ctx.kept)
    end

    test "sync_boards: a board lost between the read and the subscribe is not left subscribed",
         ctx do
      changes = after_board_reads([fn -> remove(ctx, ctx.lost) end])
      socket = ctx |> new_socket() |> MeChannel.sync_boards(@prefixes)
      ran(changes)

      assert covered(socket) == [ctx.kept.id]
      assert topics() == both(ctx.kept)
    end

    test "sync_boards: an unchanged board is subscribed once", ctx do
      socket = ctx |> new_socket() |> MeChannel.sync_boards("board")
      assert topics() == Enum.sort(["board:#{ctx.kept.id}", "board:#{ctx.lost.id}"])

      # Nothing is new, so nothing is read or subscribed again.
      {ref, _count} = after_board_reads([fn -> :first end, fn -> :second end])
      assert MeChannel.sync_boards(socket, "board").assigns == socket.assigns
      ran({ref, 1})
      refute_received {^ref, 2}
      assert topics() == Enum.sort(["board:#{ctx.kept.id}", "board:#{ctx.lost.id}"])
    end

    # Edge case: every board is lost while joining.
    test "sync_boards: losing every board leaves no subscription", ctx do
      changes = after_board_reads([fn -> Enum.each([ctx.kept, ctx.lost], &remove(ctx, &1)) end])
      socket = ctx |> new_socket() |> MeChannel.sync_boards(@prefixes)
      ran(changes)

      assert covered(socket) == []
      assert topics() == []
    end

    # Edge case: access lost and regained while joining.
    test "sync_boards: access lost and regained leaves one subscription", ctx do
      changes =
        after_board_reads([fn -> remove(ctx, ctx.lost) end, fn -> add(ctx, ctx.lost) end])

      socket = ctx |> new_socket() |> MeChannel.sync_boards(@prefixes)
      # The second read lacks the board, so its return is found by the next sync.
      socket = MeChannel.sync_boards(socket, @prefixes)
      ran(changes)

      assert covered(socket) == Enum.sort([ctx.kept.id, ctx.lost.id])
      assert topics() == Enum.sort(both(ctx.kept) ++ both(ctx.lost))
    end
  end

  test "Agents channel: a board lost while joining is not in the pushed state", ctx do
    for {board, agent} <- [{ctx.kept, "Claude"}, {ctx.lost, "Gemini"}] do
      doing = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Doing"))
      task_fixture(doing, %{created_by_agent: agent})
    end

    socket = connect!(ctx)

    changes = after_board_reads([fn -> remove(ctx, ctx.lost) end], true)
    {:ok, _reply, socket} = subscribe_and_join(socket, AgentsChannel, "me:agents")
    ran(changes)

    assert_push "agents", %{data: %{agents: agents}}
    assert Enum.map(agents, & &1.name) == ["Claude"]
    assert topics(socket.channel_pid) == both(ctx.kept)
  end

  test "Inbox channel: a board deleted while the reviews are read does not end the channel",
       ctx do
    [kept, _lost] = for board <- [ctx.kept, ctx.lost], do: pending_review(board)
    socket = connect!(ctx)

    delete = fn -> {:ok, _} = Boards.delete_board(ctx.lost, ctx.owner) end
    changes = after_reads(@review_read, [delete], true)
    {:ok, _reply, socket} = subscribe_and_join(socket, InboxChannel, "me:inbox")
    ran(changes)

    assert_push "decisions", %{data: %{items: items}}
    assert Enum.map(items, & &1.id) == ["review:task:#{kept.id}"]
    assert Process.alive?(socket.channel_pid)
  end

  defp connect!(ctx) do
    {device, _issued} = device_with_tokens_fixture(ctx.scope, %{device_class: :phone})
    {token, _expires_at} = SocketToken.sign(device)
    {:ok, socket} = connect(UserSocket, %{"token" => token})
    socket
  end

  defp pending_review(board) do
    board
    |> Columns.list_columns()
    |> Enum.find(&(&1.name == "Review"))
    |> task_fixture()
    |> Ecto.Changeset.change(needs_review: true, completed_at: DateTime.utc_now(:second))
    |> Repo.update!()
  end
end
