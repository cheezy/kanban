defmodule Kanban.Imports.Planner.SamplesTest do
  use ExUnit.Case, async: true

  import Kanban.ImportsFixtures

  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Planner
  alias Kanban.Imports.Planner.Samples
  alias Kanban.Imports.Run

  @resolved ~U[2026-11-02 10:00:00Z]
  # An in-progress status the run's mapping sends to Backlog.
  @parked %{id: "7", name: "Parked", category: :in_progress}

  defp run(overrides \\ []),
    do: struct!(%Run{id: 1, status: :fetched, options: %{}, scope: %{}}, overrides)

  defp plan(items, run \\ run()), do: Planner.plan(run, staged_items(run, items))

  defp samples(items, run \\ run(), project \\ "STRA"),
    do: Enum.find(plan(items, run).boards, &(&1.project == project)).samples

  defp keys(samples), do: Enum.map(samples, &{&1.key, &1.column, &1.attrs.type})

  defp doing, do: jira_status(:in_progress)
  defp review, do: jira_status(:review)
  defp done, do: [status: jira_status(:done), resolved_at: @resolved]

  defp all_done_work, do: run(scope: %{"projects" => ["STRA"], "closed_work" => "all"})

  # A credential-shaped value, built at run time so no literal token is in
  # the source.
  defp token, do: "ghp_" <> String.duplicate("b", 24)

  defp jira_status_label?(name), do: is_binary(name) and String.starts_with?(name, "jira-status:")

  describe "pick/2" do
    test "Samples per column and type" do
      samples =
        samples(
          jira_board_items() ++
            [
              jira_item("STRA-43", status: doing(), source_type: "Bug"),
              jira_item("STRA-44", status: doing(), source_type: "Bug")
            ]
        )

      # The first of each group in staging order, by column, goals first.
      # STRA-10 is in progress, but its open sub-tasks place it in Backlog.
      assert keys(samples) == [
               {"STRA-10", "Backlog", :goal},
               {"STRA-13", "Backlog", :work},
               {"STRA-11", "Doing", :work},
               {"STRA-43", "Doing", :defect},
               {"STRA-30", "Review", :work},
               {"STRA-20", "Done", :goal},
               {"STRA-21", "Done", :defect}
             ]

      # The shape the page draws a card from, and nothing more.
      for sample <- samples do
        assert sample |> Map.keys() |> Enum.sort() ==
                 ~w(archived? attrs children column dependencies goal goal_elsewhere identifier key labels)a

        extra =
          Map.drop(
            sample.attrs,
            ~w(claimed_at completed_at needs_review priority review_status status title type)a
          )

        assert extra == %{}
      end
    end

    test "a sample holds the card's values as the board will have them" do
      samples = jira_board_items() |> samples() |> Map.new(&{&1.key, &1})

      # Blocked by a started story, under a goal, and its label "backend"
      # merged into the "Backend" the board has first.
      assert %{
               identifier: "W2",
               archived?: false,
               attrs: %{title: "Issue STRA-13", status: :blocked},
               dependencies: ["W1"],
               goal: %{identifier: "G1", title: "Issue STRA-10"},
               children: nil,
               labels: labels
             } = samples["STRA-13"]

      assert "Backend" in Enum.map(labels, & &1.name)
      refute "backend" in Enum.map(labels, & &1.name)

      assert %{identifier: "G1", goal: nil, children: %{total: 3, completed: 0}} =
               samples["STRA-10"]

      assert %{identifier: "G2", children: %{total: 1, completed: 1}} = samples["STRA-20"]
      assert %{identifier: "D1", goal: %{identifier: "G2"}} = samples["STRA-21"]
      assert %{identifier: "W4", goal: nil, dependencies: []} = samples["STRA-30"]
    end

    test "a label takes the name the board has first, from whichever issue" do
      # The Mapping page refuses names that differ only in case, but Import
      # writes one label for them, in the first one's name and colour.
      labels = %{
        "api" => %{"name" => "Team", "color" => "blue", "merged" => []},
        "web" => %{"name" => "team", "color" => "red", "merged" => []}
      }

      run = run(mapping: Mapping.to_stored(%Mapping{labels: labels}), mapping_version: 1)

      items = [
        jira_item("STRA-1", status: doing(), labels: ["api"]),
        jira_item("STRA-2", status: doing(), labels: ["web"], source_type: "Bug")
      ]

      assert [%{key: "STRA-1", labels: story}, %{key: "STRA-2", labels: bug}] =
               samples(items, run)

      assert %{name: "Team", color: "blue"} in story
      assert %{name: "Team", color: "blue"} in bug
      refute "team" in Enum.map(bug, & &1.name)
    end

    test "Sample size is capped" do
      mapping = %Mapping{statuses: %{"7" => %{"column" => "Backlog"}}}
      run = run(mapping: Mapping.to_stored(mapping), mapping_version: 1)

      columns = [
        {"Backlog", [status: @parked]},
        {"Doing", [status: doing()]},
        {"Review", [status: review()]},
        {"Done", done()}
      ]

      # In each column a goal, a story and a bug under it, and one more story.
      items =
        for {{_column, state}, index} <- Enum.with_index(columns, 1),
            epic = "STRA-#{index}0",
            item <- [
              jira_epic(epic, state[:status], Keyword.delete(state, :status)),
              jira_item("STRA-#{index}1", state ++ jira_under(epic)),
              jira_item("STRA-#{index}2", [source_type: "Bug"] ++ state ++ jira_under(epic)),
              jira_item("STRA-#{index}3", state)
            ],
            do: item

      board = Enum.find(plan(items, run).boards, &(&1.project == "STRA"))
      assert board.goals == 4
      assert board.by_column == %{"Backlog" => 3, "Doing" => 3, "Review" => 3, "Done" => 3}

      # Sixteen tasks and goals in twelve groups, each with its card and no more.
      assert Samples.max_per_board() == 12
      assert length(board.samples) == 12

      assert keys(board.samples) == [
               {"STRA-10", "Backlog", :goal},
               {"STRA-11", "Backlog", :work},
               {"STRA-12", "Backlog", :defect},
               {"STRA-20", "Doing", :goal},
               {"STRA-21", "Doing", :work},
               {"STRA-22", "Doing", :defect},
               {"STRA-30", "Review", :goal},
               {"STRA-31", "Review", :work},
               {"STRA-32", "Review", :defect},
               {"STRA-40", "Done", :goal},
               {"STRA-41", "Done", :work},
               {"STRA-42", "Done", :defect}
             ]
    end

    test "A board with a single task" do
      assert [%{key: "STRA-1", column: "Doing", identifier: "W1", goal: nil, children: nil}] =
               samples([jira_item("STRA-1", status: doing())])
    end

    test "a board Import writes no task to has no samples" do
      # Only not-started work: the epic is rewritten. The other board's task
      # is no sample of this one.
      items = [
        jira_epic("STRA-1", jira_status(:todo)),
        jira_item("STRA-2", jira_under("STRA-1")),
        jira_item("OPS-1", status: doing())
      ]

      assert samples(items) == []
      assert [%{key: "OPS-1"}] = samples(items, run(), "OPS")
      assert Samples.pick([], %{goal_columns: %{}, by_id: %{}, dependencies: %{}}) == []
    end

    test "an issue the task refuses is not a sample" do
      broken = jira_item("STRA-1", status: jira_status(:done), created_at: nil)
      ok = jira_item("STRA-2", done())

      assert [broken, ok] |> samples() |> Enum.map(& &1.key) == ["STRA-2"]
    end

    test "a task whose goal is on another board shows no goal, and says where it is" do
      items = [
        jira_epic("OPS-1", doing()),
        jira_item("OPS-2", [status: doing()] ++ jira_under("OPS-1")),
        jira_item("OPS-3", [status: doing()] ++ jira_under("OPS-1")),
        jira_item("STRA-1", [status: doing()] ++ jira_under("OPS-1"))
      ]

      assert [%{key: "STRA-1", goal: nil, goal_elsewhere: elsewhere}] = samples(items)
      assert elsewhere == %{key: "OPS-1", project: "OPS"}

      # Nor does the goal count it. A task beside its goal has nothing to say.
      assert [
               %{key: "OPS-1", children: %{total: 2}, goal_elsewhere: nil},
               %{key: "OPS-2", goal_elsewhere: nil}
             ] = samples(items, run(), "OPS")
    end

    test "the board named is the one the goal is written to, not the epic's own" do
      # Two of its three tasks take the epic of OPS to STRA.
      items = [
        jira_epic("OPS-1", doing()),
        jira_item("OPS-2", [status: doing()] ++ jira_under("OPS-1")),
        jira_item("STRA-1", [status: doing()] ++ jira_under("OPS-1")),
        jira_item("STRA-2", [status: doing()] ++ jira_under("OPS-1"))
      ]

      assert [%{key: "OPS-2", goal: nil, goal_elsewhere: %{key: "OPS-1", project: "STRA"}}] =
               samples(items, run(), "OPS")
    end

    test "a task under an epic that is not written has no goal on any board" do
      # The epic goes to OPS with most of its tasks, but the changeset refuses it.
      broken = jira_epic("OPS-1", jira_status(:done), created_at: nil)
      under = [status: doing()] ++ jira_under("OPS-1")

      items = [
        broken,
        jira_item("OPS-2", under),
        jira_item("OPS-3", under),
        jira_item("STRA-1", under)
      ]

      assert [%{key: "STRA-1", goal: nil, goal_elsewhere: nil}] = samples(items)
      assert [%{key: "OPS-2", goal: nil}] = samples(items, run(), "OPS")
    end

    test "a live issue is chosen before an archived one, which is marked" do
      wontdo = [resolution: "Won't Do"] ++ done()
      archived = jira_item("STRA-1", wontdo)
      archived_bug = jira_item("STRA-3", [source_type: "Bug"] ++ wontdo)

      assert [%{key: "STRA-2", archived?: false}, %{key: "STRA-3", archived?: true}] =
               samples([archived, jira_item("STRA-2", done()), archived_bug], all_done_work())
    end

    test "a goal does not count its archived tasks" do
      items = [
        jira_epic("STRA-1", jira_status(:done), resolved_at: @resolved),
        jira_item("STRA-2", done() ++ jira_under("STRA-1")),
        jira_item("STRA-3", [resolution: "Won't Do"] ++ done() ++ jira_under("STRA-1"))
      ]

      assert [%{key: "STRA-1", children: %{total: 1, completed: 1}} | _] =
               samples(items, all_done_work())
    end

    test "a goal with no task on the board has no progress" do
      assert [%{key: "STRA-1", children: %{total: 0, completed: 0}}] =
               samples([jira_epic("STRA-1", doing())])
    end

    test "only a started or finished task has a claim time, and a goal never" do
      started = ~U[2026-10-05 08:00:00Z]
      moved = [transitions: [jira_move(:todo, :in_progress, started)]]

      samples =
        samples([
          jira_epic("STRA-1", jira_status(:done), [resolved_at: @resolved] ++ moved),
          jira_item("STRA-2", done() ++ moved ++ jira_under("STRA-1"))
        ])

      assert [%{key: "STRA-1", attrs: goal}, %{key: "STRA-2", attrs: task}] = samples
      refute Map.has_key?(goal, :claimed_at)
      assert task.claimed_at == started
      assert task.completed_at == @resolved
    end

    test "a title that looks like it holds a credential is left out" do
      items = [
        jira_epic("STRA-1", doing(), title: "Rotate #{token()}"),
        jira_item("STRA-2", [status: doing(), title: "Use #{token()}"] ++ jira_under("STRA-1"))
      ]

      samples = samples(items)
      assert [%{attrs: %{title: nil}}, %{attrs: %{title: nil}, goal: %{title: nil}}] = samples
      refute inspect(samples, limit: :infinity, printable_limit: :infinity) =~ token()
    end

    test "a title cut inside a credential is left out, on the card and on the goal" do
      # The cut to 255 characters leaves a part that is no credential's shape.
      title = String.duplicate("a", 244) <> " " <> token()
      part = String.slice(title, 0, 255)
      refute Kanban.Tasks.CredentialShapes.match?(part)

      items = [
        jira_epic("STRA-1", doing(), title: title),
        jira_item("STRA-2", [status: doing(), title: title] ++ jira_under("STRA-1"))
      ]

      assert [%{attrs: %{title: nil}}, %{attrs: %{title: nil}, goal: %{title: nil}}] =
               samples(items)
    end

    test "a label that looks like it holds a credential loses its name, and is warned about" do
      long = "deploy key for staging #{token()}"

      items = [
        jira_item("STRA-1", status: doing(), labels: ["backend", token()]),
        jira_item("STRA-2", status: review(), labels: [long])
      ]

      board = Enum.find(plan(items).boards, &(&1.project == "STRA"))
      assert [%{labels: labels}, %{labels: cut_labels}] = board.samples

      assert Enum.map(labels, & &1.name) |> Enum.reject(&jira_status_label?/1) == ["backend", nil]
      assert nil in Enum.map(cut_labels, & &1.name)

      assert board.credential_warnings == [
               %{key: "STRA-1", field: :labels, name: nil},
               %{key: "STRA-2", field: :labels, name: nil}
             ]

      refute inspect(board, limit: :infinity, printable_limit: :infinity) =~ "ghp_"
    end

    test "a sample names no person and carries no description" do
      person = %{
        account_id: "5b10ac8d82e05b22cc7d4ef5",
        display_name: "Pat Person",
        email: "pat@example.com"
      }

      items = [
        jira_epic("STRA-1", doing(), body: "The secret plan", assignee: person),
        jira_item("STRA-2",
          status: doing(),
          body: "The secret plan",
          assignee: person,
          reporter: person,
          comments: [jira_comment("Hello", @resolved, author: person)]
        )
      ]

      text = inspect(samples(items), limit: :infinity, printable_limit: :infinity)

      for private <- [person.account_id, person.display_name, person.email, "secret plan"],
          do: refute(text =~ private)
    end

    test "the same staging gives the same samples, so Import accepts the plan" do
      assert plan(jira_board_items()) == plan(jira_board_items())
    end
  end
end
