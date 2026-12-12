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

  describe "claimer attribution" do
    test "Roster attributes a Doing task to its claimed_by_agent", ctx do
      task =
        ctx.doing
        |> task_fixture(%{created_by_agent: "Writer"})
        |> claim_task_fixture("Runner", ctx.user)

      agents = roster(ctx.scope)
      owner_key = Integer.to_string(ctx.user.id)

      assert %Agent{status: :working, owner_key: ^owner_key} = runner = agent(agents, "Runner")

      assert runner.current_task == %{
               identifier: task.identifier,
               title: task.title,
               parent_id: nil,
               claimed_at: task.claimed_at
             }

      assert runner.current_tasks == [
               %{
                 identifier: task.identifier,
                 title: task.title,
                 column: :doing,
                 parent_id: nil,
                 claimed_at: task.claimed_at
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
                 identifier: task.identifier,
                 title: task.title,
                 column: :doing,
                 parent_id: nil,
                 claimed_at: nil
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

  describe "current_tasks" do
    test "Agent current_tasks lists Doing and Review claims only", ctx do
      doing_task = ctx.doing |> task_fixture() |> claim_task_fixture("Runner", ctx.user)
      review_task = ctx.review |> task_fixture() |> claim_task_fixture("Runner", ctx.user)

      # Done keeps claimed_by_agent as history; it is never current work.
      ctx.done
      |> task_fixture(%{created_by_agent: "Writer"})
      |> claim_task_fixture("Runner", ctx.user, %{status: :completed})

      runner = ctx.scope |> roster() |> agent("Runner")

      assert runner.current_tasks == [
               %{
                 identifier: doing_task.identifier,
                 title: doing_task.title,
                 column: :doing,
                 parent_id: nil,
                 claimed_at: doing_task.claimed_at
               },
               %{
                 identifier: review_task.identifier,
                 title: review_task.title,
                 column: :review,
                 parent_id: nil,
                 claimed_at: review_task.claimed_at
               }
             ]
    end

    test "current_task and current_tasks carry the task's goal (W3181)", ctx do
      goal = task_fixture(ctx.doing, %{type: :goal, title: "Ship it"})

      task =
        ctx.doing
        |> task_fixture(%{parent_id: goal.id})
        |> claim_task_fixture("Runner", ctx.user)

      runner = ctx.scope |> roster() |> agent("Runner")

      assert %{identifier: identifier, parent_id: goal_id} = runner.current_task
      assert {identifier, goal_id} == {task.identifier, goal.id}
      assert [%{parent_id: ^goal_id, claimed_at: %DateTime{}}] = runner.current_tasks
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

  describe "stuck_task?/2" do
    # The fetched projection, the shape the roster and the delivery rollup read.
    defp fetched(%{id: id}, scope),
      do: [scope: scope] |> Agents.fetch_tasks() |> Enum.find(&(&1.id == id))

    defp claimed(column, ctx, minutes) do
      column
      |> task_fixture()
      |> claim_task_fixture("Runner", ctx.user, %{
        claimed_at: minutes_ago(minutes),
        last_signal_at: minutes_ago(minutes)
      })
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
        |> claim_task_fixture("P (runner)", ctx.user)

      ctx.done |> created_by("P", ctx.user) |> complete_by("P (runner)", ctx.user)

      agents = rolled_roster(ctx.scope)

      assert [%Agent{name: "P", status: :working, via: ["runner"]} = parent] = agents
      assert parent.owner_key == Integer.to_string(ctx.user.id)

      assert parent.current_tasks == [
               %{
                 identifier: task.identifier,
                 title: task.title,
                 column: :doing,
                 parent_id: nil,
                 claimed_at: task.claimed_at
               }
             ]

      # A task P created and its subagent completed counts once, not twice.
      assert parent.today == 1
      assert parent.claim_count == 1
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
      ctx.done
      |> created_by("Ghost", ctx.user)
      |> Ecto.Changeset.change(%{inserted_at: days_ago(30)})
      |> Kanban.Repo.update!()

      ctx.done
      |> created_by("P (old)", ctx.user)
      |> Ecto.Changeset.change(%{inserted_at: days_ago(30)})
      |> Kanban.Repo.update!()

      ctx.doing |> task_fixture() |> claim_task_fixture("P", ctx.user)

      displayed = ctx.scope |> rolled_roster() |> Agents.displayed_roster()

      refute agent(displayed, "Ghost")
      # A live parent keeps its dormant subagent's history, so it shows.
      assert %Agent{status: :working, dormant: false, via: ["old"]} = agent(displayed, "P")
    end

    test "Two subagents of one parent claiming at once count once each under the parent",
         ctx do
      tasks = for _ <- 1..2, do: task_fixture(ctx.doing)

      tasks
      |> Enum.zip(["P (a)", "P (b)"])
      |> Task.async_stream(fn {task, name} -> claim_task_fixture(task, name, ctx.user) end)
      |> Stream.run()

      agents = ctx.scope |> rolled_roster() |> Agents.displayed_roster()

      assert [%Agent{name: "P", status: :working, via: ["a", "b"]} = parent] = agents
      assert length(parent.current_tasks) == 2
      assert parent.claim_count == 2
      assert Agents.fleet_health_from(agents).working == 1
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
end
