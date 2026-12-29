defmodule Kanban.AgentActivity.SessionsTest do
  # Not async: the PubSub refutes must not see another test's board, and the
  # concurrency test shares the sandbox connection with spawned tasks.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures

  alias Kanban.AgentActivity.AgentSession
  alias Kanban.AgentActivity.Sessions
  alias Kanban.ApiTokens
  alias Kanban.Workspaces.Export.Serializer

  setup do
    owner = user_fixture()
    board = board_fixture(owner)
    token = token_fixture(owner, board)
    Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{board.id}")
    %{owner: owner, board: board, token: token, now: DateTime.utc_now()}
  end

  defp token_fixture(user, board) do
    {:ok, {token, _plain}} =
      ApiTokens.create_api_token(user, board, %{name: "t#{System.unique_integer([:positive])}"})

    token
  end

  defp key(n), do: :sha256 |> :crypto.hash("key-#{n}") |> Base.encode16(case: :lower)

  defp silent_seconds, do: Kanban.Agents.signal_thresholds().silent_minutes * 60

  defp signal(token, n, now, extra \\ %{}) do
    Sessions.record_signal(token, Map.put(extra, :session_key, key(n)), now: now)
  end

  defp count_rows, do: Repo.aggregate(AgentSession, :count)

  describe "record_signal/3" do
    test "inserts a row for a new session key and broadcasts it", ctx do
      assert {:ok, :inserted, session} =
               signal(ctx.token, 1, ctx.now, %{
                 agent_name: "Claude",
                 activity: "after_review",
                 client_plugin: "stride",
                 client_version: "1.95.0"
               })

      assert session.api_token_id == ctx.token.id
      assert session.board_id == ctx.board.id
      assert session.owner_id == ctx.owner.id
      assert session.session_key == key(1)
      assert session.agent_name == "Claude"
      assert session.activity == "after_review"
      assert session.last_signal_at == ctx.now

      board_id = ctx.board.id

      assert_receive {:agent_event,
                      %{
                        kind: :session_started,
                        board_id: ^board_id,
                        task_id: nil,
                        agent_name: "Claude"
                      }}
    end

    test "updates last_signal_at, activity and client for a repeated key without broadcasting",
         ctx do
      {:ok, :inserted, _} = signal(ctx.token, 1, ctx.now, %{activity: "after_review"})
      assert_receive {:agent_event, %{kind: :session_started}}

      later = DateTime.add(ctx.now, 60, :second)

      assert {:ok, :updated, session} =
               signal(ctx.token, 1, later, %{
                 activity: "after_goal",
                 client_plugin: "stride",
                 client_version: "2.0.0"
               })

      assert session.last_signal_at == later
      assert session.activity == "after_goal"
      assert session.client_version == "2.0.0"
      assert count_rows() == 1
      refute_receive {:agent_event, _}
    end

    test "a field left out of a repeated signal is stored as nil", ctx do
      {:ok, :inserted, _} = signal(ctx.token, 1, ctx.now, %{activity: "after_review"})
      assert {:ok, :updated, session} = signal(ctx.token, 1, ctx.now)
      assert session.activity == nil
    end

    test "refuses a 21st live key for one token as too_many_sessions", ctx do
      for n <- 1..20, do: assert({:ok, :inserted, _} = signal(ctx.token, n, ctx.now))

      assert {:error, :too_many_sessions} = signal(ctx.token, 21, ctx.now)
      assert count_rows() == 20
      refute Repo.get_by(AgentSession, session_key: key(21))

      # A repeated signal of a live key is still accepted at the cap.
      assert {:ok, :updated, _} = signal(ctx.token, 20, ctx.now)
    end

    test "admits a new key once a live one is past the Silent threshold", ctx do
      old = DateTime.add(ctx.now, -silent_seconds() - 1, :second)
      {:ok, :inserted, _} = signal(ctx.token, 1, old)
      for n <- 2..20, do: {:ok, :inserted, _} = signal(ctx.token, n, ctx.now)

      assert {:ok, :inserted, _} = signal(ctx.token, 21, ctx.now)
    end

    test "a signal exactly at the Silent threshold counts as live", ctx do
      at_threshold = DateTime.add(ctx.now, -silent_seconds(), :second)
      {:ok, :inserted, _} = signal(ctx.token, 1, at_threshold)

      # Its own repeat is an update, not a new session...
      assert {:ok, :updated, _} = signal(ctx.token, 1, ctx.now)

      # ...and a row one microsecond past the threshold is a new session again.
      stale = DateTime.add(ctx.now, -silent_seconds() * 1_000_000 - 1, :microsecond)
      {:ok, :inserted, _} = signal(ctx.token, 2, stale)
      assert {:ok, :inserted, _} = signal(ctx.token, 2, ctx.now)
    end

    test "one token never touches another token's row with the same key", ctx do
      other = token_fixture(ctx.owner, ctx.board)
      {:ok, :inserted, mine} = signal(ctx.token, 1, ctx.now)
      {:ok, :inserted, theirs} = signal(other, 1, ctx.now)

      assert mine.id != theirs.id
      assert count_rows() == 2
    end

    test "attribute keys cannot point a row at another token, board or owner", ctx do
      other_owner = user_fixture()
      other_board = board_fixture(other_owner)

      {:ok, :inserted, session} =
        Sessions.record_signal(
          ctx.token,
          %{
            "session_key" => key(1),
            "api_token_id" => -1,
            "board_id" => other_board.id,
            "owner_id" => other_owner.id
          },
          now: ctx.now
        )

      assert {session.api_token_id, session.board_id, session.owner_id} ==
               {ctx.token.id, ctx.board.id, ctx.owner.id}
    end

    test "stores agent_name sanitized", ctx do
      {:ok, :inserted, session} =
        signal(ctx.token, 1, ctx.now, %{agent_name: "Claude\u0000 Opus\n"})

      assert session.agent_name == "Claude Opus"
    end

    test "a missing agent name, or one of only invisible characters, is stored as none", ctx do
      {:ok, :inserted, missing} = signal(ctx.token, 1, ctx.now, %{agent_name: nil})
      {:ok, :inserted, hidden} = signal(ctx.token, 2, ctx.now, %{agent_name: "\u200B\u0000"})

      assert {missing.agent_name, hidden.agent_name} == {nil, nil}
    end

    test "an invalid key returns a changeset and writes nothing", ctx do
      assert {:error, %Ecto.Changeset{}} =
               Sessions.record_signal(ctx.token, %{session_key: "nope"}, now: ctx.now)

      assert count_rows() == 0
    end

    test "a token with no board is refused", ctx do
      assert {:error, :board_required} =
               Sessions.record_signal(%{ctx.token | board_id: nil}, %{session_key: key(1)})
    end

    # Concurrent signals are raced on real, committing connections in
    # Kanban.AgentActivity.SessionsRaceTest: here every process shares one
    # sandbox connection, so a race could never show.
  end

  describe "AgentSession.changeset/2" do
    setup ctx do
      %{
        base: %AgentSession{
          api_token_id: ctx.token.id,
          board_id: ctx.board.id,
          owner_id: ctx.owner.id
        }
      }
    end

    test "refuses a session_key that is not 64 lowercase hex characters", ctx do
      for bad <- ["abc", 1 |> key() |> String.upcase(), String.duplicate("g", 64), key(1) <> "0"] do
        changeset = AgentSession.changeset(ctx.base, %{session_key: bad, last_signal_at: ctx.now})
        assert %{session_key: [_]} = errors_on(changeset)
      end
    end

    test "accepts a nil agent_name and a nil activity", ctx do
      changeset =
        AgentSession.changeset(ctx.base, %{
          session_key: key(1),
          last_signal_at: ctx.now,
          agent_name: nil,
          activity: nil
        })

      assert changeset.valid?
    end

    test "refuses an unknown activity", ctx do
      changeset =
        AgentSession.changeset(ctx.base, %{
          session_key: key(1),
          last_signal_at: ctx.now,
          activity: "x"
        })

      assert %{activity: [_]} = errors_on(changeset)
    end
  end

  describe "list_live/2" do
    test "returns only rows within the Silent threshold on the given boards", ctx do
      other_owner = user_fixture()
      other_board = board_fixture(other_owner)
      other_token = token_fixture(other_owner, other_board)

      {:ok, :inserted, live} = signal(ctx.token, 1, ctx.now)
      edge = DateTime.add(ctx.now, -silent_seconds(), :second)
      {:ok, :inserted, at_edge} = signal(ctx.token, 2, edge)
      {:ok, :inserted, _stale} = signal(ctx.token, 3, DateTime.add(edge, -1, :microsecond))
      {:ok, :inserted, _elsewhere} = signal(other_token, 4, ctx.now)

      ids = [ctx.board.id] |> Sessions.list_live(now: ctx.now) |> Enum.map(& &1.id)
      assert ids == [live.id, at_edge.id]
    end

    test "returns an empty list for no boards" do
      assert Sessions.list_live([]) == []
    end

    test "leaves out a revoked token's rows", ctx do
      {:ok, :inserted, _} = signal(ctx.token, 1, ctx.now)
      {:ok, _} = ApiTokens.revoke_api_token(ctx.token)

      assert Sessions.list_live([ctx.board.id], now: ctx.now) == []
    end
  end

  describe "end_for_token/1" do
    test "deletes every row of the token, and no other token's, broadcasting each", ctx do
      other = token_fixture(ctx.owner, ctx.board)
      {:ok, :inserted, _} = signal(ctx.token, 1, ctx.now, %{agent_name: "A"})
      {:ok, :inserted, _} = signal(ctx.token, 2, DateTime.add(ctx.now, -7200, :second))
      {:ok, :inserted, kept} = signal(other, 3, ctx.now)
      for _ <- 1..3, do: assert_receive({:agent_event, %{kind: :session_started}})

      assert {:ok, 2} = Sessions.end_for_token(ctx.token)
      assert [%AgentSession{id: id}] = Repo.all(AgentSession)
      assert id == kept.id

      assert_receive {:agent_event, %{kind: :session_ended, agent_name: "A"}}
      assert_receive {:agent_event, %{kind: :session_ended}}
      refute_receive {:agent_event, _}
    end

    test "with no rows deletes nothing and broadcasts nothing", ctx do
      assert {:ok, 0} = Sessions.end_for_token(ctx.token.id)
      refute_receive {:agent_event, _}
    end
  end

  describe "cascades" do
    test "deleting the token removes its rows", ctx do
      {:ok, :inserted, _} = signal(ctx.token, 1, ctx.now)
      Repo.delete!(ctx.token)
      assert count_rows() == 0
    end

    test "deleting the board removes its rows", ctx do
      {:ok, :inserted, _} = signal(ctx.token, 1, ctx.now)
      Repo.delete!(ctx.board)
      assert count_rows() == 0
    end

    test "deleting the owner removes their rows", ctx do
      {:ok, :inserted, _} = signal(ctx.token, 1, ctx.now)
      Repo.delete!(ctx.owner)
      assert count_rows() == 0
    end
  end

  describe "exports" do
    test "agent_sessions is not an entity of any workspace export format" do
      for version <- Serializer.format_versions() do
        refute :agent_sessions in Serializer.entities(version)
      end
    end
  end
end
