defmodule Kanban.Tasks.ClaimHolderTest do
  use Kanban.DataCase, async: true

  import Kanban.AgentWorkflowHelpers

  alias Kanban.Tasks.ClaimHolder

  setup :setup_board

  setup ctx do
    claimed = ctx.ready |> create_open_task(ctx.user) |> claim_for(ctx.user, ctx.board)
    %{task: %{claimed | column: ctx.doing}, claim_id: claimed.claim_id}
  end

  defp check(ctx, task_fields \\ %{}, opts \\ []) do
    task = Map.merge(ctx.task, Map.new(task_fields))

    ClaimHolder.check(
      task,
      Keyword.get(opts, :user, ctx.user),
      Keyword.get(opts, :claim_id, ctx.claim_id),
      Keyword.get(opts, :now, DateTime.utc_now())
    )
  end

  test "accepts the holder's latest claim in Doing and in Review", ctx do
    assert check(ctx) == :ok
    assert check(ctx, column: ctx.review) == :ok
  end

  test "refuses a missing or other claim id before anything else", ctx do
    released = %{assigned_to_id: nil, claimed_at: nil}

    for claim_id <- [nil, ctx.claim_id - 1, ctx.claim_id + 1] do
      assert check(ctx, released, claim_id: claim_id) == {:error, :not_claim_holder}
    end
  end

  test "refuses a task that is no longer held as claim_released", ctx do
    for fields <- [
          [assigned_to_id: nil],
          [claimed_at: nil],
          [status: :completed],
          [column: ctx.ready],
          [column: ctx.done]
        ] do
      assert check(ctx, fields, user: ctx.other) == {:error, :claim_released}
    end
  end

  test "refuses another user as not_claim_holder, even after the claim expired", ctx do
    later = DateTime.add(ctx.task.claim_expires_at, 1, :hour)

    assert check(ctx, [], user: ctx.other, now: later) == {:error, :not_claim_holder}
  end

  test "refuses once the claim_expires_at second has passed, not within it", ctx do
    expires_at = ctx.task.claim_expires_at

    assert check(ctx, [], now: DateTime.add(expires_at, 900, :millisecond)) == :ok
    assert check(ctx, [], now: DateTime.add(expires_at, 1, :second)) == {:error, :claim_expired}
    assert check(ctx, claim_expires_at: nil) == :ok
  end

  test "releasable?/2 takes a claimed task in Doing that is not completed", ctx do
    for status <- [:in_progress, :blocked, :open], column <- ["Doing", " doing "] do
      assert ClaimHolder.releasable?(%{ctx.task | status: status}, column)
    end

    refute ClaimHolder.releasable?(%{ctx.task | status: :completed}, "Doing")
    refute ClaimHolder.releasable?(ctx.task, "Review")
    refute ClaimHolder.releasable?(%{ctx.task | claimed_at: nil}, "Doing")
  end

  test "held?/1 takes a claimed, assigned, unfinished task in Doing or Review", ctx do
    for column <- [ctx.doing, ctx.review], status <- [:in_progress, :blocked] do
      assert ClaimHolder.held?(%{ctx.task | column: column, status: status})
    end

    for fields <- [
          %{assigned_to_id: nil},
          %{claimed_at: nil},
          %{status: :completed},
          %{column: ctx.ready}
        ] do
      refute ctx.task |> Map.merge(fields) |> ClaimHolder.held?()
    end
  end

  test "claimed_columns/0 names Doing and Review" do
    assert ClaimHolder.claimed_columns() == ["doing", "review"]
  end
end
