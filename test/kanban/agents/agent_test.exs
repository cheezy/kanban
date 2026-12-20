defmodule Kanban.Agents.AgentTest do
  @moduledoc """
  The rules the web reads a whole agent's words from: `legacy_stuck?/1` (stuck
  with no signal, an older plugin), `silent?/1` (stuck with one) and
  `failed_marker?/1` (failed, and the light does not say so).
  """
  use ExUnit.Case, async: true

  alias Kanban.Agents.Agent

  describe "legacy_stuck?/1" do
    test "is true for a stuck agent with no signal" do
      assert Agent.legacy_stuck?(%Agent{stuck: true, signal: nil})
      assert Agent.legacy_stuck?(%{stuck: true, signal: nil})
    end

    test "is false for a stuck agent that has a signal, whatever it is" do
      for signal <- [:active, :quiet, :silent, :failed] do
        refute Agent.legacy_stuck?(%Agent{stuck: true, signal: signal})
      end
    end

    test "is false for an agent that is not stuck, with or without a signal" do
      refute Agent.legacy_stuck?(%Agent{stuck: false, signal: nil})
      refute Agent.legacy_stuck?(%Agent{stuck: false, signal: :silent})
    end

    test "is false for the default struct" do
      refute Agent.legacy_stuck?(%Agent{})
    end

    test "reads a plain map that lacks the signal key as having no signal" do
      assert Agent.legacy_stuck?(%{stuck: true})
      refute Agent.legacy_stuck?(%{stuck: false})
    end

    test "is false for a plain map that lacks the stuck key, or is empty" do
      refute Agent.legacy_stuck?(%{signal: nil})
      refute Agent.legacy_stuck?(%{})
    end

    test "is false when stuck is not exactly true" do
      refute Agent.legacy_stuck?(%{stuck: nil, signal: nil})
      refute Agent.legacy_stuck?(%{stuck: "true", signal: nil})
    end
  end

  describe "silent?/1" do
    test "is true for a stuck agent that has a signal, whatever it is" do
      for signal <- [:active, :quiet, :silent, :failed] do
        assert Agent.silent?(%Agent{stuck: true, signal: signal})
      end
    end

    test "is false for a stuck agent with no signal" do
      refute Agent.silent?(%Agent{stuck: true, signal: nil})
      refute Agent.silent?(%{stuck: true})
    end

    test "is false for an agent that is not stuck, even under a Silent light" do
      refute Agent.silent?(%Agent{stuck: false, signal: :silent})
      refute Agent.silent?(%{signal: :silent})
      refute Agent.silent?(%{stuck: nil, signal: :silent})
      refute Agent.silent?(%{})
    end

    test "a stuck agent is always exactly one of silent and legacy stuck" do
      for signal <- [nil, :active, :quiet, :silent, :failed] do
        agent = %Agent{stuck: true, signal: signal}
        assert Agent.silent?(agent) != Agent.legacy_stuck?(agent)
      end
    end
  end

  describe "failed_marker?/1" do
    test "is true for a failed agent whose light says something else" do
      for signal <- [:active, :quiet, :silent] do
        assert Agent.failed_marker?(%Agent{failed: true, signal: signal})
      end
    end

    test "is true for a failed agent with no light" do
      assert Agent.failed_marker?(%Agent{failed: true, signal: nil})
      assert Agent.failed_marker?(%{failed: true})
    end

    test "is false when the light already says Failed" do
      refute Agent.failed_marker?(%Agent{failed: true, signal: :failed})
    end

    test "is false for an agent that has not failed, or a map without the key" do
      refute Agent.failed_marker?(%Agent{failed: false, signal: nil})
      refute Agent.failed_marker?(%Agent{failed: false, signal: :failed})
      refute Agent.failed_marker?(%{failed: nil})
      refute Agent.failed_marker?(%{})
    end
  end
end
