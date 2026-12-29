defmodule Kanban.AgentActivity.ClaimLimitsRaceTest do
  @moduledoc """
  Races reports of one claim on real, committing Postgres sessions: with one place
  left under `Kanban.AgentActivity.ClaimLimits.max_stored_events/0`, several reports
  at once store exactly one more event, and all are accepted. The sandboxed tests
  cannot show this, since every process there shares one connection.

  ## Running

  Tagged `:agent_activity_race`, which `test/test_helper.exs` excludes. The rows
  commit, so it runs only in a throwaway database whose name ends in `_race`:

      dropdb --if-exists kanban_test_a_race
      MIX_TEST_PARTITION=_a_race MIX_ENV=test mix test --only agent_activity_race test/kanban/agent_activity/claim_limits_race_test.exs
      dropdb kanban_test_a_race
  """
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Accounts.Scope
  alias Kanban.AccountsFixtures
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.ClaimLimits
  alias Kanban.BoardsFixtures
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.TasksFixtures

  @moduletag :agent_activity_race
  @moduletag timeout: 120_000

  # Few enough racers that each holds its own pooled connection at once.
  @racers 6

  setup_all do
    database = Repo.config()[:database]

    unless String.ends_with?(database, "_race"),
      do: raise("commits its rows, so it needs a database ending in _race, not #{database}")

    :ok
  end

  test "reports at once with one place left store one more event" do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    owner = AccountsFixtures.user_fixture()
    board = BoardsFixtures.ai_optimized_board_fixture(owner)
    ready = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
    task = TasksFixtures.task_fixture(ready)
    {:ok, claimed, _hook} = Tasks.claim_next_task([], owner, board.id, task.identifier)
    max = ClaimLimits.max_stored_events()
    now = DateTime.utc_now()

    row = %{
      task_id: task.id,
      board_id: board.id,
      step: "explorer",
      state: "started",
      source: "live",
      occurred_at: now,
      inserted_at: now
    }

    Repo.insert_all(ActivityEvent, List.duplicate(row, max - 1))
    claimed = Repo.preload(claimed, :column)

    params = %{
      "claim_id" => claimed.claim_id,
      "events" => [%{"step" => "planner", "state" => "started"}]
    }

    parent = self()

    racers =
      for _ <- 1..@racers do
        Task.async(fn ->
          Sandbox.checkout(Repo, sandbox: false)
          send(parent, {:ready, self()})
          receive do: (:go -> AgentActivity.record_events(Scope.for_user(owner), claimed, params))
        end)
      end

    for %Task{pid: pid} <- racers, do: assert_receive({:ready, ^pid}, 10_000)
    for %Task{pid: pid} <- racers, do: send(pid, :go)

    assert racers |> Task.await_many(30_000) |> Enum.uniq() ==
             [{:ok, %{accepted: 1, directive: nil}}]

    stored = from(e in ActivityEvent, where: e.task_id == ^task.id)
    assert Repo.aggregate(stored, :count) == max
  end
end
