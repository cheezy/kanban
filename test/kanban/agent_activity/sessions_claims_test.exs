defmodule Kanban.AgentActivity.SessionsClaimsTest do
  @moduledoc """
  How live sessions between tasks end when their agent is working again or
  its token goes: a signal from an agent holding a live claim in Doing is
  ignored, a review that returns the task to Doing ends the claimer's rows,
  revoking or deleting a token ends its rows, and `next_silent_at/1` names
  when an open view must refresh.
  """
  # Not async: the PubSub refutes must not see another test's board.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.AgentActivity.AgentSession
  alias Kanban.AgentActivity.Sessions
  alias Kanban.ApiTokens
  alias Kanban.Repo
  alias Kanban.Tasks

  setup do
    owner = user_fixture()
    board = board_fixture(owner)
    doing = column_fixture(board, %{name: "Doing"})
    review = column_fixture(board, %{name: "Review"})
    token = token_fixture(owner, board)
    Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{board.id}")

    %{
      owner: owner,
      board: board,
      doing: doing,
      review: review,
      token: token,
      now: DateTime.utc_now()
    }
  end

  defp token_fixture(user, board) do
    {:ok, {token, _plain}} =
      ApiTokens.create_api_token(user, board, %{name: "t#{System.unique_integer([:positive])}"})

    token
  end

  defp key(n), do: :sha256 |> :crypto.hash("claim-key-#{n}") |> Base.encode16(case: :lower)

  defp signal(token, n, name, now \\ DateTime.utc_now()) do
    Sessions.record_signal(token, %{session_key: key(n), agent_name: name}, now: now)
  end

  defp claimed_task(column, agent_name, user, attrs \\ %{}) do
    expires = DateTime.utc_now() |> DateTime.add(3600, :second) |> DateTime.truncate(:second)

    task =
      column
      |> task_fixture()
      |> claim_task_fixture(agent_name, user, Map.merge(%{claim_expires_at: expires}, attrs))

    flush_task_events()
    task
  end

  # Creating a task broadcasts a task event on the agents topic; drop it so the
  # session refutes below see only session events.
  defp flush_task_events do
    receive do
      {:agent_event, %{kind: kind}} when kind != :session_started and kind != :session_ended ->
        flush_task_events()
    after
      0 -> :ok
    end
  end

  defp count_rows, do: Repo.aggregate(AgentSession, :count)

  describe "record_signal/3 while the agent holds a claim" do
    test "ignores a signal from the agent holding a live claim in Doing", ctx do
      claimed_task(ctx.doing, "Claude", ctx.owner)

      assert {:ok, :ignored, nil} = signal(ctx.token, 1, "Claude")
      assert count_rows() == 0
      refute_receive {:agent_event, _}
    end

    test "a late signal after the agent's own claim leaves no row", ctx do
      {:ok, :inserted, _} = signal(ctx.token, 1, "Claude")
      claimed_task(ctx.doing, "Claude", ctx.owner)
      {:ok, 1} = Sessions.end_for_token(ctx.token)

      assert {:ok, :ignored, nil} = signal(ctx.token, 1, "Claude")
      assert count_rows() == 0
    end

    test "records a signal while the agent's task waits in Review", ctx do
      claimed_task(ctx.review, "Claude", ctx.owner)
      assert {:ok, :inserted, _} = signal(ctx.token, 1, "Claude")
    end

    test "records a signal when the claim has expired", ctx do
      past = DateTime.utc_now() |> DateTime.add(-60, :second) |> DateTime.truncate(:second)
      claimed_task(ctx.doing, "Claude", ctx.owner, %{claim_expires_at: past})

      assert {:ok, :inserted, _} = signal(ctx.token, 1, "Claude")
    end

    test "records a signal from another agent name of the same token", ctx do
      claimed_task(ctx.doing, "Claude", ctx.owner)
      assert {:ok, :inserted, _} = signal(ctx.token, 1, "Codex")
    end

    test "records a signal when the claim belongs to another person", ctx do
      other = user_fixture()
      claimed_task(ctx.doing, "Claude", other)
      assert {:ok, :inserted, _} = signal(ctx.token, 1, "Claude")
    end

    test "records a signal that names no agent", ctx do
      claimed_task(ctx.doing, "Claude", ctx.owner)

      assert {:ok, :inserted, _} =
               Sessions.record_signal(ctx.token, %{session_key: key(1)})
    end
  end

  # A task runner claims as "Claude Opus 5.6 (stride:task-runner)" while its
  # session still signals as "Claude Opus 5.6": the wall shows both as one agent.
  describe "record_signal/3 while the agent holds a claim under another of its names (D555)" do
    @parent "Claude Opus 5.6"
    @runner "Claude Opus 5.6 (stride:task-runner)"

    test "ignores a signal under the parent name while its subagent holds the claim", ctx do
      claimed_task(ctx.doing, @runner, ctx.owner)

      assert {:ok, :ignored, nil} = signal(ctx.token, 1, @parent)
      assert count_rows() == 0
    end

    test "ignores a signal under the subagent name while its parent holds the claim", ctx do
      claimed_task(ctx.doing, @parent, ctx.owner)

      assert {:ok, :ignored, nil} = signal(ctx.token, 1, @runner)
      assert count_rows() == 0
    end

    test "ignores a signal under one subagent name while another subagent of the same parent holds the claim",
         ctx do
      claimed_task(ctx.doing, @runner, ctx.owner)

      assert {:ok, :ignored, nil} = signal(ctx.token, 1, @parent <> " (stride:task-explorer)")
      assert count_rows() == 0
    end

    test "ignores a signal when only one of several claims is the agent's", ctx do
      claimed_task(ctx.doing, "Codex", ctx.owner)
      claimed_task(ctx.doing, @runner, ctx.owner)
      claimed_task(ctx.doing, "Gemini", ctx.owner)

      assert {:ok, :ignored, nil} = signal(ctx.token, 1, @parent)
    end

    test "an ignored signal removes the row its session already has and broadcasts session_ended once",
         ctx do
      {:ok, :inserted, _} = signal(ctx.token, 1, @parent)
      assert_receive {:agent_event, %{kind: :session_started}}
      claimed_task(ctx.doing, @runner, ctx.owner)

      assert {:ok, :ignored, nil} = signal(ctx.token, 1, @parent)
      assert count_rows() == 0
      assert_receive {:agent_event, %{kind: :session_ended, agent_name: @parent}}

      assert {:ok, :ignored, nil} = signal(ctx.token, 1, @parent)
      refute_receive {:agent_event, _}
    end

    test "an ignored signal with no row writes, deletes and broadcasts nothing", ctx do
      {:ok, :inserted, kept} = signal(ctx.token, 2, "Codex")
      assert_receive {:agent_event, %{kind: :session_started}}
      claimed_task(ctx.doing, @runner, ctx.owner)

      assert {:ok, :ignored, nil} = signal(ctx.token, 1, @parent)
      assert [%AgentSession{id: id}] = Repo.all(AgentSession)
      assert id == kept.id
      refute_receive {:agent_event, _}
    end

    test "an ignored signal leaves the rows of other session keys and other tokens", ctx do
      other = token_fixture(ctx.owner, ctx.board)
      {:ok, :inserted, _} = signal(ctx.token, 1, @parent)
      {:ok, :inserted, other_key} = signal(ctx.token, 2, @parent)
      {:ok, :inserted, other_token} = signal(other, 1, @parent)
      claimed_task(ctx.doing, @runner, ctx.owner)

      assert {:ok, :ignored, nil} = signal(ctx.token, 1, @parent)

      ids = AgentSession |> Repo.all() |> Enum.map(& &1.id) |> Enum.sort()
      assert ids == Enum.sort([other_key.id, other_token.id])
    end

    test "records a signal when only the names share a prefix (Claude Opus 5 and Claude Opus 5.6)",
         ctx do
      claimed_task(ctx.doing, @runner, ctx.owner)
      assert {:ok, :inserted, _} = signal(ctx.token, 1, "Claude Opus 5")
    end

    test "records a signal when the claim name has empty parentheses, which is not a subagent name",
         ctx do
      claimed_task(ctx.doing, "Claude Opus 5.6 ()", ctx.owner)
      assert {:ok, :inserted, _} = signal(ctx.token, 1, @parent)
    end

    test "records a parent-name signal when the subagent claim has expired", ctx do
      past = DateTime.utc_now() |> DateTime.add(-60, :second) |> DateTime.truncate(:second)
      claimed_task(ctx.doing, @runner, ctx.owner, %{claim_expires_at: past})

      assert {:ok, :inserted, _} = signal(ctx.token, 1, @parent)
    end

    test "records a parent-name signal while the subagent task waits in Review", ctx do
      claimed_task(ctx.review, @runner, ctx.owner)
      assert {:ok, :inserted, _} = signal(ctx.token, 1, @parent)
    end

    test "records a parent-name signal when the subagent claim belongs to another person", ctx do
      claimed_task(ctx.doing, @runner, user_fixture())
      assert {:ok, :inserted, _} = signal(ctx.token, 1, @parent)
    end

    test "records a parent-name signal when the subagent claim is on another board", ctx do
      doing = ctx.owner |> board_fixture() |> column_fixture(%{name: "Doing"})
      claimed_task(doing, @runner, ctx.owner)

      assert {:ok, :inserted, _} = signal(ctx.token, 1, @parent)
    end
  end

  describe "end_for_claim/1" do
    test "end_for_claim/1 deletes rows under the parent name of a subagent claim", ctx do
      {:ok, :inserted, _} = signal(ctx.token, 1, "Claude")
      {:ok, :inserted, _} = signal(ctx.token, 2, "Claude (stride:task-explorer)")
      for _ <- 1..2, do: assert_receive({:agent_event, %{kind: :session_started}})

      task =
        ctx.review
        |> claimed_task("Claude (stride:task-runner)", ctx.owner)
        |> Repo.preload(:column)

      assert {:ok, 2} = Sessions.end_for_claim(task)
      assert count_rows() == 0
      assert_receive {:agent_event, %{kind: :session_ended, agent_name: "Claude"}}

      assert_receive {:agent_event,
                      %{kind: :session_ended, agent_name: "Claude (stride:task-explorer)"}}
    end

    test "end_for_claim/1 keeps the rows of an agent with another parent name", ctx do
      {:ok, :inserted, _} = signal(ctx.token, 1, "Claude Opus 5")
      {:ok, :inserted, _} = Sessions.record_signal(ctx.token, %{session_key: key(2)})

      task =
        ctx.review
        |> claimed_task("Claude Opus 5.6 (stride:task-runner)", ctx.owner)
        |> Repo.preload(:column)

      assert {:ok, 0} = Sessions.end_for_claim(task)
      assert count_rows() == 2
    end

    test "deletes the claimer's rows under its agent name, broadcasting each", ctx do
      {:ok, :inserted, _} = signal(ctx.token, 1, "Claude")
      {:ok, :inserted, kept} = signal(ctx.token, 2, "Codex")
      for _ <- 1..2, do: assert_receive({:agent_event, %{kind: :session_started}})

      task = ctx.review |> claimed_task("Claude", ctx.owner) |> Repo.preload(:column)

      assert {:ok, 1} = Sessions.end_for_claim(task)
      assert [%AgentSession{id: id}] = Repo.all(AgentSession)
      assert id == kept.id
      assert_receive {:agent_event, %{kind: :session_ended, agent_name: "Claude"}}
      refute_receive {:agent_event, _}
    end

    test "ends nothing for a task with no claiming agent", ctx do
      {:ok, :inserted, _} = signal(ctx.token, 1, "Claude")
      task = ctx.doing |> task_fixture() |> Repo.preload(:column)

      assert {:ok, 0} = Sessions.end_for_claim(task)
      assert count_rows() == 1
    end
  end

  describe "a review that returns the task to Doing" do
    test "ends the claimer's session, and its later signals are ignored", ctx do
      task = claimed_task(ctx.review, "Claude", ctx.owner)
      {:ok, :inserted, _} = signal(ctx.token, 1, "Claude")
      assert_receive {:agent_event, %{kind: :session_started}}

      task = task |> Ecto.Changeset.change(review_status: :changes_requested) |> Repo.update!()

      assert {:ok, _task} = Tasks.mark_reviewed(task, ctx.owner)
      assert count_rows() == 0
      assert_receive {:agent_event, %{kind: :session_ended, agent_name: "Claude"}}

      assert {:ok, :ignored, nil} = signal(ctx.token, 1, "Claude")
      assert count_rows() == 0
    end
  end

  describe "a move on the board that returns the task to Doing (D555)" do
    setup ctx do
      past = DateTime.utc_now(:second) |> DateTime.add(-60)
      name = "Claude (stride:task-runner)"
      task = claimed_task(ctx.review, name, ctx.owner, %{claim_expires_at: past})
      {:ok, :inserted, _} = signal(ctx.token, 1, "Claude")
      %{task: Repo.reload!(task)}
    end

    test "renews a claim that ran out in Review and ends the agent's session", ctx do
      before = DateTime.utc_now(:second)
      assert {:ok, _} = Tasks.move_task(ctx.task, ctx.doing, 0)

      expires = Repo.reload!(ctx.task).claim_expires_at
      assert DateTime.diff(expires, before) in 3600..3605
      assert count_rows() == 0
      assert_receive {:agent_event, %{kind: :session_ended, agent_name: "Claude"}}

      assert {:ok, :ignored, nil} = signal(ctx.token, 1, "Claude")
    end

    test "a bulk move does the same", ctx do
      scope = Kanban.Accounts.Scope.for_user(ctx.owner)

      assert {:ok, _} =
               Kanban.Tasks.BulkActions.move(scope, ctx.board, [ctx.task.id], ctx.doing.id)

      assert ctx.task
             |> Repo.reload!()
             |> Map.fetch!(:claim_expires_at)
             |> DateTime.after?(DateTime.utc_now())

      assert count_rows() == 0
      assert {:ok, :ignored, nil} = signal(ctx.token, 1, "Claude")
    end

    test "a move from Review to another column renews nothing and ends nothing", ctx do
      backlog = column_fixture(ctx.board, %{name: "Backlog"})
      assert {:ok, _} = Tasks.move_task(ctx.task, backlog, 0)

      refute Repo.reload!(ctx.task).returned_to_doing_at
      assert Repo.reload!(ctx.task).claim_expires_at == ctx.task.claim_expires_at
      assert count_rows() == 1
    end

    test "a task nobody claimed gets no claim", ctx do
      task = task_fixture(ctx.review)
      assert {:ok, _} = Tasks.move_task(task, ctx.doing, 0)

      assert %{claimed_at: nil, claim_expires_at: nil} = Repo.reload!(task)
      assert count_rows() == 1
    end

    test "a later move of a task read before its return ends nothing outside Doing", ctx do
      stale = ctx.task
      {:ok, _} = Tasks.move_task(stale, ctx.doing, 0)
      {:ok, _} = stale |> Repo.reload!() |> Tasks.move_task(ctx.review, 0)
      {:ok, :inserted, _} = signal(ctx.token, 1, "Claude")

      assert {:ok, _} = Tasks.move_task(stale, ctx.review, 0)
      assert count_rows() == 1
    end
  end

  describe "end_for_owner/1" do
    test "deletes every row of the person and no one else's", ctx do
      other_user = user_fixture()
      other_board = board_fixture(other_user)
      other = token_fixture(other_user, other_board)
      {:ok, :inserted, _} = signal(ctx.token, 1, "Claude")
      {:ok, :inserted, kept} = signal(other, 2, "Claude")
      assert_receive {:agent_event, %{kind: :session_started}}

      assert {:ok, 1} = Sessions.end_for_owner(ctx.owner.id)
      assert [%AgentSession{id: id}] = Repo.all(AgentSession)
      assert id == kept.id
      assert_receive {:agent_event, %{kind: :session_ended}}
    end
  end

  describe "token revocation and deletion" do
    test "revoke_api_token/1 ends the token's sessions with a broadcast", ctx do
      {:ok, :inserted, _} = signal(ctx.token, 1, "Claude")
      assert_receive {:agent_event, %{kind: :session_started}}

      {:ok, _} = ApiTokens.revoke_api_token(ctx.token)

      assert count_rows() == 0
      assert_receive {:agent_event, %{kind: :session_ended, agent_name: "Claude"}}
    end

    test "delete_api_token/1 ends the token's sessions with a broadcast", ctx do
      {:ok, :inserted, _} = signal(ctx.token, 1, "Claude")
      assert_receive {:agent_event, %{kind: :session_started}}

      {:ok, _} = ApiTokens.delete_api_token(ctx.token)

      assert count_rows() == 0
      assert_receive {:agent_event, %{kind: :session_ended}}
    end

    test "revoke_all_user_tokens/1 ends the person's sessions with a broadcast", ctx do
      {:ok, :inserted, _} = signal(ctx.token, 1, "Claude")
      assert_receive {:agent_event, %{kind: :session_started}}

      assert {1, nil} = ApiTokens.revoke_all_user_tokens(ctx.owner.id)

      assert count_rows() == 0
      assert_receive {:agent_event, %{kind: :session_ended}}
    end
  end

  describe "next_silent_at/1" do
    test "is nil with no agents or no between-tasks entries" do
      assert Sessions.next_silent_at([]) == nil
      assert Sessions.next_silent_at([%{between_tasks: []}, %{}]) == nil
    end

    test "is the earliest signal plus the Silent threshold and one second" do
      silent = Kanban.Agents.signal_thresholds().silent_minutes * 60
      early = ~U[2026-12-17 10:00:00.000000Z]
      late = ~U[2026-12-17 10:05:00.000000Z]

      agents = [
        %{between_tasks: [%{activity: nil, last_signal_at: late}]},
        %{between_tasks: [%{activity: nil, last_signal_at: late}, %{last_signal_at: early}]}
      ]

      assert Sessions.next_silent_at(agents) == DateTime.add(early, silent + 1, :second)
    end
  end

  describe "drop_silent/2" do
    test "keeps a session until the time next_silent_at/1 gives for it, and drops it then" do
      silent = Kanban.Agents.signal_thresholds().silent_minutes * 60
      at = ~U[2026-12-17 10:00:00.000000Z]
      session = %AgentSession{agent_name: "Codex", last_signal_at: at}
      gone_at = Sessions.next_silent_at([%{between_tasks: [%{last_signal_at: at}]}])

      for kept_at <- [at, DateTime.add(at, silent), DateTime.add(gone_at, -1, :microsecond)] do
        assert Sessions.drop_silent([session], kept_at) == [session]
      end

      assert Sessions.drop_silent([session], gone_at) == []
    end

    test "drops only the silent ones and keeps the order" do
      now = ~U[2026-12-17 10:00:00.000000Z]

      [new, old, older] =
        for minutes <- [0, 5, 600],
            do: %AgentSession{last_signal_at: DateTime.add(now, -minutes, :minute)}

      assert Sessions.drop_silent([old, older, new], now) == [old, new]
      assert Sessions.drop_silent([], now) == []
    end
  end
end
