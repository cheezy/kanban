defmodule Kanban.Tasks.AgentEventChangesTest do
  @moduledoc """
  The `:change` agent event (D507): archiving, unarchiving, deleting or moving a
  claimed task by hand, or editing its assignee, review setting, status or goal
  (D540), tells the open agent pages, once and only on the task's own board. Every
  other change to a task sends none.
  """
  # Not async: the bulk actions are a paid feature, read from the global
  # :plans_enforced environment that other tests switch on.
  use Kanban.DataCase, async: false

  import Ecto.Changeset, only: [change: 2]
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.Broadcaster
  alias Kanban.Tasks.BulkActions

  @agent "Claude Opus 5.5"

  setup do
    user = user_fixture()
    board = ai_optimized_board_fixture(user)
    cols = board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
    task = claimed(cols, user)
    Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{board.id}")

    %{user: user, scope: user_scope_fixture(user), board: board, cols: cols, task: task}
  end

  defp claimed(cols, user, attrs \\ %{}),
    do: cols["Doing"] |> task_fixture(attrs) |> claim_task_fixture(@agent, user)

  # The agent events sent so far. A broadcast is delivered before it returns,
  # so there is nothing to wait for.
  defp agent_events(events \\ []) do
    receive do
      {:agent_event, payload} -> agent_events([payload | events])
    after
      0 -> Enum.reverse(events)
    end
  end

  defp changes(events), do: Enum.map(events, &{&1.kind, &1.task_id, &1.agent_name})

  describe "a claimed task" do
    test "archiving a claimed task sends one agent event on its board's agents topic", ctx do
      {:ok, _} = Tasks.archive_task(ctx.task)
      assert changes(agent_events()) == [{:change, ctx.task.id, @agent}]
    end

    test "unarchiving a claimed task sends one agent event", ctx do
      {:ok, archived} = Tasks.archive_task(ctx.task)
      agent_events()

      {:ok, _} = Tasks.unarchive_task(archived)
      assert changes(agent_events()) == [{:change, ctx.task.id, @agent}]
    end

    test "deleting a claimed task sends one agent event on its board's agents topic", ctx do
      {:ok, _} = Tasks.delete_task(ctx.task, ctx.user)
      assert changes(agent_events()) == [{:change, ctx.task.id, @agent}]
    end

    test "moving a claimed task to another column sends one agent event", ctx do
      # Leaving Done, last, reopens the task and clears its claim (D525).
      for column <- ["Review", "Ready", "Doing", "Backlog", "Done", "Ready"] do
        {:ok, _} = ctx.task |> Repo.reload!() |> Tasks.move_task(ctx.cols[column], 0)
        assert changes(agent_events()) == [{:change, ctx.task.id, @agent}], column
      end
    end

    # D525: reopening clears the claim, and the pages that show the task as
    # finished still have to hear of it, then and when a person finishes it.
    test "reopening a finished task and finishing it by hand each send an event", ctx do
      finished = fn ->
        {:ok, task} = ctx.cols |> claimed(ctx.user) |> Tasks.move_task(ctx.cols["Done"], 0)
        task = task |> change(completion_summary: "Done") |> Repo.update!()
        agent_events()
        task
      end

      drag = fn task, column -> {:ok, _} = Tasks.move_task(task, ctx.cols[column], 0) end

      bulk = fn task, column ->
        {:ok, _} = BulkActions.move(ctx.scope, ctx.board, [task.id], ctx.cols[column].id)
      end

      for move <- [drag, bulk] do
        task = finished.()
        move.(task, "Doing")
        assert %{claimed_by_agent: nil, claimed_at: nil} = reopened = Repo.reload!(task)
        assert changes(agent_events()) == [{:change, task.id, @agent}]

        move.(reopened, "Done")
        assert changes(agent_events()) == [{:change, task.id, nil}]
      end
    end

    test "a bulk move or archive sends one agent event for each claimed task it changed", ctx do
      second = claimed(ctx.cols, ctx.user)
      unclaimed = task_fixture(ctx.cols["Doing"])
      in_place = ctx.cols["Ready"] |> task_fixture() |> claim_task_fixture(@agent, ctx.user)
      agent_events()

      ids = [ctx.task.id, second.id, unclaimed.id, in_place.id]
      {:ok, %{count: 3}} = BulkActions.move(ctx.scope, ctx.board, ids, ctx.cols["Ready"].id)

      assert changes(agent_events()) ==
               [{:change, ctx.task.id, @agent}, {:change, second.id, @agent}]

      {:ok, %{count: 4}} = BulkActions.archive(ctx.scope, ctx.board, ids)
      archived = for %{kind: :change, task_id: id} <- agent_events(), do: id
      assert Enum.sort(archived) == Enum.sort([ctx.task.id, second.id, in_place.id])
    end

    test "the app's move of an expired claim to Backlog still sends only its :release", ctx do
      an_hour_ago = :second |> DateTime.utc_now() |> DateTime.add(-3600)
      ctx.task |> Ecto.Changeset.change(claim_expires_at: an_hour_ago) |> Repo.update!()

      {:ok, %{moved: true}} = Tasks.move_to_backlog(ctx.scope, ctx.board, ctx.task)
      assert changes(agent_events()) == [{:release, ctx.task.id, @agent}]
    end

    test "the event's payload has the same keys as the other agent events", ctx do
      Broadcaster.broadcast_agent_event(ctx.task, :task_claimed, ctx.board.id)
      {:ok, _} = Tasks.archive_task(ctx.task)

      assert [claim, change] = agent_events()
      assert change |> Map.keys() |> Enum.sort() == [:agent_name, :at, :board_id, :kind, :task_id]
      assert Map.keys(change) == Map.keys(claim)
      assert change.board_id == ctx.board.id
      assert %DateTime{} = change.at
    end
  end

  describe "an edit of who holds a claimed task or who must act on it (D540)" do
    setup ctx do
      %{colleague: user_fixture(), goal: task_fixture(ctx.cols["Backlog"], %{type: :goal})}
    end

    test "update: a new assignee on a held task is announced to the agents pages", ctx do
      agent_events()
      {:ok, _} = Tasks.update_task(ctx.task, %{assigned_to_id: ctx.colleague.id})
      assert changes(agent_events()) == [{:change, ctx.task.id, @agent}]
    end

    test "update: clearing Needs Review is announced", ctx do
      task = claimed(ctx.cols, ctx.user, %{needs_review: true})
      agent_events()

      {:ok, task} = Tasks.update_task(task, %{needs_review: false})
      assert changes(agent_events()) == [{:change, task.id, @agent}]

      {:ok, _} = Tasks.api_update_task(task, %{"needs_review" => true})
      assert changes(agent_events()) == [{:change, task.id, @agent}]
    end

    test "update: a new goal and no goal are each announced", ctx do
      agent_events()

      for goal_id <- [ctx.goal.id, nil] do
        {:ok, _} = ctx.task |> Repo.reload!() |> Tasks.update_task(%{parent_id: goal_id})
        assert changes(agent_events()) == [{:change, ctx.task.id, @agent}]
      end
    end

    test "update: a status set to Open is announced, also when it clears the claim", ctx do
      agent_events()
      {:ok, _} = Tasks.update_task(ctx.task, %{status: :open})
      assert changes(agent_events()) == [{:change, ctx.task.id, @agent}]

      {:ok, done} = ctx.cols |> claimed(ctx.user) |> Tasks.move_task(ctx.cols["Done"], 0)
      agent_events()
      {:ok, reopened} = Tasks.update_task(done, %{status: :open})
      assert reopened.claimed_by_agent == nil
      assert changes(agent_events()) == [{:change, done.id, @agent}]
    end

    test "update: one save is announced once", ctx do
      agent_events()

      attrs = %{
        assigned_to_id: ctx.colleague.id,
        needs_review: true,
        parent_id: ctx.goal.id,
        status: :open,
        title: "Another title"
      }

      {:ok, _} = Tasks.update_task(ctx.task, attrs)
      assert changes(agent_events()) == [{:change, ctx.task.id, @agent}]
    end

    test "update: the same edit on a task nobody holds is not announced", ctx do
      task = task_fixture(ctx.cols["Doing"])
      agent_events()

      attrs = %{assigned_to_id: ctx.colleague.id, needs_review: true, parent_id: ctx.goal.id}
      {:ok, _} = Tasks.update_task(task, attrs)
      assert agent_events() == []
    end

    test "update: a description edit is not announced", ctx do
      agent_events()

      {:ok, _} =
        Tasks.update_task(ctx.task, %{description: "More to read", priority: :critical})

      assert agent_events() == []
    end

    test "a goal's new assignee is announced for each held task it passes to", ctx do
      held = claimed(ctx.cols, ctx.user, %{parent_id: ctx.goal.id})
      _unclaimed = task_fixture(ctx.cols["Ready"], %{parent_id: ctx.goal.id})
      goal = Repo.reload!(ctx.goal)
      agent_events()

      {:ok, _} = Tasks.update_task(goal, %{assigned_to_id: ctx.colleague.id})
      assert Repo.reload!(held).assigned_to_id == ctx.colleague.id
      assert changes(agent_events()) == [{:change, held.id, @agent}]
    end
  end

  # Found by the exploratory session of D540.
  test "a held task that its dependencies block and unblock sends an event each time", ctx do
    held = ctx.cols["Ready"] |> task_fixture() |> claim_task_fixture(@agent, ctx.user)
    unclaimed = task_fixture(ctx.cols["Ready"])
    waited_for = task_fixture(ctx.cols["Doing"])
    agent_events()

    for task <- [held, unclaimed],
        do: {:ok, _} = Tasks.update_task(task, %{dependencies: [waited_for.identifier]})

    assert Repo.reload!(held).status == :blocked
    assert changes(agent_events()) == [{:change, held.id, @agent}]

    {:ok, _} = Tasks.move_task(waited_for, ctx.cols["Done"], 0)
    assert Repo.reload!(held).status != :blocked
    assert changes(agent_events()) == [{:change, held.id, @agent}]
  end

  # An agent is shown to hold a task it made that lies in Doing or Review, also when
  # nobody claimed it (`Kanban.Agents.Claims.holds?/2`).
  describe "a task an agent made and nobody claimed (D540)" do
    setup ctx do
      agent_events()
      %{made: task_fixture(ctx.cols["Backlog"], %{created_by_agent: @agent})}
    end

    defp drag(task, column) do
      {:ok, moved} = task |> Repo.reload!() |> Tasks.move_task(column, 0)
      moved
    end

    test "moving it into or out of Doing and Review by hand sends an event", ctx do
      agent_events()

      for column <- ["Doing", "Review", "Backlog", "Review", "Done"] do
        drag(ctx.made, ctx.cols[column])
        assert changes(agent_events()) == [{:change, ctx.made.id, @agent}], column
      end
    end

    test "a bulk move into and out of Doing sends an event", ctx do
      agent_events()

      for column <- ["Doing", "Backlog"] do
        {:ok, %{count: 1}} =
          BulkActions.move(ctx.scope, ctx.board, [ctx.made.id], ctx.cols[column].id)

        assert changes(agent_events()) == [{:change, ctx.made.id, @agent}], column
      end
    end

    test "archiving, restoring and deleting it in Doing each send an event", ctx do
      task = drag(ctx.made, ctx.cols["Doing"])
      agent_events()

      {:ok, archived} = Tasks.archive_task(task)
      assert changes(agent_events()) == [{:change, task.id, @agent}]
      {:ok, restored} = Tasks.unarchive_task(archived)
      assert changes(agent_events()) == [{:change, task.id, @agent}]
      {:ok, _} = Tasks.delete_task(restored, ctx.user)
      assert changes(agent_events()) == [{:change, task.id, @agent}]
    end

    # Nothing shows who made a task that waits, so the pages have nothing to read.
    test "outside Doing and Review its changes send none", ctx do
      agent_events()
      task = drag(ctx.made, ctx.cols["Ready"])
      {:ok, task} = Tasks.update_task(task, %{needs_review: true})
      {:ok, archived} = Tasks.archive_task(task)
      {:ok, _} = Tasks.delete_task(archived, ctx.user)
      assert agent_events() == []
    end

    test "an edit of a goal it made in Doing sends none", ctx do
      goal = task_fixture(ctx.cols["Doing"], %{type: :goal, created_by_agent: @agent})
      agent_events()
      {:ok, _} = Tasks.update_task(goal, %{needs_review: true})
      assert agent_events() == []
    end
  end

  test "a new status of a goal sends one agent event, a new title none", ctx do
    goal = task_fixture(ctx.cols["Backlog"], %{type: :goal})
    agent_events()

    {:ok, goal} = Tasks.update_task(goal, %{title: "Another title"})
    assert agent_events() == []

    {:ok, _} = Tasks.update_task(goal, %{status: :completed})
    assert changes(agent_events()) == [{:change, goal.id, nil}]
  end

  test "a bulk assignment sends one agent event for each claimed task it changed", ctx do
    second = claimed(ctx.cols, ctx.user)
    unclaimed = task_fixture(ctx.cols["Ready"])
    colleague = user_fixture()
    {:ok, _} = Boards.add_user_to_board(ctx.board, colleague, :modify, ctx.user)
    agent_events()

    ids = [ctx.task.id, second.id, unclaimed.id]
    {:ok, %{count: 3}} = BulkActions.assign(ctx.scope, ctx.board, ids, colleague.id)

    assert agent_events() |> changes() |> Enum.sort() ==
             Enum.sort([{:change, ctx.task.id, @agent}, {:change, second.id, @agent}])
  end

  describe "a change that sends none" do
    test "archiving, deleting or moving a task nobody has claimed sends no agent event", ctx do
      task = task_fixture(ctx.cols["Doing"])
      agent_events()

      {:ok, moved} = Tasks.move_task(task, ctx.cols["Review"], 0)
      {:ok, archived} = Tasks.archive_task(moved)
      {:ok, restored} = Tasks.unarchive_task(archived)
      {:ok, _} = Tasks.delete_task(restored, ctx.user)

      assert agent_events() == []
    end

    test "editing a claimed task's title sends no agent event", ctx do
      {:ok, _} = Tasks.update_task(ctx.task, %{title: "Another title"})
      assert agent_events() == []
    end
  end

  # One test for each of the task's edge cases. The fifth, a viewer of another
  # board, is also in test/kanban_web/live/agents_live/wall_test.exs.
  describe "edge cases" do
    test "a claimed task with no agent name still sends its event", ctx do
      task = claim_task_fixture(ctx.task, nil, ctx.user)
      {:ok, _} = Tasks.archive_task(task)

      assert changes(agent_events()) == [{:change, task.id, nil}]
    end

    test "archiving a goal sends one agent event for each claimed child", ctx do
      goal = task_fixture(ctx.cols["Backlog"], %{type: :goal})
      first = claimed(ctx.cols, ctx.user, %{parent_id: goal.id})
      second = claimed(ctx.cols, ctx.user, %{parent_id: goal.id})
      _unclaimed = task_fixture(ctx.cols["Ready"], %{parent_id: goal.id})
      agent_events()

      {:ok, _} = goal |> Repo.reload!() |> Tasks.archive_task()

      assert agent_events() |> changes() |> Enum.sort() ==
               Enum.sort([{:change, first.id, @agent}, {:change, second.id, @agent}])
    end

    test "reordering a claimed task inside its column sends no agent event", ctx do
      other = task_fixture(ctx.cols["Doing"])
      agent_events()

      {:ok, moved} = Tasks.move_task(ctx.task, ctx.cols["Doing"], 1)
      assert moved.position > Repo.reload!(other).position
      :ok = Tasks.reorder_tasks(ctx.cols["Doing"], [ctx.task.id, other.id])

      assert agent_events() == []
    end

    test "a refused archive, delete or move sends no agent event", ctx do
      %{task: task, cols: cols, board: board, scope: scope} = ctx
      _dependent = dependent_on(task, cols["Backlog"])
      foreign = user_fixture() |> ai_optimized_board_fixture() |> first_task()
      full = cols["Review"] |> Ecto.Changeset.change(wip_limit: 1) |> Repo.update!()
      _filler = task_fixture(full)
      agent_events()

      # Refused before anything is written.
      assert {:error, %Ecto.Changeset{}} = Tasks.archive_task(task, %{archive_reason: :duplicate})
      assert {:error, :has_dependents} = Tasks.delete_task(task, ctx.user)
      assert {:error, :wip_limit_reached} = Tasks.move_task(task, full, 0)

      # Refused inside the transaction, which rolls back.
      assert {:error, :not_found} = BulkActions.archive(scope, board, [task.id, foreign.id])
      assert {:error, :wip_limit_reached} = BulkActions.move(scope, board, [task.id], full.id)

      assert agent_events() == []
      assert %{archived_at: nil, column_id: column_id} = Repo.reload!(task)
      assert column_id == cols["Doing"].id
    end

    test "the event reaches only the agents topic of the task's own board", ctx do
      other = ai_optimized_board_fixture(ctx.user)
      Phoenix.PubSub.unsubscribe(Kanban.PubSub, "agents:#{ctx.board.id}")
      Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{other.id}")

      {:ok, moved} = Tasks.move_task(ctx.task, ctx.cols["Review"], 0)
      {:ok, archived} = Tasks.archive_task(moved)
      {:ok, restored} = Tasks.unarchive_task(archived)
      {:ok, _} = Tasks.delete_task(restored, ctx.user)

      assert agent_events() == []
    end
  end

  defp first_task(board), do: board |> Columns.list_columns() |> hd() |> task_fixture()

  defp dependent_on(task, column) do
    {:ok, dependent} =
      Tasks.create_task(column, %{"title" => "Waits", "dependencies" => [task.identifier]})

    dependent
  end
end
