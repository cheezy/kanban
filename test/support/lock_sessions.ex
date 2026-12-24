defmodule Kanban.LockSessions do
  @moduledoc """
  Real, separate Postgres sessions for tests that show two transactions take
  their locks in the same order, so one waits for the other instead of
  deadlocking.

  The interleaving is made deterministic by a session that holds a row
  (`hold/2`) or a table (`hold_writes/1`), or by one that stops itself at a
  chosen statement (`start_paused/2`). `pg_stat_activity` confirms who waits before the test
  goes on.

  The sandbox's sessions cannot see each other's rows, so a test using this
  checks out unsandboxed connections, commits its fixtures and deletes them in
  `on_exit`, and is not async. Every session here is always rolled back, so
  none commits an audit row, which could never be deleted.
  """

  import ExUnit.Assertions
  import ExUnit.Callbacks, only: [on_exit: 1]

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Repo

  @doc """
  Starts `fun` in its own session and waits until `waiters` sessions in all
  wait on a lock.
  """
  def start_waiting(fun, waiters) do
    session = start_rolled_back(fun)
    await_lock_waiters(waiters)
    session
  end

  # A deadlock surfaces as a Postgrex.Error (40P01) from whichever session
  # Postgres aborts; it is returned so the assertions show it. lock_timeout
  # turns a wait that never ends into an error too.
  defp start_rolled_back(fun) do
    Task.async(fn ->
      :ok = Sandbox.checkout(Repo, sandbox: false)

      try do
        Repo.transaction(fn ->
          Repo.query!("SET LOCAL lock_timeout = '5s'")
          Repo.rollback({:finished, fun.()})
        end)
      rescue
        error in Postgrex.Error -> {:error, {:raised, error.postgres && error.postgres.code}}
      end
    end)
  end

  @doc """
  What the session's `fun` returned, or `{:raised, code}` with the Postgres
  error code, `:deadlock_detected` for a deadlock.
  """
  def result(session) do
    case Task.await(session, 10_000) do
      {:error, {:finished, result}} -> result
      {:error, raised} -> raised
    end
  end

  @doc "Starts a session that locks `row` with `strength` until `release/1`."
  def hold(%schema{id: id}, strength) do
    start_holding("SELECT id FROM #{schema.__schema__(:source)} WHERE id = $1 #{strength}", [id])
  end

  @doc """
  Starts a session that makes every write to the table of `schema` wait until
  `release/1`. Reads and row locks go on.
  """
  def hold_writes(schema) do
    start_holding("LOCK TABLE #{schema.__schema__(:source)} IN SHARE MODE", [])
  end

  defp start_holding(sql, params) do
    test_pid = self()
    config = Keyword.drop(Repo.config(), [:pool, :pool_size, :ownership_timeout])
    {:ok, conn} = Postgrex.start_link(config)

    holder =
      Task.async(fn ->
        Postgrex.transaction(conn, fn c ->
          Postgrex.query!(c, sql, params)
          send(test_pid, :holding)
          receive do: (:proceed -> :released)
        end)
      end)

    assert_receive :holding, 5_000
    holder
  end

  @doc "Ends a session of `hold/2` or `hold_writes/1`."
  def release(holder) do
    send(holder.pid, :proceed)
    assert Task.await(holder) == {:ok, :released}
  end

  @doc "Lets `start_paused/2` sessions stop themselves. Call it once per test."
  def attach_pauses do
    handler = {__MODULE__, make_ref()}
    on_query = &__MODULE__.pause_after/4
    :ok = :telemetry.attach(handler, [:kanban, :repo, :query], on_query, nil)
    on_exit(fn -> :telemetry.detach(handler) end)
  end

  @doc false
  def pause_after(_event, _measurements, %{query: query}, _config) do
    with {test_pid, text} <- Process.get(:pause_at), true <- query =~ text do
      Process.delete(:pause_at)
      send(test_pid, {:paused, self()})

      receive do
        {:resume, before_going_on} -> before_going_on.()
      end
    end
  end

  @doc """
  Starts `fun` in its own session and waits until it has sent the first
  statement that contains or matches `text`.
  """
  def start_paused(fun, text) do
    test_pid = self()

    session =
      start_rolled_back(fn ->
        Process.put(:pause_at, {test_pid, text})
        fun.()
      end)

    pid = session.pid
    assert_receive {:paused, ^pid}, 5_000
    session
  end

  @doc """
  Like `start_paused/2`, but also goes on when `waiters` sessions in all wait
  on a lock. For a session that stops at `text` when its locks are taken in
  order, and would wait earlier if they were not.
  """
  def start_paused_or_waiting(fun, text, waiters) do
    test_pid = self()

    session =
      start_rolled_back(fn ->
        Process.put(:pause_at, {test_pid, text})
        fun.()
      end)

    await_paused_or_waiting(session.pid, waiters, 500)
    session
  end

  defp await_paused_or_waiting(_pid, waiters, 0),
    do: flunk("the session neither stopped nor made #{waiters} sessions wait")

  defp await_paused_or_waiting(pid, waiters, attempts) do
    receive do
      {:paused, ^pid} -> :ok
    after
      10 ->
        if lock_waiters() != waiters, do: await_paused_or_waiting(pid, waiters, attempts - 1)
    end
  end

  @doc """
  Lets a session of `start_paused/2` go on. It runs `before_going_on` first, in
  its own transaction.
  """
  def resume(session, before_going_on \\ fn -> :ok end),
    do: send(session.pid, {:resume, before_going_on})

  @doc "Waits until `expected` sessions in all wait on a lock."
  def await_lock_waiters(expected, attempts \\ 500)

  def await_lock_waiters(expected, 0),
    do: flunk("expected #{expected} sessions waiting on a lock, saw #{lock_waiters()}")

  def await_lock_waiters(expected, attempts) do
    if lock_waiters() == expected do
      :ok
    else
      Process.sleep(10)
      await_lock_waiters(expected, attempts - 1)
    end
  end

  defp lock_waiters do
    %{rows: [[count]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_stat_activity " <>
          "WHERE datname = current_database() AND wait_event_type = 'Lock'"
      )

    count
  end
end
