defmodule Kanban.Tasks.TaskClaimTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.TaskClaim

  setup do
    owner = user_fixture()
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    %{owner: owner, board: board, cols: cols}
  end

  defp rows(task_id) do
    from(c in TaskClaim, where: c.task_id == ^task_id)
    |> Repo.all()
  end

  describe "record/2" do
    test "stores one row per claim, widening a second-precision time", ctx do
      task = task_fixture(ctx.cols["Ready"])
      at = ~U[2026-11-19 10:00:00Z]

      assert {:ok, first_id} = TaskClaim.record(task.id, at)
      assert {:ok, second_id} = TaskClaim.record(task.id, DateTime.add(at, 60))

      assert [first, second] = task.id |> rows() |> Enum.sort_by(& &1.claimed_at, DateTime)
      assert first.claimed_at == ~U[2026-11-19 10:00:00.000000Z]
      assert second.claimed_at == ~U[2026-11-19 10:01:00.000000Z]
      assert {first.id, second.id} == {first_id, second_id}
    end

    test "returns the id of the row it wrote", ctx do
      task = task_fixture(ctx.cols["Ready"])

      assert {:ok, id} = TaskClaim.record(task.id, DateTime.utc_now())

      assert is_integer(id)
      assert [%TaskClaim{id: ^id}] = rows(task.id)
    end

    test "rows are deleted with their task", ctx do
      task = task_fixture(ctx.cols["Ready"])
      {:ok, _} = TaskClaim.record(task.id, DateTime.utc_now())

      Repo.delete!(task)

      assert rows(task.id) == []
    end
  end

  describe "latest_claims/1" do
    test "gives each claimed task its latest claim and leaves unclaimed tasks out", ctx do
      claimed = task_fixture(ctx.cols["Ready"])
      never = task_fixture(ctx.cols["Ready"])
      at = ~U[2026-11-19 10:00:00.000001Z]

      {:ok, _} = TaskClaim.record(claimed.id, at)
      {:ok, _} = TaskClaim.record(claimed.id, DateTime.add(at, -3600))

      assert TaskClaim.latest_claims([claimed.id, never.id]) == %{claimed.id => at}
    end

    test "runs no query for an empty list" do
      assert TaskClaim.latest_claims([]) == %{}
    end
  end

  describe "claim_times/1" do
    test "lists every claim of the task, oldest first, and no other task's", ctx do
      [task, other] = for _ <- 1..2, do: task_fixture(ctx.cols["Ready"])
      at = ~U[2026-11-19 10:00:00.000000Z]

      {:ok, _} = TaskClaim.record(task.id, DateTime.add(at, 60))
      {:ok, _} = TaskClaim.record(task.id, at)
      {:ok, _} = TaskClaim.record(other.id, DateTime.add(at, 30))

      assert TaskClaim.claim_times(task.id) == [at, DateTime.add(at, 60)]
      assert TaskClaim.claim_times(task_fixture(ctx.cols["Ready"]).id) == []
    end
  end

  describe "id_of/1" do
    test "names the claim the task was read under, not a later one", ctx do
      task = task_fixture(ctx.cols["Ready"])
      at = ~U[2026-11-19 10:00:00.500000Z]
      assert TaskClaim.id_of(%{task | claimed_at: ~U[2026-11-19 10:00:00Z]}) == nil

      {:ok, first} = TaskClaim.record(task.id, at)
      {:ok, second} = TaskClaim.record(task.id, DateTime.add(at, 1))

      # The task keeps the claim's time without its microseconds.
      assert TaskClaim.id_of(%{task | claimed_at: ~U[2026-11-19 10:00:00Z]}) == first
      assert TaskClaim.id_of(%{task | claimed_at: ~U[2026-11-19 10:00:01Z]}) == second
    end

    test "names the latest claim of a task that is no longer claimed", ctx do
      task = task_fixture(ctx.cols["Ready"])
      assert TaskClaim.id_of(%{task | claimed_at: nil}) == nil

      {:ok, _} = TaskClaim.record(task.id, ~U[2026-11-19 10:00:00Z])
      {:ok, latest} = TaskClaim.record(task.id, ~U[2026-11-19 10:01:00Z])

      assert TaskClaim.id_of(%{task | claimed_at: nil}) == latest
    end
  end

  describe "claimed_after?/2" do
    test "is true only for a claim strictly after the given time", ctx do
      task = task_fixture(ctx.cols["Ready"])
      at = ~U[2026-11-19 10:00:00.500000Z]
      {:ok, _} = TaskClaim.record(task.id, at)

      assert TaskClaim.claimed_after?(task.id, DateTime.add(at, -1, :microsecond))
      refute TaskClaim.claimed_after?(task.id, at)
      refute TaskClaim.claimed_after?(task.id, DateTime.add(at, 1, :second))
    end

    test "accepts a second-precision time", ctx do
      task = task_fixture(ctx.cols["Ready"])
      {:ok, _} = TaskClaim.record(task.id, ~U[2026-11-19 10:00:00.500000Z])

      assert TaskClaim.claimed_after?(task.id, ~U[2026-11-19 10:00:00Z])
    end
  end

  describe "the agent claim" do
    test "records a row in its transaction, and an unclaim keeps it", ctx do
      task = task_fixture(ctx.cols["Ready"])
      before = DateTime.utc_now()

      {:ok, claimed, _hook} = Tasks.claim_next_task([], ctx.owner, ctx.board.id, task.identifier)

      assert [row] = rows(task.id)
      assert DateTime.compare(row.claimed_at, before) != :lt
      assert claimed.claim_id == row.id

      {:ok, _} = Tasks.unclaim_task(claimed, ctx.owner, nil)

      assert [^row] = rows(task.id)
    end

    test "a reclaim after an unclaim returns a new claim id", ctx do
      task = task_fixture(ctx.cols["Ready"])

      {:ok, first, _hook} = Tasks.claim_next_task([], ctx.owner, ctx.board.id, task.identifier)
      {:ok, _} = Tasks.unclaim_task(first, ctx.owner, nil)
      {:ok, second, _hook} = Tasks.claim_next_task([], ctx.owner, ctx.board.id, task.identifier)

      assert is_integer(first.claim_id) and is_integer(second.claim_id)
      assert first.claim_id != second.claim_id

      assert task.id |> rows() |> Enum.map(& &1.id) |> Enum.sort() == [
               first.claim_id,
               second.claim_id
             ]
    end

    test "a task read outside a claim carries no claim id", ctx do
      task = task_fixture(ctx.cols["Ready"])

      {:ok, _claimed, _hook} = Tasks.claim_next_task([], ctx.owner, ctx.board.id, task.identifier)

      assert Repo.get!(Kanban.Tasks.Task, task.id).claim_id == nil
    end

    test "a refused claim records nothing", ctx do
      task = task_fixture(ctx.cols["Ready"])
      other = user_fixture()

      task
      |> Ecto.Changeset.change(assigned_to_id: other.id)
      |> Repo.update!()

      assert {:error, _} = Tasks.claim_next_task([], ctx.owner, ctx.board.id, task.identifier)
      assert rows(task.id) == []
    end
  end
end
