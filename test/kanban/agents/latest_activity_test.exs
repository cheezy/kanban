defmodule Kanban.Agents.LatestActivityTest do
  @moduledoc "The pure merge and add of the wall's Latest activity list (W3340)."
  use ExUnit.Case, async: true

  alias Kanban.Agents
  alias Kanban.Agents.LatestActivity

  @base ~U[2026-12-22 12:00:00.000000Z]
  @agent "Claude Opus 5.6"

  defp at(seconds), do: DateTime.add(@base, round(seconds * 1000), :millisecond)

  # A row of AgentActivity.list_latest/2.
  defp row(id, seconds, attrs \\ %{}) do
    Map.merge(
      %{
        id: id,
        task_id: 1,
        identifier: "W1",
        title: "Task 1",
        claimed_by_agent: @agent,
        assigned_to_id: 7,
        agent_name: @agent,
        owner_id: 7,
        step: "planner",
        state: "started",
        attempt: nil,
        duration_ms: nil,
        reason_code: nil,
        failed_command: nil,
        source: "live",
        occurred_at: at(seconds)
      },
      attrs
    )
  end

  # The same event as a broadcast: the row's fields, and the task's claimer.
  defp payload(id, seconds, attrs \\ %{}) do
    id
    |> row(seconds)
    |> Map.merge(%{name: "Claimer", owner_key: "9", board_id: 3, reason: "why", signal: nil})
    |> Map.merge(attrs)
  end

  defp outcome(id, seconds, source, attrs \\ %{}) do
    payload(
      id,
      seconds,
      Map.merge(%{step: "after_doing", state: "finished", source: source}, attrs)
    )
  end

  # A task in the shape of Agents.fetch_tasks/1, with the fields the list reads.
  defp task(attrs) do
    Map.merge(
      %{
        id: 1,
        identifier: "W1",
        title: "Task 1",
        needs_review: false,
        claimed_at: nil,
        claim_recorded_at: nil,
        review_requested_at: nil,
        completed_at: nil,
        returned_to_doing_at: nil,
        claimed_by_agent: @agent,
        assigned_to: owner(7),
        completed_by_agent: nil,
        completed_by: nil,
        created_by_agent: "Creator"
      },
      Map.new(attrs)
    )
  end

  defp owner(id), do: %{id: id, name: "User #{id}", email: "u#{id}@example.com"}

  defp ids(entries), do: Enum.map(entries, & &1.id)
  defp events(ids), do: Enum.map(ids, &{:event, &1})

  # Every order the items can arrive in.
  defp permutations([]), do: [[]]

  defp permutations(items),
    do: for(i <- items, rest <- permutations(items -- [i]), do: [i | rest])

  defp add_all(payloads, tasks), do: Enum.reduce(payloads, [], &LatestActivity.add(&2, &1, tasks))

  describe "merge/2" do
    test "merge orders stored events and task moments newest first" do
      tasks = [
        task(id: 1, claimed_at: at(0)),
        task(id: 2, claimed_at: at(20), review_requested_at: at(40), needs_review: true),
        task(id: 3, claimed_at: at(5), completed_at: at(50))
      ]

      assert [row(10, 10), row(11, 45)] |> LatestActivity.merge(tasks) |> ids() == [
               {:complete, 3},
               {:event, 11},
               {:review, 2},
               {:claim, 2},
               {:event, 10},
               {:claim, 3},
               {:claim, 1}
             ]
    end

    test "merge caps the list at 10" do
      rows = for n <- 1..8, do: row(n, n)
      tasks = for n <- 9..15, do: task(id: n, claimed_at: at(n))

      entries = LatestActivity.merge(rows, tasks)

      assert LatestActivity.limit() == 10
      assert ids(entries) == Enum.map(15..9//-1, &{:claim, &1}) ++ events(8..6//-1)
    end

    test "merge shows a claim once when a claim event is stored too" do
      claim = row(10, 1, %{step: "claim", state: "finished"})

      assert [claim] |> LatestActivity.merge([task(claimed_at: at(0))]) |> ids() == [{:claim, 1}]
    end

    test "merge shows a completion once when a complete event is stored too" do
      complete = row(10, 9, %{step: "complete", state: "finished"})
      done = task(claimed_at: at(0), completed_at: at(10))

      assert [complete] |> LatestActivity.merge([done]) |> ids() == [{:complete, 1}, {:claim, 1}]
    end

    test "merge of nothing is an empty list" do
      assert LatestActivity.merge([], []) == []
    end

    test "a skipped step is not listed" do
      assert LatestActivity.merge([row(10, 1, %{state: "skipped"})], []) == []
    end

    test "a failed step that is not a hook is listed" do
      assert [%{step: "planner", state: "failed"}] =
               LatestActivity.merge([row(10, 1, %{state: "failed"})], [])
    end
  end

  describe "an entry of an event" do
    test "an entry for a failed hook keeps the attempt and the failed command" do
      failed =
        row(10, 1, %{
          step: "after_doing",
          state: "failed",
          attempt: 2,
          duration_ms: 48_000,
          reason_code: "timed_out",
          failed_command: "mix credo --strict"
        })

      assert LatestActivity.merge([failed], []) == [
               %{
                 id: {:event, 10},
                 kind: :event,
                 at: at(1),
                 name: @agent,
                 owner_key: "7",
                 task_id: 1,
                 identifier: "W1",
                 title: "Task 1",
                 step: "after_doing",
                 state: "failed",
                 attempt: 2,
                 duration_ms: 48_000,
                 reason_code: "timed_out",
                 failed_command: "mix credo --strict",
                 source: "live"
               }
             ]
    end

    test "an entry of a subagent names its parent agent" do
      sub = "#{@agent} (stride:task-runner)"
      claimed = task(claimed_at: at(0), claimed_by_agent: sub)

      assert [%{kind: :event, name: @agent}, %{kind: :claim, name: @agent}] =
               LatestActivity.merge([row(10, 1, %{agent_name: sub})], [claimed])
    end

    test "names the agent and owner that sent it, not the task's later claimer" do
      later = %{claimed_by_agent: "Other", assigned_to_id: 8}

      assert [%{name: @agent, owner_key: "7"}] = LatestActivity.merge([row(10, 1, later)], [])
    end

    test "an event with no agent_name names the task's claimer and owner" do
      unnamed = row(10, 1, %{agent_name: nil, owner_id: nil})

      assert [%{name: @agent, owner_key: "7"}] = LatestActivity.merge([unnamed], [])
    end

    test "an event with no agent_name on a task with no claimer is Unknown" do
      unnamed =
        row(10, 1, %{agent_name: nil, owner_id: nil, claimed_by_agent: nil, assigned_to_id: nil})

      assert [%{name: "Unknown", owner_key: "none"}] = LatestActivity.merge([unnamed], [])
    end
  end

  describe "a task moment" do
    test "carries the task and no event fields" do
      assert [entry] = LatestActivity.merge([], [task(claimed_at: at(0))])

      assert %{kind: :claim, task_id: 1, identifier: "W1", title: "Task 1", owner_key: "7"} =
               entry

      event_only = [:step, :state, :attempt, :duration_ms, :reason_code, :failed_command, :source]
      assert entry |> Map.take(event_only) |> Map.values() |> Enum.uniq() == [nil]
    end

    test "a completion that needed no review shows no move to Review" do
      done = task(review_requested_at: at(9), completed_at: at(9))
      assert [] |> LatestActivity.merge([done]) |> ids() == [{:complete, 1}]
    end

    test "an approved task shows its move to Review and its completion" do
      done = task(needs_review: true, review_requested_at: at(5), completed_at: at(9))
      assert [] |> LatestActivity.merge([done]) |> ids() == [{:complete, 1}, {:review, 1}]
    end

    test "a card a person dragged to Review names the agent that claimed it" do
      dragged = task(review_requested_at: at(5))

      assert [%{kind: :review, name: @agent, owner_key: "7"}] =
               LatestActivity.merge([], [dragged])
    end

    # D525: a reopened task keeps review_requested_at, but not its completer.
    test "a move to Review from before the claim is not credited to the claimer" do
      for needs_review <- [true, false] do
        reclaimed =
          task(needs_review: needs_review, review_requested_at: at(5), claimed_at: at(20))

        assert [%{kind: :claim, name: @agent}] = LatestActivity.merge([], [reclaimed])

        submitted = %{reclaimed | review_requested_at: at(20)}
        assert [] |> LatestActivity.merge([submitted]) |> ids() == [{:review, 1}, {:claim, 1}]
      end
    end

    test "a review and a completion name the completer, a claim the claimer" do
      done =
        task(
          needs_review: true,
          claimed_at: at(0),
          review_requested_at: at(5),
          completed_at: at(9),
          completed_by_agent: "Finisher",
          completed_by: owner(8)
        )

      assert [] |> LatestActivity.merge([done]) |> Enum.map(&{&1.kind, &1.name, &1.owner_key}) ==
               [{:complete, "Finisher", "8"}, {:review, "Finisher", "8"}, {:claim, @agent, "7"}]
    end

    test "a claim with no recorded claimer names the completer" do
      done =
        task(
          claimed_at: at(0),
          claimed_by_agent: nil,
          completed_by_agent: "Finisher",
          completed_by: owner(8)
        )

      assert [%{kind: :claim, name: "Finisher", owner_key: "8"}] =
               LatestActivity.merge([], [done])
    end

    test "a task no agent claimed or completed is not listed" do
      moved =
        task(
          claimed_by_agent: nil,
          claimed_at: at(0),
          review_requested_at: at(1),
          completed_at: at(2)
        )

      assert LatestActivity.merge([], [moved]) == []
    end
  end

  describe "add/3" do
    test "add/3 puts a late event in occurred_at order" do
      entries = LatestActivity.merge([row(10, 10), row(12, 30)], [task(claimed_at: at(0))])

      assert entries |> LatestActivity.add(payload(13, 20), []) |> ids() ==
               events([12, 13, 10]) ++ [{:claim, 1}]
    end

    test "add/3 ignores an event already listed" do
      entries = LatestActivity.merge([row(10, 10)], [])
      assert LatestActivity.add(entries, payload(10, 10), []) == entries
    end

    test "gives the entry merge/2 gives for the stored row" do
      assert LatestActivity.add([], payload(10, 10), []) ==
               LatestActivity.merge([row(10, 10)], [])
    end

    test "keeps the cap, dropping the oldest" do
      full = LatestActivity.merge(for(n <- 1..10, do: row(n, n)), [])

      assert full |> LatestActivity.add(payload(11, 11), []) |> ids() == events(11..2//-1)
      assert LatestActivity.add(full, payload(12, 0), []) == full
    end

    test "ignores what merge/2 does not list" do
      for attrs <- [%{state: "skipped"}, %{step: "claim"}, %{step: "complete"}] do
        assert LatestActivity.add([], payload(10, 1, attrs), []) == []
      end
    end

    test "names the goal of a live after_goal outcome" do
      goal = %{step: "after_goal", task_id: 9, identifier: "G9", title: "Ship it"}

      assert [%{task_id: 9, identifier: "G9", title: "Ship it"}] =
               LatestActivity.add([], outcome(10, 1, "result_payload", goal), [])
    end

    test "is what Agents.add_latest_activity/3 calls" do
      assert Agents.add_latest_activity([], payload(10, 1), []) ==
               LatestActivity.add([], payload(10, 1), [])
    end
  end

  describe "two events at the same microsecond" do
    test "keep one order whatever order they arrive in" do
      expected = events([12, 11, 10])

      for order <- [[10, 11, 12], [12, 11, 10], [11, 12, 10]] do
        assert order |> Enum.map(&row(&1, 5)) |> LatestActivity.merge([]) |> ids() == expected
        assert order |> Enum.map(&payload(&1, 5)) |> add_all([]) |> ids() == expected
      end
    end

    test "a completion comes before a move to Review, an event and a claim" do
      done =
        task(
          needs_review: true,
          claimed_at: at(5),
          review_requested_at: at(5),
          completed_at: at(5)
        )

      assert [row(10, 5)] |> LatestActivity.merge([done]) |> ids() ==
               [{:complete, 1}, {:review, 1}, {:event, 10}, {:claim, 1}]
    end
  end

  # A task's own times hold whole seconds and an event's microseconds, and an
  # outcome in a completion's payload is stored after the completion (D508).
  describe "the order around a completion or a move to Review" do
    defp done(attrs \\ []), do: task([claimed_at: at(0), completed_at: at(10)] ++ attrs)

    defp in_review(attrs \\ []),
      do: task([claimed_at: at(0), needs_review: true, review_requested_at: at(10)] ++ attrs)

    defp merged(rows, tasks), do: rows |> LatestActivity.merge(tasks) |> ids()

    test "merge/2 lists a completion above the after_doing outcome from its payload" do
      # Stored in the completion's second, or after it.
      for seconds <- [10.2, 11.4] do
        assert merged([outcome(20, seconds, "result_payload")], [done()]) ==
                 [{:complete, 1}, {:event, 20}, {:claim, 1}]
      end
    end

    test "merge/2 lists a move to Review above the after_doing outcome from its payload" do
      for seconds <- [10.2, 11.4] do
        assert merged([outcome(20, seconds, "result_payload")], [in_review()]) ==
                 [{:review, 1}, {:event, 20}, {:claim, 1}]
      end

      approved = in_review(completed_at: at(30))

      assert merged([outcome(20, 11.4, "result_payload")], [approved]) ==
               [{:complete, 1}, {:review, 1}, {:event, 20}, {:claim, 1}]
    end

    test "merge/2 lists a completion above a live after_doing outcome in the same second" do
      assert merged([outcome(20, 10.8, "live")], [done()]) ==
               [{:complete, 1}, {:event, 20}, {:claim, 1}]

      assert merged([outcome(20, 10.8, "live")], [in_review()]) ==
               [{:review, 1}, {:event, 20}, {:claim, 1}]
    end

    test "merge/2 lists a completion above a live after_doing outcome of a clock that is ahead" do
      assert merged([outcome(20, 40, "live")], [done()]) ==
               [{:complete, 1}, {:event, 20}, {:claim, 1}]

      # A later claim's is not from this round.
      assert merged([outcome(20, 40, "live")], [done(claimed_at: at(30))]) ==
               [{:event, 20}, {:claim, 1}, {:complete, 1}]
    end

    test "merge/2 keeps a live after_doing outcome of a later second above a move to Review" do
      assert merged([outcome(20, 12, "live")], [in_review()]) ==
               [{:event, 20}, {:review, 1}, {:claim, 1}]
    end

    test "merge/2 lists a claim above what other tasks did earlier in its second" do
      claimed = &task([id: 2, claimed_at: at(10), claim_recorded_at: at(10.7)] ++ &1)

      rows = [
        outcome(20, 10.2, "result_payload"),
        outcome(21, 10.8, "result_payload", %{task_id: 2, step: "before_doing"}),
        row(22, 10.6, %{task_id: 3}),
        row(23, 10.75, %{task_id: 3})
      ]

      assert merged(rows, [done(), claimed.([])]) ==
               [{:event, 21}, {:event, 23}, {:claim, 2}, {:event, 22}] ++
                 [{:complete, 1}, {:event, 20}, {:claim, 1}]

      # A claim older than the history's latest keeps its own second.
      later = claimed.(claim_recorded_at: at(12.5))
      assert merged([row(22, 10.6, %{task_id: 3})], [later]) == [{:event, 22}, {:claim, 2}]
    end

    test "merge/2 keeps a claim below the task's own completion in the same second" do
      quick = &task([claimed_at: at(10), claim_recorded_at: at(10.3)] ++ &1)
      rows = [outcome(20, 10.6, "result_payload")]

      assert merged(rows, [quick.(completed_at: at(10))]) ==
               [{:complete, 1}, {:event, 20}, {:claim, 1}]

      assert merged(rows, [quick.(needs_review: true, review_requested_at: at(10))]) ==
               [{:review, 1}, {:event, 20}, {:claim, 1}]
    end

    test "merge/2 lists a completion above a move to Review stamped a second ahead" do
      # Two review rounds and the approval in one second.
      twice =
        in_review(
          review_requested_at: at(11),
          returned_to_doing_at: at(10.4),
          completed_at: at(10)
        )

      rows = [
        outcome(20, 10.2, "result_payload"),
        outcome(21, 10.6, "result_payload"),
        outcome(22, 10.7, "result_payload", %{step: "before_review"}),
        outcome(23, 10.9, "result_payload", %{step: "after_review"})
      ]

      assert merged(rows, [twice]) ==
               [{:event, 23}, {:complete, 1}, {:review, 1}] ++
                 events([22, 21, 20]) ++ [{:claim, 1}]
    end

    test "merge/2 keeps the order of the steps that ran in the completion's second" do
      rows = [
        row(24, 10.1, %{step: "reviewer", state: "finished"}),
        outcome(21, 10.2, "live", %{state: "started", attempt: 1}),
        outcome(23, 10.4, "live", %{state: "failed", attempt: 1}),
        outcome(22, 10.6, "live", %{attempt: 2})
      ]

      assert merged(rows, [done()]) ==
               [{:complete, 1}] ++ events([22, 23, 21, 24]) ++ [{:claim, 1}]
    end

    test "merge/2 keeps an after_review or after_goal outcome above the completion it follows" do
      for source <- ["live", "result_payload"], seconds <- [10.3, 11.4] do
        review = outcome(20, seconds, source, %{step: "after_review"})
        assert merged([review], [done()]) == [{:event, 20}, {:complete, 1}, {:claim, 1}]
      end

      # Stored on the goal, which is not a loaded task.
      goal = outcome(20, 10.3, "result_payload", %{step: "after_goal", task_id: 9})
      assert merged([goal], [done()]) == [{:event, 20}, {:complete, 1}, {:claim, 1}]
    end

    test "merge/2 lists before_review by its source: a payload's ran before, a live one after" do
      before_review = &outcome(21, &1, &2, %{step: "before_review"})
      after_doing = outcome(20, 10.2, "result_payload")

      assert merged([after_doing, before_review.(10.3, "result_payload")], [done()]) ==
               [{:complete, 1}, {:event, 21}, {:event, 20}, {:claim, 1}]

      assert merged([after_doing, before_review.(10.3, "live")], [done()]) ==
               [{:event, 21}, {:complete, 1}, {:event, 20}, {:claim, 1}]
    end

    test "merge/2 keeps a later claim's events above an earlier completion" do
      again = done(claimed_at: at(20))

      rows = [
        outcome(20, 10.4, "result_payload"),
        outcome(21, 20.5, "result_payload", %{step: "before_doing"}),
        outcome(22, 30, "live"),
        outcome(23, 31, "result_payload")
      ]

      assert merged(rows, [again]) ==
               events([23, 22, 21]) ++ [{:claim, 1}, {:complete, 1}, {:event, 20}]
    end

    test "merge/2 keeps a later claim's events above an earlier move to Review" do
      # Only the completer is named for a move from before the claim (D525).
      again = in_review(claimed_at: at(20), completed_by_agent: @agent, completed_by: owner(7))
      rows = [outcome(20, 11.4, "result_payload"), outcome(21, 30, "result_payload")]

      assert merged(rows, [again]) == [{:event, 21}, {:claim, 1}, {:review, 1}, {:event, 20}]
    end

    test "merge/2 keeps the events after a request for changes above the earlier move to Review" do
      returned = in_review(returned_to_doing_at: at(20.5))

      rows = [
        outcome(20, 11.4, "result_payload"),
        outcome(21, 30, "live"),
        outcome(22, 31, "result_payload")
      ]

      assert merged(rows, [returned]) ==
               events([22, 21]) ++ [{:review, 1}, {:event, 20}, {:claim, 1}]
    end

    test "merge/2 leaves the order of other tasks' entries as their times give it" do
      other = &row(&1, &2, %{task_id: 2})

      rows = [
        other.(30, 10.1),
        other.(31, 10.5),
        other.(32, 12),
        outcome(20, 11, "result_payload")
      ]

      tasks = [done(), task(id: 2, claimed_at: at(11)), task(id: 3, completed_at: at(9))]

      assert rows |> merged(tasks) |> List.delete({:event, 20}) ==
               [{:event, 32}, {:claim, 2}, {:event, 31}, {:event, 30}] ++
                 [{:complete, 1}, {:complete, 3}, {:claim, 1}]
    end

    test "merge/2 keeps the order of a task with no completion and no move to Review" do
      rows = [
        outcome(20, 10.35, "result_payload"),
        outcome(21, 10.4, "live", %{state: "started"}),
        row(22, 10.3)
      ]

      assert merged(rows, [task(claimed_at: at(0))]) == events([21, 20, 22]) ++ [{:claim, 1}]
    end

    test "merge/2 does not raise for an after_doing outcome whose task is not loaded" do
      gone = outcome(20, 10.2, "result_payload", %{task_id: 9})

      assert merged([gone], []) == events([20])
      assert merged([gone], [done()]) == [{:event, 20}, {:complete, 1}, {:claim, 1}]
      assert [] |> LatestActivity.add(gone, [done()]) |> ids() == events([20])
    end

    test "at the cap, the completion is kept before the after_doing outcome it follows" do
      newer = for n <- 1..9, do: row(n, 20 + n, %{task_id: 2})
      rows = [outcome(20, 11.4, "result_payload") | newer]
      expected = events(9..1//-1) ++ [{:complete, 1}]

      assert merged(rows, [done()]) == expected

      # The same with the outcome arriving last, on a list that holds the rest.
      full = LatestActivity.merge(newer, [done()])
      assert full |> LatestActivity.add(hd(rows), [done()]) |> ids() == expected
    end

    test "add/3 and merge/2 give the same order for the same events in any arrival order" do
      sent = [
        row(20, 10.1, %{step: "reviewer", state: "finished"}),
        outcome(21, 10.2, "live"),
        outcome(22, 10.3, "live", %{step: "before_review"}),
        outcome(23, 11.4, "result_payload", %{step: "after_review"}),
        outcome(24, 11.2, "result_payload", %{task_id: 2})
      ]

      tasks = [done(), in_review(id: 2), task(id: 3, claimed_at: at(10))]
      expected = LatestActivity.merge(sent, tasks)

      assert ids(expected) ==
               [{:event, 23}, {:event, 22}, {:complete, 1}, {:review, 2}] ++
                 events([24, 21, 20]) ++ [{:claim, 3}, {:claim, 2}, {:claim, 1}]

      for order <- permutations(sent) do
        assert LatestActivity.merge(order, tasks) == expected

        assert Enum.reduce(
                 order,
                 LatestActivity.merge([], tasks),
                 &LatestActivity.add(&2, &1, tasks)
               ) ==
                 expected
      end
    end

    test "merge/2 keeps the time and the fields of a reordered entry" do
      sent = outcome(20, 11.4, "result_payload", %{duration_ms: 48_000})

      assert [%{kind: :complete}, moved, %{kind: :claim}] = LatestActivity.merge([sent], [done()])
      assert [moved] == LatestActivity.merge([sent], [])
      assert %{at: at, duration_ms: 48_000, source: "result_payload"} = moved
      assert at == at(11.4)
    end
  end

  describe "result-payload and live outcomes of the same hook" do
    test "are one entry, the live one, in either order" do
      result = outcome(10, 5, "result_payload")
      live = outcome(11, 6, "live")

      for tasks <- [[], [task(claimed_at: nil)], [task(claimed_at: at(0))]],
          order <- [[result, live], [live, result]] do
        assert order |> add_all(tasks) |> ids() == events([11])
      end
    end

    test "both stay when one is from an earlier claim" do
      tasks = [task(claimed_at: at(10))]

      assert [outcome(10, 5, "result_payload"), outcome(11, 15, "live")]
             |> add_all(tasks)
             |> ids() == events([11, 10])

      assert [outcome(10, 5, "live"), outcome(11, 15, "result_payload")]
             |> add_all(tasks)
             |> ids() == events([11, 10])
    end

    test "both stay when one is from before the task was sent back to Doing" do
      tasks = [task(claimed_at: at(0), returned_to_doing_at: at(10))]

      for {first, second} <- [{"result_payload", "live"}, {"live", "result_payload"}] do
        assert [outcome(10, 5, first), outcome(11, 15, second)] |> add_all(tasks) |> ids() ==
                 events([11, 10])
      end
    end

    test "are one entry for a before_review that ends after the return" do
      tasks = [task(claimed_at: at(0), returned_to_doing_at: at(10))]
      hook = %{step: "before_review"}

      assert [outcome(10, 5, "result_payload", hook), outcome(11, 15, "live", hook)]
             |> add_all(tasks)
             |> ids() == events([11])
    end

    test "are one entry when the agent's clock puts the live one before the claim" do
      tasks = [task(claimed_at: at(10))]

      assert [outcome(10, 12, "result_payload"), outcome(11, 9, "live")]
             |> add_all(tasks)
             |> ids() == events([11])
    end

    test "both stay for another task, another hook, or a live start" do
      result = outcome(10, 5, "result_payload")

      for attrs <- [%{task_id: 2}, %{step: "before_review"}, %{state: "started"}] do
        assert [result, outcome(11, 6, "live", attrs)] |> add_all([]) |> ids() ==
                 events([11, 10])
      end
    end

    test "two live attempts both stay" do
      attempts = [
        outcome(10, 5, "live", %{attempt: 1, state: "failed"}),
        outcome(11, 6, "live", %{attempt: 2})
      ]

      assert attempts |> add_all([]) |> ids() == events([11, 10])
    end
  end
end
