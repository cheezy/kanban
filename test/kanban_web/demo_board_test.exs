defmodule KanbanWeb.DemoBoardTest do
  use ExUnit.Case, async: true

  alias KanbanWeb.DemoBoard

  @tasks ~w(W21 W22 W23 W24 W25 W26)

  defp all_cards(board), do: board.columns |> Map.values() |> List.flatten()

  defp column_of(board, card),
    do: Enum.find(DemoBoard.columns(), &(card in board.columns[&1]))

  describe "the boards before and after the upload" do
    test "the board under the intro is empty in every column" do
      board = DemoBoard.initial_board()

      assert Map.keys(board.columns) |> Enum.sort() == Enum.sort(DemoBoard.columns())
      assert all_cards(board) == []
      assert board.agents == %{}
      assert board.needs_review == []
    end

    test "new/0 starts on the empty board with an empty feed" do
      assert DemoBoard.new() == %{index: 0, board: DemoBoard.initial_board(), events: []}
    end

    test "the upload puts the goal and its six tasks in Backlog, each exactly once" do
      board = DemoBoard.uploaded_board()

      assert board.columns.backlog == ["G20" | @tasks]
      assert all_cards(board) == board.columns.backlog
      assert Map.keys(board.columns) |> Enum.sort() == Enum.sort(DemoBoard.columns())
      assert board.agents == %{}
    end

    test "upload/1 gives the uploaded board, ready for the first move" do
      assert DemoBoard.upload(DemoBoard.new()) ==
               %{index: 0, board: DemoBoard.uploaded_board(), events: []}
    end
  end

  describe "mark_for_review/1" do
    test "puts the review pill on the third and fifth tasks only" do
      replay = DemoBoard.new() |> DemoBoard.upload() |> DemoBoard.mark_for_review()

      assert replay.board.needs_review == ["W23", "W25"]
      assert Enum.at(@tasks, 2) == "W23" and Enum.at(@tasks, 4) == "W25"

      flags =
        replay.board
        |> DemoBoard.cards_in(:backlog)
        |> tl()
        |> Map.new(&{&1.identifier, &1.needs_review})

      assert flags == %{
               "W21" => false,
               "W22" => false,
               "W23" => true,
               "W24" => false,
               "W25" => true,
               "W26" => false
             }
    end

    test "leaves the cards where they are" do
      uploaded = DemoBoard.upload(DemoBoard.new())
      marked = DemoBoard.mark_for_review(uploaded)

      assert marked.board.columns == uploaded.board.columns
      assert marked.index == uploaded.index and marked.events == uploaded.events
    end

    test "no task needs a review before the team marks them" do
      assert DemoBoard.uploaded_board().needs_review == []

      refute DemoBoard.uploaded_board()
             |> DemoBoard.cards_in(:backlog)
             |> tl()
             |> Enum.any?(& &1.needs_review)
    end

    test "a move keeps the marks" do
      %{board: board} = DemoBoard.new() |> DemoBoard.upload() |> DemoBoard.mark_for_review()
      moved = DemoBoard.apply_step(board, %{card: "W23", agent: :claude, to: :ready})

      assert moved.needs_review == ["W23", "W25"]
    end
  end

  describe "promote/1" do
    test "moves the goal and its tasks from Backlog to Ready, in order" do
      ready = DemoBoard.new() |> DemoBoard.upload() |> DemoBoard.promote()

      assert ready.board.columns.backlog == []
      assert ready.board.columns.ready == ["G20" | @tasks]
      assert DemoBoard.goal_column(ready.board.columns, "G20") == :ready
      assert DemoBoard.task_count(ready.board, :ready) == 6

      assert DemoBoard.goal_flow(ready.board, "G20") ==
               %{backlog: 0, ready: 6, doing: 0, review: 0, done: 0, total: 6}
    end

    test "keeps the review pills, the agents and the feed" do
      marked = DemoBoard.new() |> DemoBoard.upload() |> DemoBoard.mark_for_review()
      ready = DemoBoard.promote(marked)

      assert ready.board.needs_review == ["W23", "W25"]
      assert ready.index == marked.index and ready.events == marked.events

      assert ready.board
             |> DemoBoard.cards_in(:ready)
             |> Enum.filter(& &1[:needs_review])
             |> Enum.map(& &1.identifier) ==
               ["W23", "W25"]
    end

    test "on the empty board changes nothing" do
      assert DemoBoard.promote(DemoBoard.new()) == DemoBoard.new()
    end
  end

  describe "the script" do
    defp ready_replay,
      do:
        DemoBoard.new()
        |> DemoBoard.upload()
        |> DemoBoard.mark_for_review()
        |> DemoBoard.promote()

    defp play(replay, moves),
      do: Enum.reduce(1..moves//1, replay, fn _, r -> DemoBoard.advance(r) end)

    test "every move names a known card, agent, column, hook and result" do
      cards = all_cards(DemoBoard.uploaded_board())

      for step <- DemoBoard.script() do
        assert step.card in cards and step.card != "G20"
        assert step.to in DemoBoard.columns()
        assert %{kind: kind} = DemoBoard.agent(step.agent)
        assert kind == if(step.event == :accept, do: :human, else: :agent)
        assert step.result in [:passed, :failed]
        assert step.hook in ["before_doing", "after_doing", "after_review"]
        refute Map.has_key?(step, :message)

        for message <- Map.get(step, :messages, []) do
          assert message in [
                   :before_doing,
                   :after_doing,
                   :exploratory_testing,
                   :security_review,
                   :review_waits,
                   :after_goal
                 ]

          assert KanbanWeb.DemoBoardLive.message_text(message) != ""
        end

        assert Map.get(step, :hold) in [nil, true]
      end
    end

    test "two agents claim W21 then W22, and both go from Doing straight to Done" do
      assert [
               %{card: "W21", agent: :claude, event: :claim, to: :doing},
               %{card: "W22", agent: :codex, event: :claim, to: :doing},
               %{card: "W21", agent: :claude, event: :finish, to: :done},
               %{card: "W22", agent: :codex, event: :finish, to: :done} | _
             ] = DemoBoard.script()

      for card <- ~w(W21 W22) do
        columns = for step <- DemoBoard.script(), step.card == card, do: step.to
        assert columns == [:doing, :done]
      end
    end

    test "the tasks that need review pause in Review until Alex accepts them" do
      for card <- ~w(W23 W25) do
        moves = for step <- DemoBoard.script(), step.card == card, do: {step.agent, step.to}

        assert moves == [
                 {elem(hd(moves), 0), :doing},
                 {elem(hd(moves), 0), :review},
                 {:alex, :done}
               ]

        [into_review] =
          for step <- DemoBoard.script(), step.card == card, step.to == :review, do: step

        assert into_review.hold
      end

      # Only a person accepts, and only a task that needs a review.
      for step <- DemoBoard.script(), step.event == :accept do
        assert step.card in ~w(W23 W25)
        assert step.agent == :alex
      end

      for step <- DemoBoard.script(), step.to == :review, do: assert(step.card in ~w(W23 W25))
    end

    test "the agents claim the tasks in order, W21 to W26, taking turns" do
      claims = for step <- DemoBoard.script(), step.event == :claim, do: {step.card, step.agent}

      assert claims == [
               {"W21", :claude},
               {"W22", :codex},
               {"W23", :claude},
               {"W24", :codex},
               {"W25", :claude},
               {"W26", :codex}
             ]
    end

    test "the tasks with no review go from Doing straight to Done" do
      for card <- ~w(W21 W22 W24 W26) do
        assert for(step <- DemoBoard.script(), step.card == card, do: step.to) == [:doing, :done]
      end
    end

    test "the first two claims, the first move into Review and the last move bring up messages" do
      script = DemoBoard.script()
      with_messages = Enum.filter(script, &Map.has_key?(&1, :messages))
      [first_claim, second_claim | _] = script
      first_review = Enum.find(script, &(&1.to == :review))
      last = List.last(script)

      assert with_messages == [first_claim, second_claim, first_review, last]
      assert first_claim.card == "W21" and first_claim.messages == [:before_doing]
      assert first_claim.hook == "before_doing"
      assert first_review.card == "W23" and first_review.messages == [:review_waits]
    end

    test "the after_goal message comes with the move that finishes the goal" do
      script = DemoBoard.script()
      last = List.last(script)
      before_last = play(ready_replay(), length(script) - 1)
      final = DemoBoard.advance(before_last)

      assert last.messages == [:after_goal]
      refute DemoBoard.goal_column(before_last.board.columns, "G20") == :done
      assert DemoBoard.goal_column(final.board.columns, "G20") == :done
    end

    test "the three quality messages come just before the first task moves to Done" do
      script = DemoBoard.script()
      first_done = Enum.find_index(script, &(&1.to == :done))
      before = Enum.at(script, first_done - 1)

      assert Enum.at(script, first_done).card == "W21"
      assert before.messages == [:after_doing, :exploratory_testing, :security_review]
      assert Enum.at(script, first_done).hook == "after_doing"
    end

    test "after every move the board holds each card exactly once" do
      count = length(DemoBoard.script())

      Enum.reduce(1..count, ready_replay(), fn _, replay ->
        next = DemoBoard.advance(replay)
        cards = all_cards(next.board)
        assert Enum.sort(cards) == Enum.sort(Enum.uniq(cards))
        assert length(cards) == 7
        next
      end)
    end

    test "the last move leaves every task in Done, and the goal with them" do
      final = play(ready_replay(), length(DemoBoard.script()))

      assert DemoBoard.finished?(final)
      assert Enum.sort(final.board.columns.done) == Enum.sort(["G20" | @tasks])
      assert hd(final.board.columns.done) == "G20"

      for column <- [:backlog, :ready, :doing, :review],
          do: assert(final.board.columns[column] == [])

      assert final.board.needs_review == ["W23", "W25"]

      assert DemoBoard.goal_flow(final.board, "G20") ==
               %{backlog: 0, ready: 0, doing: 0, review: 0, done: 6, total: 6}
    end

    test "a task Alex accepts keeps its agent as the completer" do
      final = play(ready_replay(), length(DemoBoard.script()))

      done =
        final.board
        |> DemoBoard.cards_in(:done)
        |> tl()
        |> Map.new(&{&1.identifier, &1.completed_by.name})

      assert done == %{
               "W21" => "Claude",
               "W22" => "Codex",
               "W23" => "Claude",
               "W24" => "Codex",
               "W25" => "Claude",
               "W26" => "Codex"
             }

      refute Map.has_key?(final.board.agents, :alex)
      refute :alex in Map.values(final.board.agents)
    end

    test "after the last move the board holds: advance/1 changes nothing" do
      final = play(ready_replay(), length(DemoBoard.script()))

      assert DemoBoard.advance(final) == final
      refute DemoBoard.finished?(ready_replay())
    end

    test "the feed keeps the four latest moves, newest first" do
      replay = play(ready_replay(), 6)

      assert Enum.map(replay.events, &{&1.card, &1.event}) ==
               [{"W24", :claim}, {"W23", :claim}, {"W22", :finish}, {"W21", :finish}]
    end

    test "an agent shows as the claimant in Doing and the completer in Done and Review" do
      board = play(ready_replay(), 7).board

      assert [%{identifier: "W24", claimed_by: %{name: "Codex"}, completed_by: nil}] =
               DemoBoard.cards_in(board, :doing)

      assert [%{identifier: "W23", claimed_by: nil, completed_by: %{name: "Claude"}} = w23] =
               DemoBoard.cards_in(board, :review)

      assert w23.files_changed_count == 2
      assert w23.needs_review

      done = board |> DemoBoard.cards_in(:done) |> Map.new(&{&1.identifier, &1.completed_by.name})
      assert done == %{"W21" => "Claude", "W22" => "Codex"}
    end

    test "every column keeps its cards in task order, the goal first" do
      Enum.reduce(DemoBoard.script(), ready_replay(), fn _, replay ->
        next = DemoBoard.advance(replay)

        for {column, cards} <- next.board.columns do
          assert cards == Enum.filter(DemoBoard.card_order(), &(&1 in cards)),
                 "#{column}: #{inspect(cards)}"
        end

        next
      end)
    end

    test "W24 finishes before W23 is accepted, yet sits below W23 in Done" do
      board = play(ready_replay(), 9).board

      assert board.columns.done == ~w(W21 W22 W23 W24)
    end
  end

  describe "apply_step/2" do
    test "moves the card to the head of the target column and records the agent" do
      board =
        DemoBoard.apply_step(DemoBoard.uploaded_board(), %{
          card: "W21",
          agent: :claude,
          to: :ready
        })

      assert board.columns.ready == ["W21"]
      refute "W21" in board.columns.backlog
      assert board.agents["W21"] == :claude
    end

    test "leaves a card in place when the step's column is the one it is in" do
      board = DemoBoard.uploaded_board()
      after_step = DemoBoard.apply_step(board, %{card: "W23", agent: :codex, to: :backlog})

      assert after_step.columns == board.columns
    end
  end

  describe "the goal" do
    test "sits at the head of Backlog with none of its six tasks started" do
      board = DemoBoard.uploaded_board()

      assert column_of(board, "G20") == :backlog
      assert DemoBoard.goal_column(board.columns, "G20") == :backlog

      assert DemoBoard.goal_flow(board, "G20") ==
               %{backlog: 6, ready: 0, doing: 0, review: 0, done: 0, total: 6}
    end

    test "stays in Backlog while any task is there, and follows the last one out" do
      board =
        Enum.reduce(@tasks, DemoBoard.uploaded_board(), fn task, board ->
          assert column_of(board, "G20") == :backlog
          DemoBoard.apply_step(board, %{card: task, agent: :claude, to: :ready})
        end)

      assert column_of(board, "G20") == :ready
      assert hd(board.columns.ready) == "G20"
      refute "G20" in board.columns.backlog
    end

    test "goals/1 lists no goal before the upload" do
      assert DemoBoard.goals(DemoBoard.initial_board()) == []
    end

    test "goals/1 gives the strip a promoted goal with a translated name" do
      assert [%{identifier: "G20", promoted: true, name: name, flow: flow}] =
               DemoBoard.goals(DemoBoard.uploaded_board())

      assert name == "Send board updates to Slack"
      assert flow.backlog == 6 and flow.total == 6

      Gettext.with_locale(KanbanWeb.Gettext, "de", fn ->
        assert [%{name: translated}] = DemoBoard.goals(DemoBoard.uploaded_board())
        refute translated == name
      end)
    end

    test "the goal card carries its children's progress" do
      assert [goal | tasks] = DemoBoard.cards_in(DemoBoard.uploaded_board(), :backlog)

      assert %{identifier: "G20", type: :goal, promoted: true, priority: :high} = goal
      assert goal.children == %{done: 0, review: 0, doing: 0, ready: 0, total: 6}
      assert Enum.map(tasks, & &1.identifier) == @tasks
    end

    test "every task carries the goal's chip and only its author" do
      tasks = DemoBoard.uploaded_board() |> DemoBoard.cards_in(:backlog) |> tl()

      for task <- tasks do
        assert %{type: :work, author: %{kind: :human}, claimed_by: nil, completed_by: nil} = task
        assert %{identifier: "G20", short: "Send board updates to Slack"} = task.goal
        assert task.files_changed_count == nil
      end
    end

    test "task_count/2 counts the six tasks in Backlog and leaves out the goal" do
      board = DemoBoard.uploaded_board()

      assert DemoBoard.task_count(board, :backlog) == 6
      assert DemoBoard.task_count(DemoBoard.initial_board(), :backlog) == 0
    end
  end

  describe "text" do
    test "every column and card has a name" do
      for column <- DemoBoard.columns(), do: assert(DemoBoard.column_name(column) != "")

      titles = DemoBoard.uploaded_board() |> all_cards() |> Enum.map(&DemoBoard.card_title/1)
      assert Enum.all?(titles, &(&1 != ""))
      assert length(Enum.uniq(titles)) == 7
    end

    test "every card title is translated in every locale" do
      english = DemoBoard.uploaded_board() |> all_cards() |> Enum.map(&DemoBoard.card_title/1)

      for locale <- ~w(de es fr ja pt zh) do
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          for {card, english_title} <-
                Enum.zip(all_cards(DemoBoard.uploaded_board()), english) do
            refute DemoBoard.card_title(card) == english_title, "#{locale}: #{card}"
          end
        end)
      end
    end

    test "each event kind reads differently and names the developer, agent and card" do
      sentences =
        for event <- [:claim, :submit, :finish, :accept, :hook_failed],
            do: DemoBoard.describe(%{event: event, card: "W21", agent: :claude})

      assert length(Enum.uniq(sentences)) == 5
      assert Enum.all?(sentences, &(&1 =~ "W21" and &1 =~ "Priya / Claude"))
    end

    test "the feed names each agent with its developer, and a person by name" do
      assert DemoBoard.actor_label(:claude) == "Priya / Claude"
      assert DemoBoard.actor_label(:codex) == "Marco / Codex"
      assert DemoBoard.actor_label(:alex) == "Alex"

      assert DemoBoard.describe(%{event: :claim, card: "W22", agent: :codex}) ==
               "Marco / Codex claimed W22"

      assert DemoBoard.describe(%{event: :accept, card: "W23", agent: :alex}) ==
               "Alex accepted W23"
    end

    test "every move in the script reads with its actor's label" do
      for step <- DemoBoard.script() do
        assert DemoBoard.describe(step) =~ DemoBoard.actor_label(step.agent)
      end
    end

    test "the accept sentence is translated" do
      for locale <- ~w(de es fr ja pt zh) do
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          sentence = DemoBoard.describe(%{event: :accept, card: "W23", agent: :alex})
          refute sentence == "Alex accepted W23", locale
          assert sentence =~ "Alex" and sentence =~ "W23"
        end)
      end
    end

    test "hook results are labelled" do
      assert DemoBoard.result_label(:passed) == "passed"
      assert DemoBoard.result_label(:failed) == "failed"
    end

    test "an absent agent is nil" do
      assert DemoBoard.agent(nil) == nil
    end

    test "every locale gives the five columns five distinct names" do
      for locale <- ~w(de en es fr ja pt zh) do
        names =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            Enum.map(DemoBoard.columns(), &DemoBoard.column_name/1)
          end)

        assert length(Enum.uniq(names)) == 5, "#{locale}: #{inspect(names)}"
        if locale not in ~w(en de fr), do: refute("Ready" in names, locale)
      end
    end
  end
end
