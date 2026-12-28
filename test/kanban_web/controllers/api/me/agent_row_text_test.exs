defmodule KanbanWeb.API.Me.AgentRowTextTest do
  @moduledoc """
  Unit tests for `KanbanWeb.API.Me.AgentRowText`, the state in front of a task's title
  for the app versions that show nothing else of it (W3413).
  """
  use ExUnit.Case, async: true

  alias Kanban.Agents.Agent
  alias KanbanWeb.API.Me.AgentRowText

  @claimed ~U[2026-06-01 09:00:00Z]
  @failing "mix test --secret hunter2"

  # A task in Doing as the roster of a live agent has it.
  defp doing(id, fields) do
    Map.merge(
      %{
        id: id,
        identifier: "W#{id}",
        title: "Task #{id}",
        column: :doing,
        claimed_at: @claimed,
        step: nil,
        step_started_at: nil,
        waiting_since: nil,
        live_reporting: true,
        signal: :active,
        failed: false,
        stuck: false,
        last_hook_outcome: nil,
        user_wait: nil
      },
      fields
    )
  end

  defp waiting(kind),
    do: %{signal: :waiting_for_you, user_wait: %{kind: kind, started_at: @claimed}}

  defp failed(hook) do
    %{
      failed: true,
      signal: :failed,
      last_hook_outcome: %{hook: hook, state: "failed", attempt: 1, failed_command: @failing}
    }
  end

  defp legacy(fields \\ %{}), do: Map.merge(%{live_reporting: false, signal: nil}, fields)

  defp agent([]), do: %Agent{name: "Claude", owner_key: "7", status: :idle}

  defp agent([first | _] = tasks) do
    %Agent{
      name: "Claude",
      owner_key: "7",
      status: :working,
      current_task: Map.take(first, [:identifier, :title, :claimed_at]),
      current_tasks: tasks
    }
  end

  # The agent's owner, unless another user is given.
  defp reader(locale \\ "en", user_id \\ 7), do: %{locale: locale, user_id: user_id}

  defp title(tasks, locale \\ "en", user_id \\ 7) do
    tasks
    |> agent()
    |> AgentRowText.current_task(reader(locale, user_id))
    |> Map.fetch!(:title)
  end

  describe "current_task/2" do
    for {step, label} <- [
          {"claim", "Claimed"},
          {"before_doing", "before_doing"},
          {"explorer", "Exploring"},
          {"planner", "Planning"},
          {"implementation", "Implementing"},
          {"reviewer", "Reviewing"},
          {"after_doing", "after_doing"},
          {"complete", "Completing"},
          {"before_review", "before_review"},
          {"review_gate", "Review gate"}
        ] do
      test "each known step gives its label in front of the title: #{step}" do
        assert title([doing(1, %{step: unquote(step)})]) == unquote("#{label} · Task 1")
      end
    end

    test "the identifier is the task's own" do
      assert [doing(1, %{step: "planner"})] |> agent() |> AgentRowText.current_task(reader()) ==
               %{identifier: "W1", title: "Planning · Task 1"}
    end

    test "a wait for permission and a wait with a question each give their own text" do
      assert title([doing(1, waiting(:permission))]) == "Needs your permission · Task 1"
      assert title([doing(1, waiting(:question))]) == "Has a question for you · Task 1"
    end

    test "another person's waiting agent does not ask the reader to answer" do
      assert title([doing(1, waiting(:permission))], "en", 8) == "Needs permission · Task 1"
      assert title([doing(1, waiting(:question))], "en", 8) == "Asked a question · Task 1"
      assert title([doing(1, waiting(:other))], "en", 8) == "Task 1"
    end

    test "an agent with no owner does not ask the reader to answer" do
      agent = %{agent([doing(1, waiting(:permission))]) | owner_key: "none"}

      assert %{title: "Needs permission · Task 1"} = AgentRowText.current_task(agent, reader())
    end

    test "a wait of another kind says that the agent waits" do
      assert title([doing(1, waiting(:other))]) == "Waiting for you · Task 1"
    end

    test "a failed hook names the hook and never the command" do
      assert title([doing(1, failed("after_doing"))]) == "after_doing failed · Task 1"
    end

    test "a Silent task says so, whatever its step" do
      assert title([doing(1, %{signal: :silent, stuck: true, step: "implementation"})]) ==
               "Silent · Task 1"
    end

    test "a waiting agent whose hook also failed shows the wait" do
      both = "after_doing" |> failed() |> Map.merge(waiting(:question))

      assert title([doing(1, both)]) == "Has a question for you · Task 1"
    end

    test "an agent with three Doing tasks shows the most urgent and '+2 more'" do
      tasks = [
        doing(1, %{step: "implementation"}),
        doing(2, failed("before_doing")),
        doing(3, %{signal: :silent, stuck: true})
      ]

      assert tasks |> agent() |> AgentRowText.current_task(reader()) ==
               %{identifier: "W2", title: "before_doing failed · Task 2 · +2 more"}
    end

    test "a task in Review is neither shown nor counted" do
      tasks = [
        doing(1, %{step: "planner"}),
        doing(2, %{column: :review, waiting_since: @claimed, awaiting_review: true})
      ]

      assert title(tasks) == "Planning · Task 1"
    end

    test "a legacy agent keeps its current task as it is" do
      tasks = [doing(1, legacy()), doing(2, legacy(%{stuck: true}))]
      agent = agent(tasks)

      assert AgentRowText.current_task(agent, reader()) == agent.current_task
    end

    test "a legacy agent whose hook failed keeps the plain title" do
      failed = "before_doing" |> failed() |> Map.merge(legacy())

      assert title([doing(1, failed)]) == "Task 1"
    end

    test "a stuck task that sent a step and no heartbeat keeps the plain title" do
      assert title([doing(1, %{step: "planner", signal: nil, stuck: true})]) == "Task 1"
    end

    # The app's pill says Stuck here, as the Silent task sets it.
    test "a task that waits for the user comes before a Silent one" do
      tasks = [doing(1, %{signal: :silent, stuck: true}), doing(2, waiting(:permission))]

      assert title(tasks) == "Needs your permission · Task 2 · +1 more"
    end

    # The app's pill says Stuck here, so the row names the task that is stuck.
    test "a stuck legacy task beside a live one is named with its plain title" do
      tasks = [doing(1, %{step: "planner"}), doing(2, legacy(%{stuck: true}))]

      assert tasks |> agent() |> AgentRowText.current_task(reader()) ==
               %{identifier: "W2", title: "Task 2 · +1 more"}
    end

    test "an unknown step and no step keep readable text" do
      assert title([doing(1, %{step: "teleport"})]) == "Working · Task 1"
      assert title([doing(1, %{step: nil})]) == "Working · Task 1"
    end

    test "an idle agent keeps current_task nil" do
      assert [] |> agent() |> AgentRowText.current_task(reader()) == nil
    end

    test "a title with line breaks stays on one line" do
      assert title([doing(1, %{step: "planner", title: "\nAdd\r\nthe\u2028member\ttable\n"})]) ==
               "Planning · Add the member table"
    end

    test "a title cannot turn the reading direction of the text" do
      assert title([
               doing(1, %{step: "planner", title: "Add \u202Ethe\u2066 table"}),
               doing(2, %{step_started_at: ~U[2026-06-01 10:00:00Z]})
             ]) == "Planning · Add the table · +1 more"
    end

    test "a title of line breaks alone leaves the state" do
      assert title([doing(1, %{step: "planner", title: "\n\n"})]) == "Planning"
    end

    states = [
      permission: %{signal: :waiting_for_you, user_wait: %{kind: :permission, started_at: nil}},
      question: %{signal: :waiting_for_you, user_wait: %{kind: :question, started_at: nil}},
      wait: %{signal: :waiting_for_you, user_wait: %{kind: :other, started_at: nil}},
      failed: %{signal: :failed, last_hook_outcome: %{hook: "after_doing", state: "failed"}},
      silent: %{signal: :silent},
      claim: %{step: "claim"},
      explorer: %{step: "explorer"},
      planner: %{step: "planner"},
      implementation: %{step: "implementation"},
      reviewer: %{step: "reviewer"},
      complete: %{step: "complete"},
      review_gate: %{step: "review_gate"},
      working: %{step: nil}
    ]

    for locale <- Gettext.known_locales(KanbanWeb.Gettext) -- ["en"] do
      test "every shipped locale has a text for every state: #{locale}" do
        english =
          for {name, fields} <- unquote(Macro.escape(states)),
              text = title([doing(1, fields)], unquote(locale)),
              text == title([doing(1, fields)]),
              do: name

        assert english == []
      end

      test "the count of other tasks is translated: #{locale}" do
        tasks = [doing(1, %{}), doing(2, %{}), doing(3, %{})]
        more = tasks |> title(unquote(locale)) |> String.split(" · ") |> List.last()

        assert more =~ "2"
        refute more == "+2 more"
      end
    end

    test "the caller's own locale stays as it was" do
      Gettext.put_locale(KanbanWeb.Gettext, "fr")
      assert title([doing(1, %{step: "planner"})], "de") == "Plant · Task 1"
      assert Gettext.get_locale(KanbanWeb.Gettext) == "fr"
    end
  end

  # A task in Review as the roster has it, waiting since `hour` on one day.
  defp review(id, hour, fields \\ %{}) do
    Map.merge(
      %{
        id: id,
        identifier: "W#{id}",
        title: "Task #{id}",
        column: :review,
        claimed_at: @claimed,
        waiting_since: DateTime.new!(~D[2026-06-01], Time.new!(hour, 0, 0)),
        awaiting_review: true,
        changes_requested: false,
        failed: false,
        signal: nil
      },
      fields
    )
  end

  defp sent_back, do: %{awaiting_review: false, changes_requested: true}

  defp session(activity), do: %{activity: activity, last_signal_at: @claimed}

  # The row of an agent with no task in Doing.
  defp idle_row(fields, locale \\ "en") do
    %Agent{name: "Claude", owner_key: "7", status: :idle}
    |> struct!(fields)
    |> AgentRowText.current_task(reader(locale))
  end

  # The user guide's texts are the ones the app's rows get (W3416).
  describe "docs/mobile-apps.md and docs/live-agent-view.md" do
    defp doc(name), do: "docs/#{name}.md" |> File.read!() |> String.replace(~r/\s+/, " ")

    test "the guides quote the texts as the rows show them" do
      member = &Map.put(&1, :title, "Add the member table")
      state = fn fields -> [doing(1, fields)] |> title() |> String.split(" · ") |> hd() end
      [permission, question] = Enum.map([:permission, :question], &waiting/1)
      failed = failed("after_doing")
      several = [doing(1, %{step: "planner"}), doing(2, %{}), doing(3, %{})]
      step = title([doing(1, member.(%{step: "implementation"}))])

      in_mobile_apps = [
        step,
        state.(permission),
        state.(question),
        state.(failed),
        state.(%{signal: :silent, stuck: true}),
        several |> title() |> String.split(" · ") |> List.last(),
        idle_row(between_tasks: [session(nil)]).identifier
      ]

      in_live_view = [step, idle_row(between_tasks: [session(nil)]).identifier]

      missing =
        for {name, texts} <- [{"mobile-apps", in_mobile_apps}, {"live-agent-view", in_live_view}],
            text <- texts,
            not (name |> doc() |> String.contains?("*#{text}*")),
            do: {name, text}

      assert missing == []
    end
  end

  describe "current_task/2 for an agent with no task in Doing (W3414)" do
    test "a waiting agent shows the task that has waited longest" do
      assert idle_row(current_tasks: [review(1, 11), review(2, 10)]) ==
               %{identifier: "W2", title: "Waiting for review · Task 2 · +1 more"}
    end

    test "a waiting agent with two reviews shows '+1 more'" do
      assert %{title: "Waiting for review · Task 1"} = idle_row(current_tasks: [review(1, 10)])

      assert %{title: "Waiting for review · Task 1 · +1 more"} =
               idle_row(current_tasks: [review(1, 10), review(2, 11)])
    end

    test "a task whose reviewer asked for changes is shown only when none waits" do
      tasks = [review(1, 9, sent_back()), review(2, 10)]

      assert idle_row(current_tasks: tasks) ==
               %{identifier: "W2", title: "Waiting for review · Task 2"}

      assert idle_row(current_tasks: [review(1, 9, sent_back())]) ==
               %{identifier: "W1", title: "Changes requested · Task 1"}
    end

    test "a decided task that nobody sent back has its plain title" do
      assert idle_row(current_tasks: [review(1, 9, %{awaiting_review: false})]) ==
               %{identifier: "W1", title: "Task 1"}
    end

    test "a waiting task whose hook failed still waits for review" do
      failed = failed("before_review")

      assert %{title: "Waiting for review · Task 1"} =
               idle_row(current_tasks: [review(1, 10, failed)])
    end

    test "a task with no known wait counts from its claim, and one with neither is last" do
      claimed = review(1, 9, %{waiting_since: nil, claimed_at: ~U[2026-06-01 09:30:00Z]})
      unknown = review(2, 9, %{waiting_since: nil, claimed_at: nil})

      assert %{identifier: "W1"} = idle_row(current_tasks: [unknown, review(3, 10), claimed])
      assert %{identifier: "W3"} = idle_row(current_tasks: [unknown, review(3, 10)])
    end

    test "a review title with line breaks stays on one line" do
      assert %{title: "Waiting for review · Add the table"} =
               idle_row(current_tasks: [review(1, 10, %{title: "Add\nthe\u202E table"})])
    end

    test "an agent between tasks names its activity" do
      assert idle_row(between_tasks: [session("after_review"), session("after_goal")]) ==
               %{identifier: "Between tasks", title: "Running after_review"}

      assert idle_row(between_tasks: [session("after_goal")]) ==
               %{identifier: "Between tasks", title: "Running after_goal"}
    end

    test "a session with no activity reads as Working" do
      assert idle_row(between_tasks: [session(nil)]) ==
               %{identifier: "Between tasks", title: "Working"}
    end

    test "an agent waiting for review with a session between tasks keeps the review text" do
      assert %{title: "Waiting for review · Task 1"} =
               idle_row(
                 current_tasks: [review(1, 10)],
                 between_tasks: [session("after_review")],
                 today: 2
               )
    end

    test "an idle agent that finished three tasks today shows the count" do
      assert idle_row(today: 3) == %{identifier: "Finished today", title: "3"}
    end

    test "an agent between tasks that finished some today shows the session" do
      assert %{identifier: "Between tasks"} = idle_row(between_tasks: [session(nil)], today: 3)
    end

    test "an idle agent that finished none keeps current_task nil" do
      assert idle_row(today: 0) == nil
    end

    for locale <- Gettext.known_locales(KanbanWeb.Gettext) -- ["en"] do
      test "every shipped locale has a text for each of these rows: #{locale}" do
        rows = [
          [current_tasks: [review(1, 10)]],
          [current_tasks: [review(1, 10, sent_back())]],
          [between_tasks: [session("after_review")]],
          [between_tasks: [session(nil)]],
          [today: 3]
        ]

        parts = fn row, locale ->
          %{identifier: identifier, title: title} = idle_row(row, locale)
          [identifier | String.split(title, " · ")] -- ["W1", "Task 1", "3"]
        end

        english =
          for row <- rows,
              texts = parts.(row, unquote(locale)),
              {text, en} <- Enum.zip(texts, parts.(row, "en")),
              text == en,
              do: en

        assert english == []
      end
    end
  end
end
