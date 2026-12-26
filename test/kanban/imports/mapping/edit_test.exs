defmodule Kanban.Imports.Mapping.EditTest do
  # Pure functions over hand-built items: no Repo.
  use ExUnit.Case, async: true

  import Kanban.ImportsFixtures

  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Edit
  alias Kanban.Imports.Mapping.Overlay

  defp items, do: [jira_item("PROJ-1", labels: ["a", "b", "c"], source_type: "Bug")]

  # Makes each change in turn, as saves do.
  defp put(changes), do: Enum.reduce(changes, %Mapping{}, &put_one/2)

  defp put_one(change, stored) do
    json = Mapping.to_stored(stored)
    Edit.put(stored, change, Overlay.defaults(items(), json), Overlay.build(items(), json))
  end

  test "only what differs from the default is stored" do
    assert put([{:statuses, %{"1" => "Doing"}}]).statuses == %{"1" => %{"column" => "Doing"}}

    assert put([{:types, %{"Bug" => "work"}, true}]) |> Map.take([:types, :stories_as_goals]) ==
             %{types: %{"Bug" => "work"}, stories_as_goals: true}

    assert put([{:statuses, %{"1" => "Backlog"}}, {:types, %{"Bug" => "defect"}, false}]) ==
             %Mapping{}
  end

  test "going back to the default takes the change out again" do
    changes = [
      {:statuses, %{"1" => "Doing"}},
      {:types, %{"Bug" => "work"}, true},
      {:label, "a", %{name: "A1", color: "red"}},
      {:statuses, %{"1" => "Backlog"}},
      {:types, %{"Bug" => "defect"}, false},
      {:label, "a", %{name: "a", color: "gray"}}
    ]

    assert put(changes) == %Mapping{}
  end

  test "a value that is not sent keeps what it had" do
    stored = put([{:priorities, %{"Major" => "low"}}, {:priorities, %{"Minor" => "high"}}])
    assert stored.priorities == %{"Major" => "low", "Minor" => "high"}
  end

  test "a label's new name is trimmed" do
    assert put([{:label, "a", %{name: " A1 ", color: "red"}}]).labels ==
             %{"a" => %{"name" => "A1", "color" => "red"}}
  end

  test "merges are always one step long, whichever comes first" do
    all_in_c = %{"a" => %{"into" => "c"}, "b" => %{"into" => "c"}}

    assert put([{:merge_label, "a", "b"}, {:merge_label, "b", "c"}]).labels == all_in_c
    assert put([{:merge_label, "b", "c"}, {:merge_label, "a", "b"}]).labels == all_in_c
  end

  test "renaming a label takes the labels merged into it along" do
    stored = put([{:merge_label, "a", "b"}, {:label, "b", %{name: "Both", color: "blue"}}])
    labels = Overlay.build(items(), Mapping.to_stored(stored)).labels
    assert %{"name" => "Both", "color" => "blue"} = labels["a"]
  end

  test "separating a merged label gives it its own name back, and leaves others alone" do
    assert put([{:merge_label, "a", "b"}, {:separate_label, "a"}]) == %Mapping{}

    renamed = [{:label, "a", %{name: "A1", color: "red"}}]
    assert put(renamed ++ [{:separate_label, "a"}]) == put(renamed)
  end

  test "a label merged into one that is gone is on its own once another is merged into it" do
    stored = %Mapping{labels: %{"a" => %{"into" => "gone"}}}

    assert put_one({:merge_label, "b", "a"}, stored).labels == %{"b" => %{"into" => "a"}}
  end
end
