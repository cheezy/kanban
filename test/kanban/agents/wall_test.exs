defmodule Kanban.Agents.WallTest do
  use ExUnit.Case, async: true

  alias Kanban.Accounts.User
  alias Kanban.AgentActivity.AgentSession
  alias Kanban.AgentActivity.Liveness
  alias Kanban.Agents
  alias Kanban.Agents.Agent
  alias Kanban.Agents.BetweenTasks
  alias Kanban.Agents.Wall

  @now ~U[2026-06-01 12:00:00Z]

  defp ago(seconds), do: DateTime.add(@now, -seconds, :second)

  # A current_tasks entry with the keys Claims and Roster give it.
  defp entry(id, attrs \\ %{}) do
    Map.merge(
      %{
        id: id,
        identifier: "W#{id}",
        title: "Task #{id}",
        column: :doing,
        parent_id: nil,
        claimed_at: ago(9000),
        via: nil,
        stuck: false,
        signal: :active,
        last_signal_at: ago(10),
        step: nil,
        step_started_at: nil,
        live_reporting: true,
        waiting_since: nil,
        last_hook_outcome: nil,
        failed: false,
        user_wait: nil
      },
      attrs
    )
  end

  # An entry whose agent has waited for its user for `seconds`.
  defp waits(id, seconds, attrs \\ %{}) do
    wait = %{kind: :permission, started_at: ago(seconds)}
    in_step(id, 5, Map.merge(%{signal: :waiting_for_you, user_wait: wait}, attrs))
  end

  # An entry `seconds` into its current step.
  defp in_step(id, seconds, attrs \\ %{}),
    do: entry(id, Map.merge(%{step: "implementation", step_started_at: ago(seconds)}, attrs))

  defp agent(name, entries, attrs \\ %{}) do
    struct!(
      Agent,
      Map.merge(
        %{
          name: name,
          owner: %{id: 1, name: "Ada", email: "ada@example.com"},
          owner_key: "1",
          status: :working,
          current_tasks: entries
        },
        attrs
      )
    )
  end

  defp ids(agents, claims \\ %{}),
    do: agents |> Wall.tiles(claims) |> Enum.map(& &1.task_id)

  describe "tiles/2 one tile per claimed task" do
    test "an agent holding two tasks gets two tiles with the same name and owner" do
      tiles = Wall.tiles([agent("Opus", [in_step(1, 100), in_step(2, 200)])])

      assert [%{task_id: 2}, %{task_id: 1}] = tiles
      assert tiles |> Enum.map(& &1.name) |> Enum.uniq() == ["Opus"]
      assert tiles |> Enum.map(& &1.owner_key) |> Enum.uniq() == ["1"]
      assert tiles |> Enum.map(& &1.owner_name) |> Enum.uniq() == ["Ada"]
    end

    test "an agent holding a Doing and a Review task gets one tile for each, the Review one first" do
      doing = in_step(1, 100)
      review = entry(2, %{column: :review, waiting_since: ago(50), signal: nil})

      assert [%{column: :review}, %{column: :doing}] =
               Wall.tiles([agent("Opus", [doing, review])])
    end

    test "each tile's id is its task's id" do
      assert [%{id: 7, task_id: 7}] = Wall.tiles([agent("Opus", [in_step(7, 5)])])
    end

    test "tiles of several agents are flattened into one list" do
      agents = [agent("A", [in_step(1, 10)]), agent("B", [in_step(2, 20), in_step(3, 30)])]

      assert agents |> ids() |> Enum.sort() == [1, 2, 3]
    end

    test "an empty roster gives no tiles" do
      assert Wall.tiles([]) == []
    end

    test "an idle agent holds no task, has no session and gets no tile" do
      assert Wall.tiles([agent("Idle", [], %{status: :idle})]) == []
    end
  end

  describe "tiles/2 sessions between tasks" do
    defp session(seconds, activity \\ nil),
      do: %{activity: activity, last_signal_at: ago(seconds)}

    defp between(name, sessions, entries \\ [], attrs \\ %{}),
      do: agent(name, entries, Map.put(attrs, :between_tasks, sessions))

    test "wall_tiles/1 gives one item per session between tasks" do
      items =
        Agents.wall_tiles([between("Codex", [session(5, "after_goal"), session(60)])])

      # The whole item: no session key, token, board or task id.
      assert items == [
               %{
                 kind: :session,
                 group: :working,
                 need: nil,
                 id: {"Codex", "1", 0},
                 name: "Codex",
                 owner_key: "1",
                 owner_name: "Ada",
                 activity: "after_goal",
                 last_signal_at: ago(5)
               },
               %{
                 kind: :session,
                 group: :working,
                 need: nil,
                 id: {"Codex", "1", 1},
                 name: "Codex",
                 owner_key: "1",
                 owner_name: "Ada",
                 activity: nil,
                 last_signal_at: ago(60)
               }
             ]
    end

    test "wall_tiles/1 places sessions last, after Active and Quiet" do
      agents = [
        between("Older", [session(300)]),
        between("Newer", [session(3)]),
        agent("Waiting", [entry(1, %{column: :review, waiting_since: ago(9000), signal: nil})]),
        agent("Quiet", [in_step(2, 1, %{signal: :quiet})]),
        agent("Active", [in_step(3, 2)]),
        agent("Silent", [in_step(4, 1, %{signal: :silent})]),
        agent("Failed", [in_step(5, 1, %{failed: true})])
      ]

      assert agents |> Agents.wall_tiles() |> Enum.map(& &1.name) ==
               ~w(Failed Silent Waiting Active Quiet Newer Older)
    end

    test "wall_tiles/1 without sessions gives the tiles it gave before" do
      busy = agent("Busy", [in_step(1, 100), in_step(2, 200, %{signal: :silent})])
      waiting = agent("Waiting", [entry(3, %{column: :review, waiting_since: ago(9)})])
      tiles = Agents.wall_tiles([waiting, busy])

      assert Enum.map(tiles, &{&1.kind, &1.id}) == [task: 2, task: 3, task: 1]
      # A session of another agent adds its item and changes no tile.
      assert [waiting, busy, between("Codex", [session(5)])]
             |> Agents.wall_tiles()
             |> Enum.filter(&(&1.kind == :task)) == tiles
    end

    test "two sessions of one agent have different keys" do
      # The same activity and the same moment: only the place tells them apart.
      twins = between("Codex", [session(5), session(5)])
      namesake = between("Codex", [session(5)], [], %{owner_key: "2"})
      ids = [twins, namesake] |> Agents.wall_tiles() |> Enum.map(& &1.id)

      assert ids == [{"Codex", "1", 0}, {"Codex", "1", 1}, {"Codex", "2", 0}]
    end

    test "an agent that holds a task and has another session between tasks gets both" do
      agents = [between("Opus", [session(5)], [in_step(1, 100)])]

      assert [%{kind: :task, id: 1, name: "Opus"}, %{kind: :session, name: "Opus"}] =
               Wall.tiles(agents)
    end

    test "a session of an agent with no owner has no owner name" do
      assert [%{owner_name: nil}] =
               Wall.tiles([between("Opus", [session(5)], [], %{owner: nil})])
    end

    # Edge case: a subagent's session is its parent's, as the roster rolls it up.
    test "a subagent's session rolls up to its parent" do
      session = %AgentSession{
        agent_name: "Opus (stride:task-runner)",
        activity: "after_review",
        last_signal_at: ago(5),
        session_key: String.duplicate("a", 64),
        owner_id: 1,
        owner: %User{id: 1, name: "Ada", email: "ada@example.com"}
      }

      agents = BetweenTasks.merge([agent("Opus", [in_step(1, 100)])], [session])

      assert [%{kind: :task, name: "Opus"}, %{kind: :session, name: "Opus"} = item] =
               Wall.tiles(agents)

      refute inspect(item) =~ "task-runner"
      refute inspect(item) =~ session.session_key
    end
  end

  describe "tiles/2 fields" do
    test "a tile carries every field the wall component reads" do
      outcome = %{hook: "after_doing", attempt: 1, state: "failed", failed_command: "mix test"}

      held =
        in_step(5, 90, %{
          via: "stride:task-runner",
          parent_id: 99,
          last_hook_outcome: outcome,
          failed: true,
          signal: :failed
        })

      assert [tile] = Wall.tiles([agent("Opus", [held])])

      assert %{
               id: 5,
               task_id: 5,
               name: "Opus",
               owner_key: "1",
               owner_name: "Ada",
               via: "stride:task-runner",
               identifier: "W5",
               title: "Task 5",
               column: :doing,
               parent_id: 99,
               step: "implementation",
               last_hook_outcome: ^outcome,
               failed: true,
               signal: :failed
             } = tile

      assert tile.step_started_at == ago(90)
      assert tile.claimed_at == ago(9000)
      assert tile.last_signal_at == ago(10)
      assert tile.live_reporting
      assert length(tile.steps) == 8
    end

    test "the owner name is nil for an agent with no owner" do
      assert [%{owner_name: nil}] =
               Wall.tiles([agent("Opus", [in_step(1, 5)], %{owner: nil})])
    end

    test "an owner with no name goes by their email, on a tile and on a session" do
      for name <- [nil, ""] do
        owner = %{owner: %{id: 1, name: name, email: "ada@example.com"}}
        agents = [between("Opus", [session(5)], [in_step(1, 5)], owner)]

        assert ["ada@example.com", "ada@example.com"] =
                 agents |> Wall.tiles() |> Enum.map(& &1.owner_name)
      end
    end

    test "via stays on the tile of the task the subagent claimed, not on a sibling's" do
      tiles =
        Wall.tiles([agent("Opus", [in_step(1, 200, %{via: "runner"}), in_step(2, 100)])])

      assert Map.new(tiles, &{&1.task_id, &1.via}) == %{1 => "runner", 2 => nil}
    end

    test "a task with no activity event has no step and no start of one" do
      assert [tile] = Wall.tiles([agent("Opus", [entry(1)])])

      assert tile.step == nil
      assert tile.step_started_at == nil
    end

    test "an entry from an older roster with only the base keys still makes a tile" do
      bare = %{
        id: 3,
        identifier: "W3",
        title: "Bare",
        column: :doing,
        parent_id: nil,
        claimed_at: nil
      }

      assert [tile] = Wall.tiles([agent("Opus", [bare])])

      assert %{via: nil, signal: nil, stuck: false, failed: false, live_reporting: false} = tile
      assert tile.last_hook_outcome == nil
    end
  end

  describe "tiles/2 while an agent waits for its user" do
    test "a waiting task is first under Needs you with its reason and time" do
      held = [
        in_step(1, 99_999, %{failed: true, signal: :failed}),
        in_step(2, 99_999, %{signal: :silent}),
        entry(3, %{column: :review, waiting_since: ago(99_999), signal: nil}),
        waits(4, 5),
        in_step(5, 99_999)
      ]

      assert [first | others] = tiles = Wall.tiles([agent("Opus", held)])

      assert %{task_id: 4, group: :needs_you, need: :answer, signal: :waiting_for_you} = first
      assert first.user_wait == %{kind: :permission, started_at: ago(5)}
      assert Enum.map(others, & &1.task_id) == [1, 2, 3, 5]
      assert Enum.map(others, & &1.user_wait) == [nil, nil, nil, nil]
      assert Enum.count(tiles, &(&1.group == :needs_you)) == 4
    end

    test "the agent waiting longest comes first" do
      agents = [
        agent("Newest", [waits(1, 10, %{step_started_at: ago(9_000)})]),
        agent("Longest", [waits(2, 600)]),
        agent("Middle", [waits(3, 60)])
      ]

      # By the wait's start, whatever the step, the name or the order read.
      assert ids(agents) == [2, 3, 1]
      assert agents |> Enum.reverse() |> ids() == [2, 3, 1]
    end

    test "waits of one second keep one order, by agent name" do
      agents = [agent("Zed", [waits(1, 60)]), agent("Abe", [waits(2, 60)])]

      assert ids(agents) == [2, 1]
      assert agents |> Enum.reverse() |> ids() == [2, 1]
    end

    # Edge case: one agent with a waiting task and a working one.
    test "an agent with two tasks moves only the waiting one" do
      assert [waiting, working] =
               Wall.tiles([agent("Opus", [in_step(1, 500), waits(2, 5)])])

      assert {waiting.task_id, waiting.group, waiting.need} == {2, :needs_you, :answer}
      assert {working.task_id, working.group, working.need} == {1, :working, nil}
      assert working.user_wait == nil
    end

    # Edge case: a failed hook and a wait on one task.
    test "a task that failed a hook and waits needs an answer, not a look at the failure" do
      both = waits(1, 5, %{failed: true})
      failed = in_step(2, 9_000, %{failed: true, signal: :failed})

      assert [%{task_id: 1, need: :answer, failed: true}, %{task_id: 2, need: :failure}] =
               Wall.tiles([agent("Opus", [failed, both])])
    end

    test "a wait with no start time comes after the others that wait" do
      unknown = waits(1, 5, %{user_wait: %{kind: :question, started_at: nil}})
      failed = in_step(3, 9_000, %{failed: true, signal: :failed})

      assert ids([agent("Opus", [unknown, waits(2, 5), failed])]) == [2, 1, 3]
    end
  end

  describe "tiles/2 sort order" do
    test "Failed, then Silent, then Review, then Active and Quiet, then any other" do
      held = [
        entry(1, %{column: :review, waiting_since: ago(10), signal: nil}),
        in_step(2, 10, %{signal: :active}),
        in_step(3, 10, %{signal: :silent}),
        in_step(4, 10, %{failed: true, signal: :failed}),
        in_step(5, 10, %{signal: :quiet}),
        entry(6, %{column: :other, signal: nil})
      ]

      assert ids([agent("Opus", held)]) == [4, 3, 1, 2, 5, 6]
    end

    test "a Failed Review task is ahead of a Silent Doing task" do
      held = [
        in_step(1, 99_999, %{signal: :silent}),
        entry(2, %{column: :review, failed: true, waiting_since: ago(5), signal: nil})
      ]

      assert ids([agent("Opus", held)]) == [2, 1]
    end

    test "a task whose signal is failed is Failed even without the failed flag" do
      held = [in_step(1, 500, %{signal: :silent}), in_step(2, 5, %{signal: :failed})]

      assert ids([agent("Opus", held)]) == [2, 1]
    end

    test "Active and Quiet tiles interleave by time in step, longest first" do
      held = [
        in_step(1, 100, %{signal: :active}),
        in_step(2, 900, %{signal: :quiet}),
        in_step(3, 500, %{signal: :active}),
        in_step(4, 700, %{signal: :quiet})
      ]

      assert ids([agent("Opus", held)]) == [2, 4, 3, 1]
    end

    test "Failed tiles and Silent tiles each sort by time in step, longest first" do
      held = [
        in_step(1, 100, %{failed: true, signal: :failed}),
        in_step(2, 300, %{failed: true, signal: :failed}),
        in_step(3, 50, %{signal: :silent}),
        in_step(4, 80, %{signal: :silent})
      ]

      assert ids([agent("Opus", held)]) == [2, 1, 4, 3]
    end

    test "time in step is taken across agents, not within one agent" do
      agents = [agent("A", [in_step(1, 100)]), agent("B", [in_step(2, 900)])]

      assert ids(agents) == [2, 1]
    end

    test "a tile with no step falls back to its claim time" do
      held = [
        in_step(1, 600),
        entry(2, %{claimed_at: ago(1200)}),
        entry(3, %{claimed_at: ago(300)})
      ]

      assert ids([agent("Opus", held)]) == [2, 1, 3]
    end

    test "a tile with neither a step nor a claim time comes last in its group" do
      held = [entry(1, %{claimed_at: nil}), in_step(2, 5), entry(3, %{claimed_at: ago(60)})]

      assert ids([agent("Opus", held)]) == [3, 2, 1]
    end

    test "Review tiles sort by the time they have waited, longest first" do
      held = [
        entry(1, %{column: :review, waiting_since: ago(100), signal: nil}),
        entry(2, %{column: :review, waiting_since: ago(900), signal: nil}),
        entry(3, %{column: :review, waiting_since: nil, claimed_at: ago(500), signal: nil})
      ]

      assert ids([agent("Opus", held)]) == [2, 3, 1]
    end
  end

  describe "tiles/2 legacy agents with no heartbeat (section 10.2)" do
    test "a stuck legacy task is ordered with the Silent tiles, ahead of Active" do
      held = [
        in_step(1, 9000, %{signal: :active}),
        in_step(2, 100, %{signal: nil, stuck: true}),
        in_step(3, 50, %{signal: :silent})
      ]

      assert ids([agent("Opus", held)]) == [2, 3, 1]
    end

    test "a stuck legacy task and a Silent task are one group, ordered by time in step" do
      held = [
        in_step(1, 100, %{signal: nil, stuck: true}),
        in_step(2, 400, %{signal: :silent}),
        in_step(3, 200, %{signal: nil, stuck: true})
      ]

      assert ids([agent("Opus", held)]) == [2, 3, 1]
    end

    test "a fresh legacy task is not stuck because a sibling is: it stays with Active" do
      held = [
        in_step(1, 100, %{signal: nil, stuck: false}),
        in_step(2, 5000, %{signal: nil, stuck: true}),
        in_step(3, 300, %{signal: :active})
      ]

      assert ids([agent("Opus", held)]) == [2, 3, 1]
    end

    test "a legacy task with no signal and not stuck sorts with Active and Quiet" do
      held = [in_step(1, 100, %{signal: nil}), in_step(2, 200, %{signal: :quiet})]

      assert ids([agent("Opus", held)]) == [2, 1]
    end

    test "a Review task is ahead of a working legacy task" do
      held = [
        in_step(2, 99_999, %{signal: nil}),
        entry(1, %{column: :review, waiting_since: ago(1), signal: nil})
      ]

      assert ids([agent("Opus", held)]) == [1, 2]
    end
  end

  describe "the groups Needs you and Working" do
    defp waiting(id, seconds, attrs \\ %{}) do
      base = %{column: :review, waiting_since: ago(seconds), signal: nil, awaiting_review: true}
      entry(id, Map.merge(base, attrs))
    end

    defp grouped(agents) do
      for tile <- Wall.tiles(agents), do: {tile.group, tile.need, tile.id}
    end

    # The entry of a task in Doing whose last signal came `seconds` ago, with the light
    # the page works out for it, `later` seconds after `@now`.
    defp signalled(id, seconds, thresholds, later \\ 0, attrs \\ %{}) do
      task = %{
        column: %{name: "Doing"},
        claimed_at: ago(90_000),
        last_signal_at: ago(seconds)
      }

      signal = Liveness.signal_state(task, thresholds, DateTime.add(@now, later))
      in_step(id, 100, Map.put(attrs, :signal, signal))
    end

    # D537: a tile that differs is sent again, so one must not hold how long ago a thing
    # started.
    test "wall: an agent whose data did not change gives an equal tile a second later" do
      thresholds = Agents.signal_thresholds()
      tiles = fn later -> Wall.tiles([agent("Opus", [signalled(1, 10, thresholds, later)])]) end

      assert [%{step: "implementation", signal: :active}] = tiles.(0)
      assert tiles.(1) == tiles.(0)
      # Its light is what time changes, and then the tile does differ.
      assert [%{signal: :silent}] = tiles.(thresholds.silent_minutes * 60)
    end

    # Edge case: an agent has no running step.
    test "wall: a tile with no running step is equal a second later" do
      thresholds = Agents.signal_thresholds()
      idle = %{step: nil, step_started_at: nil}

      tiles = fn later ->
        Wall.tiles([agent("Opus", [signalled(1, 10, thresholds, later, idle)])])
      end

      assert [%{step: nil, step_started_at: nil}] = tiles.(0)
      assert tiles.(1) == tiles.(0)
    end

    test "Wall groups failed, silent, stuck and review tasks under Needs you in that order" do
      held = [
        in_step(1, 900, %{signal: :active}),
        waiting(2, 50),
        waiting(3, 500),
        in_step(4, 20, %{signal: nil, stuck: true}),
        in_step(5, 30, %{signal: :silent}),
        in_step(6, 10, %{failed: true, signal: :failed})
      ]

      assert grouped([agent("Opus", held)]) == [
               {:needs_you, :failure, 6},
               {:needs_you, :silence, 5},
               {:needs_you, :silence, 4},
               {:needs_you, :review, 3},
               {:needs_you, :review, 2},
               {:working, nil, 1}
             ]
    end

    test "A task joins Needs you at the Silent limit and not before" do
      thresholds = Agents.signal_thresholds()
      limit = thresholds.silent_minutes * 60

      assert grouped([agent("Opus", [signalled(1, limit, thresholds)])]) == [{:working, nil, 1}]

      assert grouped([agent("Opus", [signalled(1, limit + 1, thresholds)])]) ==
               [{:needs_you, :silence, 1}]
    end

    test "An agent with a failed task and a working task has one tile in each group" do
      held = [in_step(1, 100), in_step(2, 5, %{failed: true})]

      assert grouped([agent("Opus", held)]) == [{:needs_you, :failure, 2}, {:working, nil, 1}]
    end

    test "A quiet task and a session between tasks are under Working" do
      agents = [between("Opus", [session(5)], [in_step(1, 100, %{signal: :quiet})])]

      assert grouped(agents) == [{:working, nil, 1}, {:working, nil, {"Opus", "1", 0}}]
    end

    # Edge case: a failed hook on a task in Review.
    test "A task waiting for review whose last hook failed has one tile, among the failures" do
      held = [in_step(1, 5, %{signal: :silent}), waiting(2, 50, %{failed: true}), waiting(3, 99)]

      assert grouped([agent("Opus", held)]) == [
               {:needs_you, :failure, 2},
               {:needs_you, :silence, 1},
               {:needs_you, :review, 3}
             ]
    end

    # Its reviewer asked for changes and its agent has not moved it back yet.
    test "a task in Review that waits for no decision is under Working, after the sessions" do
      agents = [between("Opus", [session(5)], [waiting(1, 50, %{awaiting_review: false})])]

      assert [{:working, nil, {"Opus", "1", 0}}, {:working, nil, 1}] = grouped(agents)
      assert Agents.needs_you_count(agents) == 0
    end

    # Edge case: two tasks waiting since the same second.
    test "Two tasks waiting since the same second keep one order, by agent name and then id" do
      moment = DateTime.add(@now, -50)

      same = fn id, microseconds ->
        waiting(id, 0, %{waiting_since: DateTime.add(moment, microseconds, :microsecond)})
      end

      agents = [
        agent("Zed", [same.(1, 900_000)]),
        agent("Abe", [same.(3, 100_000), same.(2, 500_000)])
      ]

      expected = [2, 3, 1]

      # Whatever order they are read in.
      for read <- [agents, Enum.reverse(agents)], do: assert(ids(read) == expected)
    end

    # A task without a claim is held by its creator and by its completer.
    test "a task two agents hold has one tile and counts once" do
      agents = [agent("Zed", [waiting(1, 50)]), agent("Abe", [waiting(1, 50)])]

      assert [%{id: 1, name: "Abe"}] = Wall.tiles(agents)
      assert Agents.needs_you_count(agents) == 1
    end

    test "needs_you_count/1 is the number of tiles under Needs you" do
      agents = [
        between("Opus", [session(5)], [in_step(1, 1), in_step(2, 1, %{failed: true})]),
        agent("Codex", [waiting(3, 9), in_step(4, 1, %{stuck: true}), in_step(5, 1)])
      ]

      in_group = agents |> grouped() |> Enum.count(&match?({:needs_you, _, _}, &1))
      assert in_group == 3
      assert Agents.needs_you_count(agents) == in_group
      assert Agents.needs_you_count([]) == 0
    end
  end

  describe "tiles/4 failed goals" do
    # A goal of `Kanban.Agents.FailedGoals` whose last attempt was `seconds` ago.
    defp goal(id, seconds, attrs \\ %{}) do
      Map.merge(
        %{
          id: id,
          identifier: "G#{id}",
          title: "Goal #{id}",
          board_id: 3,
          attempts: 2,
          last_attempt_at: seconds && ago(seconds),
          failed_command: nil,
          agent: "Opus",
          owner_name: "Ada",
          person: nil
        },
        attrs
      )
    end

    defp with_goals(agents, goals), do: Agents.wall_tiles(agents, %{}, %{}, goals)

    test "a goal with a failed after-goal attempt is under Needs you" do
      goals = [goal(9, 60, %{failed_command: "git push"})]

      assert [tile, %{kind: :task, group: :working}] =
               with_goals([agent("Opus", [in_step(1, 5)])], goals)

      assert tile == %{
               kind: :goal,
               group: :needs_you,
               need: :failure,
               id: 9,
               name: nil,
               owner_key: nil,
               identifier: "G9",
               title: "Goal 9",
               board_id: 3,
               attempts: 2,
               last_attempt_at: ago(60),
               agent: "Opus",
               owner_name: "Ada",
               person: nil,
               last_hook_outcome: %{
                 hook: "after_goal",
                 state: "failed",
                 attempt: 2,
                 failed_command: "git push"
               }
             }
    end

    test "failed goals and failed hooks are ordered oldest first" do
      agents = [
        agent("Abe", [in_step(1, 300, %{failed: true}), in_step(2, 100, %{failed: true})]),
        agent("Zed", [in_step(3, 9000, %{stuck: true}), waiting(4, 9000)])
      ]

      goals = [goal(10, 50), goal(11, nil), goal(12, 200), goal(13, 400)]

      # A goal whose attempt holds no time goes after the other failures.
      expected = [13, 1, 12, 2, 10, 11, 3, 4]
      assert agents |> with_goals(goals) |> Enum.map(& &1.id) == expected

      assert agents |> Enum.reverse() |> with_goals(Enum.reverse(goals)) |> Enum.map(& &1.id) ==
               expected
    end

    test "Needs you counts each failed goal, with no agent too" do
      agents = [agent("Opus", [in_step(1, 1, %{failed: true}), in_step(2, 1)])]
      goals = [goal(9, 1), goal(10, 1)]

      assert Agents.needs_you_count(agents, goals) == 3
      assert Agents.needs_you_count([], goals) == 2
      assert [%{kind: :goal}, %{kind: :goal}] = with_goals([], goals)
    end
  end

  describe "tiles/2 ties" do
    test "equal time in step breaks by agent name" do
      agents = [agent("Zed", [in_step(1, 100)]), agent("Abe", [in_step(2, 100)])]

      assert ids(agents) == [2, 1]
    end

    test "equal time and name break by owner key" do
      agents = [
        agent("Opus", [in_step(1, 100)], %{owner_key: "20"}),
        agent("Opus", [in_step(2, 100)], %{owner_key: "10"})
      ]

      assert ids(agents) == [2, 1]
    end

    test "equal time, name and owner key break by task id" do
      assert ids([agent("Opus", [in_step(9, 100), in_step(4, 100), in_step(6, 100)])]) ==
               [4, 6, 9]
    end

    test "the order is the same for every input order" do
      held = [in_step(1, 100), in_step(2, 100), in_step(3, 100), in_step(4, 100)]
      agents = [agent("Opus", held), agent("Abe", [in_step(5, 100)])]

      expected = ids(agents)

      shuffled = [agent("Abe", [in_step(5, 100)]), agent("Opus", Enum.reverse(held))]

      assert ids(Enum.reverse(agents)) == expected
      assert ids(shuffled) == expected
    end

    test "equal time in step in different groups does not tie" do
      held = [in_step(1, 100, %{signal: :active}), in_step(2, 100, %{signal: :silent})]

      assert ids([agent("Opus", held)]) == [2, 1]
    end
  end

  describe "order_agents/1" do
    defp names(agents), do: agents |> Wall.order_agents() |> Enum.map(& &1.name)

    defp in_session(name, seconds),
      do:
        agent(name, [], %{
          status: :idle,
          between_tasks: [%{activity: nil, last_signal_at: ago(seconds)}]
        })

    defp idle(name, last_active_at),
      do: agent(name, [], %{status: :idle, last_active_at: last_active_at})

    defp in_review(id, seconds, attrs \\ %{}),
      do:
        entry(id, Map.merge(%{column: :review, waiting_since: ago(seconds), signal: nil}, attrs))

    # One agent for each place in the order, named against it.
    defp one_of_each do
      [
        agent("I waits", [waits(1, 10)]),
        agent("H failed", [in_step(2, 10, %{failed: true, signal: :failed})]),
        agent("G silent", [in_step(3, 10, %{signal: :silent})]),
        agent("F review", [in_review(4, 10)]),
        agent("E working", [in_step(5, 10)]),
        in_session("D between", 10),
        agent("C decided", [in_review(6, 10, %{awaiting_review: false})]),
        idle("B idle", ~N[2026-06-01 11:59:59]),
        idle("A never", nil)
      ]
    end

    test "what needs a person comes first, then what runs, then idle agents" do
      expected = Enum.map(one_of_each(), & &1.name)

      assert names(one_of_each()) == expected
      assert one_of_each() |> Enum.reverse() |> names() == expected
    end

    test "agents come in the order their first tiles have on the wall" do
      agents =
        [agent("Mixed", [in_step(7, 900), in_review(8, 900)]) | one_of_each()] |> Enum.reverse()

      on_the_wall = agents |> Wall.tiles() |> Enum.map(& &1.name) |> Enum.uniq()

      assert agents |> names() |> Enum.take(length(on_the_wall)) == on_the_wall
    end

    test "an agent in two groups takes the most urgent one and that item's time" do
      both = agent("Both", [in_review(1, 9000), in_step(2, 10, %{signal: :silent})])
      silent = agent("Silent longer", [in_step(3, 20, %{signal: :silent})])
      review = agent("Review", [in_review(4, 9999)])

      assert names([review, both, silent]) == ["Silent longer", "Both", "Review"]
    end

    test "in one group the longest comes first, and the newest signal between tasks" do
      assert names([
               agent("Shorter", [in_step(1, 10)]),
               agent("No time", [entry(2, %{claimed_at: nil})]),
               agent("Longer", [in_step(3, 20), in_step(4, 5)]),
               in_session("Older signal", 20),
               in_session("Newer signal", 10)
             ]) == ["Longer", "Shorter", "No time", "Newer signal", "Older signal"]
    end

    test "idle agents come by newest activity, and one with no last activity is last" do
      assert names([
               idle("A never", nil),
               idle("B older", ~N[2026-06-01 09:00:00]),
               idle("C newer", ~N[2026-06-01 11:00:00])
             ]) == ["C newer", "B older", "A never"]
    end

    test "idle agents last active in one second come by name, here and on the page" do
      agents = [
        idle("Zed", ~N[2026-06-01 11:59:50.900000]),
        idle("Amy", ~N[2026-06-01 11:59:50.000000])
      ]

      assert names(agents) == ["Amy", "Zed"]

      # Whichever part of a second `now` is in.
      assert agents |> Agents.live_order(~U[2026-06-01 12:00:00Z]) |> Enum.map(& &1.name) ==
               ["Amy", "Zed"]

      assert agents |> Agents.live_order(~U[2026-06-01 12:00:00.500000Z]) |> Enum.map(& &1.name) ==
               ["Amy", "Zed"]
    end

    test "two agents of one rank and one time break by name, then owner key" do
      agents = [
        agent("Zed", [in_step(1, 100)]),
        agent("Abe", [in_step(2, 100)], %{owner_key: "20"}),
        agent("Abe", [in_step(3, 100)], %{owner_key: "10"})
      ]

      expected = [{"Abe", "10"}, {"Abe", "20"}, {"Zed", "1"}]

      assert agents |> Wall.order_agents() |> Enum.map(&{&1.name, &1.owner_key}) == expected

      assert agents
             |> Enum.reverse()
             |> Wall.order_agents()
             |> Enum.map(&{&1.name, &1.owner_key}) == expected
    end

    test "no agents give an empty list" do
      assert Wall.order_agents([]) == []
    end
  end

  describe "tiles/2 eight-step strip" do
    @claim_at ~U[2026-06-01 11:00:00Z]

    defp event(step, state, seconds_ago) do
      %{step: step, state: state, occurred_at: ago(seconds_ago), attempt: 1, id: seconds_ago}
    end

    @held_task %{
      status: :in_progress,
      column: %{name: "Doing"},
      needs_review: false,
      review_requested_at: nil,
      reviewed_at: nil,
      completed_at: nil,
      returned_to_doing_at: nil,
      workflow_steps: []
    }

    defp claim(events, attrs \\ %{}),
      do: Map.merge(%{claim_at: @claim_at, events: events, task: @held_task}, attrs)

    test "a task in Review is submitted, whether or not an event said so" do
      in_review =
        Map.merge(@held_task, %{column: %{name: "Review"}, review_requested_at: ago(10)})

      reviewing = [event("reviewer", "started", 600)]

      statuses =
        %{1 => claim(reviewing, %{task: in_review})} |> strip() |> Map.new()

      assert %{"review" => :done, "complete" => :done} = statuses
    end

    defp strip(claims, id \\ 1) do
      [tile] = Wall.tiles([agent("Opus", [in_step(id, 5)])], claims)
      Enum.map(tile.steps, &{&1.name, &1.status})
    end

    @names ~w(claim before_doing explore plan implement review after_doing complete)

    test "a strip has the eight segments in order" do
      assert claims_strip = strip(%{1 => claim([])})
      assert Enum.map(claims_strip, &elem(&1, 0)) == @names
    end

    test "explorer, planner, implementation and reviewer are the explore, plan, implement and review segments" do
      events = [
        event("explorer", "finished", 3000),
        event("planner", "finished", 2000),
        event("implementation", "finished", 1500),
        event("reviewer", "started", 600)
      ]

      statuses = %{1 => claim(events)} |> strip() |> Map.new()

      assert %{"explore" => :done, "plan" => :done, "implement" => :done, "review" => :current} =
               statuses
    end

    test "a failed hook and a skipped step show on their segments" do
      events = [
        event("before_doing", "finished", 3000),
        event("explorer", "skipped", 2900),
        event("after_doing", "failed", 100)
      ]

      statuses = %{1 => claim(events)} |> strip() |> Map.new()

      assert %{"before_doing" => :done, "explore" => :skipped, "after_doing" => :failed} =
               statuses
    end

    test "the review gate, before_review and after_review are not segments" do
      events = [event("before_review", "finished", 100), event("review_gate", "started", 50)]

      claim = claim(events, %{task: %{@held_task | needs_review: true}})
      assert %{1 => claim} |> strip() |> Enum.map(&elem(&1, 0)) == @names
    end

    test "the claim segment is done once the claim is made, and the rest are pending" do
      statuses = %{1 => claim([])} |> strip() |> Map.new()

      assert statuses["claim"] == :done
      assert statuses |> Map.delete("claim") |> Map.values() |> Enum.uniq() == [:pending]
    end

    test "every segment is pending when the claim is not in the claims map (Pull the Rug)" do
      for claims <- [%{}, %{99 => claim([])}] do
        assert [tile] = Wall.tiles([agent("Opus", [in_step(1, 5)])], claims)
        assert Enum.map(tile.steps, & &1.name) == @names
        assert tile.steps |> Enum.map(& &1.status) |> Enum.uniq() == [:pending]
      end
    end

    test "the tile is still present when the claims map is left out" do
      assert [%{task_id: 1, steps: steps}] = Wall.tiles([agent("Opus", [in_step(1, 5)])])
      assert length(steps) == 8
    end

    test "a claim with no claim time gives an all-pending strip and does not crash" do
      assert [_ | _] = statuses = strip(%{1 => claim([], %{claim_at: nil})})
      assert statuses |> Enum.map(&elem(&1, 1)) |> Enum.uniq() == [:pending]
    end

    test "each tile reads the claim of its own task" do
      held = [in_step(1, 10), in_step(2, 20)]
      claims = %{1 => claim([event("explorer", "finished", 100)]), 2 => claim([])}

      tiles = Wall.tiles([agent("Opus", held)], claims)
      by_id = Map.new(tiles, &{&1.task_id, Map.new(&1.steps, fn s -> {s.name, s.status} end)})

      assert by_id[1]["explore"] == :done
      assert by_id[2]["explore"] == :pending
    end
  end

  describe "tiles/3 the goal and target" do
    @launch %{
      goal: %{id: 40, identifier: "G40", title: "Attachments"},
      target: %{id: 9, name: "Q4 Launch"}
    }

    defp named(agents, goal_targets) do
      agents |> Wall.tiles(%{}, goal_targets) |> Map.new(&{&1.id, &1.goal_target})
    end

    test "a tile carries the goal and target of its own task's goal" do
      held = [in_step(1, 10, %{parent_id: 40}), in_step(2, 20, %{parent_id: 41}), in_step(3, 30)]

      assert named([agent("Opus", held)], %{40 => @launch}) == %{1 => @launch, 2 => nil, 3 => nil}
    end

    test "a goal that left the map is not named and its task keeps its tile (Pull the Rug)" do
      agents = [agent("Opus", [in_step(1, 10, %{parent_id: 40})])]

      assert named(agents, %{40 => @launch}) == %{1 => @launch}
      assert named(agents, %{}) == %{1 => nil}
      assert [%{task_id: 1, goal_target: nil}] = Wall.tiles(agents)
    end

    test "a session between tasks holds no goal or target" do
      assert [item] =
               Wall.tiles([between("Codex", [session(5)])], %{}, %{40 => @launch})

      refute Map.has_key?(item, :goal_target)
    end
  end

  describe "Kanban.Agents.wall_tiles/3" do
    test "delegates to Wall.tiles/3, with claims and goal targets optional" do
      agents = [agent("Opus", [in_step(1, 100, %{parent_id: 40}), in_step(2, 200)])]
      named = Agents.wall_tiles(agents, %{}, %{40 => @launch})

      assert Agents.wall_tiles(agents) == Wall.tiles(agents)
      assert Agents.wall_tiles(agents, %{}) == Wall.tiles(agents, %{})
      assert named == Wall.tiles(agents, %{}, %{40 => @launch})
      assert Enum.map(named, & &1.goal_target) == [nil, @launch]
    end
  end
end
