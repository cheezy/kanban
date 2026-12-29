defmodule KanbanWeb.API.AgentActivityControllerTest do
  # async: false - the rate-limit and plan tests switch global application env.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures

  alias Kanban.ApiTokens
  alias Kanban.Boards
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Task

  setup %{conn: conn} do
    user = user_fixture()
    board = ai_optimized_board_fixture(user)

    {:ok, {_token, plain}} = ApiTokens.create_api_token(user, board, %{"name" => "Agent token"})

    ready = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))

    {:ok, task} =
      Tasks.create_task(ready, %{"title" => "Heartbeat me", "created_by_id" => user.id})

    conn = authed(conn, plain)
    claim_id = claim(conn, task)

    %{conn: conn, user: user, board: board, task: task, claim_id: claim_id, ready: ready}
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

  defp claim(conn, task) do
    conn
    |> post(~p"/api/tasks/claim", %{
      "identifier" => task.identifier,
      "before_doing_result" => %{"exit_code" => 0, "output" => "ok", "duration_ms" => 1}
    })
    |> json_response(200)
    |> Map.fetch!("claim_id")
  end

  defp heartbeat(claim_id, extra \\ %{}) do
    Map.merge(%{"claim_id" => claim_id, "events" => [%{"step" => "heartbeat"}]}, extra)
  end

  defp report(conn, task, body), do: post(conn, ~p"/api/tasks/#{task.id}/activity", body)

  defp seconds_from_now(seconds) do
    :second
    |> DateTime.utc_now()
    |> DateTime.add(seconds, :second)
  end

  defp set_claim(task, fields) do
    {1, _} = from(t in Task, where: t.id == ^task.id) |> Repo.update_all(set: fields)
  end

  defp restore_env_on_exit(key) do
    previous = Application.fetch_env(:kanban, key)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:kanban, key, value)
        :error -> Application.delete_env(:kanban, key)
      end
    end)
  end

  describe "POST /api/tasks/:id/activity" do
    test "returns 202 with directive null for the claim holder", ctx do
      before = DateTime.utc_now()

      body = ctx.conn |> report(ctx.task, heartbeat(ctx.claim_id)) |> json_response(202)

      assert body == %{"accepted" => 1, "directive" => nil}
      stored = Repo.get!(Task, ctx.task.id)
      assert DateTime.compare(stored.last_signal_at, before) != :lt
    end

    test "accepts the task's identifier and a different agent_name", ctx do
      params = heartbeat(ctx.claim_id, %{"agent_name" => "A subagent"})

      assert %{"accepted" => 1} =
               ctx.conn
               |> post(~p"/api/tasks/#{ctx.task.identifier}/activity", params)
               |> json_response(202)
    end

    test "from another token on the board returns 409 not_claim_holder", ctx do
      member = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, member, :modify, ctx.user)

      body =
        member
        |> token_conn(ctx.board)
        |> report(ctx.task, heartbeat(ctx.claim_id))
        |> json_response(409)

      assert body["error"] == "not_claim_holder"
      assert is_binary(body["message"])
    end

    test "with a missing claim_id or an earlier claim's id returns 409 not_claim_holder", ctx do
      assert %{"error" => "not_claim_holder"} =
               ctx.conn
               |> report(ctx.task, %{"events" => [%{"step" => "heartbeat"}]})
               |> json_response(409)

      ctx.conn |> post(~p"/api/tasks/#{ctx.task.id}/unclaim", %{}) |> json_response(200)
      _second = claim(ctx.conn, ctx.task)

      assert %{"error" => "not_claim_holder"} =
               ctx.conn |> report(ctx.task, heartbeat(ctx.claim_id)) |> json_response(409)
    end

    test "after unclaim returns 409 claim_released", ctx do
      ctx.conn |> post(~p"/api/tasks/#{ctx.task.id}/unclaim", %{}) |> json_response(200)

      assert %{"error" => "claim_released", "message" => _} =
               ctx.conn |> report(ctx.task, heartbeat(ctx.claim_id)) |> json_response(409)
    end

    test "after an owner release the old claim_id gets 409 claim_released", ctx do
      member = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, member, :modify, ctx.user)
      conn = token_conn(member, ctx.board)

      {:ok, task} =
        Tasks.create_task(ctx.ready, %{"title" => "Held", "created_by_id" => ctx.user.id})

      claim_id = claim(conn, task)

      owner_scope = Kanban.Accounts.Scope.for_user(ctx.user)
      assert {:ok, _} = Tasks.release_task_as_owner(owner_scope, task)

      assert %{"error" => "claim_released"} =
               conn |> report(task, heartbeat(claim_id)) |> json_response(409)
    end

    test "after expiry returns 409 claim_expired and changes nothing", ctx do
      expired = DateTime.utc_now() |> DateTime.add(-60, :second) |> DateTime.truncate(:second)
      set_claim(ctx.task, claim_expires_at: expired)
      before = Repo.get!(Task, ctx.task.id)

      assert %{"error" => "claim_expired", "message" => message} =
               ctx.conn |> report(ctx.task, heartbeat(ctx.claim_id)) |> json_response(409)

      assert is_binary(message)
      after_report = Repo.get!(Task, ctx.task.id)
      assert after_report.claim_expires_at == expired
      assert after_report.last_signal_at == before.last_signal_at
    end

    test "an accepted heartbeat extends the claim 60 minutes", ctx do
      set_claim(ctx.task, claim_expires_at: seconds_from_now(60))
      sent_at = DateTime.utc_now(:second)

      assert ctx.conn |> report(ctx.task, heartbeat(ctx.claim_id)) |> json_response(202)

      extended = Repo.get!(Task, ctx.task.id).claim_expires_at
      diff = DateTime.diff(extended, sent_at, :second)
      assert diff >= 60 * 60 and diff <= 60 * 60 + 5
    end

    test "a heartbeating task is not offered by GET /api/tasks/next after its first hour", ctx do
      # Both claims are 90 minutes old and both tasks are back in Ready, where
      # the next-task query looks; only the silent one's claim has expired.
      hour_and_a_half_ago = seconds_from_now(-90 * 60)

      # The heartbeat lands in the claim's last moments; without the extension
      # the claim would have expired by the time the second agent asks.
      set_claim(ctx.task,
        claimed_at: hour_and_a_half_ago,
        claim_expires_at: seconds_from_now(1)
      )

      assert ctx.conn |> report(ctx.task, heartbeat(ctx.claim_id)) |> json_response(202)
      Process.sleep(2_100)

      {:ok, silent} =
        Tasks.create_task(ctx.ready, %{"title" => "Silent", "created_by_id" => ctx.user.id})

      _silent_claim = claim(ctx.conn, silent)

      set_claim(silent,
        claimed_at: hour_and_a_half_ago,
        claim_expires_at: seconds_from_now(-30)
      )

      for task <- [ctx.task, silent] do
        {1, _} =
          from(t in Task, where: t.id == ^task.id)
          |> Repo.update_all(set: [column_id: ctx.ready.id])
      end

      assert %{"data" => %{"identifier" => offered}} =
               ctx.conn |> get(~p"/api/tasks/next") |> json_response(200)

      assert offered == silent.identifier

      refused =
        post(ctx.conn, ~p"/api/tasks/claim", %{
          "identifier" => ctx.task.identifier,
          "before_doing_result" => %{"exit_code" => 0, "output" => "ok", "duration_ms" => 1}
        })

      assert refused.status != 200
      assert Repo.get!(Task, ctx.task.id).column_id == ctx.ready.id
    end

    test "with a read-only token returns 403", ctx do
      reader = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, reader, :read_only, ctx.user)

      conn = reader |> token_conn(ctx.board) |> report(ctx.task, heartbeat(ctx.claim_id))

      assert json_response(conn, 403)
    end

    test "after the holder's board access is removed returns 403", ctx do
      member = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, member, :modify, ctx.user)
      member_conn = token_conn(member, ctx.board)

      {:ok, other_task} =
        Tasks.create_task(ctx.ready, %{"title" => "Member task", "created_by_id" => member.id})

      member_claim = claim(member_conn, other_task)

      {1, _} =
        from(bu in BoardUser, where: bu.board_id == ^ctx.board.id and bu.user_id == ^member.id)
        |> Repo.delete_all()

      assert json_response(report(member_conn, other_task, heartbeat(member_claim)), 403)
      assert Repo.get!(Task, other_task.id).last_signal_at != nil
    end

    test "for a task the token cannot see returns 404", ctx do
      other_user = user_fixture()
      other_board = ai_optimized_board_fixture(other_user)
      ready = other_board |> Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))

      {:ok, hidden} =
        Tasks.create_task(ready, %{"title" => "Hidden", "created_by_id" => other_user.id})

      assert %{"error" => "Task not found"} =
               ctx.conn |> report(hidden, heartbeat(ctx.claim_id)) |> json_response(404)

      assert %{"error" => "Task not found"} =
               ctx.conn
               |> post(~p"/api/tasks/999999999/activity", heartbeat(ctx.claim_id))
               |> json_response(404)
    end

    test "on a free board with plans enforced returns 202", ctx do
      restore_env_on_exit(:plans_enforced)
      Application.put_env(:kanban, :plans_enforced, true)

      assert %{"accepted" => 1} =
               ctx.conn |> report(ctx.task, heartbeat(ctx.claim_id)) |> json_response(202)
    end

    test "returns 422 invalid_event with per-field errors", ctx do
      params =
        heartbeat(Integer.to_string(ctx.claim_id), %{
          "events" => [%{"step" => "after_doing", "state" => "started", "attempt" => 0}],
          "client" => %{"plugin" => String.duplicate("p", 41)}
        })

      body = ctx.conn |> report(ctx.task, params) |> json_response(422)

      assert body["error"] == "invalid_event"
      assert is_binary(body["message"])

      assert body["errors"] == %{
               "claim_id" => ["must be an integer"],
               "events.0.attempt" => ["must be an integer from 1 to 2147483647"],
               "client.plugin" => ["must be a string of at most 40 characters"]
             }

      for events <- [[], List.duplicate(%{"step" => "heartbeat"}, 21)] do
        assert %{"errors" => %{"events" => _}} =
                 ctx.conn
                 |> report(ctx.task, heartbeat(ctx.claim_id, %{"events" => events}))
                 |> json_response(422)
      end
    end

    test "ignores unknown fields", ctx do
      params =
        heartbeat(ctx.claim_id, %{
          "foo" => "bar",
          "events" => [%{"step" => "heartbeat", "x" => 1}]
        })

      assert %{"accepted" => 1} = ctx.conn |> report(ctx.task, params) |> json_response(202)
    end

    test "leaves updated_at unchanged", ctx do
      # An old updated_at, so a write that bumps it within this second still fails.
      {1, _} =
        from(t in Task, where: t.id == ^ctx.task.id)
        |> Repo.update_all(set: [updated_at: ~N[2020-01-01 00:00:00]])

      before = Repo.get!(Task, ctx.task.id)

      ctx.conn |> report(ctx.task, heartbeat(ctx.claim_id)) |> json_response(202)

      assert Repo.get!(Task, ctx.task.id).updated_at == before.updated_at
    end

    test "two heartbeats racing for one task both succeed and leave one last_signal_at", ctx do
      before = DateTime.utc_now()

      statuses =
        1..2
        |> Enum.map(fn _ ->
          Elixir.Task.async(fn -> report(ctx.conn, ctx.task, heartbeat(ctx.claim_id)).status end)
        end)
        |> Enum.map(&Elixir.Task.await/1)

      assert statuses == [202, 202]
      stored = Repo.get!(Task, ctx.task.id)
      assert DateTime.compare(stored.last_signal_at, before) != :lt
    end

    test "over the rate limit returns 429 rate_limited with Retry-After", ctx do
      restore_env_on_exit(Kanban.RateLimit)

      Application.put_env(:kanban, Kanban.RateLimit,
        enabled: true,
        agent_activity: %{scale_ms: 60_000, id_limit: 2}
      )

      for _ <- 1..2 do
        ctx.conn |> report(ctx.task, heartbeat(ctx.claim_id)) |> json_response(202)
      end

      conn = report(ctx.conn, ctx.task, heartbeat(ctx.claim_id))

      assert %{"error" => "rate_limited", "message" => _} = json_response(conn, 429)
      assert [retry_after] = get_resp_header(conn, "retry-after")
      assert String.to_integer(retry_after) in 1..61

      # The limit is per token: another token of the same user is not limited.
      assert %{"accepted" => 1} =
               ctx.user
               |> token_conn(ctx.board)
               |> report(ctx.task, heartbeat(ctx.claim_id))
               |> json_response(202)
    end

    test "without a token returns 401", ctx do
      conn =
        build_conn()
        |> put_req_header("accept", "application/json")
        |> report(ctx.task, heartbeat(ctx.claim_id))

      assert json_response(conn, 401)
    end

    test "other verbs on the activity path are not routed", ctx do
      for verb <- [:get, :put, :delete] do
        conn = dispatch(ctx.conn, @endpoint, verb, "/api/tasks/#{ctx.task.id}/activity", nil)
        assert conn.status == 404, "#{verb} answered #{conn.status}"
      end
    end
  end

  describe "POST /api/tasks/:id/activity with step events" do
    alias Kanban.AgentActivity.ActivityEvent

    # Live rows only: the claim's before_doing_result is stored as a
    # result_payload outcome (W3277).
    defp stored(task),
      do:
        ActivityEvent
        |> where([e], e.task_id == ^task.id and e.source == "live")
        |> Repo.all()

    test "POST /api/tasks/:id/activity with step events returns 202 and stores them", ctx do
      params =
        heartbeat(ctx.claim_id, %{
          "agent_name" => "Claude",
          "events" => [
            %{"step" => "explorer", "state" => "started"},
            %{"step" => "explorer", "state" => "finished", "duration_ms" => 1200}
          ]
        })

      assert %{"accepted" => 2, "directive" => nil} =
               ctx.conn |> report(ctx.task, params) |> json_response(202)

      rows = stored(ctx.task)
      assert length(rows) == 2
      assert Enum.all?(rows, &(&1.source == "live" and &1.board_id == ctx.board.id))
      assert Enum.map(rows, & &1.state) |> Enum.sort() == ["finished", "started"]
    end

    test "POST /api/tasks/:id/activity with a null character in the agent name answers 202 and stores the clean name",
         ctx do
      params =
        heartbeat(ctx.claim_id, %{
          "agent_name" => "Cl\u0000aude\u202E",
          "events" => [%{"step" => "explorer", "state" => "started"}]
        })

      assert %{"accepted" => 1} = ctx.conn |> report(ctx.task, params) |> json_response(202)
      assert [%{agent_name: "Claude"}] = stored(ctx.task)
    end

    test "POST /api/tasks/:id/activity with a null character in the plugin name returns 422 and stores nothing",
         ctx do
      params =
        heartbeat(ctx.claim_id, %{
          "client" => %{"plugin" => "str\u0000ide"},
          "events" => [%{"step" => "explorer", "state" => "started"}]
        })

      body = ctx.conn |> report(ctx.task, params) |> json_response(422)

      assert body["errors"] == %{
               "client.plugin" => ["contains characters that are not allowed"]
             }

      assert stored(ctx.task) == []
    end

    test "reports past the limit answer 202 and keep the claim alive", ctx do
      now = DateTime.utc_now()

      row = %{
        task_id: ctx.task.id,
        board_id: ctx.board.id,
        step: "explorer",
        state: "started",
        source: "live",
        occurred_at: now,
        inserted_at: now
      }

      # The claim's own before_doing outcome takes one of the places.
      Repo.insert_all(ActivityEvent, List.duplicate(row, 1_999))
      soon = seconds_from_now(60)

      for event <- [%{"step" => "planner", "state" => "started"}, %{"step" => "heartbeat"}] do
        set_claim(ctx.task, claim_expires_at: soon)

        assert ctx.conn
               |> report(ctx.task, heartbeat(ctx.claim_id, %{"events" => [event]}))
               |> json_response(202) == %{"accepted" => 1, "directive" => nil}

        assert DateTime.diff(Repo.get!(Task, ctx.task.id).claim_expires_at, soon) > 50 * 60
      end

      assert length(stored(ctx.task)) == 1_999
    end

    test "POST /api/tasks/:id/activity with a hook field on a non-hook step returns 422 invalid_event",
         ctx do
      for {extra, field} <- [
            {%{"step" => "explorer", "state" => "failed", "attempt" => 1}, "events.0.attempt"},
            {%{"step" => "explorer", "state" => "failed", "failed_command" => "mix test"},
             "events.0.failed_command"},
            {%{"step" => "after_doing", "state" => "finished", "failed_command" => "mix test"},
             "events.0.failed_command"},
            {%{"step" => "after_doing", "state" => "started", "reason_code" => "timed_out"},
             "events.0.reason_code"}
          ] do
        body =
          ctx.conn
          |> report(ctx.task, heartbeat(ctx.claim_id, %{"events" => [extra]}))
          |> json_response(422)

        assert body["error"] == "invalid_event"
        assert Map.keys(body["errors"]) == [field]
        refute inspect(body) =~ "mix test"
      end

      assert stored(ctx.task) == []
    end

    test "POST /api/tasks/:id/activity with a failed after_doing returns 202 and stores the redacted command",
         ctx do
      token = "stride_" <> "dev_" <> String.duplicate("Zq7", 12)

      event = %{
        "step" => "after_doing",
        "state" => "failed",
        "attempt" => 1,
        "duration_ms" => 3100,
        "failed_command" => "STRIDE_API_TOKEN=#{token} mix test"
      }

      conn = report(ctx.conn, ctx.task, heartbeat(ctx.claim_id, %{"events" => [event]}))
      assert %{"accepted" => 1, "directive" => nil} = body = json_response(conn, 202)
      refute inspect(body) =~ token

      assert [row] = stored(ctx.task)
      assert %{source: "live", attempt: 1, duration_ms: 3100, state: "failed"} = row
      assert row.failed_command =~ "[redacted: "
      refute row.failed_command =~ token
    end

    test "POST /api/tasks/:id/activity with failed_command over 200 characters returns 422 invalid_event",
         ctx do
      event = %{
        "step" => "after_doing",
        "state" => "failed",
        "failed_command" => String.duplicate("m", 201)
      }

      body =
        ctx.conn
        |> report(ctx.task, heartbeat(ctx.claim_id, %{"events" => [event]}))
        |> json_response(422)

      assert body == %{
               "error" => "invalid_event",
               "message" => body["message"],
               "errors" => %{
                 "events.0.failed_command" => ["must be a string of at most 200 characters"]
               }
             }

      at_limit = %{event | "failed_command" => String.duplicate("m", 200)}

      assert %{"accepted" => 1} =
               ctx.conn
               |> report(ctx.task, heartbeat(ctx.claim_id, %{"events" => [at_limit]}))
               |> json_response(202)

      assert [%{failed_command: stored_command}] = stored(ctx.task)
      assert String.length(stored_command) == 200
    end

    test "Two reports for attempts 1 and 2 of after_doing posted at once both store", ctx do
      statuses =
        1..2
        |> Enum.map(fn attempt ->
          event = %{
            "step" => "after_doing",
            "state" => "failed",
            "attempt" => attempt,
            "failed_command" => "mix test"
          }

          Elixir.Task.async(fn ->
            report(ctx.conn, ctx.task, heartbeat(ctx.claim_id, %{"events" => [event]})).status
          end)
        end)
        |> Enum.map(&Elixir.Task.await/1)

      assert statuses == [202, 202]
      assert ctx.task |> stored() |> Enum.map(& &1.attempt) |> Enum.sort() == [1, 2]
    end

    test "a hook outcome on a deleted task returns 404", ctx do
      event = %{"step" => "after_doing", "state" => "started", "attempt" => 1}
      from(t in Task, where: t.id == ^ctx.task.id) |> Repo.delete_all()

      conn = report(ctx.conn, ctx.task, heartbeat(ctx.claim_id, %{"events" => [event]}))
      assert json_response(conn, 404)
    end

    test "a refused report stores no step event", ctx do
      params = %{
        "claim_id" => ctx.claim_id + 1,
        "events" => [%{"step" => "claim", "state" => "finished"}]
      }

      assert %{"error" => "not_claim_holder"} =
               ctx.conn |> report(ctx.task, params) |> json_response(409)

      assert stored(ctx.task) == []
    end
  end

  describe "POST /api/tasks/:id/activity with a user_wait" do
    defp wait(claim_id, state, extra \\ %{}) do
      event = Map.merge(%{"step" => "user_wait", "state" => state}, extra)
      heartbeat(claim_id, %{"events" => [event]})
    end

    defp wait_kind(task), do: Repo.get!(Task, task.id).user_wait_kind

    test "stores the kind of a start and clears it at the end", ctx do
      start =
        wait(ctx.claim_id, "started", %{"kind" => "permission", "prompt" => "rm -rf secret"})

      assert ctx.conn |> report(ctx.task, start) |> json_response(202) ==
               %{"accepted" => 1, "directive" => nil}

      assert wait_kind(ctx.task) == :permission
      refute inspect(Repo.get!(Task, ctx.task.id), limit: :infinity) =~ "rm -rf secret"

      assert ctx.conn |> report(ctx.task, wait(ctx.claim_id, "finished")) |> json_response(202)
      assert wait_kind(ctx.task) == nil
    end

    test "the claim's end in the response matches the stored one", ctx do
      claim_end = fn ->
        body = ctx.conn |> get(~p"/api/tasks/#{ctx.task.id}") |> json_response(200)
        {:ok, told, 0} = DateTime.from_iso8601(body["data"]["claim_expires_at"])
        task = Repo.get!(Task, ctx.task.id)
        assert told == task.claim_expires_at
        {told, task}
      end

      start = wait(ctx.claim_id, "started", %{"kind" => "question"})
      assert ctx.conn |> report(ctx.task, start) |> json_response(202)
      {told, task} = claim_end.()
      started_at = DateTime.truncate(task.user_wait_started_at, :second)
      assert DateTime.diff(told, started_at) == 4 * 60 * 60

      assert ctx.conn |> report(ctx.task, wait(ctx.claim_id, "finished")) |> json_response(202)
      {told, task} = claim_end.()
      assert DateTime.diff(told, DateTime.truncate(task.last_signal_at, :second)) == 60 * 60
    end

    test "with an unknown kind returns 422 invalid_event and stores nothing", ctx do
      body = wait(ctx.claim_id, "started", %{"kind" => "coffee"})

      assert %{
               "error" => "invalid_event",
               "errors" => %{"events.0.kind" => ["must be one of permission, question"]}
             } = ctx.conn |> report(ctx.task, body) |> json_response(422)

      assert wait_kind(ctx.task) == nil
    end

    test "from another claim, or after the claim ran out, returns 409", ctx do
      start = %{"kind" => "question"}

      assert %{"error" => "not_claim_holder"} =
               ctx.conn
               |> report(ctx.task, wait(ctx.claim_id + 1, "started", start))
               |> json_response(409)

      set_claim(ctx.task, claim_expires_at: seconds_from_now(-60))

      assert %{"error" => "claim_expired"} =
               ctx.conn
               |> report(ctx.task, wait(ctx.claim_id, "started", start))
               |> json_response(409)

      assert wait_kind(ctx.task) == nil
    end
  end

  describe "an error while a report is stored (D597)" do
    # The step column is renamed, so every insert raises after the params
    # were read; the sandbox rolls the rename back.
    defp refuse_activity_rows do
      Repo.query!("ALTER TABLE agent_activity_events RENAME COLUMN step TO d597_renamed")
    end

    test "a crash while storing an activity report leaves no command, reason or key in the recorded context",
         %{conn: conn, task: task, claim_id: claim_id} do
      refuse_activity_rows()

      body = %{
        "claim_id" => claim_id,
        "session_key" => "d597-probe-session",
        "events" => [
          %{
            "step" => "after_doing",
            "state" => "failed",
            "attempt" => 1,
            "failed_command" => "d597-probe-command",
            "reason" => "d597-probe-reason"
          }
        ]
      }

      assert_raise Postgrex.Error, fn -> report(conn, task, body) end

      assert [occurrence] = Repo.all(ErrorTracker.Occurrence)
      assert occurrence.context["request.path"] == "/api/tasks/#{task.id}/activity"
      assert occurrence.context["request.method"] == "POST"
      assert occurrence.context["request.params"] == "[REDACTED]"
      refute inspect(occurrence, limit: :infinity, printable_limit: :infinity) =~ "d597-probe"
    end
  end
end
