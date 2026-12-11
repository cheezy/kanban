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

  setup do
    user = user_fixture()
    board = board_fixture(user)
    column = column_fixture(board)
    %{user: user, board: board, column: column}
  end

  describe "fetch_tasks/1 board and time-range filtering" do
    setup %{user: user} do
      %{scope: Scope.for_user(user)}
    end

    test "without board_id or time_range returns the scope-only set (back-compat)",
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

    test "time_range :today keeps today's task and drops an earlier one",
         %{column: column, scope: scope} do
      today_task = task_fixture(column)
      earlier = task_fixture(column)
      backdate_updated_at(earlier, ~N[2020-01-01 00:00:00])

      ids = scope |> then(&Agents.fetch_tasks(scope: &1, time_range: :today)) |> Enum.map(& &1.id)
      assert today_task.id in ids
      refute earlier.id in ids
    end

    test "board_id and time_range compose to in-board, in-window tasks only", %{
      user: user,
      board: board,
      column: column,
      scope: scope
    } do
      out_of_board = user |> board_fixture() |> column_fixture()
      kept = task_fixture(column)
      in_board_old = task_fixture(column)
      backdate_updated_at(in_board_old, ~N[2020-01-01 00:00:00])
      _out_of_board_recent = task_fixture(out_of_board)

      result = Agents.fetch_tasks(scope: scope, board_id: board.id, time_range: :last_7_days)
      assert Enum.map(result, & &1.id) == [kept.id]
    end

    test "time_range excludes tasks updated before the window", %{column: column, scope: scope} do
      recent = task_fixture(column)
      old = task_fixture(column)
      backdate_updated_at(old, ~N[2020-01-01 00:00:00])

      ids =
        scope
        |> then(&Agents.fetch_tasks(scope: &1, time_range: :last_7_days))
        |> Enum.map(& &1.id)

      assert recent.id in ids
      refute old.id in ids
    end

    test "all_time and nil time_range apply no time window (all rows under the cap)",
         %{column: column, scope: scope} do
      # :all_time/nil no longer filter by time — but the fetch is still bounded
      # by the row cap (see the cap tests below). With one row, well under the
      # cap, both return it regardless of how old it is.
      column |> task_fixture() |> backdate_updated_at(~N[2020-01-01 00:00:00])

      assert length(Agents.fetch_tasks(scope: scope, time_range: :all_time)) == 1
      assert length(Agents.fetch_tasks(scope: scope, time_range: nil)) == 1
    end

    test "the :all_time fetch is bounded by :max_tasks and returns the most recent (D125)",
         %{column: column, scope: scope} do
      # Root cause 1: :all_time hit the no-op window branch and issued an
      # unbounded full-history Repo.all. It is now capped and ordered by
      # updated_at desc, so even :all_time can never scan the whole history.
      newest = task_fixture(column)
      middle = task_fixture(column)
      oldest = task_fixture(column)
      backdate_updated_at(newest, days_ago_naive(1))
      backdate_updated_at(middle, days_ago_naive(2))
      backdate_updated_at(oldest, days_ago_naive(3))

      ids =
        scope
        |> then(&Agents.fetch_tasks(scope: &1, time_range: :all_time, max_tasks: 2))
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
        |> then(&Agents.fetch_tasks(scope: &1, time_range: :all_time))
        |> Enum.map(& &1.id)

      assert ids == [newer.id, older.id]
    end

    test "window_days keeps tasks within the fixed window and drops older ones",
         %{column: column, scope: scope} do
      recent = task_fixture(column)
      old = task_fixture(column)
      backdate_updated_at(old, days_ago_naive(45))

      ids = scope |> then(&Agents.fetch_tasks(scope: &1, window_days: 30)) |> Enum.map(& &1.id)
      assert recent.id in ids
      refute old.id in ids
    end

    test "window_days takes precedence over a narrower time_range selector",
         %{column: column, scope: scope} do
      # Updated 20 days ago: outside a 7-day selector window, inside a 60-day
      # fixed window. The fixed window must win so the throughput cards stay
      # independent of the page time-range selector.
      task = task_fixture(column)
      backdate_updated_at(task, days_ago_naive(20))

      selector_only =
        scope
        |> then(&Agents.fetch_tasks(scope: &1, time_range: :last_7_days))
        |> Enum.map(& &1.id)

      with_window =
        scope
        |> then(&Agents.fetch_tasks(scope: &1, time_range: :last_7_days, window_days: 60))
        |> Enum.map(& &1.id)

      refute task.id in selector_only
      assert task.id in with_window
    end

    test "window_days of 60 still covers the prev_30d band (days 30-60)",
         %{column: column, scope: scope} do
      # prev_30d counts completions in the trailing 60 days; a 45-day-old task
      # falls in that band and must survive the bounded throughput fetch.
      task = task_fixture(column)
      backdate_updated_at(task, days_ago_naive(45))

      ids = scope |> then(&Agents.fetch_tasks(scope: &1, window_days: 60)) |> Enum.map(& &1.id)
      assert task.id in ids
    end

    test "window_days still honors board scoping", %{
      user: user,
      board: board,
      column: column,
      scope: scope
    } do
      out_of_board = user |> board_fixture() |> column_fixture()
      kept = task_fixture(column)
      _dropped = task_fixture(out_of_board)

      result = Agents.fetch_tasks(scope: scope, board_id: board.id, window_days: 60)
      assert Enum.map(result, & &1.id) == [kept.id]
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
                 :claim_expires_at,
                 :completed_at,
                 :reviewed_at,
                 :archived_at,
                 :inserted_at,
                 :updated_at,
                 :created_by_agent,
                 :completed_by_agent,
                 :claimed_by_agent,
                 :last_signal_at,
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

  describe "single-fetch window derivation (W1734)" do
    setup %{column: column, user: user} do
      # Tasks spread across the trailing windows by updated_at.
      for days <- [3, 20, 50, 80] do
        column |> task_fixture() |> backdate_updated_at(days_ago_naive(days))
      end

      %{scope: Scope.for_user(user)}
    end

    test "within_time_range on a wider fetch equals a direct narrow fetch for each selector",
         %{scope: scope} do
      wider = Agents.fetch_tasks(scope: scope, time_range: :all_time)

      for range <- [:today, :last_7_days, :last_30_days, :last_90_days] do
        assert sorted_ids(Agents.within_time_range(wider, range, "Etc/UTC")) ==
                 sorted_ids(Agents.fetch_tasks(scope: scope, time_range: range)),
               "in-memory #{range} filter must equal the query-side fetch"
      end
    end

    test "within_fixed_window derives the fixed throughput window from a wider fetch",
         %{scope: scope} do
      wider = Agents.fetch_tasks(scope: scope, time_range: :all_time)

      assert sorted_ids(Agents.within_fixed_window(wider, 60, "Etc/UTC")) ==
               sorted_ids(Agents.fetch_tasks(scope: scope, window_days: 60))
    end

    test ":all_time / nil is a no-op that keeps every fetched task", %{scope: scope} do
      wider = Agents.fetch_tasks(scope: scope, time_range: :all_time)

      assert Agents.within_time_range(wider, :all_time, "Etc/UTC") == wider
      assert Agents.within_time_range(wider, nil, "Etc/UTC") == wider
    end

    test "with a small max_tasks cap, deriving the narrow set from the wider fetch matches a direct narrow fetch",
         %{column: column, scope: scope} do
      # Four tasks inside the 7-day window (more recent than the setup's tasks),
      # so a cap smaller than that count bites INSIDE the narrow window. Because
      # the narrow window is the most-recent sub-range, the wider fetch's capped
      # top rows are exactly the narrow window's most-recent rows — so deriving
      # the narrow set from the wider fetch equals a direct narrow fetch.
      #
      # The offsets deliberately skip 3 to avoid colliding with the setup block's
      # 3-days-ago task: `days_ago_naive/1` truncates to the second and setup runs
      # milliseconds earlier, so a shared offset yields an exact `updated_at` tie.
      # `apply_cap/2` orders by `updated_at` alone, so a tie straddling the cap
      # boundary lets the two fetches keep different rows and this assertion flakes.
      for days <- [1, 2, 4, 5] do
        column |> task_fixture() |> backdate_updated_at(days_ago_naive(days))
      end

      cap = 3
      wider = Agents.fetch_tasks(scope: scope, time_range: :all_time, max_tasks: cap)
      derived = Agents.within_time_range(wider, :last_7_days, "Etc/UTC")
      direct = Agents.fetch_tasks(scope: scope, time_range: :last_7_days, max_tasks: cap)

      assert sorted_ids(derived) == sorted_ids(direct)
      assert length(direct) == cap
    end

    test "the in-memory filters anchor to the viewer's local day, not UTC (non-UTC timezone)",
         %{column: column, scope: scope} do
      tz = "America/New_York"
      # Two hours before the NY-anchored 7-day boundary: a task the local-day
      # window excludes, but a UTC-naive comparison (whose boundary sits hours
      # earlier) would wrongly include — the exact drift pitfall #1 forbids.
      straddler_at = Agents.window_start_naive(6, tz) |> NaiveDateTime.add(-2 * 3600, :second)
      task = column |> task_fixture() |> backdate_updated_at(straddler_at)

      wider = Agents.fetch_tasks(scope: scope, time_range: :all_time)
      assert task.id in sorted_ids(wider)

      # The in-memory NY filter must equal the query-side NY fetch (both exclude
      # the straddler); a UTC-naive within_time_range would include it and break
      # this equality.
      assert sorted_ids(Agents.within_time_range(wider, :last_7_days, tz)) ==
               sorted_ids(
                 Agents.fetch_tasks(scope: scope, time_range: :last_7_days, timezone: tz)
               )

      refute task.id in sorted_ids(Agents.within_time_range(wider, :last_7_days, tz))

      # The fixed-window twin agrees with a direct fixed-window fetch for the zone.
      assert sorted_ids(Agents.within_fixed_window(wider, 7, tz)) ==
               sorted_ids(Agents.fetch_tasks(scope: scope, window_days: 7, timezone: tz))
    end

    defp sorted_ids(tasks), do: tasks |> Enum.map(& &1.id) |> Enum.sort()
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

    test "the detail panel names the claimer's current work and claim", ctx do
      task =
        ctx.doing
        |> task_fixture(%{created_by_agent: "Writer"})
        |> claim_task_fixture("Runner", ctx.user)

      runner = Agents.agent_detail({"Runner", Integer.to_string(ctx.user.id)}, scope: ctx.scope)

      assert runner.current_task == %{identifier: task.identifier, title: task.title}
      assert [%{identifier: identifier}] = runner.claims
      assert identifier == task.identifier

      writer = Agents.agent_detail({"Writer", "none"}, scope: ctx.scope)
      assert writer.current_task == nil
      assert writer.claims == []

      # The pooled bare-name path follows the same rule.
      assert %{current_task: %{identifier: ^identifier}} =
               Agents.agent_detail("Runner", scope: ctx.scope)

      assert %{current_task: nil} = Agents.agent_detail("Writer", scope: ctx.scope)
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

      assert current == %{identifier: task.identifier, title: task.title}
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

      assert current == %{identifier: doing_task.identifier, title: doing_task.title}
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
               approved_today: 0,
               avg_cycle_minutes: 0.0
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

    test "computes avg_cycle_minutes from time_spent_minutes on completed tasks",
         %{column: column} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{completed_at: now, time_spent_minutes: 30})

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{completed_at: now, time_spent_minutes: 90})

      assert Agents.header_stats().avg_cycle_minutes == 60.0
    end

    test "excludes completed tasks with nil time_spent_minutes from avg_cycle", %{column: column} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{completed_at: now, time_spent_minutes: nil})

      assert Agents.header_stats().avg_cycle_minutes == 0.0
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
      assert stats.avg_cycle_minutes == 45.0
    end

    test "avg_cycle_minutes averages only completions on the local today", %{column: column} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      three_days_ago = DateTime.add(now, -3, :day)

      {:ok, today_task} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{completed_at: now, time_spent_minutes: 45})

      {:ok, old_task} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{completed_at: three_days_ago, time_spent_minutes: 90})

      stats = Agents.header_stats_from([today_task, old_task], "Etc/UTC")
      # Only today's 45-minute completion is averaged; the 3-day-old 90 is excluded.
      assert stats.avg_cycle_minutes == 45.0
      assert stats.completed_today == 1
    end

    test "no completions on the local today yields a 0.0 cycle time with no error",
         %{column: column} do
      two_days_ago = DateTime.add(DateTime.utc_now(), -2, :day) |> DateTime.truncate(:second)

      {:ok, task} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{completed_at: two_days_ago, time_spent_minutes: 60})

      stats = Agents.header_stats_from([task], "Etc/UTC")
      assert stats.avg_cycle_minutes == 0.0
      assert stats.completed_today == 0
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
               approved_today: 1,
               avg_cycle_minutes: 0.0
             }

      assert Agents.header_stats(scope: Scope.for_user(user_fixture())) == %{
               created_today: 0,
               claimed_today: 0,
               completed_today: 0,
               approved_today: 0,
               avg_cycle_minutes: 0.0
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

    test "Working count counts distinct agents holding a Doing claim", ctx do
      ctx.doing |> task_fixture() |> claim_task_fixture("Alpha", ctx.user)
      ctx.doing |> task_fixture() |> claim_task_fixture("Alpha", ctx.user)
      ctx.doing |> task_fixture() |> claim_task_fixture("Beta", ctx.user)
      ctx.review |> task_fixture() |> claim_task_fixture("Gamma", ctx.user)

      assert ctx.scope |> rolled_up_roster() |> Agents.working_count_from() == 2
    end

    test "Working count counts a parent once for its subagents", ctx do
      ctx.doing |> task_fixture() |> claim_task_fixture("Parent", ctx.user)
      ctx.doing |> task_fixture() |> claim_task_fixture("Parent (a)", ctx.user)
      ctx.doing |> task_fixture() |> claim_task_fixture("Parent (b)", ctx.user)

      assert ctx.scope |> rolled_up_roster() |> Agents.working_count_from() == 1
    end

    test "Working count is zero with no claims", ctx do
      assert Agents.working_count_from([]) == 0

      ctx.review |> task_fixture() |> claim_task_fixture("Reviewer", ctx.user)
      assert ctx.scope |> rolled_up_roster() |> Agents.working_count_from() == 0
    end

    test "leaves dormant agents out and agrees with fleet_health_from/1" do
      agents = [
        %Agent{name: "A", status: :working, dormant: false},
        %Agent{name: "B", status: :working, dormant: true},
        %Agent{name: "C", status: :idle, dormant: false}
      ]

      assert Agents.working_count_from(agents) == 1
      assert Agents.fleet_health_from(agents).working == 1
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
      assert Agents.fleet_health() == %{working: 0, waiting: 0, idle: 0, stuck: 0}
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

      assert Agents.fleet_health() == %{working: 2, waiting: 1, idle: 1, stuck: 1}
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

      assert Agents.fleet_health() == %{working: 0, waiting: 0, idle: 1, stuck: 0}
    end

    test "respects :scope board filtering", %{column: column} do
      {:ok, _} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Claude"})

      other_scope = Scope.for_user(user_fixture())

      assert Agents.fleet_health(scope: other_scope) == %{
               working: 0,
               waiting: 0,
               idle: 0,
               stuck: 0
             }
    end
  end

  describe "throughput_and_success/1" do
    test "returns all zeros for empty data" do
      assert Agents.throughput_and_success() == %{
               completed_today: 0,
               completed_7d: 0,
               completed_30d: 0,
               completed_prev_today: 0,
               completed_prev_7d: 0,
               completed_prev_30d: 0,
               success_rate: 0.0
             }
    end

    test "counts throughput over the today, 7-day, and 30-day windows", %{
      column: column,
      user: user
    } do
      complete_at(column, user, days_ago(0), :approved)
      complete_at(column, user, days_ago(3), :approved)
      complete_at(column, user, days_ago(20), :approved)
      complete_at(column, user, days_ago(40), :approved)

      assert Agents.throughput_and_success() == %{
               completed_today: 1,
               completed_7d: 2,
               completed_30d: 3,
               completed_prev_today: 0,
               completed_prev_7d: 0,
               completed_prev_30d: 1,
               success_rate: 1.0
             }
    end

    test "computes the overall success rate from approved and rejected tasks", %{
      column: column,
      user: user
    } do
      complete_at(column, user, days_ago(0), :approved)
      complete_at(column, user, days_ago(0), :approved)
      complete_at(column, user, days_ago(0), :approved)
      complete_at(column, user, days_ago(0), :rejected)

      assert Agents.throughput_and_success() == %{
               completed_today: 4,
               completed_7d: 4,
               completed_30d: 4,
               completed_prev_today: 0,
               completed_prev_7d: 0,
               completed_prev_30d: 0,
               success_rate: 0.75
             }
    end

    test "returns zero throughput and zero success rate when no task is completed", %{
      column: column
    } do
      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Claude", status: :in_progress})

      assert Agents.throughput_and_success() == %{
               completed_today: 0,
               completed_7d: 0,
               completed_30d: 0,
               completed_prev_today: 0,
               completed_prev_7d: 0,
               completed_prev_30d: 0,
               success_rate: 0.0
             }
    end

    test "reports a 0.0 success rate when every reviewed task failed", %{
      column: column,
      user: user
    } do
      complete_at(column, user, days_ago(0), :rejected)
      complete_at(column, user, days_ago(0), :rejected)

      assert Agents.throughput_and_success() == %{
               completed_today: 2,
               completed_7d: 2,
               completed_30d: 2,
               completed_prev_today: 0,
               completed_prev_7d: 0,
               completed_prev_30d: 0,
               success_rate: 0.0
             }
    end

    test "counts a task touched by two agents once, with no double-count", %{
      column: column,
      user: user
    } do
      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Creator",
          completed_by_agent: "Worker",
          status: :completed,
          completed_at: days_ago(0),
          review_status: :approved,
          reviewed_at: days_ago(0),
          reviewed_by_id: user.id
        })

      assert Agents.throughput_and_success() == %{
               completed_today: 1,
               completed_7d: 1,
               completed_30d: 1,
               completed_prev_today: 0,
               completed_prev_7d: 0,
               completed_prev_30d: 0,
               success_rate: 1.0
             }
    end

    test "respects :scope board filtering", %{column: column, user: user} do
      complete_at(column, user, days_ago(0), :approved)

      other_scope = Scope.for_user(user_fixture())

      assert Agents.throughput_and_success(scope: other_scope) == %{
               completed_today: 0,
               completed_7d: 0,
               completed_30d: 0,
               completed_prev_today: 0,
               completed_prev_7d: 0,
               completed_prev_30d: 0,
               success_rate: 0.0
             }
    end

    test "counts prior-period completions for the today/7d/30d windows", %{
      column: column,
      user: user
    } do
      complete_at(column, user, days_ago(0), :approved)
      complete_at(column, user, days_ago(0), :approved)
      # Yesterday -> prior-today window.
      complete_at(column, user, days_ago(1), :approved)
      # 10 days ago -> prior-7d window (the 7 days before the current 7).
      complete_at(column, user, days_ago(10), :approved)
      # 40 days ago -> prior-30d window (the 30 days before the current 30).
      complete_at(column, user, days_ago(40), :approved)

      result = Agents.throughput_and_success()

      assert result.completed_today == 2
      assert result.completed_7d == 3
      assert result.completed_30d == 4
      assert result.completed_prev_today == 1
      assert result.completed_prev_7d == 1
      assert result.completed_prev_30d == 1
    end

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

  describe "throughput_and_success_from/2 local-today parity" do
    test "header and Delivery-trends completed_today are equal for the same task set and timezone",
         %{column: column, user: user} do
      tasks = [
        complete_at(column, user, days_ago(0), :approved),
        complete_at(column, user, days_ago(0), :rejected),
        complete_at(column, user, days_ago(3), :approved)
      ]

      tz = "America/Los_Angeles"

      assert Agents.header_stats_from(tasks, tz).completed_today ==
               Agents.throughput_and_success_from(tasks, tz).completed_today
    end

    test "both count a completion under the user's local today even when its UTC instant is the next UTC day",
         %{column: column} do
      tz = "America/New_York"
      {:ok, local_now} = DateTime.now(tz)
      local_today = DateTime.to_date(local_now)
      # 23:30 local today in a west zone lands on the NEXT UTC day — a UTC-date
      # comparison would mislabel it; both stats must use the local date.
      {:ok, local_dt} = DateTime.new(local_today, ~T[23:30:00], tz)
      utc_completed = local_dt |> DateTime.shift_zone!("Etc/UTC") |> DateTime.truncate(:second)

      {:ok, task} =
        column |> task_fixture() |> Tasks.update_task(%{completed_at: utc_completed})

      header = Agents.header_stats_from([task], tz)
      trends = Agents.throughput_and_success_from([task], tz)

      assert trends.completed_today == 1
      assert header.completed_today == trends.completed_today
    end

    test "an unknown timezone falls back to UTC and the two stats still agree",
         %{column: column, user: user} do
      tasks = [complete_at(column, user, days_ago(0), :approved)]

      header = Agents.header_stats_from(tasks, "Mars/Phobos")
      trends = Agents.throughput_and_success_from(tasks, "Mars/Phobos")

      assert trends.completed_today == 1
      assert header.completed_today == trends.completed_today
    end

    test "completed_prev_today counts the user's local yesterday, not the UTC yesterday",
         %{column: column} do
      tz = "America/New_York"
      {:ok, local_now} = DateTime.now(tz)
      local_yesterday = local_now |> DateTime.to_date() |> Date.add(-1)
      # 23:30 on local yesterday rolls into the current UTC day; a UTC basis
      # would bucket it as "today", the local basis as "prev today".
      {:ok, local_dt} = DateTime.new(local_yesterday, ~T[23:30:00], tz)
      utc_completed = local_dt |> DateTime.shift_zone!("Etc/UTC") |> DateTime.truncate(:second)

      {:ok, task} =
        column |> task_fixture() |> Tasks.update_task(%{completed_at: utc_completed})

      trends = Agents.throughput_and_success_from([task], tz)

      assert trends.completed_prev_today == 1
      assert trends.completed_today == 0
    end

    test "completed_7d counts a completion on the user's local today even when its UTC instant is the next UTC day",
         %{column: column} do
      tz = "America/New_York"
      {:ok, local_now} = DateTime.now(tz)
      local_today = DateTime.to_date(local_now)
      {:ok, local_dt} = DateTime.new(local_today, ~T[23:30:00], tz)
      utc_completed = local_dt |> DateTime.shift_zone!("Etc/UTC") |> DateTime.truncate(:second)

      {:ok, task} =
        column |> task_fixture() |> Tasks.update_task(%{completed_at: utc_completed})

      assert Agents.throughput_and_success_from([task], tz).completed_7d == 1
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
      assert Agents.current_task([archived, live]) == %{identifier: "W2", title: "Live"}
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

  describe "throughput_trends/1" do
    test "buckets throughput per day across the window, oldest first", %{
      column: column,
      user: user
    } do
      complete_with_cycle(column, user, days_ago(0), 10)
      complete_with_cycle(column, user, days_ago(0), 20)
      complete_with_cycle(column, user, days_ago(1), 30)

      today = Date.utc_today()

      assert Agents.throughput_trends(days: 3).series == [
               %{date: Date.add(today, -2), count: 0},
               %{date: Date.add(today, -1), count: 1},
               %{date: today, count: 2}
             ]
    end

    test "averages time_spent_minutes as the aggregate cycle-time metric", %{
      column: column,
      user: user
    } do
      complete_with_cycle(column, user, days_ago(0), 10)
      complete_with_cycle(column, user, days_ago(0), 20)
      complete_with_cycle(column, user, days_ago(1), 60)
      # A completed task with no recorded time is excluded from the average.
      complete_at(column, user, days_ago(0), :approved)

      assert Agents.throughput_trends().avg_cycle_minutes == 30.0
    end

    test "returns a zero-filled series and zero cycle time for an empty window" do
      today = Date.utc_today()

      assert Agents.throughput_trends(days: 3) == %{
               series: [
                 %{date: Date.add(today, -2), count: 0},
                 %{date: Date.add(today, -1), count: 0},
                 %{date: today, count: 0}
               ],
               avg_cycle_minutes: 0.0
             }
    end

    test "returns a single bucket for a one-day window", %{column: column, user: user} do
      complete_with_cycle(column, user, days_ago(0), 15)

      assert Agents.throughput_trends(days: 1).series == [
               %{date: Date.utc_today(), count: 1}
             ]
    end

    test "returns an empty series for a non-positive window" do
      assert Agents.throughput_trends(days: 0).series == []
    end

    test "respects :scope board filtering", %{column: column, user: user} do
      complete_with_cycle(column, user, days_ago(0), 10)

      other_scope = Scope.for_user(user_fixture())
      today = Date.utc_today()

      assert Agents.throughput_trends(days: 2, scope: other_scope) == %{
               series: [
                 %{date: Date.add(today, -1), count: 0},
                 %{date: today, count: 0}
               ],
               avg_cycle_minutes: 0.0
             }
    end

    defp complete_with_cycle(column, user, completed_at, minutes) do
      {:ok, task} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          status: :completed,
          completed_at: completed_at,
          time_spent_minutes: minutes,
          review_status: :approved,
          reviewed_at: completed_at,
          reviewed_by_id: user.id
        })

      task
    end
  end

  describe "throughput_trends_from/3 local-day bucketing" do
    test "buckets a completion on the viewer's local day even when its UTC instant is the next UTC day",
         %{column: column} do
      tz = "America/New_York"
      {:ok, local_now} = DateTime.now(tz)
      local_today = DateTime.to_date(local_now)
      # 23:30 local today in a west zone lands on the NEXT UTC day — UTC bucketing
      # would file it under the wrong day; local bucketing must use local_today.
      {:ok, local_dt} = DateTime.new(local_today, ~T[23:30:00], tz)
      utc_completed = local_dt |> DateTime.shift_zone!("Etc/UTC") |> DateTime.truncate(:second)

      {:ok, task} =
        column |> task_fixture() |> Tasks.update_task(%{completed_at: utc_completed})

      series = Agents.throughput_trends_from([task], 2, tz).series

      assert series == [
               %{date: Date.add(local_today, -1), count: 0},
               %{date: local_today, count: 1}
             ]
    end

    test "the most-recent bucket equals the local Completed-today value for the same task set and tz",
         %{column: column, user: user} do
      tasks = [
        complete_at(column, user, days_ago(0), :approved),
        complete_at(column, user, days_ago(0), :rejected),
        complete_at(column, user, days_ago(5), :approved)
      ]

      tz = "America/Los_Angeles"

      last_bucket = List.last(Agents.throughput_trends_from(tasks, 7, tz).series)

      assert last_bucket.count == Agents.throughput_and_success_from(tasks, tz).completed_today
    end

    test "an unknown timezone falls back to UTC bucketing without raising",
         %{column: column, user: user} do
      task = complete_at(column, user, days_ago(0), :approved)

      series = Agents.throughput_trends_from([task], 2, "Mars/Phobos").series

      assert series == [
               %{date: Date.add(Date.utc_today(), -1), count: 0},
               %{date: Date.utc_today(), count: 1}
             ]
    end

    test "returns a zero-filled series anchored on the viewer's local today for an empty window" do
      tz = "America/New_York"
      {:ok, local_now} = DateTime.now(tz)
      local_today = DateTime.to_date(local_now)

      assert Agents.throughput_trends_from([], 3, tz).series == [
               %{date: Date.add(local_today, -2), count: 0},
               %{date: Date.add(local_today, -1), count: 0},
               %{date: local_today, count: 0}
             ]
    end

    test "default_trend_days/0 is the default window and yields that many buckets" do
      assert Agents.default_trend_days() == 14
      assert length(Agents.throughput_trends_from([], Agents.default_trend_days()).series) == 14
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

      assert Agents.fleet_health() == %{working: 1, waiting: 0, idle: 0, stuck: 0}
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

      assert Agents.fleet_health() == %{working: 0, waiting: 0, idle: 0, stuck: 0}
    end
  end

  describe "agent_detail/2" do
    test "returns the drill-down for a populated agent", %{board: board, user: user} do
      doing = column_fixture(board, %{name: "Doing"})
      done = column_fixture(board, %{name: "Done"})
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, doing_task} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          status: :in_progress,
          claimed_at: now
        })

      {:ok, _rejected} =
        done
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          status: :completed,
          claimed_at: now,
          completed_at: now,
          review_status: :rejected,
          reviewed_at: now,
          reviewed_by_id: user.id
        })

      detail = Agents.agent_detail("Claude")

      assert detail.name == "Claude"
      assert detail.current_task == %{identifier: doing_task.identifier, title: doing_task.title}
      # Both tasks were claimed by Claude.
      assert length(detail.claims) == 2
      assert [%{identifier: _, title: _, at: %DateTime{}} | _] = detail.claims
      assert length(detail.failures) == 1
      assert detail.recent_activity != []
    end

    test "returns a 14-day daily completion series for the agent", %{column: column} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          status: :completed,
          completed_at: now
        })

      detail = Agents.agent_detail("Claude")

      assert length(detail.activity_series) == 14

      assert Enum.all?(
               detail.activity_series,
               &match?(%{date: %Date{}, count: c} when is_integer(c) and c >= 0, &1)
             )

      # The series is oldest-first, so the most recent bucket (today) carries
      # the single completion seeded above.
      assert List.last(detail.activity_series).count == 1
    end

    test "returns an approved/rejected/in_progress outcome breakdown",
         %{board: board, user: user} do
      doing = column_fixture(board, %{name: "Doing"})
      done = column_fixture(board, %{name: "Done"})
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      for _ <- 1..2 do
        {:ok, _} =
          done
          |> task_fixture()
          |> Tasks.update_task(%{
            created_by_agent: "Claude",
            completed_by_agent: "Claude",
            status: :completed,
            completed_at: now,
            review_status: :approved,
            reviewed_at: now,
            reviewed_by_id: user.id
          })
      end

      {:ok, _} =
        done
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          status: :completed,
          completed_at: now,
          review_status: :rejected,
          reviewed_at: now,
          reviewed_by_id: user.id
        })

      {:ok, _} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          status: :in_progress,
          claimed_at: now
        })

      detail = Agents.agent_detail("Claude")

      assert detail.outcome.approved == 2
      assert detail.outcome.rejected == 1
      assert detail.outcome.in_progress == 1
      assert_in_delta detail.outcome.success_rate, 2 / 3, 0.001
    end

    test "outcome.success_rate is 0.0 with no reviewed tasks (no divide-by-zero)",
         %{column: column} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          status: :in_progress,
          claimed_at: now
        })

      detail = Agents.agent_detail("Claude")

      assert detail.outcome.success_rate == 0.0
      assert detail.outcome.approved == 0
      assert detail.outcome.rejected == 0
    end

    test "returns nil for an unknown agent" do
      assert Agents.agent_detail("Nobody") == nil
    end

    test "surfaces rejected tasks as failures", %{column: column, user: user} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, task} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          status: :completed,
          completed_at: now,
          review_status: :rejected,
          reviewed_at: now,
          reviewed_by_id: user.id
        })

      detail = Agents.agent_detail("Claude")

      assert [%{identifier: id, title: _, at: %DateTime{}}] = detail.failures
      assert id == task.identifier
    end

    test "returns a nil current_task when its only Doing task is archived", %{board: board} do
      doing = column_fixture(board, %{name: "Doing"})

      {:ok, task} =
        doing
        |> task_fixture()
        |> Tasks.update_task(%{created_by_agent: "Claude", status: :in_progress})

      task |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second)) |> Repo.update!()

      assert %{current_task: nil} = Agents.agent_detail("Claude")
    end

    test "returns a nil current_task when the agent holds no Doing task", %{column: column} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          status: :completed,
          claimed_at: now,
          completed_at: now
        })

      detail = Agents.agent_detail("Claude")

      assert detail.current_task == nil
      # Claim history is still surfaced even with no active task.
      assert length(detail.claims) == 1
      assert detail.failures == []
    end

    test "handles an agent whose only work was rejected", %{column: column, user: user} do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          completed_by_agent: "Claude",
          status: :completed,
          completed_at: now,
          review_status: :rejected,
          reviewed_at: now,
          reviewed_by_id: user.id
        })

      detail = Agents.agent_detail("Claude")

      assert detail.current_task == nil
      assert length(detail.failures) == 1
    end

    test "respects :scope and returns nil for another user's scope", %{column: column} do
      {:ok, _} = column |> task_fixture() |> Tasks.update_task(%{created_by_agent: "Claude"})

      other_scope = Scope.for_user(user_fixture())

      assert Agents.agent_detail("Claude", scope: other_scope) == nil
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

      assert Agents.throughput_and_success_from(tasks) ==
               Agents.throughput_and_success(scope: scope)

      assert Agents.throughput_trends_from(tasks) == Agents.throughput_trends(scope: scope)

      assert Agents.throughput_trends_from(tasks, 3) ==
               Agents.throughput_trends(days: 3, scope: scope)

      agents = Agents.list_agents_from(tasks)
      assert Agents.fleet_health_from(agents) == Agents.fleet_health(scope: scope)

      assert Agents.recent_activity_from(tasks, 200) ==
               Agents.recent_activity(scope: scope, limit: 200)

      assert Agents.agent_detail_from(tasks, "Claude") ==
               Agents.agent_detail("Claude", scope: scope)
    end

    test "agent_detail_from returns nil for an unknown agent", %{user: user} do
      scope = Scope.for_user(user)
      tasks = Agents.fetch_tasks(scope: scope)
      assert Agents.agent_detail_from(tasks, "Nobody") == nil
    end

    test "the _from variants operate only on the scoped task list they are given" do
      # A different user's scope yields an empty task list, so every derived
      # value is empty — proving the shared fetch carries the board scoping.
      other = Scope.for_user(user_fixture())
      tasks = Agents.fetch_tasks(scope: other)

      assert tasks == []
      assert Agents.list_agents_from(tasks) == []
      assert Agents.recent_activity_from(tasks, 200) == []
      assert Agents.agent_detail_from(tasks, "Claude") == nil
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

    test "agent_detail_from keyed by identity drills into only that human's tasks",
         %{column: column, user: user_a} do
      user_b = user_fixture()
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          created_by_id: user_a.id,
          claimed_at: now
        })

      {:ok, _} =
        column
        |> task_fixture()
        |> Tasks.update_task(%{
          created_by_agent: "Claude",
          created_by_id: user_b.id,
          claimed_at: now
        })

      tasks = Agents.fetch_tasks([])
      detail_a = Agents.agent_detail_from(tasks, {"Claude", Integer.to_string(user_a.id)})

      # Only user_a's single claim is in the drill-down, not both humans' tasks.
      assert detail_a.name == "Claude"
      assert length(detail_a.claims) == 1
    end
  end
end
