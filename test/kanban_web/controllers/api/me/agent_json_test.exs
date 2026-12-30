defmodule KanbanWeb.API.Me.AgentJSONTest do
  @moduledoc """
  Unit tests for `KanbanWeb.API.Me.AgentJSON.agent/1`'s `current_tasks` and
  `via` keys (W3173), its `between_tasks` key (W3258), the state in front of
  `current_task`'s title (W3413), and `idle_until` with `idle_hours` (W3365).
  """
  use ExUnit.Case, async: true

  alias Kanban.Agents.Agent
  alias KanbanWeb.API.Me.AgentJSON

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
      assert body([]) == %{"agents" => [], "goals" => [], "idle_hours" => 24}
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

      assert rendered.current_tasks == [doing, review]
      assert rendered.via == ["stride:task-runner"]
      assert rendered.current_task == %{identifier: "W1", title: "Build it"}
    end

    test "current_tasks items carry only identifier, title, column and claimed_at" do
      held = %{
        identifier: "W1",
        title: "Build it",
        column: :doing,
        claimed_at: ~U[2026-11-20 09:00:00Z],
        description: "not for the app"
      }

      assert [item] =
               AgentJSON.agent(%Agent{name: "Claude", status: :working, current_tasks: [held]}).current_tasks

      assert item |> Map.keys() |> Enum.sort() == [:claimed_at, :column, :identifier, :title]
    end

    test "nothing of the signal light reaches the apps (W3296)" do
      held = %{
        identifier: "W1",
        title: "Build it",
        column: :doing,
        claimed_at: ~U[2026-11-20 09:00:00Z],
        signal: :silent,
        last_signal_at: ~U[2026-11-20 09:30:00Z],
        failed: true
      }

      rendered =
        AgentJSON.agent(%Agent{
          name: "Claude",
          status: :working,
          stuck: true,
          signal: :silent,
          failed: true,
          current_tasks: [held]
        })

      assert [item] = rendered.current_tasks
      assert item |> Map.keys() |> Enum.sort() == [:claimed_at, :column, :identifier, :title]
      refute Map.has_key?(rendered, :signal)
      refute Map.has_key?(rendered, :failed)
      refute Map.has_key?(rendered, :last_signal_at)
      assert rendered.stuck == true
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
