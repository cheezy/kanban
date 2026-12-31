defmodule Kanban.Imports.FetchTurnRaceTest do
  @moduledoc """
  Races `Kanban.Imports.FetchTurn.take/2` on real, committing Postgres
  sessions: of several jobs of one workspace that start at once, exactly one
  gets the turn. The sandboxed tests cannot show this, since every process
  there shares one connection.

  ## Running

  Tagged `:import_fetch_race`, which `test/test_helper.exs` excludes. The rows
  commit, so it runs only in a throwaway database whose name ends in `_race`:

      dropdb --if-exists kanban_test_a_race
      MIX_TEST_PARTITION=_a_race MIX_ENV=test mix test --only import_fetch_race test/kanban/imports/fetch_turn_race_test.exs
      dropdb kanban_test_a_race
  """
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Imports.FetchTurn
  alias Kanban.Imports.Workers.FetchWorker
  alias Kanban.ImportsFixtures
  alias Kanban.OrganizationsFixtures
  alias Kanban.Repo
  alias Kanban.WorkspacesFixtures

  @moduletag :import_fetch_race
  @moduletag timeout: 120_000

  # Few enough racers that each holds its own pooled connection at once.
  @racers 6
  @rounds 20

  setup_all do
    database = Repo.config()[:database]

    unless String.ends_with?(database, "_race"),
      do: raise("commits its rows, so it needs a database ending in _race, not #{database}")

    :ok
  end

  test "of several jobs of one workspace that start at once one gets the turn" do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    for _round <- 1..@rounds do
      workspace =
        WorkspacesFixtures.org_workspace_fixture(OrganizationsFixtures.organization_fixture())

      answers =
        1..@racers
        |> Enum.map(fn _racer -> started(workspace) end)
        |> race()

      assert Enum.count(answers, &match?({:ok, _run}, &1)) == 1
      assert Enum.count(answers, &(&1 == :queued)) == @racers - 1
    end
  end

  # A fetching run with its job as Oban leaves it once it has started it.
  defp started(workspace) do
    run = ImportsFixtures.run_fixture(workspace, %{status: :fetching})

    job =
      %{run_id: run.id}
      |> FetchWorker.new()
      |> Ecto.Changeset.change(state: "executing", attempt: 1, attempted_at: DateTime.utc_now())
      |> Repo.insert!()

    {run, job}
  end

  defp race(jobs) do
    racers = Enum.map(jobs, &start_racer(&1, self()))
    Enum.each(racers, &await_ready/1)
    Enum.each(racers, &send(&1.pid, :go))
    Task.await_many(racers, 30_000)
  end

  # Each racer takes its own committing connection, says it is ready, and
  # waits for the shared go so every take starts at once.
  defp start_racer({run, job}, parent) do
    Task.async(fn ->
      Sandbox.checkout(Repo, sandbox: false)
      send(parent, {:ready, self()})
      receive do: (:go -> FetchTurn.take(run, job))
    end)
  end

  defp await_ready(%Task{pid: racer}), do: assert_receive({:ready, ^racer}, 10_000)
end
