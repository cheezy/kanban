defmodule KanbanWeb.API.Me.AgentJSONTest do
  @moduledoc """
  Unit tests for `KanbanWeb.API.Me.AgentJSON.agent/1`'s `current_tasks` and
  `via` keys (W3173), its `between_tasks` key (W3258), the state in front of
  `current_task`'s title (W3413), `idle_until` with `idle_hours` (W3365), and the
  live fields: `signal`, `live_reporting`, `signal_minutes` and each current task's
  step, signal, failed hook and wait (W3440).
  """
  # Not async: a test changes the `Kanban.Agents` application config.
  use ExUnit.Case, async: false

  alias Kanban.Agents
  alias Kanban.Agents.Agent
  alias KanbanWeb.API.Me.AgentJSON

  @held_keys [
    :board_id,
    :claimed_at,
    :column,
    :failed_hook,
    :id,
    :identifier,
    :last_signal_at,
    :signal,
    :step,
    :step_started_at,
    :title,
    :via,
    :waiting
  ]

  defp live_agent do
    held = %{
      id: 1,
      identifier: "W1",
      title: "Build it",
      column: :doing,
      claimed_at: ~U[2026-11-20 09:00:00Z],
      step: "implementation",
      live_reporting: true,
      signal: :active
    }

    %Agent{
      name: "Claude",
      status: :working,
      current_task: %{identifier: "W1", title: "Build it"},
      current_tasks: [held]
    }
  end

  defp rendered(app_version, locale \\ "en-US") do
    device = %{platform: :ios, app_version: app_version, locale: locale, user_id: 7}
    overview = %{agents: [live_agent()], goals: []}
    assert %{data: %{agents: [agent]}} = AgentJSON.index(%{overview: overview, device: device})
    agent
  end

  describe "reader/1" do
    test "is the device's language and user for an app that needs text, and nil for others" do
      old = %{platform: :android, app_version: "1.0.0", locale: "de-AT", user_id: 7}

      assert AgentJSON.reader(old) == %{locale: "de", user_id: 7}
      assert AgentJSON.reader(%{old | app_version: "1.1.0"}) == nil
      assert AgentJSON.reader(nil) == nil
    end
  end

  describe "index/1 by the device's app version (W3413)" do
    test "an old version gets the state and a new one the plain title" do
      assert rendered("1.0.0").current_task ==
               %{identifier: "W1", title: "Implementing · Build it"}

      assert rendered("1.1.0").current_task == %{identifier: "W1", title: "Build it"}
    end

    test "only the title differs, and current_tasks keeps the plain titles" do
      old = rendered("1.0.0")

      assert Map.delete(old, :current_task) == "1.1.0" |> rendered() |> Map.delete(:current_task)
      assert [%{title: "Build it"}] = old.current_tasks
    end

    test "a device locale of de-AT gives German and an unknown one English" do
      assert rendered("1.0.0", "de-AT").current_task.title == "Implementiert · Build it"
      assert rendered("1.0.0", "ko").current_task.title == "Implementing · Build it"
      assert rendered("1.0.0", nil).current_task.title == "Implementing · Build it"
    end
  end

  describe "index/1 for an agent with no task in Doing (W3414)" do
    @review %{
      id: 2,
      identifier: "W2",
      title: "Check it",
      column: :review,
      claimed_at: ~U[2026-11-20 09:00:00Z],
      awaiting_review: true
    }
    @session %{activity: "after_goal", last_signal_at: ~U[2026-11-20 10:00:00.000000Z]}

    defp values(app_version, fields) do
      agent = struct!(%Agent{name: "Claude", status: :idle}, fields)
      device = %{platform: :ios, app_version: app_version, locale: "en", user_id: 7}
      overview = %{agents: [agent], goals: []}
      assert %{data: %{agents: [entry]}} = AgentJSON.index(%{overview: overview, device: device})
      {entry.status, entry.current_task}
    end

    test "an app at the configured version gets nil and the unchanged status for all three" do
      assert values("1.1.0", status: :waiting, current_tasks: [@review]) == {:waiting, nil}
      assert values("1.1.0", between_tasks: [@session]) == {:idle, nil}
      assert values("1.1.0", today: 3) == {:idle, nil}
    end

    test "an old version is told that an agent between tasks works" do
      assert {:working, %{identifier: "Between tasks"}} =
               values("1.0.0", between_tasks: [@session])
    end

    test "a session changes the status of no other agent" do
      assert {:waiting, %{identifier: "W2"}} =
               values("1.0.0",
                 status: :waiting,
                 current_tasks: [@review],
                 between_tasks: [@session]
               )

      assert {:idle, %{identifier: "Finished today"}} = values("1.0.0", today: 3)
    end
  end

  describe "idle_until and idle_hours (W3365)" do
    defp body(agents, device \\ nil) do
      %{overview: %{agents: agents, goals: []}, device: device}
      |> AgentJSON.index()
      |> Jason.encode!()
      |> Jason.decode!()
      |> Map.fetch!("data")
    end

    defp idle_until(fields) do
      agent = struct!(%Agent{name: "Codex", status: :idle}, fields)
      assert %{"agents" => [%{"idle_until" => idle_until}]} = body([agent])
      idle_until
    end

    test "an idle agent has its last activity plus the hours beside the list" do
      assert %{"idle_hours" => 24, "agents" => [agent]} =
               body([
                 %Agent{name: "Codex", status: :idle, last_active_at: ~N[2026-11-20 07:02:40]}
               ])

      assert agent["last_active_at"] == "2026-11-20T07:02:40Z"
      assert agent["idle_until"] == "2026-11-21T07:02:40Z"
    end

    # Edge case: a last activity with microseconds.
    test "the microseconds of the last activity are in the time" do
      assert idle_until(last_active_at: ~N[2026-11-20 07:02:40.123456]) ==
               "2026-11-21T07:02:40.123456Z"
    end

    # Edge case: no last activity time.
    test "an idle agent with no last activity has 1970-01-01T00:00:00Z" do
      assert idle_until(last_active_at: nil) == "1970-01-01T00:00:00Z"
    end

    test "is null for an agent that holds a task or has a session between tasks" do
      session = %{activity: nil, last_signal_at: ~U[2026-11-20 10:00:00Z]}

      for fields <- [[status: :working], [status: :waiting], [between_tasks: [session]]],
          at <- [~N[2026-11-20 07:02:40], nil] do
        assert idle_until([last_active_at: at] ++ fields) == nil
      end
    end

    test "is the same for every app version" do
      session = %{activity: nil, last_signal_at: ~U[2026-11-20 10:00:00Z]}

      agents = [
        %Agent{name: "Idle", status: :idle, last_active_at: ~N[2026-11-20 07:02:40]},
        %Agent{name: "Between", status: :idle, between_tasks: [session]}
      ]

      for version <- ["1.0.0", "1.1.0"] do
        device = %{platform: :ios, app_version: version, locale: "en", user_id: 7}

        assert %{"agents" => rendered, "idle_hours" => 24} = body(agents, device)
        assert Enum.map(rendered, & &1["idle_until"]) == ["2026-11-21T07:02:40Z", nil]
      end
    end

    test "idle_hours is there with no agent at all" do
      assert body([]) == %{
               "agents" => [],
               "goals" => [],
               "idle_hours" => 24,
               "signal_minutes" => %{"quiet" => 2, "silent" => 30}
             }
    end
  end

  describe "the live fields, from the roster (W3440)" do
    @person %{id: 7, name: "Ada", email: "ada@example.com"}

    defp ago(minutes), do: DateTime.add(DateTime.utc_now(), -minutes * 60, :second)

    # A task the roster reads, claimed an hour ago by a subagent, with no heartbeat.
    defp task(id, attrs \\ %{}) do
      Map.merge(
        %{
          id: id,
          identifier: "W#{id}",
          title: "Task #{id}",
          description: "not for the app",
          type: :work,
          column: %{name: "Doing"},
          archived_at: nil,
          created_by_agent: nil,
          created_by: @person,
          completed_by_agent: nil,
          completed_by: nil,
          claimed_by_agent: "Claude (stride:task-runner)",
          assigned_to: @person,
          completed_at: nil,
          review_status: nil,
          reviewed_at: nil,
          returned_to_doing_at: nil,
          claimed_at: 60 |> ago() |> DateTime.truncate(:second),
          claim_expires_at: DateTime.add(DateTime.utc_now(), 3600, :second),
          last_signal_at: nil,
          user_wait_kind: nil,
          user_wait_started_at: nil,
          inserted_at: ago(90),
          updated_at: 60 |> ago() |> DateTime.truncate(:second)
        },
        attrs
      )
    end

    defp in_review(id, attrs),
      do: task(id, Map.merge(%{column: %{name: "Review"}, needs_review: true}, attrs))

    defp hook(name, state \\ "failed") do
      %{
        failed: state == "failed",
        last_hook_outcome: %{
          hook: name,
          attempt: 1,
          state: state,
          duration_ms: 4200,
          failed_command: "mix test --secret",
          timed_out: false
        }
      }
    end

    # The one agent the roster builds from the tasks, as an app gets it.
    defp live(tasks, states \\ %{}, outcomes \\ %{}) do
      assert [%Agent{} = agent] =
               Agents.list_rolled_up_agents_from(tasks, "Etc/UTC", states, outcomes)

      AgentJSON.agent(agent)
    end

    defp entry(agent, identifier),
      do: Enum.find(agent.current_tasks, &(&1.identifier == identifier))

    test "renders step, step_started_at, via, signal and last_signal_at for a claimed task" do
      [started, signalled] = [ago(14), ago(1)]
      states = %{1 => %{step: "implementation", step_started_at: started}}

      assert %{signal: :active, live_reporting: true, current_tasks: [held]} =
               live([task(1, %{last_signal_at: signalled})], states)

      assert %{
               step: "implementation",
               step_started_at: ^started,
               via: "stride:task-runner",
               signal: :active,
               last_signal_at: ^signalled,
               failed_hook: nil,
               waiting: nil
             } = held
    end

    test "the agent's signal is the worst of its tasks" do
      active = task(1, %{last_signal_at: ago(1)})
      quiet = task(2, %{last_signal_at: ago(10)})
      silent = task(3, %{last_signal_at: ago(45)})
      failed = task(4, %{last_signal_at: ago(1)})
      waits = task(5, %{last_signal_at: ago(1), user_wait_kind: :question})
      worst = &live(&1, %{}, %{4 => hook("after_doing")}).signal

      assert worst.([active]) == :active
      assert worst.([active, quiet]) == :quiet
      assert worst.([active, quiet, silent]) == :silent
      assert worst.([active, quiet, silent, failed]) == :failed
      assert worst.([active, quiet, silent, failed, waits]) == :waiting_for_you
    end

    test "two tasks keep their own signals and steps" do
      states = %{
        1 => %{step: "planner", step_started_at: ago(3)},
        2 => %{step: "reviewer", step_started_at: ago(50)}
      }

      agent =
        live([task(1, %{last_signal_at: ago(1)}), task(2, %{last_signal_at: ago(45)})], states)

      assert %{signal: :active, step: "planner"} = entry(agent, "W1")
      assert %{signal: :silent, step: "reviewer"} = entry(agent, "W2")
    end

    test "failed_hook carries the hook's name and never the command" do
      agent =
        live([task(1, %{last_signal_at: ago(1)})], %{}, %{1 => hook("after_doing")})

      assert %{signal: :failed, failed_hook: "after_doing"} = entry(agent, "W1")
      refute inspect(agent) =~ "mix test"
      refute Jason.encode!(agent) =~ "command"
    end

    # Edge case: two tasks, one Failed and one Active.
    test "the agent shows failed when one of two tasks failed" do
      agent =
        live(
          [task(1, %{last_signal_at: ago(1)}), task(2, %{last_signal_at: ago(1)})],
          %{},
          %{2 => hook("before_doing")}
        )

      assert agent.signal == :failed
      assert %{signal: :active, failed_hook: nil} = entry(agent, "W1")
      assert %{signal: :failed, failed_hook: "before_doing"} = entry(agent, "W2")
    end

    test "one failed task fails the agent whichever of the two is read first" do
      tasks = [task(1, %{last_signal_at: ago(1)}), task(2, %{last_signal_at: ago(1)})]
      first = live(tasks, %{}, %{1 => hook("after_doing")})
      last = live(Enum.reverse(tasks), %{}, %{1 => hook("after_doing")})

      assert {first.signal, last.signal} == {:failed, :failed}
      assert first.current_tasks == last.current_tasks
    end

    test "a hook that runs again or passed is no failed hook" do
      tasks = [task(1, %{last_signal_at: ago(1)})]

      assert %{signal: :active, current_tasks: [%{failed_hook: nil}]} =
               live(tasks, %{}, %{1 => hook("after_doing", "started")})

      assert %{signal: :active, current_tasks: [%{failed_hook: nil}]} =
               live(tasks, %{}, %{1 => hook("after_doing", "finished")})
    end

    # Edge case: an agent whose plugin has never sent a signal.
    test "live_reporting is false and step fields are null" do
      assert %{signal: nil, live_reporting: false, current_tasks: [held]} = live([task(1)])

      assert %{
               step: nil,
               step_started_at: nil,
               signal: nil,
               last_signal_at: nil,
               failed_hook: nil,
               waiting: nil
             } = held
    end

    test "the claim's own time of last signal is no live reporting" do
      claimed = task(1)

      assert %{signal: nil, live_reporting: false, current_tasks: [%{last_signal_at: nil}]} =
               live([%{claimed | last_signal_at: claimed.claimed_at}])
    end

    test "stuck is still sent for an agent with no signals" do
      old = %{claimed_at: ago(90), updated_at: ago(90)}

      assert %{stuck: true, signal: nil, live_reporting: false} = live([task(1, old)])
      assert %{stuck: false, signal: nil, live_reporting: false} = live([task(1)])
    end

    test "a failed hook of an agent with no signals is named beside a null signal" do
      assert %{signal: nil, current_tasks: [%{signal: nil, failed_hook: "after_doing"}]} =
               live([task(1)], %{}, %{1 => hook("after_doing")})
    end

    # Edge case: a task in Review is never Silent.
    test "a task in Review has no silent signal" do
      assert %{signal: :quiet, stuck: false, current_tasks: [%{signal: :quiet}]} =
               live([in_review(1, %{last_signal_at: ago(45)})])
    end

    test "a task in Review for days is still not silent, beside a silent one in Doing" do
      reviewed =
        in_review(1, %{claimed_at: ago(3 * 24 * 60), last_signal_at: ago(2 * 24 * 60)})

      agent = live([reviewed, task(2, %{last_signal_at: ago(45)})])

      assert entry(agent, "W1").signal == :quiet
      assert entry(agent, "W2").signal == :silent
      assert agent.signal == :silent
    end

    test "a task in Review keeps its last step" do
      started = ago(20)
      states = %{1 => %{step: "review_gate", step_started_at: started}}

      assert %{
               current_tasks: [%{column: :review, step: "review_gate", step_started_at: ^started}]
             } =
               live([in_review(1, %{last_signal_at: ago(20)})], states)
    end

    test "a task in Review of an agent with no signals has no step, though its hooks gave one" do
      states = %{1 => %{step: "review_gate", step_started_at: ago(20)}}

      assert %{live_reporting: false, current_tasks: [%{step: nil, step_started_at: nil}]} =
               live([in_review(1, %{})], states)
    end

    # Edge case: a waiting state seen by the owner and by another member.
    test "waiting carries kind and started_at for the owner" do
      started = ago(5)

      waits =
        task(1, %{
          last_signal_at: ago(5),
          user_wait_kind: :permission,
          user_wait_started_at: started
        })

      assert %{signal: :waiting_for_you, stuck: false, current_tasks: [held]} = live([waits])
      assert held.signal == :waiting_for_you
      assert held.waiting == %{kind: :permission, started_at: started}
    end

    test "another member gets the same kind and no more text" do
      waits =
        task(1, %{
          last_signal_at: ago(5),
          user_wait_kind: :question,
          user_wait_started_at: ago(5)
        })

      [agent] = Agents.list_rolled_up_agents_from([waits], "Etc/UTC", %{}, %{})
      [owner, member] = Enum.map([7, 8], &AgentJSON.agent(agent, %{locale: "en", user_id: &1}))

      assert [%{waiting: %{kind: :question} = waiting}] = member.current_tasks
      assert waiting |> Map.keys() |> Enum.sort() == [:kind, :started_at]
      assert member.current_tasks == owner.current_tasks
      assert Map.delete(member, :current_task) == Map.delete(owner, :current_task)
    end

    test "a wait before the claim's first heartbeat is live reporting" do
      assert %{signal: :waiting_for_you, live_reporting: true, current_tasks: [held]} =
               live([task(1, %{user_wait_kind: :question})])

      assert held.waiting == %{kind: :question, started_at: nil}
      assert held.last_signal_at == nil
    end

    test "a wait after a failed hook has both" do
      waits = task(1, %{last_signal_at: ago(1), user_wait_kind: :permission})

      assert %{signal: :waiting_for_you, current_tasks: [held]} =
               live([waits], %{}, %{1 => hook("after_doing")})

      assert %{failed_hook: "after_doing", waiting: %{kind: :permission}} = held
    end

    test "a wait ends with its claim, and none is shown for a task in Review" do
      wait = %{last_signal_at: ago(5), user_wait_kind: :question, user_wait_started_at: ago(5)}

      assert %{signal: :quiet, current_tasks: [%{waiting: nil}]} =
               live([task(1, Map.put(wait, :claim_expires_at, ago(1)))])

      assert %{signal: :quiet, current_tasks: [%{waiting: nil}]} = live([in_review(1, wait)])
    end

    test "an agent between tasks reports live with no signal, and its session key is not sent" do
      session = %{
        activity: "claiming",
        last_signal_at: ago(1),
        session_key: String.duplicate("a", 64)
      }

      agent = AgentJSON.agent(%Agent{name: "Claude", status: :idle, between_tasks: [session]})

      assert %{signal: nil, live_reporting: true, current_tasks: []} = agent
      refute inspect(agent) =~ "session_key"
      refute inspect(agent) =~ session.session_key
    end

    test "an idle agent has no signal and does not report live" do
      assert %{signal: nil, live_reporting: false} =
               AgentJSON.agent(%Agent{name: "Codex", status: :idle})
    end
  end

  describe "signal_minutes (W3440)" do
    setup do
      config = Application.get_env(:kanban, Agents)
      on_exit(fn -> Application.put_env(:kanban, Agents, config) end)
    end

    test "signal_minutes follows the config" do
      Application.put_env(:kanban, Agents, active_minutes: 5, silent_minutes: 45)
      assert body([])["signal_minutes"] == %{"quiet" => 5, "silent" => 45}
    end

    test "signal_minutes has the defaults when the config names none, and no stuck limit" do
      Application.put_env(:kanban, Agents, stuck_minutes: 90)
      assert body([])["signal_minutes"] == %{"quiet" => 2, "silent" => 30}
    end
  end

  describe "agent/1" do
    test "AgentJSON renders current_tasks for an agent with two claims" do
      doing = %{
        identifier: "W1",
        title: "Build it",
        column: :doing,
        claimed_at: ~U[2026-11-20 09:00:00Z]
      }

      review = %{identifier: "W2", title: "Check it", column: :review, claimed_at: nil}

      rendered =
        AgentJSON.agent(%Agent{
          name: "Claude",
          status: :working,
          current_task: %{identifier: "W1", title: "Build it"},
          current_tasks: [doing, review],
          via: ["stride:task-runner"]
        })

      assert Enum.map(rendered.current_tasks, &Map.take(&1, Map.keys(doing))) == [doing, review]
      assert rendered.via == ["stride:task-runner"]
      assert rendered.current_task == %{identifier: "W1", title: "Build it"}
    end

    test "current_tasks items carry only the keys of the contract" do
      held = %{
        id: 1,
        parent_id: 3,
        board_id: 2,
        identifier: "W1",
        title: "Build it",
        column: :doing,
        claimed_at: ~U[2026-11-20 09:00:00Z],
        description: "not for the app",
        stalls_at: ~U[2026-11-20 10:00:00Z],
        user_wait: %{kind: :question, started_at: nil, text: "not for the app"}
      }

      assert [item] =
               AgentJSON.agent(%Agent{name: "Claude", status: :working, current_tasks: [held]}).current_tasks

      assert item |> Map.keys() |> Enum.sort() == @held_keys
      assert {item.id, item.board_id} == {1, 2}
      assert item.waiting == %{kind: :question, started_at: nil}
      refute inspect(item) =~ "not for the app"
    end

    test "the signal, its time and the failed hook reach the apps, and nothing else of the run" do
      outcome = %{hook: "after_doing", state: "failed", failed_command: "mix test"}

      held = %{
        identifier: "W1",
        title: "Build it",
        column: :doing,
        claimed_at: ~U[2026-11-20 09:00:00Z],
        signal: :failed,
        last_signal_at: ~U[2026-11-20 09:30:00Z],
        failed: true,
        last_hook_outcome: outcome
      }

      rendered =
        AgentJSON.agent(%Agent{
          name: "Claude",
          status: :working,
          stuck: true,
          signal: :failed,
          failed: true,
          current_tasks: [held]
        })

      assert [item] = rendered.current_tasks
      assert item |> Map.keys() |> Enum.sort() == @held_keys

      assert %{failed_hook: "after_doing", last_signal_at: ~U[2026-11-20 09:30:00Z]} = item

      assert {rendered.signal, item.signal, rendered.stuck} == {:failed, :failed, true}
      refute Map.has_key?(rendered, :failed)
      refute Map.has_key?(rendered, :last_signal_at)
    end

    test "an entry built without the live fields has nulls for them" do
      held = %{identifier: "W1", title: "Build it", column: :doing, claimed_at: nil}

      assert %{signal: nil, live_reporting: false, current_tasks: [item]} =
               AgentJSON.agent(%Agent{name: "Claude", status: :working, current_tasks: [held]})

      assert item == @held_keys |> Map.from_keys(nil) |> Map.merge(held)
    end

    test "AgentJSON renders empty current_tasks and via for an idle agent" do
      rendered = AgentJSON.agent(%Agent{name: "Codex", status: :idle})

      assert rendered.current_tasks == []
      assert rendered.via == []
      assert rendered.current_task == nil
    end

    test "AgentJSON.agent renders between_tasks with activity and last_signal_at only" do
      newer = %{
        activity: "after_review",
        last_signal_at: ~U[2026-11-20 09:13:40.123456Z],
        session_key: String.duplicate("a", 64),
        token_id: 7,
        board_id: 3
      }

      older = %{activity: nil, last_signal_at: ~U[2026-11-20 09:10:00Z]}

      rendered =
        AgentJSON.agent(%Agent{name: "Claude", status: :idle, between_tasks: [newer, older]})

      assert rendered.between_tasks == [
               %{activity: "after_review", last_signal_at: ~U[2026-11-20 09:13:40.123456Z]},
               %{activity: nil, last_signal_at: ~U[2026-11-20 09:10:00Z]}
             ]

      for item <- rendered.between_tasks,
          do: assert(item |> Map.keys() |> Enum.sort() == [:activity, :last_signal_at])

      # A between-tasks agent keeps its status (the enum is closed).
      assert rendered.status == :idle
    end

    test "AgentJSON.agent renders an empty between_tasks list for an agent with no session" do
      assert AgentJSON.agent(%Agent{name: "Codex", status: :idle}).between_tasks == []
    end
  end
end
