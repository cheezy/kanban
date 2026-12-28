defmodule KanbanWeb.TaskLive.Form.SectionVisibilityTest do
  use ExUnit.Case, async: true

  import Phoenix.Component, only: [to_form: 1]

  alias Kanban.Tasks.Task
  alias KanbanWeb.TaskLive.Form.SectionVisibility

  @fields [:created_by_agent, :completed_by_agent]

  defp any_value?(stored, changes),
    do:
      stored
      |> Ecto.Changeset.change(changes)
      |> to_form()
      |> SectionVisibility.any_value?(@fields)

  test "any_value?/2 is true for a stored value, also once the form cleared it" do
    assert any_value?(%Task{created_by_agent: "Claude"}, %{})
    assert any_value?(%Task{created_by_agent: "Claude"}, %{created_by_agent: nil})
  end

  test "any_value?/2 is true for a value only the form holds" do
    assert any_value?(%Task{}, %{completed_by_agent: "Claude"})
  end

  test "any_value?/2 is false when none of the fields has a value" do
    refute any_value?(%Task{title: "Other"}, %{description: "Other"})
  end
end
