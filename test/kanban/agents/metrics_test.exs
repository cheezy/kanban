defmodule Kanban.Agents.MetricsTest do
  use ExUnit.Case, async: true

  alias Kanban.Agents.Agent
  alias Kanban.Agents.Metrics

  describe "idle?/1" do
    test "is true for an idle agent with no live session" do
      assert Metrics.idle?(%Agent{name: "a", status: :idle})
    end

    test "is false for an agent between tasks, whose status is also idle" do
      refute Metrics.idle?(%Agent{name: "a", status: :idle, between_tasks: [%{}]})
    end

    test "is false for any other status" do
      for status <- [:working, :waiting], do: refute(Metrics.idle?(%Agent{status: status}))
    end
  end
end
