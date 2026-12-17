defmodule Kanban.AgentActivity.SessionsRaceTest do
  @moduledoc """
  Races `Kanban.AgentActivity.Sessions.record_signal/3` on real, committing
  Postgres sessions:

    * many first signals of one new key leave one row, one `:inserted` and
      the rest `:updated`;
    * with one place left under the cap, several new keys at once leave
      exactly one more row, the rest refused as `:too_many_sessions`.

  The sandboxed tests cannot show this, since every process there shares one
  connection. `record_signal/3` locks the token's row for its write, which is
  what serialises the racers here.

  ## Running

  These tests carry `@moduletag :agent_session_race`, which
  `test/test_helper.exs` excludes, so the normal suite never runs them.
  Their rows commit, so they run only in a throwaway database whose name
  ends in `_race`, dropped before and after the run:

      dropdb --if-exists kanban_test_a_race
      MIX_TEST_PARTITION=_a_race MIX_ENV=test mix test --only agent_session_race test/kanban/agent_activity/sessions_race_test.exs
      dropdb kanban_test_a_race

  `setup_all` refuses any database whose name does not end in `_race`.
  """
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.AccountsFixtures
  alias Kanban.AgentActivity.AgentSession
  alias Kanban.AgentActivity.Sessions
  alias Kanban.ApiTokens
  alias Kanban.BoardsFixtures
  alias Kanban.Repo

  @moduletag :agent_session_race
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
          MIX_TEST_PARTITION=_a_race MIX_ENV=test mix test --only agent_session_race #{Path.relative_to_cwd(__ENV__.file)}
          dropdb kanban_test_a_race
      """
    end

    :ok
  end

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    user = AccountsFixtures.user_fixture()
    board = BoardsFixtures.board_fixture(user)
    {:ok, {token, _plain}} = ApiTokens.create_api_token(user, board, %{name: "race"})
    %{token: token}
  end

  defp key(n), do: :sha256 |> :crypto.hash("race-#{n}") |> Base.encode16(case: :lower)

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

  defp rows(token) do
    from(s in AgentSession, where: s.api_token_id == ^token.id)
    |> Repo.aggregate(:count)
  end

  test "many first signals of one new key leave one row", %{token: token} do
    results =
      race(
        for _ <- 1..@racers, do: fn -> Sessions.record_signal(token, %{session_key: key(1)}) end
      )

    kinds = results |> Enum.map(&elem(&1, 1)) |> Enum.frequencies()
    assert kinds == %{inserted: 1, updated: @racers - 1}
    assert rows(token) == 1
  end

  test "with one place left under the cap, new keys at once fill only that place",
       %{token: token} do
    cap = Sessions.max_live_sessions()

    for n <- 1..(cap - 1),
        do: {:ok, :inserted, _} = Sessions.record_signal(token, %{session_key: key(n)})

    results =
      race(
        for n <- cap..(cap + @racers - 1),
            do: fn -> Sessions.record_signal(token, %{session_key: key(n)}) end
      )

    assert Enum.count(results, &match?({:ok, :inserted, _}, &1)) == 1
    assert Enum.count(results, &(&1 == {:error, :too_many_sessions})) == @racers - 1
    assert rows(token) == cap
  end
end
