defmodule Kanban.Tasks.ClaimReleaseTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Columns
  alias Kanban.Tasks.ClaimRelease
  alias Kanban.Tasks.Task
  alias Kanban.Telemetry.AfterCommit

  setup do
    owner = user_fixture()
    agent = user_fixture()
    board = ai_optimized_board_fixture(owner)
    %{owner: owner, agent: agent, board: board}
  end

  defp column(board, name), do: board |> Columns.list_columns() |> Enum.find(&(&1.name == name))

  # A task in `column_name` held by `user` through a claim, set directly.
  defp claimed_task(board, user, column_name \\ "Doing", extra \\ []) do
    task = task_fixture(column(board, column_name))
    now = DateTime.utc_now(:second)

    fields =
      [
        status: :in_progress,
        claimed_at: now,
        claim_expires_at: DateTime.add(now, 3600),
        assigned_to_id: user.id
      ] ++ extra

    task |> Ecto.Changeset.change(fields) |> Repo.update!()
  end

  test "returns a claimed task to the end of Ready, open, unclaimed and unassigned", ctx do
    ready = column(ctx.board, "Ready")
    waiting = task_fixture(ready)
    task = claimed_task(ctx.board, ctx.agent)

    assert [%Task{id: id}] = ClaimRelease.release(ctx.agent.id, [ctx.board.id])
    assert id == task.id

    released = Repo.get!(Task, task.id)
    assert released.status == :open
    assert released.column_id == ready.id
    assert released.position > Repo.get!(Task, waiting.id).position
    assert is_nil(released.claimed_at)
    assert is_nil(released.claim_expires_at)
    assert is_nil(released.assigned_to_id)
  end

  test "releases tasks on several boards, each to its own board's Ready column", ctx do
    later = ai_optimized_board_fixture(ctx.owner)
    boards = [later, ctx.board, later]
    ids = for board <- boards, do: claimed_task(board, ctx.agent).id

    released = ClaimRelease.release(ctx.agent.id, :all)
    assert Enum.map(released, & &1.id) == ids
    assert Enum.map(released, & &1.column_id) == Enum.map(boards, &column(&1, "Ready").id)
  end

  test "records each release's move to Ready in the task history", ctx do
    task = claimed_task(ctx.board, ctx.agent)
    assert move_rows(task) == []

    assert [%Task{}] = ClaimRelease.release(ctx.agent.id, [ctx.board.id])
    assert move_rows(task) == [{"Doing", "Ready"}]
  end

  test "leaves tasks that are not the user's live claims alone", ctx do
    other = user_fixture()
    theirs = claimed_task(ctx.board, other)

    completed =
      claimed_task(ctx.board, ctx.agent, "Review", completed_at: DateTime.utc_now(:second))

    archived = claimed_task(ctx.board, ctx.agent, "Doing", archived_at: DateTime.utc_now(:second))

    assigned_only =
      ctx.board
      |> column("Backlog")
      |> task_fixture()
      |> Ecto.Changeset.change(assigned_to_id: ctx.agent.id)
      |> Repo.update!()

    assert ClaimRelease.release(ctx.agent.id, :all) == []

    for task <- [theirs, completed, archived, assigned_only] do
      assert Repo.get!(Task, task.id) == task
    end
  end

  test "only releases claims on the boards named, by id list or by query", ctx do
    elsewhere = ai_optimized_board_fixture(ctx.owner)
    here = claimed_task(ctx.board, ctx.agent)
    there = claimed_task(elsewhere, ctx.agent)

    assert ClaimRelease.release(ctx.agent.id, []) == []
    assert [%Task{id: id}] = ClaimRelease.release(ctx.agent.id, [elsewhere.id])
    assert id == there.id
    assert Repo.get!(Task, here.id).status == :in_progress

    query = from(b in Kanban.Boards.Board, where: b.id == ^ctx.board.id, select: b.id)
    here_id = here.id
    assert [%Task{id: ^here_id}] = ClaimRelease.release(ctx.agent.id, query)
  end

  test "returns a claimed task to a Ready column named in another case or padded", ctx do
    ready =
      ctx.board |> column("Ready") |> Ecto.Changeset.change(name: " READY ") |> Repo.update!()

    task = claimed_task(ctx.board, ctx.agent)

    assert [%Task{id: id}] = ClaimRelease.release(ctx.agent.id, [ctx.board.id])
    assert id == task.id
    assert Repo.get!(Task, task.id).column_id == ready.id
  end

  test "leaves a claimed task on a board without a Ready column where it is", ctx do
    board = board_fixture(ctx.owner)
    doing = column_fixture(board, %{name: "Doing"})

    task =
      doing
      |> task_fixture()
      |> Ecto.Changeset.change(
        status: :in_progress,
        claimed_at: DateTime.utc_now(:second),
        assigned_to_id: ctx.agent.id
      )
      |> Repo.update!()

    assert ClaimRelease.release(ctx.agent.id, :all) == []
    assert Repo.get!(Task, task.id).column_id == doing.id
    assert move_rows(task) == []
  end

  describe "the parent goal (D532)" do
    # Two children of one goal in Doing, the goal with them, both held by `user`.
    defp goal_in_doing(board, user) do
      doing = column(board, "Doing")
      goal = task_fixture(doing, %{type: :goal})
      children = for _ <- 1..2, do: claimed_task(board, user, "Doing", parent_id: goal.id)
      {goal, children}
    end

    test "goes back to Ready once all its tasks are released, after the commit", ctx do
      {goal, _children} = goal_in_doing(ctx.board, ctx.agent)
      doing_id = column(ctx.board, "Doing").id

      assert {:ok, [_, _]} =
               AfterCommit.after_commit(fn ->
                 Repo.transaction(fn ->
                   released = ClaimRelease.release(ctx.agent.id, [ctx.board.id])
                   assert Repo.reload!(goal).column_id == doing_id
                   released
                 end)
               end)

      assert Repo.reload!(goal).column_id == column(ctx.board, "Ready").id
    end

    test "stays in Doing with a task another member holds", ctx do
      {goal, [_mine, theirs]} = goal_in_doing(ctx.board, ctx.agent)
      theirs |> Ecto.Changeset.change(assigned_to_id: ctx.owner.id) |> Repo.update!()

      assert [_released] = ClaimRelease.release(ctx.agent.id, [ctx.board.id])
      assert Repo.reload!(goal).column_id == column(ctx.board, "Doing").id
    end
  end

  describe "the claiming agent (W3168)" do
    test "ClaimRelease.move_to_ready clears both fields", ctx do
      task =
        claimed_task(ctx.board, ctx.agent, "Doing",
          claimed_by_agent: "Agent A",
          last_signal_at: DateTime.utc_now()
        )

      assert [%Task{claimed_by_agent: nil, last_signal_at: nil}] =
               ClaimRelease.release(ctx.agent.id, [ctx.board.id])

      stored = Repo.get!(Task, task.id)
      assert {stored.claimed_by_agent, stored.last_signal_at} == {nil, nil}
    end

    test "clears the agent's wait for its user", ctx do
      task =
        claimed_task(ctx.board, ctx.agent, "Doing",
          user_wait_kind: :permission,
          user_wait_started_at: DateTime.utc_now()
        )

      assert [%Task{}] = ClaimRelease.release(ctx.agent.id, [ctx.board.id])

      stored = Repo.get!(Task, task.id)
      assert {stored.user_wait_kind, stored.user_wait_started_at} == {nil, nil}
    end

    test "a completion a review refused is cleared, and one no review refused is kept", ctx do
      completed = [completed_by_agent: "Agent A", completed_by_id: ctx.agent.id]
      refused = claimed_task(ctx.board, ctx.agent, "Doing", completed)
      refused |> Ecto.Changeset.change(review_status: :changes_requested) |> Repo.update!()
      waiting = claimed_task(ctx.board, ctx.agent, "Review", completed)

      assert length(ClaimRelease.release(ctx.agent.id, [ctx.board.id])) == 2

      assert %{completed_by_agent: nil, completed_by_id: nil} = Repo.reload!(refused)
      assert %{completed_by_agent: "Agent A"} = Repo.reload!(waiting)
    end

    test "sends a :release event naming the agent that held the claim, after commit", ctx do
      task = claimed_task(ctx.board, ctx.agent, "Doing", claimed_by_agent: "Agent A")
      task_id = task.id
      Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{ctx.board.id}")

      assert {:ok, [_released]} =
               AfterCommit.after_commit(fn ->
                 Repo.transaction(fn ->
                   released = ClaimRelease.release(ctx.agent.id, [ctx.board.id])
                   refute_received {:agent_event, _}
                   released
                 end)
               end)

      assert_receive {:agent_event,
                      %{kind: :release, task_id: ^task_id, agent_name: "Agent A"} = payload}

      assert payload.board_id == ctx.board.id
    end

    test "a rolled-back release sends no event", ctx do
      _task = claimed_task(ctx.board, ctx.agent, "Doing", claimed_by_agent: "Agent A")
      Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{ctx.board.id}")

      assert {:error, :rolled_back} =
               AfterCommit.after_commit(fn ->
                 Repo.transaction(fn ->
                   ClaimRelease.release(ctx.agent.id, [ctx.board.id])
                   Repo.rollback(:rolled_back)
                 end)
               end)

      refute_receive {:agent_event, _}
    end
  end

  defp move_rows(task) do
    from(h in Kanban.Tasks.TaskHistory,
      where: h.task_id == ^task.id and h.type == :move,
      order_by: h.id,
      select: {h.from_column, h.to_column}
    )
    |> Repo.all()
  end
end
