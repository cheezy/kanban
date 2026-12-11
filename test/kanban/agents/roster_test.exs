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

  defp agent(agents, name), do: Enum.find(agents, &(&1.name == name))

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
      assert runner.current_task == %{identifier: task.identifier, title: task.title}

      assert runner.current_tasks == [
               %{identifier: task.identifier, title: task.title, column: :doing}
             ]

      assert runner.owner == %{id: ctx.user.id, name: ctx.user.name, email: ctx.user.email}

      # The creator keeps the task in its history but not as current work.
      assert %Agent{status: :idle, current_task: nil, current_tasks: []} =
               agent(agents, "Writer")
    end

    test "Roster falls back to created_by_agent when claimed_by_agent is null", ctx do
      task = task_fixture(ctx.doing, %{created_by_agent: "Writer", status: :in_progress})

      assert [%Agent{name: "Writer", status: :working} = writer] = roster(ctx.scope)

      assert writer.current_tasks == [
               %{identifier: task.identifier, title: task.title, column: :doing}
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

    test "a subagent claimer is attributed, and the displayed roster still hides it", ctx do
      ctx.doing
      |> task_fixture(%{created_by_agent: "Writer"})
      |> claim_task_fixture("Claude (stride:task-runner)", ctx.user)

      agents = roster(ctx.scope)

      assert %Agent{status: :working} = agent(agents, "Claude (stride:task-runner)")
      refute agents |> Agents.displayed_roster() |> agent("Claude (stride:task-runner)")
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
               %{identifier: doing_task.identifier, title: doing_task.title, column: :doing},
               %{identifier: review_task.identifier, title: review_task.title, column: :review}
             ]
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
end
