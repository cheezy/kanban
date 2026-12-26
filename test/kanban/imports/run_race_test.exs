defmodule Kanban.Imports.RunRaceTest do
  @moduledoc """
  Shows that a run's status moves by compare-and-set, never by a read
  followed by a write, using real, separate Postgres sessions: a second
  session locks a `draft` run, moves it to `fetching` and commits, while
  `Kanban.Imports.Queries.transition_run/2` for the same `draft` run waits
  on the row lock. Once the lock is released the waiting update finds the
  run no longer `draft` and returns `{:error, :stale}`. A read-then-write
  would have read `draft` and overwritten the other session's move.

  `Kanban.Imports.Queries.update_fetched_run/2` is shown the same way to lock
  the run before it reads it: a change that waited sees the other session's
  commit, so two saves of a run's mapping cannot both start from one version.

  The test sandbox never commits, so a second session cannot see sandboxed
  rows. This module therefore checks out unsandboxed connections and commits
  its fixtures for real, which is why it is not async. The workspace is
  inserted straight through `Repo`, its run goes with it on delete, and
  `on_exit` deletes it by this test's unique slug.
  """
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Run
  alias Kanban.Repo
  alias Kanban.Workspaces.Workspace

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    uniq = System.unique_integer([:positive])
    slug = "import-run-race-#{uniq}"
    # Registered before the first insert, so a setup that fails part-way
    # still deletes whatever it committed.
    on_exit(fn -> delete_committed(slug) end)

    workspace =
      Repo.insert!(%Workspace{name: "Import run race #{uniq}", slug: slug, personal: true})

    run = Repo.insert!(%Run{workspace_id: workspace.id})

    %{run: run}
  end

  test "a transition waiting on another session's move is refused as stale", %{run: run} do
    holder = hold_and_update(run.id, "status = 'fetching'")
    transition = in_own_session(fn -> Queries.transition_run(run, :fetching) end)

    await_run_lock_waiter("UPDATE \"import_runs\"%")
    send(holder.pid, :proceed)
    assert Task.await(holder) == :moved

    assert Task.await(transition) == {:error, :stale}
    assert Repo.get!(Run, run.id).status == :fetching
  end

  test "a change to a fetched run that waited sees what the other session saved", %{run: run} do
    run = run |> Ecto.Changeset.change(status: :fetched) |> Repo.update!()
    holder = hold_and_update(run.id, "mapping_version = 1")

    # As Kanban.Imports.MappingChoice does: refused when the version moved on.
    save =
      in_own_session(fn ->
        Queries.update_fetched_run(run, fn
          %Run{mapping_version: 0} -> {:ok, [mapping_version: 1, mapping: %{"lost" => true}]}
          %Run{mapping_version: version} -> {:error, {:saved_meanwhile, version}}
        end)
      end)

    await_run_lock_waiter("SELECT%FROM \"import_runs\"%FOR UPDATE%")
    send(holder.pid, :proceed)
    assert Task.await(holder) == :moved

    assert Task.await(save) == {:error, {:saved_meanwhile, 1}}
    assert Repo.get!(Run, run.id).mapping == nil
  end

  # Runs `fun` in a task with a database session of its own.
  defp in_own_session(fun) do
    Task.async(fn ->
      :ok = Sandbox.checkout(Repo, sandbox: false)

      Repo.checkout(fn ->
        Repo.query!("SET lock_timeout = '5s'")
        result = fun.()
        Repo.query!("RESET lock_timeout")
        result
      end)
    end)
  end

  # A second session that locks run `run_id` FOR UPDATE, changes it by the SQL
  # `set` and commits once told to proceed.
  defp hold_and_update(run_id, set) do
    test_pid = self()
    conn = second_session()

    holder =
      Task.async(fn ->
        {:ok, result} =
          Postgrex.transaction(conn, fn c ->
            Postgrex.query!(c, "SET LOCAL lock_timeout = '5s'", [])
            Postgrex.query!(c, "SELECT id FROM import_runs WHERE id = $1 FOR UPDATE", [run_id])

            Postgrex.query!(c, "UPDATE import_runs SET #{set} WHERE id = $1", [run_id])

            send(test_pid, :holding)
            receive do: (:proceed -> :moved)
          end)

        result
      end)

    assert_receive :holding, 5_000
    holder
  end

  defp await_run_lock_waiter(query, attempts \\ 500)

  defp await_run_lock_waiter(_query, 0),
    do: flunk("no session waited on the import_runs row lock")

  defp await_run_lock_waiter(query, attempts) do
    if run_lock_waiters(query) >= 1 do
      :ok
    else
      Process.sleep(10)
      await_run_lock_waiter(query, attempts - 1)
    end
  end

  # Only sessions waiting on a lock with a query like `query`, so lock waits
  # from other tests running at the same time are not counted.
  defp run_lock_waiters(query) do
    %{rows: [[count]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_stat_activity " <>
          "WHERE datname = current_database() AND wait_event_type = 'Lock' " <>
          "AND query LIKE $1",
        [query]
      )

    count
  end

  # A raw connection outside the sandbox, so its row lock really contends
  # with the transition's. Linked to the test process, so it closes with the
  # test.
  defp second_session do
    config = Keyword.drop(Repo.config(), [:pool, :pool_size, :ownership_timeout])
    {:ok, conn} = Postgrex.start_link(config)
    conn
  end

  # on_exit runs in its own process, which needs its own connection. The run
  # is deleted with its workspace.
  defp delete_committed(slug) do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    from(w in Workspace, where: w.slug == ^slug) |> Repo.delete_all()
  end
end
