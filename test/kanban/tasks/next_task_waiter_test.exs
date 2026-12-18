defmodule Kanban.Tasks.NextTaskWaiterTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures

  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.NextTaskWaiter

  setup do
    user = user_fixture()
    board = ai_optimized_board_fixture(user)
    columns = Columns.list_columns(board)

    %{
      user: user,
      board: board,
      backlog: Enum.find(columns, &(&1.name == "Backlog")),
      ready: Enum.find(columns, &(&1.name == "Ready")),
      key: make_ref()
    }
  end

  defp create_task(column, user, title) do
    {:ok, task} =
      Tasks.create_task(column, %{
        "title" => title,
        "status" => "open",
        "created_by_id" => user.id
      })

    task
  end

  defp start_await(board, user, key, opts) do
    opts = Keyword.merge([wait_ms: 5_000, waiter_key: key], opts)
    Task.async(fn -> Tasks.await_next_task([], board.id, user.id, opts) end)
  end

  # Waits, without a fixed sleep, until a listener is subscribed to the board.
  defp await_subscribed(board, attempts \\ 200)
  defp await_subscribed(_board, 0), do: flunk("the waiter never subscribed to the board")

  defp await_subscribed(board, attempts) do
    if Registry.lookup(Kanban.PubSub, "board:#{board.id}") == [] do
      Process.sleep(10)
      await_subscribed(board, attempts - 1)
    else
      :ok
    end
  end

  defp elapsed_ms(fun) do
    started = System.monotonic_time(:millisecond)
    result = fun.()
    {result, System.monotonic_time(:millisecond) - started}
  end

  describe "await/4" do
    test "returns an already-claimable task at once", %{board: board, user: user, ready: ready} do
      task = create_task(ready, user, "Ready now")

      {result, ms} =
        elapsed_ms(fn ->
          NextTaskWaiter.await([], board.id, user.id, wait_ms: 30_000, waiter_key: make_ref())
        end)

      assert {:ok, %{id: id}} = result
      assert id == task.id
      assert ms < 2_000
    end

    test "wakes when a task is moved to Ready during the wait", %{
      board: board,
      user: user,
      backlog: backlog,
      ready: ready,
      key: key
    } do
      task = create_task(backlog, user, "Moved later")
      waiter = start_await(board, user, key, wait_ms: 10_000)
      await_subscribed(board)

      {:ok, _moved} = Tasks.move_task(task, ready, 0)

      assert {:ok, %{id: id}} = Task.await(waiter, 5_000)
      assert id == task.id
    end

    test "returns nil once the wait runs out", %{board: board, user: user, key: key} do
      {result, ms} =
        elapsed_ms(fn ->
          NextTaskWaiter.await([], board.id, user.id, wait_ms: 300, waiter_key: key)
        end)

      assert result == {:ok, nil}
      assert ms >= 300
    end

    test "re-runs the query on a wake-up rather than trusting the broadcast", %{
      board: board,
      user: user,
      key: key
    } do
      waiter = start_await(board, user, key, wait_ms: 500)
      await_subscribed(board)

      Phoenix.PubSub.broadcast(
        Kanban.PubSub,
        "board:#{board.id}",
        {Kanban.Tasks, :task_moved, :fake}
      )

      assert Task.await(waiter, 5_000) == {:ok, nil}
    end

    test "a task moved to Ready that is excluded does not wake the waiter", %{
      board: board,
      user: user,
      backlog: backlog,
      ready: ready,
      key: key
    } do
      excluded = create_task(backlog, user, "Held by this agent")
      waiter = start_await(board, user, key, wait_ms: 400, exclude: [excluded.identifier])
      await_subscribed(board)

      {:ok, _moved} = Tasks.move_task(excluded, ready, 0)

      # The move woke the waiter, it found nothing and kept waiting until the
      # deadline rather than answering with the excluded task.
      assert Task.await(waiter, 5_000) == {:ok, nil}
    end

    test "the waiter returns the first non-excluded task", %{
      board: board,
      user: user,
      backlog: backlog,
      ready: ready,
      key: key
    } do
      excluded = create_task(ready, user, "Held by this agent")
      later = create_task(backlog, user, "Moved later")

      waiter = start_await(board, user, key, wait_ms: 10_000, exclude: [excluded.identifier])
      await_subscribed(board)
      # Still waiting: the only Ready task is excluded.
      assert Task.yield(waiter, 100) == nil

      # Behind the excluded task, so a re-check that dropped exclude would
      # answer with the excluded task instead.
      {:ok, _moved} = Tasks.move_task(later, ready, 1)

      assert {:ok, %{id: id}} = Task.await(waiter, 5_000)
      assert id == later.id
    end

    test "over the cap the one query still honours exclude", %{
      board: board,
      user: user,
      ready: ready,
      key: key
    } do
      {:ok, _owner} = Registry.register(NextTaskWaiter.registry(), key, nil)
      excluded = create_task(ready, user, "Held by this agent")

      assert NextTaskWaiter.await([], board.id, user.id,
               wait_ms: 5_000,
               waiter_key: key,
               max_waiters: 1,
               exclude: [excluded.identifier]
             ) == {:error, :too_many_waiters}

      Registry.unregister(NextTaskWaiter.registry(), key)
    end

    test "a broadcast on another board does not wake the waiter", %{
      board: board,
      user: user,
      key: key
    } do
      other_user = user_fixture()
      other_board = ai_optimized_board_fixture(other_user)
      other_ready = other_board |> Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))

      waiter = start_await(board, user, key, wait_ms: 400)
      await_subscribed(board)
      create_task(other_ready, other_user, "Not yours")

      assert Task.await(waiter, 5_000) == {:ok, nil}
    end

    test "answers {:error, :too_many_waiters} over the cap when nothing is claimable", %{
      board: board,
      user: user,
      key: key
    } do
      waiter = start_await(board, user, key, wait_ms: 5_000, max_waiters: 1)
      await_subscribed(board)

      assert NextTaskWaiter.await([], board.id, user.id,
               wait_ms: 5_000,
               waiter_key: key,
               max_waiters: 1
             ) == {:error, :too_many_waiters}

      # The refused request gave its slot back; only the first one holds one.
      assert Registry.count_match(NextTaskWaiter.registry(), key, :_) == 1

      Task.shutdown(waiter, :brutal_kill)
    end

    test "over the cap still returns a task that is already claimable", %{
      board: board,
      user: user,
      ready: ready,
      key: key
    } do
      {:ok, _owner} = Registry.register(NextTaskWaiter.registry(), key, nil)
      task = create_task(ready, user, "Claimable")

      assert {:ok, %{id: id}} =
               NextTaskWaiter.await([], board.id, user.id,
                 wait_ms: 5_000,
                 waiter_key: key,
                 max_waiters: 1
               )

      assert id == task.id
      Registry.unregister(NextTaskWaiter.registry(), key)
    end

    test "leaves no slot, subscription or stray message behind", %{
      board: board,
      user: user,
      key: key
    } do
      assert {:ok, nil} =
               NextTaskWaiter.await([], board.id, user.id, wait_ms: 50, waiter_key: key)

      # The slot is released synchronously; the killed listener's subscription
      # is removed by PubSub's registry once that process has exited.
      assert Registry.lookup(NextTaskWaiter.registry(), key) == []
      assert eventually(fn -> Registry.lookup(Kanban.PubSub, "board:#{board.id}") == [] end)
      refute_received {_ref, :board_changed}
      refute_received {_ref, :subscribed}
    end

    test "a killed waiter releases its slot and its subscription", %{
      board: board,
      user: user,
      key: key
    } do
      waiter = start_await(board, user, key, wait_ms: 10_000)
      await_subscribed(board)
      assert Registry.count_match(NextTaskWaiter.registry(), key, :_) == 1

      Task.shutdown(waiter, :brutal_kill)

      assert eventually(fn ->
               Registry.lookup(NextTaskWaiter.registry(), key) == [] and
                 Registry.lookup(Kanban.PubSub, "board:#{board.id}") == []
             end)
    end
  end

  describe "max_waiters/0" do
    test "defaults to 10" do
      assert NextTaskWaiter.max_waiters() == 10
    end
  end

  defp eventually(fun, attempts \\ 200)
  defp eventually(_fun, 0), do: false

  defp eventually(fun, attempts) do
    if fun.() do
      true
    else
      Process.sleep(10)
      eventually(fun, attempts - 1)
    end
  end
end
