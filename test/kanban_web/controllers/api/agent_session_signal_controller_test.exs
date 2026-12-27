defmodule KanbanWeb.API.AgentSessionSignalControllerTest do
  # async: false - the rate-limit and plan tests switch global application env.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.AgentActivity.AgentSession
  alias Kanban.AgentActivity.Sessions
  alias Kanban.ApiTokens
  alias Kanban.Boards
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardUser
  alias Kanban.Repo

  @event [:kanban, :api, :agent_session_signal_recorded]

  setup %{conn: conn} do
    user = user_fixture()
    board = ai_optimized_board_fixture(user)
    {:ok, {token, plain}} = ApiTokens.create_api_token(user, board, %{"name" => "Agent token"})

    %{conn: authed(conn, plain), user: user, board: board, token: token}
  end

  defp authed(conn, plain) do
    conn
    |> put_req_header("accept", "application/json")
    |> put_req_header("authorization", "Bearer " <> plain)
  end

  defp token_conn(user, board) do
    {:ok, {_token, plain}} = ApiTokens.create_api_token(user, board, %{"name" => "Other"})
    authed(build_conn(), plain)
  end

  defp key(n), do: :sha256 |> :crypto.hash("session-#{n}") |> Base.encode16(case: :lower)

  defp signal(conn, body), do: post(conn, ~p"/api/agent_sessions/signal", body)

  defp sessions(token),
    do: from(s in AgentSession, where: s.api_token_id == ^token.id) |> Repo.all()

  defp all_sessions_count, do: Repo.aggregate(AgentSession, :count)

  defp restore_env_on_exit(key) do
    previous = Application.fetch_env(:kanban, key)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:kanban, key, value)
        :error -> Application.delete_env(:kanban, key)
      end
    end)
  end

  describe "POST /api/agent_sessions/signal" do
    test "returns 202 with directive null and records the session", ctx do
      body = %{
        "session_key" => key(1),
        "agent_name" => "Claude Opus",
        "activity" => "after_review",
        "client" => %{"plugin" => "stride", "version" => "1.95.0"}
      }

      conn = signal(ctx.conn, body)

      assert json_response(conn, 202) == %{"directive" => nil}

      assert [session] = sessions(ctx.token)
      assert session.session_key == key(1)
      assert session.board_id == ctx.board.id
      assert session.owner_id == ctx.user.id
      assert session.activity == "after_review"
      assert session.agent_name == "Claude Opus"
      assert session.client_plugin == "stride"
      assert session.client_version == "1.95.0"
    end

    test "never echoes the session_key, agent_name or any other request field", ctx do
      conn = signal(ctx.conn, %{"session_key" => key(1), "agent_name" => "Echo Me"})

      assert conn.resp_body == ~s({"directive":null})
      refute conn.resp_body =~ key(1)
    end

    test "resolves the agent name from the token's agent_model, as a claim does", ctx do
      {:ok, {token, plain}} =
        ApiTokens.create_api_token(ctx.user, ctx.board, %{
          "name" => "Modelled",
          "agent_model" => "claude-x"
        })

      build_conn()
      |> authed(plain)
      |> signal(%{"session_key" => key(1), "agent_name" => "Typed"})
      |> json_response(202)

      assert [%{agent_name: "ai_agent:claude-x"}] = sessions(token)
    end

    test "a repeated key updates its row rather than adding one", ctx do
      ctx.conn |> signal(%{"session_key" => key(1)}) |> json_response(202)

      ctx.conn
      |> signal(%{"session_key" => key(1), "activity" => "after_goal"})
      |> json_response(202)

      assert [%{activity: "after_goal"}] = sessions(ctx.token)
    end

    test "a body with extra keys such as claim_id or session_id is accepted and they are not stored",
         ctx do
      body = %{"session_key" => key(1), "claim_id" => 123, "session_id" => "raw-session-id"}

      assert json_response(signal(ctx.conn, body), 202) == %{"directive" => nil}

      assert [session] = sessions(ctx.token)
      refute session |> Map.from_struct() |> inspect() =~ "raw-session-id"
    end

    test "with a read-only token returns 403 and records nothing", ctx do
      reader = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, reader, :read_only, ctx.user)

      conn = reader |> token_conn(ctx.board) |> signal(%{"session_key" => key(1)})

      assert json_response(conn, 403)
      assert all_sessions_count() == 0
    end

    test "on a board made read-only for the token's user between two signals returns 403",
         ctx do
      member = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, member, :modify, ctx.user)
      member_conn = token_conn(member, ctx.board)

      member_conn |> signal(%{"session_key" => key(1)}) |> json_response(202)

      {1, _} =
        from(bu in BoardUser, where: bu.board_id == ^ctx.board.id and bu.user_id == ^member.id)
        |> Repo.update_all(set: [access: :read_only])

      assert json_response(signal(member_conn, %{"session_key" => key(2)}), 403)
      assert all_sessions_count() == 1
    end

    test "a read-only token with a bad body still gets 403, before validation", ctx do
      reader = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, reader, :read_only, ctx.user)

      conn = reader |> token_conn(ctx.board) |> signal(%{"session_key" => "nope"})

      assert json_response(conn, 403)
    end

    test "returns 422 invalid_signal for a missing or malformed session_key", ctx do
      for body <- [
            %{},
            %{"session_key" => 1 |> key() |> String.upcase()},
            %{"session_key" => "raw-session-id"}
          ] do
        assert %{"error" => "invalid_signal", "message" => _, "errors" => %{"session_key" => _}} =
                 ctx.conn |> signal(body) |> json_response(422)
      end

      assert all_sessions_count() == 0
    end

    test "returns 422 invalid_signal for an unknown activity or an over-long agent_name", ctx do
      body = %{
        "session_key" => key(1),
        "activity" => "after_doing",
        "agent_name" => String.duplicate("a", 256)
      }

      assert %{"error" => "invalid_signal", "errors" => errors} =
               ctx.conn |> signal(body) |> json_response(422)

      assert Map.keys(errors) |> Enum.sort() == ["activity", "agent_name"]
      assert all_sessions_count() == 0
    end

    test "returns 422 invalid_signal for a JSON array body", ctx do
      conn =
        ctx.conn
        |> put_req_header("content-type", "application/json")
        |> post(~p"/api/agent_sessions/signal", Jason.encode!([%{"session_key" => key(1)}]))

      assert %{"error" => "invalid_signal", "errors" => %{"body" => _}} = json_response(conn, 422)
    end

    test "never answers a claim code", ctx do
      # A claim_id is not part of a signal: with no key it is a bad body, with
      # one it is ignored.
      assert %{"error" => "invalid_signal"} =
               ctx.conn |> signal(%{"claim_id" => 1}) |> json_response(422)

      assert ctx.conn
             |> signal(%{"session_key" => key(1), "claim_id" => "x"})
             |> json_response(202) == %{"directive" => nil}
    end

    test "past the rate limit returns 429 rate_limited with Retry-After", ctx do
      restore_env_on_exit(Kanban.RateLimit)

      Application.put_env(:kanban, Kanban.RateLimit,
        enabled: true,
        agent_session: %{scale_ms: 60_000, id_limit: 2}
      )

      for n <- 1..2, do: ctx.conn |> signal(%{"session_key" => key(n)}) |> json_response(202)

      conn = signal(ctx.conn, %{"session_key" => key(3)})

      assert %{"error" => "rate_limited", "message" => message} = json_response(conn, 429)
      assert message =~ "session signals"
      assert [retry_after] = get_resp_header(conn, "retry-after")
      assert String.to_integer(retry_after) in 1..61
      assert length(sessions(ctx.token)) == 2

      # The limit is per token: another token of the same user is not limited.
      ctx.user
      |> token_conn(ctx.board)
      |> signal(%{"session_key" => key(3)})
      |> json_response(202)
    end

    test "does not share the activity report's rate-limit surface", ctx do
      restore_env_on_exit(Kanban.RateLimit)

      Application.put_env(:kanban, Kanban.RateLimit,
        enabled: true,
        agent_activity: %{scale_ms: 60_000, id_limit: 1}
      )

      for n <- 1..3, do: ctx.conn |> signal(%{"session_key" => key(n)}) |> json_response(202)
    end

    test "for a 21st live key returns 429 too_many_sessions", ctx do
      for n <- 1..20 do
        assert {:ok, :inserted, _} = Sessions.record_signal(ctx.token, %{"session_key" => key(n)})
      end

      conn = signal(ctx.conn, %{"session_key" => key(21)})

      assert %{"error" => "too_many_sessions", "message" => _} = json_response(conn, 429)
      assert get_resp_header(conn, "retry-after") == []
      assert length(sessions(ctx.token)) == 20

      # A live key already held still signals.
      ctx.conn |> signal(%{"session_key" => key(1)}) |> json_response(202)
    end

    test "two signals from one token in parallel are both accepted", ctx do
      statuses =
        [key(1), key(2), key(3), key(3)]
        |> Enum.map(fn key ->
          Elixir.Task.async(fn -> signal(ctx.conn, %{"session_key" => key}).status end)
        end)
        |> Enum.map(&Elixir.Task.await/1)

      assert statuses == [202, 202, 202, 202]
      assert length(sessions(ctx.token)) == 3
    end

    test "emits agent_session_signal_recorded with only activity in metadata", ctx do
      attach_telemetry([@event])

      ctx.conn
      |> signal(%{"session_key" => key(1), "agent_name" => "Claude", "activity" => "after_goal"})
      |> json_response(202)

      assert_receive {:telemetry_event, @event, %{count: 1}, metadata}
      assert metadata == %{activity: :after_goal}

      ctx.conn |> signal(%{"session_key" => key(2)}) |> json_response(202)
      assert_receive {:telemetry_event, @event, %{count: 1}, %{activity: :none}}

      ctx.conn |> signal(%{"session_key" => key(3), "activity" => "after_review"})
      assert_receive {:telemetry_event, @event, %{count: 1}, %{activity: :after_review}}
    end

    test "emits nothing for a refused signal", ctx do
      attach_telemetry([@event])

      ctx.conn |> signal(%{"session_key" => "bad"}) |> json_response(422)

      refute_receive {:telemetry_event, @event, _, _}
    end

    test "a signal from an agent holding a claim in Doing returns 202 and records nothing",
         ctx do
      attach_telemetry([@event])
      doing = ctx.board |> Kanban.Columns.list_columns() |> Enum.find(&(&1.name == "Doing"))
      expires = DateTime.utc_now() |> DateTime.add(3600, :second) |> DateTime.truncate(:second)

      doing
      |> Kanban.TasksFixtures.task_fixture()
      |> Kanban.TasksFixtures.claim_task_fixture("Claude", ctx.user, %{claim_expires_at: expires})

      assert ctx.conn
             |> signal(%{"session_key" => key(1), "agent_name" => "Claude"})
             |> json_response(202) == %{"directive" => nil}

      assert sessions(ctx.token) == []
      refute_receive {:telemetry_event, @event, _, _}
    end

    test "POST /api/agent_sessions/signal under the parent name after a claim under the subagent name answers 202 and leaves no session row",
         ctx do
      body = %{"session_key" => key(1), "agent_name" => "Claude Opus 5.6"}
      ctx.conn |> signal(body) |> json_response(202)
      assert [_session] = sessions(ctx.token)

      attach_telemetry([@event])
      doing = ctx.board |> Kanban.Columns.list_columns() |> Enum.find(&(&1.name == "Doing"))
      expires = DateTime.utc_now(:second) |> DateTime.add(3600)

      doing
      |> Kanban.TasksFixtures.task_fixture()
      |> Kanban.TasksFixtures.claim_task_fixture(
        "Claude Opus 5.6 (stride:task-runner)",
        ctx.user,
        %{claim_expires_at: expires}
      )

      assert ctx.conn |> signal(body) |> json_response(202) == %{"directive" => nil}
      assert sessions(ctx.token) == []
      refute_receive {:telemetry_event, @event, _, _}
    end

    test "on a free board with plans enforced returns 202", ctx do
      restore_env_on_exit(:plans_enforced)
      Application.put_env(:kanban, :plans_enforced, true)

      assert ctx.conn |> signal(%{"session_key" => key(1)}) |> json_response(202) ==
               %{"directive" => nil}
    end

    test "a workspace token returns 403 board_token_required and records nothing" do
      organization = organization_fixture()
      admin = user_fixture()
      organization_member_fixture(organization, admin, :org_admin)
      workspace = org_workspace_fixture(organization)
      board = ai_optimized_board_fixture(user_fixture())

      {1, _} =
        from(b in Board, where: b.id == ^board.id)
        |> Repo.update_all(set: [workspace_id: workspace.id])

      {:ok, {_, plain}} = ApiTokens.create_workspace_api_token(admin, workspace, %{name: "Fleet"})

      conn =
        build_conn()
        |> authed(plain)
        |> put_req_header("x-stride-board", Integer.to_string(board.id))
        |> signal(%{"session_key" => key(1)})

      assert %{"error" => "board_token_required", "message" => _} = json_response(conn, 403)
      assert all_sessions_count() == 0
    end

    test "other verbs on the path are not routed", ctx do
      for verb <- [:get, :put, :delete] do
        conn = dispatch(ctx.conn, KanbanWeb.Endpoint, verb, "/api/agent_sessions/signal", %{})
        assert conn.status == 404
      end
    end

    test "without a token returns 401", _ctx do
      conn =
        build_conn()
        |> put_req_header("accept", "application/json")
        |> signal(%{"session_key" => key(1)})

      assert json_response(conn, 401)
      assert all_sessions_count() == 0
    end
  end
end
