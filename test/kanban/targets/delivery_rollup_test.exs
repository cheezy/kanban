defmodule Kanban.Targets.DeliveryRollupTest do
  use Kanban.DataCase, async: true

  import Ecto.Query, only: [from: 2]
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Agents.Agent
  alias Kanban.Repo
  alias Kanban.Targets.AppTargets
  alias Kanban.Targets.DeliveryRollup
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks

  setup do
    user = user_fixture()
    board = board_fixture(user)
    doing = column_fixture(board, %{name: "Doing"})
    %{user: user, scope: Scope.for_user(user), board: board, doing: doing}
  end

  describe "build/2 — agent-to-target attribution" do
    test "a goal's agent is attributed to that goal's target", %{scope: scope, doing: doing} do
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(doing, target)
      agent_task(doing, %{created_by_agent: "Ada", parent_id: goal.id, claimed_at: ago(5)})

      rollup = DeliveryRollup.build(scope)

      assert [entry] = rollup.targets
      assert entry.target.id == target.id
      assert Enum.map(entry.goals, & &1.id) == [goal.id]
      assert [%Agent{name: "Ada"}] = entry.agents
      assert entry.stalled_agents == []
      assert entry.stalled_goals == []
      assert rollup.unrolled_agents == []
    end

    test "an agent active on two targets appears under both", %{scope: scope, doing: doing} do
      target_a = delivery_target_fixture(scope.user, %{name: "A"})
      target_b = delivery_target_fixture(scope.user, %{name: "B"})
      goal_a = goal_on_target(doing, target_a)
      goal_b = goal_on_target(doing, target_b)
      agent_task(doing, %{created_by_agent: "Ada", parent_id: goal_a.id, claimed_at: ago(5)})
      agent_task(doing, %{created_by_agent: "Ada", parent_id: goal_b.id, claimed_at: ago(5)})

      rollup = DeliveryRollup.build(scope)

      for entry <- rollup.targets do
        assert [%Agent{name: "Ada"}] = entry.agents
      end

      assert rollup.unrolled_agents == []
    end
  end

  describe "build/2 — agents outside the rollup" do
    # The rollup fetch is bounded to target-bridged tasks (D122): a task can only
    # be fetched when its parent goal is assigned to a target. An agent whose work
    # never reaches a target is therefore not fetched at all — it appears in
    # neither the target rollups nor `unrolled_agents` (retained but always []).
    test "an agent whose task has no goal parent is excluded from the bounded rollup",
         %{scope: scope, doing: doing} do
      agent_task(doing, %{created_by_agent: "Orphan", claimed_at: ago(5)})

      rollup = DeliveryRollup.build(scope)

      assert rollup.targets == []
      assert rollup.unrolled_agents == []
    end

    test "an agent whose parent goal has no target is excluded from the bounded rollup",
         %{scope: scope, doing: doing} do
      goal = task_fixture(doing, %{type: :goal})
      agent_task(doing, %{created_by_agent: "Ada", parent_id: goal.id, claimed_at: ago(5)})

      rollup = DeliveryRollup.build(scope)

      assert rollup.targets == []
      assert rollup.unrolled_agents == []
    end

    test "only target-active agents populate the rollup; orphan work is excluded",
         %{scope: scope, doing: doing} do
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(doing, target)
      agent_task(doing, %{created_by_agent: "Ada", parent_id: goal.id, claimed_at: ago(5)})
      agent_task(doing, %{created_by_agent: "Orphan", claimed_at: ago(5)})

      rollup = DeliveryRollup.build(scope)

      assert [%Agent{name: "Ada"}] = hd(rollup.targets).agents
      assert rollup.unrolled_agents == []
      # Orphan reaches no target, so it is absent from the annotation map; a
      # lookup for it yields no annotations (how AgentsLive reads the map).
      assert Map.get(rollup.agent_targets, {"Orphan", "none"}, []) == []
    end
  end

  describe "build/2 — stalled goals and agents" do
    test "a stalled agent surfaces under the correct at-risk target", %{
      scope: scope,
      doing: doing
    } do
      now = ~U[2026-07-01 00:00:00Z]

      # At-risk target: created 80 days before `now`, due 20 days after, with
      # no completed work — elapsed calendar (0.8) far outruns work share (0.0).
      at_risk =
        delivery_target_fixture(scope.user, %{name: "AtRisk", target_date: ~D[2026-07-21]})

      backdate_target(at_risk, ~N[2026-04-12 00:00:00])
      at_risk_goal = goal_on_target(doing, at_risk)
      # Stuck: active in Doing, last touched 90 minutes ago (> 60m threshold).
      agent_task(doing, %{
        created_by_agent: "Stalled",
        parent_id: at_risk_goal.id,
        claimed_at: ago(90)
      })

      # A healthy on-track target with a fresh agent, to prove correct routing.
      on_track =
        delivery_target_fixture(scope.user, %{name: "OnTrack", target_date: ~D[2026-12-31]})

      on_track_goal = goal_on_target(doing, on_track)

      agent_task(doing, %{
        created_by_agent: "Fresh",
        parent_id: on_track_goal.id,
        claimed_at: ago(5)
      })

      rollup = DeliveryRollup.build(scope, now: now)

      at_risk_entry = Enum.find(rollup.targets, &(&1.target.id == at_risk.id))
      on_track_entry = Enum.find(rollup.targets, &(&1.target.id == on_track.id))

      assert at_risk_entry.status == :at_risk
      assert [%Agent{name: "Stalled", stuck: true}] = at_risk_entry.stalled_agents
      assert Enum.map(at_risk_entry.stalled_goals, & &1.id) == [at_risk_goal.id]

      assert on_track_entry.status == :on_track
      assert on_track_entry.stalled_agents == []
      assert on_track_entry.stalled_goals == []
    end

    test "DeliveryRollup marks a goal stalled by a silent heartbeating agent", %{
      scope: scope,
      doing: doing
    } do
      now = ~U[2026-07-01 00:00:00Z]
      target = delivery_target_fixture(scope.user, %{name: "AtRisk", target_date: ~D[2026-07-21]})
      backdate_target(target, ~N[2026-04-12 00:00:00])
      goal = goal_on_target(doing, target)

      # Claimed three hours ago and heartbeated, but silent for 40 minutes:
      # inside the 60-minute rule, past the 30-minute heartbeat rule.
      doing
      |> agent_task(%{created_by_agent: "Quiet", parent_id: goal.id, claimed_at: ago(180)})
      |> Ecto.Changeset.change(last_signal_at: %{ago(40) | microsecond: {0, 6}})
      |> Repo.update!()

      entry = scope |> DeliveryRollup.build(now: now) |> Map.fetch!(:targets) |> hd()

      assert entry.status == :at_risk
      assert [%Agent{name: "Quiet", stuck: true}] = entry.stalled_agents
      assert Enum.map(entry.stalled_goals, & &1.id) == [goal.id]
    end

    test "an archived stuck task does not stall its goal or target", %{
      scope: scope,
      doing: doing
    } do
      now = ~U[2026-07-01 00:00:00Z]

      # The same at-risk target as above, so only the stall is in question.
      target =
        delivery_target_fixture(scope.user, %{name: "AtRisk", target_date: ~D[2026-07-21]})

      backdate_target(target, ~N[2026-04-12 00:00:00])
      goal = goal_on_target(doing, target)

      # Would be stuck (Doing, last touched 90 minutes ago), but it is archived.
      doing
      |> agent_task(%{created_by_agent: "Archiver", parent_id: goal.id, claimed_at: ago(90)})
      |> archive!()

      [entry] = DeliveryRollup.build(scope, now: now).targets

      assert entry.status == :at_risk
      # Still attributed to the target, but neither stuck nor stalling it.
      assert [%Agent{name: "Archiver", stuck: false, status: :idle}] = entry.agents
      assert entry.stalled_agents == []
      assert entry.stalled_goals == []
      assert entry.stalled_details == []
      assert DeliveryRollup.build_target(scope, target, now: now).stalled_goals == []
    end

    test "stalled_details pairs each stalled goal with the stalled agents on it",
         %{scope: scope, doing: doing} do
      target = delivery_target_fixture(scope.user)
      goal_a = goal_on_target(doing, target)
      goal_b = goal_on_target(doing, target)

      # Stuck agent on goal_a; a different stuck agent on goal_b; a healthy
      # agent on goal_a that must NOT appear in the stalled details.
      agent_task(doing, %{created_by_agent: "StalledA", parent_id: goal_a.id, claimed_at: ago(90)})

      agent_task(doing, %{created_by_agent: "StalledB", parent_id: goal_b.id, claimed_at: ago(90)})

      agent_task(doing, %{created_by_agent: "Fresh", parent_id: goal_a.id, claimed_at: ago(5)})

      [entry] = DeliveryRollup.build(scope).targets

      details = Map.new(entry.stalled_details, fn d -> {d.goal.id, agent_names(d.agents)} end)

      assert details[goal_a.id] == ["StalledA"]
      assert details[goal_b.id] == ["StalledB"]
      # Every stalled goal appears exactly once in the details.
      assert length(entry.stalled_details) == 2
    end

    test "stalled_details is empty when no agent is stalled", %{scope: scope, doing: doing} do
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(doing, target)
      agent_task(doing, %{created_by_agent: "Ada", parent_id: goal.id, claimed_at: ago(5)})

      [entry] = DeliveryRollup.build(scope).targets

      assert entry.stalled_details == []
    end

    test "a dormant agent still holding live work stalls its goal", %{scope: scope, board: board} do
      review = column_fixture(board, %{name: "Review"})
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(review, target)

      # In Review, so never stuck; claimed weeks ago, so its agent is dormant.
      agent_task(review, %{
        created_by_agent: "Sleepy",
        parent_id: goal.id,
        claimed_at: ago(30 * 24 * 60)
      })

      [entry] = DeliveryRollup.build(scope).targets

      assert [%Agent{name: "Sleepy", dormant: true}] = entry.stalled_agents

      assert [%{goal: %{id: goal_id}, agents: [%Agent{stuck: false, dormant: true}]}] =
               entry.stalled_details

      assert goal_id == goal.id
    end

    test "a dormant agent whose work on the goal is done does not stall it",
         %{scope: scope, board: board} do
      done = column_fixture(board, %{name: "Done"})
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(done, target)

      task =
        agent_task(done, %{
          created_by_agent: "Sleepy",
          parent_id: goal.id,
          status: :completed,
          completed_at: ~U[2026-01-01 00:00:00Z]
        })

      backdate_updated_at(task, ~N[2026-01-01 00:00:00])

      [entry] = DeliveryRollup.build(scope).targets

      assert [%Agent{name: "Sleepy", dormant: true}] = entry.agents
      assert entry.stalled_agents == []
      assert entry.stalled_goals == []
      assert entry.stalled_details == []
    end

    test "one stuck task stalls only its own goal, not every goal its agent worked on",
         %{scope: scope, board: board, doing: doing} do
      done = column_fixture(board, %{name: "Done"})
      target = delivery_target_fixture(scope.user)
      stuck_goal = goal_on_target(doing, target)
      finished_goal = goal_on_target(done, target)
      untouched_goal = goal_on_target(doing, target)

      # The same agent identity: stuck on one goal, finished on another, and the
      # creator of a goal no one has started.
      agent_task(doing, %{created_by_agent: "Opus", parent_id: stuck_goal.id, claimed_at: ago(90)})

      agent_task(done, %{
        created_by_agent: "Opus",
        parent_id: finished_goal.id,
        status: :completed,
        completed_at: ago(30)
      })

      backlog = column_fixture(board, %{name: "Backlog"})

      agent_task(backlog, %{created_by_agent: "Opus", parent_id: untouched_goal.id, status: :open})

      [entry] = DeliveryRollup.build(scope).targets

      assert [%Agent{name: "Opus", stuck: true}] = entry.stalled_agents
      assert Enum.map(entry.stalled_goals, & &1.id) == [stuck_goal.id]

      assert [%{goal: %{id: goal_id}, agents: [%Agent{name: "Opus", stuck: true}]}] =
               entry.stalled_details

      assert goal_id == stuck_goal.id
    end

    test "an agent stuck on another goal's task is not named Stuck on a goal it is moving",
         %{scope: scope, doing: doing} do
      target = delivery_target_fixture(scope.user)
      stuck_goal = goal_on_target(doing, target)
      moving_goal = goal_on_target(doing, target)

      agent_task(doing, %{created_by_agent: "Opus", parent_id: stuck_goal.id, claimed_at: ago(90)})

      agent_task(doing, %{created_by_agent: "Opus", parent_id: moving_goal.id, claimed_at: ago(5)})

      [entry] = DeliveryRollup.build(scope).targets

      assert Enum.map(entry.stalled_goals, & &1.id) == [stuck_goal.id]

      assert DeliveryRollup.build_target(scope, target).stalled_goals |> Enum.map(& &1.id) ==
               [stuck_goal.id]
    end

    test "a healthy agent does not stall its goal", %{scope: scope, doing: doing} do
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(doing, target)
      agent_task(doing, %{created_by_agent: "Ada", parent_id: goal.id, claimed_at: ago(5)})

      [entry] = DeliveryRollup.build(scope).targets

      assert [%Agent{name: "Ada"}] = entry.agents
      assert entry.stalled_agents == []
      assert entry.stalled_goals == []
    end
  end

  describe "build/2 — board scoping" do
    test "targets and goals on inaccessible boards are excluded", %{scope: scope, doing: doing} do
      # Accessible: our own target with an agent.
      mine = delivery_target_fixture(scope.user)
      my_goal = goal_on_target(doing, mine)
      agent_task(doing, %{created_by_agent: "Mine", parent_id: my_goal.id, claimed_at: ago(5)})

      # Inaccessible: a foreign user's board, target, goal, and agent.
      other = user_fixture()
      other_doing = other |> board_fixture() |> column_fixture(%{name: "Doing"})
      foreign = delivery_target_fixture(other)
      foreign_goal = goal_on_target(other_doing, foreign)

      agent_task(other_doing, %{
        created_by_agent: "Foreign",
        parent_id: foreign_goal.id,
        claimed_at: ago(5)
      })

      rollup = DeliveryRollup.build(scope)

      assert [entry] = rollup.targets
      assert entry.target.id == mine.id
      assert [%Agent{name: "Mine"}] = entry.agents
      refute Enum.any?(rollup.targets, &(&1.target.id == foreign.id))
      refute Enum.any?(rollup.unrolled_agents, &(&1.name == "Foreign"))
    end
  end

  describe "build/2 — shape and defaults" do
    test "an empty board yields no targets and no unrolled agents", %{scope: scope} do
      assert DeliveryRollup.build(scope) == %{
               targets: [],
               unrolled_agents: [],
               agent_targets: %{}
             }
    end

    test "each target entry carries every rollup field", %{scope: scope, doing: doing} do
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(doing, target)
      agent_task(doing, %{created_by_agent: "Ada", parent_id: goal.id, claimed_at: ago(5)})

      [entry] = DeliveryRollup.build(scope).targets

      assert %{
               target: %DeliveryTarget{},
               status: status,
               goals: [_ | _],
               agents: [_ | _],
               stalled_goals: [],
               stalled_agents: []
             } = entry

      assert status in [:complete, :missed, :at_risk, :on_track]
      assert Map.has_key?(entry, :estimated_completion_date)
    end

    test "carries the summary's estimated completion date so a slip can be explained",
         %{scope: scope, doing: doing} do
      # W1952: KanbanWeb.TargetRiskExplainer names both dates when a target is
      # at risk from an estimate slip, so the rollup entry has to forward the
      # date the status was derived from — not just the status.
      target =
        delivery_target_fixture(scope.user, %{name: "Slipping", target_date: ~D[2026-07-26]})

      goal = goal_on_target(doing, target)

      # 4 children completed at an exact 1-day lead (the pace sample) + 1 open,
      # so remaining is 1 and the projection is one day on from the anchor.
      for _ <- 1..4 do
        doing
        |> task_fixture(%{parent_id: goal.id})
        |> Ecto.Changeset.change(
          status: :completed,
          completed_at: ~U[2026-07-01 12:00:00Z],
          inserted_at: ~N[2026-06-30 12:00:00]
        )
        |> Repo.update!()
      end

      task_fixture(doing, %{parent_id: goal.id})

      [entry] = DeliveryRollup.build(scope, now: ~U[2026-07-26 00:00:00Z]).targets

      assert entry.estimated_completion_date == ~D[2026-07-27]
      # The same value the status was derived from — a slip past Jul 26.
      assert entry.status == :at_risk
    end
  end

  describe "build/2 — task counts and the time zone (W2763)" do
    test "entries carry completed and total", %{scope: scope, doing: doing} do
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(doing, target)
      other = goal_on_target(doing, target)

      doing
      |> task_fixture(%{parent_id: goal.id})
      |> Ecto.Changeset.change(status: :completed, completed_at: ~U[2026-06-30 12:00:00Z])
      |> Repo.update!()

      task_fixture(doing, %{parent_id: goal.id})
      task_fixture(doing, %{parent_id: other.id})

      now = ~U[2026-07-01 00:00:00Z]
      [entry] = DeliveryRollup.build(scope, now: now).targets
      [summary] = Kanban.Targets.list_targets_with_status(scope, now)

      assert {entry.completed, entry.total} == {1, 3}
      # Passed through from the summary, so they are the boards strip's counts.
      assert {entry.completed, entry.total} == {summary.completed, summary.total}
    end

    test "a target with no child tasks counts zero of zero", %{scope: scope, doing: doing} do
      target = delivery_target_fixture(scope.user)
      goal_on_target(doing, target)

      [entry] = DeliveryRollup.build(scope, now: ~U[2026-07-01 00:00:00Z]).targets

      assert {entry.completed, entry.total} == {0, 0}
    end

    test "a device time zone moves a target across midnight", %{scope: scope, doing: doing} do
      # 13:00 UTC on the target date is already 01:00 the next day in Auckland
      # (UTC+12 in July), so the same instant is the target's last day in UTC
      # and a day past it in Auckland.
      instant = ~U[2026-07-10 13:00:00Z]
      target = delivery_target_fixture(scope.user, %{target_date: ~D[2026-07-10]})
      backdate_target(target, ~N[2026-06-10 00:00:00])
      goal = goal_on_target(doing, target)
      task_fixture(doing, %{parent_id: goal.id})

      [utc] = DeliveryRollup.build(scope, timezone: "Etc/UTC", now: instant).targets

      [auckland] =
        DeliveryRollup.build(scope,
          timezone: "Pacific/Auckland",
          now: DateTime.shift_zone!(instant, "Pacific/Auckland")
        ).targets

      assert utc.status == :at_risk
      assert auckland.status == :missed
    end
  end

  describe "build_target/3 — one target's entry (W2763)" do
    test "equals build/2's entry for every target, by struct or by id",
         %{scope: scope, doing: doing} do
      now = ~U[2026-07-01 00:00:00Z]

      # The two completed on-track children below are a 1-day lead-time sample
      # on this board, so the at-risk target has an estimate (2 open children,
      # Jul 3) and, since D495, that estimate alone decides: its date is set
      # before it so the target is still at risk.
      at_risk =
        delivery_target_fixture(scope.user, %{name: "AtRisk", target_date: ~D[2026-07-02]})

      backdate_target(at_risk, ~N[2026-04-12 00:00:00])
      at_risk_goal = goal_on_target(doing, at_risk)

      on_track =
        delivery_target_fixture(scope.user, %{name: "OnTrack", target_date: ~D[2026-12-31]})

      on_track_goal = goal_on_target(doing, on_track)

      agent_task(doing, %{
        created_by_agent: "Stalled",
        parent_id: at_risk_goal.id,
        claimed_at: ago(90)
      })

      agent_task(doing, %{
        created_by_agent: "Fresh",
        parent_id: on_track_goal.id,
        claimed_at: ago(5)
      })

      # One agent on both targets: its flags come from all of its work.
      agent_task(doing, %{
        created_by_agent: "Both",
        parent_id: at_risk_goal.id,
        claimed_at: ago(5)
      })

      agent_task(doing, %{
        created_by_agent: "Both",
        parent_id: on_track_goal.id,
        claimed_at: ago(5)
      })

      for _ <- 1..2 do
        doing
        |> task_fixture(%{parent_id: on_track_goal.id})
        |> Ecto.Changeset.change(
          status: :completed,
          completed_at: ~U[2026-06-30 12:00:00Z],
          inserted_at: ~N[2026-06-29 12:00:00]
        )
        |> Repo.update!()
      end

      opts = [timezone: "Pacific/Auckland", now: DateTime.shift_zone!(now, "Pacific/Auckland")]
      full = DeliveryRollup.build(scope, opts).targets

      assert full |> Enum.map(& &1.target.id) |> Enum.sort() ==
               Enum.sort([at_risk.id, on_track.id])

      for entry <- full do
        assert DeliveryRollup.build_target(scope, entry.target, opts) == entry
        assert DeliveryRollup.build_target(scope, entry.target.id, opts) == entry
      end

      risky = DeliveryRollup.build_target(scope, at_risk, opts)
      assert risky.status == :at_risk
      assert [%{goal: %{id: goal_id}, agents: [%Agent{name: "Stalled"}]}] = risky.stalled_details
      assert goal_id == at_risk_goal.id
      assert agent_names(risky.agents) == ["Both", "Stalled"]
      assert DeliveryRollup.build_target(scope, on_track, opts).completed == 2
    end

    test "is nil for a target build/2 has no entry for", %{scope: scope, doing: doing} do
      archived = delivery_target_fixture(scope.user)
      goal_on_target(doing, archived)

      archived =
        archived |> Ecto.Changeset.change(archived_at: DateTime.utc_now()) |> Repo.update!()

      other = user_fixture()
      other_doing = other |> board_fixture() |> column_fixture(%{name: "Doing"})
      foreign = delivery_target_fixture(other)
      goal_on_target(other_doing, foreign)

      empty = delivery_target_fixture(scope.user)

      assert DeliveryRollup.build(scope).targets == []

      for target <- [archived, foreign, empty] do
        assert DeliveryRollup.build_target(scope, target) == nil
      end

      assert DeliveryRollup.build_target(scope, -1) == nil
    end
  end

  describe "build/2 — agent_targets annotation" do
    test "annotates an agent with the target and goal it advances", %{scope: scope, doing: doing} do
      target = delivery_target_fixture(scope.user, %{name: "Launch"})
      goal = goal_on_target(doing, target)
      {:ok, goal} = Tasks.update_task(goal, %{title: "Ship the API"})
      agent_task(doing, %{created_by_agent: "Ada", parent_id: goal.id, claimed_at: ago(5)})

      rollup = DeliveryRollup.build(scope)

      assert [%{target: t, goal: g, status: status}] = rollup.agent_targets[{"Ada", "none"}]
      assert t.id == target.id
      assert g.id == goal.id
      assert status == :on_track
    end

    test "an agent with no target yields no annotations", %{scope: scope, doing: doing} do
      agent_task(doing, %{created_by_agent: "Orphan", claimed_at: ago(5)})

      rollup = DeliveryRollup.build(scope)

      # A non-target agent is not fetched into the bounded rollup, so it has no
      # key in the annotation map; a lookup (as AgentsLive does) yields no
      # annotations.
      assert Map.get(rollup.agent_targets, {"Orphan", "none"}, []) == []
    end

    test "annotates an agent advancing goals on two targets", %{scope: scope, doing: doing} do
      target_a = delivery_target_fixture(scope.user, %{name: "A"})
      target_b = delivery_target_fixture(scope.user, %{name: "B"})
      goal_a = goal_on_target(doing, target_a)
      goal_b = goal_on_target(doing, target_b)
      agent_task(doing, %{created_by_agent: "Ada", parent_id: goal_a.id, claimed_at: ago(5)})
      agent_task(doing, %{created_by_agent: "Ada", parent_id: goal_b.id, claimed_at: ago(5)})

      rollup = DeliveryRollup.build(scope)

      target_ids =
        rollup.agent_targets[{"Ada", "none"}] |> Enum.map(& &1.target.id) |> Enum.sort()

      assert target_ids == Enum.sort([target_a.id, target_b.id])
    end
  end

  describe "build/2 — bounded fetch (D122 regression)" do
    # Before D122, fetch_bridged_tasks pulled the ENTIRE board-scoped task
    # history (the :all_time no-op branch) and preloaded over all of it, which
    # at production row counts exceeded the database statement timeout and
    # crashed the /agents load. The fetch is now bounded to target-bridged tasks.
    # This guard proves a large volume of non-target work is never scanned into
    # the rollup: only the target-active agent is present, and build/2 completes
    # — no attribution for the bridged agent is dropped.
    test "a large non-target task history is excluded; only bridged agents appear",
         %{scope: scope, doing: doing} do
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(doing, target)
      agent_task(doing, %{created_by_agent: "Bridged", parent_id: goal.id, claimed_at: ago(5)})

      # A large body of orphan work the old unbounded fetch would have scanned
      # (a distinct agent per task, so an unbounded roster would list them all).
      for n <- 1..60 do
        agent_task(doing, %{created_by_agent: "Orphan#{n}", claimed_at: ago(5)})
      end

      rollup = DeliveryRollup.build(scope)

      assert [entry] = rollup.targets
      assert [%Agent{name: "Bridged"}] = entry.agents
      # None of the 60 orphan agents leaked into the rollup.
      assert rollup.unrolled_agents == []
      assert Map.keys(rollup.agent_targets) == [{"Bridged", "none"}]
    end

    test "a long-dormant agent still attributed to a target is not dropped by the bound",
         %{scope: scope, board: board} do
      # The bound is by relevance, not time, so an agent whose only activity is
      # far in the past is still fetched and still attributed — unlike a
      # trailing time window, which would silently drop it.
      done = column_fixture(board, %{name: "Done"})
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(done, target)

      task =
        agent_task(done, %{
          created_by_agent: "Ancient",
          parent_id: goal.id,
          status: :completed,
          completed_at: ~U[2026-01-01 00:00:00Z]
        })

      backdate_updated_at(task, ~N[2026-01-01 00:00:00])

      [entry] = DeliveryRollup.build(scope).targets

      # Still attributed, but its work is done, so it stalls nothing.
      assert [%Agent{name: "Ancient", dormant: true}] = entry.agents
      assert entry.stalled_goals == []
    end

    test "a mixed-work agent's dormancy is scoped to its target work, not all work",
         %{scope: scope, board: board} do
      # Intended semantics after D122: because the rollup fetch is bounded to
      # target-bridged tasks, an agent's stuck/dormant flags reflect its target
      # work only. An agent whose ONLY target activity is long stale is dormant
      # on that target even if it has recent non-target activity — under the old
      # all-tasks fetch that recent non-target work would have kept it non-dormant
      # and hidden the fact that it has abandoned the target. The delivery rollup
      # answers "is this agent advancing its target", so target-scoped dormancy
      # is the correct reading.
      done = column_fixture(board, %{name: "Done"})
      doing = column_fixture(board, %{name: "Doing"})
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(done, target)

      # Split's only target work: completed and last touched far in the past.
      stale_target_task =
        agent_task(done, %{
          created_by_agent: "Split",
          parent_id: goal.id,
          status: :completed,
          completed_at: ~U[2026-01-01 00:00:00Z]
        })

      backdate_updated_at(stale_target_task, ~N[2026-01-01 00:00:00])

      # Recent non-target work by the same agent identity — excluded by the bound.
      agent_task(doing, %{created_by_agent: "Split", claimed_at: ago(5)})

      [entry] = DeliveryRollup.build(scope).targets

      assert [%Agent{name: "Split", dormant: true}] = entry.agents
      # Its target work is done, so its dormancy stalls no goal.
      assert entry.stalled_goals == []
    end
  end

  # --- helpers ---------------------------------------------------------------

  defp goal_on_target(column, target) do
    goal = task_fixture(column, %{type: :goal})
    {:ok, goal} = Tasks.update_task(goal, %{target_id: target.id})
    goal
  end

  defp agent_task(column, attrs) do
    {:ok, task} =
      column
      |> task_fixture()
      |> Tasks.update_task(Map.merge(%{status: :in_progress}, attrs))

    task
  end

  defp archive!(task) do
    task |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second)) |> Repo.update!()
  end

  defp agent_names(agents), do: agents |> Enum.map(& &1.name) |> Enum.sort()

  defp ago(minutes) do
    DateTime.utc_now() |> DateTime.add(-minutes * 60, :second) |> DateTime.truncate(:second)
  end

  defp backdate_target(%DeliveryTarget{id: id}, %NaiveDateTime{} = at) do
    from(t in DeliveryTarget, where: t.id == ^id)
    |> Repo.update_all(set: [inserted_at: at])
  end

  defp backdate_updated_at(%{id: id}, %NaiveDateTime{} = at) do
    from(t in Kanban.Tasks.Task, where: t.id == ^id)
    |> Repo.update_all(set: [updated_at: at])
  end

  describe "build/2 reads the stuck flag the signal leaves unchanged (W3295)" do
    # A heartbeating claim: claimed three hours ago, last signal `minutes` ago.
    defp heartbeating(column, goal, name, minutes) do
      column
      |> agent_task(%{created_by_agent: name, parent_id: goal.id, claimed_at: ago(180)})
      |> Ecto.Changeset.change(last_signal_at: %{ago(minutes) | microsecond: {0, 6}})
      |> Repo.update!()
    end

    test "DeliveryRollup and target risk reasons still read the stuck flag", %{
      scope: scope,
      doing: doing
    } do
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(doing, target)
      heartbeating(doing, goal, "Silent", 40)
      heartbeating(doing, goal, "Active", 1)
      agent_task(doing, %{created_by_agent: "Legacy", parent_id: goal.id, claimed_at: ago(90)})

      [entry] = DeliveryRollup.build(scope).targets

      # The rollup stalls the goal on the Silent and the legacy agent, not the Active one.
      assert agent_names(entry.stalled_agents) == ["Legacy", "Silent"]
      assert [%{goal: %{id: goal_id}, agents: details}] = entry.stalled_details
      assert goal_id == goal.id
      assert agent_names(details) == ["Legacy", "Silent"]

      reasons = Map.new(entry.agents, &{&1.name, AppTargets.reasons(&1)})
      assert reasons == %{"Silent" => [:stuck], "Legacy" => [:stuck], "Active" => []}

      signals = Map.new(entry.stalled_agents, &{&1.name, &1.signal})
      assert signals == %{"Silent" => :silent, "Legacy" => nil}
    end

    test "a Silent agent stalls its goal and is named stuck", %{scope: scope, doing: doing} do
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(doing, target)
      heartbeating(doing, goal, "Silent", 40)

      [entry] = DeliveryRollup.build(scope).targets

      assert [%Agent{name: "Silent", stuck: true, signal: :silent}] = entry.stalled_agents
      assert Enum.map(entry.stalled_goals, & &1.id) == [goal.id]
    end

    test "an Active agent on a long run does not stall its goal", %{scope: scope, doing: doing} do
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(doing, target)
      heartbeating(doing, goal, "Active", 1)

      [entry] = DeliveryRollup.build(scope).targets

      assert [%Agent{name: "Active", stuck: false, signal: :active}] = entry.agents
      assert entry.stalled_agents == []
      assert entry.stalled_goals == []
    end

    test "a Quiet agent at 20 minutes does not stall its goal", %{scope: scope, doing: doing} do
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(doing, target)
      heartbeating(doing, goal, "Quiet", 20)

      [entry] = DeliveryRollup.build(scope).targets

      assert [%Agent{name: "Quiet", stuck: false, signal: :quiet}] = entry.agents
      assert entry.stalled_goals == []
    end

    test "a Review task with an old heartbeat never stalls its goal", %{
      scope: scope,
      board: board
    } do
      review = column_fixture(board, %{name: "Review"})
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(review, target)
      heartbeating(review, goal, "Waiting", 120)

      [entry] = DeliveryRollup.build(scope).targets

      assert [%Agent{name: "Waiting", stuck: false}] = entry.agents
      assert entry.stalled_agents == []
      assert entry.stalled_details == []
    end

    test "a legacy agent past 60 minutes stalls its goal with no signal, one at 45 does not", %{
      scope: scope,
      doing: doing
    } do
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(doing, target)
      agent_task(doing, %{created_by_agent: "Late", parent_id: goal.id, claimed_at: ago(90)})
      agent_task(doing, %{created_by_agent: "Early", parent_id: goal.id, claimed_at: ago(45)})

      [entry] = DeliveryRollup.build(scope).targets

      assert [%Agent{name: "Late", stuck: true, signal: nil}] = entry.stalled_agents
      assert Enum.map(entry.stalled_details, &agent_names(&1.agents)) == [["Late"]]
    end

    test "a legacy task stuck on a goal stalls it though the same agent heartbeats elsewhere", %{
      scope: scope,
      doing: doing
    } do
      target = delivery_target_fixture(scope.user)
      stuck_goal = goal_on_target(doing, target)
      moving_goal = goal_on_target(doing, target)

      agent_task(doing, %{
        created_by_agent: "Mixed",
        parent_id: stuck_goal.id,
        claimed_at: ago(90)
      })

      heartbeating(doing, moving_goal, "Mixed", 1)

      [entry] = DeliveryRollup.build(scope).targets

      assert [%Agent{name: "Mixed", stuck: true}] = entry.stalled_agents
      assert Enum.map(entry.stalled_goals, & &1.id) == [stuck_goal.id]
    end
  end

  describe "build/2 narrows the agent's signal to the goal it stalls (W3296)" do
    # A claim three hours old that sent its last heartbeat `minutes` ago.
    defp beating(column, goal, name, minutes) do
      column
      |> agent_task(%{created_by_agent: name, parent_id: goal.id, claimed_at: ago(180)})
      |> Ecto.Changeset.change(last_signal_at: %{ago(minutes) | microsecond: {0, 6}})
      |> Repo.update!()
    end

    defp detail_signals(entry),
      do: Map.new(entry.stalled_details, fn d -> {d.goal.id, Enum.map(d.agents, & &1.signal)} end)

    test "a heartbeating agent stuck on the goal is Silent there", %{scope: scope, doing: doing} do
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(doing, target)
      beating(doing, goal, "Quiet one", 40)

      [entry] = DeliveryRollup.build(scope).targets

      assert detail_signals(entry) == %{goal.id => [:silent]}
      assert [%Agent{stuck: true, signal: :silent}] = entry.stalled_agents
    end

    test "a legacy agent stuck on the goal has no signal there", %{scope: scope, doing: doing} do
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(doing, target)
      agent_task(doing, %{created_by_agent: "Late", parent_id: goal.id, claimed_at: ago(90)})

      [entry] = DeliveryRollup.build(scope).targets

      assert detail_signals(entry) == %{goal.id => [nil]}
    end

    test "a legacy task on one goal and a heartbeating one on another read apart", %{
      scope: scope,
      doing: doing
    } do
      target = delivery_target_fixture(scope.user)
      legacy_goal = goal_on_target(doing, target)
      silent_goal = goal_on_target(doing, target)

      agent_task(doing, %{
        created_by_agent: "Mixed",
        parent_id: legacy_goal.id,
        claimed_at: ago(90)
      })

      beating(doing, silent_goal, "Mixed", 40)

      [entry] = DeliveryRollup.build(scope).targets

      # The roster's own signal is Silent, the one live light of the agent.
      assert [%Agent{name: "Mixed", signal: :silent}] = entry.agents

      assert detail_signals(entry) == %{legacy_goal.id => [nil], silent_goal.id => [:silent]}
    end

    test "a legacy agent beside a heartbeating Active task elsewhere is not Silent on its goal",
         %{scope: scope, doing: doing} do
      target = delivery_target_fixture(scope.user)
      legacy_goal = goal_on_target(doing, target)
      moving_goal = goal_on_target(doing, target)

      agent_task(doing, %{
        created_by_agent: "Mixed",
        parent_id: legacy_goal.id,
        claimed_at: ago(90)
      })

      beating(doing, moving_goal, "Mixed", 1)

      [entry] = DeliveryRollup.build(scope).targets

      assert [%Agent{signal: :active}] = entry.agents
      assert detail_signals(entry) == %{legacy_goal.id => [nil]}
    end

    test "two stuck tasks on one goal, one legacy and one heartbeating, read Silent", %{
      scope: scope,
      doing: doing
    } do
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(doing, target)
      agent_task(doing, %{created_by_agent: "Both", parent_id: goal.id, claimed_at: ago(90)})
      beating(doing, goal, "Both", 40)

      [entry] = DeliveryRollup.build(scope).targets

      assert detail_signals(entry) == %{goal.id => [:silent]}
    end

    test "an agent not stuck on the goal keeps the roster's signal", %{
      scope: scope,
      board: board
    } do
      review = column_fixture(board, %{name: "Review"})
      target = delivery_target_fixture(scope.user)
      goal = goal_on_target(review, target)
      long_ago = ago(30 * 24 * 60)

      task =
        agent_task(review, %{
          created_by_agent: "Sleeper",
          parent_id: goal.id,
          claimed_at: long_ago
        })

      task
      |> Ecto.Changeset.change(last_signal_at: %{ago(20 * 24 * 60) | microsecond: {0, 6}})
      |> Repo.update!()
      |> backdate_updated_at(NaiveDateTime.add(NaiveDateTime.utc_now(), -20 * 86_400))

      [entry] = DeliveryRollup.build(scope).targets

      assert [%Agent{name: "Sleeper", dormant: true, stuck: false, signal: :quiet}] =
               entry.stalled_agents

      assert detail_signals(entry) == %{goal.id => [:quiet]}
    end
  end
end
