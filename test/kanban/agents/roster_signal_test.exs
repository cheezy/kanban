defmodule Kanban.Agents.RosterSignalTest do
  @moduledoc """
  The signal light on the roster (Live Agent View design, sections 6, 10 and
  13.3; W3295): each `current_tasks` entry carries its own `signal`, the agent's
  `signal` is the worst of them, `stuck` keeps its rule, `fleet_health_from/1`
  counts `silent` and `failed_hook`, and `live_order/2` sorts the roster built
  from tasks.

  Times are real: a heartbeat is a `last_signal_at` more than a second after
  the claim, so every claim here is made three hours ago, and each signal sits
  well inside its band, never at its edge. The exact edges are checked with an
  explicit `now`.
  """
  use Kanban.DataCase

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AgentActivity.Liveness
  alias Kanban.Agents
  alias Kanban.Agents.Agent
  alias Kanban.Agents.Roster
  alias Kanban.Repo

  # Seconds since the last signal that put a heartbeating Doing claim in each
  # state, and the rank that makes one worse than another.
  @seconds %{active: 60, quiet: 600, silent: 2700, failed: 60}
  @rank %{active: 0, quiet: 1, silent: 2, failed: 3}
  @kinds Map.keys(@seconds)

  setup do
    user = user_fixture()
    board = board_fixture(user)

    %{
      user: user,
      scope: Scope.for_user(user),
      doing: column_fixture(board, %{name: "Doing"}),
      review: column_fixture(board, %{name: "Review"}),
      done: column_fixture(board, %{name: "Done"})
    }
  end

  defp minutes_ago(minutes), do: seconds_ago(minutes * 60)

  defp seconds_ago(seconds),
    do: DateTime.utc_now() |> DateTime.add(-seconds, :second) |> DateTime.truncate(:second)

  # The rolled-up roster the web page builds, with the hook `outcomes` it reads.
  defp roster(scope, outcomes \\ nil) do
    [scope: scope]
    |> Agents.fetch_tasks()
    |> Agents.list_rolled_up_agents_from("Etc/UTC", nil, outcomes)
  end

  # The per-identity roster `Agents.list_agents/1` and the delivery rollup read.
  defp identity_roster(scope),
    do: [scope: scope] |> Agents.fetch_tasks() |> Agents.list_agents_from()

  defp agent(agents, name), do: Enum.find(agents, &(&1.name == name))

  # A claim that has sent a heartbeat `seconds` ago, claimed three hours ago.
  defp beating(column, ctx, seconds, name \\ "Runner") do
    column
    |> task_fixture()
    |> claim_task_fixture(name, ctx.user, %{
      claimed_at: minutes_ago(180),
      last_signal_at: seconds_ago(seconds)
    })
  end

  # A claim from an older plugin: no heartbeat, last active `minutes` ago.
  defp legacy(column, ctx, minutes, name \\ "Runner") do
    column
    |> task_fixture()
    |> claim_task_fixture(name, ctx.user, %{
      claimed_at: minutes_ago(minutes),
      last_signal_at: nil
    })
  end

  defp make(kind, ctx, name \\ "Runner"),
    do: beating(ctx.doing, ctx, Map.fetch!(@seconds, kind), name)

  defp failed_outcome(%{id: id}),
    do: %{id => %{last_hook_outcome: %{state: "failed"}, failed: true}}

  defp outcomes_for(pairs) do
    for {:failed, task} <- pairs, reduce: %{}, do: (acc -> Map.merge(acc, failed_outcome(task)))
  end

  defp signals(agent), do: Map.new(agent.current_tasks, &{&1.identifier, &1.signal})

  # What a roster holds for an agent with one Doing task, for hand-built agents.
  defp doing_entry, do: %{identifier: "W1", title: "T", column: :doing}

  defp fetched(%{id: id}, scope),
    do: [scope: scope] |> Agents.fetch_tasks() |> Enum.find(&(&1.id == id))

  describe "signal per current task" do
    test "Roster sets each current task's signal from Liveness", ctx do
      active = make(:active, ctx)
      quiet = make(:quiet, ctx)
      silent = make(:silent, ctx)
      failed = make(:failed, ctx)
      old = legacy(ctx.doing, ctx, 20)
      review = beating(ctx.review, ctx, 600)

      outcomes = outcomes_for(failed: failed)
      runner = ctx.scope |> roster(outcomes) |> agent("Runner")

      assert signals(runner) == %{
               active.identifier => :active,
               quiet.identifier => :quiet,
               silent.identifier => :silent,
               failed.identifier => :failed,
               old.identifier => nil,
               review.identifier => :quiet
             }

      # The entry's signal is the one Liveness gives the task and its outcome.
      thresholds = Agents.signal_thresholds()
      now = NaiveDateTime.utc_now()

      for entry <- runner.current_tasks do
        task =
          [scope: ctx.scope]
          |> Agents.fetch_tasks()
          |> Enum.find(&(&1.identifier == entry.identifier))

        task = Map.put(task, :last_hook_outcome, entry.last_hook_outcome)

        assert Liveness.signal_state(task, thresholds, now) == entry.signal
      end
    end

    test "every path carries a signal: the per-identity roster too, without outcomes", ctx do
      active = make(:active, ctx)
      silent = make(:silent, ctx)
      old = legacy(ctx.doing, ctx, 20)

      for agents <- [identity_roster(ctx.scope), roster(ctx.scope), roster(ctx.scope, %{})] do
        runner = agent(agents, "Runner")

        assert signals(runner) == %{
                 active.identifier => :active,
                 silent.identifier => :silent,
                 old.identifier => nil
               }

        assert runner.signal == :silent
      end
    end

    test "a failed hook shows only when the outcomes are read", ctx do
      task = make(:failed, ctx)

      assert %Agent{signal: :active, failed: false} = ctx.scope |> roster() |> agent("Runner")

      assert %Agent{signal: :failed, failed: true} =
               ctx.scope |> roster(failed_outcome(task)) |> agent("Runner")
    end

    test "a failed hook outranks a silent task", ctx do
      task = beating(ctx.doing, ctx, 2700)

      runner = ctx.scope |> roster(failed_outcome(task)) |> agent("Runner")

      assert %Agent{signal: :failed, failed: true, stuck: true} = runner
    end

    test "a failed hook with no heartbeat gives failed true and a nil signal", ctx do
      for minutes <- [5, 90] do
        task = legacy(ctx.doing, ctx, minutes, "Legacy #{minutes}")

        runner = ctx.scope |> roster(failed_outcome(task)) |> agent("Legacy #{minutes}")

        assert %Agent{failed: true, signal: nil, current_tasks: [%{signal: nil, failed: true}]} =
                 runner
      end
    end

    test "a running hook after a failure is not failed", ctx do
      task = make(:active, ctx)
      outcomes = %{task.id => %{last_hook_outcome: %{state: "started"}, failed: false}}

      assert %Agent{signal: :active, failed: false} =
               ctx.scope |> roster(outcomes) |> agent("Runner")
    end

    test "An agent with no current task has a nil signal", ctx do
      # Writer created a task someone else holds; Closer's only task is done.
      ctx.doing
      |> task_fixture(%{created_by_agent: "Writer"})
      |> claim_task_fixture("Runner", ctx.user, %{last_signal_at: nil})

      ctx.done
      |> task_fixture(%{created_by_agent: "Closer", completed_by_agent: "Closer"})
      |> Ecto.Changeset.change(%{completed_at: DateTime.truncate(DateTime.utc_now(), :second)})
      |> Repo.update!()

      for agents <- [identity_roster(ctx.scope), roster(ctx.scope)] do
        for name <- ["Writer", "Closer"] do
          assert %Agent{signal: nil, current_tasks: [], current_task: nil} = agent(agents, name)
        end
      end
    end

    test "an agent whose only open task is archived has a nil signal and is not stuck", ctx do
      task = make(:silent, ctx)
      assert %Agent{signal: :silent} = ctx.scope |> roster() |> agent("Runner")

      # An archived claim leaves the claimer off the roster, so give it a
      # created task another agent holds, which keeps its entry.
      ctx.doing
      |> task_fixture(%{created_by_agent: "Runner"})
      |> claim_task_fixture("Other", ctx.user, %{last_signal_at: nil})

      task
      |> Ecto.Changeset.change(%{archived_at: DateTime.truncate(DateTime.utc_now(), :second)})
      |> Repo.update!()

      assert %Agent{signal: nil, current_tasks: [], stuck: false} =
               ctx.scope |> roster() |> agent("Runner")
    end
  end

  describe "Review" do
    test "a Review task is never Silent or stuck, however old its heartbeat", ctx do
      task = beating(ctx.review, ctx, 7200)

      runner = ctx.scope |> roster() |> agent("Runner")

      assert %Agent{status: :waiting, stuck: false, signal: :quiet} = runner
      assert [%{column: :review, signal: :quiet}] = runner.current_tasks
      refute task |> fetched(ctx.scope) |> Roster.stuck_task?()
    end

    test "a Review task with a fresh heartbeat is Active", ctx do
      beating(ctx.review, ctx, 30)

      assert %Agent{status: :waiting, stuck: false, signal: :active} =
               ctx.scope |> roster() |> agent("Runner")
    end

    test "a Review task with a legacy claim has no signal and is not stuck", ctx do
      legacy(ctx.review, ctx, 300)

      assert %Agent{status: :waiting, stuck: false, signal: nil} =
               ctx.scope |> roster() |> agent("Runner")
    end

    test "a failed Review task is Failed, and still not stuck", ctx do
      task = beating(ctx.review, ctx, 7200)

      runner = ctx.scope |> roster(failed_outcome(task)) |> agent("Runner")

      assert %Agent{status: :waiting, stuck: false, failed: true, signal: :failed} = runner
    end

    test "a Silent Doing task beside a Review task: the agent is Silent, the Review one Quiet",
         ctx do
      silent = make(:silent, ctx)
      review = beating(ctx.review, ctx, 7200)

      runner = ctx.scope |> roster() |> agent("Runner")

      assert %Agent{signal: :silent, stuck: true} = runner
      assert signals(runner) == %{silent.identifier => :silent, review.identifier => :quiet}
    end
  end

  describe "stuck is unchanged" do
    test "Roster keeps stuck true for a live-capable agent past 30 minutes and for a legacy agent past 60",
         ctx do
      beating(ctx.doing, ctx, 31 * 60, "Live late")
      beating(ctx.doing, ctx, 29 * 60, "Live early")
      legacy(ctx.doing, ctx, 61, "Legacy late")
      legacy(ctx.doing, ctx, 59, "Legacy early")

      for agents <- [identity_roster(ctx.scope), roster(ctx.scope)] do
        assert %Agent{stuck: true, signal: :silent} = agent(agents, "Live late")
        assert %Agent{stuck: false, signal: :quiet} = agent(agents, "Live early")
        assert %Agent{stuck: true, signal: nil} = agent(agents, "Legacy late")
        assert %Agent{stuck: false, signal: nil} = agent(agents, "Legacy early")
      end
    end

    test "the stuck boundaries are exact: 30 minutes for a heartbeat, 60 for a legacy claim",
         ctx do
      live = ctx.doing |> beating(ctx, 3600) |> fetched(ctx.scope)
      old = ctx.doing |> legacy(ctx, 90) |> fetched(ctx.scope)

      live_edge = live |> Liveness.last_signal() |> NaiveDateTime.add(30 * 60)
      old_edge = old |> Agents.task_recency() |> NaiveDateTime.add(60 * 60)

      refute Roster.stuck_task?(live, live_edge)
      assert Roster.stuck_task?(live, NaiveDateTime.add(live_edge, 1))
      refute Roster.stuck_task?(old, old_edge)
      assert Roster.stuck_task?(old, NaiveDateTime.add(old_edge, 1))
    end

    test "the signal bands are exact: Active under 2 minutes, Silent over 30", ctx do
      task = ctx.doing |> beating(ctx, 3600) |> fetched(ctx.scope)
      thresholds = Agents.signal_thresholds()
      last = Liveness.last_signal(task)
      state = &Liveness.signal_state(task, thresholds, NaiveDateTime.add(last, &1))

      assert state.(119) == :active
      assert state.(120) == :quiet
      assert state.(30 * 60) == :quiet
      assert state.(30 * 60 + 1) == :silent
    end

    test "a Silent task always sets stuck, and a Failed one always sets failed", ctx do
      tasks = for kind <- @kinds, do: {kind, make(kind, ctx, "Agent #{kind}")}
      agents = roster(ctx.scope, outcomes_for(tasks))

      for agent <- agents do
        if agent.signal == :silent, do: assert(agent.stuck)
        if agent.signal == :failed, do: assert(agent.failed)
      end

      assert %Agent{signal: :silent, stuck: true} = agent(agents, "Agent silent")
      assert %Agent{signal: :failed, failed: true} = agent(agents, "Agent failed")
      assert %Agent{signal: :active, stuck: false} = agent(agents, "Agent active")
    end
  end

  describe "worst of the current tasks" do
    test "Roster sets the agent's signal to its worst current-task signal", ctx do
      active = make(:active, ctx)
      silent = make(:silent, ctx)

      runner = ctx.scope |> roster() |> agent("Runner")

      assert runner.signal == :silent
      assert signals(runner) == %{active.identifier => :active, silent.identifier => :silent}
    end

    for first <- @kinds, second <- @kinds, first != second do
      test "two sessions of one name holding #{first} then #{second}: the worst wins", ctx do
        tasks = [
          {unquote(first), make(unquote(first), ctx)},
          {unquote(second), make(unquote(second), ctx)}
        ]

        runner = ctx.scope |> roster(outcomes_for(tasks)) |> agent("Runner")

        worst = Enum.max_by([unquote(first), unquote(second)], &Map.fetch!(@rank, &1))

        assert runner.signal == worst
        # Each task keeps its own signal, whatever the agent's.
        assert signals(runner) == Map.new(tasks, fn {kind, task} -> {task.identifier, kind} end)
      end
    end

    test "a nil entry is ignored in the worst-of, whatever the order", ctx do
      old = legacy(ctx.doing, ctx, 20)
      quiet = make(:quiet, ctx)

      runner = ctx.scope |> roster() |> agent("Runner")

      assert runner.signal == :quiet
      assert signals(runner) == %{old.identifier => nil, quiet.identifier => :quiet}
    end

    test "all-legacy claims give a nil agent signal", ctx do
      legacy(ctx.doing, ctx, 20)
      legacy(ctx.doing, ctx, 90)

      assert %Agent{signal: nil, stuck: true} = ctx.scope |> roster() |> agent("Runner")
    end

    test "the same name under two owners stays two agents with their own signals", ctx do
      other = user_fixture()
      make(:silent, ctx)

      ctx.doing
      |> task_fixture()
      |> claim_task_fixture("Runner", other, %{
        claimed_at: minutes_ago(180),
        last_signal_at: seconds_ago(60)
      })

      assert [:active, :silent] ==
               ctx.scope
               |> roster()
               |> Enum.filter(&(&1.name == "Runner"))
               |> Enum.map(& &1.signal)
               |> Enum.sort()
    end
  end

  describe "a task whose agent waits for its user (W3376)" do
    @kinds_and_none [nil | @kinds]

    defp waiting(ctx, kind, attrs \\ %{}) do
      ctx.doing
      |> task_fixture()
      |> claim_task_fixture(
        "Runner",
        ctx.user,
        Map.merge(
          %{
            claimed_at: minutes_ago(180),
            claim_expires_at: minutes_ago(-60),
            last_signal_at: minutes_ago(120),
            user_wait_kind: kind,
            user_wait_started_at: DateTime.add(DateTime.utc_now(), -120, :minute)
          },
          attrs
        )
      )
    end

    defp entry_of(agent, task), do: Enum.find(agent.current_tasks, &(&1.id == task.id))

    test "carries the wait, whose light is the agent's worst beside any other", ctx do
      task = waiting(ctx, :permission)

      for kind <- @kinds_and_none do
        other = kind && make(kind, ctx)
        outcomes = if kind == :failed, do: failed_outcome(other), else: %{}
        runner = ctx.scope |> roster(outcomes) |> agent("Runner")

        assert {kind, runner.signal, runner.stuck} ==
                 {kind, :waiting_for_you, kind == :silent}

        entry = entry_of(runner, task)
        assert entry.signal == :waiting_for_you
        assert entry.user_wait == %{kind: :permission, started_at: task.user_wait_started_at}
        if other, do: assert(entry_of(runner, other).user_wait == nil)
        if other, do: Repo.delete!(other)
      end
    end

    # Edge case: a failed hook and a wait on one task.
    test "a failed hook on the waiting task stays on the agent beside the wait", ctx do
      task = waiting(ctx, :question)
      runner = ctx.scope |> roster(failed_outcome(task)) |> agent("Runner")

      assert %Agent{signal: :waiting_for_you, failed: true, stuck: false} = runner
      assert %{failed: true, signal: :waiting_for_you} = entry_of(runner, task)
    end

    # Edge case: the claim ran out while the agent waited.
    test "has neither the light nor the wait once its claim ran out", ctx do
      task = waiting(ctx, :question, %{claim_expires_at: minutes_ago(1)})
      runner = ctx.scope |> roster() |> agent("Runner")

      assert %Agent{signal: :silent, stuck: true} = runner
      assert %{signal: :silent, user_wait: nil} = entry_of(runner, task)
    end

    test "a wait with no signal at all has the light, and no time of a signal", ctx do
      task = waiting(ctx, :question, %{last_signal_at: nil})
      runner = ctx.scope |> roster() |> agent("Runner")

      assert %{signal: :waiting_for_you, last_signal_at: nil} = entry_of(runner, task)
    end
  end

  describe "a subagent's task rolled up to its parent" do
    test "carries its own signal beside the parent's", ctx do
      own = make(:active, ctx, "P")
      subagent = make(:silent, ctx, "P (runner)")

      parent = ctx.scope |> roster() |> agent("P")

      assert %Agent{via: ["runner"], signal: :silent, stuck: true} = parent
      assert signals(parent) == %{own.identifier => :active, subagent.identifier => :silent}
    end

    test "a failed subagent task makes the parent Failed, the parent's own task keeps its signal",
         ctx do
      own = make(:quiet, ctx, "P")
      subagent = make(:failed, ctx, "P (runner)")

      parent = ctx.scope |> roster(failed_outcome(subagent)) |> agent("P")

      assert %Agent{signal: :failed, failed: true} = parent
      assert signals(parent) == %{own.identifier => :quiet, subagent.identifier => :failed}
    end

    test "a legacy subagent task is ignored in the parent's worst-of", ctx do
      own = make(:active, ctx, "P")
      subagent = legacy(ctx.doing, ctx, 90, "P (runner)")

      parent = ctx.scope |> roster() |> agent("P")

      assert %Agent{signal: :active, stuck: true} = parent
      assert signals(parent) == %{own.identifier => :active, subagent.identifier => nil}
    end

    test "the per-identity roster gives the subagent its own signal and the parent none", ctx do
      make(:active, ctx, "P")
      make(:silent, ctx, "P (runner)")

      agents = identity_roster(ctx.scope)

      assert %Agent{signal: :active} = agent(agents, "P")
      assert %Agent{signal: :silent} = agent(agents, "P (runner)")
    end
  end

  describe "a legacy claim beside a live one under one name" do
    test "legacy-stuck beside Active: stuck, signal Active, counted in no stuck tile", ctx do
      old = legacy(ctx.doing, ctx, 90)
      live = make(:active, ctx)

      agents = roster(ctx.scope)
      runner = agent(agents, "Runner")

      assert %Agent{stuck: true, signal: :active} = runner
      assert signals(runner) == %{old.identifier => nil, live.identifier => :active}

      # Working counts each Doing task the runner holds; stuck and silent stay per agent.
      assert %{working: 2, stuck: 0, silent: 0, failed_hook: 0} =
               Agents.fleet_health_from(agents)
    end

    test "legacy-fresh beside Silent: stuck, signal Silent, counted as silent", ctx do
      fresh = legacy(ctx.doing, ctx, 20)
      silent = make(:silent, ctx)

      agents = roster(ctx.scope)
      runner = agent(agents, "Runner")

      assert %Agent{stuck: true, signal: :silent} = runner
      assert signals(runner) == %{fresh.identifier => nil, silent.identifier => :silent}

      assert %{working: 2, stuck: 0, silent: 1, failed_hook: 0} =
               Agents.fleet_health_from(agents)
    end

    test "legacy-stuck alone, and legacy-fresh beside Active, count as the stuck tile says",
         ctx do
      legacy(ctx.doing, ctx, 90, "Stalled")
      legacy(ctx.doing, ctx, 20, "Fresh")
      make(:active, ctx, "Fresh")

      agents = roster(ctx.scope)

      assert %Agent{stuck: true, signal: nil} = agent(agents, "Stalled")
      assert %Agent{stuck: false, signal: :active} = agent(agents, "Fresh")

      # Stalled holds one Doing task and Fresh two: three claims, two agents.
      assert %{working: 3, stuck: 1, silent: 0, failed_hook: 0} = Agents.fleet_health_from(agents)
    end
  end

  describe "fleet_health_from/1" do
    test "counts silent, failed_hook and legacy stuck agents apart", ctx do
      tasks = for kind <- @kinds, do: {kind, make(kind, ctx, "Agent #{kind}")}
      legacy(ctx.doing, ctx, 90, "Agent legacy")
      legacy(ctx.doing, ctx, 5, "Agent fresh legacy")

      health = ctx.scope |> roster(outcomes_for(tasks)) |> Agents.fleet_health_from()

      assert health == %{working: 6, waiting: 0, idle: 0, stuck: 1, silent: 1, failed_hook: 1}
    end

    test "a heartbeating agent is counted in silent only, never in stuck too", ctx do
      make(:silent, ctx)

      assert %{silent: 1, stuck: 0} = ctx.scope |> roster() |> Agents.fleet_health_from()
    end

    test "a failed hook with no heartbeat is in no failed_hook count; a stuck one is stuck",
         ctx do
      stale = legacy(ctx.doing, ctx, 90)

      health = ctx.scope |> roster(failed_outcome(stale)) |> Agents.fleet_health_from()

      assert %{failed_hook: 0, silent: 0, stuck: 1, working: 1} = health
    end

    test "a failed agent that is also silent counts as failed_hook only", ctx do
      task = make(:silent, ctx)

      health = ctx.scope |> roster(failed_outcome(task)) |> Agents.fleet_health_from()

      assert %{failed_hook: 1, silent: 0, stuck: 0} = health
    end

    test "a waiting agent with a failed Review hook counts as failed_hook and waiting", ctx do
      task = beating(ctx.review, ctx, 7200)

      health = ctx.scope |> roster(failed_outcome(task)) |> Agents.fleet_health_from()

      assert %{failed_hook: 1, waiting: 1, working: 0, stuck: 0} = health
    end

    test "a dormant agent is counted in neither silent nor failed_hook nor stuck", ctx do
      long_ago = seconds_ago(30 * 86_400)

      ghost = fn name, signal ->
        ctx.doing
        |> task_fixture()
        |> claim_task_fixture(name, ctx.user, %{claimed_at: long_ago, last_signal_at: signal})
      end

      failed = ghost.("Ghost failed", DateTime.add(long_ago, 7200))
      ghost.("Ghost silent", DateTime.add(long_ago, 7200))
      old = ghost.("Ghost legacy", nil)

      agents = roster(ctx.scope, failed |> failed_outcome() |> Map.merge(failed_outcome(old)))

      assert %Agent{dormant: true, signal: :failed, stuck: true} = agent(agents, "Ghost failed")
      assert %Agent{dormant: true, signal: :silent, stuck: true} = agent(agents, "Ghost silent")
      assert %Agent{dormant: true, signal: nil, stuck: true} = agent(agents, "Ghost legacy")

      assert agents |> Agents.fleet_health_from() |> Map.values() |> Enum.sum() == 0
    end

    test "an agent built with no signal counts as stuck when it is stuck" do
      assert %Agent{}.signal == nil

      assert %{stuck: 1, silent: 0, failed_hook: 0, working: 1} =
               Agents.fleet_health_from([
                 %Agent{name: "a", status: :working, stuck: true, current_tasks: [doing_entry()]}
               ])
    end

    test "an empty roster counts all zeros" do
      assert Agents.fleet_health_from([]) ==
               %{working: 0, waiting: 0, idle: 0, stuck: 0, silent: 0, failed_hook: 0}
    end

    test "hand-built agents: stuck needs a nil signal, silent and failed_hook their signal" do
      held = [doing_entry()]

      agents = [
        %Agent{name: "a", status: :working, stuck: true, signal: nil, current_tasks: held},
        %Agent{name: "b", status: :working, stuck: true, signal: :silent, current_tasks: held},
        %Agent{
          name: "c",
          status: :working,
          stuck: false,
          failed: true,
          signal: :failed,
          current_tasks: held
        },
        %Agent{name: "d", status: :working, stuck: true, signal: :quiet, current_tasks: held},
        %Agent{name: "e", status: :idle, signal: nil},
        %Agent{
          name: "f",
          status: :working,
          stuck: true,
          signal: :silent,
          dormant: true,
          current_tasks: held
        }
      ]

      assert agents |> Agents.fleet_health_from() ==
               %{working: 4, waiting: 0, idle: 1, stuck: 1, silent: 1, failed_hook: 1}
    end
  end

  describe "live_order/2 on a roster built from tasks" do
    defp full_roster(ctx) do
      failed = beating(ctx.doing, ctx, 60, "Failed")
      beating(ctx.doing, ctx, 2700, "Silent")
      legacy(ctx.doing, ctx, 90, "Legacy stuck")
      beating(ctx.doing, ctx, 60, "Active")
      beating(ctx.doing, ctx, 600, "Quiet")
      beating(ctx.review, ctx, 600, "Waiting")

      add_idle_agents(ctx)

      ctx.scope |> roster(failed_outcome(failed)) |> with_session("Between")
    end

    # Agents with no current task: Idle, Between (given a session below) and
    # Dormant, whose only task is thirty days old.
    defp add_idle_agents(ctx) do
      ctx.done |> task_fixture(%{created_by_agent: "Idle"})
      ctx.done |> task_fixture(%{created_by_agent: "Between"})

      old =
        NaiveDateTime.utc_now()
        |> NaiveDateTime.add(-30 * 86_400)
        |> NaiveDateTime.truncate(:second)

      ctx.done
      |> task_fixture(%{created_by_agent: "Dormant"})
      |> Ecto.Changeset.change(%{
        inserted_at: old,
        completed_at: DateTime.from_naive!(old, "Etc/UTC")
      })
      |> Repo.update!()
    end

    defp with_session(agents, name) do
      session = %{activity: nil, last_signal_at: DateTime.add(DateTime.utc_now(), -30)}
      Enum.map(agents, &if(&1.name == name, do: %{&1 | between_tasks: [session]}, else: &1))
    end

    defp names(agents, now), do: agents |> Roster.live_order(now) |> Enum.map(& &1.name)

    test "live_order puts Failed, then Silent, then Active and Quiet by time in step", ctx do
      agents = full_roster(ctx)
      now = DateTime.utc_now()

      expected = [
        "Failed",
        "Silent",
        "Legacy stuck",
        "Active",
        "Quiet",
        "Between",
        "Waiting",
        "Idle",
        "Dormant"
      ]

      assert %Agent{signal: :failed} = agent(agents, "Failed")
      assert %Agent{signal: :silent, stuck: true} = agent(agents, "Silent")
      assert %Agent{signal: nil, stuck: true} = agent(agents, "Legacy stuck")
      assert %Agent{dormant: true} = agent(agents, "Dormant")

      assert names(agents, now) == expected
      assert names(Enum.reverse(agents), now) == expected
      assert names(Enum.shuffle(agents), now) == expected
    end

    test "Active and Quiet agents are ordered longest in step first, whatever their signal",
         ctx do
      make(:active, ctx, "Active new")

      ctx.doing
      |> task_fixture()
      |> claim_task_fixture("Quiet old", ctx.user, %{
        claimed_at: minutes_ago(600),
        last_signal_at: seconds_ago(600)
      })

      ctx.doing
      |> task_fixture()
      |> claim_task_fixture("Active mid", ctx.user, %{
        claimed_at: minutes_ago(300),
        last_signal_at: seconds_ago(60)
      })

      agents = roster(ctx.scope)

      assert names(agents, DateTime.utc_now()) == ["Quiet old", "Active mid", "Active new"]
    end

    test "Silent agents come before a legacy stuck one in step order, then Failed leads", ctx do
      beating(ctx.doing, ctx, 2700, "Silent short")

      ctx.doing
      |> task_fixture()
      |> claim_task_fixture("Silent long", ctx.user, %{
        claimed_at: minutes_ago(400),
        last_signal_at: seconds_ago(2700)
      })

      legacy(ctx.doing, ctx, 100, "Legacy")
      failed = make(:failed, ctx, "Failed new")

      agents = roster(ctx.scope, failed_outcome(failed))

      # Silent short was claimed 180 minutes ago, Silent long 400, Legacy 100: the
      # longest in step comes first within the group.
      assert names(agents, DateTime.utc_now()) ==
               ["Failed new", "Silent long", "Silent short", "Legacy"]
    end

    test "a Failed agent in Review only is ordered with the Failed group", ctx do
      review = beating(ctx.review, ctx, 7200, "Failed review")
      make(:silent, ctx, "Silent")

      agents = roster(ctx.scope, failed_outcome(review))

      assert names(agents, DateTime.utc_now()) == ["Failed review", "Silent"]
    end
  end

  describe "last_signal_at on each current task" do
    defp times(agent), do: Map.new(agent.current_tasks, &{&1.identifier, &1.last_signal_at})

    test "is the time the signal was judged from, as a UTC DateTime", ctx do
      task = make(:quiet, ctx)

      runner = ctx.scope |> roster() |> agent("Runner")

      expected =
        task |> fetched(ctx.scope) |> Liveness.last_signal() |> DateTime.from_naive!("Etc/UTC")

      assert %{} = times(runner)
      assert times(runner) == %{task.identifier => expected}
      assert %DateTime{time_zone: "Etc/UTC"} = expected
      assert abs(DateTime.diff(DateTime.utc_now(), expected)) < 700
    end

    test "is nil for a legacy claim, which has no signal", ctx do
      old = legacy(ctx.doing, ctx, 20)

      runner = ctx.scope |> roster() |> agent("Runner")

      assert times(runner) == %{old.identifier => nil}
      assert [%{signal: nil, last_signal_at: nil}] = runner.current_tasks
    end

    test "is set for every state that has a signal, and for a Review task", ctx do
      tasks = for kind <- [:active, :quiet, :silent, :failed], do: make(kind, ctx)
      review = beating(ctx.review, ctx, 600)

      runner = ctx.scope |> roster(outcomes_for(failed: List.last(tasks))) |> agent("Runner")

      for entry <- runner.current_tasks do
        assert entry.signal != nil
        assert %DateTime{} = entry.last_signal_at
      end

      assert runner |> times() |> Map.has_key?(review.identifier)
    end

    test "reads the return to Doing after a review, so the light and its age agree", ctx do
      task = beating(ctx.doing, ctx, 7200)
      returned = minutes_ago(1)
      task |> Ecto.Changeset.change(%{reviewed_at: returned}) |> Repo.update!()

      runner = ctx.scope |> roster() |> agent("Runner")

      assert [%{signal: :active, last_signal_at: at}] = runner.current_tasks
      assert at == returned
    end

    test "the per-identity roster carries it too, nil without a heartbeat", ctx do
      beating(ctx.doing, ctx, 60, "Live")
      legacy(ctx.doing, ctx, 10, "Old")

      agents = identity_roster(ctx.scope)

      assert [%{signal: :active, last_signal_at: %DateTime{}}] =
               agent(agents, "Live").current_tasks

      assert [%{signal: nil, last_signal_at: nil}] = agent(agents, "Old").current_tasks
    end
  end
end
