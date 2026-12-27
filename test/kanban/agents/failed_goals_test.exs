defmodule Kanban.Agents.FailedGoalsTest do
  @moduledoc """
  Tests for `Kanban.Agents.FailedGoals` (W3369): the goals the Agents page shows
  because their after-goal step failed.
  """
  use Kanban.DataCase

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Agents
  alias Kanban.Agents.FailedGoals
  alias Kanban.Columns
  alias Kanban.Columns.Column
  alias Kanban.Tasks
  alias Kanban.Tasks.Task

  @reported_at "2026-12-01T10:00:00Z"

  setup do
    user = user_fixture(%{name: "Dana"})
    user |> team() |> Map.put(:scope, Scope.for_user(user))
  end

  defp team(user) do
    board = ai_optimized_board_fixture(user)
    %{user: user, board: board, cols: board |> Columns.list_columns() |> Map.new(&{&1.name, &1})}
  end

  defp waiting_goal(team, attrs \\ %{}) do
    team.cols["Doing"]
    |> task_fixture(Map.merge(%{type: :goal}, attrs))
    |> Ecto.Changeset.change(after_goal_status: :pending)
    |> Repo.update!()
  end

  defp report(goal, exit_code, attrs \\ %{}) do
    attempt = %{
      "exit_code" => exit_code,
      "output" => "SECRET output",
      "duration_ms" => 5,
      "reported_at" => @reported_at
    }

    {:ok, goal} = Tasks.report_after_goal(goal, Map.merge(attempt, attrs))
    goal
  end

  defp failed_goal(team, attrs \\ %{}), do: team |> waiting_goal(attrs) |> report(1)

  # A child completed `ago` seconds ago, by an agent, a person or nobody.
  defp child(team, goal, ago, attrs) do
    task = task_fixture(team.cols["Done"], %{parent_id: goal.id})
    at = :second |> DateTime.utc_now() |> DateTime.add(-ago)

    task
    |> Ecto.Changeset.change(Map.merge(%{status: :completed, completed_at: at}, attrs))
    |> Repo.update!()
  end

  defp set(goal, changes), do: goal |> Ecto.Changeset.change(changes) |> Repo.update!()

  defp ids(goals), do: goals |> Enum.map(& &1.id) |> Enum.sort()

  describe "list/2" do
    test "names the goal, who finished it, the attempts and the last one", ctx do
      goal = waiting_goal(ctx, %{title: "Ship it"})
      last = child(ctx, goal, 60, %{completed_by_agent: "Codex", completed_by_id: ctx.user.id})
      goal |> report(1) |> report(2)

      assert [found] = FailedGoals.list(ctx.scope)

      assert found == %{
               id: goal.id,
               identifier: goal.identifier,
               title: "Ship it",
               board_id: ctx.board.id,
               attempts: 2,
               last_attempt_at: ~U[2026-12-01 10:00:00Z],
               failed_command: nil,
               last_task_id: last.id,
               agent: "Codex",
               owner_name: "Dana",
               person: nil,
               finished_last_task: true
             }

      assert Agents.failed_goals(ctx.scope) == [found]
    end

    test "never holds the attempt's output", ctx do
      failed_goal(ctx)
      refute ctx.scope |> FailedGoals.list() |> inspect() =~ "SECRET"
    end

    test "leaves out a goal with no attempt, a success or none pending", ctx do
      waiting_goal(ctx)
      ctx |> failed_goal() |> report(0)
      ctx |> failed_goal() |> set(after_goal_status: nil)
      ctx |> failed_goal() |> set(after_goal_result: %{"exit_code" => 0})
      task_fixture(ctx.cols["Doing"])

      assert FailedGoals.list(ctx.scope) == []
    end

    test "an attempt without a whole exit code failed, and one without a time has none", ctx do
      odd = failed_goal(ctx)
      set(odd, after_goal_result: %{"exit_code" => "0"})
      missing = failed_goal(ctx)
      set(missing, after_goal_result: %{}, after_goal_attempts: [])

      goals = FailedGoals.list(ctx.scope)
      assert ids(goals) == Enum.sort([odd.id, missing.id])
      assert Enum.all?(goals, &(&1.last_attempt_at == nil and &1.attempts == 1))
    end

    test "holds the redacted command of the last attempt only", ctx do
      goal = ctx |> waiting_goal() |> report(1, %{"failed_command" => "git push"})
      assert [%{failed_command: "git push"}] = FailedGoals.list(ctx.scope)

      goal = report(goal, 1)
      assert [%{failed_command: nil, attempts: 2}] = FailedGoals.list(ctx.scope)

      token = "ghp_" <> String.duplicate("a1B2", 9)
      report(goal, 1, %{"failed_command" => "git push https://x:#{token}@example.com"})
      assert [%{failed_command: command}] = FailedGoals.list(ctx.scope)
      assert command =~ "git push"
      refute command =~ token
    end
  end

  describe "list/2 who finished the goal" do
    test "a goal finished by a person names the person and no agent", ctx do
      goal = failed_goal(ctx)
      child(ctx, goal, 60, %{completed_by_id: ctx.user.id})

      assert [%{person: "Dana", agent: nil, owner_name: nil, finished_last_task: true}] =
               FailedGoals.list(ctx.scope)
    end

    test "a goal whose finisher is not known names nobody", ctx do
      without_child = failed_goal(ctx)
      by_hand = failed_goal(ctx)
      child(ctx, by_hand, 60, %{})

      goals = FailedGoals.list(ctx.scope)
      assert ids(goals) == Enum.sort([without_child.id, by_hand.id])
      assert Enum.all?(goals, &match?(%{person: nil, agent: nil, owner_name: nil}, &1))
    end

    test "the child completed last names it, also when it is archived", ctx do
      goal = failed_goal(ctx)
      child(ctx, goal, 300, %{completed_by_agent: "First"})

      child(ctx, goal, 10, %{
        completed_by_agent: "Last",
        archived_at: DateTime.utc_now(:second)
      })

      child(ctx, goal, 200, %{completed_by_agent: "Second"})
      task_fixture(ctx.cols["Doing"], %{parent_id: goal.id})

      assert [%{agent: "Last"}] = FailedGoals.list(ctx.scope)
    end

    test "a subagent goes by its parent's name", ctx do
      goal = failed_goal(ctx)
      child(ctx, goal, 5, %{completed_by_agent: "Claude (stride:task-runner)"})

      assert [%{agent: "Claude", owner_name: nil}] = FailedGoals.list(ctx.scope)
    end

    test "a child on another board names nobody", ctx do
      goal = failed_goal(ctx)
      theirs = team(user_fixture(%{name: "Stranger"}))
      child(theirs, goal, 5, %{completed_by_agent: "Foreign", completed_by_id: theirs.user.id})

      assert [%{agent: nil, owner_name: nil, person: nil}] = FailedGoals.list(ctx.scope)
    end
  end

  describe "list/2 the agent of the last attempt (D551)" do
    test "keeps the attempt's agent when the goal gets more work after it", ctx do
      goal = waiting_goal(ctx)
      child(ctx, goal, 60, %{completed_by_agent: "Codex", completed_by_id: ctx.user.id})
      goal = report(goal, 1)
      last = child(ctx, goal, 5, %{completed_by_agent: "Gemini"})

      assert [%{agent: "Codex", owner_name: "Dana", finished_last_task: false} = found] =
               FailedGoals.list(ctx.scope)

      assert found.last_task_id == last.id

      report(goal, 1)

      assert [%{agent: "Gemini", owner_name: nil, finished_last_task: true}] =
               FailedGoals.list(ctx.scope)
    end

    test "names the agent that reported it, with its own owner", ctx do
      goal = waiting_goal(ctx)
      child(ctx, goal, 5, %{completed_by_agent: "Codex", completed_by_id: ctx.user.id})
      robin = user_fixture(%{name: "Robin"})
      attempt = %{"exit_code" => 1, "reported_at" => @reported_at}
      {:ok, _goal} = Tasks.report_after_goal(goal, attempt, agent: {"Codex", robin.id})

      assert [%{agent: "Codex", owner_name: "Robin", finished_last_task: false}] =
               FailedGoals.list(ctx.scope)
    end

    test "names it when a person finished the last task", ctx do
      goal = waiting_goal(ctx)
      child(ctx, goal, 5, %{completed_by_id: ctx.user.id})
      attempt = %{"exit_code" => 1, "reported_at" => @reported_at}
      {:ok, _goal} = Tasks.report_after_goal(goal, attempt, agent: {"Codex", ctx.user.id})

      assert [%{agent: "Codex", person: nil, finished_last_task: false}] =
               FailedGoals.list(ctx.scope)
    end

    test "a subagent that reports counts as the parent that finished the last task", ctx do
      goal = waiting_goal(ctx)
      child(ctx, goal, 5, %{completed_by_agent: "Claude", completed_by_id: ctx.user.id})
      attempt = %{"exit_code" => 1, "reported_at" => @reported_at}
      reporter = {"Claude (stride:task-runner)", ctx.user.id}
      {:ok, _goal} = Tasks.report_after_goal(goal, attempt, agent: reporter)

      assert [%{agent: "Claude", finished_last_task: true}] = FailedGoals.list(ctx.scope)
    end
  end

  describe "last_finisher/1" do
    test "gives the recorded name and owner of the agent, not rolled up", ctx do
      goal = waiting_goal(ctx)
      name = "Claude (stride:task-runner)"
      child(ctx, goal, 5, %{completed_by_agent: name, completed_by_id: ctx.user.id})

      assert FailedGoals.last_finisher(goal.id) == {name, ctx.user.id}
    end

    test "is nil for a person and for a goal without a finished task", ctx do
      by_person = waiting_goal(ctx)
      child(ctx, by_person, 5, %{completed_by_id: ctx.user.id})

      assert FailedGoals.last_finisher(by_person.id) == nil
      assert FailedGoals.last_finisher(waiting_goal(ctx).id) == nil
    end
  end

  describe "finishing_agent/1" do
    test "is the agent list/2 names, with the key of its owner", ctx do
      goal = failed_goal(ctx)
      child(ctx, goal, 60, %{completed_by_agent: "First", completed_by_id: ctx.user.id})
      last = %{completed_by_agent: "Claude (stride:task-runner)", completed_by_id: ctx.user.id}
      child(ctx, goal, 5, Map.put(last, :archived_at, DateTime.utc_now(:second)))

      assert [%{agent: "Claude", owner_name: "Dana"}] = FailedGoals.list(ctx.scope)

      assert FailedGoals.finishing_agent(goal.id) ==
               {"Claude", Agents.owner_key_for_owner(ctx.user)}
    end

    test "an agent with no owner recorded has the key of no owner", ctx do
      goal = failed_goal(ctx)
      child(ctx, goal, 5, %{completed_by_agent: "Codex"})

      assert FailedGoals.finishing_agent(goal.id) == {"Codex", Agents.owner_key_for_owner(nil)}
    end

    test "is nil for a person, for nobody and for a goal that is gone", ctx do
      by_person = failed_goal(ctx)
      child(ctx, by_person, 60, %{completed_by_agent: "Codex", completed_by_id: ctx.user.id})
      child(ctx, by_person, 5, %{completed_by_id: ctx.user.id})
      no_child = failed_goal(ctx)

      for id <- [by_person.id, no_child.id, -1],
          do: assert(FailedGoals.finishing_agent(id) == nil)
    end

    test "a child on another board is not counted", ctx do
      goal = failed_goal(ctx)
      theirs = team(user_fixture())
      child(theirs, goal, 5, %{completed_by_agent: "Foreign", completed_by_id: theirs.user.id})

      assert FailedGoals.finishing_agent(goal.id) == nil
    end
  end

  describe "progress/1" do
    test "gives the attempts and the last task as the list does", ctx do
      goal = waiting_goal(ctx)
      child(ctx, goal, 60, %{})
      last = child(ctx, goal, 5, %{})
      goal = goal |> report(1) |> report(2)

      assert [listed] = FailedGoals.list(ctx.scope)
      assert FailedGoals.progress(goal) == %{attempts: 2, last_task_id: last.id}
      assert FailedGoals.progress(goal) == Map.take(listed, [:attempts, :last_task_id])
    end

    test "a goal with no stored attempts and no task has one attempt and no last task", ctx do
      goal = ctx |> failed_goal() |> set(after_goal_attempts: [])

      assert [listed] = FailedGoals.list(ctx.scope)
      assert FailedGoals.progress(goal) == %{attempts: 1, last_task_id: nil}
      assert FailedGoals.progress(goal) == Map.take(listed, [:attempts, :last_task_id])
    end
  end

  describe "changed_by?/2" do
    @goals [%{id: 7, last_task_id: 9}, %{id: 8, last_task_id: nil}]

    test "a task with an after-goal attempt changes them, whatever its type" do
      for type <- [:goal, :work],
          do:
            assert(FailedGoals.changed_by?([], %Task{id: 1, type: type, after_goal_result: %{}}))
    end

    test "a task of a listed goal, or the last one just taken off it, changes them" do
      assert FailedGoals.changed_by?(@goals, %Task{id: 1, parent_id: 8})
      assert FailedGoals.changed_by?(@goals, %Task{id: 9, parent_id: nil})
    end

    test "with the goals of one board, an attempt on another changes only a listed goal" do
      attempted = fn id, board_id ->
        %Task{id: id, after_goal_result: %{}, column: %Column{board_id: board_id}}
      end

      refute FailedGoals.changed_by?(@goals, attempted.(1, 2), 3)
      assert FailedGoals.changed_by?(@goals, attempted.(1, 3), 3)
      assert FailedGoals.changed_by?(@goals, attempted.(1, 2), nil)
      # A listed goal that has just moved to the other board.
      assert FailedGoals.changed_by?(@goals, attempted.(7, 2), 3)
      # A task of a listed goal, which older data can have on another board.
      assert FailedGoals.changed_by?(@goals, %{attempted.(1, 2) | parent_id: 8}, 3)
      # Without its column nobody can tell the board, so the goals are read again.
      assert FailedGoals.changed_by?(@goals, %Task{id: 1, after_goal_result: %{}}, 3)
    end

    test "any other task changes nothing" do
      refute FailedGoals.changed_by?(@goals, %Task{id: 1, parent_id: 5})
      refute FailedGoals.changed_by?(@goals, %Task{id: 1, parent_id: nil})
      refute FailedGoals.changed_by?([], %Task{id: 9, parent_id: 7})
    end
  end

  describe "list/2 which goals" do
    test "an archived goal is not listed", ctx do
      ctx |> failed_goal() |> set(archived_at: DateTime.utc_now(:second))
      assert FailedGoals.list(ctx.scope) == []
    end

    test "a goal on another board is never read", ctx do
      theirs = team(user_fixture())
      hidden = failed_goal(theirs)
      mine = failed_goal(ctx)

      assert ids(FailedGoals.list(ctx.scope)) == [mine.id]
      assert FailedGoals.list(ctx.scope, theirs.board.id) == []
      assert theirs.user |> Scope.for_user() |> FailedGoals.list() |> ids() == [hidden.id]
    end

    test "the board filter leaves out another board's goal", ctx do
      other = team(ctx.user)
      here = failed_goal(ctx)
      there = failed_goal(other)

      assert ids(FailedGoals.list(ctx.scope)) == Enum.sort([here.id, there.id])
      assert ids(FailedGoals.list(ctx.scope, ctx.board.id)) == [here.id]
      assert ids(FailedGoals.list(ctx.scope, other.board.id)) == [there.id]
    end

    test "no user sees no goal", ctx do
      failed_goal(ctx)

      assert FailedGoals.list(nil) == []
      assert FailedGoals.list(%Scope{user: nil}) == []
    end

    test "a task with the same fields is no goal", ctx do
      goal = failed_goal(ctx)
      Task |> where([t], t.id == ^goal.id) |> Repo.update_all(set: [type: :work])
      assert FailedGoals.list(ctx.scope) == []
    end
  end
end
