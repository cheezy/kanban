defmodule Kanban.Agents.RosterTest do
  @moduledoc """
  Claimer attribution in the roster (W3170): a task in Doing or Review is the
  current work of its `claimed_by_agent`, and of its creator only when no
  claimer is recorded; Review is never Stuck; last active reads
  `last_signal_at`.
  """
  use Kanban.DataCase

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Agents
  alias Kanban.Agents.Agent
  alias Kanban.Agents.Roster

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

  defp roster(scope), do: [scope: scope] |> Agents.fetch_tasks() |> Agents.list_agents_from()

  defp rolled_roster(scope),
    do: [scope: scope] |> Agents.fetch_tasks() |> Agents.list_rolled_up_agents_from()

  defp agent(agents, name), do: Enum.find(agents, &(&1.name == name))

  # A task the agent created, owned by `user` so its identity matches the
  # claims made for that user.
  defp created_by(column, name, user, attrs \\ %{}) do
    column
    |> task_fixture(Map.put(attrs, :created_by_agent, name))
    |> Ecto.Changeset.change(%{created_by_id: user.id})
    |> Kanban.Repo.update!()
  end

  defp complete_by(task, name, user) do
    task
    |> Ecto.Changeset.change(%{
      completed_by_agent: name,
      completed_by_id: user.id,
      completed_at: DateTime.utc_now() |> DateTime.truncate(:second),
      status: :completed
    })
    |> Kanban.Repo.update!()
  end

  defp days_ago(days),
    do:
      NaiveDateTime.utc_now()
      |> NaiveDateTime.add(-days * 86_400)
      |> NaiveDateTime.truncate(:second)

  defp minutes_ago(minutes),
    do: DateTime.utc_now() |> DateTime.add(-minutes * 60, :second) |> DateTime.truncate(:second)

  # When a Doing task with no signal is Stuck: 60 minutes after its claim, or after it
  # was made when nobody claimed it.
  defp an_hour_after(%{claimed_at: nil, inserted_at: made}),
    do: made |> DateTime.from_naive!("Etc/UTC") |> DateTime.add(3_601)

  defp an_hour_after(%{claimed_at: claimed_at}), do: DateTime.add(claimed_at, 3_601)

  describe "claimer attribution" do
    test "Roster attributes a Doing task to its claimed_by_agent", ctx do
      task =
        ctx.doing
        |> task_fixture(%{created_by_agent: "Writer"})
        |> claim_task_fixture("Runner", ctx.user, %{last_signal_at: nil})

      agents = roster(ctx.scope)
      owner_key = Integer.to_string(ctx.user.id)

      assert %Agent{status: :working, owner_key: ^owner_key} = runner = agent(agents, "Runner")

      assert runner.current_task == %{
               identifier: task.identifier,
               title: task.title,
               claimed_at: task.claimed_at
             }

      assert runner.current_tasks == [
               %{
                 id: task.id,
                 identifier: task.identifier,
                 title: task.title,
                 column: :doing,
                 parent_id: nil,
                 board_id: ctx.doing.board_id,
                 claimed_at: task.claimed_at,
                 via: nil,
                 stuck: false,
                 stalls_at: an_hour_after(task),
                 signal: nil,
                 last_signal_at: nil,
                 user_wait: nil
               }
             ]

      assert runner.owner == %{id: ctx.user.id, name: ctx.user.name, email: ctx.user.email}

      # The creator keeps the task in its history but not as current work.
      assert %Agent{status: :idle, current_task: nil, current_tasks: []} =
               agent(agents, "Writer")
    end

    test "Roster falls back to created_by_agent when claimed_by_agent is null", ctx do
      task = task_fixture(ctx.doing, %{created_by_agent: "Writer", status: :in_progress})

      assert [%Agent{name: "Writer", status: :working} = writer] = roster(ctx.scope)

      # No claim, so no claim time.
      assert writer.current_tasks == [
               %{
                 id: task.id,
                 identifier: task.identifier,
                 title: task.title,
                 column: :doing,
                 parent_id: nil,
                 board_id: ctx.doing.board_id,
                 claimed_at: nil,
                 via: nil,
                 stuck: false,
                 stalls_at: an_hour_after(task),
                 signal: nil,
                 last_signal_at: nil,
                 user_wait: nil
               }
             ]
    end

    test "the claimer's owner comes from assigned_to, so same-named claimers stay apart", ctx do
      other = user_fixture()

      ctx.doing |> task_fixture() |> claim_task_fixture("Runner", ctx.user)
      ctx.doing |> task_fixture() |> claim_task_fixture("Runner", other)

      keys =
        ctx.scope
        |> roster()
        |> Enum.filter(&(&1.name == "Runner"))
        |> Enum.map(& &1.owner_key)
        |> Enum.sort()

      assert keys == Enum.sort([Integer.to_string(ctx.user.id), Integer.to_string(other.id)])
    end

    test "a subagent claimer is attributed, and the displayed roster rolls it up (W3171)", ctx do
      ctx.doing
      |> task_fixture(%{created_by_agent: "Writer"})
      |> claim_task_fixture("Claude (stride:task-runner)", ctx.user)

      assert %Agent{status: :working} =
               ctx.scope |> roster() |> agent("Claude (stride:task-runner)")

      displayed = ctx.scope |> rolled_roster() |> Agents.displayed_roster()

      refute agent(displayed, "Claude (stride:task-runner)")

      assert %Agent{status: :working, via: ["stride:task-runner"]} =
               agent(displayed, "Claude")
    end

    test "an archived claimed task is no current work", ctx do
      ctx.doing
      |> task_fixture(%{created_by_agent: "Writer"})
      |> claim_task_fixture("Runner", ctx.user, %{archived_at: minutes_ago(0)})

      refute ctx.scope |> roster() |> agent("Runner")
    end
  end

  describe "held_tasks/2" do
    test "gives a rolled-up agent its own and its subagents' unarchived claims", ctx do
      own = ctx.doing |> task_fixture() |> claim_task_fixture("P", ctx.user)
      sub = ctx.doing |> task_fixture() |> claim_task_fixture("P (a)", ctx.user)
      ctx.doing |> task_fixture() |> claim_task_fixture("Q", ctx.user)

      ctx.doing
      |> task_fixture()
      |> claim_task_fixture("P", ctx.user, %{archived_at: DateTime.utc_now(:second)})

      tasks = Agents.fetch_tasks(scope: ctx.scope)

      # Held by its creator, with no claim, then archived.
      created =
        tasks
        |> Enum.find(&(&1.id == own.id))
        |> Map.merge(%{claimed_by_agent: nil, created_by_agent: "P", created_by: ctx.user})

      assert Roster.held_tasks([created], {"P", to_string(ctx.user.id)}) == [created]

      held =
        Roster.held_tasks(
          [%{created | archived_at: DateTime.utc_now(:second)} | tasks],
          {"P", to_string(ctx.user.id)}
        )

      assert held |> Enum.map(& &1.id) |> Enum.sort() == Enum.sort([own.id, sub.id])
      assert Roster.held_tasks(tasks, {"P", "none"}) == []
    end
  end

  describe "current_tasks" do
    test "Agent current_tasks lists Doing and Review claims only", ctx do
      legacy = %{last_signal_at: nil}
      doing_task = ctx.doing |> task_fixture() |> claim_task_fixture("Runner", ctx.user, legacy)
      review_task = ctx.review |> task_fixture() |> claim_task_fixture("Runner", ctx.user, legacy)

      # Done keeps claimed_by_agent as history; it is never current work.
      ctx.done
      |> task_fixture(%{created_by_agent: "Writer"})
      |> claim_task_fixture("Runner", ctx.user, %{status: :completed})

      runner = ctx.scope |> roster() |> agent("Runner")

      assert runner.current_tasks == [
               %{
                 id: doing_task.id,
                 identifier: doing_task.identifier,
                 title: doing_task.title,
                 column: :doing,
                 parent_id: nil,
                 board_id: ctx.doing.board_id,
                 claimed_at: doing_task.claimed_at,
                 via: nil,
                 stuck: false,
                 stalls_at: an_hour_after(doing_task),
                 signal: nil,
                 last_signal_at: nil,
                 user_wait: nil
               },
               %{
                 id: review_task.id,
                 identifier: review_task.identifier,
                 title: review_task.title,
                 column: :review,
                 parent_id: nil,
                 board_id: ctx.review.board_id,
                 claimed_at: review_task.claimed_at,
                 via: nil,
                 stuck: false,
                 stalls_at: nil,
                 signal: nil,
                 last_signal_at: nil,
                 user_wait: nil
               }
             ]
    end

    test "current_tasks carry the task's goal (W3181)", ctx do
      goal = task_fixture(ctx.doing, %{type: :goal, title: "Ship it"})

      task =
        ctx.doing
        |> task_fixture(%{parent_id: goal.id})
        |> claim_task_fixture("Runner", ctx.user)

      runner = ctx.scope |> roster() |> agent("Runner")

      assert [%{identifier: identifier, parent_id: goal_id, claimed_at: %DateTime{}}] =
               runner.current_tasks

      assert {identifier, goal_id} == {task.identifier, goal.id}
    end

    test "a task in Done that kept claimed_by_agent is history, not current work", ctx do
      ctx.done
      |> task_fixture(%{created_by_agent: "Writer"})
      |> claim_task_fixture("Ghost", ctx.user, %{status: :completed})

      agents = roster(ctx.scope)

      refute agent(agents, "Ghost")
      assert %Agent{status: :idle, current_tasks: []} = agent(agents, "Writer")
    end
  end

  describe "stuck" do
    test "Roster never marks a Review task Stuck", ctx do
      ctx.review
      |> task_fixture()
      |> claim_task_fixture("Runner", ctx.user, %{
        claimed_at: minutes_ago(300),
        last_signal_at: minutes_ago(300)
      })

      assert %Agent{status: :waiting, stuck: false} = ctx.scope |> roster() |> agent("Runner")
    end

    test "Doing keeps the 60-minute rule", ctx do
      ctx.doing
      |> task_fixture()
      |> claim_task_fixture("Runner", ctx.user, %{
        claimed_at: minutes_ago(90),
        last_signal_at: minutes_ago(90)
      })

      assert %Agent{status: :working, stuck: true} = ctx.scope |> roster() |> agent("Runner")
    end

    test "the creator of a stalled task someone else claimed is not stuck", ctx do
      ctx.doing
      |> task_fixture(%{created_by_agent: "Writer"})
      |> claim_task_fixture("Runner", ctx.user, %{
        claimed_at: minutes_ago(90),
        last_signal_at: minutes_ago(90)
      })

      assert %Agent{stuck: false} = ctx.scope |> roster() |> agent("Writer")
    end
  end

  describe "per-entry stuck flag (W3299)" do
    test "each current_tasks entry says whether its own task is stuck", ctx do
      stale = %{claimed_at: minutes_ago(90), last_signal_at: minutes_ago(90)}
      fresh = %{claimed_at: minutes_ago(5), last_signal_at: minutes_ago(5)}

      stale_task = ctx.doing |> task_fixture() |> claim_task_fixture("Runner", ctx.user, stale)
      fresh_task = ctx.doing |> task_fixture() |> claim_task_fixture("Runner", ctx.user, fresh)

      runner = ctx.scope |> roster() |> agent("Runner")
      stuck_by_id = Map.new(runner.current_tasks, &{&1.id, &1.stuck})

      assert runner.stuck
      assert stuck_by_id == %{stale_task.id => true, fresh_task.id => false}
    end

    test "a Review task's entry is never stuck, however old", ctx do
      ctx.review
      |> task_fixture()
      |> claim_task_fixture("Runner", ctx.user, %{
        claimed_at: minutes_ago(300),
        last_signal_at: minutes_ago(300)
      })

      assert %Agent{current_tasks: [%{column: :review, stuck: false}]} =
               ctx.scope |> roster() |> agent("Runner")
    end

    test "the rolled-up roster carries the flag too", ctx do
      ctx.doing
      |> task_fixture()
      |> claim_task_fixture("Runner", ctx.user, %{
        claimed_at: minutes_ago(90),
        last_signal_at: minutes_ago(90)
      })

      assert %Agent{current_tasks: [%{stuck: true}]} =
               ctx.scope |> rolled_roster() |> agent("Runner")
    end
  end

  describe "stuck_task?/2" do
    # The fetched projection, the shape the roster and the delivery rollup read.
    defp fetched(%{id: id}, scope),
      do: [scope: scope] |> Agents.fetch_tasks() |> Enum.find(&(&1.id == id))

    defp claimed(column, ctx, minutes) do
      # One instant for both, as the claim writes: a signal in a later second is a heartbeat.
      at = minutes_ago(minutes)

      column
      |> task_fixture()
      |> claim_task_fixture("Runner", ctx.user, %{claimed_at: at, last_signal_at: at})
    end

    test "a Doing task with no activity for over 60 minutes is stuck", ctx do
      assert ctx.doing |> claimed(ctx, 90) |> fetched(ctx.scope) |> Roster.stuck_task?()
    end

    test "a Doing task with recent activity is not stuck", ctx do
      refute ctx.doing |> claimed(ctx, 5) |> fetched(ctx.scope) |> Roster.stuck_task?()
    end

    test "a Review task is never stuck, however old", ctx do
      refute ctx.review |> claimed(ctx, 300) |> fetched(ctx.scope) |> Roster.stuck_task?()
    end

    test "now decides the cutoff", ctx do
      task = ctx.doing |> claimed(ctx, 90) |> fetched(ctx.scope)
      an_hour_after_claim = task |> Agents.task_recency() |> NaiveDateTime.add(59 * 60)

      refute Roster.stuck_task?(task, an_hour_after_claim)
      assert Roster.stuck_task?(task, NaiveDateTime.add(an_hour_after_claim, 2 * 60))
    end
  end

  describe "stuck_task?/2 while the agent waits for its user" do
    defp waiting(column, ctx, signal_minutes, claim_expires_at) do
      column
      |> task_fixture()
      |> claim_task_fixture("Runner", ctx.user, %{
        claimed_at: minutes_ago(230),
        last_signal_at: minutes_ago(signal_minutes),
        claim_expires_at: claim_expires_at,
        user_wait_kind: :question,
        user_wait_started_at: %{minutes_ago(signal_minutes) | microsecond: {0, 6}}
      })
      |> fetched(ctx.scope)
    end

    test "it is never stuck, with a heartbeat or without one", ctx do
      # A signal in the claim's own minute is the claim's, not a heartbeat.
      ten_minutes_on = minutes_ago(-10)

      for minutes <- [200, 230] do
        task = waiting(ctx.doing, ctx, minutes, ten_minutes_on)
        refute Roster.stuck_task?(task)
      end
    end

    test "it is stuck again once its claim has run out", ctx do
      ends = minutes_ago(0)
      task = waiting(ctx.doing, ctx, 200, ends)
      last_second = DateTime.to_naive(ends)

      refute Roster.stuck_task?(task, last_second)
      assert Roster.stuck_task?(task, NaiveDateTime.add(last_second, 1))
    end
  end

  describe "heartbeat stuck rule (W3187)" do
    # A Doing task claimed `claimed` minutes ago whose claimer last signalled
    # `signal` (a DateTime) — later than the claim, so a heartbeat.
    defp signalled(column, ctx, claimed, signal) do
      column
      |> task_fixture()
      |> claim_task_fixture("Runner", ctx.user, %{
        claimed_at: minutes_ago(claimed),
        last_signal_at: signal
      })
    end

    defp runner(scope), do: scope |> roster() |> agent("Runner")

    defp naive_signal(task), do: DateTime.to_naive(task.last_signal_at)

    test "Roster flags a heartbeating Doing task stuck after 30 silent minutes", ctx do
      task = ctx.doing |> signalled(ctx, 180, minutes_ago(31)) |> fetched(ctx.scope)

      # 31 minutes is inside the 60-minute rule, so only the heartbeat rule flags it.
      assert %Agent{status: :working, stuck: true} = runner(ctx.scope)

      thirty_minutes_on = task |> naive_signal() |> NaiveDateTime.add(30 * 60)
      refute Roster.stuck_task?(task, thirty_minutes_on)
      assert Roster.stuck_task?(task, NaiveDateTime.add(thirty_minutes_on, 1))
    end

    test "a heartbeating task returned to Doing from Review measures silence from the return",
         ctx do
      task = ctx.doing |> signalled(ctx, 180, minutes_ago(45)) |> fetched(ctx.scope)
      now = NaiveDateTime.utc_now()

      returned = Map.put(task, :reviewed_at, NaiveDateTime.add(now, -60))
      refute Roster.stuck_task?(returned, now)

      silent_since_return = Map.put(task, :reviewed_at, NaiveDateTime.add(now, -31 * 60))
      assert Roster.stuck_task?(silent_since_return, now)
    end

    test "Roster keeps a heartbeating task working after two hours of signals", ctx do
      task = ctx.doing |> signalled(ctx, 125, minutes_ago(1)) |> fetched(ctx.scope)

      assert %Agent{status: :working, stuck: false} = runner(ctx.scope)

      # Each minute of a two-hour run, measured from that minute's signal.
      for minute <- 0..120 do
        signal_minute = %{task | last_signal_at: DateTime.add(task.claimed_at, minute * 60 + 1)}

        refute Roster.stuck_task?(
                 signal_minute,
                 NaiveDateTime.add(naive_signal(signal_minute), 60)
               )
      end
    end

    test "Roster keeps the 60-minute rule for a task with no heartbeat", ctx do
      silent = ctx.doing |> claimed(ctx, 45) |> fetched(ctx.scope)
      refute Roster.stuck_task?(silent)

      sixty_minutes_on = silent |> Agents.task_recency() |> NaiveDateTime.add(60 * 60)
      refute Roster.stuck_task?(silent, sixty_minutes_on)
      assert Roster.stuck_task?(silent, NaiveDateTime.add(sixty_minutes_on, 1))

      no_signal =
        ctx.doing
        |> task_fixture()
        |> claim_task_fixture("Runner", ctx.user, %{
          claimed_at: minutes_ago(45),
          last_signal_at: nil
        })
        |> fetched(ctx.scope)

      refute Roster.stuck_task?(no_signal)

      # Its own 60 minutes: it may be claimed a second after the first task.
      sixty_minutes_on = no_signal |> Agents.task_recency() |> NaiveDateTime.add(60 * 60)
      refute Roster.stuck_task?(no_signal, sixty_minutes_on)
      assert Roster.stuck_task?(no_signal, NaiveDateTime.add(sixty_minutes_on, 1))
    end

    test "Roster does not count the claim's own last_signal_at as a heartbeat", ctx do
      claimed_at = minutes_ago(45)
      # The claim writes the same instant to both columns; last_signal_at keeps
      # the microseconds claimed_at drops, so it reads later than claimed_at.
      same_second = %{claimed_at | microsecond: {500_000, 6}}

      ctx.doing
      |> task_fixture()
      |> claim_task_fixture("Runner", ctx.user, %{
        claimed_at: claimed_at,
        last_signal_at: same_second
      })

      # A heartbeat would make 45 silent minutes stuck; the 60-minute rule does not.
      assert %Agent{status: :working, stuck: false} = runner(ctx.scope)
    end

    test "Roster never flags a Review task stuck", ctx do
      task = ctx.review |> signalled(ctx, 300, minutes_ago(120)) |> fetched(ctx.scope)

      assert %Agent{status: :waiting, stuck: false} = runner(ctx.scope)
      refute Roster.stuck_task?(task)
    end

    test "an archived Doing task with a silent heartbeat is not stuck", ctx do
      task = signalled(ctx.doing, ctx, 180, minutes_ago(45))
      assert %Agent{stuck: true} = runner(ctx.scope)

      task
      |> Ecto.Changeset.change(%{archived_at: DateTime.utc_now() |> DateTime.truncate(:second)})
      |> Kanban.Repo.update!()

      refute ctx.scope |> roster() |> Enum.any?(& &1.stuck)
    end
  end

  describe "signal thresholds" do
    setup do
      original = Application.get_env(:kanban, Agents)

      on_exit(fn ->
        if original,
          do: Application.put_env(:kanban, Agents, original),
          else: Application.delete_env(:kanban, Agents)
      end)
    end

    test "Roster reads both thresholds from config", ctx do
      assert Agents.signal_thresholds() ==
               %{active_minutes: 2, silent_minutes: 30, stuck_minutes: 60}

      heartbeating =
        ctx.doing
        |> task_fixture()
        |> claim_task_fixture("Runner", ctx.user, %{
          claimed_at: minutes_ago(180),
          last_signal_at: minutes_ago(15)
        })
        |> fetched(ctx.scope)

      silent = ctx.doing |> claimed(ctx, 25) |> fetched(ctx.scope)

      refute Roster.stuck_task?(heartbeating)
      refute Roster.stuck_task?(silent)

      Application.put_env(:kanban, Agents,
        active_minutes: 5,
        silent_minutes: 10,
        stuck_minutes: 20
      )

      assert Agents.signal_thresholds() ==
               %{active_minutes: 5, silent_minutes: 10, stuck_minutes: 20}

      assert Roster.stuck_task?(heartbeating)
      assert Roster.stuck_task?(silent)
    end

    test "signal_thresholds/0 falls back to 2, 30 and 60 minutes with no config" do
      Application.delete_env(:kanban, Agents)

      assert Agents.signal_thresholds() ==
               %{active_minutes: 2, silent_minutes: 30, stuck_minutes: 60}
    end

    test "signal_thresholds reads active_minutes, silent_minutes and stuck_minutes from config with defaults" do
      Application.put_env(:kanban, Agents, active_minutes: 1)

      assert Agents.signal_thresholds() ==
               %{active_minutes: 1, silent_minutes: 30, stuck_minutes: 60}

      Application.put_env(:kanban, Agents, silent_minutes: 15)

      assert Agents.signal_thresholds() ==
               %{active_minutes: 2, silent_minutes: 15, stuck_minutes: 60}

      Application.put_env(:kanban, Agents, stuck_minutes: 90)

      assert Agents.signal_thresholds() ==
               %{active_minutes: 2, silent_minutes: 30, stuck_minutes: 90}

      Application.put_env(:kanban, Agents,
        active_minutes: 3,
        silent_minutes: 20,
        stuck_minutes: 45
      )

      assert Agents.signal_thresholds() ==
               %{active_minutes: 3, silent_minutes: 20, stuck_minutes: 45}
    end

    test "the shipped config sets the three thresholds on one line" do
      assert File.read!("config/config.exs") =~
               "active_minutes: 2, silent_minutes: 30, stuck_minutes: 60"
    end

    test "The idle limit falls back to 24 hours when config does not set it" do
      Application.delete_env(:kanban, Agents)
      assert Agents.idle_hours() == 24

      Application.put_env(:kanban, Agents, silent_minutes: 15)
      assert Agents.idle_hours() == 24

      for bad <- [nil, 0, -1, 1.5, "48", :infinity] do
        Application.put_env(:kanban, Agents, idle_hours: bad)
        assert {bad, Agents.idle_hours()} == {bad, 24}
      end
    end

    test "idle_hours/0 reads the limit from config, which ships it as 24" do
      assert Application.get_env(:kanban, Agents)[:idle_hours] == 24

      Application.put_env(:kanban, Agents, idle_hours: 48)
      assert Agents.idle_hours() == 48
    end
  end

  describe "last active" do
    test "Roster last active uses last_signal_at when it is latest", ctx do
      signal = DateTime.utc_now()

      ctx.doing
      |> task_fixture()
      |> claim_task_fixture("Runner", ctx.user, %{
        claimed_at: minutes_ago(180),
        last_signal_at: signal
      })

      runner = ctx.scope |> roster() |> agent("Runner")

      assert runner.last_active_at == DateTime.to_naive(signal)
      # A fresh signal also keeps a long-running claim from looking stalled.
      refute runner.stuck
    end

    test "last active keeps the other timestamps when they are later than the signal", ctx do
      claimed = minutes_ago(5)

      ctx.doing
      |> task_fixture()
      |> claim_task_fixture("Runner", ctx.user, %{
        claimed_at: claimed,
        last_signal_at: DateTime.add(claimed, -600, :second)
      })

      assert ctx.scope |> roster() |> agent("Runner") |> Map.fetch!(:last_active_at) ==
               DateTime.to_naive(claimed)
    end
  end

  describe "roll-up (W3171)" do
    test "Roll-up counts a subagent's task under its parent", ctx do
      task =
        ctx.doing
        |> created_by("P", ctx.user)
        |> claim_task_fixture("P (runner)", ctx.user, %{last_signal_at: nil})

      ctx.done |> created_by("P", ctx.user) |> complete_by("P (runner)", ctx.user)

      agents = rolled_roster(ctx.scope)

      assert [%Agent{name: "P", status: :working, via: ["runner"]} = parent] = agents
      assert parent.owner_key == Integer.to_string(ctx.user.id)

      assert parent.current_tasks == [
               %{
                 id: task.id,
                 identifier: task.identifier,
                 title: task.title,
                 column: :doing,
                 parent_id: nil,
                 board_id: ctx.doing.board_id,
                 claimed_at: task.claimed_at,
                 via: "runner",
                 stuck: false,
                 stalls_at: an_hour_after(task),
                 signal: nil,
                 last_signal_at: nil,
                 user_wait: nil
               }
             ]

      # A task P created and its subagent completed counts once, not twice.
      assert parent.today == 1
    end

    test "Roll-up lists via names in a stable order", ctx do
      for name <- ["P (z)", "P (a)", "P (m)"] do
        ctx.doing |> task_fixture() |> claim_task_fixture(name, ctx.user)
      end

      assert [%Agent{name: "P", via: ["a", "m", "z"]}] = rolled_roster(ctx.scope)
      assert [%Agent{via: ["a", "m", "z"]}] = rolled_roster(ctx.scope)
    end

    test "Roll-up creates the parent entry when only the subagent worked", ctx do
      ctx.doing
      |> task_fixture(%{created_by_agent: "Writer"})
      |> claim_task_fixture("Q (runner)", ctx.user)

      agents = rolled_roster(ctx.scope)

      assert %Agent{status: :working, via: ["runner"]} = q = agent(agents, "Q")
      assert q.owner == %{id: ctx.user.id, name: ctx.user.name, email: ctx.user.email}
      refute agent(agents, "Q (runner)")
      assert %Agent{status: :idle, via: []} = agent(agents, "Writer")
    end

    test "Roll-up still hides dormant agents", ctx do
      finished_at = :second |> DateTime.utc_now() |> DateTime.add(-30, :day)

      ctx.done
      |> created_by("Ghost", ctx.user)
      |> Ecto.Changeset.change(%{inserted_at: days_ago(30), completed_at: finished_at})
      |> Kanban.Repo.update!()

      ctx.done
      |> created_by("P (old)", ctx.user)
      |> Ecto.Changeset.change(%{inserted_at: days_ago(30), completed_at: finished_at})
      |> Kanban.Repo.update!()

      ctx.doing |> task_fixture() |> claim_task_fixture("P", ctx.user)

      displayed = ctx.scope |> rolled_roster() |> Agents.displayed_roster()

      refute agent(displayed, "Ghost")
      # A live parent keeps its dormant subagent's history, so it shows.
      assert %Agent{status: :working, dormant: false, via: ["old"]} = agent(displayed, "P")
    end

    test "Two subagents of one parent claiming at once roll up to one agent holding two tasks",
         ctx do
      tasks = for _ <- 1..2, do: task_fixture(ctx.doing)

      tasks
      |> Enum.zip(["P (a)", "P (b)"])
      |> Task.async_stream(fn {task, name} -> claim_task_fixture(task, name, ctx.user) end)
      |> Stream.run()

      agents = ctx.scope |> rolled_roster() |> Agents.displayed_roster()

      assert [%Agent{name: "P", status: :working, via: ["a", "b"]} = parent] = agents
      assert length(parent.current_tasks) == 2
      # One entry for the parent, but Working counts each task it holds.
      assert Agents.fleet_health_from(agents).working == 2
    end

    test "different owners' subagents never merge", ctx do
      other = user_fixture()

      ctx.doing |> task_fixture() |> claim_task_fixture("P (a)", ctx.user)
      ctx.doing |> task_fixture() |> claim_task_fixture("P (a)", other)

      keys =
        ctx.scope
        |> rolled_roster()
        |> Enum.filter(&(&1.name == "P"))
        |> Enum.map(& &1.owner_key)
        |> Enum.sort()

      assert keys == Enum.sort([Integer.to_string(ctx.user.id), Integer.to_string(other.id)])
    end

    test "a name that does not split keeps its own entry", ctx do
      ctx.doing |> task_fixture() |> claim_task_fixture("Bot ()", ctx.user)
      ctx.doing |> task_fixture() |> claim_task_fixture("Claude (Opus) 5.5", ctx.user)

      names = ctx.scope |> rolled_roster() |> Enum.map(& &1.name) |> Enum.sort()

      assert names == ["Bot ()", "Claude (Opus) 5.5"]
    end

    test "list_agents_from/2 stays the per-identity roster", ctx do
      ctx.doing |> created_by("P", ctx.user) |> claim_task_fixture("P (runner)", ctx.user)

      names = ctx.scope |> roster() |> Enum.map(& &1.name) |> Enum.sort()

      assert names == ["P", "P (runner)"]
      assert ctx.scope |> roster() |> Enum.all?(&(&1.via == []))
    end
  end

  describe "step states on current_tasks (W3270)" do
    @started ~U[2026-01-01 10:05:00.000000Z]

    defp rolled_roster_with(scope, states, outcomes \\ nil),
      do:
        [scope: scope]
        |> Agents.fetch_tasks()
        |> Agents.list_rolled_up_agents_from("Etc/UTC", states, outcomes)

    test "two tasks claimed under one name and owner each carry their own step", ctx do
      first = ctx.doing |> task_fixture() |> claim_task_fixture("Runner", ctx.user)
      second = ctx.doing |> task_fixture() |> claim_task_fixture("Runner", ctx.user)

      states = %{
        first.id => %{step: "explorer", step_started_at: @started},
        second.id => %{step: "reviewer", step_started_at: @started}
      }

      runner = ctx.scope |> rolled_roster_with(states) |> agent("Runner")

      assert runner.current_tasks |> Map.new(&{&1.identifier, &1.step}) == %{
               first.identifier => "explorer",
               second.identifier => "reviewer"
             }
    end

    test "a subagent's claim rolled up to its parent keeps its own step", ctx do
      task =
        ctx.doing
        |> created_by("P", ctx.user)
        |> claim_task_fixture("P (runner)", ctx.user)

      states = %{task.id => %{step: "planner", step_started_at: @started}}

      assert [%Agent{name: "P", via: ["runner"], current_tasks: [entry]}] =
               rolled_roster_with(ctx.scope, states)

      assert %{identifier: identifier, step: "planner", step_started_at: @started} = entry
      assert identifier == task.identifier
    end

    test "a Review task with no step state carries its review wait start", ctx do
      requested = DateTime.utc_now(:second)

      ctx.review
      |> task_fixture(%{review_requested_at: requested})
      |> claim_task_fixture("Runner", ctx.user)

      runner = ctx.scope |> rolled_roster_with(%{}) |> agent("Runner")

      assert [%{column: :review, step: nil, waiting_since: ^requested}] = runner.current_tasks
    end

    test "Roster marks an agent failed when any current task is failed", ctx do
      failed = ctx.doing |> task_fixture() |> claim_task_fixture("Runner", ctx.user)
      running = ctx.doing |> task_fixture() |> claim_task_fixture("Runner", ctx.user)
      idle = ctx.doing |> task_fixture() |> claim_task_fixture("Calm", ctx.user)

      outcome = %{
        hook: "after_doing",
        attempt: 1,
        state: "failed",
        duration_ms: 4200,
        failed_command: "mix test",
        timed_out: false
      }

      outcomes = %{
        failed.id => %{last_hook_outcome: outcome, failed: true},
        running.id => %{last_hook_outcome: %{outcome | state: "started"}, failed: false}
      }

      agents = rolled_roster_with(ctx.scope, %{}, outcomes)
      runner = agent(agents, "Runner")

      assert runner.failed
      assert runner.status == :working

      assert runner.current_tasks |> Map.new(&{&1.identifier, &1.failed}) == %{
               failed.identifier => true,
               running.identifier => false
             }

      assert [%{last_hook_outcome: ^outcome}] =
               Enum.filter(runner.current_tasks, &(&1.identifier == failed.identifier))

      calm = agent(agents, "Calm")
      refute calm.failed

      assert [%{identifier: identifier, last_hook_outcome: nil, failed: false}] =
               calm.current_tasks

      assert identifier == idle.identifier
    end

    test "a failed Review task makes its waiting agent failed", ctx do
      task =
        ctx.review
        |> task_fixture(%{review_requested_at: DateTime.utc_now(:second)})
        |> claim_task_fixture("Runner", ctx.user)

      outcomes = %{task.id => %{last_hook_outcome: %{state: "failed"}, failed: true}}
      runner = ctx.scope |> rolled_roster_with(%{}, outcomes) |> agent("Runner")

      assert %Agent{failed: true, status: :waiting, current_tasks: [%{failed: true}]} = runner
    end

    test "without states the entries keep their base keys, signal, stuck and its time", ctx do
      ctx.doing |> task_fixture() |> claim_task_fixture("Runner", ctx.user)

      for agents <- [roster(ctx.scope), rolled_roster(ctx.scope)] do
        assert %Agent{failed: false} = agent(agents, "Runner")
        [entry] = agents |> agent("Runner") |> Map.fetch!(:current_tasks)

        assert entry |> Map.keys() |> Enum.sort() == [
                 :board_id,
                 :claimed_at,
                 :column,
                 :id,
                 :identifier,
                 :last_signal_at,
                 :parent_id,
                 :signal,
                 :stalls_at,
                 :stuck,
                 :title,
                 :user_wait,
                 :via
               ]
      end
    end
  end

  describe "live_order/2 by time in step (W3270)" do
    @now ~U[2026-06-01 12:00:00Z]

    defp ago(seconds), do: DateTime.add(@now, -seconds, :second)

    # A working agent on task W<n>, claimed `claimed` seconds ago, in its
    # current step for `in_step` seconds (nil: no step known).
    defp in_step(name, claimed, in_step) do
      identifier = "W-" <> name
      task = %{identifier: identifier, title: "T", parent_id: nil, claimed_at: ago(claimed)}
      started = in_step && ago(in_step)

      %Agent{
        name: name,
        status: :working,
        current_task: task,
        current_tasks: [
          Map.merge(task, %{column: :doing, step: in_step && "explorer", step_started_at: started})
        ]
      }
    end

    defp ordered(agents), do: agents |> Roster.live_order(@now) |> Enum.map(& &1.name)

    test "Roster.live_order puts the longest time in step first" do
      # Claimed in the opposite order to their time in step.
      agents = [
        in_step("Short step", 9000, 60),
        in_step("Long step", 600, 3000),
        in_step("Middle step", 3000, 600)
      ]

      assert ordered(agents) == ["Long step", "Middle step", "Short step"]
    end

    test "Roster.live_order falls back to claimed_at when no step is known" do
      agents = [
        in_step("Step 600", 100, 600),
        in_step("Claimed 1200", 1200, nil),
        in_step("Claimed 300", 300, nil)
      ]

      assert ordered(agents) == ["Claimed 1200", "Step 600", "Claimed 300"]
    end

    test "a stuck agent is ordered by its time in step too" do
      agents = [
        %{in_step("Stuck short", 9000, 100) | stuck: true},
        %{in_step("Stuck long", 4000, 3800) | stuck: true},
        in_step("Working", 99_999, 99_999)
      ]

      assert ordered(agents) == ["Stuck long", "Stuck short", "Working"]
    end

    test "Roster live_order puts Failed agents ahead of Stuck" do
      agents = [
        in_step("Working", 99_999, 99_999),
        %{in_step("Stuck", 99_999, 99_999) | stuck: true},
        %{in_step("Failed", 60, 60) | failed: true}
      ]

      assert ordered(agents) == ["Failed", "Stuck", "Working"]
    end

    test "failed agents are ordered by time in step, a Review-only one included" do
      waiting = %{
        in_step("Failed in Review", 100, nil)
        | failed: true,
          status: :waiting,
          current_task: nil,
          last_active_at: ~N[2026-06-01 11:59:00]
      }

      agents = [
        %{in_step("Failed short", 9000, 100) | failed: true},
        waiting,
        %{in_step("Failed long", 4000, 3800) | failed: true, stuck: true}
      ]

      assert ordered(agents) == ["Failed long", "Failed short", "Failed in Review"]
    end

    test "a failed agent that is neither working nor stuck is keyed by its time in step" do
      # Waiting, not stuck, with the longest step: it leads only because a
      # failed agent is keyed by its time in step, not its last activity.
      waiting = %{in_step("Failed waiting", 100, 5000) | failed: true, status: :waiting}

      agents = [
        %{in_step("Failed short", 9000, 100) | failed: true},
        waiting,
        %{in_step("Failed long", 4000, 3800) | failed: true, stuck: true}
      ]

      assert ordered(agents) == ["Failed waiting", "Failed long", "Failed short"]
    end

    test "only the current task's own entry gives the step start" do
      agent = in_step("Two tasks", 1200, nil)

      other = %{
        identifier: "W-other",
        title: "T",
        parent_id: nil,
        claimed_at: ago(50),
        column: :doing,
        step: "planner",
        step_started_at: ago(5000)
      }

      agents = [
        %{agent | current_tasks: agent.current_tasks ++ [other]},
        in_step("Step 2000", 10, 2000)
      ]

      assert ordered(agents) == ["Step 2000", "Two tasks"]
    end
  end
end
