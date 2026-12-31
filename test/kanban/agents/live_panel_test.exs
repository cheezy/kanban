defmodule Kanban.Agents.LivePanelTest do
  @moduledoc """
  One agent's live panel and the replay of its past tasks (W3287), read
  through the viewer's scope.
  """
  # Not async: the query counter is a global telemetry handler.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.AgentActivityFixtures
  import Kanban.AgentSessionsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentFollows
  alias Kanban.AgentFollows.AgentFollow
  alias Kanban.Agents.LivePanel
  alias Kanban.Agents.LiveRoster
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns
  alias Kanban.Targets
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.TaskClaim
  alias Kanban.Timezone
  alias KanbanWeb.AgentKey

  @agent "Claude Opus 5.5"

  setup do
    owner = user_fixture()
    board = ai_optimized_board_fixture(owner)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})

    %{
      owner: owner,
      scope: Scope.for_user(owner),
      board: board,
      cols: cols,
      id: {@agent, to_string(owner.id)}
    }
  end

  defp claim(ctx, opts \\ []) do
    task = task_fixture(ctx.cols["Ready"], Keyword.get(opts, :attrs, %{}))
    claim_again(ctx, task, Keyword.get(opts, :agent, @agent), Keyword.get(opts, :user, ctx.owner))
  end

  defp claim_again(ctx, task, agent, user) do
    {:ok, claimed, _hook} =
      Tasks.claim_next_task([], user, ctx.board.id, task.identifier, agent)

    claimed
  end

  defp fresh(task), do: Task |> where([t], t.id == ^task.id) |> preload(:column) |> Repo.one!()

  defp set(task, changes),
    do: Task |> where([t], t.id == ^task.id) |> Repo.update_all(set: changes)

  defp report(ctx, task, events, client \\ nil) do
    params = %{
      "claim_id" => task.claim_id,
      "agent_name" => @agent,
      "events" => Enum.map(events, fn {step, state} -> %{"step" => step, "state" => state} end)
    }

    params = if client, do: Map.put(params, "client", client), else: params
    {:ok, _} = AgentActivity.record_events(ctx.scope, fresh(task), params)
  end

  defp complete(ctx, task, attrs \\ []) do
    [
      column_id: ctx.cols["Done"].id,
      position: task.id,
      status: :completed,
      completed_at: DateTime.utc_now(:second),
      completed_by_agent: @agent,
      completed_by_id: ctx.owner.id
    ]
    |> Keyword.merge(attrs)
    |> then(&set(task, &1))

    fresh(task)
  end

  # The task's claims moved to the given times, and its own copy of the last.
  defp move_claims(task, times) do
    claims = from(c in TaskClaim, where: c.task_id == ^task.id, order_by: c.id)

    for {claim, at} <- claims |> Repo.all() |> Enum.zip(times) do
      claim |> Ecto.Changeset.change(claimed_at: at) |> Repo.update!()
    end

    set(task, claimed_at: times |> List.last() |> DateTime.truncate(:second))
  end

  defp minutes_ago(minutes), do: DateTime.add(DateTime.utc_now(), -minutes, :minute)
  defp goal(ctx, attrs \\ %{}), do: task_fixture(ctx.cols["Ready"], Map.put(attrs, :type, :goal))

  defp target_for(ctx, goal, attrs \\ %{}) do
    target = delivery_target_fixture(ctx.owner, attrs)
    set(goal, target_id: target.id)
    target
  end

  defp build!(ctx, opts \\ []) do
    {:ok, panel} = LivePanel.build(ctx.scope, ctx.id, opts)
    panel
  end

  defp statuses(card), do: Map.new(card.steps, &{&1.name, &1.status})

  defp count_queries(fun) do
    ref = :counters.new(1, [])
    handler_id = "w3287-#{System.unique_integer([:positive])}"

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

  # Runs `fun` once for each query it makes, and deletes or changes something
  # right after that query, as another session could. `setup` gives each run
  # its own data. Each run answers with what `fun` returned while the change
  # came and what it returns `again` afterwards.
  defp with_change_after_each_query(setup, fun, change) do
    data = setup.()
    {_result, queries} = count_queries(fn -> fun.(data) end)

    for nth <- 1..queries do
      data = setup.()
      result = change_after(nth, fn -> change.(data) end, fn -> fun.(data) end)
      %{nth: nth, data: data, result: result, again: fun.(data)}
    end
  end

  defp change_after(nth, change, fun) do
    seen = :counters.new(1, [])
    handler_id = "w3287-change-#{System.unique_integer([:positive])}"

    handler = fn _event, _measurements, _metadata, _config ->
      :counters.add(seen, 1, 1)
      if :counters.get(seen, 1) == nth, do: change.()
    end

    :telemetry.attach(handler_id, [:kanban, :repo, :query], handler, nil)

    try do
      result = fun.()
      assert :counters.get(seen, 1) >= nth, "the change never came"
      result
    after
      # A handler that raised has been detached by now.
      assert :ok == :telemetry.detach(handler_id)
    end
  end

  defp delete(%{id: id}), do: Task |> where([t], t.id == ^id) |> Repo.delete_all()

  defp delete_access(user, board),
    do: BoardUser |> where(user_id: ^user.id, board_id: ^board.id) |> Repo.delete_all()

  defp give_access(user, board),
    do: Repo.insert!(%BoardUser{board_id: board.id, user_id: user.id, access: :read_only})

  @card_keys ~w(failed goal hooks live_reporting log source steps target task user_wait
                via waiting_since)a
  @task_keys ~w(assigned_to_id board_id claim_expires_at claimed_at column complexity completed_at id identifier
                key_file_count needs_review title status)a

  defp assert_whole(card) do
    assert card |> Map.keys() |> Enum.sort() == @card_keys
    assert card.task |> Map.keys() |> Enum.sort() == Enum.sort(@task_keys)
    assert is_nil(card.goal) or match?(%{identifier: _, title: _}, card.goal)
    # A target is shown with its goal and its status, or not at all.
    assert is_nil(card.target) or (card.goal != nil and is_atom(card.target.status))
  end

  describe "the header's totals" do
    defp totals(panel), do: Map.take(panel.header, [:today, :last_7d, :success_rate])

    test "An idle agent with no completed task opens a panel with zero totals and no success rate",
         ctx do
      {:ok, _} =
        ctx.cols["Ready"] |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Writer"})

      sets = LiveRoster.fetch(ctx.scope)
      [writer] = sets |> LiveRoster.agents("Etc/UTC") |> Enum.filter(&(&1.name == "Writer"))

      assert {:ok, panel} =
               LivePanel.build(ctx.scope, {"Writer", writer.owner_key}, sets: sets)

      assert panel.header.status == :idle
      assert panel.cards == []
      assert totals(panel) == %{today: 0, last_7d: 0, success_rate: nil}
    end

    test "are the ones of the agent's roster card", ctx do
      now = DateTime.utc_now(:second)

      for {status, days} <- [approved: 0, approved: 3, rejected: 3, approved: 20] do
        complete(ctx, claim(ctx),
          completed_at: DateTime.add(now, -days, :day),
          review_status: status
        )
      end

      claim(ctx)
      panel = build!(ctx, timezone: "Etc/UTC")

      assert totals(panel) == %{today: 1, last_7d: 3, success_rate: 0.75}
    end
  end

  describe "build/3" do
    test "LivePanel.build returns header, cards and earlier tasks for a visible agent", ctx do
      goal = goal(ctx, %{title: "The goal"})
      target = target_for(ctx, goal, %{name: "The target"})

      task =
        claim(ctx,
          attrs: %{
            title: "Held",
            parent_id: goal.id,
            complexity: :large,
            key_files: [
              %{file_path: "lib/a.ex", note: "one", position: 0},
              %{file_path: "lib/b.ex", note: "two", position: 1}
            ]
          }
        )

      report(ctx, task, [{"before_doing", "finished"}, {"explorer", "started"}], %{
        "plugin" => "stride",
        "version" => "1.99.0"
      })

      earlier = claim(ctx, attrs: %{title: "Earlier"})
      complete(ctx, earlier, time_spent_minutes: 47)

      assert %{header: header, cards: [card], last_completed: nil, earlier_today: [past]} =
               build!(ctx)

      assert %{
               name: @agent,
               plugin: "stride",
               plugin_version: "1.99.0",
               status: :working,
               stuck: false,
               failed: false
             } = header

      assert header.owner_key == to_string(ctx.owner.id)
      assert header.owner.id == ctx.owner.id
      assert DateTime.diff(DateTime.utc_now(), header.last_signal_at) < 60

      assert %{title: "Held", column: "Doing", complexity: :large, key_file_count: 2} = card.task
      assert card.task.identifier == task.identifier
      # A report in a later second than the claim extends it.
      assert card.task.claim_expires_at == fresh(task).claim_expires_at
      assert DateTime.truncate(card.task.claimed_at, :second) == task.claimed_at

      assert card.task.board_id == ctx.board.id
      assert card.task.assigned_to_id == ctx.owner.id

      assert card.goal == %{
               id: goal.id,
               board_id: ctx.board.id,
               identifier: goal.identifier,
               title: "The goal"
             }

      assert %{name: "The target", status: status} = card.target
      assert card.target.id == target.id

      assert [status] ==
               for(
                 %{target: %{id: id}} = s <- Targets.list_targets_with_status(ctx.scope),
                 id == target.id,
                 do: s.status
               )

      assert %{"before_doing" => :done, "explorer" => :current} = statuses(card)
      assert [%{hook: "before_doing", state: "finished", running: false}] = card.hooks
      assert Enum.map(card.log, & &1.step) == ["before_doing", "explorer"]
      assert %{source: :events, live_reporting: true, failed: false, via: nil} = card

      assert %{title: "Earlier", time_spent_minutes: 47} = past
    end

    test "LivePanel.build gives two cards to an agent holding two tasks", ctx do
      first = claim(ctx)
      second = claim(ctx)
      report(ctx, first, [{"before_doing", "finished"}, {"explorer", "started"}])
      report(ctx, second, [{"planner", "started"}])

      assert %{cards: [_, _] = cards} = build!(ctx)
      by_id = Map.new(cards, &{&1.task.id, &1})

      assert %{"explorer" => :current, "planner" => :pending} = statuses(by_id[first.id])
      assert [%{hook: "before_doing"}] = by_id[first.id].hooks
      assert Enum.map(by_id[first.id].log, & &1.step) == ["before_doing", "explorer"]

      assert %{"planner" => :current} = statuses(by_id[second.id])
      assert by_id[second.id].hooks == []
      assert Enum.map(by_id[second.id].log, & &1.task_id) == [second.id]
    end

    test "LivePanel.build with no current task returns the last completed task", ctx do
      older = claim(ctx)
      newer = claim(ctx)

      report(ctx, newer, [{"explorer", "started"}], %{"plugin" => "stride", "version" => "1.98.0"})

      complete(ctx, older, completed_at: minutes_ago(90) |> DateTime.truncate(:second))
      done = complete(ctx, newer)

      assert %{cards: [], last_completed: last, header: header} = build!(ctx)
      assert last.identifier == newer.identifier
      assert last.completed_at == done.completed_at
      assert %{status: :idle, plugin: "stride", plugin_version: "1.98.0"} = header
    end

    test "LivePanel.build after the viewer loses board access returns :not_found", ctx do
      viewer = user_fixture()
      scope = Scope.for_user(viewer)
      claim(ctx)

      assert LivePanel.build(scope, ctx.id) == :not_found

      Repo.insert!(%BoardUser{board_id: ctx.board.id, user_id: viewer.id, access: :read_only})
      assert {:ok, %{cards: [_]}} = LivePanel.build(scope, ctx.id)

      BoardUser |> where(user_id: ^viewer.id) |> Repo.delete_all()
      assert LivePanel.build(scope, ctx.id) == :not_found
    end

    test "LivePanel.build returns :not_found for an agent on a board the viewer cannot see",
         ctx do
      claim(ctx)
      stranger = Scope.for_user(user_fixture())

      assert LivePanel.build(stranger, ctx.id) == :not_found
      assert LivePanel.build(stranger, {"No Such Agent", "none"}) == :not_found
    end

    test "a scope with no user sees nothing, not every board", ctx do
      claim(ctx)

      for scope <- [nil, %Scope{user: nil}] do
        assert LivePanel.build(scope, ctx.id) == :not_found
      end
    end

    test "the same name under another owner is another agent", ctx do
      claim(ctx)

      assert LivePanel.build(ctx.scope, {@agent, "none"}) == :not_found
      assert LivePanel.build(ctx.scope, {@agent, "#{ctx.owner.id + 1}"}) == :not_found
    end

    test "a subagent's task is on its parent's panel, and its own name is not found", ctx do
      claim(ctx, agent: "#{@agent} (stride:task-runner)")

      assert %{cards: [%{via: "stride:task-runner"}], header: %{via: ["stride:task-runner"]}} =
               build!(ctx)

      {_name, owner_key} = ctx.id
      subagent = {"#{@agent} (stride:task-runner)", owner_key}
      assert LivePanel.build(ctx.scope, subagent) == :not_found
    end

    test "a dormant agent has no panel, and its past task can still be replayed", ctx do
      task = claim(ctx)
      complete(ctx, task)
      old = DateTime.utc_now(:second) |> DateTime.add(-30, :day)

      set(task,
        completed_at: old,
        claimed_at: old,
        last_signal_at: nil,
        updated_at: DateTime.to_naive(old),
        inserted_at: DateTime.to_naive(old)
      )

      Repo.update_all(TaskClaim, set: [claimed_at: DateTime.add(old, 0, :microsecond)])

      assert LivePanel.build(ctx.scope, ctx.id) == :not_found
      assert {:ok, _card} = LivePanel.replay(ctx.scope, ctx.id, task.id)
    end

    test "an agent with only a session between tasks has a panel with no card", ctx do
      ctx.owner
      |> session_token_fixture(ctx.board)
      |> live_session_fixture(%{agent_name: @agent, activity: "after_goal"})

      assert %{cards: [], last_completed: nil, earlier_today: [], header: header} = build!(ctx)
      assert [%{activity: "after_goal", last_signal_at: at}] = header.between_tasks
      assert header.last_signal_at == at
      assert header.plugin == nil
    end

    test "the cards are the roster's current tasks, in its order", ctx do
      for _ <- 1..3, do: claim(ctx)
      review = claim(ctx)

      set(review,
        column_id: ctx.cols["Review"].id,
        review_requested_at: DateTime.utc_now(:second)
      )

      [agent] = ctx.scope |> LiveRoster.fetch() |> LiveRoster.agents("Etc/UTC")
      cards = build!(ctx).cards

      assert Enum.map(cards, & &1.task.identifier) ==
               Enum.map(agent.current_tasks, & &1.identifier)

      assert Enum.map(cards, &{&1.live_reporting, &1.waiting_since, &1.failed}) ==
               Enum.map(agent.current_tasks, &{&1.live_reporting, &1.waiting_since, &1.failed})

      assert %DateTime{} = List.last(cards).waiting_since
    end

    test "a goal the viewer cannot see leaves the goal and its target out", ctx do
      other = user_fixture()
      other_board = ai_optimized_board_fixture(other)
      [column | _] = Columns.list_columns(other_board)
      hidden = task_fixture(column, %{type: :goal, title: "Hidden goal"})
      target = delivery_target_fixture(other, %{name: "Hidden target"})
      set(hidden, target_id: target.id)

      task = claim(ctx)
      set(task, parent_id: hidden.id)

      assert %{cards: [%{goal: nil, target: nil}] = cards} = build!(ctx)
      refute inspect(cards) =~ "Hidden"
    end

    test "an archived target, and a goal with none, show no target", ctx do
      archived = goal(ctx)
      target = target_for(ctx, archived)

      target |> Ecto.Changeset.change(archived_at: DateTime.utc_now()) |> Repo.update!()

      first = claim(ctx, attrs: %{parent_id: archived.id})
      second = claim(ctx, attrs: %{parent_id: goal(ctx).id})

      cards = Map.new(build!(ctx).cards, &{&1.task.id, &1})
      assert %{goal: %{}, target: nil} = cards[first.id]
      assert %{goal: %{}, target: nil} = cards[second.id]
    end

    test "a card shows only its own claim's events", ctx do
      task = claim(ctx, agent: "Somebody Else")

      activity_event_fixture(task, %{
        step: "after_doing",
        state: "failed",
        attempt: 1,
        reason: nil,
        reason_code: nil,
        client_plugin: "other",
        client_version: "0.1",
        occurred_at: minutes_ago(50)
      })

      set(task, column_id: ctx.cols["Ready"].id, status: :open, claimed_at: nil)
      task = claim_again(ctx, task, @agent, ctx.owner)
      move_claims(task, [minutes_ago(60), minutes_ago(10)])

      assert %{cards: [%{hooks: [], log: [], failed: false}], header: %{plugin: nil}} =
               build!(ctx)
    end

    test "a card leaves out an earlier claim's event that a clock ahead dated after its own",
         ctx do
      task = claim(ctx, agent: "Somebody Else")
      report_ahead(ctx, task, "after_doing", "failed", %{"client" => %{"plugin" => "other"}})
      {:ok, _} = task |> fresh() |> Tasks.unclaim_task(ctx.owner, nil)
      task = claim_again(ctx, task, @agent, ctx.owner)

      assert %{cards: [%{hooks: [], log: [], failed: false}], header: %{plugin: nil}} =
               panel = build!(ctx)

      Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{ctx.board.id}")
      report_ahead(ctx, task, "before_doing", "finished")
      assert_received {:agent_activity, payload}

      # Both events are in what the panel holds, and only the new claim's is shown.
      assert %{cards: [%{hooks: [%{hook: "before_doing"}], log: [%{step: "before_doing"}]}]} =
               LivePanel.apply_events(panel, [payload])
    end

    test "an earlier claim's outcome that a clock ahead dated never replaces a new result", ctx do
      task = claim(ctx, agent: "Somebody Else")
      report_ahead(ctx, task, "after_doing", "failed")
      {:ok, _} = task |> fresh() |> Tasks.unclaim_task(ctx.owner, nil)
      task = claim_again(ctx, task, @agent, ctx.owner)
      panel = build!(ctx)

      Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{ctx.board.id}")
      report_ahead(ctx, task, "after_doing", "finished")
      assert_received {:agent_activity, payload}

      assert %{cards: [%{hooks: [%{hook: "after_doing", state: "finished"}]}]} =
               LivePanel.apply_events(panel, [%{payload | source: "result_payload"}])
    end

    # An event the agent's clock dates four minutes from now.
    defp report_ahead(ctx, task, step, state, params \\ %{}) do
      at = DateTime.utc_now() |> DateTime.add(4, :minute) |> DateTime.to_iso8601()
      event = %{"step" => step, "state" => state, "at" => at}

      params =
        Map.merge(params, %{
          "claim_id" => task.claim_id,
          "agent_name" => @agent,
          "events" => [event]
        })

      {:ok, _} = AgentActivity.record_events(ctx.scope, fresh(task), params)
    end

    test "a task held without a claim has an empty card", ctx do
      task = task_fixture(ctx.cols["Doing"], %{created_by_agent: @agent})
      set(task, created_by_id: ctx.owner.id, status: :in_progress)
      activity_event_fixture(task)

      assert %{cards: [card]} = build!(ctx)
      assert %{steps: [], hooks: [], log: [], via: nil} = card
      assert card.task.claimed_at == nil
    end

    test "a legacy agent's task in Review is filled from workflow_steps", ctx do
      task = claim(ctx)

      set(task,
        column_id: ctx.cols["Review"].id,
        needs_review: true,
        review_requested_at: DateTime.utc_now(:second),
        workflow_steps: [%{"name" => "explorer", "dispatched" => true, "duration_ms" => 9}]
      )

      assert %{cards: [card]} = build!(ctx)
      assert %{source: :workflow_steps, live_reporting: false} = card
      assert %{"explorer" => :done, "review_gate" => :current} = statuses(card)
    end

    test "a failed hook fails the card and the header, with the command as stored", ctx do
      task = claim(ctx)

      activity_event_fixture(task, %{
        step: "after_doing",
        state: "failed",
        attempt: 1,
        reason: "exit 1",
        reason_code: nil,
        failed_command: "mix test [REDACTED]",
        occurred_at: DateTime.utc_now()
      })

      assert %{header: %{failed: true}, cards: [%{failed: true} = card]} = build!(ctx)
      assert [%{state: "failed", failed_command: "mix test [REDACTED]"}] = card.hooks
    end

    test "the header carries the agent's signal: nil for a claim with no heartbeat", ctx do
      claim(ctx)

      assert %{header: %{signal: nil, stuck: false, failed: false}} = build!(ctx)
    end

    test "the header's signal is the light of a heartbeating claim", ctx do
      for {seconds, light} <- [{60, :active}, {600, :quiet}, {2700, :silent}] do
        task = claim(ctx, attrs: %{title: "Held #{seconds}"})

        set(task,
          claimed_at: minutes_ago(180) |> DateTime.truncate(:second),
          last_signal_at: DateTime.add(DateTime.utc_now(), -seconds, :second)
        )

        assert %{header: %{signal: ^light}} = build!(ctx)

        complete(ctx, task)
      end
    end

    test "the header's signal is Failed for a failed hook on a heartbeating claim", ctx do
      task = claim(ctx)

      set(task,
        claimed_at: minutes_ago(180) |> DateTime.truncate(:second),
        last_signal_at: DateTime.add(DateTime.utc_now(), -60, :second)
      )

      activity_event_fixture(task, %{
        step: "after_doing",
        state: "failed",
        attempt: 1,
        reason: "exit 1",
        reason_code: nil,
        failed_command: "mix test",
        occurred_at: DateTime.utc_now()
      })

      assert %{header: %{signal: :failed, failed: true}} = build!(ctx)
    end

    # Edge case: one agent with a waiting task and a working one.
    test "only the card of the task whose agent waits carries the wait", ctx do
      waiting = claim(ctx, attrs: %{title: "Asks"})
      working = claim(ctx, attrs: %{title: "Works"})
      started_at = DateTime.add(DateTime.utc_now(), -240)
      set(waiting, user_wait_kind: :permission, user_wait_started_at: started_at)

      assert %{header: %{signal: :waiting_for_you}, cards: cards} = build!(ctx)

      assert Map.new(cards, &{&1.task.id, &1.user_wait}) == %{
               waiting.id => %{kind: :permission, started_at: started_at},
               working.id => nil
             }
    end

    test "a wait whose claim ran out is on no card, on a load and on a refresh", ctx do
      task = claim(ctx)
      set(task, user_wait_kind: :question, user_wait_started_at: DateTime.utc_now())
      panel = build!(ctx)
      assert [%{user_wait: %{kind: :question}}] = panel.cards

      set(task, claim_expires_at: :second |> DateTime.utc_now() |> DateTime.add(-5))
      assert %{cards: [%{user_wait: nil}]} = build!(ctx)

      ran_out = fn rows -> Enum.map(rows, &%{&1 | claim_expires_at: ~U[2026-01-01 00:00:00Z]}) end

      aged = update_in(panel.source.sets, &%{&1 | roster_tasks: ran_out.(&1.roster_tasks)})
      assert %{cards: [%{user_wait: nil}]} = LivePanel.refresh(aged)
    end

    test "a failed hook on a claim with no heartbeat leaves the header's signal nil", ctx do
      task = claim(ctx)

      activity_event_fixture(task, %{
        step: "after_doing",
        state: "failed",
        attempt: 1,
        reason: "exit 1",
        reason_code: nil,
        failed_command: "mix test",
        occurred_at: DateTime.utc_now()
      })

      assert %{header: %{signal: nil, failed: true}} = build!(ctx)
    end

    test "a legacy claim past the stuck threshold is stuck with a nil signal", ctx do
      task = claim(ctx)
      old = 120 |> minutes_ago() |> DateTime.truncate(:second)
      set(task, claimed_at: old, last_signal_at: nil, updated_at: DateTime.to_naive(old))

      assert %{header: %{stuck: true, signal: nil}} = build!(ctx)
    end

    test "earlier_today follows the viewer's time zone and leaves held tasks out", ctx do
      zone = "Pacific/Auckland"
      midnight = zone |> Timezone.local_today() |> Timezone.start_of_local_day(zone)
      today = claim(ctx)
      yesterday = claim(ctx)
      held = claim(ctx)
      complete(ctx, today, completed_at: DateTime.truncate(midnight, :second))

      complete(ctx, yesterday,
        completed_at: midnight |> DateTime.add(-1) |> DateTime.truncate(:second)
      )

      # Submitted once and sent back: in Doing with its old completion.
      set(held,
        completed_at: DateTime.utc_now(:second),
        completed_by_agent: @agent,
        completed_by_id: ctx.owner.id
      )

      panel = build!(ctx, timezone: zone)
      assert Enum.map(panel.earlier_today, & &1.id) == [today.id]
      assert Enum.map(panel.cards, & &1.task.id) == [held.id]
    end

    test "a task reopened in Ready is not an earlier task", ctx do
      claim(ctx)
      reopened = claim(ctx)

      complete(ctx, reopened,
        status: :open,
        column_id: ctx.cols["Ready"].id,
        claimed_by_agent: nil
      )

      assert build!(ctx).earlier_today == []
    end

    test "a deleted goal or task between two builds is just gone", ctx do
      goal = goal(ctx)
      kept = claim(ctx, attrs: %{parent_id: goal.id})
      deleted = claim(ctx)
      assert [_, _] = build!(ctx).cards

      set(kept, parent_id: nil)
      Task |> where([t], t.id in ^[goal.id, deleted.id]) |> Repo.delete_all()

      assert [%{goal: nil, target: nil} = card] = build!(ctx).cards
      assert card.task.id == kept.id
    end

    test "LivePanel.build query count stays flat from one to three current tasks", ctx do
      hold = fn ->
        goal = goal(ctx)
        target_for(ctx, goal)
        task = claim(ctx, attrs: %{parent_id: goal.id})
        report(ctx, task, [{"after_doing", "started"}])
      end

      hold.()
      {one, one_count} = count_queries(fn -> build!(ctx) end)
      hold.()
      hold.()
      {three, three_count} = count_queries(fn -> build!(ctx) end)

      assert [%{target: %{status: _}}] = one.cards
      assert length(three.cards) == 3
      assert Enum.all?(three.cards, &(&1.target && &1.log != []))
      assert three_count == one_count
      assert three_count <= 18
    end
  end

  describe "following" do
    test "LivePanel build loads the following flag", ctx do
      claim(ctx)
      {_name, owner_key} = ctx.id

      # Neither another viewer's follow nor another owner's agent counts.
      for {user, key} <- [{user_fixture(), owner_key}, {ctx.owner, "none"}],
          do: Repo.insert!(%AgentFollow{user_id: user.id, agent_name: @agent, owner_key: key})

      refute build!(ctx).following

      assert :ok = AgentFollows.follow(ctx.scope, ctx.id)
      assert build!(ctx).following

      assert :ok = AgentFollows.unfollow(ctx.scope, ctx.id)
      refute build!(ctx).following
    end

    test "put_following changes the flag alone, and a tick or a release keeps it", ctx do
      task = claim(ctx)
      panel = build!(ctx)
      {followed, queries} = count_queries(fn -> LivePanel.put_following(panel, true) end)

      assert queries == 0
      assert followed.following
      assert Map.drop(followed, [:following, :source]) == Map.drop(panel, [:following, :source])

      assert LivePanel.refresh(followed).following
      assert LivePanel.release(followed, task.id).following

      refute followed
             |> LivePanel.put_following(false)
             |> LivePanel.refresh()
             |> Map.get(:following)
    end
  end

  describe "build/3 with the roster's :sets" do
    test "builds the panel a build without them does, and reads the roster no more", ctx do
      claim(ctx)
      claim(ctx)
      sets = LiveRoster.fetch(ctx.scope)

      assert build!(ctx, sets: sets) == build!(ctx)

      {_sets, fetch} = count_queries(fn -> LiveRoster.fetch(ctx.scope) end)
      {_panel, with_sets} = count_queries(fn -> build!(ctx, sets: sets) end)
      {_panel, without} = count_queries(fn -> build!(ctx) end)
      assert without == with_sets + fetch
    end

    test "covers one board when the sets do", ctx do
      claim(ctx)
      second = ai_optimized_board_fixture(ctx.owner)
      cols = second |> Columns.list_columns() |> Map.new(&{&1.name, &1})
      there = claim(%{ctx | board: second, cols: cols})

      panel = build!(ctx, sets: LiveRoster.fetch(ctx.scope, second.id))
      assert Enum.map(panel.cards, & &1.task.id) == [there.id]
      assert length(build!(ctx).cards) == 2
    end

    test "is :not_found for an agent the sets do not hold", ctx do
      claim(ctx)
      empty = ai_optimized_board_fixture(ctx.owner)

      assert LivePanel.build(ctx.scope, ctx.id, sets: LiveRoster.empty()) == :not_found

      sets = LiveRoster.fetch(ctx.scope, empty.id)
      assert LivePanel.build(ctx.scope, ctx.id, sets: sets) == :not_found
    end
  end

  describe "every surface reads the same map" do
    test "two builds and a replay agree on a card in every state a held task can be in", ctx do
      goal = goal(ctx)
      target_for(ctx, goal)
      held = fn -> claim(ctx, attrs: %{parent_id: goal.id}) end

      submit = fn task, fields ->
        set(
          task,
          [
            column_id: ctx.cols["Review"].id,
            position: task.id,
            needs_review: true,
            review_requested_at: DateTime.utc_now(:second)
          ] ++ fields
        )
      end

      legacy = [workflow_steps: [%{"name" => "reviewer", "dispatched" => true}]]

      states = %{
        claimed: held.(),
        reporting: held.() |> tap(&report(ctx, &1, [{"explorer", "started"}])),
        failed: held.() |> tap(&report(ctx, &1, [{"after_doing", "failed"}])),
        in_review: held.() |> tap(&submit.(&1, [])),
        legacy_in_review: held.() |> tap(&submit.(&1, legacy)),
        subagent: claim(ctx, agent: "#{@agent} (stride:task-runner)"),
        # An older plugin, which sends a heartbeat and no events.
        heartbeat: held.() |> tap(&set(&1, last_signal_at: DateTime.add(DateTime.utc_now(), 5)))
      }

      inline = build!(ctx)
      assert build!(ctx) == inline
      assert length(inline.cards) == map_size(states)

      for {state, task} <- states do
        card = Enum.find(inline.cards, &(&1.task.id == task.id))
        assert_whole(card)
        assert {:ok, replayed} = LivePanel.replay(ctx.scope, ctx.id, task.id)

        assert card.live_reporting == state in [:reporting, :failed, :heartbeat]

        # How long a task has waited is the roster's, so a replay has none.
        assert replayed.waiting_since == nil

        for {key, value} <- card, key != :waiting_since do
          assert {state, key, Map.fetch!(replayed, key)} == {state, key, value}
        end
      end
    end

    test "a held task that lost its assignee reports nothing on any surface", ctx do
      task = claim(ctx)
      report(ctx, task, [{"explorer", "started"}, {"after_doing", "failed"}])
      # A report in a later second than the claim would count as a heartbeat.
      set(task, assigned_to_id: nil, last_signal_at: task.claimed_at)
      id = {@agent, "none"}

      [agent] = ctx.scope |> LiveRoster.fetch() |> LiveRoster.agents("Etc/UTC")
      assert %{failed: false, current_tasks: [%{step: nil, last_hook_outcome: nil}]} = agent

      assert {:ok, %{header: %{failed: false}, cards: [card]}} = LivePanel.build(ctx.scope, id)
      assert %{failed: false, hooks: [], log: [], live_reporting: false} = card
      assert card.task.claimed_at
      refute Enum.any?(card.steps, &(&1.status in [:current, :failed]))
      assert LivePanel.replay(ctx.scope, id, task.id) == {:ok, card}
    end

    test "a task held without a claim names the subagent that holds it", ctx do
      subagent = "#{@agent} (stride:task-explorer)"

      created =
        task_fixture(ctx.cols["Doing"], %{
          created_by_id: ctx.owner.id,
          created_by_agent: subagent
        })

      completed = task_fixture(ctx.cols["Review"], %{created_by_id: ctx.owner.id})
      set(completed, completed_by_agent: subagent, completed_by_id: ctx.owner.id)

      assert %{header: %{via: ["stride:task-explorer"]}, cards: cards} = build!(ctx)

      assert Enum.map(cards, &{&1.task.id, &1.via}) == [
               {created.id, "stride:task-explorer"},
               {completed.id, "stride:task-explorer"}
             ]

      assert {:ok, %{via: "stride:task-explorer"}} =
               LivePanel.replay(ctx.scope, ctx.id, completed.id)
    end

    test "a step known only from a hook payload counts as live, as on the roster", ctx do
      task = claim(ctx, attrs: %{needs_review: true})

      activity_event_fixture(task, %{
        step: "before_review",
        state: "finished",
        source: "result_payload",
        reason: nil,
        reason_code: nil
      })

      [agent] = ctx.scope |> LiveRoster.fetch() |> LiveRoster.agents("Etc/UTC")
      assert [%{step: "review_gate", live_reporting: true}] = agent.current_tasks

      assert %{cards: [card]} = build!(ctx)
      assert %{"review_gate" => :current} = statuses(card)
      assert card.live_reporting
      assert {:ok, %{live_reporting: true}} = LivePanel.replay(ctx.scope, ctx.id, task.id)
    end

    test "the replay of a completed task keeps the map its card had", ctx do
      goal = goal(ctx)
      target_for(ctx, goal)
      task = claim(ctx, attrs: %{parent_id: goal.id})
      report(ctx, task, [{"before_doing", "finished"}, {"explorer", "finished"}])
      assert %{cards: [card]} = build!(ctx)

      complete(ctx, task)
      assert {:ok, past} = LivePanel.replay(ctx.scope, ctx.id, task.id)
      assert_whole(past)

      same = [:goal, :target, :via, :log, :hooks, :source, :live_reporting, :failed]
      assert Map.take(past, same) == Map.take(card, same)
      assert Enum.map(past.steps, & &1.name) == Enum.map(card.steps, & &1.name)
    end

    test "an agent's key leads to its panel and its replay, whatever its name holds", ctx do
      for name <- ["Claude: a/b", "Agente Ñandú 東京 🤖", String.duplicate("n", 255)] do
        task = claim(ctx, agent: name)
        [agent] = ctx.scope |> LiveRoster.fetch() |> LiveRoster.agents("Etc/UTC") |> named(name)

        key = AgentKey.encode({agent.name, agent.owner_key})
        assert {:ok, id} = AgentKey.decode(key)
        assert {:ok, %{header: %{name: ^name}, cards: [card]}} = LivePanel.build(ctx.scope, id)
        assert card.task.id == task.id
        assert {:ok, %{task: replayed}} = LivePanel.replay(ctx.scope, id, task.id)
        assert replayed == card.task
      end
    end

    defp named(agents, name), do: Enum.filter(agents, &(&1.name == name))
  end

  describe "a viewer whose rights change" do
    setup ctx do
      viewer = user_fixture()
      give_access(viewer, ctx.board)
      %{viewer: viewer, viewer_scope: Scope.for_user(viewer)}
    end

    test "a replay follows the viewer's access to the board", ctx do
      task = claim(ctx)
      complete(ctx, task)

      assert {:ok, card} = LivePanel.replay(ctx.viewer_scope, ctx.id, task.id)
      delete_access(ctx.viewer, ctx.board)
      assert LivePanel.replay(ctx.viewer_scope, ctx.id, task.id) == :not_found

      give_access(ctx.viewer, ctx.board)
      assert LivePanel.replay(ctx.viewer_scope, ctx.id, task.id) == {:ok, card}
    end

    test "losing one of an agent's two boards takes only that board's work away", ctx do
      other = other_board(ctx)
      give_access(ctx.viewer, other.board)

      kept = claim(ctx, attrs: %{title: "Kept"})
      lost = claim(other, attrs: %{title: "Lost"})
      report(other, lost, [{"explorer", "started"}], %{"plugin" => "lost", "version" => "9"})
      lost_past = claim(other, attrs: %{title: "Lost past"})
      complete(other, lost_past)

      {:ok, before} = LivePanel.build(ctx.viewer_scope, ctx.id)
      assert %{cards: [_, _], earlier_today: [_], header: %{plugin: "lost"}} = before

      delete_access(ctx.viewer, other.board)

      {:ok, panel} = LivePanel.build(ctx.viewer_scope, ctx.id)
      assert %{cards: [card], earlier_today: [], header: %{plugin: nil}} = panel
      assert card.task.id == kept.id
      refute inspect(panel) =~ "Lost"
      refute inspect(panel) =~ "lost"

      for task <- [lost, lost_past] do
        assert LivePanel.replay(ctx.viewer_scope, ctx.id, task.id) == :not_found
      end
    end

    test "a goal and its target go when the viewer can no longer see the goal's board", ctx do
      other = other_board(ctx)
      give_access(ctx.viewer, other.board)
      goal = goal(other, %{title: "Their goal"})
      target_for(other, goal, %{name: "Their target"})

      task = claim(ctx)
      set(task, parent_id: goal.id)

      read = fn ->
        {:ok, %{cards: [card]}} = LivePanel.build(ctx.viewer_scope, ctx.id)
        {:ok, replayed} = LivePanel.replay(ctx.viewer_scope, ctx.id, task.id)
        [card, replayed]
      end

      for card <- read.() do
        assert %{goal: %{title: "Their goal"}, target: %{name: "Their target"}} = card
      end

      delete_access(ctx.viewer, other.board)

      for card <- read.() do
        assert card.task.id == task.id
        assert %{goal: nil, target: nil} = card
        refute inspect(card) =~ "Their"
      end
    end

    test "access lost at any point of a build or a replay shows nothing it should not", ctx do
      goal = goal(ctx)
      target_for(ctx, goal)
      task = claim(ctx, attrs: %{parent_id: goal.id})

      setup = fn ->
        delete_access(ctx.viewer, ctx.board)
        give_access(ctx.viewer, ctx.board)
      end

      lose = fn _access -> delete_access(ctx.viewer, ctx.board) end

      for {build_or_replay, read} <- [
            build: fn _access -> LivePanel.build(ctx.viewer_scope, ctx.id) end,
            replay: fn _access -> LivePanel.replay(ctx.viewer_scope, ctx.id, task.id) end
          ] do
        for run <- with_change_after_each_query(setup, read, lose) do
          case run.result do
            :not_found -> :ok
            {:ok, %{cards: cards}} -> Enum.each(cards, &assert_whole/1)
            {:ok, card} -> assert_whole(card)
          end

          assert run.again == :not_found, "#{build_or_replay} after query #{run.nth}"
        end
      end
    end

    defp other_board(ctx) do
      board = ai_optimized_board_fixture(ctx.owner)
      cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
      %{ctx | board: board, cols: cols}
    end
  end

  describe "a task or goal deleted while the panel is built" do
    setup ctx do
      column_ids = for {_name, column} <- ctx.cols, do: column.id

      setup = fn ->
        Task
        |> where([t], t.column_id in ^column_ids)
        |> Repo.delete_all()

        goal = goal(ctx)
        target = target_for(ctx, goal)
        task = claim(ctx, attrs: %{parent_id: goal.id})
        report(ctx, task, [{"explorer", "started"}])
        %{goal: goal, target: target, task: task, other: claim(ctx)}
      end

      %{setup: setup}
    end

    test "a deleted task leaves a whole panel without it", ctx do
      runs =
        with_change_after_each_query(
          ctx.setup,
          fn _data -> LivePanel.build(ctx.scope, ctx.id) end,
          &delete(&1.task)
        )

      for %{nth: nth, data: data, result: result, again: again} <- runs do
        assert {:ok, %{cards: [_]}} = again
        assert {:ok, %{cards: cards}} = result, "after query #{nth}"
        Enum.each(cards, &assert_whole/1)
        ids = Enum.map(cards, & &1.task.id)
        # The other task's card is there whenever the deletion comes.
        assert data.other.id in ids
        assert ids -- [data.task.id, data.other.id] == []
      end

      %{data: data, result: {:ok, first}} = hd(runs)
      assert length(runs) > 5
      assert Enum.map(first.cards, & &1.task.id) == [data.other.id]
    end

    test "a deleted goal leaves the task's card, without a goal or a target", ctx do
      runs =
        with_change_after_each_query(
          ctx.setup,
          fn _data -> LivePanel.build(ctx.scope, ctx.id) end,
          &delete(&1.goal)
        )

      cards =
        for %{nth: nth, data: data, result: result} <- runs do
          assert {:ok, %{cards: [_, _] = cards}} = result, "after query #{nth}"
          Enum.each(cards, &assert_whole/1)
          assert card = Enum.find(cards, &(&1.task.id == data.task.id))
          assert [%{step: "explorer"}] = card.log
          card
        end

      assert %{goal: nil, target: nil} = hd(cards)
      assert %{goal: %{}, target: %{}} = List.last(cards)
    end

    test "a target archived meanwhile leaves the goal without it", ctx do
      archive = fn data ->
        DeliveryTarget
        |> where(id: ^data.target.id)
        |> Repo.update_all(set: [archived_at: DateTime.utc_now(:second)])
      end

      for read <- [
            fn _data -> LivePanel.build(ctx.scope, ctx.id) end,
            fn data -> LivePanel.replay(ctx.scope, ctx.id, data.task.id) end
          ],
          run <- with_change_after_each_query(ctx.setup, read, archive) do
        for result <- [run.result, run.again] do
          card = card_of(result, run.data.task)
          assert_whole(card)
          assert card.goal.id == run.data.goal.id
        end

        assert card_of(run.again, run.data.task).target == nil
      end
    end

    defp card_of({:ok, %{cards: cards}}, task), do: Enum.find(cards, &(&1.task.id == task.id))
    defp card_of({:ok, card}, _task), do: card

    test "a replay of a deleted task is whole or not found", ctx do
      read = fn data -> LivePanel.replay(ctx.scope, ctx.id, data.task.id) end
      runs = with_change_after_each_query(ctx.setup, read, &delete(&1.task))

      for run <- runs do
        with {:ok, card} <- run.result, do: assert_whole(card)
        assert run.again == :not_found
      end

      assert %{result: :not_found} = hd(runs)
    end

    test "a replay of a task whose goal is deleted keeps the task", ctx do
      read = fn data -> LivePanel.replay(ctx.scope, ctx.id, data.task.id) end

      for run <- with_change_after_each_query(ctx.setup, read, &delete(&1.goal)) do
        assert {:ok, card} = run.result, "after query #{run.nth}"
        assert_whole(card)
        assert card.task.id == run.data.task.id
        assert {:ok, %{goal: nil, target: nil}} = run.again
      end
    end
  end

  describe "a task whose events are past retention" do
    @steps [
      %{"name" => "explorer", "dispatched" => true, "duration_ms" => 1_200},
      %{"name" => "planner", "dispatched" => false, "reason" => "small"},
      %{"name" => "implementation", "dispatched" => true, "duration_ms" => 9_000},
      %{"name" => "reviewer", "dispatched" => true, "duration_ms" => 3_000}
    ]

    # A claim an hour long whose first reports were made 50 minutes ago and
    # the last 10 minutes ago.
    defp old_task(ctx, attrs) do
      task = claim(ctx)
      move_claims(task, [minutes_ago(60)])

      for {minutes, step, state} <- [
            {50, "before_doing", "finished"},
            {45, "explorer", "started"},
            {40, "explorer", "finished"},
            {10, "implementation", "started"},
            {10, "after_doing", "failed"}
          ] do
        activity_event_fixture(task, %{
          step: step,
          state: state,
          reason: nil,
          reason_code: nil,
          occurred_at: minutes_ago(minutes)
        })
      end

      complete(ctx, task, attrs)
    end

    defp expire_before(minutes),
      do: ActivityEvent |> where([e], e.occurred_at < ^minutes_ago(minutes)) |> Repo.delete_all()

    test "partly expired events keep what they report and workflow_steps fill the rest", ctx do
      task = old_task(ctx, workflow_steps: @steps)
      expire_before(20)

      assert {:ok, card} = LivePanel.replay(ctx.scope, ctx.id, task.id)
      assert %{source: :events, live_reporting: true, failed: true} = card
      assert Enum.map(card.log, & &1.step) == ["implementation", "after_doing"]
      assert [%{hook: "after_doing", state: "failed"}] = card.hooks

      assert %{
               "explorer" => :done,
               "planner" => :skipped,
               "implementation" => :done,
               "reviewer" => :done,
               "after_doing" => :failed,
               "complete" => :done
             } = statuses(card)

      durations = Map.new(card.steps, &{&1.name, &1.duration_ms})
      assert %{"explorer" => 1_200, "reviewer" => 3_000} = durations
    end

    test "partly expired events with no workflow_steps claim nothing about the rest", ctx do
      task = old_task(ctx, workflow_steps: nil)
      expire_before(20)

      assert {:ok, card} = LivePanel.replay(ctx.scope, ctx.id, task.id)
      assert %{source: :events, live_reporting: true} = card
      assert %{"after_doing" => :failed, "complete" => :done} = statuses(card)
      assert Enum.all?(card.steps, &is_nil(&1.reason))
      refute Enum.any?(card.steps, &(&1.status in [:current, :skipped]))
      assert Enum.map(card.hooks, & &1.hook) == ["after_doing"]
    end

    test "wholly expired events leave the tracker to workflow_steps", ctx do
      task = old_task(ctx, workflow_steps: @steps)
      expire_before(0)

      assert {:ok, card} = LivePanel.replay(ctx.scope, ctx.id, task.id)
      assert %{source: :workflow_steps, live_reporting: false, failed: false} = card
      assert %{log: [], hooks: []} = card

      assert %{"explorer" => :done, "planner" => :skipped, "reviewer" => :done} = statuses(card)
      assert %{reason: "small"} = Enum.find(card.steps, &(&1.name == "planner"))
    end

    test "with neither events nor workflow_steps only the claim and completion show", ctx do
      for workflow_steps <- [nil, []] do
        task = old_task(ctx, workflow_steps: workflow_steps)
        expire_before(0)

        assert {:ok, card} = LivePanel.replay(ctx.scope, ctx.id, task.id)
        assert_whole(card)
        assert %{log: [], hooks: [], live_reporting: false, failed: false} = card

        assert for({name, :done} <- statuses(card), do: name) |> Enum.sort() ==
                 ["claim", "complete"]

        assert card.steps |> Enum.map(& &1.status) |> Enum.uniq() |> Enum.sort() ==
                 [:done, :pending]
      end
    end

    test "a held task whose early events expired keeps the claim and what is left", ctx do
      task = old_task(ctx, workflow_steps: nil)

      set(task,
        column_id: ctx.cols["Doing"].id,
        status: :in_progress,
        completed_at: nil,
        completed_by_agent: nil
      )

      expire_before(20)

      assert %{cards: [card]} = build!(ctx)
      assert DateTime.diff(DateTime.utc_now(), card.task.claimed_at, :minute) == 60
      assert Enum.map(card.log, & &1.step) == ["implementation", "after_doing"]
      assert {:ok, %{log: log}} = LivePanel.replay(ctx.scope, ctx.id, task.id)
      assert log == card.log
    end
  end

  describe "replay/4" do
    test "rebuilds a past task from its events, with nothing current", ctx do
      task = claim(ctx)
      report(ctx, task, [{"before_doing", "finished"}, {"explorer", "started"}])
      complete(ctx, task)

      assert {:ok, card} = LivePanel.replay(ctx.scope, ctx.id, task.id)
      assert card.task.id == task.id
      assert card.task.claim_expires_at == nil
      assert %{"explorer" => :done, "complete" => :done} = statuses(card)
      refute Enum.any?(card.steps, &(&1.status == :current))
      assert [%{hook: "before_doing"}] = card.hooks
      assert length(card.log) == 2
      assert %{source: :events, live_reporting: true} = card

      assert {:ok, ^card} = LivePanel.replay(ctx.scope, ctx.id, to_string(task.id))
    end

    test "has the same keys as a current card", ctx do
      task = claim(ctx)
      assert %{cards: [current]} = build!(ctx)
      assert {:ok, replayed} = LivePanel.replay(ctx.scope, ctx.id, task.id)

      assert Map.keys(replayed) == Map.keys(current)
      assert Map.keys(replayed.task) == Map.keys(current.task)
      assert replayed.steps == current.steps
      assert replayed.task == current.task
    end

    test "LivePanel.replay builds a legacy task from workflow_steps", ctx do
      task = claim(ctx)

      complete(ctx, task,
        workflow_steps: [
          %{"name" => "explorer", "dispatched" => true, "duration_ms" => 1_200},
          %{"name" => "planner", "dispatched" => false, "reason" => "small"}
        ]
      )

      assert {:ok, card} = LivePanel.replay(ctx.scope, ctx.id, task.id)
      assert %{source: :workflow_steps, live_reporting: false, hooks: [], log: []} = card
      assert %{"explorer" => :done, "planner" => :skipped} = statuses(card)
    end

    test "falls back to workflow_steps once retention has removed the events", ctx do
      task = claim(ctx)
      report(ctx, task, [{"explorer", "started"}])

      complete(ctx, task, workflow_steps: [%{"name" => "reviewer", "dispatched" => true}])
      assert {:ok, %{source: :events}} = LivePanel.replay(ctx.scope, ctx.id, task.id)

      Repo.delete_all(ActivityEvent)
      assert {:ok, card} = LivePanel.replay(ctx.scope, ctx.id, task.id)
      assert card.source == :workflow_steps
      assert %{"explorer" => :pending, "reviewer" => :done} = statuses(card)
    end

    test "LivePanel.replay returns :not_found for a task the agent never held", ctx do
      other = claim(ctx, agent: "Somebody Else")
      created = task_fixture(ctx.cols["Ready"], %{created_by_agent: @agent})
      set(created, created_by_id: ctx.owner.id)

      assert LivePanel.replay(ctx.scope, ctx.id, other.id) == :not_found
      assert LivePanel.replay(ctx.scope, ctx.id, created.id) == :not_found
    end

    test "a task on a board the viewer cannot see is :not_found", ctx do
      task = claim(ctx)
      complete(ctx, task)
      stranger = Scope.for_user(user_fixture())

      assert {:ok, _card} = LivePanel.replay(ctx.scope, ctx.id, task.id)

      for scope <- [stranger, nil, %Scope{user: nil}] do
        assert LivePanel.replay(scope, ctx.id, task.id) == :not_found
      end
    end

    test "ids that are not a task's are :not_found and never raise", ctx do
      goal = goal(ctx)

      for id <- [
            "abc",
            "1x",
            "",
            "-1",
            "0",
            " 1",
            0,
            -1,
            1.5,
            nil,
            %{},
            9_223_372_036_854_775_807,
            9_223_372_036_854_775_808,
            "9223372036854775808",
            String.duplicate("9", 30),
            goal.id
          ] do
        assert LivePanel.replay(ctx.scope, ctx.id, id) == :not_found
      end
    end

    test "each of two agents that claimed a task replays its own claim", ctx do
      other = user_fixture()
      Repo.insert!(%BoardUser{board_id: ctx.board.id, user_id: other.id, access: :modify})

      task = claim(ctx)

      set(task,
        column_id: ctx.cols["Ready"].id,
        status: :open,
        claimed_at: nil,
        assigned_to_id: nil
      )

      task = claim_again(ctx, task, "Second", other)
      move_claims(task, [minutes_ago(60), minutes_ago(20)])

      event = fn minutes, step, agent, owner ->
        activity_event_fixture(
          task,
          %{
            step: step,
            state: "started",
            reason: nil,
            reason_code: nil,
            agent_name: agent,
            occurred_at: minutes_ago(minutes)
          },
          owner
        )
      end

      event.(50, "explorer", "#{@agent} (stride:task-runner)", ctx.owner)
      event.(10, "planner", "Second", other)

      complete(ctx, task, completed_by_agent: "Second", completed_by_id: other.id)

      assert {:ok, first} = LivePanel.replay(ctx.scope, ctx.id, task.id)
      assert Enum.map(first.log, & &1.step) == ["explorer"]
      assert first.via == "stride:task-runner"
      assert %{"explorer" => :done, "complete" => :pending} = statuses(first)

      assert {:ok, second} =
               LivePanel.replay(ctx.scope, {"Second", to_string(other.id)}, task.id)

      assert Enum.map(second.log, & &1.step) == ["planner"]
      assert %{"complete" => :done} = statuses(second)
      assert second.via == nil
    end

    test "the agent that completed a task replays the claim it completed it in", ctx do
      task = claim(ctx)
      set(task, column_id: ctx.cols["Ready"].id, status: :open, claimed_at: nil)
      task = claim_again(ctx, task, "Second", ctx.owner)
      move_claims(task, [minutes_ago(60), minutes_ago(20)])

      complete(ctx, task, completed_at: minutes_ago(30) |> DateTime.truncate(:second))

      assert {:ok, card} = LivePanel.replay(ctx.scope, ctx.id, task.id)
      assert DateTime.diff(DateTime.utc_now(), card.task.claimed_at, :minute) == 60
      assert %{"complete" => :done} = statuses(card)
    end

    test "an archived task left in Review is not waiting any more", ctx do
      task = claim(ctx, attrs: %{needs_review: true})
      set(task, column_id: ctx.cols["Review"].id, review_requested_at: DateTime.utc_now(:second))
      assert {:ok, waiting} = LivePanel.replay(ctx.scope, ctx.id, task.id)
      assert %{"review_gate" => :current} = statuses(waiting)

      set(task, archived_at: DateTime.utc_now(:second))
      assert {:ok, card} = LivePanel.replay(ctx.scope, ctx.id, task.id)
      assert %{"complete" => :done} = statuses(card)
      refute Enum.any?(card.steps, &(&1.status == :current))
    end

    test "a released claim stays over when its creator holds the task by hand", ctx do
      task = claim(ctx, attrs: %{created_by_agent: @agent, created_by_id: ctx.owner.id})
      report(ctx, task, [{"explorer", "started"}])
      set(task, claimed_at: nil, claimed_by_agent: nil, claim_expires_at: nil)

      assert %{cards: [%{task: %{claimed_at: nil}, steps: []}]} = build!(ctx)
      assert {:ok, card} = LivePanel.replay(ctx.scope, ctx.id, task.id)
      assert %{"explorer" => :done} = statuses(card)
      refute card.task.claim_expires_at
    end

    test "a claim released without an event leaves nothing to replay", ctx do
      task = claim(ctx)

      set(task,
        column_id: ctx.cols["Ready"].id,
        status: :open,
        claimed_at: nil,
        claimed_by_agent: nil
      )

      assert LivePanel.replay(ctx.scope, ctx.id, task.id) == :not_found
    end

    test "a task completed before claims were recorded replays from the task itself", ctx do
      task = claim(ctx)
      complete(ctx, task, workflow_steps: [%{"name" => "Explore", "dispatched" => true}])
      Repo.delete_all(TaskClaim)

      assert {:ok, card} = LivePanel.replay(ctx.scope, ctx.id, task.id)
      assert card.task.claimed_at == task.claimed_at
      assert %{"claim" => :done, "explorer" => :done} = statuses(card)
    end
  end
end
