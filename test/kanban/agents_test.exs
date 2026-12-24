defmodule Kanban.AgentsTest do
  use Kanban.DataCase

  import Ecto.Query, only: [from: 2]
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Agents
  alias Kanban.Agents.Agent
  alias Kanban.Agents.Event
  alias Kanban.Tasks
  alias Kanban.Tasks.TaskClaim

  setup do
    user = user_fixture()
    board = board_fixture(user)
    column = column_fixture(board)
    %{user: user, board: board, column: column}
  end

  describe "fetch_tasks/1 board filtering and cap" do
    setup %{user: user} do
      %{scope: Scope.for_user(user)}
    end

    test "without board_id returns the scope-only set",
         %{column: column, scope: scope} do
      task_fixture(column)
      assert length(Agents.fetch_tasks(scope: scope)) == 1
    end

    test "board_id restricts the fetch to that board", %{
      user: user,
      board: board,
      column: column,
      scope: scope
    } do
      other_column = user |> board_fixture() |> column_fixture()
      kept = task_fixture(column)
      _dropped = task_fixture(other_column)

      result = Agents.fetch_tasks(scope: scope, board_id: board.id)
      assert Enum.map(result, & &1.id) == [kept.id]
    end

    test "board_id for a board the user cannot access returns empty", %{scope: scope} do
      foreign_board = user_fixture() |> board_fixture()
      foreign_column = column_fixture(foreign_board)
      _foreign = task_fixture(foreign_column)

      # BoardScope membership — not the board_id filter — is the guard: the
      # foreign board's task is absent from the scope-only fetch too, and the
      # board_id filter then intersects to the same empty set.
      assert Agents.fetch_tasks(scope: scope) == []
      assert Agents.fetch_tasks(scope: scope, board_id: foreign_board.id) == []
    end

    test "applies no time window (all rows under the cap)",
         %{column: column, scope: scope} do
      # There is no time filter (W3180 removed the /agents time-range menu) —
      # but the fetch is still bounded by the row cap (see the cap tests
      # below). With one row, well under the cap, it returns however old it is.
      column |> task_fixture() |> backdate_updated_at(~N[2020-01-01 00:00:00])

      assert length(Agents.fetch_tasks(scope: scope)) == 1
    end

    test "the fetch is bounded by :max_tasks and returns the most recent (D125)",
         %{column: column, scope: scope} do
      # Root cause 1: the unwindowed fetch issued an unbounded full-history
      # Repo.all. It is now capped and ordered by updated_at desc, so it can
      # never scan the whole history.
      newest = task_fixture(column)
      middle = task_fixture(column)
      oldest = task_fixture(column)
      backdate_updated_at(newest, days_ago_naive(1))
      backdate_updated_at(middle, days_ago_naive(2))
      backdate_updated_at(oldest, days_ago_naive(3))

      ids =
        scope
        |> then(&Agents.fetch_tasks(scope: &1, max_tasks: 2))
        |> Enum.map(& &1.id)

      # Only the 2 most-recently-updated tasks survive the cap, newest first.
      assert ids == [newest.id, middle.id]
      refute oldest.id in ids
    end

    test "the cap applies even without a max_tasks override, ordered most-recent-first (D125)",
         %{column: column, scope: scope} do
      # The default @default_task_cap is far larger than the test data, so all
      # rows return — but always in updated_at-desc order, proving the ORDER BY
      # that makes the cap activity-relevant is applied on the default path too.
      older = task_fixture(column)
      newer = task_fixture(column)
      backdate_updated_at(older, days_ago_naive(2))
      backdate_updated_at(newer, days_ago_naive(1))

      ids =
        scope
        |> then(&Agents.fetch_tasks(scope: &1))
        |> Enum.map(& &1.id)

      assert ids == [newer.id, older.id]
    end

    defp days_ago_naive(days) do
      NaiveDateTime.utc_now()
      |> NaiveDateTime.add(-days * 86_400, :second)
      |> NaiveDateTime.truncate(:second)
    end

    defp backdate_updated_at(%{id: id} = task, %NaiveDateTime{} = at) do
      from(t in Tasks.Task, where: t.id == ^id)
      |> Repo.update_all(set: [updated_at: at])

      task
    end
  end

  describe "fetch_tasks/1 projection (W1733)" do
    setup %{user: user, column: column} do
      owned =
        column
        |> task_fixture(%{created_by_agent: "Claude", completed_by_agent: "Claude"})
        |> Ecto.Changeset.change(%{created_by_id: user.id, completed_by_id: user.id})
        |> Repo.update!()

      _unowned = task_fixture(column, %{created_by_agent: "Codex"})

      %{scope: Scope.for_user(user), owned: owned}
    end

    test "returns lightweight projected maps, not Task structs, with only the audited keys",
         %{scope: scope} do
      task =
        Agents.fetch_tasks(scope: scope)
        |> Enum.find(&(&1.created_by_agent == "Claude"))

      refute match?(%Kanban.Tasks.Task{}, task)

      assert task |> Map.keys() |> Enum.sort() ==
               Enum.sort([
                 :id,
                 :identifier,
                 :title,
                 :type,
                 :status,
                 :parent_id,
                 :claimed_at,
                 :claim_recorded_at,
                 :claim_expires_at,
                 :completed_at,
                 :reviewed_at,
                 :review_requested_at,
                 :archived_at,
                 :inserted_at,
                 :updated_at,
                 :created_by_agent,
                 :completed_by_agent,
                 :claimed_by_agent,
                 :last_signal_at,
                 :returned_to_doing_at,
                 :review_status,
                 :needs_review,
                 :time_spent_minutes,
                 :board_id,
                 :column,
                 :created_by,
                 :completed_by,
                 :assigned_to
               ])

      # The heavy JSONB/text columns are never transferred.
      refute Map.has_key?(task, :description)
      refute Map.has_key?(task, :review_report)
      refute Map.has_key?(task, :changed_files)
    end

    test "gives the latest claim to the microsecond, nil for a task never claimed",
         %{scope: scope, owned: owned} do
      latest = ~U[2026-12-23 10:00:05.700000Z]
      for at <- [~U[2026-12-23 09:00:00.100000Z], latest], do: TaskClaim.record(owned.id, at)

      tasks = Agents.fetch_tasks(scope: scope)
      recorded = Map.new(tasks, &{&1.created_by_agent, &1.claim_recorded_at})

      assert recorded == %{"Claude" => latest, "Codex" => nil}
    end

    test "resolves the column name and owner maps via joins, nil for absent owners",
         %{scope: scope, user: user, column: column} do
      tasks = Agents.fetch_tasks(scope: scope)
      owned = Enum.find(tasks, &(&1.created_by_agent == "Claude"))
      unowned = Enum.find(tasks, &(&1.created_by_agent == "Codex"))

      assert owned.column == %{name: column.name}
      assert owned.created_by == %{id: user.id, name: user.name, email: user.email}
      assert owned.completed_by == %{id: user.id, name: user.name, email: user.email}

      # An absent owner is a genuine nil (not an all-nil map), so the shared
      # identity helpers still fall back to the "none" sentinel (W1244).
      assert unowned.created_by == nil
      assert unowned.completed_by == nil
      assert Agents.to_owner_map(unowned.created_by) == nil

      assert unowned.created_by |> Agents.to_owner_map() |> Agents.owner_key_for_owner() ==
               "none"
    end

    test "issues exactly one query with no preload", %{scope: scope} do
      assert count_projection_queries(fn -> Agents.fetch_tasks(scope: scope) end) == 1
    end

    defp count_projection_queries(fun) do
      ref = :counters.new(1, [])
      handler_id = "w1733-qc-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        handler_id,
        [:kanban, :repo, :query],
        fn _event, _measurements, _metadata, _config -> :counters.add(ref, 1, 1) end,
        nil
      )

      try do
        fun.()
      after
        :telemetry.detach(handler_id)
      end

      :counters.get(ref, 1)
    end
  end

  describe "claimer projection and fetch_current_claims/1 (W3170)" do
    setup %{user: user, board: board} do
      %{
        scope: Scope.for_user(user),
        doing: column_fixture(board, %{name: "Doing"}),
        review: column_fixture(board, %{name: "Review"}),
        done: column_fixture(board, %{name: "Done"})
      }
    end

    test "Queries fetch_tasks returns the new projection keys", ctx do
      claimed = ctx.doing |> task_fixture() |> claim_task_fixture("Runner", ctx.user)
      unclaimed = task_fixture(ctx.doing, %{created_by_agent: "Writer"})

      tasks = Agents.fetch_tasks(scope: ctx.scope)
      projected = Enum.find(tasks, &(&1.id == claimed.id))
      bare = Enum.find(tasks, &(&1.id == unclaimed.id))

      assert projected.claimed_by_agent == "Runner"
      assert projected.last_signal_at == claimed.last_signal_at

      assert projected.assigned_to == %{
               id: ctx.user.id,
               name: ctx.user.name,
               email: ctx.user.email
             }

      # An absent claimer owner is a genuine nil, like created_by/completed_by.
      assert bare.claimed_by_agent == nil
      assert bare.last_signal_at == nil
      assert bare.assigned_to == nil
    end

    test "the bridged fetch carries the claimer fields too", ctx do
      target = delivery_target_fixture(ctx.user)
      goal = task_fixture(ctx.doing, %{type: :goal})
      {:ok, _} = Tasks.update_task(goal, %{target_id: target.id})

      ctx.doing
      |> task_fixture(%{parent_id: goal.id})
      |> claim_task_fixture("Runner", ctx.user)

      assert [%{claimed_by_agent: "Runner", assigned_to: %{id: id}}] =
               Agents.fetch_target_bridged_tasks(scope: ctx.scope)

      assert id == ctx.user.id
    end

    test "returns live claims in Doing and Review, whatever their age", ctx do
      old = ctx.doing |> task_fixture() |> claim_task_fixture("Runner", ctx.user)
      review = ctx.review |> task_fixture() |> claim_task_fixture("Runner", ctx.user)
      backdate_updated_at(old, NaiveDateTime.add(NaiveDateTime.utc_now(), -90, :day))

      ids = [scope: ctx.scope] |> Agents.fetch_current_claims() |> Enum.map(& &1.id)

      assert Enum.sort(ids) == Enum.sort([old.id, review.id])
    end

    test "leaves out Done, archived, unclaimed and goal tasks", ctx do
      ctx.done |> task_fixture() |> claim_task_fixture("Runner", ctx.user)

      ctx.doing
      |> task_fixture()
      |> claim_task_fixture("Runner", ctx.user, %{
        archived_at: DateTime.utc_now() |> DateTime.truncate(:second)
      })

      task_fixture(ctx.doing, %{created_by_agent: "Writer", status: :in_progress})
      ctx.doing |> task_fixture(%{type: :goal}) |> claim_task_fixture("Runner", ctx.user)

      assert Agents.fetch_current_claims(scope: ctx.scope) == []
    end

    test "stays inside the viewer's boards and the selected board", ctx do
      stranger = user_fixture()
      stranger_doing = stranger |> board_fixture() |> column_fixture(%{name: "Doing"})
      stranger_doing |> task_fixture() |> claim_task_fixture("Runner", stranger)

      other_doing = ctx.user |> board_fixture() |> column_fixture(%{name: "Doing"})
      mine = ctx.doing |> task_fixture() |> claim_task_fixture("Runner", ctx.user)
      elsewhere = other_doing |> task_fixture() |> claim_task_fixture("Runner", ctx.user)

      all_ids = [scope: ctx.scope] |> Agents.fetch_current_claims() |> Enum.map(& &1.id)
      assert Enum.sort(all_ids) == Enum.sort([mine.id, elsewhere.id])

      assert [%{id: id}] = Agents.fetch_current_claims(scope: ctx.scope, board_id: ctx.board.id)
      assert id == mine.id
    end

    test "a board removed from the viewer's access drops its claims", ctx do
      owner = user_fixture()
      shared = board_fixture(owner)
      shared_doing = column_fixture(shared, %{name: "Doing"})
      shared_doing |> task_fixture() |> claim_task_fixture("Runner", owner)

      {:ok, _} = Kanban.Boards.add_user_to_board(shared, ctx.user, :read_only, owner)
      assert [_] = Agents.fetch_current_claims(scope: ctx.scope)

      {:ok, _} = Kanban.Boards.remove_user_from_board(shared, ctx.user, owner)
      assert Agents.fetch_current_claims(scope: ctx.scope) == []
    end

    test "issues exactly one query", ctx do
      ctx.doing |> task_fixture() |> claim_task_fixture("Runner", ctx.user)

      assert count_projection_queries(fn -> Agents.fetch_current_claims(scope: ctx.scope) end) ==
               1
    end

    test "Events claim actor is the claimer", ctx do
      ctx.doing
      |> task_fixture(%{created_by_agent: "Writer"})
      |> claim_task_fixture("Runner", ctx.user)

      claim = [scope: ctx.scope] |> Agents.recent_activity() |> Enum.find(&(&1.kind == :claim))

      assert claim.actor == "Runner"
      assert claim.owner == %{id: ctx.user.id, name: ctx.user.name, email: ctx.user.email}
    end
  end

  describe "fetch_target_bridged_tasks/1 (D122)" do
    setup %{user: user} do
      %{scope: Scope.for_user(user)}
    end

    test "returns only tasks whose parent goal is assigned to a target", %{
      column: column,
      scope: scope
    } do
      target = delivery_target_fixture(scope.user)
      goal_on_target = task_fixture(column, %{type: :goal})
      {:ok, goal_on_target} = Tasks.update_task(goal_on_target, %{target_id: target.id})
      goal_without_target = task_fixture(column, %{type: :goal})

      kept = task_fixture(column, %{parent_id: goal_on_target.id})
      _no_parent = task_fixture(column)
      _parent_has_no_target = task_fixture(column, %{parent_id: goal_without_target.id})

      result = Agents.fetch_target_bridged_tasks(scope: scope)
      assert Enum.map(result, & &1.id) == [kept.id]
    end

    test "excludes goal-type tasks even when they carry a target", %{
      column: column,
      scope: scope
    } do
      target = delivery_target_fixture(scope.user)
      parent = task_fixture(column, %{type: :goal})
      {:ok, parent} = Tasks.update_task(parent, %{target_id: target.id})
      # A goal whose own parent is a target-bearing goal is still type :goal and
      # must be excluded (the rollup bridges work tasks, not goals). Goals can
      # no longer be nested (D354), so the row is inserted directly, in the
      # shape pre-D354 data still has.
      Kanban.Repo.insert!(%Kanban.Tasks.Task{
        title: "Nested goal written before D354",
        type: :goal,
        parent_id: parent.id,
        column_id: column.id,
        position: 99,
        identifier: parent.identifier,
        target_id: target.id
      })

      assert Agents.fetch_target_bridged_tasks(scope: scope) == []
    end

    test "is board-scoped: a foreign board's bridged task is excluded", %{
      column: column,
      scope: scope
    } do
      target = delivery_target_fixture(scope.user)
      goal = task_fixture(column, %{type: :goal})
      {:ok, goal} = Tasks.update_task(goal, %{target_id: target.id})
      kept = task_fixture(column, %{parent_id: goal.id})

      other = user_fixture()
      other_column = other |> board_fixture() |> column_fixture()
      foreign_target = delivery_target_fixture(other)
      foreign_goal = task_fixture(other_column, %{type: :goal})
      {:ok, foreign_goal} = Tasks.update_task(foreign_goal, %{target_id: foreign_target.id})
      _foreign_task = task_fixture(other_column, %{parent_id: foreign_goal.id})

      result = Agents.fetch_target_bridged_tasks(scope: scope)
      assert Enum.map(result, & &1.id) == [kept.id]
    end

    test "returns projected maps (not structs) carrying the column, owners and parent bridge (W1735)",
         %{column: column, scope: scope} do
      target = delivery_target_fixture(scope.user)
      goal = task_fixture(column, %{type: :goal})
      {:ok, goal} = Tasks.update_task(goal, %{target_id: target.id})
      task_fixture(column, %{parent_id: goal.id, created_by_agent: "Ada"})

      [task] = Agents.fetch_target_bridged_tasks(scope: scope)

      refute match?(%Kanban.Tasks.Task{}, task)
      # The column name and owners resolve via the join, shape-compatible with
      # fetch_tasks/1; the parent goal carries only the two fields the bridge reads.
      assert task.column == %{name: column.name}
      assert task.created_by == nil
      assert task.completed_by == nil
      assert task.parent == %{id: goal.id, target_id: target.id}

      # No heavy JSONB/text columns of the task or the parent goal are selected.
      refute Map.has_key?(task, :description)
      refute Map.has_key?(task, :review_report)
    end

    test "issues exactly one query with no preload (W1735)", %{column: column, scope: scope} do
      target = delivery_target_fixture(scope.user)
      goal = task_fixture(column, %{type: :goal})
      {:ok, _} = Tasks.update_task(goal, %{target_id: target.id})
      task_fixture(column, %{parent_id: goal.id, created_by_agent: "Ada"})

      assert count_projection_queries(fn -> Agents.fetch_target_bridged_tasks(scope: scope) end) ==
               1
    end
  end

  describe "list_agents/1" do
    test "returns an empty list when no tasks exist" do
      assert Agents.list_agents() == []
    end

    test "returns distinct non-nil agent names across created_by_agent and completed_by_agent",
         %{column: column} do
      {:ok, _} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Claude"})
      {:ok, _} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Claude"})
      {:ok, _} = column |> task_fixture() |> Tasks.update_task(%{completed_by_agent: "Codex"})
      _bare = task_fixture(column)

      # Ordering is asserted separately; here we only care about the set of
      # distinct names, so compare order-independently.
      names = Agents.list_agents() |> Enum.map(& &1.name) |> Enum.sort()
      assert names == ["Claude", "Codex"]
    end

    test "orders agents by most recent activity, newest first", %{column: column} do
      recent = DateTime.utc_now() |> DateTime.truncate(:second)
      older = DateTime.add(recent, -3600, :second)

      # "Zoe" is alphabetically last but most recently active, so a recency
      # ordering must place her above "Adam" — proving it is not alphabetical.
      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Adam", claimed_at: older})

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Zoe", claimed_at: recent})

      names = Agents.list_agents() |> Enum.map(& &1.name)
      assert names == ["Zoe", "Adam"]
    end

    test "breaks recency ties alphabetically by name", %{column: column} do
      at = DateTime.utc_now() |> DateTime.truncate(:second)

      # Both agents derive their recency from the same task timestamp, so the
      # tie must break on name for a stable, non-flaky order.
      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Zeta",
          completed_by_agent: "Alpha",
          completed_at: at,
          status: :completed
        })

      names = Agents.list_agents() |> Enum.map(& &1.name)
      assert names == ["Alpha", "Zeta"]
    end

    test "sorts an agent whose only timestamp is task creation to the bottom",
         %{column: column} do
      {:ok, idle} =
        column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Idle"})

      # Backdate the idle agent's only timestamp (task creation) well into the
      # past so it is unambiguously older than the active agent's activity.
      backdate_query = from(t in Kanban.Tasks.Task, where: t.id == ^idle.id)
      Repo.update_all(backdate_query, set: [inserted_at: ~N[2020-01-01 00:00:00]])

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Active",
          completed_at: DateTime.utc_now() |> DateTime.truncate(:second),
          status: :completed
        })

      names = Agents.list_agents() |> Enum.map(& &1.name)
      assert names == ["Active", "Idle"]
    end

    test "infers :working when the agent has a task in the Doing column", %{board: board} do
      doing = column_fixture(board, %{name: "Doing"})

      {:ok, task} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Claude", status: :in_progress})

      [%Agent{name: "Claude", status: :working, current_task: current}] = Agents.list_agents()

      assert current == %{
               identifier: task.identifier,
               title: task.title,
               parent_id: nil,
               claimed_at: nil
             }
    end

    test "infers :waiting when the agent's only in-progress tasks are in the Review column",
         %{board: board} do
      review = column_fixture(board, %{name: "Review"})

      # A task that needs review is moved to the Review column but deliberately
      # keeps the :in_progress status until approval — the agent is waiting, not
      # working, and there must be no current-task pill.
      {:ok, _} =
        review
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          completed_at: DateTime.utc_now() |> DateTime.truncate(:second),
          status: :in_progress,
          needs_review: true
        })

      [%Agent{name: "Claude", status: :waiting, current_task: nil}] = Agents.list_agents()
    end

    test "prefers the Doing-column task as current when work spans Doing and Review",
         %{board: board} do
      doing = column_fixture(board, %{name: "Doing"})
      review = column_fixture(board, %{name: "Review"})

      {:ok, _review_task} =
        review
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Claude", status: :in_progress})

      {:ok, doing_task} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Claude", status: :in_progress})

      [%Agent{name: "Claude", status: :working, current_task: current}] = Agents.list_agents()

      assert current == %{
               identifier: doing_task.identifier,
               title: doing_task.title,
               parent_id: nil,
               claimed_at: nil
             }
    end

    test "an archived task in Doing or Review sets neither status, stuck nor current task",
         %{board: board} do
      doing = column_fixture(board, %{name: "Doing"})
      review = column_fixture(board, %{name: "Review"})
      stale = DateTime.utc_now() |> DateTime.add(-2, :hour) |> DateTime.truncate(:second)

      for {column, name} <- [{doing, "InDoing"}, {review, "InReview"}] do
        {:ok, task} =
          column
          |> task_fixture()
          |> Tasks.update_task(%{created_by_agent: name, status: :in_progress, claimed_at: stale})

        task |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second)) |> Repo.update!()
      end

      agents = Map.new(Agents.list_agents(), &{&1.name, &1})

      for name <- ["InDoing", "InReview"] do
        assert %Agent{status: :idle, stuck: false, current_task: nil, dormant: false} =
                 agents[name]
      end
    end

    test "infers :idle when the agent's only tasks are in the Done column", %{board: board} do
      done = column_fixture(board, %{name: "Done"})

      {:ok, _} =
        done
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          completed_at: DateTime.utc_now() |> DateTime.truncate(:second),
          status: :completed
        })

      [%Agent{name: "Claude", status: :idle, current_task: nil}] = Agents.list_agents()
    end

    test "infers :idle otherwise", %{column: column, user: user} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          completed_at: now,
          status: :completed,
          needs_review: true,
          reviewed_at: now,
          reviewed_by_id: user.id,
          review_status: :approved
        })

      [%Agent{name: "Claude", status: :idle}] = Agents.list_agents()
    end

    test "scope filters to boards the user can access", %{column: column} do
      {:ok, _} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Claude"})

      other_user = user_fixture()
      scope = Scope.for_user(other_user)

      assert Agents.list_agents(scope: scope) == []
    end

    test "a task with distinct created_by_agent and completed_by_agent emits two agents",
         %{column: column} do
      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Codex",
          completed_at: DateTime.utc_now() |> DateTime.truncate(:second),
          status: :completed
        })

      agents = Agents.list_agents()
      names = Enum.map(agents, & &1.name)
      assert names == ["Claude", "Codex"]

      Enum.each(agents, fn agent ->
        assert agent.today == 1
      end)
    end
  end

  describe "recent_activity/1" do
    test "returns an empty list when no tasks exist" do
      assert Agents.recent_activity() == []
    end

    test "emits :create, :claim, :complete, and :review events from task timestamps",
         %{column: column, user: user} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          claimed_at: now,
          completed_at: now,
          reviewed_at: now,
          reviewed_by_id: user.id,
          review_status: :approved
        })

      kinds = Agents.recent_activity() |> Enum.map(& &1.kind) |> Enum.sort()
      assert kinds == [:claim, :complete, :create, :review]
    end

    test "each event carries its task's parent goal id so the feed can resolve per-row goals (D121)",
         %{column: column} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      goal = task_fixture(column, %{type: :goal, title: "Ship it"})

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          parent_id: goal.id,
          claimed_at: now
        })

      for event <- Agents.recent_activity(), event.identifier != goal.identifier do
        assert event.parent_id == goal.id
      end
    end

    test "the :claim event actor is the completing agent, falling back to the creator (D82)",
         %{column: column} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      # Completed task: the claim actor is the agent that worked/completed it.
      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Creator",
          completed_by_agent: "Worker",
          claimed_at: now,
          completed_at: now
        })

      claim = Agents.recent_activity() |> Enum.find(&(&1.kind == :claim))
      assert claim.actor == "Worker"
    end

    test "the :claim event actor falls back to the creating agent when not yet completed (D82)",
         %{column: column} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Creator", claimed_at: now})

      claim = Agents.recent_activity() |> Enum.find(&(&1.kind == :claim))
      assert claim.actor == "Creator"
    end

    test "derives the event owner from the same Task->User associations", %{column: column} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      owner_user = user_fixture(%{name: "Jeffrey"})

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          created_by_id: owner_user.id,
          completed_by_id: owner_user.id,
          claimed_at: now,
          completed_at: now
        })

      for event <- Agents.recent_activity() do
        assert event.owner.id == owner_user.id
        assert event.owner.name == "Jeffrey"
      end
    end

    test "event owner is nil when no user association can be derived", %{column: column} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          claimed_at: now,
          completed_at: now
        })

      for event <- Agents.recent_activity() do
        assert event.owner == nil
      end
    end

    test "respects the :limit option", %{column: column} do
      Enum.each(1..10, fn _ -> task_fixture(column) end)

      assert Agents.recent_activity(limit: 3) |> length() == 3
    end

    test "events are sorted by :at descending", %{column: column} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      earlier = DateTime.add(now, -3600, :second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{claimed_at: earlier, completed_at: now})

      [first | rest] = Agents.recent_activity()

      Enum.each(rest, fn event ->
        assert DateTime.compare(first.at, event.at) in [:gt, :eq]
      end)
    end

    test "attaches cycle_time_minutes only to :complete events", %{column: column} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          completed_by_agent: "Claude",
          claimed_at: now,
          completed_at: now,
          time_spent_minutes: 42
        })

      events = Agents.recent_activity()
      complete = Enum.find(events, &(&1.kind == :complete))
      claim = Enum.find(events, &(&1.kind == :claim))

      assert complete.cycle_time_minutes == 42
      assert claim.cycle_time_minutes == nil
    end

    test "returns %Event{} structs", %{column: column} do
      task_fixture(column)
      assert [%Event{} | _] = Agents.recent_activity()
    end

    test "scope filters events to boards the user can access", %{column: column} do
      task_fixture(column)
      other_scope = Scope.for_user(user_fixture())

      assert Agents.recent_activity(scope: other_scope) == []
    end
  end

  describe "header_stats/1" do
    test "returns zeros when no tasks exist" do
      assert Agents.header_stats() == %{
               created_today: 0,
               claimed_today: 0,
               completed_today: 0,
               approved_today: 0
             }
    end

    test "counts claimed_today, completed_today, approved_today against today",
         %{column: column, user: user} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          claimed_at: now,
          completed_at: now,
          reviewed_at: now,
          reviewed_by_id: user.id,
          review_status: :approved
        })

      stats = Agents.header_stats()
      assert stats.claimed_today == 1
      assert stats.completed_today == 1
      assert stats.approved_today == 1
    end

    test "excludes rejected reviews from approved_today", %{column: column, user: user} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          reviewed_at: now,
          reviewed_by_id: user.id,
          review_status: :rejected
        })

      assert Agents.header_stats().approved_today == 0
    end

    test "counts a completion under the user's local today even when its UTC instant is the next UTC day",
         %{column: column} do
      tz = "America/New_York"
      {:ok, local_now} = DateTime.now(tz)
      local_today = DateTime.to_date(local_now)
      # 23:30 local today in a west zone lands on the NEXT UTC day — a UTC-date
      # comparison would mislabel it; the local-date comparison must not.
      {:ok, local_dt} = DateTime.new(local_today, ~T[23:30:00], tz)
      utc_completed = local_dt |> DateTime.shift_zone!("Etc/UTC") |> DateTime.truncate(:second)

      {:ok, task} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{completed_at: utc_completed, time_spent_minutes: 45})

      stats = Agents.header_stats_from([task], tz)
      assert stats.completed_today == 1
    end

    # W3180: the cycle-time card left /agents, so the header map no longer
    # carries a cycle time.
    test "header stats carry no cycle time", %{column: column} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, task} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{completed_at: now, time_spent_minutes: 45})

      refute [task]
             |> Agents.header_stats_from("Etc/UTC")
             |> Map.has_key?(:avg_cycle_minutes)
    end

    test "an unknown timezone falls back to UTC", %{column: column} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, task} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          claimed_at: now,
          completed_at: now,
          time_spent_minutes: 30
        })

      # A malformed zone must not raise; it behaves exactly like Etc/UTC.
      assert Agents.header_stats_from([task], "Not/AZone") ==
               Agents.header_stats_from([task], "Etc/UTC")
    end

    test "scope isolates header stats to the requested user", %{column: column, user: user} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          claimed_at: now,
          completed_at: now,
          reviewed_at: now,
          reviewed_by_id: user.id,
          review_status: :approved
        })

      assert Agents.header_stats(scope: Scope.for_user(user)) == %{
               created_today: 1,
               claimed_today: 1,
               completed_today: 1,
               approved_today: 1
             }

      assert Agents.header_stats(scope: Scope.for_user(user_fixture())) == %{
               created_today: 0,
               claimed_today: 0,
               completed_today: 0,
               approved_today: 0
             }
    end

    test "counts created_today against the local today, excluding tasks created earlier",
         %{column: column} do
      # A freshly inserted fixture is created "today"; another is backdated.
      _today_task = task_fixture(column)
      old_task = task_fixture(column)

      from(t in Kanban.Tasks.Task, where: t.id == ^old_task.id)
      |> Repo.update_all(set: [inserted_at: ~N[2020-01-01 00:00:00]])

      assert Agents.header_stats().created_today == 1
    end

    test "created_today counts a task created late on the local day even when its UTC instant is the next UTC day",
         %{column: column} do
      tz = "America/New_York"
      {:ok, local_now} = DateTime.now(tz)
      local_today = DateTime.to_date(local_now)
      # 23:30 local today in a west zone lands on the NEXT UTC day; inserted_at is
      # naive UTC, so the local-date comparison must still place it on today.
      {:ok, local_dt} = DateTime.new(local_today, ~T[23:30:00], tz)
      naive_utc = local_dt |> DateTime.shift_zone!("Etc/UTC") |> DateTime.to_naive()

      task = task_fixture(column)

      from(t in Kanban.Tasks.Task, where: t.id == ^task.id)
      |> Repo.update_all(set: [inserted_at: naive_utc])

      task = Repo.get!(Kanban.Tasks.Task, task.id)
      assert Agents.header_stats_from([task], tz).created_today == 1
    end
  end

  describe "displayed_roster/1" do
    test "drops dormant agents and keeps the order of the rest, subagents included (W3171)" do
      agents = [
        %Agent{name: "B", dormant: false},
        %Agent{name: "Ghost", dormant: true},
        %Agent{name: "B (stride:task-runner)", dormant: false},
        %Agent{name: "A", dormant: false}
      ]

      assert agents |> Agents.displayed_roster() |> Enum.map(& &1.name) ==
               ["B", "B (stride:task-runner)", "A"]
    end

    test "drops a dormant agent and returns [] for []" do
      assert Agents.displayed_roster([%Agent{name: "X (y)", dormant: true}]) == []
      assert Agents.displayed_roster([]) == []
    end
  end

  describe "live_order/2 (W3182)" do
    @now ~U[2026-06-01 12:00:00Z]

    defp live_agent(name, attrs) do
      struct!(%Agent{name: name, status: :idle}, attrs)
    end

    defp claimed(seconds_ago) do
      %{
        identifier: "W1",
        title: "T",
        parent_id: nil,
        claimed_at: DateTime.add(@now, -seconds_ago, :second)
      }
    end

    defp active(seconds_ago),
      do: @now |> DateTime.add(-seconds_ago, :second) |> DateTime.to_naive()

    defp live_names(agents), do: agents |> Agents.live_order(@now) |> Enum.map(& &1.name)

    test "puts stuck agents first" do
      agents = [
        live_agent("Idle", last_active_at: active(10)),
        live_agent("Working", status: :working, current_task: claimed(7200)),
        live_agent("Waiting", status: :waiting, last_active_at: active(5)),
        live_agent("Stuck", status: :working, stuck: true, current_task: claimed(3700))
      ]

      assert live_names(agents) == ["Stuck", "Working", "Waiting", "Idle"]
    end

    test "orders working agents by time on their current task, longest first" do
      agents = [
        live_agent("Short", status: :working, current_task: claimed(60)),
        live_agent("Long", status: :working, current_task: claimed(3000)),
        live_agent("Middle", status: :working, current_task: claimed(600))
      ]

      assert live_names(agents) == ["Long", "Middle", "Short"]
    end

    test "orders stuck agents by time on their current task, longest first" do
      agents = [
        live_agent("Stuck later", status: :working, stuck: true, current_task: claimed(3700)),
        live_agent("Stuck earlier", status: :working, stuck: true, current_task: claimed(9000))
      ]

      assert live_names(agents) == ["Stuck earlier", "Stuck later"]
    end

    test "puts waiting before idle and idle by recency" do
      agents = [
        live_agent("Idle old", last_active_at: active(9000)),
        live_agent("Idle never", last_active_at: nil),
        live_agent("Waiting", status: :waiting, last_active_at: active(8000)),
        live_agent("Idle recent", last_active_at: active(30))
      ]

      assert live_names(agents) == ["Waiting", "Idle recent", "Idle old", "Idle never"]
    end

    test "puts dormant agents last" do
      agents = [
        live_agent("Dormant", dormant: true, last_active_at: active(30 * 86_400)),
        live_agent("Idle", last_active_at: active(20 * 86_400))
      ]

      assert live_names(agents) == ["Idle", "Dormant"]
    end

    test "a stuck agent that is also waiting is listed first" do
      agents = [
        live_agent("Working", status: :working, current_task: claimed(9999)),
        live_agent("Stuck waiting", status: :waiting, stuck: true, current_task: claimed(10))
      ]

      assert live_names(agents) == ["Stuck waiting", "Working"]
    end

    test "breaks ties by name then owner" do
      task = claimed(600)

      agents = [
        live_agent("B", status: :working, current_task: task, owner_key: "1"),
        live_agent("A", status: :working, current_task: task, owner_key: "2"),
        live_agent("A", status: :working, current_task: task, owner_key: "1")
      ]

      ordered = Agents.live_order(agents, @now)

      assert Enum.map(ordered, &{&1.name, &1.owner_key}) == [{"A", "1"}, {"A", "2"}, {"B", "1"}]
      assert agents |> Enum.reverse() |> Agents.live_order(@now) == ordered
    end

    test "returns an empty list for no agents" do
      assert Agents.live_order([], @now) == []
    end

    test "keeps a working agent with no claimed_at after those with one" do
      agents = [
        live_agent("No claim", status: :working, current_task: %{claimed(0) | claimed_at: nil}),
        live_agent("No task", status: :working, current_task: nil),
        live_agent("Claimed", status: :working, current_task: claimed(5))
      ]

      assert live_names(agents) == ["Claimed", "No claim", "No task"]
    end
  end

  describe "working_count_from/1 (W3172)" do
    setup %{user: user, board: board} do
      %{
        scope: Scope.for_user(user),
        doing: column_fixture(board, %{name: "Doing"}),
        review: column_fixture(board, %{name: "Review"})
      }
    end

    defp rolled_up_roster(scope) do
      [scope: scope]
      |> Agents.fetch_tasks()
      |> Agents.list_rolled_up_agents_from("Etc/UTC")
      |> Agents.displayed_roster()
    end

    defp doing_entry(identifier), do: %{identifier: identifier, title: "T", column: :doing}
    defp review_entry(identifier), do: %{identifier: identifier, title: "T", column: :review}

    defp archive!(task) do
      task |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second)) |> Repo.update!()
    end

    test "one agent holding three Doing tasks counts three", ctx do
      for _ <- 1..3, do: ctx.doing |> task_fixture() |> claim_task_fixture("Alpha", ctx.user)

      roster = rolled_up_roster(ctx.scope)

      assert [%Agent{name: "Alpha", status: :working}] = roster
      assert Agents.working_count_from(roster) == 3
    end

    test "counts a claim per task across agents, not one per agent", ctx do
      ctx.doing |> task_fixture() |> claim_task_fixture("Alpha", ctx.user)
      ctx.doing |> task_fixture() |> claim_task_fixture("Alpha", ctx.user)
      ctx.doing |> task_fixture() |> claim_task_fixture("Beta", ctx.user)

      assert ctx.scope |> rolled_up_roster() |> Agents.working_count_from() == 3
    end

    test "counts only the Doing tasks of an agent that also holds Review tasks", ctx do
      ctx.doing |> task_fixture() |> claim_task_fixture("Alpha", ctx.user)
      ctx.doing |> task_fixture() |> claim_task_fixture("Alpha", ctx.user)
      ctx.review |> task_fixture() |> claim_task_fixture("Alpha", ctx.user)
      ctx.review |> task_fixture() |> claim_task_fixture("Alpha", ctx.user)

      roster = rolled_up_roster(ctx.scope)

      assert [%Agent{current_tasks: entries}] = roster
      assert Enum.frequencies_by(entries, & &1.column) == %{doing: 2, review: 2}
      assert Agents.working_count_from(roster) == 2
    end

    test "an agent holding only Review tasks counts zero", ctx do
      ctx.review |> task_fixture() |> claim_task_fixture("Reviewer", ctx.user)
      ctx.review |> task_fixture() |> claim_task_fixture("Reviewer", ctx.user)

      roster = rolled_up_roster(ctx.scope)

      assert [%Agent{status: :waiting}] = roster
      assert Agents.working_count_from(roster) == 0
    end

    test "a parent and a subagent each holding a task count two after the roll-up", ctx do
      ctx.doing |> task_fixture() |> claim_task_fixture("Parent", ctx.user)
      ctx.doing |> task_fixture() |> claim_task_fixture("Parent (stride:task-runner)", ctx.user)

      roster = rolled_up_roster(ctx.scope)

      assert [%Agent{name: "Parent", via: ["stride:task-runner"]}] = roster
      assert Agents.working_count_from(roster) == 2
    end

    test "an archived task in Doing is not counted", ctx do
      ctx.doing |> task_fixture() |> claim_task_fixture("Alpha", ctx.user)
      ctx.doing |> task_fixture() |> claim_task_fixture("Alpha", ctx.user) |> archive!()

      assert ctx.scope |> rolled_up_roster() |> Agents.working_count_from() == 1

      ctx.doing |> task_fixture() |> claim_task_fixture("Gone", ctx.user) |> archive!()

      assert ctx.scope |> rolled_up_roster() |> Agents.working_count_from() == 1
    end

    test "a claim plus a session between tasks counts one each" do
      agent = %Agent{
        name: "Alpha",
        status: :working,
        current_tasks: [doing_entry("W1")],
        between_tasks: [%{activity: "after_review", last_signal_at: DateTime.utc_now()}]
      }

      assert Agents.working_count_from([agent]) == 2
    end

    test "two Doing tasks and two sessions between tasks count four" do
      agent = %Agent{
        name: "Alpha",
        status: :working,
        current_tasks: [doing_entry("W1"), doing_entry("W2"), review_entry("W3")],
        between_tasks: [%{}, %{}]
      }

      assert Agents.working_count_from([agent]) == 4
    end

    test "a session between tasks with no claim counts one" do
      agent = %Agent{name: "Alpha", status: :idle, between_tasks: [%{}]}

      assert Agents.working_count_from([agent]) == 1
    end

    test "a dormant agent counts zero, whatever it holds" do
      agent = %Agent{
        name: "Alpha",
        status: :working,
        dormant: true,
        current_tasks: [doing_entry("W1"), doing_entry("W2")],
        between_tasks: [%{}]
      }

      assert Agents.working_count_from([agent]) == 0
      assert Agents.fleet_health_from([agent]).working == 0
    end

    test "an empty roster counts zero", ctx do
      assert Agents.working_count_from([]) == 0

      assert ctx.scope |> rolled_up_roster() |> Agents.working_count_from() == 0
    end

    test "agrees with fleet_health_from/1, which keeps the other buckets per agent" do
      agents = [
        %Agent{
          name: "A",
          status: :working,
          current_tasks: [doing_entry("W1"), doing_entry("W2"), doing_entry("W3")]
        },
        %Agent{name: "B", status: :working, dormant: true, current_tasks: [doing_entry("W4")]},
        %Agent{name: "C", status: :waiting, current_tasks: [review_entry("W5")]},
        %Agent{name: "D", status: :idle}
      ]

      assert Agents.working_count_from(agents) == 3

      assert Agents.fleet_health_from(agents) ==
               %{working: 3, waiting: 1, idle: 1, stuck: 0, silent: 0, failed_hook: 0}
    end
  end

  describe "Agent struct" do
    test "defaults owner to nil" do
      assert %Agent{}.owner == nil
    end

    test "carries a derived owner map when set" do
      owner = %{id: 1, name: "Jeffrey"}
      assert %Agent{owner: owner}.owner == owner
    end

    test "defaults stuck to false" do
      assert %Agent{}.stuck == false
    end
  end

  describe "success_rate/1" do
    test "is the approved share of the reviewed tasks" do
      tasks = for status <- [:approved, :approved, :rejected, nil], do: %{review_status: status}
      assert_in_delta Agents.success_rate(tasks), 2 / 3, 0.0001
      assert Agents.success_rate([%{review_status: :rejected}]) == 0.0
    end

    test "is nil when no task was reviewed, which is not a rate of zero" do
      assert Agents.success_rate([]) == nil
      assert Agents.success_rate([%{review_status: nil}]) == nil
    end
  end

  describe "list_agents/1 stuck classification" do
    defp ago(minutes) do
      DateTime.utc_now() |> DateTime.add(-minutes * 60, :second) |> DateTime.truncate(:second)
    end

    test "an agent stalled in Doing past the threshold is stuck", %{board: board} do
      doing = column_fixture(board, %{name: "Doing"})

      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          status: :in_progress,
          claimed_at: ago(90)
        })

      assert [%Agent{name: "Claude", status: :working, stuck: true}] = Agents.list_agents()
    end

    test "an agent sitting in review past the threshold is never stuck (W3170)", %{
      board: board
    } do
      review = column_fixture(board, %{name: "Review"})

      {:ok, _} =
        review
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          status: :in_progress,
          completed_at: ago(90),
          needs_review: true
        })

      assert [%Agent{name: "Claude", status: :waiting, stuck: false}] = Agents.list_agents()
    end

    test "an agent active just below the threshold is not stuck", %{board: board} do
      doing = column_fixture(board, %{name: "Doing"})

      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          status: :in_progress,
          claimed_at: ago(30)
        })

      assert [%Agent{name: "Claude", status: :working, stuck: false}] = Agents.list_agents()
    end

    test "an active agent with no claimed_at is not stuck (recent inserted_at)", %{board: board} do
      doing = column_fixture(board, %{name: "Doing"})

      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Claude", status: :in_progress})

      assert [%Agent{name: "Claude", stuck: false}] = Agents.list_agents()
    end

    test "an idle agent is not stuck even with an old completed task", %{board: board} do
      done = column_fixture(board, %{name: "Done"})

      {:ok, _} =
        done
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          status: :completed,
          completed_at: ago(90)
        })

      assert [%Agent{name: "Claude", status: :idle, stuck: false}] = Agents.list_agents()
    end
  end

  describe "list_agents/1 owner derivation" do
    test "derives owner from the created_by user", %{column: column} do
      owner_user = user_fixture(%{name: "Jeffrey"})

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Claude", created_by_id: owner_user.id})

      [%Agent{name: "Claude", owner: owner}] = Agents.list_agents()

      assert owner.id == owner_user.id
      assert owner.name == "Jeffrey"
      assert owner.email == owner_user.email
    end

    test "derives owner from completed_by when created_by has no user", %{column: column} do
      owner_user = user_fixture(%{name: "Casey"})

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          completed_by_id: owner_user.id
        })

      [%Agent{name: "Claude", owner: owner}] = Agents.list_agents()

      assert owner.id == owner_user.id
      assert owner.name == "Casey"
    end

    test "owner is nil when no user association can be derived", %{column: column} do
      {:ok, _} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Claude"})

      [%Agent{name: "Claude", owner: nil}] = Agents.list_agents()
    end
  end

  describe "fleet_health/1" do
    test "returns all zeros for an empty agent set" do
      assert Agents.fleet_health() ==
               %{working: 0, waiting: 0, idle: 0, stuck: 0, silent: 0, failed_hook: 0}
    end

    test "counts agents per status with stuck as a cross-cutting count", %{board: board} do
      doing = column_fixture(board, %{name: "Doing"})
      review = column_fixture(board, %{name: "Review"})
      done = column_fixture(board, %{name: "Done"})

      # working, not stuck
      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Worker",
          status: :in_progress,
          claimed_at: ago(5)
        })

      # waiting (sitting in review), not stuck
      {:ok, _} =
        review
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Reviewer",
          completed_by_agent: "Reviewer",
          status: :in_progress,
          completed_at: ago(5),
          needs_review: true
        })

      # idle (only a done task)
      {:ok, _} =
        done
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Idler",
          completed_by_agent: "Idler",
          status: :completed,
          completed_at: ago(5)
        })

      # working AND stuck (stalled in Doing past the threshold)
      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Stalled",
          status: :in_progress,
          claimed_at: ago(90)
        })

      assert Agents.fleet_health() ==
               %{working: 2, waiting: 1, idle: 1, stuck: 1, silent: 0, failed_hook: 0}
    end

    test "all-idle agent set counts only idle", %{column: column} do
      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          status: :completed,
          completed_at: ago(5)
        })

      assert Agents.fleet_health() ==
               %{working: 0, waiting: 0, idle: 1, stuck: 0, silent: 0, failed_hook: 0}
    end

    test "respects :scope board filtering", %{column: column} do
      {:ok, _} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Claude"})

      other_scope = Scope.for_user(user_fixture())

      assert Agents.fleet_health(scope: other_scope) == %{
               working: 0,
               waiting: 0,
               idle: 0,
               stuck: 0,
               silent: 0,
               failed_hook: 0
             }
    end
  end

  describe "unarchived?/1 and current_task/1" do
    test "unarchived? is true without an archived_at and false with one" do
      assert Agents.unarchived?(%{archived_at: nil})
      refute Agents.unarchived?(%{archived_at: ~U[2026-11-01 00:00:00Z]})
      assert Agents.unarchived?(%Kanban.Tasks.Task{})
      refute Agents.unarchived?(%Kanban.Tasks.Task{archived_at: ~U[2026-11-01 00:00:00Z]})
      assert Agents.unarchived?(%{})
    end

    test "current_task skips an archived Doing task" do
      archived = %{
        identifier: "W1",
        title: "Old",
        column: %{name: "Doing"},
        archived_at: ~U[2026-11-01 00:00:00Z]
      }

      live = %{identifier: "W2", title: "Live", column: %{name: "Doing"}, archived_at: nil}

      assert Agents.current_task([archived]) == nil

      assert Agents.current_task([archived, live]) ==
               %{identifier: "W2", title: "Live", parent_id: nil, claimed_at: nil}
    end

    test "current_task carries the task's goal and claim time" do
      claimed_at = ~U[2026-01-02 03:04:05Z]

      doing = %{
        identifier: "W3",
        title: "Under a goal",
        archived_at: nil,
        parent_id: 42,
        claimed_at: claimed_at,
        column: %{name: "Doing"}
      }

      assert %{parent_id: 42, claimed_at: ^claimed_at} = Agents.current_task([doing])
    end

    test "an archived completed task still counts toward the roster's completed counts",
         %{board: board} do
      done = column_fixture(board, %{name: "Done"})
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, task} =
        done
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          status: :completed,
          completed_at: now,
          claimed_at: now
        })

      task |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second)) |> Repo.update!()

      assert [%Agent{status: :idle, today: 1, last_7d: 1, claim_count: 1} = agent] =
               Agents.list_agents()

      assert agent.last_active_at == DateTime.to_naive(now)
    end
  end

  describe "list_agents_from/2 roster timezone" do
    test "per-agent today counts a completion under the user's local day, not the UTC day",
         %{column: column} do
      tz = "America/New_York"
      {:ok, local_now} = DateTime.now(tz)
      local_today = DateTime.to_date(local_now)
      # 23:30 local today in a west zone lands on the NEXT UTC day; a UTC-date
      # roster count would mislabel it, the local-date count must not.
      {:ok, local_dt} = DateTime.new(local_today, ~T[23:30:00], tz)
      utc_completed = local_dt |> DateTime.shift_zone!("Etc/UTC") |> DateTime.truncate(:second)

      {:ok, _task} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          status: :completed,
          completed_at: utc_completed
        })

      tasks = Agents.fetch_tasks([])
      [agent] = Agents.list_agents_from(tasks, tz)

      assert agent.today == 1
    end

    test "per-agent last_7d counts a completion three days ago", %{column: column, user: user} do
      _task = complete_at(column, user, days_ago(3), :approved)

      tasks = Agents.fetch_tasks([])
      [agent] = Agents.list_agents_from(tasks, "America/Los_Angeles")

      assert agent.last_7d == 1
    end

    test "an unknown timezone falls back to UTC", %{column: column, user: user} do
      _task = complete_at(column, user, days_ago(0), :approved)

      tasks = Agents.fetch_tasks([])
      [agent] = Agents.list_agents_from(tasks, "Mars/Phobos")

      assert agent.today == 1
    end
  end

  describe "local_today/1 and local_date/2" do
    test "local_today returns a Date and falls back to the UTC date for an unknown zone" do
      assert %Date{} = Agents.local_today("America/New_York")
      assert Agents.local_today("Mars/Phobos") == Date.utc_today()
    end

    test "local_date shifts a UTC timestamp into the viewer's calendar day" do
      # 02:00 UTC on Jan 1 is still Dec 31 in New York (UTC-5).
      dt = ~U[2026-01-01 02:00:00Z]

      assert Agents.local_date(dt, "America/New_York") == ~D[2025-12-31]
      assert Agents.local_date(dt, "Etc/UTC") == ~D[2026-01-01]
    end

    test "local_date falls back to the UTC date for an unknown zone" do
      dt = ~U[2026-01-01 02:00:00Z]
      assert Agents.local_date(dt, "Mars/Phobos") == ~D[2026-01-01]
    end
  end

  describe "dormant classification" do
    test "flags an agent dormant when its last activity is older than 14 days",
         %{column: column} do
      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Stale", claimed_at: days_ago(20)})

      agent = Enum.find(Agents.list_agents(), &(&1.name == "Stale"))
      expected_date = days_ago(20) |> DateTime.to_date()

      assert agent.dormant == true
      assert %NaiveDateTime{} = agent.last_active_at
      assert NaiveDateTime.to_date(agent.last_active_at) == expected_date
    end

    test "does not flag an agent active within the last 14 days as dormant",
         %{column: column} do
      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Fresh", claimed_at: days_ago(13)})

      agent = Enum.find(Agents.list_agents(), &(&1.name == "Fresh"))

      assert agent.dormant == false
    end

    test "flags an agent just past the 14-day threshold as dormant", %{column: column} do
      # 14 days and one hour ago — unambiguously older than the 14-day cutoff,
      # bracketing the threshold against the 13-day not-dormant case above.
      just_past =
        DateTime.utc_now()
        |> DateTime.add(-(14 * 24 * 60 * 60 + 3600), :second)
        |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Edge", claimed_at: just_past})

      agent = Enum.find(Agents.list_agents(), &(&1.name == "Edge"))

      assert agent.dormant == true
    end

    test "last_active_at reflects the most recent activity across the agent's tasks",
         %{column: column} do
      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Multi", claimed_at: days_ago(30)})

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Multi",
          completed_by_agent: "Multi",
          status: :completed,
          completed_at: days_ago(2)
        })

      agent = Enum.find(Agents.list_agents(), &(&1.name == "Multi"))
      expected_date = days_ago(2) |> DateTime.to_date()

      assert NaiveDateTime.to_date(agent.last_active_at) == expected_date
      assert agent.dormant == false
    end

    test "fleet_health excludes dormant agents from all counts but list_agents keeps them",
         %{board: board, column: column} do
      doing = column_fixture(board, %{name: "Doing"})

      # Live working agent (active 5 minutes ago).
      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Live",
          status: :in_progress,
          claimed_at: ago(5)
        })

      # Dormant idle agent (last completed 20 days ago).
      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Ghost",
          completed_by_agent: "Ghost",
          status: :completed,
          completed_at: days_ago(20)
        })

      assert Agents.fleet_health() ==
               %{working: 1, waiting: 0, idle: 0, stuck: 0, silent: 0, failed_hook: 0}

      assert Enum.any?(Agents.list_agents(), &(&1.name == "Ghost" and &1.dormant))
    end

    test "fleet_health returns all zeros when every agent is dormant", %{column: column} do
      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Ghost",
          completed_by_agent: "Ghost",
          status: :completed,
          completed_at: days_ago(30)
        })

      assert Agents.fleet_health() ==
               %{working: 0, waiting: 0, idle: 0, stuck: 0, silent: 0, failed_hook: 0}
    end
  end

  describe "shared-fetch parity (W1242)" do
    setup %{column: column} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          claimed_at: now,
          completed_at: now,
          status: :completed,
          time_spent_minutes: 30
        })

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Codex", claimed_at: now, status: :in_progress})

      :ok
    end

    test "every _from variant matches its keyword counterpart for the same scope", %{user: user} do
      scope = Scope.for_user(user)
      tasks = Agents.fetch_tasks(scope: scope)

      assert Agents.list_agents_from(tasks) == Agents.list_agents(scope: scope)
      assert Agents.header_stats_from(tasks) == Agents.header_stats(scope: scope)

      agents = Agents.list_agents_from(tasks)
      assert Agents.fleet_health_from(agents) == Agents.fleet_health(scope: scope)

      assert Agents.recent_activity_from(tasks, 200) ==
               Agents.recent_activity(scope: scope, limit: 200)
    end

    test "the _from variants operate only on the scoped task list they are given" do
      # A different user's scope yields an empty task list, so every derived
      # value is empty — proving the shared fetch carries the board scoping.
      other = Scope.for_user(user_fixture())
      tasks = Agents.fetch_tasks(scope: other)

      assert tasks == []
      assert Agents.list_agents_from(tasks) == []
      assert Agents.recent_activity_from(tasks, 200) == []
    end
  end

  describe "agent identity by owner (W1244)" do
    test "two same-named agents under different humans are two distinct agents",
         %{column: column, user: user_a} do
      user_b = user_fixture()

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Claude", created_by_id: user_a.id})

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Claude", created_by_id: user_b.id})

      claudes = Agents.list_agents() |> Enum.filter(&(&1.name == "Claude"))
      assert length(claudes) == 2

      owner_keys = claudes |> Enum.map(& &1.owner_key) |> Enum.sort()
      assert owner_keys == Enum.sort([Integer.to_string(user_a.id), Integer.to_string(user_b.id)])

      owner_ids = claudes |> Enum.map(& &1.owner.id) |> Enum.sort()
      assert owner_ids == Enum.sort([user_a.id, user_b.id])
    end

    test "each same-named agent's stats reflect only its own human's tasks",
         %{column: column, user: user_a} do
      user_b = user_fixture()
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      # user_a's Claude completes two tasks; user_b's Claude completes one.
      for _ <- 1..2 do
        {:ok, _} =
          column
          |> task_fixture()
          |> Tasks.update_task(%{
            created_by_agent: "Claude",
            created_by_id: user_a.id,
            completed_by_agent: "Claude",
            completed_by_id: user_a.id,
            completed_at: now,
            status: :completed
          })
      end

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          created_by_id: user_b.id,
          completed_by_agent: "Claude",
          completed_by_id: user_b.id,
          completed_at: now,
          status: :completed
        })

      agents = Agents.list_agents()
      claude_a = Enum.find(agents, &(&1.owner_key == Integer.to_string(user_a.id)))
      claude_b = Enum.find(agents, &(&1.owner_key == Integer.to_string(user_b.id)))

      assert claude_a.today == 2
      assert claude_b.today == 1
    end

    test "same-named agents with no resolvable owner collapse to one 'none' identity",
         %{column: column} do
      {:ok, _} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Ghost"})
      {:ok, _} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Ghost"})

      assert [%Agent{owner_key: "none", owner: nil}] =
               Enum.filter(Agents.list_agents(), &(&1.name == "Ghost"))
    end
  end

  # A completed (and reviewed) task finished at `completed_at`, shared by the
  # roster tests.
  defp complete_at(column, user, completed_at, review_status) do
    {:ok, task} =
      column
      |> task_fixture()
      |> Tasks.update_task(%{
        created_by_agent: "Claude",
        completed_by_agent: "Claude",
        status: :completed,
        completed_at: completed_at,
        review_status: review_status,
        reviewed_at: completed_at,
        reviewed_by_id: user.id
      })

    task
  end

  defp days_ago(days) do
    DateTime.utc_now()
    |> DateTime.add(-days * 86_400, :second)
    |> DateTime.truncate(:second)
  end
end
