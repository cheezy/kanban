defmodule Kanban.Agents.AppAgentsTest do
  @moduledoc "Tests for `Kanban.Agents.AppAgents` (W2761): the app's Agents tab."
  # async: false - one test switches the global :plans_enforced application env on.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.AgentActivityFixtures
  import Kanban.AgentSessionsFixtures
  import Kanban.BoardsFixtures
  import Kanban.PlansHelpers
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Agents
  alias Kanban.Agents.AppAgents
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Decisions
  alias Kanban.Tasks
  alias Kanban.Tasks.Task

  setup do
    user = user_fixture()
    board = ai_optimized_board_fixture(user)
    %{user: user, scope: Scope.for_user(user), board: board, cols: columns(board)}
  end

  defp columns(board), do: board |> Columns.list_columns() |> Map.new(&{&1.name, &1})

  defp agent_task(column, attrs \\ %{}),
    do: task_fixture(column, Map.merge(%{created_by_agent: "Claude"}, attrs))

  defp complete!(task) do
    {:ok, task} =
      Tasks.update_task(task, %{"status" => "completed", "completed_at" => DateTime.utc_now()})

    task
  end

  defp archive!(task) do
    task |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second)) |> Repo.update!()
  end

  defp entry(overview, goal), do: Enum.find(overview.goals, &(&1.goal.id == goal.id))

  defp tab_agent(scope, name),
    do: Enum.find(Agents.list_agents_for_app(scope).agents, &(&1.name == name))

  # The roster the /agents page builds for its header (AgentsLive.DataLoader).
  defp web_roster(scope) do
    [scope: scope]
    |> Agents.fetch_tasks()
    |> Agents.merge_current_claims(Agents.fetch_current_claims(scope: scope))
    |> Agents.list_rolled_up_agents_from()
    |> Kanban.Agents.BetweenTasks.merge(Kanban.Agents.BetweenTasks.fetch(scope: scope))
    |> Agents.displayed_roster()
  end

  test "returns the roster and the open goals its agents work on", ctx do
    goal = task_fixture(ctx.cols["Backlog"], %{type: :goal})
    agent_task(ctx.cols["Doing"], %{parent_id: goal.id})
    task_fixture(ctx.cols["Ready"], %{parent_id: goal.id})

    quiet_goal = task_fixture(ctx.cols["Backlog"], %{type: :goal})
    task_fixture(ctx.cols["Ready"], %{parent_id: quiet_goal.id})
    agent_task(ctx.cols["Done"], %{parent_id: quiet_goal.id}) |> complete!()

    overview = Agents.list_agents_for_app(ctx.scope)

    assert [%Agents.Agent{name: "Claude", status: :working}] = overview.agents
    assert [%{goal: %{id: id}, board_id: board_id}] = overview.goals
    assert id == goal.id
    assert board_id == ctx.board.id
  end

  test "the app's agents follow the heartbeat stuck rule (W3187)", ctx do
    claimed_at = :second |> DateTime.utc_now() |> DateTime.add(-3, :hour)

    ctx.cols["Doing"]
    |> task_fixture()
    |> claim_task_fixture("Signalling", ctx.user, %{
      claimed_at: claimed_at,
      last_signal_at: DateTime.add(DateTime.utc_now(), -1, :minute)
    })

    ctx.cols["Doing"]
    |> task_fixture()
    |> claim_task_fixture("Silent", ctx.user, %{
      claimed_at: claimed_at,
      last_signal_at: DateTime.add(DateTime.utc_now(), -45, :minute)
    })

    stuck =
      ctx.scope
      |> Agents.list_agents_for_app()
      |> Map.fetch!(:agents)
      |> Map.new(&{&1.name, &1.stuck})

    assert stuck == %{"Signalling" => false, "Silent" => true}
  end

  describe "when an agent stops being current (W3365)" do
    defp days_ago(days), do: :second |> DateTime.utc_now() |> DateTime.add(-days, :day)

    defp finished!(ctx, name, at) do
      ctx.cols["Done"]
      |> agent_task(%{created_by_agent: name, created_by_id: ctx.user.id})
      |> Ecto.Changeset.change(status: :completed, claimed_at: at, completed_at: at)
      |> Repo.update!()
    end

    # Edge case: a task waiting in Review for days.
    test "An agent with a task in Review for 3 days has idle_until null", ctx do
      at = days_ago(3)

      ctx.cols["Review"]
      |> task_fixture(%{needs_review: true})
      |> claim_task_fixture("Waiting", ctx.user, %{claimed_at: at, last_signal_at: at})

      assert %{status: :waiting, last_active_at: active} = agent = tab_agent(ctx.scope, "Waiting")
      assert NaiveDateTime.diff(NaiveDateTime.utc_now(), active, :hour) >= 71
      assert Agents.idle_until(agent) == nil
      assert {[%{name: "Waiting"}], []} = Agents.fold_idle([agent], DateTime.utc_now())
    end

    test "An agent with a session between tasks has idle_until null", ctx do
      finished!(ctx, "Between", days_ago(3))

      ctx.user
      |> session_token_fixture(ctx.board)
      |> live_session_fixture(%{agent_name: "Between"})

      assert %{status: :idle, between_tasks: [_session]} =
               agent = tab_agent(ctx.scope, "Between")

      assert Agents.idle_until(agent) == nil
    end

    test "keeps the idle agents /agents folds, each with the time its hours ran out", ctx do
      finished!(ctx, "Recent", days_ago(0))
      at = days_ago(3)
      finished!(ctx, "Older", at)

      agents = Agents.list_agents_for_app(ctx.scope).agents

      assert Enum.map(agents, & &1.name) == ["Recent", "Older"]
      assert {[%{name: "Recent"}], [older]} = Agents.fold_idle(agents, DateTime.utc_now())
      assert Agents.idle_until(older) == DateTime.add(at, 24, :hour)
    end
  end

  describe "the order of the agents (W3412)" do
    defp held!(ctx, name, column, attrs \\ %{}),
      do:
        ctx.cols[column]
        |> task_fixture(%{needs_review: true})
        |> claim_task_fixture(name, ctx.user, attrs)

    defp minutes_ago(minutes),
      do: :second |> DateTime.utc_now() |> DateTime.add(-minutes, :minute)

    defp silent!(ctx, name),
      do:
        held!(ctx, name, "Doing", %{
          claimed_at: minutes_ago(180),
          last_signal_at: minutes_ago(45)
        })

    defp failed_hook!(ctx, name) do
      task = held!(ctx, name, "Doing")

      activity_event_fixture(task, %{
        step: "after_doing",
        state: "failed",
        source: "live",
        attempt: 1,
        reason: nil,
        reason_code: nil,
        failed_command: "mix test",
        occurred_at: DateTime.add(task.claimed_at, 5, :second)
      })
    end

    defp names(scope), do: Enum.map(Agents.list_agents_for_app(scope).agents, & &1.name)

    test "overview/2 lists agents in the Wall's order: waiting for its user, failed hook, Silent, review, working, between tasks, idle",
         ctx do
      # Named against the order, and made in the reverse of it.
      agent_task(ctx.cols["Done"], %{created_by_agent: "A idle"}) |> complete!()

      ctx.user
      |> session_token_fixture(ctx.board)
      |> live_session_fixture(%{agent_name: "B between"})

      held!(ctx, "C working", "Doing")
      held!(ctx, "D review", "Review")
      silent!(ctx, "E silent")
      failed_hook!(ctx, "F failed")

      held!(ctx, "G waiting", "Doing", %{
        claim_expires_at: minutes_ago(-60),
        user_wait_kind: :permission,
        user_wait_started_at: DateTime.utc_now()
      })

      assert names(ctx.scope) == [
               "G waiting",
               "F failed",
               "E silent",
               "D review",
               "C working",
               "B between",
               "A idle"
             ]
    end

    test "an agent with a review task and a Silent Doing task sorts as Silent", ctx do
      held!(ctx, "Review", "Review", %{claimed_at: minutes_ago(600)})
      held!(ctx, "Two groups", "Review")
      silent!(ctx, "Two groups")

      assert names(ctx.scope) == ["Two groups", "Review"]
    end

    test "two agents of one rank and one time keep the same order on every read", ctx do
      at = minutes_ago(5)
      for name <- ["Zed", "Abe", "Mia"], do: held!(ctx, name, "Doing", %{claimed_at: at})

      assert names(ctx.scope) == ["Abe", "Mia", "Zed"]
      assert names(ctx.scope) == ["Abe", "Mia", "Zed"]
    end

    test "a failed step-event read raises as the other roster reads do and returns no partial roster",
         ctx do
      held!(ctx, "Claude", "Doing")
      Repo.query!("ALTER TABLE agent_activity_events RENAME COLUMN duration_ms TO away")

      # Of the reads here only the one of the step events selects this column. The Working
      # count needs no step events, so it does not read them.
      assert Agents.working_count_for_app(ctx.scope) == 1

      assert_raise Postgrex.Error, ~r/duration_ms/, fn ->
        Agents.list_agents_for_app(ctx.scope)
      end
    end

    test "a person with no agents gets an empty list", ctx do
      assert Agents.list_agents_for_app(ctx.scope).agents == []
    end

    test "the agents and claims of a board the person lost leave the list", ctx do
      owner = user_fixture()
      shared = ai_optimized_board_fixture(owner)
      {:ok, _member} = Boards.add_user_to_board(shared, ctx.user, :modify, owner)

      held!(ctx, "Mine", "Doing")
      failed_hook!(%{ctx | cols: columns(shared), user: owner}, "Theirs")
      assert names(ctx.scope) == ["Theirs", "Mine"]

      {:ok, _member} = Boards.remove_user_from_board(shared, ctx.user, owner)
      assert names(ctx.scope) == ["Mine"]
    end
  end

  test "a goal's counts are its own tasks, never the goal itself", ctx do
    goal = task_fixture(ctx.cols["Backlog"], %{type: :goal})
    agent_task(ctx.cols["Doing"], %{parent_id: goal.id})
    agent_task(ctx.cols["Review"], %{parent_id: goal.id})
    task_fixture(ctx.cols["Done"], %{parent_id: goal.id}) |> complete!()
    task_fixture(ctx.cols["Ready"], %{parent_id: goal.id, status: :blocked})

    tree = Kanban.Tasks.Goals.get_task_tree(goal.id, ctx.board.id)
    assert tree.counts.total == 5

    assert entry(Agents.list_agents_for_app(ctx.scope), goal).counts ==
             %{total: 4, completed: 1, doing: 1, review: 1, blocked: 1}
  end

  test "archived tasks count as the /agents goal rows count them (D124)", ctx do
    goal = task_fixture(ctx.cols["Backlog"], %{type: :goal})
    agent_task(ctx.cols["Doing"], %{parent_id: goal.id})
    task_fixture(ctx.cols["Done"], %{parent_id: goal.id}) |> complete!() |> archive!()
    task_fixture(ctx.cols["Ready"], %{parent_id: goal.id}) |> archive!()

    assert entry(Agents.list_agents_for_app(ctx.scope), goal).counts ==
             %{total: 2, completed: 1, doing: 1, review: 0, blocked: 0}
  end

  test "an archived task left in Doing or Review does not keep its goal on the list", ctx do
    removed = task_fixture(ctx.cols["Backlog"], %{type: :goal})
    agent_task(ctx.cols["Doing"], %{parent_id: removed.id}) |> archive!()
    agent_task(ctx.cols["Review"], %{parent_id: removed.id}) |> archive!()

    worked = task_fixture(ctx.cols["Backlog"], %{type: :goal})
    agent_task(ctx.cols["Review"], %{parent_id: worked.id})
    agent_task(ctx.cols["Doing"], %{parent_id: worked.id}) |> archive!()

    overview = Agents.list_agents_for_app(ctx.scope)

    assert Enum.map(overview.goals, & &1.goal.id) == [worked.id]

    assert entry(overview, worked).counts == %{
             total: 1,
             completed: 0,
             doing: 0,
             review: 1,
             blocked: 0
           }
  end

  test "completed and archived goals, and goals no agent works on, are left out", ctx do
    # Completed after its task is added, which would otherwise reopen it.
    done = task_fixture(ctx.cols["Done"], %{type: :goal})
    agent_task(ctx.cols["Review"], %{parent_id: done.id})
    done |> Repo.reload!() |> Ecto.Changeset.change(status: :completed) |> Repo.update!()

    archived = task_fixture(ctx.cols["Backlog"], %{type: :goal}) |> archive!()
    agent_task(ctx.cols["Doing"], %{parent_id: archived.id})

    unattended = task_fixture(ctx.cols["Backlog"], %{type: :goal})
    task_fixture(ctx.cols["Doing"], %{parent_id: unattended.id})

    assert Agents.list_agents_for_app(ctx.scope).goals == []
  end

  test "flags a goal whose last after_goal attempt failed", ctx do
    goal =
      ctx.cols["Backlog"]
      |> task_fixture(%{type: :goal})
      |> Ecto.Changeset.change(
        after_goal_status: :pending,
        after_goal_result: %{"exit_code" => 1}
      )
      |> Repo.update!()

    other = task_fixture(ctx.cols["Backlog"], %{type: :goal})
    agent_task(ctx.cols["Doing"], %{parent_id: goal.id})
    agent_task(ctx.cols["Doing"], %{parent_id: other.id})

    overview = Agents.list_agents_for_app(ctx.scope)
    assert entry(overview, goal).hook_failed
    refute entry(overview, other).hook_failed
  end

  describe "goals whose after-goal step failed (D553)" do
    defp waiting_goal(cols) do
      cols["Doing"]
      |> task_fixture(%{type: :goal})
      |> Ecto.Changeset.change(after_goal_status: :pending)
      |> Repo.update!()
    end

    defp report(goal, exit_code) do
      {:ok, goal} = Tasks.report_after_goal(goal, %{"exit_code" => exit_code})
      goal
    end

    # Its one task is done, so no agent is on it any more.
    defp failed_goal(cols) do
      goal = waiting_goal(cols)
      agent_task(cols["Done"], %{parent_id: goal.id}) |> complete!()
      report(goal, 1)
    end

    defp listed(scope),
      do:
        for(
          entry <- Agents.list_agents_for_app(scope).goals,
          do: {entry.goal.id, entry.hook_failed}
        )

    test "me agents: a goal with a failed after-goal step is listed with no agent on it", ctx do
      goal = failed_goal(ctx.cols)
      waiting = waiting_goal(ctx.cols)
      agent_task(ctx.cols["Done"], %{parent_id: waiting.id}) |> complete!()

      assert [entry] = Agents.list_agents_for_app(ctx.scope).goals
      assert {entry.goal.id, entry.hook_failed} == {goal.id, true}
      assert entry.board_id == ctx.board.id
      assert %{total: 1, completed: 1, doing: 0, review: 0} = entry.counts
    end

    test "me agents: the goal goes when the step passes", ctx do
      goal = failed_goal(ctx.cols)
      assert listed(ctx.scope) == [{goal.id, true}]

      report(goal, 0)
      assert listed(ctx.scope) == []
    end

    test "me agents: a goal finished by a person is not listed", ctx do
      goal = failed_goal(ctx.cols)
      assert listed(ctx.scope) == [{goal.id, true}]

      assert {:ok, _goal} = Tasks.finish_failed_goal(ctx.scope, goal.id)
      assert listed(ctx.scope) == []
    end

    test "me agents: a failed goal on another board is not listed", ctx do
      foreign = user_fixture() |> ai_optimized_board_fixture() |> columns()
      goal = failed_goal(foreign)

      # The board has no agent of the person's on it, so nothing else hides the goal.
      assert Tasks.AfterGoalAttempt.failed?(goal)
      assert listed(ctx.scope) == []
      assert listed(nil) == []
    end

    test "me agents: a goal that meets both rules is listed once", ctx do
      goal = failed_goal(ctx.cols)
      agent_task(ctx.cols["Doing"], %{parent_id: goal.id})

      assert listed(ctx.scope) == [{goal.id, true}]
    end

    test "me agents: failed goals and held goals are one list, newest first", ctx do
      ids =
        for kind <- [:held, :failed, :held] do
          goal = if kind == :failed, do: failed_goal(ctx.cols), else: held_goal(ctx.cols)
          goal.id
        end

      assert ctx.scope |> listed() |> Enum.map(&elem(&1, 0)) == Enum.reverse(ids)
    end

    test "me agents: an archived failed goal is not listed", ctx do
      ctx.cols |> failed_goal() |> archive!()
      assert listed(ctx.scope) == []
    end

    test "goals_changed_by? an attempted goal, one made a task, and the goals' own tasks", ctx do
      goal = failed_goal(ctx.cols)
      goals = Agents.list_agents_for_app(ctx.scope).goals
      assert [%{task_ids: [child_id]}] = goals
      child = Repo.get!(Task, child_id)
      other = task_fixture(ctx.cols["Doing"])

      assert AppAgents.goals_changed_by?([], goal)
      assert AppAgents.goals_changed_by?([], %{goal | type: :work})
      assert AppAgents.goals_changed_by?(goals, %{child | parent_id: nil})
      assert AppAgents.goals_changed_by?(goals, %{other | parent_id: goal.id})
      refute AppAgents.goals_changed_by?(goals, other)
      refute AppAgents.goals_changed_by?([], child)
    end

    defp held_goal(cols) do
      goal = task_fixture(cols["Doing"], %{type: :goal})
      agent_task(cols["Doing"], %{parent_id: goal.id})
      goal
    end
  end

  test "an agent on two boards is one agent", ctx do
    second = ai_optimized_board_fixture(ctx.user)
    agent_task(ctx.cols["Doing"])
    agent_task(columns(second)["Review"])

    assert [%Agents.Agent{name: "Claude"}] = Agents.list_agents_for_app(ctx.scope).agents
  end

  test "only boards the person can see contribute", ctx do
    stranger = user_fixture()
    foreign = ai_optimized_board_fixture(stranger)
    foreign_goal = task_fixture(columns(foreign)["Backlog"], %{type: :goal})

    agent_task(columns(foreign)["Doing"], %{created_by_agent: "Codex", parent_id: foreign_goal.id})

    assert Agents.list_agents_for_app(ctx.scope) == %{agents: [], goals: []}
    assert Agents.list_agents_for_app(nil) == %{agents: [], goals: []}
    assert Agents.list_agents_for_app(%Scope{user: nil}) == %{agents: [], goals: []}
  end

  test "boards outside the plan are kept while plans are enforced, the app being open to all",
       ctx do
    enforce_plans()
    goal = task_fixture(ctx.cols["Backlog"], %{type: :goal})
    agent_task(ctx.cols["Doing"], %{parent_id: goal.id})

    assert %{agents: [_agent], goals: [_goal]} = Agents.list_agents_for_app(ctx.scope)
  end

  test "a session on a board outside the plan still counts while plans are enforced", ctx do
    enforce_plans()
    ctx.user |> session_token_fixture(ctx.board) |> live_session_fixture(%{agent_name: "Codex"})

    assert Agents.working_count_for_app(ctx.scope) == 1
    assert %{status: :idle, between_tasks: [_]} = tab_agent(ctx.scope, "Codex")
  end

  describe "working_count (W3172)" do
    defp working_on_tab(scope),
      do: Enum.count(Agents.list_agents_for_app(scope).agents, &(&1.status == :working))

    defp agents_working(scope), do: Decisions.build_with_summary(scope).summary.agents_working

    test "agents_working counts each Doing claim, where the Agents tab lists busy agents", ctx do
      ctx.cols["Doing"] |> task_fixture() |> claim_task_fixture("Claude (a)", ctx.user)
      ctx.cols["Doing"] |> task_fixture() |> claim_task_fixture("Claude (b)", ctx.user)
      ctx.cols["Doing"] |> task_fixture() |> claim_task_fixture("Codex", ctx.user)
      ctx.cols["Review"] |> task_fixture() |> claim_task_fixture("Gemini", ctx.user)

      # Claude and its two subagents are one agent on the tab, but two claims.
      assert Agents.working_count_for_app(ctx.scope) == 3
      assert working_on_tab(ctx.scope) == 2
      assert agents_working(ctx.scope) == 3
    end

    test "A claim on a second board raises both app counts together", ctx do
      ctx.cols["Doing"] |> task_fixture() |> claim_task_fixture("Claude", ctx.user)
      assert {working_on_tab(ctx.scope), agents_working(ctx.scope)} == {1, 1}

      second = ai_optimized_board_fixture(ctx.user)
      columns(second)["Doing"] |> task_fixture() |> claim_task_fixture("Codex", ctx.user)

      assert {working_on_tab(ctx.scope), agents_working(ctx.scope)} == {2, 2}
    end

    test "agents_working counts boards the plan does not unlock", ctx do
      enforce_plans()
      ctx.cols["Doing"] |> task_fixture() |> claim_task_fixture("Claude", ctx.user)

      assert Agents.working_count_for_app(ctx.scope) == 1
      assert {working_on_tab(ctx.scope), agents_working(ctx.scope)} == {1, 1}
    end

    test "counts a claim the capped task fetch drops", ctx do
      old = DateTime.utc_now(:second) |> DateTime.add(-30, :day) |> DateTime.to_naive()

      ctx.cols["Doing"]
      |> task_fixture()
      |> claim_task_fixture("Claude", ctx.user)
      |> Ecto.Changeset.change(updated_at: old)
      |> Repo.update!()

      # A newer task fills the one-row fetch, which here loads nothing by the rules of
      # `Kanban.Agents.ShownTasks`, so only the claims read finds Claude's.
      agent_task(ctx.cols["Done"], %{created_by_agent: "Codex"})
      opts = [max_tasks: 1, max_per_rule: 0]
      assert [%{created_by_agent: "Codex"}] = Agents.fetch_tasks([scope: ctx.scope] ++ opts)

      assert Agents.working_count_for_app(ctx.scope, opts) == 1

      assert Enum.count(
               Agents.list_agents_for_app(ctx.scope, opts).agents,
               &(&1.status == :working)
             ) == 1
    end

    test "AppAgents.working_count counts a session between tasks on an unlocked board", ctx do
      ctx.cols["Doing"] |> task_fixture() |> claim_task_fixture("Claude", ctx.user)
      assert Agents.working_count_for_app(ctx.scope) == 1

      ctx.user |> session_token_fixture(ctx.board) |> live_session_fixture(%{agent_name: "Codex"})

      assert Agents.working_count_for_app(ctx.scope) == 2
      assert %{status: :idle, between_tasks: [_]} = tab_agent(ctx.scope, "Codex")
    end

    test "Decisions.agents_working counts a session between tasks", ctx do
      assert agents_working(ctx.scope) == 0

      ctx.user |> session_token_fixture(ctx.board) |> live_session_fixture(%{agent_name: "Codex"})

      assert agents_working(ctx.scope) == 1
      assert agents_working(ctx.scope) == Agents.working_count_for_app(ctx.scope)
    end

    test "every surface agrees on an agent with a claim and a second session", ctx do
      ctx.cols["Doing"] |> task_fixture() |> claim_task_fixture("Claude", ctx.user)

      ctx.user
      |> session_token_fixture(ctx.board)
      |> live_session_fixture(%{agent_name: "Claude"})

      web =
        ctx.scope
        |> web_roster()
        |> Agents.fleet_health_from()

      assert web.working == 2
      assert web.idle == 0
      assert Agents.working_count_for_app(ctx.scope) == 2
      assert agents_working(ctx.scope) == 2
      assert %{status: :working, between_tasks: [_]} = tab_agent(ctx.scope, "Claude")
      refute ctx.scope |> Kanban.Agents.Idle.idle_keys() |> Enum.any?(&match?({"Claude", _}, &1))
    end

    test "A session on a board the viewer cannot see changes no count", ctx do
      stranger = user_fixture()
      theirs = ai_optimized_board_fixture(stranger)
      stranger |> session_token_fixture(theirs) |> live_session_fixture(%{agent_name: "Claude"})

      assert Agents.working_count_for_app(ctx.scope) == 0
      assert agents_working(ctx.scope) == 0
      assert Agents.list_agents_for_app(ctx.scope).agents == []
      assert stranger |> Scope.for_user() |> Agents.working_count_for_app() == 1
    end

    test "a session past the Silent threshold changes no count and no status", ctx do
      stale = DateTime.add(DateTime.utc_now(), -silent_seconds() - 1, :second)

      ctx.user
      |> session_token_fixture(ctx.board)
      |> live_session_fixture(%{agent_name: "Codex"}, now: stale)

      assert Agents.working_count_for_app(ctx.scope) == 0
      assert agents_working(ctx.scope) == 0
      assert Agents.list_agents_for_app(ctx.scope).agents == []
    end

    test "A user with no boards, or no person, counts zero" do
      assert user_fixture() |> Scope.for_user() |> Agents.working_count_for_app() == 0
      assert Agents.working_count_for_app(nil) == 0
      assert Agents.working_count_for_app(%Scope{user: nil}) == 0
    end
  end

  test "counts today's work in the given time zone, else UTC", ctx do
    at = :second |> DateTime.utc_now() |> DateTime.add(-12, :hour)

    {:ok, _task} =
      agent_task(ctx.cols["Done"])
      |> Tasks.update_task(%{"status" => "completed", "completed_at" => at})

    # Twelve hours ago is "today" in exactly one of two zones twelve hours apart.
    {today_zone, other_zone} = split_zones(at)

    assert [%{today: 1}] = Agents.list_agents_for_app(ctx.scope, timezone: today_zone).agents
    assert [%{today: 0}] = Agents.list_agents_for_app(ctx.scope, timezone: other_zone).agents

    utc_today = if today_zone == "Etc/UTC", do: 1, else: 0
    assert [%{today: ^utc_today}] = Agents.list_agents_for_app(ctx.scope, timezone: nil).agents
    assert [%{today: ^utc_today}] = Agents.list_agents_for_app(ctx.scope).agents
  end

  defp split_zones(at) do
    if Kanban.Timezone.local_date(at, "Etc/UTC") == Kanban.Timezone.local_today("Etc/UTC"),
      do: {"Etc/UTC", "Etc/GMT-12"},
      else: {"Etc/GMT-12", "Etc/UTC"}
  end

  describe "the apps' stuck flag is unchanged by the signal (W3295)" do
    defp beating!(ctx, name, signal_minutes) do
      ctx.cols["Doing"]
      |> task_fixture()
      |> claim_task_fixture(name, ctx.user, %{
        claimed_at: :second |> DateTime.utc_now() |> DateTime.add(-3, :hour),
        last_signal_at: DateTime.add(DateTime.utc_now(), -signal_minutes, :minute)
      })
    end

    defp legacy!(ctx, name, minutes) do
      ctx.cols["Doing"]
      |> task_fixture()
      |> claim_task_fixture(name, ctx.user, %{
        claimed_at: :second |> DateTime.utc_now() |> DateTime.add(-minutes, :minute),
        last_signal_at: nil
      })
    end

    defp stuck_by_name(ctx),
      do:
        ctx.scope
        |> Agents.list_agents_for_app()
        |> Map.fetch!(:agents)
        |> Map.new(&{&1.name, &1.stuck})

    test "keeps stuck for a live-capable agent past 30 minutes and a legacy one past 60", ctx do
      beating!(ctx, "Live late", 31)
      beating!(ctx, "Live early", 25)
      legacy!(ctx, "Legacy late", 61)
      legacy!(ctx, "Legacy early", 59)

      assert stuck_by_name(ctx) ==
               %{
                 "Live late" => true,
                 "Live early" => false,
                 "Legacy late" => true,
                 "Legacy early" => false
               }
    end

    test "keeps stuck for a legacy claim beside a live one under one name", ctx do
      legacy!(ctx, "Mixed", 90)
      beating!(ctx, "Mixed", 1)
      legacy!(ctx, "Fresh mixed", 20)
      beating!(ctx, "Fresh mixed", 45)
      legacy!(ctx, "Fine mixed", 20)
      beating!(ctx, "Fine mixed", 1)

      assert stuck_by_name(ctx) ==
               %{"Mixed" => true, "Fresh mixed" => true, "Fine mixed" => false}
    end

    test "agrees with the web roster's stuck flag for every agent", ctx do
      beating!(ctx, "Live late", 45)
      beating!(ctx, "Live fine", 1)
      legacy!(ctx, "Legacy late", 90)
      legacy!(ctx, "Legacy fine", 10)

      web = web_roster(ctx.scope) |> Map.new(&{&1.name, {&1.stuck, &1.signal}})

      assert stuck_by_name(ctx) == Map.new(web, fn {name, {stuck, _signal}} -> {name, stuck} end)

      assert web == %{
               "Live late" => {true, :silent},
               "Live fine" => {false, :active},
               "Legacy late" => {true, nil},
               "Legacy fine" => {false, nil}
             }
    end

    test "the tab's agents carry the signal the web roster carries", ctx do
      beating!(ctx, "Silent", 45)

      assert %Agents.Agent{signal: :silent, stuck: true} = tab_agent(ctx.scope, "Silent")
    end
  end
end
