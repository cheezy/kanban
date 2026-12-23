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

  describe "end_for_claim/1" do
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
