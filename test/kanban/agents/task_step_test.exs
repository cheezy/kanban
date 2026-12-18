defmodule Kanban.Agents.TaskStepTest do
  @moduledoc """
  The step states of held tasks for the `/agents` roster (W3270): read in one
  scoped query through `Kanban.AgentActivity.current_state/2`, and turned into
  each `current_tasks` entry's step fields.
  """
  # Not async: the query counter is a global telemetry handler.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.Agents
  alias Kanban.Agents.TaskStep
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.Task

  setup do
    owner = user_fixture()
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})

    %{owner: owner, scope: Scope.for_user(owner), board: board, cols: cols}
  end

  defp claim(ctx) do
    task = task_fixture(ctx.cols["Ready"])
    {:ok, claimed, _hook} = Tasks.claim_next_task([], ctx.owner, ctx.board.id, task.identifier)
    claimed
  end

  defp fresh(task), do: Task |> where([t], t.id == ^task.id) |> preload(:column) |> Repo.one!()

  defp report(ctx, task, events) do
    params = %{
      "claim_id" => task.claim_id,
      "events" => Enum.map(events, fn {step, state} -> %{"step" => step, "state" => state} end)
    }

    {:ok, _} = AgentActivity.record_events(ctx.scope, fresh(task), params)
  end

  # The roster's own projections, as the /agents page fetches them.
  defp roster_tasks(scope) do
    [scope: scope]
    |> Agents.fetch_tasks()
    |> Agents.merge_current_claims(Agents.fetch_current_claims(scope: scope))
  end

  defp count_queries(fun) do
    ref = :counters.new(1, [])
    handler_id = "w3270-ts-#{System.unique_integer([:positive])}"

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

  describe "states/2" do
    test "reads each held Doing task's step from the roster projections in one query", ctx do
      first = claim(ctx)
      second = claim(ctx)
      report(ctx, first, [{"explorer", "started"}])
      report(ctx, second, [{"explorer", "finished"}, {"planner", "started"}])

      tasks = roster_tasks(ctx.scope)
      {states, queries} = count_queries(fn -> Agents.held_task_states(ctx.scope, tasks) end)

      assert queries == 1
      assert %{step: "explorer", step_started_at: %DateTime{}} = states[first.id]
      assert %{step: "planner", step_started_at: %DateTime{}} = states[second.id]
    end

    test "a held task with no step event maps to a nil step", ctx do
      held = claim(ctx)

      assert TaskStep.states(ctx.scope, roster_tasks(ctx.scope)) == %{
               held.id => %{step: nil, step_started_at: nil}
             }
    end

    test "runs no query for no held task", ctx do
      task_fixture(ctx.cols["Ready"])
      unheld = roster_tasks(ctx.scope)

      assert count_queries(fn -> TaskStep.states(ctx.scope, []) end) == {%{}, 0}
      assert count_queries(fn -> TaskStep.states(ctx.scope, unheld) end) == {%{}, 0}
    end

    test "leaves out archived, Review and Done tasks", ctx do
      archived = claim(ctx)

      {1, _} =
        from(t in Task, where: t.id == ^archived.id)
        |> Repo.update_all(set: [archived_at: DateTime.utc_now(:second)])

      review = claim(ctx)

      {1, _} =
        from(t in Task, where: t.id == ^review.id)
        |> Repo.update_all(set: [column_id: ctx.cols["Review"].id])

      done = %{
        id: archived.id + 1_000_000,
        claimed_at: DateTime.utc_now(),
        column: %{name: "Done"}
      }

      tasks =
        [archived, review]
        |> Enum.map(&fresh/1)
        |> Enum.map(&Map.put(&1, :column, %{name: &1.column.name}))

      assert TaskStep.states(ctx.scope, [done | tasks]) == %{}
    end

    test "a viewer who loses access to a board stops seeing its step states", ctx do
      viewer = user_fixture()

      Repo.insert!(%BoardUser{board_id: ctx.board.id, user_id: viewer.id, access: :read_only})

      held = claim(ctx)
      report(ctx, held, [{"explorer", "started"}])
      tasks = roster_tasks(ctx.scope)
      viewer_scope = Scope.for_user(viewer)

      assert %{step: "explorer"} = TaskStep.states(viewer_scope, tasks)[held.id]

      from(bu in BoardUser, where: bu.board_id == ^ctx.board.id and bu.user_id == ^viewer.id)
      |> Repo.delete_all()

      assert TaskStep.states(viewer_scope, tasks) == %{}
    end

    test "A roster load racing a step report shows the old or new step, never a crash", ctx do
      held = claim(ctx)
      report(ctx, held, [{"explorer", "started"}])
      tasks = roster_tasks(ctx.scope)

      racer =
        Elixir.Task.async(fn ->
          report(ctx, held, [{"explorer", "finished"}, {"planner", "started"}])
        end)

      steps =
        for _ <- 1..5 do
          states = Agents.held_task_states(ctx.scope, tasks)

          [agent] = Agents.list_rolled_up_agents_from(tasks, "Etc/UTC", states)
          [entry] = agent.current_tasks
          assert entry.step in ["explorer", "planner"]
          entry.step
        end

      Elixir.Task.await(racer)

      assert Enum.all?(steps, &(&1 in ["explorer", "planner"]))
      assert %{step: "planner"} = Agents.held_task_states(ctx.scope, tasks)[held.id]
    end
  end

  describe "fields/3" do
    @claimed ~U[2026-01-01 10:00:00Z]

    defp held(attrs),
      do: Map.merge(%{id: 1, claimed_at: @claimed, last_signal_at: nil}, attrs)

    test "a Doing task carries its state's step and is live reporting" do
      states = %{1 => %{step: "reviewer", step_started_at: ~U[2026-01-01 10:40:00Z]}}

      assert %{} |> held() |> TaskStep.fields(:doing, states) == %{
               step: "reviewer",
               step_started_at: ~U[2026-01-01 10:40:00Z],
               live_reporting: true,
               waiting_since: nil
             }
    end

    test "a Doing task with no state and no heartbeat has no step and is not live" do
      assert %{step: nil, step_started_at: nil, live_reporting: false} =
               %{} |> held() |> TaskStep.fields(:doing, %{})
    end

    test "a Review task waits since its review request and has no step" do
      task = held(%{review_requested_at: ~U[2026-01-01 11:00:00Z]})

      assert TaskStep.fields(task, :review, %{1 => %{step: "x", step_started_at: @claimed}}) ==
               %{
                 step: nil,
                 step_started_at: nil,
                 live_reporting: false,
                 waiting_since: ~U[2026-01-01 11:00:00Z]
               }
    end
  end

  describe "heartbeat?/1" do
    test "only a signal in a later second than the claim is a heartbeat" do
      refute TaskStep.heartbeat?(%{claimed_at: @claimed, last_signal_at: nil})
      refute TaskStep.heartbeat?(%{claimed_at: nil, last_signal_at: @claimed})

      refute TaskStep.heartbeat?(%{
               claimed_at: @claimed,
               last_signal_at: ~U[2026-01-01 10:00:00.999Z]
             })

      assert TaskStep.heartbeat?(%{
               claimed_at: @claimed,
               last_signal_at: ~U[2026-01-01 10:00:01Z]
             })

      assert TaskStep.heartbeat?(%{claimed_at: @claimed, last_signal_at: ~N[2026-01-01 10:05:00]})
    end
  end
end
