defmodule Kanban.Imports.StagingRaceTest do
  @moduledoc """
  Shows that `Kanban.Imports.Staging.upsert_page/2` checks the staging limit
  one page at a time per run, using real, separate Postgres sessions: a
  second session locks the run's row, stages an item and commits, while
  `upsert_page/2` for the same run waits on the row lock. Once the lock is
  released the waiting page counts the committed item and is refused. Without
  the lock both pages would pass the limit on the same total.

  The test sandbox never commits, so a second session cannot see sandboxed
  rows. This module therefore checks out unsandboxed connections and commits
  its fixtures for real, which is why it is not async (the limit is also
  global application env). The workspace is inserted straight through `Repo`,
  its run and staged items go with it on delete, and `on_exit` deletes it by
  this test's unique slug.
  """
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Imports.Run
  alias Kanban.Imports.Staging
  alias Kanban.Repo
  alias Kanban.Workspaces.Workspace

  @held_bytes 1_000

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    previous = Application.get_env(:kanban, Kanban.Imports)
    uniq = System.unique_integer([:positive])
    slug = "import-staging-race-#{uniq}"

    # Registered before the first insert, so a setup that fails part-way
    # still deletes whatever it committed.
    on_exit(fn ->
      restore_limit(previous)
      delete_committed(slug)
    end)

    workspace =
      Repo.insert!(%Workspace{name: "Import staging race #{uniq}", slug: slug, personal: true})

    %{run: Repo.insert!(%Run{workspace_id: workspace.id, status: :fetching})}
  end

  test "a page waiting on another page of the same run counts it against the limit",
       %{run: run} do
    page = [%{external_id: "20001", data: %{"summary" => "waiting page"}}]
    limit = @held_bytes + Staging.encoded_size(hd(page).data) - 1
    Application.put_env(:kanban, Kanban.Imports, staging_limit_bytes: limit)

    holder = hold_and_stage(run.id, "10001", @held_bytes)

    upsert =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo, sandbox: false)

        Repo.checkout(fn ->
          Repo.query!("SET lock_timeout = '5s'")
          result = Staging.upsert_page(run, page)
          Repo.query!("RESET lock_timeout")
          result
        end)
      end)

    await_run_lock_waiter()
    send(holder.pid, :proceed)
    assert Task.await(holder) == :staged

    assert Task.await(upsert) == {:error, :staging_limit}
    assert Staging.staged_bytes(run) == @held_bytes
  end

  # A second session that locks run `run_id` FOR UPDATE, stages one item of
  # `bytes` bytes and commits once told to proceed.
  defp hold_and_stage(run_id, external_id, bytes) do
    test_pid = self()
    conn = second_session()

    holder =
      Task.async(fn ->
        {:ok, result} =
          Postgrex.transaction(conn, fn c ->
            Postgrex.query!(c, "SET LOCAL lock_timeout = '5s'", [])
            Postgrex.query!(c, "SELECT id FROM import_runs WHERE id = $1 FOR UPDATE", [run_id])

            Postgrex.query!(
              c,
              "INSERT INTO import_staged_items " <>
                "(run_id, external_id, data, byte_size, inserted_at, updated_at) " <>
                "VALUES ($1, $2, '{}'::jsonb, $3, now(), now())",
              [run_id, external_id, bytes]
            )

            send(test_pid, :holding)
            receive do: (:proceed -> :staged)
          end)

        result
      end)

    assert_receive :holding, 5_000
    holder
  end

  defp await_run_lock_waiter(attempts \\ 500)

  defp await_run_lock_waiter(0), do: flunk("no session waited on the import_runs row lock")

  defp await_run_lock_waiter(attempts) do
    if run_lock_waiters() >= 1 do
      :ok
    else
      Process.sleep(10)
      await_run_lock_waiter(attempts - 1)
    end
  end

  # Only sessions waiting on a lock while locking an import_runs row, so lock
  # waits from other tests running at the same time are not counted.
  defp run_lock_waiters do
    %{rows: [[count]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_stat_activity " <>
          "WHERE datname = current_database() AND wait_event_type = 'Lock' " <>
          "AND query LIKE 'SELECT %\"import_runs\"%FOR UPDATE%'"
      )

    count
  end

  # A raw connection outside the sandbox, so its row lock really contends
  # with the page's. Linked to the test process, so it closes with the test.
  defp second_session do
    config = Keyword.drop(Repo.config(), [:pool, :pool_size, :ownership_timeout])
    {:ok, conn} = Postgrex.start_link(config)
    conn
  end

  defp restore_limit(nil), do: Application.delete_env(:kanban, Kanban.Imports)
  defp restore_limit(value), do: Application.put_env(:kanban, Kanban.Imports, value)

  # on_exit runs in its own process, which needs its own connection. The run
  # and its staged items are deleted with the workspace.
  defp delete_committed(slug) do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    from(w in Workspace, where: w.slug == ^slug) |> Repo.delete_all()
  end
end
