defmodule Kanban.AgentActivity.RetentionTest do
  # Not async: the PubSub refutes must not see another test's board.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures

  alias Kanban.AgentActivity.AgentSession
  alias Kanban.AgentActivity.Retention
  alias Kanban.AgentActivity.Sessions
  alias Kanban.ApiTokens

  setup do
    owner = user_fixture()
    board = board_fixture(owner)
    {:ok, {token, _plain}} = ApiTokens.create_api_token(owner, board, %{name: "retention"})
    Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{board.id}")
    %{token: token, board: board, now: DateTime.utc_now()}
  end

  defp key(n), do: :sha256 |> :crypto.hash("key-#{n}") |> Base.encode16(case: :lower)
  defp silent_seconds, do: Kanban.Agents.signal_thresholds().silent_minutes * 60

  defp seed(token, n, at) do
    {:ok, :inserted, session} =
      Sessions.record_signal(token, %{session_key: key(n), agent_name: "A#{n}"}, now: at)

    assert_receive {:agent_event, %{kind: :session_started}}
    session
  end

  defp run(now), do: perform_job(Retention, %{"now" => DateTime.to_iso8601(now)})

  test "deletes only session rows past the Silent threshold and broadcasts each", ctx do
    edge = DateTime.add(ctx.now, -silent_seconds(), :second)
    live = seed(ctx.token, 1, ctx.now)
    at_edge = seed(ctx.token, 2, edge)
    _stale = seed(ctx.token, 3, DateTime.add(edge, -1, :microsecond))

    assert :ok = run(ctx.now)

    assert AgentSession |> Repo.all() |> Enum.map(& &1.id) |> Enum.sort() ==
             Enum.sort([live.id, at_edge.id])

    board_id = ctx.board.id
    assert_receive {:agent_event, %{kind: :session_swept, board_id: ^board_id, agent_name: "A3"}}
    refute_receive {:agent_event, _}
  end

  test "with no stale rows deletes nothing and broadcasts nothing", ctx do
    seed(ctx.token, 1, ctx.now)

    assert :ok = run(ctx.now)
    assert Repo.aggregate(AgentSession, :count) == 1
    refute_receive {:agent_event, _}
  end

  test "runs without a now argument" do
    assert :ok = perform_job(Retention, %{})
  end

  describe "cron configuration" do
    test "Retention is registered in the Oban crontab" do
      plugins = :kanban |> Application.fetch_env!(Oban) |> Keyword.fetch!(:plugins)
      {Oban.Plugins.Cron, opts} = List.keyfind(plugins, Oban.Plugins.Cron, 0)

      assert {"*/5 * * * *", Retention} in Keyword.fetch!(opts, :crontab)
    end

    test "the worker runs on the maintenance queue" do
      assert Retention.__opts__()[:queue] == :maintenance
    end
  end
end
