defmodule Kanban.Agents.ClaimsTest do
  use ExUnit.Case, async: true

  alias Kanban.Agents.Claims

  @owner %{id: 7, name: "Ada", email: "ada@example.com"}
  @creator %{id: 9, name: "Bob", email: "bob@example.com"}

  defp task(attrs) do
    Map.merge(
      %{
        id: System.unique_integer([:positive]),
        identifier: "W1",
        title: "A task",
        column: %{name: "Doing"},
        archived_at: nil,
        created_by_agent: "Writer",
        created_by: @creator,
        completed_by_agent: nil,
        completed_by: nil,
        claimed_by_agent: "Runner",
        assigned_to: @owner,
        completed_at: nil,
        reviewed_at: nil,
        claimed_at: ~U[2026-01-01 10:00:00Z],
        last_signal_at: nil,
        inserted_at: ~N[2026-01-01 09:00:00]
      },
      attrs
    )
  end

  describe "active_claim?/1" do
    test "is true for an unarchived Doing or Review task with a claimer" do
      assert %{} |> task() |> Claims.active_claim?()
      assert %{column: %{name: " review "}} |> task() |> Claims.active_claim?()
    end

    test "is false in Done, when archived, with no claimer, or without the key" do
      refute %{column: %{name: "Done"}} |> task() |> Claims.active_claim?()
      refute %{archived_at: ~U[2026-01-02 00:00:00Z]} |> task() |> Claims.active_claim?()
      refute %{claimed_by_agent: nil} |> task() |> Claims.active_claim?()
      refute %{} |> task() |> Map.delete(:claimed_by_agent) |> Claims.active_claim?()
    end
  end

  describe "claimed_by?/2 and holds?/2" do
    test "the claimer under its assigned_to owner holds a live claim" do
      assert %{} |> task() |> Claims.claimed_by?({"Runner", "7"})
      refute %{} |> task() |> Claims.claimed_by?({"Runner", "9"})
      assert %{} |> task() |> Claims.holds?({"Runner", "7"})
    end

    test "the creator does not hold a task someone else claimed" do
      refute %{} |> task() |> Claims.holds?({"Writer", "9"})
      assert %{} |> task() |> Claims.created_or_completed_by?({"Writer", "9"})
    end

    test "with no claimer the creator holds the task" do
      assert %{claimed_by_agent: nil} |> task() |> Claims.holds?({"Writer", "9"})
    end

    test "a Done task's kept claimer does not hold it" do
      done =
        task(%{column: %{name: "Done"}, completed_by_agent: "Writer", completed_by: @creator})

      refute Claims.holds?(done, {"Runner", "7"})
      refute Claims.claimed_by?(done, {"Runner", "7"})
    end
  end

  describe "holds_name?/2" do
    test "pools owners by name, with the claimer rule" do
      assert %{} |> task() |> Claims.holds_name?("Runner")
      refute %{} |> task() |> Claims.holds_name?("Writer")
      assert %{claimed_by_agent: nil} |> task() |> Claims.holds_name?("Writer")
    end
  end

  describe "claimer_identity/1" do
    test "is the claimer and its owner key for a live claim, else nil" do
      assert %{} |> task() |> Claims.claimer_identity() == {"Runner", "7"}
      assert %{assigned_to: nil} |> task() |> Claims.claimer_identity() == {"Runner", "none"}
      assert %{column: %{name: "Done"}} |> task() |> Claims.claimer_identity() == nil
    end
  end

  describe "claim_actor/1 and claim_owner/1" do
    test "Events claim actor is the claimer" do
      assert %{completed_by_agent: "Other"} |> task() |> Claims.claim_actor() == "Runner"
      assert %{} |> task() |> Claims.claim_owner() == @owner
    end

    test "outside a live claim the completer, then the creator, is the actor" do
      done =
        task(%{column: %{name: "Done"}, completed_by_agent: "Finisher", completed_by: @owner})

      assert Claims.claim_actor(done) == "Finisher"
      assert Claims.claim_owner(done) == @owner
      assert %{claimed_by_agent: nil} |> task() |> Claims.claim_actor() == "Writer"
      assert %{claimed_by_agent: nil} |> task() |> Claims.claim_owner() == @creator
    end
  end

  describe "current_tasks/1" do
    test "lists Doing then Review tasks, newest first, and skips other columns and archived" do
      older = task(%{identifier: "W1", claimed_at: ~U[2026-01-01 10:00:00Z]})

      newer =
        task(%{
          identifier: "W2",
          last_signal_at: ~U[2026-01-01 12:00:00.000000Z],
          claimed_at: ~U[2026-01-01 10:00:00Z]
        })

      review = task(%{identifier: "W3", column: %{name: "Review"}})
      done = task(%{identifier: "W4", column: %{name: "Done"}})
      archived = task(%{identifier: "W5", archived_at: ~U[2026-01-02 00:00:00Z]})

      assert [review, older, done, newer, archived]
             |> Claims.current_tasks()
             |> Enum.map(&{&1.identifier, &1.column}) == [
               {"W2", :doing},
               {"W1", :doing},
               {"W3", :review}
             ]
    end

    test "carries each task's claimed_at, nil for an unclaimed task" do
      claimed = task(%{identifier: "W1", claimed_at: ~U[2026-01-01 10:00:00Z]})
      unclaimed = task(%{identifier: "W2", claimed_at: nil})

      assert [claimed, unclaimed]
             |> Claims.current_tasks()
             |> Map.new(&{&1.identifier, &1.claimed_at}) == %{
               "W1" => ~U[2026-01-01 10:00:00Z],
               "W2" => nil
             }
    end

    test "is empty for no tasks" do
      assert Claims.current_tasks([]) == []
    end
  end

  describe "merge/2" do
    test "adds claims not already in the list, keeping each task once" do
      a = task(%{id: 1})
      b = task(%{id: 2})
      c = task(%{id: 3})

      assert Claims.merge([a, b], [b, c]) == [a, b, c]
      assert Claims.merge([], [c]) == [c]
      assert Claims.merge([a], []) == [a]
    end
  end
end
