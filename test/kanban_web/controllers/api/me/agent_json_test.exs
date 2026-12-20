defmodule KanbanWeb.API.Me.AgentJSONTest do
  @moduledoc """
  Unit tests for `KanbanWeb.API.Me.AgentJSON.agent/1`'s `current_tasks` and
  `via` keys (W3173) and its `between_tasks` key (W3258).
  """
  use ExUnit.Case, async: true

  alias Kanban.Agents.Agent
  alias KanbanWeb.API.Me.AgentJSON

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
