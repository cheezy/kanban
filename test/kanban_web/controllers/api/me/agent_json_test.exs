defmodule KanbanWeb.API.Me.AgentJSONTest do
  @moduledoc """
  Unit tests for `KanbanWeb.API.Me.AgentJSON.agent/1`'s `current_tasks` and
  `via` keys (W3173).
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

    test "AgentJSON renders empty current_tasks and via for an idle agent" do
      rendered = AgentJSON.agent(%Agent{name: "Codex", status: :idle})

      assert rendered.current_tasks == []
      assert rendered.via == []
      assert rendered.current_task == nil
    end
  end
end
