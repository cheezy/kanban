defmodule KanbanWeb.AgentHookOutcomeTest do
  use ExUnit.Case, async: true

  alias KanbanWeb.AgentHookOutcome

  defp outcome(attrs) do
    Map.merge(
      %{
        hook: "after_doing",
        attempt: 1,
        state: "failed",
        duration_ms: nil,
        failed_command: nil,
        timed_out: false
      },
      attrs
    )
  end

  describe "failed?/1" do
    test "is true only for an agent whose failed is true" do
      assert AgentHookOutcome.failed?(%{failed: true})
      refute AgentHookOutcome.failed?(%{failed: false})
      refute AgentHookOutcome.failed?(%{})
    end
  end

  describe "outcome/1" do
    test "returns a showable outcome" do
      o = outcome(%{})
      assert AgentHookOutcome.outcome(%{last_hook_outcome: o}) == o
    end

    test "returns nil for no outcome, a missing key or an unknown state" do
      assert AgentHookOutcome.outcome(%{last_hook_outcome: nil}) == nil
      assert AgentHookOutcome.outcome(%{}) == nil
      assert AgentHookOutcome.outcome(%{last_hook_outcome: outcome(%{state: "weird"})}) == nil
    end
  end

  describe "kind/1" do
    test "maps each state" do
      for {attrs, kind} <- [
            {%{state: "started"}, :running},
            {%{state: "finished"}, :passed},
            {%{state: "failed"}, :failed},
            {%{state: "failed", timed_out: true}, :timed_out},
            {%{state: "skipped"}, :skipped}
          ] do
        assert attrs |> outcome() |> AgentHookOutcome.kind() == kind
      end
    end
  end

  describe "hook_ref/1" do
    test "adds the attempt when known" do
      assert %{attempt: 2} |> outcome() |> AgentHookOutcome.hook_ref() == "after_doing #2"
      assert %{attempt: nil} |> outcome() |> AgentHookOutcome.hook_ref() == "after_doing"
    end
  end

  describe "label/1" do
    test "labels every kind" do
      for {attrs, label} <- [
            {%{state: "started", attempt: 2}, "after_doing #2 running"},
            {%{state: "finished", duration_ms: 48_500}, "after_doing #1 passed · 48s"},
            {%{state: "finished"}, "after_doing #1 passed"},
            {%{failed_command: "mix credo --strict"}, "after_doing #1 failed:"},
            {%{}, "after_doing #1 failed"},
            {%{failed_command: ""}, "after_doing #1 failed"},
            {%{timed_out: true, failed_command: "mix test"}, "after_doing #1 timed out:"},
            {%{timed_out: true}, "after_doing #1 timed out"},
            {%{state: "skipped"}, "after_doing #1 skipped"}
          ] do
        assert attrs |> outcome() |> AgentHookOutcome.label() == label
      end
    end

    test "translates the words, never the hook name" do
      Gettext.with_locale(KanbanWeb.Gettext, "de", fn ->
        assert %{state: "started", attempt: 2} |> outcome() |> AgentHookOutcome.label() ==
                 "after_doing #2 läuft"
      end)
    end
  end
end
