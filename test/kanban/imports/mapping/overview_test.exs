defmodule Kanban.Imports.Mapping.OverviewTest do
  # Pure functions over hand-built items: no Repo.
  use ExUnit.Case, async: true

  import Kanban.ImportsFixtures

  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Overview

  defp items do
    [
      jira_epic("STRA-1", jira_status(:in_progress)),
      jira_item(
        "STRA-2",
        [status: jira_status(:in_progress), labels: ["Backend", "backend "]] ++
          jira_under("STRA-1")
      ),
      jira_item("STRA-3",
        status: jira_status(:done),
        labels: ["api"],
        priority: %{id: "3", name: "Major", rank: 3}
      ),
      jira_item("OPS-1",
        status: jira_status(:in_progress),
        priority: %{id: "1", name: "Zebra", rank: 1}
      ),
      jira_item("OPS-2", [status: jira_status(:in_progress)] ++ jira_subtask_of("OPS-1")),
      jira_item("OPS-9", kind: :initiative, source_type: "Initiative", labels: ["not listed"])
    ]
  end

  defp build(tables \\ %{}),
    do: Overview.build(items(), Mapping.to_stored(struct!(Mapping, tables)))

  test "lists the statuses in Jira's order of work, with their issues and projects" do
    assert [doing, done] = build(%{statuses: %{"5" => %{"column" => "Review"}}}).statuses

    assert %{name: "In Progress", count: 4, projects: ["OPS", "STRA"], value: "Doing"} = doing
    assert %{name: "Done", count: 1, value: "Review", default: "Done", category: "done"} = done
    assert done.id == Overview.row_id("5")

    # Neither by name nor in the order of the issues.
    items = for category <- [:done, :review, :todo], do: jira_status(category)
    items = Enum.with_index(items, &jira_item("STRA-#{&2}", status: &1))
    rows = Overview.build(items, nil).statuses
    assert Enum.map(rows, & &1.category) == ["todo", "review", "done"]
  end

  test "lists the types with what each can become, and no initiative" do
    rows = Map.new(build(%{types: %{"Sub-task" => "defect"}}).types, &{&1.key, &1})

    assert Map.keys(rows) == ["Epic", "Story", "Sub-task"]
    assert %{count: 1, value: "goal", allowed: ["goal"], rule: :goal_only} = rows["Epic"]
    assert %{count: 3, rule: :has_parent} = rows["Story"]
    assert %{value: "defect", default: "work", rule: :sub_task} = rows["Sub-task"]
  end

  test "lists the priorities as the Jira site ranks them, those with no rank last" do
    unranked = jira_item("STRA-4", priority: %{id: "9", name: "Any time", rank: 0})
    rows = Overview.build([unranked | items()], nil).priorities

    assert Enum.map(rows, & &1.name) == ["Zebra", "Major", "Any time"]
    assert %{count: 1, value: "medium"} = hd(rows)
  end

  test "counts an issue once for two spellings of a label" do
    row = Enum.find(build().labels, &(&1.key == "backend"))
    assert %{jira_name: "Backend", name: "Backend", count: 1, into: nil, changed?: false} = row
  end

  test "a merged label points at the row that holds it, which names it" do
    labels =
      Map.new(build(%{labels: %{"api" => %{"into" => "backend"}}}).labels, &{&1.key, &1})

    assert %{jira_name: "api", name: "Backend", changed?: true} = labels["api"]
    assert labels["api"].into == labels["backend"].id
    assert labels["backend"].merged == ["api"]
    assert labels["api"].merged == []
  end

  test "a label that looks like it holds a credential is marked, whatever it was cut to" do
    # Built at run time, so no literal token is in the source.
    token = "ghp_" <> String.duplicate("a", 20)
    long = "deploy key for staging and more " <> token
    doing = [status: jira_status(:in_progress)]
    items = [jira_item("STRA-1", doing ++ [labels: [token, long, "api"]])]

    labels = fn tables ->
      Map.new(
        Overview.build(items, Mapping.to_stored(struct!(Mapping, tables))).labels,
        &{&1.jira_name, &1}
      )
    end

    rows = labels.(%{})
    assert %{secret?: true, secret_jira?: true} = rows[token]
    assert %{secret?: false, secret_jira?: false} = rows["api"]

    # The other was cut inside the credential.
    assert [cut] = for({name, %{secret?: true}} <- rows, name != token, do: name)
    assert String.starts_with?(long, cut) and cut != long

    renamed = labels.(%{labels: %{Mapping.label_key(token) => %{"name" => "Deploy"}}})
    assert %{name: "Deploy", secret?: false, secret_jira?: true} = renamed[token]

    merged = labels.(%{labels: %{Mapping.label_key(token) => %{"into" => "api"}}})
    assert merged["api"].merged == [nil]
    assert %{secret?: false, secret_jira?: true} = merged[token]
  end

  test "counts the stories that could become goals, and says whether they do" do
    assert build().stories == %{on?: false, count: 1}
    assert build(%{stories_as_goals: true}).stories == %{on?: true, count: 1}
    assert build().items == 5
  end

  test "a run with no items lists nothing" do
    assert %{items: 0, statuses: [], types: [], priorities: [], labels: []} =
             Overview.build([], nil)
  end

  describe "row_id/1 and keys/2" do
    test "an id is safe in a form and stands for one key" do
      assert Overview.row_id("<b> \"x\"") =~ ~r/^[0-9a-f]{16}$/
      refute Overview.row_id("a") == Overview.row_id("b")
    end

    test "ids become keys, and one that is not a row is refused" do
      rows = build().statuses
      id = Overview.row_id("5")
      assert Overview.keys(%{id => "Done"}, rows) == {:ok, %{"5" => "Done"}}
      assert Overview.keys(%{id => "Done", "5" => "Done"}, rows) == :error
    end
  end
end
