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

  # The `current_tasks` entries of the tasks an agent holds, as the roster reads
  # them: the entry of each `Claims.held_refs/3` pair.
  defp entries(held, states \\ nil, outcomes \\ nil) do
    held |> Claims.held_refs(states, outcomes) |> Enum.map(&elem(&1, 1))
  end

  describe "held_unclaimed?/1 and agents_work?/1 (D540)" do
    test "unclaimed work of an agent in Doing or Review is held, archived or not" do
      made = task(%{claimed_by_agent: nil, type: :work})
      completed = %{made | created_by_agent: nil, completed_by_agent: "Runner"}

      for task <- [made, completed, %{made | archived_at: ~U[2026-01-01 10:00:00Z]}],
          column <- ["Doing", "Review"],
          do: assert(Claims.held_unclaimed?(%{task | column: %{name: column}}))
    end

    test "a claim, another column, a goal and a person's own work are not" do
      made = task(%{claimed_by_agent: nil, type: :work})

      for attrs <- [
            %{claimed_by_agent: "Runner"},
            %{column: %{name: "Ready"}},
            %{column: %{name: "Done"}},
            %{type: :goal},
            %{created_by_agent: nil}
          ],
          do: refute(made |> Map.merge(attrs) |> Claims.held_unclaimed?())

      refute Claims.agents_work?(%{made | created_by_agent: nil})
    end
  end

  describe "held_refs/3 entry id and via (W3299)" do
    test "an entry carries its task's id" do
      held = [task(%{id: 41, identifier: "W1"}), task(%{id: 42, identifier: "W2"})]

      assert held |> entries() |> Map.new(&{&1.identifier, &1.id}) == %{"W1" => 41, "W2" => 42}
    end

    test "via is the subagent behind a live claim" do
      held = task(%{claimed_by_agent: "Parent (stride:task-runner)"})

      assert [%{via: "stride:task-runner"}] = entries([held])
    end

    test "via is nil for a claim made under the agent's own name" do
      assert [%{via: nil}] = entries([task(%{claimed_by_agent: "Parent"})])
    end

    test "via is nil for a task held only by its creator, with no claim" do
      held = task(%{claimed_by_agent: nil, claimed_at: nil, created_by_agent: "Parent (runner)"})

      assert [%{via: nil}] = entries([held])
    end

    test "via is nil when the claim name's parenthesised part is empty" do
      assert [%{via: nil}] = entries([task(%{claimed_by_agent: "Parent ()"})])
    end

    test "via of a Review task's claim is the subagent too" do
      held = task(%{column: %{name: "Review"}, claimed_by_agent: "Parent (runner)"})

      assert [%{column: :review, via: "runner"}] = entries([held])
    end
  end

  describe "held_refs/3" do
    test "pairs each current_tasks entry with its task, in the same order" do
      review = task(%{identifier: "W2", column: %{name: "Review"}})
      doing = task(%{identifier: "W1"})
      done = task(%{identifier: "W3", column: %{name: "Done"}})
      archived = task(%{identifier: "W4", archived_at: ~U[2026-01-02 00:00:00Z]})
      held = [review, doing, done, archived]

      assert [{^doing, _}, {^review, _}] = refs = Claims.held_refs(held, nil, nil)
      assert Enum.map(refs, &elem(&1, 1)) == entries(held)
      assert held |> entries() |> Enum.map(& &1.identifier) == ["W1", "W2"]
    end

    # The query orders by `updated_at` alone, so two reads can return tasks of
    # the same second in different orders.
    test "tasks last active in the same second go newest id first, whatever order they came in" do
      [a, b, c] = for id <- 1..3, do: task(%{id: id, identifier: "W#{id}"})

      for held <- [[a, b, c], [c, b, a], [b, a, c], [c, a, b]] do
        assert held |> entries() |> Enum.map(& &1.identifier) == ["W3", "W2", "W1"]
      end
    end

    test "Review tasks of the same second are ordered by id too, after every Doing task" do
      review =
        for id <- [5, 6], do: task(%{id: id, identifier: "W#{id}", column: %{name: "Review"}})

      doing = for id <- [1, 2], do: task(%{id: id, identifier: "W#{id}"})

      for held <- [review ++ doing, Enum.reverse(review) ++ Enum.reverse(doing)] do
        assert held |> entries() |> Enum.map(& &1.identifier) ==
                 ["W2", "W1", "W6", "W5"]
      end
    end

    test "a later activity still comes before a higher id" do
      recent = task(%{id: 1, identifier: "W1", claimed_at: ~U[2026-01-01 10:00:01Z]})
      older = task(%{id: 2, identifier: "W2", claimed_at: ~U[2026-01-01 10:00:00Z]})

      for held <- [[recent, older], [older, recent]] do
        assert held |> entries() |> Enum.map(& &1.identifier) == ["W1", "W2"]
      end
    end
  end

  describe "recorded_claimer/1 and completer/1" do
    test "name the task's history whatever column it is in" do
      done =
        task(%{column: %{name: "Done"}, completed_by_agent: "Finisher", completed_by: @creator})

      assert Claims.claimer_identity(done) == nil
      assert Claims.recorded_claimer(done) == {"Runner", "7"}
      assert Claims.completer(done) == {"Finisher", "9"}
    end

    test "are nil with no name recorded, and keep the no-owner key" do
      none = task(%{claimed_by_agent: nil})
      assert Claims.recorded_claimer(none) == nil
      assert Claims.completer(none) == nil

      assert %{assigned_to: nil} |> task() |> Claims.recorded_claimer() == {"Runner", "none"}
      assert %{completed_by_agent: "F"} |> task() |> Claims.completer() == {"F", "none"}
    end
  end

  describe "holder_name/2" do
    test "is the live claimer's own name, under the entry it rolls up to" do
      sub = task(%{claimed_by_agent: "Runner (a)"})
      assert Claims.holder_name(sub, {"Runner", "7"}) == "Runner (a)"
      assert Claims.holder_name(sub, {"Runner", "9"}) == nil
      assert Claims.holder_name(sub, {"Runner (a)", "7"}) == nil

      # The creator does not hold a claimed task.
      assert Claims.holder_name(sub, {"Writer", "9"}) == nil
    end

    test "is the completer's, else the creator's, for a task with no claim" do
      unclaimed = task(%{claimed_by_agent: nil, created_by_agent: "Writer (b)"})
      assert Claims.holder_name(unclaimed, {"Writer", "9"}) == "Writer (b)"
      assert Claims.holder_name(unclaimed, {"Writer", "7"}) == nil

      completed = %{unclaimed | completed_by_agent: "Writer (c)", completed_by: @creator}
      assert Claims.holder_name(completed, {"Writer", "9"}) == "Writer (c)"

      nobody = %{unclaimed | created_by_agent: nil}
      assert Claims.holder_name(nobody, {"Writer", "9"}) == nil
    end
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

  describe "claimer_identity/1" do
    test "is the claimer and its owner key for a live claim, else nil" do
      assert %{} |> task() |> Claims.claimer_identity() == {"Runner", "7"}
      assert %{assigned_to: nil} |> task() |> Claims.claimer_identity() == {"Runner", "none"}
      assert %{column: %{name: "Done"}} |> task() |> Claims.claimer_identity() == nil
    end
  end

  describe "held_refs/3 entries" do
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
             |> entries()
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
             |> entries()
             |> Map.new(&{&1.identifier, &1.claimed_at}) == %{
               "W1" => ~U[2026-01-01 10:00:00Z],
               "W2" => nil
             }
    end

    test "is empty for no tasks" do
      assert entries([]) == []
    end

    test "carries the board a fetched task names itself (W3459)" do
      assert [%{board_id: 55}] = entries([task(%{board_id: 55})])
    end

    test "carries the board of a loaded task's column (W3459)" do
      assert [%{board_id: 56}] = entries([task(%{column: %{name: "Doing", board_id: 56}})])
    end

    test "has no board for a task loaded without one (W3459)" do
      assert [%{board_id: nil}] = entries([task(%{})])
    end
  end

  describe "held_refs/3 entries with step states (W3270)" do
    @step_at ~U[2026-01-01 10:05:00.000000Z]

    test "held_refs/3 carries step, step_started_at and live_reporting" do
      held = task(%{id: 11, identifier: "W1"})
      states = %{11 => %{step: "planner", step_started_at: @step_at}}

      assert [entry] = entries([held], states)

      assert entry == %{
               id: 11,
               identifier: "W1",
               title: "A task",
               column: :doing,
               parent_id: nil,
               board_id: nil,
               claimed_at: ~U[2026-01-01 10:00:00Z],
               via: nil,
               step: "planner",
               step_started_at: @step_at,
               live_reporting: true,
               waiting_since: nil,
               awaiting_review: false,
               changes_requested: false
             }
    end

    test "two tasks under one agent each carry their own step" do
      first = task(%{id: 21, identifier: "W1"})
      second = task(%{id: 22, identifier: "W2"})

      states = %{
        21 => %{step: "explorer", step_started_at: @step_at},
        22 => %{step: "reviewer", step_started_at: ~U[2026-01-01 10:30:00.000000Z]}
      }

      assert [first, second]
             |> entries(states)
             |> Map.new(&{&1.identifier, &1.step}) == %{"W1" => "explorer", "W2" => "reviewer"}
    end

    test "held_refs/3 marks a task with no signal since its claim as not live reporting" do
      # The claim writes last_signal_at in its own second: not a heartbeat.
      legacy = task(%{id: 31, last_signal_at: ~U[2026-01-01 10:00:00.900000Z]})
      silent = task(%{id: 32, identifier: "W2", last_signal_at: nil})

      assert [legacy, silent]
             |> entries(%{})
             |> Enum.map(&{&1.step, &1.live_reporting}) == [{nil, false}, {nil, false}]
    end

    test "a heartbeat with no step event (an older plugin) is live reporting with no step" do
      beating = task(%{id: 41, last_signal_at: ~U[2026-01-01 10:20:00.000000Z]})

      assert [%{step: nil, step_started_at: nil, live_reporting: true}] =
               entries([beating], %{})
    end

    test "a Review task whose claim sent a heartbeat carries its step" do
      review =
        task(%{id: 50, column: %{name: "Review"}, last_signal_at: ~U[2026-01-01 10:05:00Z]})

      states = %{50 => %{step: "review_gate", step_started_at: @step_at}}

      assert [%{column: :review, step: "review_gate", step_started_at: @step_at}] =
               entries([review], states)
    end

    test "a Review task whose claim sent no heartbeat carries only its review wait start" do
      requested = ~U[2026-01-01 11:00:00Z]

      review =
        task(%{id: 51, column: %{name: "Review"}, review_requested_at: requested})

      # Its completion's hook results gave the state, so it is no live step.
      states = %{51 => %{step: "review_gate", step_started_at: @step_at}}

      assert [%{column: :review, step: nil, step_started_at: nil, waiting_since: ^requested}] =
               entries([review], states)
    end

    test "a Review task with no review request time waits since its last update" do
      review =
        task(%{
          id: 52,
          column: %{name: "Review"},
          review_requested_at: nil,
          updated_at: ~N[2026-01-01 11:30:00]
        })

      assert [%{waiting_since: ~U[2026-01-01 11:30:00Z]}] = entries([review], %{})
    end

    test "held_refs/3 with no step states keeps today's entries" do
      held = [task(%{id: 61}), task(%{id: 62, identifier: "W2", column: %{name: "Review"}})]

      built = entries(held)

      assert built == entries(held, nil, nil)

      for entry <- built do
        assert entry |> Map.keys() |> Enum.sort() ==
                 [:board_id, :claimed_at, :column, :id, :identifier, :parent_id, :title, :via]
      end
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
