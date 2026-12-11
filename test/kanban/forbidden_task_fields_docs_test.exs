defmodule Kanban.ForbiddenTaskFieldsDocsTest do
  @moduledoc """
  Pins the docs that list the task fields an API client may not set to
  `KanbanWeb.API.TaskParamFilter` (W3167), so a field added to a forbidden list
  cannot leave the guides behind.
  """
  use ExUnit.Case, async: true

  alias KanbanWeb.API.TaskParamFilter

  @guide "docs/TASK-WRITING-GUIDE.md"
  @patch_doc "docs/api/patch_tasks_id.md"

  # The backticked names in one section, from its heading to the next heading.
  defp section(path, heading) do
    [_, after_heading] = path |> File.read!() |> String.split(heading, parts: 2)
    after_heading |> String.split(~r/\n#+ /, parts: 2) |> hd()
  end

  defp backticked(text) do
    ~r/`([a-z_]+)`/
    |> Regex.scan(text, capture: :all_but_first)
    |> List.flatten()
    |> MapSet.new()
  end

  test "the guide's fields ignored on create are exactly the create forbidden list" do
    named =
      @guide
      |> section("### Fields ignored on create")
      |> String.split("Keys that are not task fields", parts: 2)
      |> hd()
      |> backticked()

    assert named == MapSet.new(TaskParamFilter.forbidden_api_create_fields())
  end

  test "the PATCH doc names every update forbidden field except column_id" do
    named =
      @patch_doc
      |> section("### Fields this endpoint will not change")
      |> backticked()

    # column_id is refused only as a move, which this endpoint documents
    # separately.
    missing = MapSet.new(TaskParamFilter.forbidden_api_update_fields() -- ["column_id"])

    assert MapSet.subset?(missing, named),
           "missing from #{@patch_doc}: #{inspect(Enum.sort(MapSet.difference(missing, named)))}"
  end
end
