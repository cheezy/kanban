defmodule Kanban.Tasks.AgentWorkflow.NamedClaimTest do
  @moduledoc """
  `complete_task/4` when the completion names its claim with `claim_id` (D506):
  a claim that is over is refused the same way whatever became of the task,
  and a completion that names no claim is checked as it always was.

  Two agents of one member are two claims by the same user: only the claim id
  tells them apart.
  """
  use Kanban.DataCase, async: true

  import Kanban.AgentWorkflowHelpers

  alias Kanban.Accounts.Scope
  alias Kanban.Boards
  alias Kanban.ColumnLockHelpers
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.AgentWorkflow
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskHistory

  setup :setup_board

  # `user` owns the board; `other` is the member who runs the agents.
  setup ctx do
    {:ok, _} = Boards.add_user_to_board(ctx.board, ctx.other, :modify, ctx.user)
    :ok
  end

  defp claimed_task(ctx, attrs \\ %{}) do
    ctx.ready |> create_open_task(ctx.user, attrs) |> claim_for(ctx.other, ctx.board)
  end

  defp owner_release(ctx, task) do
    {:ok, _} = ctx.user |> Scope.for_user() |> Tasks.release_task_as_owner(task)
  end

  defp unclaim(ctx, task) do
    {:ok, _} = task |> stored() |> AgentWorkflow.unclaim_task(ctx.other)
  end

  # As the API does it: the task is read again for each request.
  defp complete(ctx, task, claim_id, extra \\ %{}) do
    params =
      valid_complete_params() |> Map.put("claim_id", claim_id) |> Map.merge(extra)

    task |> stored() |> AgentWorkflow.complete_task(ctx.other, params)
  end

  defp stored(%Task{id: id}), do: Repo.get!(Task, id)

  defp history_count(%Task{id: id}),
    do: TaskHistory |> where(task_id: ^id) |> Repo.aggregate(:count)

  defp update_task(%Task{id: id}, fields) do
    {1, _} = Task |> where(id: ^id) |> Repo.update_all(set: fields)
  end

  defp a_minute_ago, do: :second |> DateTime.utc_now() |> DateTime.add(-60)

  defp assert_refused(ctx, task, claim_id, extra \\ %{}) do
    before = stored(task)
    history = history_count(task)

    assert {:error, :not_claim_holder} = complete(ctx, task, claim_id, extra)

    assert stored(task) == before
    assert history_count(task) == history
  end

  describe "a claim that is over" do
    test "is refused after an owner release and a reclaim by the same member's other agent",
         ctx do
      first = claimed_task(ctx)
      owner_release(ctx, first)
      second = claim_for(first, ctx.other, ctx.board)
      assert second.claim_id != first.claim_id

      assert_refused(ctx, first, first.claim_id, %{"completion_summary" => "First agent"})

      held = stored(first)
      assert held.status == :in_progress
      assert held.column_id == ctx.doing.id
      assert held.assigned_to_id == ctx.other.id

      assert {:ok, done, _hooks} =
               complete(ctx, first, second.claim_id, %{"completion_summary" => "Second agent"})

      assert done.status == :completed
      assert done.completion_summary == "Second agent"
    end

    # Edge case: an ordinary unclaim followed by a reclaim by the same member.
    test "is refused after an ordinary unclaim and a reclaim by the same member", ctx do
      first = claimed_task(ctx)
      unclaim(ctx, first)
      second = claim_for(first, ctx.other, ctx.board)

      assert_refused(ctx, first, first.claim_id)
      assert {:ok, %{status: :completed}, _hooks} = complete(ctx, first, second.claim_id)
    end

    # Edge case: needs_review true. The second agent's completion waits in
    # Review, still in progress and still assigned to the same member.
    test "does not overwrite the second agent's completion waiting for its review", ctx do
      first = claimed_task(ctx, %{"needs_review" => true})
      owner_release(ctx, first)
      second = claim_for(first, ctx.other, ctx.board)

      assert {:ok, in_review, _hooks} =
               complete(ctx, first, second.claim_id, %{"completion_summary" => "Second agent"})

      assert in_review.column_id == ctx.review.id

      assert_refused(ctx, first, first.claim_id, %{"completion_summary" => "First agent"})
      assert stored(first).completion_summary == "Second agent"

      # Nor by a completion that says exactly what the second agent's said.
      assert_refused(ctx, first, first.claim_id, %{"completion_summary" => "Second agent"})
    end

    test "is refused the same way when nobody holds the task now", ctx do
      first = claimed_task(ctx)
      owner_release(ctx, first)

      assert_refused(ctx, first, first.claim_id)
    end

    test "is refused the same way when another member holds the task now", ctx do
      first = claimed_task(ctx)
      owner_release(ctx, first)
      second = claim_for(first, ctx.user, ctx.board)

      assert_refused(ctx, first, first.claim_id)
      # Nor does naming the other member's claim tell that it is the current one.
      assert_refused(ctx, first, second.claim_id)
    end

    test "is refused the same way when the task is Done", ctx do
      first = claimed_task(ctx)
      owner_release(ctx, first)
      second = claim_for(first, ctx.other, ctx.board)
      {:ok, _done, _hooks} = complete(ctx, first, second.claim_id)

      assert_refused(ctx, first, first.claim_id)
      assert_refused(ctx, first, second.claim_id)
    end

    test "is refused once the claim has expired, though nobody claimed the task since", ctx do
      claimed = claimed_task(ctx)
      update_task(claimed, claim_expires_at: a_minute_ago())

      assert_refused(ctx, claimed, claimed.claim_id)
    end

    test "is refused when it is the claim of another task", ctx do
      claimed = claimed_task(ctx)
      elsewhere = claimed_task(ctx)

      assert_refused(ctx, claimed, elsewhere.claim_id)
    end

    test "is refused when the release lands between the check and the write", ctx do
      claimed = claimed_task(ctx)

      ColumnLockHelpers.on_column_lock(ctx.review.id, fn ->
        update_task(claimed,
          status: :open,
          assigned_to_id: nil,
          claimed_at: nil,
          claim_expires_at: nil
        )
      end)

      assert {:error, :not_claim_holder} = complete(ctx, claimed, claimed.claim_id)
      assert stored(claimed).completed_by_id == nil
    end

    test "is refused when a release and a reclaim land between the check and the write", ctx do
      claimed = claimed_task(ctx)

      # Claimed again in the same second, so only the claim's id has changed.
      ColumnLockHelpers.on_column_lock(ctx.review.id, fn ->
        {:ok, _id} = Kanban.Tasks.TaskClaim.record(claimed.id, DateTime.utc_now())
      end)

      assert {:error, :not_claim_holder} = complete(ctx, claimed, claimed.claim_id)
      assert stored(claimed).column_id == ctx.doing.id
      assert stored(claimed).completed_by_id == nil
    end
  end

  describe "the current claim" do
    test "is accepted", ctx do
      claimed = claimed_task(ctx)

      assert {:ok, %{status: :completed}, _hooks} = complete(ctx, claimed, claimed.claim_id)
    end

    test "is accepted again after a review returned the task to Doing", ctx do
      claimed = claimed_task(ctx, %{"needs_review" => true})
      {:ok, in_review, _hooks} = complete(ctx, claimed, claimed.claim_id)

      {:ok, returned} =
        in_review
        |> set_review_status(:changes_requested, ctx.user)
        |> AgentWorkflow.mark_reviewed(ctx.user)

      assert returned.column_id == ctx.doing.id

      assert {:ok, again, _hooks} =
               complete(ctx, claimed, claimed.claim_id, %{"completion_summary" => "Reworked"})

      assert again.column_id == ctx.review.id
    end

    test "answers the same completion sent again as already completed", ctx do
      claimed = claimed_task(ctx, %{"needs_review" => true})
      {:ok, _in_review, _hooks} = complete(ctx, claimed, claimed.claim_id)

      assert {:already_completed, _task, _hooks} = complete(ctx, claimed, claimed.claim_id)
    end

    test "does not stand in for write access to the board", ctx do
      claimed = claimed_task(ctx)
      {:ok, _} = Boards.remove_user_from_board(ctx.board, ctx.other, ctx.user)

      assert {:error, :not_authorized} = complete(ctx, claimed, claimed.claim_id)
    end
  end

  describe "a completion that names no claim" do
    for {name, params} <- [{"no claim_id", %{}}, {"a null claim_id", %{"claim_id" => nil}}] do
      test "with #{name} is checked by its assignee and status alone, as before", ctx do
        first = claimed_task(ctx)
        params = Map.merge(valid_complete_params(), unquote(Macro.escape(params)))
        owner_release(ctx, first)

        assert {:error, :invalid_status} =
                 first |> stored() |> AgentWorkflow.complete_task(ctx.other, params)

        claim_for(first, ctx.other, ctx.board)
        update_task(first, claim_expires_at: a_minute_ago())

        assert {:error, :not_authorized} =
                 first |> stored() |> AgentWorkflow.complete_task(ctx.user, params)

        assert {:ok, %{status: :completed}, _hooks} =
                 first |> stored() |> AgentWorkflow.complete_task(ctx.other, params)
      end
    end
  end

  describe "a claim_id that is not an integer" do
    for value <- ["48213", 1.5, false, %{}, []] do
      test "#{inspect(value)} is a field error and changes nothing", ctx do
        claimed = claimed_task(ctx)
        before = stored(claimed)

        assert {:error, %Ecto.Changeset{} = changeset} =
                 complete(ctx, claimed, unquote(Macro.escape(value)))

        assert errors_on(changeset) == %{claim_id: ["must be an integer"]}
        assert stored(claimed) == before
      end
    end

    test "an integer no claim can have is refused, not a crash", ctx do
      claimed = claimed_task(ctx)

      for id <- [0, -1, 99_999_999_999_999_999_999], do: assert_refused(ctx, claimed, id)
    end
  end
end
