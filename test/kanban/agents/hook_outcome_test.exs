defmodule Kanban.Agents.HookOutcomeTest do
  @moduledoc """
  The latest hook outcome and the Failed state of held tasks for the `/agents`
  roster (W3278): read in one scoped query through
  `Kanban.AgentActivity.held_claims/2`, derived by
  `Kanban.Agents.HookOutcome.outcomes/1`, and turned into each
  `current_tasks` entry's `last_hook_outcome` and `failed`.
  """
  # Not async: the query counter is a global telemetry handler.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.Agents
  alias Kanban.Agents.HookOutcome
  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.Task

  @agent "Claude Opus 5.5"

  setup do
    owner = user_fixture()
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})

    %{owner: owner, scope: Scope.for_user(owner), board: board, cols: cols}
  end

  defp claim(ctx) do
    task = task_fixture(ctx.cols["Ready"])

    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], ctx.owner, ctx.board.id, task.identifier, @agent)

    claimed
  end

  defp fresh(task), do: Task |> where([t], t.id == ^task.id) |> preload(:column) |> Repo.one!()

  defp report(ctx, task, events) do
    params = %{"claim_id" => fresh_claim_id(task), "events" => events}
    {:ok, _} = AgentActivity.record_events(ctx.scope, fresh(task), params)
  end

  defp fresh_claim_id(task), do: Map.get(task, :claim_id)

  defp hook(name, state, extra \\ %{}),
    do: Map.merge(%{"step" => name, "state" => state, "attempt" => 1}, extra)

  defp move_to(task, column) do
    {1, _} =
      from(t in Task, where: t.id == ^task.id) |> Repo.update_all(set: [column_id: column.id])
  end

  # The roster's own projections, as the /agents page fetches them.
  defp roster_tasks(scope) do
    [scope: scope]
    |> Agents.fetch_tasks()
    |> Agents.merge_current_claims(Agents.fetch_current_claims(scope: scope))
  end

  # The held claims in one read, then the pure hook outcomes of them.
  defp held_outcomes(scope, tasks),
    do: scope |> AgentActivity.held_claims(tasks) |> HookOutcome.outcomes()

  defp count_queries(fun) do
    ref = :counters.new(1, [])
    handler_id = "w3278-ho-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, _metadata, _config -> :counters.add(ref, 1, 1) end,
      nil
    )

    try do
      {fun.(), :counters.get(ref, 1)}
    after
      :telemetry.detach(handler_id)
    end
  end

  describe "AgentActivity.held_claims/2 with HookOutcome.outcomes/1" do
    test "held_claims loads every current task's outcome in one query",
         ctx do
      failed = claim(ctx)
      running = claim(ctx)
      in_review = claim(ctx)

      report(ctx, failed, [
        hook("after_doing", "started"),
        hook("after_doing", "failed", %{"duration_ms" => 4200, "failed_command" => "mix test"})
      ])

      report(ctx, running, [
        hook("after_doing", "failed"),
        hook("after_doing", "started", %{"attempt" => 2})
      ])

      report(ctx, in_review, [hook("before_review", "failed", %{"failed_command" => "git merge"})])

      move_to(in_review, ctx.cols["Review"])

      tasks = Enum.map([failed, running, in_review], &fresh/1)

      {outcomes, queries} = count_queries(fn -> held_outcomes(ctx.scope, tasks) end)

      assert queries == 1

      assert outcomes[failed.id] == %{
               failed: true,
               last_hook_outcome: %{
                 hook: "after_doing",
                 attempt: 1,
                 state: "failed",
                 duration_ms: 4200,
                 failed_command: "mix test",
                 timed_out: false
               }
             }

      assert %{failed: false, last_hook_outcome: %{attempt: 2, state: "started"}} =
               outcomes[running.id]

      assert %{failed: true, last_hook_outcome: %{hook: "before_review"}} = outcomes[in_review.id]
    end

    test "ignores the outcomes of an earlier claim of the task", ctx do
      task = claim(ctx)
      report(ctx, task, [hook("after_doing", "failed", %{"failed_command" => "mix test"})])

      {:ok, _} = task |> fresh() |> Tasks.unclaim_task(ctx.owner, nil)

      {:ok, _again, _} =
        Tasks.claim_next_task([], ctx.owner, ctx.board.id, task.identifier, @agent)

      assert held_outcomes(ctx.scope, [fresh(task)]) == %{}
    end

    test "ignores an earlier claim's outcome that a clock ahead dated after the new claim", ctx do
      task = claim(ctx)
      ahead = DateTime.utc_now() |> DateTime.add(4, :minute) |> DateTime.to_iso8601()
      report(ctx, task, [hook("after_doing", "failed", %{"at" => ahead})])
      assert held_outcomes(ctx.scope, [fresh(task)])[task.id].failed

      {:ok, _} = task |> fresh() |> Tasks.unclaim_task(ctx.owner, nil)

      {:ok, again, _} =
        Tasks.claim_next_task([], ctx.owner, ctx.board.id, task.identifier, @agent)

      assert held_outcomes(ctx.scope, [fresh(task)]) == %{}

      report(ctx, again, [hook("before_doing", "failed", %{"at" => ahead})])

      assert %{last_hook_outcome: %{hook: "before_doing"}} =
               held_outcomes(ctx.scope, [fresh(task)])[task.id]
    end

    test "leaves out a board the user cannot read, an unheld task and a completed one", ctx do
      task = claim(ctx)
      report(ctx, task, [hook("after_doing", "failed")])
      free = task_fixture(ctx.cols["Ready"])

      stranger = user_fixture() |> Scope.for_user()
      assert held_outcomes(stranger, [task]) == %{}
      assert held_outcomes(ctx.scope, [free]) == %{}

      {1, _} =
        from(t in Task, where: t.id == ^task.id) |> Repo.update_all(set: [status: :completed])

      assert held_outcomes(ctx.scope, [task]) == %{}
    end

    test "runs no query for no task or a scope with no user", ctx do
      task = claim(ctx)

      assert count_queries(fn -> held_outcomes(ctx.scope, []) end) == {%{}, 0}

      assert count_queries(fn -> held_outcomes(%Scope{user: nil}, [task]) end) == {%{}, 0}
    end

    test "returns the stored, redacted failed_command", ctx do
      task = claim(ctx)
      secret = "stride_" <> "dev_" <> String.duplicate("Ab1", 12)

      report(ctx, task, [
        hook("after_doing", "failed", %{
          "failed_command" => "curl -H 'Authorization: Bearer #{secret}'"
        })
      ])

      outcome = held_outcomes(ctx.scope, [task])[task.id].last_hook_outcome

      refute outcome.failed_command =~ secret
      assert outcome.failed_command =~ "curl"
    end
  end

  describe "outcomes/1 and fields/2" do
    test "covers held Doing and Review tasks and runs no query without one", ctx do
      doing = claim(ctx)
      review = claim(ctx)
      report(ctx, doing, [hook("after_doing", "failed")])
      report(ctx, review, [hook("before_review", "finished")])
      move_to(review, ctx.cols["Review"])

      outcomes = held_outcomes(ctx.scope, roster_tasks(ctx.scope))

      assert %{failed: true} = outcomes[doing.id]
      assert %{failed: false, last_hook_outcome: %{hook: "before_review"}} = outcomes[review.id]

      assert count_queries(fn -> held_outcomes(ctx.scope, []) end) == {%{}, 0}
    end

    test "fields/2 defaults a task with no outcome to none and not failed" do
      assert HookOutcome.fields(%{id: 1}, %{}) == %{last_hook_outcome: nil, failed: false}

      outcome = %{last_hook_outcome: %{hook: "after_doing", state: "failed"}, failed: true}
      assert HookOutcome.fields(%{id: 1}, %{1 => outcome}) == outcome
    end
  end

  describe "the rolled-up roster" do
    test "A failed outcome posted while the roster loads gives one consistent state", ctx do
      task = claim(ctx)
      report(ctx, task, [hook("after_doing", "started")])

      poster =
        Elixir.Task.async(fn ->
          report(ctx, task, [hook("after_doing", "failed", %{"failed_command" => "mix test"})])
        end)

      for _ <- 1..5 do
        tasks = roster_tasks(ctx.scope)
        outcomes = held_outcomes(ctx.scope, tasks)
        [agent] = Agents.list_rolled_up_agents_from(tasks, "Etc/UTC", nil, outcomes)

        assert agent.failed == Enum.any?(agent.current_tasks, & &1.failed)

        for entry <- agent.current_tasks do
          assert entry.failed == (entry.last_hook_outcome.state == "failed")
        end
      end

      Elixir.Task.await(poster)

      tasks = roster_tasks(ctx.scope)
      outcomes = held_outcomes(ctx.scope, tasks)

      assert [%{failed: true}] =
               Agents.list_rolled_up_agents_from(tasks, "Etc/UTC", nil, outcomes)
    end
  end
end
