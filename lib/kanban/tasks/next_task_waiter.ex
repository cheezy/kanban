defmodule Kanban.Tasks.NextTaskWaiter do
  @moduledoc """
  Long-poll support for `GET /api/tasks/next?wait=N` (W3010).

  `await/4` answers with the next claimable task as soon as one exists, or
  with `nil` once the wait runs out. It never polls the database on a timer:

    1. It takes one of the token's waiting slots in the
       `Kanban.Tasks.NextTaskWaiters` registry. A token holds at most
       `max_waiters/0` slots at once, so one token cannot tie up the server's
       connections. Over the cap it runs the query once and, finding nothing,
       answers `{:error, :too_many_waiters}`.
    2. It starts a linked listener process that subscribes to the board's
       `"board:<id>"` PubSub topic — the same topic the board LiveViews follow
       — and only then runs the first query, so a task made claimable between
       the query and the subscription cannot be missed.
    3. Each broadcast on that topic wakes the waiter, which re-runs the same
       authorized, board-scoped, capability-filtered query
       (`AgentQueries.get_next_task/4`), with the same `:exclude` list. The
       broadcast's content is never trusted, and only the token's own board
       is subscribed, so a task on a board the token cannot see never wakes
       the request.
    4. At the deadline it runs the query one last time (a claim that expired
       during the wait broadcasts nothing) and returns.

  No Repo connection is held while waiting: each query checks a connection out
  only for itself, and nothing here opens a transaction. The listener keeps
  broadcasts out of the caller's mailbox; it is linked, so it dies with a
  request process that is killed, and it is stopped when `await/4` returns.
  """

  alias Kanban.Tasks.AgentQueries

  @registry Kanban.Tasks.NextTaskWaiters
  @default_max_waiters 10

  @doc "The registry that counts each token's waiting requests."
  def registry, do: @registry

  @doc """
  How many requests one key (an API token id) may hold waiting at once.
  Configured with `config :kanban, :next_task_wait_max_per_token, n`.
  """
  def max_waiters,
    do: Application.get_env(:kanban, :next_task_wait_max_per_token, @default_max_waiters)

  @doc """
  Waits up to `opts[:wait_ms]` milliseconds for a claimable task on `board_id`.

  Options:

    * `:wait_ms` (required) — the longest the call may wait.
    * `:waiter_key` (required) — the key the waiting slot is counted under,
      normally the API token's id.
    * `:max_waiters` — overrides `max_waiters/0`.
    * `:exclude` — task identifiers left out of every query (W3322): the
      first one, each re-run on a wake-up, the deadline re-check and the
      over-cap answer. An excluded task that becomes claimable wakes the
      waiter, finds nothing and keeps it waiting. Defaults to `[]`.

  Returns `{:ok, task}`, `{:ok, nil}` when the wait ran out, or
  `{:error, :too_many_waiters}` when the key already holds its cap of waiting
  requests and no task is claimable right now.
  """
  def await(agent_capabilities, board_id, user_id, opts) do
    wait_ms = Keyword.fetch!(opts, :wait_ms)
    key = Keyword.fetch!(opts, :waiter_key)
    max = Keyword.get(opts, :max_waiters, max_waiters())
    exclude = Keyword.get(opts, :exclude, [])

    query = fn ->
      AgentQueries.get_next_task(agent_capabilities, board_id, user_id, exclude: exclude)
    end

    deadline = now_ms() + wait_ms

    case take_slot(key, max) do
      :ok -> wait_in_slot(query, board_id, deadline, key)
      :over_cap -> answer_over_cap(query.())
    end
  end

  defp answer_over_cap(nil), do: {:error, :too_many_waiters}
  defp answer_over_cap(task), do: {:ok, task}

  # Register first, then count: two racing requests can at worst both be
  # refused, never both admitted past the cap.
  defp take_slot(key, max) do
    {:ok, _owner} = Registry.register(@registry, key, nil)

    if Registry.count_match(@registry, key, :_) > max do
      Registry.unregister(@registry, key)
      :over_cap
    else
      :ok
    end
  end

  defp wait_in_slot(query, board_id, deadline, key) do
    listener = start_listener(board_id)

    try do
      {:ok, wait_loop(query, listener, deadline)}
    after
      stop_listener(listener)
      Registry.unregister(@registry, key)
    end
  end

  defp wait_loop(query, listener, deadline) do
    case query.() do
      nil -> wait_for_change(query, listener, deadline)
      task -> task
    end
  end

  defp wait_for_change(query, {_pid, ref} = listener, deadline) do
    case deadline - now_ms() do
      remaining when remaining <= 0 ->
        nil

      remaining ->
        receive do
          {^ref, :board_changed} ->
            flush(ref)
            wait_loop(query, listener, deadline)
        after
          remaining -> query.()
        end
    end
  end

  defp start_listener(board_id) do
    parent = self()
    ref = make_ref()

    pid =
      spawn_link(fn ->
        :ok = Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{board_id}")
        send(parent, {ref, :subscribed})
        listen(parent, ref)
      end)

    receive do
      {^ref, :subscribed} -> {pid, ref}
    end
  end

  # Board broadcasts come in many shapes, so any message is a wake-up. A burst
  # of messages is collapsed into one wake-up.
  defp listen(parent, ref) do
    receive do
      _message ->
        drain_mailbox()
        send(parent, {ref, :board_changed})
        listen(parent, ref)
    end
  end

  defp drain_mailbox do
    receive do
      _message -> drain_mailbox()
    after
      0 -> :ok
    end
  end

  # Unlink before killing, or the :killed exit would take the caller down too.
  defp stop_listener({pid, ref}) do
    Process.unlink(pid)
    Process.exit(pid, :kill)
    flush(ref)
  end

  defp flush(ref) do
    receive do
      {^ref, _message} -> flush(ref)
    after
      0 -> :ok
    end
  end

  defp now_ms, do: System.monotonic_time(:millisecond)
end
