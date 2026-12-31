defmodule Kanban.Agents.TaskStepTest do
  @moduledoc """
  The step states of held tasks for the `/agents` roster (W3270): read in one
  scoped query through `Kanban.AgentActivity.held_claims/2`, derived by
  `Kanban.Agents.TaskStep.states/1`, and turned into each `current_tasks`
  entry's step fields.
  """
  # Not async: the query counter is a global telemetry handler.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.Agents
  alias Kanban.Agents.LiveRoster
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

  # The held claims in one read, then the pure step states of them.
  defp held_states(scope, tasks),
    do: scope |> AgentActivity.held_claims(tasks) |> TaskStep.states()

  # The held-claims read: the one tasks-rooted query that joins the events.
  defp held_read?(%{source: "tasks", query: query}) when is_binary(query),
    do: query =~ ~s(JOIN "agent_activity_events")

  defp held_read?(_metadata), do: false

  # Counts the Repo queries `fun` runs that `counted?` accepts, all by default.
  defp count_queries(fun, counted? \\ fn _metadata -> true end) do
    ref = :counters.new(1, [])
    handler_id = "w3270-ts-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if counted?.(metadata), do: :counters.add(ref, 1, 1)
      end,
      nil
    )

    try do
      {fun.(), :counters.get(ref, 1)}
    after
      :telemetry.detach(handler_id)
    end
  end

  describe "held_claims/2 with states/1" do
    test "reads each held Doing task's step from the roster projections in one query", ctx do
      first = claim(ctx)
      second = claim(ctx)
      report(ctx, first, [{"explorer", "started"}])
      report(ctx, second, [{"explorer", "finished"}, {"planner", "started"}])

      tasks = roster_tasks(ctx.scope)
      {states, queries} = count_queries(fn -> held_states(ctx.scope, tasks) end)

      assert queries == 1
      assert %{step: "explorer", step_started_at: %DateTime{}} = states[first.id]
      assert %{step: "planner", step_started_at: %DateTime{}} = states[second.id]
    end

    # D529: the claim goes on, with a new round of work.
    test "steps: a hand move from Review to Doing starts a round too", ctx do
      held = claim(ctx)
      report(ctx, held, [{"reviewer", "started"}])
      {:ok, _} = held |> fresh() |> Tasks.move_task(ctx.cols["Review"], 0)
      {:ok, _} = held |> fresh() |> Tasks.move_task(ctx.cols["Doing"], 0)

      state = fn -> held_states(ctx.scope, roster_tasks(ctx.scope))[held.id] end
      assert state.() == %{step: nil, step_started_at: nil}

      report(ctx, held, [{"explorer", "started"}])
      assert %{step: "explorer", step_started_at: %DateTime{}} = state.()
    end

    test "an earlier claim's step that a clock ahead dated after the new claim is not its step",
         ctx do
      held = claim(ctx)
      ahead = DateTime.utc_now() |> DateTime.add(4, :minute) |> DateTime.to_iso8601()
      event = %{"step" => "reviewer", "state" => "started", "at" => ahead}
      params = %{"claim_id" => held.claim_id, "events" => [event]}
      {:ok, _} = AgentActivity.record_events(ctx.scope, fresh(held), params)

      state = fn -> held_states(ctx.scope, roster_tasks(ctx.scope))[held.id] end
      assert %{step: "reviewer"} = state.()

      {:ok, _} = held |> fresh() |> Tasks.unclaim_task(ctx.owner, nil)
      {:ok, again, _} = Tasks.claim_next_task([], ctx.owner, ctx.board.id, held.identifier)
      assert state.() == %{step: nil, step_started_at: nil}

      report(ctx, again, [{"explorer", "started"}])
      assert %{step: "explorer"} = state.()
    end

    test "a held task with no step event maps to a nil step", ctx do
      held = claim(ctx)

      assert held_states(ctx.scope, roster_tasks(ctx.scope)) == %{
               held.id => %{step: nil, step_started_at: nil}
             }
    end

    test "runs no query for no held task", ctx do
      task_fixture(ctx.cols["Ready"])

      assert count_queries(fn -> held_states(ctx.scope, []) end) == {%{}, 0}

      # The roster's fetch hands the read only the held tasks, so an unheld
      # one reaches no held-claims query.
      {sets, held_reads} = count_queries(fn -> LiveRoster.fetch(ctx.scope) end, &held_read?/1)

      assert sets.claims == %{}
      assert held_reads == 0
    end

    test "the roster's claims leave out archived and Done tasks and keep a Review one", ctx do
      archived = claim(ctx)

      {1, _} =
        from(t in Task, where: t.id == ^archived.id)
        |> Repo.update_all(set: [archived_at: DateTime.utc_now(:second)])

      done = claim(ctx)

      {1, _} =
        from(t in Task, where: t.id == ^done.id)
        |> Repo.update_all(set: [column_id: ctx.cols["Done"].id])

      review = claim(ctx)

      {1, _} =
        from(t in Task, where: t.id == ^review.id)
        |> Repo.update_all(set: [column_id: ctx.cols["Review"].id])

      claims = LiveRoster.fetch(ctx.scope).claims

      # A Review task is held too (its hook outcome shows); this one reported no step.
      assert Map.keys(claims) == [review.id]
      assert TaskStep.states(claims) == %{review.id => %{step: nil, step_started_at: nil}}
    end

    test "a viewer who loses access to a board stops seeing its step states", ctx do
      viewer = user_fixture()

      Repo.insert!(%BoardUser{board_id: ctx.board.id, user_id: viewer.id, access: :read_only})

      held = claim(ctx)
      report(ctx, held, [{"explorer", "started"}])
      tasks = roster_tasks(ctx.scope)
      viewer_scope = Scope.for_user(viewer)

      assert %{step: "explorer"} = held_states(viewer_scope, tasks)[held.id]

      from(bu in BoardUser, where: bu.board_id == ^ctx.board.id and bu.user_id == ^viewer.id)
      |> Repo.delete_all()

      assert held_states(viewer_scope, tasks) == %{}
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
          states = held_states(ctx.scope, tasks)

          [agent] = Agents.list_rolled_up_agents_from(tasks, "Etc/UTC", states)
          [entry] = agent.current_tasks
          assert entry.step in ["explorer", "planner"]
          entry.step
        end

      Elixir.Task.await(racer)

      assert Enum.all?(steps, &(&1 in ["explorer", "planner"]))
      assert %{step: "planner"} = held_states(ctx.scope, tasks)[held.id]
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
               waiting_since: nil,
               awaiting_review: false,
               changes_requested: false
             }
    end

    test "a Doing task with no state and no heartbeat has no step and is not live" do
      assert %{step: nil, step_started_at: nil, live_reporting: false} =
               %{} |> held() |> TaskStep.fields(:doing, %{})
    end

    test "a Review task whose claim sent a heartbeat keeps its step" do
      step = %{step: "review_gate", step_started_at: ~U[2026-01-01 10:50:00Z]}
      task = held(%{last_signal_at: ~U[2026-01-01 10:50:00Z]})

      assert %{step: "review_gate", step_started_at: ~U[2026-01-01 10:50:00Z]} =
               fields = TaskStep.fields(task, :review, %{1 => step})

      assert fields.live_reporting
    end

    test "a Review task with a heartbeat and no state has no step" do
      task = held(%{last_signal_at: ~U[2026-01-01 10:50:00Z]})

      assert %{step: nil, step_started_at: nil, live_reporting: true} =
               TaskStep.fields(task, :review, %{})
    end

    test "a Review task whose claim sent no heartbeat has no step" do
      task = held(%{review_requested_at: ~U[2026-01-01 11:00:00Z]})

      assert TaskStep.fields(task, :review, %{1 => %{step: "x", step_started_at: @claimed}}) ==
               %{
                 step: nil,
                 step_started_at: nil,
                 live_reporting: false,
                 waiting_since: ~U[2026-01-01 11:00:00Z],
                 awaiting_review: false,
                 changes_requested: false
               }
    end

    test "only a Review task its reviewer sent back has changes requested" do
      sent_back? = fn status, column ->
        %{needs_review: true, archived_at: nil, review_status: status}
        |> held()
        |> TaskStep.fields(column, %{})
        |> Map.fetch!(:changes_requested)
      end

      assert sent_back?.(:changes_requested, :review)
      refute sent_back?.(:approved, :review)
      refute sent_back?.(:rejected, :review)
      refute sent_back?.(nil, :review)
      refute sent_back?.(:changes_requested, :doing)
    end

    test "a Review task awaits a decision until its reviewer makes one" do
      pending = %{
        needs_review: true,
        archived_at: nil,
        review_status: nil,
        column: %{name: "Review"}
      }

      for {change, awaiting} <- [
            {%{}, true},
            {%{review_status: :pending}, true},
            {%{review_status: :changes_requested}, false},
            {%{review_status: :rejected}, false},
            {%{needs_review: false}, false}
          ] do
        task = pending |> Map.merge(change) |> held()

        assert {change, TaskStep.fields(task, :review, %{}).awaiting_review} ==
                 {change, awaiting}
      end
    end
  end
end
