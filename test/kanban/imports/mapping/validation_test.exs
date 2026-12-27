defmodule Kanban.Imports.Mapping.ValidationTest do
  # Pure functions over hand-built items: no Repo.
  use ExUnit.Case, async: true

  import Kanban.ImportsFixtures

  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Overlay
  alias Kanban.Imports.Mapping.Validation

  defp items do
    [
      jira_epic("PROJ-1", jira_status(:in_progress)),
      jira_item("PROJ-2", jira_under("PROJ-1") ++ [labels: ["Backend", "api"]]),
      jira_item("PROJ-3", source_type: "Task", priority: %{id: "2", name: "Major", rank: 2}),
      jira_item("PROJ-4", jira_subtask_of("PROJ-3")),
      jira_item("PROJ-5", labels: ["Urgent"])
    ]
  end

  defp check(change, labels \\ %{}) do
    stored = Mapping.to_stored(%Mapping{labels: labels})
    Validation.check(change, Overlay.build(items(), stored), Validation.type_rules(items()))
  end

  defp check_label(name, color \\ "gray", labels \\ %{}),
    do: check({:label, "api", %{name: name, color: color}}, labels)

  describe "type_rules/1" do
    test "tells what the issues of each type can become" do
      assert Validation.type_rules(items()) == %{
               "Epic" => :goal_only,
               "Story" => :has_parent,
               "Task" => :any,
               "Sub-task" => :sub_task
             }
    end

    test "a type with an epic is a goal type, and an initiative has no say" do
      mixed = [jira_epic("PROJ-1", nil), jira_item("PROJ-2", source_type: "Epic")]
      assert Validation.type_rules(mixed) == %{"Epic" => :goal_only}

      initiative = jira_item("PROJ-3", kind: :initiative, source_type: "Initiative")
      assert Validation.type_rules([initiative, jira_item("PROJ-4", source_type: nil)]) == %{}
    end
  end

  test "allowed_types/1 offers goal only where the levels hold" do
    assert Validation.allowed_types(:goal_only) == ["goal"]
    assert Validation.allowed_types(:any) == ["work", "defect", "goal"]
    assert Validation.allowed_types(:sub_task) == ["work", "defect"]
    assert Validation.allowed_types(:has_parent) == ["work", "defect"]
  end

  describe "check/3 on statuses" do
    test "every column but Ready is accepted" do
      for column <- ["Backlog", "Doing", "Review", "Done"],
          do: assert(check({:statuses, %{"1" => column}}) == :ok)
    end

    test "Ready target refused" do
      for ready <- ["Ready", "ready", " READY "] do
        assert check({:statuses, %{"1" => ready, "3" => "Done"}}) ==
                 {:error, [{:ready_column, "To Do"}]}
      end
    end

    test "a column that does not exist and a status that is not listed are refused" do
      for column <- ["Shipped", nil, %{}, <<255>>],
          do:
            assert(check({:statuses, %{"1" => column}}) == {:error, [{:unknown_column, "To Do"}]})

      assert check({:statuses, %{"99" => "Done"}}) == {:error, [:unknown_value]}
    end
  end

  describe "check/3 on types" do
    test "Two-level breakage refused" do
      assert check({:types, %{"Epic" => "work", "Story" => "goal", "Sub-task" => "goal"}, false}) ==
               {:error,
                [
                  {:epic_not_goal, "Epic"},
                  {:goal_not_allowed, "Story", :has_parent},
                  {:goal_not_allowed, "Sub-task", :sub_task}
                ]}
    end

    test "a type whose issues have no parent can become a goal" do
      assert check({:types, %{"Task" => "goal", "Epic" => "goal", "Story" => "defect"}, true}) ==
               :ok
    end

    test "a type Stride does not have is refused" do
      for type <- ["epic", "", nil],
          do:
            assert(
              check({:types, %{"Task" => type}, false}) == {:error, [{:unknown_type, "Task"}]}
            )
    end
  end

  test "check/3 on priorities takes the ones Stride has" do
    for priority <- ["low", "medium", "high", "critical"],
        do: assert(check({:priorities, %{"Major" => priority}}) == :ok)

    assert check({:priorities, %{"Major" => "urgent"}}) ==
             {:error, [{:unknown_priority, "Major"}]}
  end

  describe "check/3 on labels" do
    test "a new name of at most 40 characters and a listed color are accepted" do
      assert check_label("Platform", "teal") == :ok
      # Codepoints, as the column counts them, after trimming.
      assert check_label("  " <> String.duplicate("é", 40) <> "  ") == :ok
      # Its own name in another case.
      assert check_label("API") == :ok
    end

    test "a name that cannot be stored or shown, or is too long, is refused" do
      assert check_label("  ") == {:error, [{:label_blank, "api"}]}
      assert check_label("\u200B") == {:error, [{:label_blank, "api"}]}
      assert check_label(String.duplicate("x", 41)) == {:error, [{:label_too_long, "api"}]}
      assert check_label("a\0b") == {:error, [{:label_unstorable, "api"}]}
      assert check_label(nil) == {:error, [{:label_unstorable, "api"}]}
    end

    test "a color that is not listed is refused, beside the name" do
      assert check_label("x", "mauve") == {:error, [{:label_color, "api"}]}

      assert check_label("", "red; background: url(x)") ==
               {:error, [{:label_blank, "api"}, {:label_color, "api"}]}
    end

    test "another label's name is refused, naming that label" do
      assert check_label(" BACKEND ") ==
               {:error, [{:label_taken, "api", "backend", "Backend"}]}

      renamed = %{"urgent" => %{"name" => "Now", "color" => "red"}}

      assert check_label("now", "gray", renamed) ==
               {:error, [{:label_taken, "api", "urgent", "Now"}]}

      # The name it had is free.
      assert check_label("Urgent", "gray", renamed) == :ok
    end

    test "a merged label cannot be renamed" do
      merged = %{"api" => %{"into" => "backend"}}
      assert check_label("x", "gray", merged) == {:error, [{:label_merged, "api"}]}
    end

    test "a merge that comes back to the label is refused" do
      merged = %{"api" => %{"into" => "backend"}}

      assert check({:merge_label, "backend", "api"}, merged) ==
               {:error, [{:label_loop, "Backend", "api"}]}

      assert check({:merge_label, "api", "api"}) == {:error, [{:label_loop, "api", "api"}]}
      assert check({:merge_label, "backend", "urgent"}, merged) == :ok
      assert check({:merge_label, "urgent", "api"}, merged) == :ok
    end

    test "a label is separated unless its own name was given away meanwhile" do
      merged = %{"api" => %{"into" => "backend"}}
      assert check({:separate_label, "api"}, merged) == :ok
      assert check({:separate_label, "backend"}, merged) == :ok

      taken = Map.put(merged, "urgent", %{"name" => "API", "color" => "red"})

      assert check({:separate_label, "api"}, taken) ==
               {:error, [{:label_taken, "api", "urgent", "API"}]}
    end

    test "separating looks at the name the label had before the merge" do
      api = %{"name" => "Public", "color" => "blue", "into" => "backend"}
      urgent = &%{"api" => api, "urgent" => %{"name" => &1, "color" => "red"}}

      assert check({:separate_label, "api"}, urgent.("api")) == :ok

      assert check({:separate_label, "api"}, urgent.("PUBLIC")) ==
               {:error, [{:label_taken, "api", "urgent", "PUBLIC"}]}
    end

    test "a label that is not listed is refused" do
      for change <- [
            {:label, "gone", %{name: "x", color: "gray"}},
            {:merge_label, "gone", "api"},
            {:merge_label, "api", "gone"},
            {:separate_label, "gone"}
          ],
          do: assert(check(change) == {:error, [:unknown_value]})
    end
  end

  describe "check_labels/2" do
    defp mapping(labels), do: %Mapping{labels: labels}

    test "refuses a merge whose target is gone, unless the merged label is gone too" do
      merged = %{"name" => "Done", "into" => "done", "jira_name" => "api"}
      before = mapping(%{"api" => merged, "done" => %{"name" => "Done"}})

      assert Validation.check_labels(before, before) == :ok

      assert Validation.check_labels(before, mapping(%{"api" => %{"name" => "api"}})) ==
               {:error, [{:label_target_gone, "api", "Done"}]}

      assert Validation.check_labels(before, mapping(%{})) == :ok
    end

    test "refuses a second label of one name, unless there were two before" do
      one = mapping(%{"api" => %{"name" => "Done"}})
      two = mapping(%{"api" => %{"name" => "Done"}, "done" => %{"name" => "DONE"}})

      assert {:error, [{:label_clash, name}]} = Validation.check_labels(one, two)
      assert String.downcase(name) == "done"
      assert Validation.check_labels(two, two) == :ok

      # A merged label is written under the other's name on purpose.
      merged =
        mapping(%{"api" => %{"name" => "Done", "into" => "done"}, "done" => %{"name" => "Done"}})

      assert Validation.check_labels(one, merged) == :ok
    end
  end

  test "root/2 follows a merge" do
    labels = %{"a" => %{"into" => "b"}, "b" => %{}}
    assert Validation.root("a", labels) == "b"
    assert Validation.root("b", labels) == "b"
  end

  test "label_colors/0 are the colors a board label can have" do
    assert "teal" in Validation.label_colors()
    assert length(Validation.label_colors()) == length(Kanban.Labels.Label.colors())
  end
end
