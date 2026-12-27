defmodule KanbanWeb.ImportLive.MappingFormTest do
  use ExUnit.Case, async: true

  import Kanban.ImportsFixtures

  alias Kanban.Imports.Mapping.Overview
  alias KanbanWeb.ImportLive.MappingForm

  defp overview do
    Overview.build(
      [
        jira_epic("PROJ-1", jira_status(:in_progress)),
        jira_item("PROJ-2", source_type: "Task", labels: ["Backend", "api"]),
        jira_item("PROJ-3", priority: %{id: "2", name: "Major", rank: 2})
      ],
      nil
    )
  end

  defp id(key), do: Overview.row_id(key)

  test "tab/1 knows the five tabs, and shows the first for anything else" do
    assert Enum.map(~w(status types priority labels people), &MappingForm.tab/1) ==
             [:status, :types, :priority, :labels, :people]

    for name <- [nil, "person", %{}, "Elixir.System"],
        do: assert(MappingForm.tab(name) == :status)
  end

  test "version/1 reads a whole number only" do
    assert MappingForm.version(%{"version" => "3"}) == 3

    for params <- [%{}, %{"version" => "3x"}, %{"version" => %{}}, %{"version" => ""}],
        do: assert(MappingForm.version(params) == nil)
  end

  test "values/2 offers what the row can take" do
    [epic, _story, task] = MappingForm.rows(:types, overview())
    assert MappingForm.values(:types, epic) == ["goal"]
    assert MappingForm.values(:types, task) == ["work", "defect", "goal"]
    assert MappingForm.values(:status, %{}) == ["Backlog", "Doing", "Review", "Done"]
    assert MappingForm.values(:priority, %{}) == ["low", "medium", "high", "critical"]

    assert :labels |> MappingForm.rows(overview()) |> Enum.map(& &1.key) |> Enum.sort() ==
             ["api", "backend", "jira-status: in progress", "jira-status: to do"]
  end

  test "drafts/3 keeps the offered values that differ from what is saved" do
    rows = %{id("1") => "Done", id("3") => "Doing", "nope" => "Done"}
    assert MappingForm.drafts(:status, %{"rows" => rows}, overview()) == %{id("1") => "Done"}

    for bad <- ["Ready", %{}, nil],
        do: assert(MappingForm.drafts(:status, %{"rows" => %{id("1") => bad}}, overview()) == %{})

    assert MappingForm.drafts(:status, %{"rows" => "x"}, overview()) == %{}

    assert MappingForm.drafts(:types, %{"stories" => "true"}, overview()) == %{
             "stories" => "true"
           }

    assert MappingForm.drafts(:types, %{"stories" => "false"}, overview()) == %{}
  end

  test "change/3 names the changed rows by their key, whatever value was sent" do
    rows = %{id("1") => "Ready", id("3") => "Doing"}

    assert MappingForm.change(:status, %{"rows" => rows}, overview()) ==
             {:ok, {:statuses, %{"1" => "Ready"}}}

    assert MappingForm.change(
             :types,
             %{"rows" => %{id("Task") => "goal"}, "stories" => "true"},
             overview()
           ) == {:ok, {:types, %{"Task" => "goal"}, true}}

    assert MappingForm.change(:types, %{}, overview()) == {:ok, {:types, %{}, false}}

    assert MappingForm.change(:priority, %{"rows" => %{id("Major") => "low"}}, overview()) ==
             {:ok, {:priorities, %{"Major" => "low"}}}

    assert MappingForm.change(:status, %{"rows" => %{"1" => "Done"}}, overview()) == :error
  end

  test "label/2 and label_params/1 take only what the page has" do
    assert %{jira_name: "api"} = "api" |> id() |> MappingForm.label(overview())
    assert MappingForm.label(%{}, overview()) == nil

    assert MappingForm.label_params(%{"name" => "x", "color" => "red"}) == %{
             name: "x",
             color: "red"
           }

    assert MappingForm.label_params(%{"name" => ["x"]}) == %{name: "", color: ""}
    assert MappingForm.label_params("x") == %{name: "", color: ""}
  end

  test "label_edited?/3 compares a form with what the label has" do
    %{name: name, color: color} = "api" |> id() |> MappingForm.label(overview())
    api = id("api")
    edited? = &MappingForm.label_edited?(api, &1, overview())

    refute edited?.(%{"name" => name, "color" => color})
    assert edited?.(%{"name" => name <> "s", "color" => color})
    assert edited?.(%{"name" => name, "color" => "red"})
    assert MappingForm.label_edited?("gone", %{"name" => name, "color" => color}, overview())
  end

  test "a hidden name is not put in the editor, and an untouched editor is not an edit" do
    # Built at run time, so no literal token is in the source.
    token = "ghp_" <> String.duplicate("a", 20)

    overview =
      Overview.build(
        [jira_item("PROJ-1", status: jira_status(:in_progress), labels: [token, "api"])],
        nil
      )

    secret = Enum.find(overview.labels, & &1.secret?)
    assert %{name: "", color: color} = MappingForm.label_values(secret)

    assert %{name: "api"} =
             "api" |> id() |> MappingForm.label(overview) |> MappingForm.label_values()

    refute MappingForm.label_edited?(secret.id, %{"name" => "", "color" => color}, overview)
    assert MappingForm.label_edited?(secret.id, %{"name" => "x", "color" => color}, overview)
    assert MappingForm.hidden_names(overview) == [token]
  end

  test "query/2 reads what a search form sent, whatever its shape" do
    assert MappingForm.query(%{"search" => %{"query" => "api"}}, "search") == "api"

    for params <- [
          %{},
          %{"people" => %{"query" => "api"}},
          %{"search" => "api"},
          %{"search" => ["api"]},
          %{"search" => %{"query" => ["api"]}}
        ],
        do: assert(MappingForm.query(params, "search") == "")
  end

  test "search/3 finds a label by its Jira name or its new one, in any case" do
    labels = [
      %{jira_name: "api-team", name: "Platform"},
      %{jira_name: "Backend", name: "Backend"},
      %{jira_name: "API docs", name: "Docs"}
    ]

    assert {found, 2} = MappingForm.search(labels, " API ", 50)
    assert Enum.map(found, & &1.name) == ["Platform", "Docs"]
    assert {[%{jira_name: "api-team"}], 1} = MappingForm.search(labels, "plat", 50)
    assert {[_first], 3} = MappingForm.search(labels, "", 1)
  end
end
