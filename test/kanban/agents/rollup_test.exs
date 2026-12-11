defmodule Kanban.Agents.RollupTest do
  @moduledoc """
  The subagent name rule behind the roll-up (W3171): which names split into a
  parent and a subagent, and the pure helpers built on that split.
  """
  use ExUnit.Case, async: true

  alias Kanban.Agents.Rollup

  doctest Kanban.Agents.Rollup

  describe "split/1" do
    test "splits a parent name and one trailing parenthesised subagent name" do
      assert Rollup.split("Claude Opus 5.5 (stride:task-runner)") ==
               {:ok, {"Claude Opus 5.5", "stride:task-runner"}}

      assert Rollup.split("Claude (stride task-runner)") ==
               {:ok, {"Claude", "stride task-runner"}}

      assert Rollup.split("  A  (  b  )  ") == {:ok, {"A", "b"}}
    end

    test "keeps balanced parentheses inside the subagent name" do
      assert Rollup.split("A (b (c))") == {:ok, {"A", "b (c)"}}
    end

    test "does not split an empty subagent name" do
      assert Rollup.split("Bot ()") == :error
      assert Rollup.split("Bot (   )") == :error
    end

    test "does not split a name with parentheses that is not a subagent's" do
      assert Rollup.split("Claude (Opus) 5.5") == :error
      assert Rollup.split("A (b) (c)") == :error
      assert Rollup.split("A (b) extra") == :error
      assert Rollup.split("(x)") == :error
      assert Rollup.split("Agent (") == :error
      assert Rollup.split(")Agent") == :error
      assert Rollup.split(") Agent (") == :error
    end

    test "does not split a plain, empty or non-binary name" do
      assert Rollup.split("Claude Opus 5.5") == :error
      assert Rollup.split("") == :error
      assert Rollup.split(nil) == :error
    end

    test "creates no atom from an agent name" do
      # The global atom count races with other async tests, so check that none
      # of the unique strings involved became an atom instead.
      unique = "w3171-#{System.unique_integer([:positive])}"
      parent = "parent-" <> unique
      child = "child-" <> unique

      assert {:ok, {^parent, ^child}} = Rollup.split("#{parent} (#{child})")
      Rollup.rolled_identity({"#{parent} (#{child})", "1"})
      Rollup.via([{"#{parent} (#{child})", "1"}])

      for text <- [parent, child, "#{parent} (#{child})"] do
        assert_raise ArgumentError, fn -> String.to_existing_atom(text) end
      end
    end
  end

  describe "parent_name/1 and rolled_identity/1" do
    test "a subagent rolls up to its parent under the same owner key" do
      assert Rollup.parent_name("P (runner)") == "P"
      assert Rollup.rolled_identity({"P (runner)", "7"}) == {"P", "7"}
    end

    test "any other name is its own" do
      assert Rollup.parent_name("Bot ()") == "Bot ()"
      assert Rollup.rolled_identity({"P", "none"}) == {"P", "none"}
    end
  end

  describe "rolls_up_to?/2" do
    test "is true for the agent itself and its subagents" do
      assert Rollup.rolls_up_to?("P", "P")
      assert Rollup.rolls_up_to?("P (runner)", "P")
    end

    test "is false for another agent, another agent's subagent or nil" do
      refute Rollup.rolls_up_to?("Q (runner)", "P")
      refute Rollup.rolls_up_to?("PP", "P")
      refute Rollup.rolls_up_to?(nil, "P")
    end
  end

  describe "via/1" do
    test "lists the subagent names sorted, without duplicates, skipping plain names" do
      members = [{"P (z)", "1"}, {"P", "1"}, {"P (a)", "1"}, {"P (m)", "1"}, {"P (a)", "2"}]

      assert Rollup.via(members) == ["a", "m", "z"]
      assert members |> Enum.reverse() |> Rollup.via() == ["a", "m", "z"]
    end

    test "is [] when no member is a subagent" do
      assert Rollup.via([{"P", "1"}]) == []
      assert Rollup.via([]) == []
    end
  end

  describe "roll_up_keys/1" do
    test "joins a parent's and its subagents' lists under the parent, without duplicates" do
      map = %{
        {"P", "1"} => [:a],
        {"P (runner)", "1"} => [:a, :b],
        {"P (runner)", "2"} => [:c],
        {"Q", "1"} => []
      }

      rolled = Rollup.roll_up_keys(map)

      assert Enum.sort(rolled[{"P", "1"}]) == [:a, :b]
      assert rolled[{"P", "2"}] == [:c]
      assert rolled[{"Q", "1"}] == []
      refute Map.has_key?(rolled, {"P (runner)", "1"})
    end
  end
end
