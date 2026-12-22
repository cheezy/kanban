defmodule Kanban.AgentFollowsRaceTest do
  @moduledoc """
  Races `Kanban.AgentFollows.follow/2` on real, committing Postgres sessions:

    * with one place left under the cap, follows of several agents at once
      leave exactly one more row;
    * follows of one agent at once all succeed and leave one row.

  The sandboxed tests cannot show this, since every process there shares one
  connection. `follow/2` locks the user's row for its write, which is what
  serialises the racers here.

  ## Running

  These tests carry `@moduletag :agent_follow_race`, which
  `test/test_helper.exs` excludes, so the normal suite never runs them.
  Their rows commit, so they run only in a throwaway database whose name
  ends in `_race`, dropped before and after the run:

      dropdb --if-exists kanban_test_a_race
      MIX_TEST_PARTITION=_a_race MIX_ENV=test mix test --only agent_follow_race test/kanban/agent_follows_race_test.exs
      dropdb kanban_test_a_race

  `setup_all` refuses any database whose name does not end in `_race`.
  """
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Accounts.Scope
  alias Kanban.AccountsFixtures
  alias Kanban.AgentActivity.Sessions
  alias Kanban.AgentFollows
  alias Kanban.AgentFollows.AgentFollow
  alias Kanban.AgentSessionsFixtures
  alias Kanban.BoardsFixtures
  alias Kanban.Repo

  @moduletag :agent_follow_race
  @moduletag timeout: 120_000

  # Few enough racers that each holds its own pooled connection at once.
  @racers 6

  setup_all do
    database = Repo.config()[:database]

    unless String.ends_with?(database, "_race") do
      raise """
      #{inspect(__MODULE__)} commits its rows, so it runs only in a throwaway \
      database whose name ends in _race, not #{database}:

          dropdb --if-exists kanban_test_a_race
          MIX_TEST_PARTITION=_a_race MIX_ENV=test mix test --only agent_follow_race #{Path.relative_to_cwd(__ENV__.file)}
          dropdb kanban_test_a_race
      """
    end

    :ok
  end

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    user = AccountsFixtures.user_fixture()
    board = BoardsFixtures.board_fixture(user)
    token = AgentSessionsFixtures.session_token_fixture(user, board)

    # An agent between tasks is one the user can see.
    for n <- 1..@racers do
      {:ok, _kind, _session} =
        Sessions.record_signal(token, %{
          agent_name: "Racer #{n}",
          session_key: AgentSessionsFixtures.session_key()
        })
    end

    %{user: user, scope: Scope.for_user(user)}
  end

  test "new follows at once cannot pass the cap", %{user: user, scope: scope} do
    now = DateTime.utc_now()

    rows =
      for n <- 1..(AgentFollows.max_follows() - 1) do
        %{user_id: user.id, agent_name: "Bot #{n}", owner_key: "none", inserted_at: now}
      end

    Repo.insert_all(AgentFollow, rows)

    results =
      race(
        for n <- 1..@racers do
          fn -> AgentFollows.follow(scope, {"Racer #{n}", to_string(user.id)}) end
        end
      )

    assert Enum.frequencies(results) == %{
             :ok => 1,
             {:error, :too_many_follows} => @racers - 1
           }

    query = from(f in AgentFollow, where: f.user_id == ^user.id)
    assert Repo.aggregate(query, :count) == AgentFollows.max_follows()
  end

  test "follows of one agent at once all succeed and leave one row", context do
    %{user: user, scope: scope} = context
    identity = {"Racer 1", to_string(user.id)}

    results = race(for _ <- 1..@racers, do: fn -> AgentFollows.follow(scope, identity) end)

    assert results == List.duplicate(:ok, @racers)
    assert AgentFollows.followers_of(identity) == [user.id]
  end

  defp race(funs) do
    tasks = Enum.map(funs, &start_racer(&1, self()))
    Enum.each(tasks, &await_ready/1)
    Enum.each(tasks, &send(&1.pid, :go))
    Enum.map(tasks, &Task.await(&1, 30_000))
  end

  # Each racer takes its own committing connection, says it is ready, and
  # waits for the shared go so every write starts at once.
  defp start_racer(fun, parent) do
    Task.async(fn ->
      Sandbox.checkout(Repo, sandbox: false)
      send(parent, {:ready, self()})
      receive do: (:go -> fun.())
    end)
  end

  defp await_ready(%Task{pid: racer}), do: assert_receive({:ready, ^racer}, 10_000)
end
