defmodule Kanban.Imports.Mapping.ApplyTest do
  # Pure functions over hand-built items: no Repo, so any insert would fail.
  use ExUnit.Case, async: true

  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Apply
  alias Kanban.Imports.Mapping.Defaults

  doctest Mapping
  doctest Defaults

  @resolved ~U[2026-11-02 10:00:00Z]
  @updated ~U[2026-11-05 09:30:00Z]

  defp item(overrides \\ []) do
    struct!(
      %Item{
        external_id: "10001",
        external_key: "PROJ-1",
        kind: :issue,
        source_type: "Story",
        title: "Pay by card",
        body: "Customers pay by card.",
        # Named like its column, so it brings no jira-status: label.
        status: status("Backlog", :todo),
        priority: %{id: nil, name: nil, rank: 0}
      },
      overrides
    )
  end

  defp status(name, category, id \\ nil), do: %{id: id, name: name, category: category}

  defp priority(name), do: %{id: nil, name: name, rank: 1}

  defp run(item, mapping \\ nil), do: Apply.apply(item, mapping || Defaults.from_items([item]))

  defp codes(result), do: Enum.map(result.warnings, & &1.code)

  defp warning(result, code), do: Enum.find(result.warnings, &(&1.code == code))

  defp environment(value),
    do: %{"environment" => %{name: "Environment", type: "string", value: value}}

  describe "status to column (section 10.3)" do
    test "Status to column defaults, Review rule on In Progress names only" do
      for name <- ["To Do", "Selected for Development", "Backlog", "Ready for QA"] do
        result = run(item(status: status(name, :todo)))
        assert {result.column, result.attrs.status} == {"Backlog", :open}, name
        refute result.attrs.needs_review
      end

      doing = run(item(status: status("In Progress", :in_progress)))
      assert {doing.column, doing.attrs.status} == {"Doing", :in_progress}
      refute doing.attrs.needs_review
      assert doing.attrs.review_status == nil

      # The source sets :review only for an In Progress status named for a
      # review; the mapping keys on that category.
      review = run(item(status: status("Code Review", :review)))
      assert {review.column, review.attrs.status} == {"Review", :in_progress}
      assert review.attrs.needs_review == true
      assert review.attrs.review_status == :pending

      # A Done-category status named for QA stays Done.
      done =
        run(item(status: status("QA Done", :done), resolution: "Done", resolved_at: @resolved))

      assert {done.column, done.attrs.status} == {"Done", :completed}
      assert done.attrs.completed_at == @resolved
      assert done.unmapped["resolution"] == "Done"

      for result <- [doing, review, done], do: assert(result.valid?)
    end

    test "from_items/1 lists each status found with its default column" do
      items = [
        item(status: status("To Do", :todo, "1")),
        item(external_id: "2", status: status("Code Review", :review, "4")),
        item(external_id: "3", status: status("Code Review", :review, "4"))
      ]

      mapping = Defaults.from_items(items)

      assert mapping.statuses == %{
               "1" => %{
                 "name" => "To Do",
                 "category" => "todo",
                 "column" => "Backlog",
                 "status" => "open"
               },
               "4" => %{
                 "name" => "Code Review",
                 "category" => "review",
                 "column" => "Review",
                 "status" => "in_progress"
               }
             }
    end

    test "an edited status entry is followed" do
      it = item(status: status("Blocked", :in_progress, "7"))

      mapping = %Mapping{
        statuses: %{"7" => %{"column" => "Backlog", "status" => "blocked"}}
      }

      result = run(it, mapping)
      assert {result.column, result.attrs.status} == {"Backlog", :blocked}
    end

    test "A status in no known category goes to Backlog with a warning" do
      for st <- [status("Parked", nil), status("Odd", :something_else), nil] do
        result = run(item(status: st))

        assert {result.column, result.attrs.status} == {"Backlog", :open}
        assert result.valid?
        assert %{field: "status"} = warning(result, :status_unknown)
      end
    end

    test "a completed item without a resolution date uses the last update and says so" do
      result = run(item(status: status("Done", :done), updated_at: @updated))

      assert result.attrs.completed_at == @updated

      assert %{field: "completed_at", message: "no resolution date, the last update time used"} =
               warning(result, :completed_at_repaired)
    end

    test "with no update time either, the creation time is used and named" do
      result = run(item(status: status("Done", :done), created_at: @updated))

      assert result.attrs.completed_at == @updated

      assert %{message: "no resolution date, the creation time used"} =
               warning(result, :completed_at_repaired)
    end
  end

  describe "no Ready (section 10.3)" do
    test "No mapping ever targets Ready" do
      refute "Ready" in Mapping.columns()

      names = ["Ready", "Ready for Development", "To Do", "In Review", "Done"]
      categories = [:todo, :in_progress, :review, :done, nil]

      for name <- names, category <- categories do
        it = item(status: status(name, category, name), resolved_at: @resolved)
        mapping = Defaults.from_items([it])

        refute mapping.statuses |> Map.values() |> Enum.any?(&(&1["column"] == "Ready"))
        assert run(it, mapping).column in Mapping.columns()
        refute Defaults.status_target(category)["column"] == "Ready"
      end
    end

    test "a mapping edited to target Ready is refused and the default column used" do
      for ready <- ["Ready", "ready", " Ready "] do
        it = item(status: status("To Do", :todo, "1"))
        mapping = %Mapping{statuses: %{"1" => %{"column" => ready, "status" => "open"}}}

        result = run(it, mapping)

        assert result.column == "Backlog"
        assert result.valid?
        assert result.unmapped["refused"]["column"] == ready
        assert %{field: "column"} = warning(result, :refused)
      end
    end
  end

  describe "type (section 10.1)" do
    test "epics are goals, bug types defects and every other type work" do
      assert run(item(kind: :epic, source_type: "Epic")).attrs.type == :goal
      assert run(item(source_type: "Bug")).attrs.type == :defect
      assert run(item(kind: :subtask, source_type: "Bug Sub-task")).attrs.type == :defect

      for type <- ["Story", "Task", "Spike", "Improvement", "Sub-task", "Debug Session", nil] do
        assert run(item(source_type: type)).attrs.type == :work, inspect(type)
      end
    end

    test "a goal waits for no review of its own" do
      review = status("Code Review", :review)
      assert %{needs_review: true, review_status: :pending} = run(item(status: review)).attrs

      goal = run(item(kind: :epic, source_type: "Epic", status: review))
      assert goal.valid?
      assert %{type: :goal, needs_review: false, review_status: nil} = goal.attrs
    end

    test "an epic is always a goal, and a type mapped to goal makes nothing else one" do
      epic = item(kind: :epic, source_type: "Epic")
      assert run(epic, %Mapping{types: %{"Epic" => "work"}}).attrs.type == :goal

      goals = %Mapping{types: %{"Story" => "goal", "Bug" => "goal"}}
      assert run(item(parent_external_id: "1"), goals).attrs.type == :work
      assert run(item(source_type: "Bug", kind: :subtask), goals).attrs.type == :defect
      assert run(item(), %Mapping{types: %{"Story" => "defect"}}).attrs.type == :defect
    end

    test "an initiative is skipped, never a task" do
      result = run(item(kind: :initiative, source_type: "Initiative"))

      assert result.skip?
      refute result.valid?
      assert result.attrs == %{}
      assert codes(result) == [:not_imported]

      assert Defaults.from_items([item(kind: :initiative, source_type: "Initiative")]).types ==
               %{}
    end
  end

  describe "priority (section 10.4)" do
    test "Major and an unlisted priority" do
      assert run(item(priority: priority("Major"))).attrs.priority == :medium
      assert run(item(priority: priority("P0 Showstopper"))).attrs.priority == :medium
      assert run(item(priority: %{id: nil, name: nil, rank: 0})).attrs.priority == :medium
      assert run(item(priority: nil)).attrs.priority == :medium
    end

    test "the rest of the default scheme" do
      expected = %{
        "Highest" => :critical,
        "Blocker" => :critical,
        "High" => :high,
        "Critical" => :high,
        "Medium" => :medium,
        "Low" => :low,
        "Lowest" => :low,
        "Minor" => :low,
        "Trivial" => :low
      }

      for {name, stride} <- expected do
        assert run(item(priority: priority(name))).attrs.priority == stride, name
      end
    end

    test "from_items/1 lists every priority name found" do
      items = [
        item(priority: priority("Major")),
        item(external_id: "2", priority: priority("P0"))
      ]

      assert Defaults.from_items(items).priorities == %{"Major" => "medium", "P0" => "medium"}
    end
  end

  describe "complexity (section 10.5)" do
    test "Complexity at 6, 7 and 2.5 points" do
      for {points, expected} <- [
            {6, :medium},
            {7, :medium},
            {2.5, :small},
            {2.99, :small},
            {3, :medium},
            {7.5, :medium},
            {8, :large},
            {13, :large}
          ] do
        assert run(item(estimate: points)).attrs.complexity == expected, inspect(points)
      end
    end

    test "time estimates, points winning over time, no estimate and epics" do
      for {seconds, expected} <- [
            {14_399, :small},
            {14_400, :medium},
            {57_599, :medium},
            {57_600, :large}
          ] do
        assert run(item(time_estimate_seconds: seconds)).attrs.complexity == expected
      end

      assert run(item(estimate: 1, time_estimate_seconds: 57_600)).attrs.complexity == :small
      assert run(item()).attrs.complexity == :small
      assert run(item(kind: :epic, source_type: "Epic", estimate: 1)).attrs.complexity == :large
    end

    test "the raw estimate is kept as unmapped data" do
      result = run(item(estimate: 2.5, time_estimate_seconds: 3600))

      assert result.unmapped["story_points"] == 2.5
      assert result.unmapped["time_estimate_seconds"] == 3600
    end

    test "thresholds that are not numbers fall back to the defaults" do
      it = item(estimate: 5)
      mapping = %Mapping{complexity: %{"points" => %{"medium_from" => "x", "large_from" => 8}}}

      assert run(it, mapping).attrs.complexity == :medium
      assert run(it, %Mapping{complexity: nil}).attrs.complexity == :medium
    end
  end

  describe "labels (section 10.6)" do
    test "Labels differing by case or spaces merge" do
      items = [
        item(labels: ["Backend"]),
        item(external_id: "2", labels: [" backend ", "UI"]),
        item(external_id: "3", labels: ["BACKEND", "Backend"])
      ]

      mapping = Defaults.from_items(items)

      assert mapping.labels["backend"] == %{
               "name" => "Backend",
               "color" => "gray",
               "merged" => [" backend ", "BACKEND"]
             }

      assert mapping.labels["ui"]["merged"] == []

      for it <- items do
        assert %{name: "Backend", color: "gray"} in run(it, mapping).labels
      end

      assert run(Enum.at(items, 2), mapping).labels == [%{name: "Backend", color: "gray"}]
    end

    test "two labels mapped to one name are on the task once" do
      entry = %{"name" => "Server", "color" => "teal"}
      mapping = %Mapping{labels: %{"api" => entry, "backend" => %{entry | "name" => "server "}}}

      assert run(item(labels: ["api", "Backend"]), mapping).labels ==
               [%{name: "Server", color: "teal"}]
    end

    test "names over 40 characters are shortened in codepoints, then merged" do
      long = String.duplicate("é", 45)
      other = String.duplicate("É", 41)

      mapping = Defaults.from_items([item(labels: [long, other])])

      assert [{key, entry}] = Map.to_list(mapping.labels)
      assert String.length(key) == 40
      assert entry["name"] == String.duplicate("é", 40)
      assert entry["merged"] == [other]
    end

    test "rule labels get one colour per prefix and can be switched off" do
      it =
        item(
          labels: ["Backend"],
          components: [%{name: "Payments", release_date: nil}],
          fix_versions: [%{name: "2.0", release_date: nil}],
          sprint: %{name: "Sprint 4", state: "active", start_date: nil, end_date: nil}
        )

      assert run(it).labels == [
               %{name: "Backend", color: "gray"},
               %{name: "component: Payments", color: "purple"},
               %{name: "release: 2.0", color: "blue"},
               %{name: "sprint: Sprint 4", color: "teal"}
             ]

      off = %{"component" => false, "release" => false, "sprint" => false}
      assert run(it, %Mapping{label_rules: off}).labels == [%{name: "Backend", color: "gray"}]
    end

    test "a status not named like its column keeps its name as a jira-status: label" do
      for {name, category} <- [
            {"Selected for Development", :todo},
            {"In Progress", :in_progress},
            {"Code Review", :review}
          ] do
        assert run(item(status: status(name, category))).labels == [
                 %{name: "jira-status: #{name}", color: "gray"}
               ]
      end

      for {name, category} <- [{"Backlog", :todo}, {"doing", :in_progress}, {"Review", :review}] do
        assert run(item(status: status(name, category))).labels == [], name
      end

      it = item(status: status("QA", :review))
      assert run(it, %Mapping{label_rules: %{"jira-status" => false}}).labels == []
    end

    test "a label with nothing to show is left out, without a warning" do
      result = run(item(labels: ["\u200B", "  ", "api"]))
      assert result.labels == [%{name: "api", color: "gray"}]
      assert result.valid?
      assert result.warnings == []
    end

    test "names that differ only by a dotted capital I are one label" do
      it = item(labels: ["istanbul", "İstanbul"])
      assert run(it).labels == [%{name: "istanbul", color: "gray"}]
      assert it |> List.wrap() |> Defaults.from_items() |> Map.get(:labels) |> map_size() == 1
    end

    test "the jira-status: label compares with the column the mapping chose" do
      it = item(status: status("Doing", :in_progress, "7"))
      mapping = %Mapping{statuses: %{"7" => %{"column" => "Backlog", "status" => "open"}}}

      assert run(it, mapping).labels == [%{name: "jira-status: Doing", color: "gray"}]
      assert Defaults.from_items([it]).labels == %{}
    end

    test "an epic under an initiative gets an initiative: label that fits 40 characters" do
      initiative =
        struct!(Item,
          external_id: "9",
          external_key: "PLAT-7",
          kind: :initiative,
          title: "Platform reliability programme"
        )

      epic = item(kind: :epic, source_type: "Epic", initiative: initiative)

      assert [%{name: name, color: "gray"}] = run(epic).labels
      assert name == "initiative: PLAT-7 Platform reliability…"
      assert String.length(name) == 40

      short = %{initiative | title: "Infra"}
      assert [%{name: "initiative: PLAT-7 Infra"}] = run(%{epic | initiative: short}).labels

      untitled = %{initiative | title: nil}
      assert [%{name: "initiative: PLAT-7"}] = run(%{epic | initiative: untitled}).labels

      assert run(epic, %Mapping{label_rules: %{"initiative" => false}}).labels == []
      assert run(item(initiative: initiative)).labels == []
    end

    test "a status named Blocked or a Flagged issue gets the label blocked" do
      blocked = %{name: "blocked", color: "gray"}
      flag = %{name: "Flagged", type: "array", value: [%{"value" => "Impediment"}]}

      named = item(status: status(" BLOCKED ", :in_progress))
      assert blocked in run(named).labels

      flagged = item(fields: %{"customfield_10021" => flag})
      assert run(flagged).labels == [blocked]
      assert run(flagged).attrs.status == run(item([])).attrs.status

      # Once, in the issue's own spelling, when it has the label already.
      assert run(%{flagged | labels: ["Blocked"]}).labels == [%{name: "Blocked", color: "gray"}]

      # Another field, one with no name, and a switched-off rule add nothing.
      others = %{"customfield_1" => %{flag | name: "Team"}, "x" => %{flag | name: nil}}
      assert run(item(fields: others)).labels == []
      assert run(flagged, %Mapping{label_rules: %{"blocked" => false}}).labels == []
    end

    test "a closed sprint and a due date are kept as unmapped data" do
      it =
        item(
          sprint: %{name: "Sprint 1", state: "closed", start_date: nil, end_date: nil},
          due_date: ~D[2026-12-24]
        )

      result = run(it)

      assert result.labels == []
      assert result.unmapped["closed_sprint"] == "Sprint 1"
      assert result.unmapped["due_date"] == "2026-12-24"
    end

    test "a label that cannot be stored is refused and kept encoded" do
      result = run(item(labels: ["ok", "bad" <> <<0>>, "  "]))

      assert result.labels == [%{name: "ok", color: "gray"}]
      assert result.unmapped["refused_labels"] == [%{"base64" => Base.encode64("bad" <> <<0>>)}]
      assert %{field: "labels"} = warning(result, :refused)
    end
  end

  describe "changeset refusals" do
    test "A refused value becomes unmapped data" do
      long = String.duplicate("a", 256)
      result = run(item(title: long))

      assert result.valid?
      assert result.attrs.title == String.duplicate("a", 255)
      assert result.unmapped["refused"]["title"] == long
      assert %{code: :refused, field: "title", message: message} = warning(result, :refused)
      assert message =~ "255"
      refute message =~ long
    end

    test "a title that cannot be stored becomes the issue key" do
      bad = "Pay" <> <<0>> <> "card"
      result = run(item(title: bad))

      assert result.valid?
      assert result.attrs.title == "PROJ-1"
      assert result.unmapped["refused"]["title"] == %{"base64" => Base.encode64(bad)}
      refute Enum.any?(result.warnings, &String.contains?(&1.message, <<0>>))
    end

    test "a missing title becomes the issue key" do
      for title <- [nil, "   "] do
        result = run(item(title: title))

        assert result.valid?
        assert result.attrs.title == "PROJ-1"
        assert %{field: "title"} = warning(result, :refused)
      end
    end

    test "a description with invalid UTF-8 is dropped and kept encoded" do
      bad = "caf" <> <<0xFF>>
      result = run(item(body: bad))

      assert result.valid?
      assert result.attrs.description == nil
      assert result.unmapped["refused"]["description"] == %{"base64" => Base.encode64(bad)}
    end

    test "a mapped value the changeset refuses falls back to the default" do
      it = item(source_type: "Bug", priority: priority("Urgent"), status: status("X", :todo, "9"))

      mapping = %Mapping{
        types: %{"Bug" => "story"},
        priorities: %{"Urgent" => "urgent"},
        statuses: %{"9" => %{"column" => "Doing", "status" => "wip"}}
      }

      result = run(it, mapping)

      assert result.valid?
      assert result.attrs.type == :defect
      assert result.attrs.priority == :medium
      assert {result.column, result.attrs.status} == {"Backlog", :open}

      assert result.unmapped["refused"] == %{
               "type" => "story",
               "priority" => "urgent",
               "status" => "wip"
             }
    end

    test "a value with no fallback makes the result invalid, never a crash" do
      result = run(item(status: status("Done", :done)))

      refute result.valid?
      assert %{field: "completed_at"} = warning(result, :invalid)

      # completed_at has no default, so its refusal never claims one was used.
      assert %{field: "completed_at", message: message} = warning(result, :refused)
      assert message =~ "the value was dropped"
    end

    test "a refused status on a Done item falls back to Done with its resolution date" do
      it = item(status: status("Done", :done, "5"), resolved_at: @resolved)
      mapping = %Mapping{statuses: %{"5" => %{"column" => "Done", "status" => "finished"}}}

      result = run(it, mapping)

      assert result.valid?
      assert {result.column, result.attrs.status} == {"Done", :completed}
      assert result.attrs.completed_at == @resolved
      assert result.unmapped["refused"] == %{"status" => "finished"}
    end

    test "a refused description says it was dropped, a refused type that the default was used" do
      result = run(item(body: "caf" <> <<0xFF>>), %Mapping{types: %{"Story" => "story"}})

      assert result.valid?
      messages = Map.new(result.warnings, &{&1.field, &1.message})
      assert messages["description"] =~ "the value was dropped"
      assert messages["type"] =~ "the default was used"
    end
  end

  describe "environment (section 9.2)" do
    test "a bug's environment becomes an Environment section of its description" do
      result = run(item(source_type: "Bug", body: "Steps", fields: environment("Chrome 120")))

      assert result.attrs.description == "Steps\n\n## Environment\n\nChrome 120"
      refute Map.has_key?(result.unmapped, "environment")

      no_body = run(item(source_type: "Bug", body: nil, fields: environment("Chrome 120")))
      assert no_body.attrs.description == "## Environment\n\nChrome 120"
    end

    test "a rich-text environment is converted to text" do
      adf = %{
        "type" => "doc",
        "content" => [
          %{"type" => "paragraph", "content" => [%{"type" => "text", "text" => "macOS 15"}]}
        ]
      }

      result = run(item(source_type: "Bug", body: "Steps", fields: environment(adf)))

      assert result.attrs.description == "Steps\n\n## Environment\n\nmacOS 15"
    end

    test "any other type keeps its environment as unmapped data" do
      result = run(item(source_type: "Story", body: "Story", fields: environment("Chrome 120")))

      assert result.attrs.description == "Story"
      assert result.unmapped["environment"] == "Chrome 120"
    end

    test "an empty environment adds nothing" do
      result = run(item(source_type: "Bug", body: "Steps", fields: environment("  ")))

      assert result.attrs.description == "Steps"
      refute Map.has_key?(result.unmapped, "environment")
    end
  end

  describe "Mapping" do
    test "round-trips through its stored JSON form at version 1" do
      items = [
        item(labels: ["Backend", "backend"], priority: priority("Major")),
        item(external_id: "2", status: status("Code Review", :review, "4"))
      ]

      mapping = Defaults.from_items(items)
      stored = mapping |> Mapping.to_stored() |> Jason.encode!() |> Jason.decode!()

      assert Mapping.version() == 1
      assert stored["version"] == Mapping.version()
      assert Mapping.new(stored) == {:ok, mapping}
    end

    test "refuses another version or a missing table" do
      stored = Mapping.to_stored(%Mapping{})

      assert {:error, %Ecto.Changeset{}} = stored |> Map.put("version", 2) |> Mapping.new()
      assert {:error, %Ecto.Changeset{}} = stored |> Map.put("statuses", nil) |> Mapping.new()
    end
  end
end
