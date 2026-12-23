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

  # Before W3311 a task could not be added to an existing goal through the API,
  # and the docs said so (W3312). Each sample is a sentence that was
  # published then, and keeps the pattern beside it from going blind.
  describe "adding a task to an existing goal" do
    @old_limit [
      {~r/cannot attach a task to an existing goal/i,
       "**A single create cannot attach a task to an existing goal.**"},
      {~r/no `?parent_goal`? parameter/i, "There is\nno `parent_goal` parameter"},
      {~r/cannot add (children|a task) to a (task|goal) that already exists/i,
       "**The API cannot add children to a task that already exists.**"},
      {~r/only ways? (to put work under a goal|a task gets a parent)/i,
       "is the only way a\n  task gets a parent through the API"},
      {~r/\bhuman places (the )?(children|them)\b/i,
       "Break down; a human places the children under the goal"}
    ]

    @docs_naming_parent_goal ~w(
      README.md
      docs/AI-WORKFLOW.md
      docs/TASK-WRITING-GUIDE.md
      docs/api/README.md
      docs/api/get_agent_onboarding.md
      docs/api/get_tasks_id.md
      docs/api/patch_tasks_id.md
      docs/api/post_tasks.md
      docs/api/post_tasks_batch.md
    )

    defp one_line(text), do: String.replace(text, ~r/\s+/, " ")

    defp old_limits(text),
      do: for({pattern, _sample} <- @old_limit, one_line(text) =~ pattern, do: pattern.source)

    test "each pattern recognises the sentence it replaced" do
      for {pattern, sample} <- @old_limit do
        assert one_line(sample) =~ pattern
      end
    end

    test "no guide, API page or agent skill still says it is impossible" do
      paths =
        ["README.md"] ++
          Enum.flat_map(
            ~w(docs/*.md docs/api/*.md docs/multi-agent-instructions/**/*.md),
            &Path.wildcard/1
          )

      assert @docs_naming_parent_goal -- paths == []

      assert [] ==
               for(path <- paths, old = old_limits(File.read!(path)), old != [], do: {path, old})
    end

    test "every page that covers creating a task or its parent names parent_goal" do
      assert [] == Enum.reject(@docs_naming_parent_goal, &(File.read!(&1) =~ "`parent_goal`"))
    end

    test "the onboarding payload and the OpenAPI document no longer say it is impossible" do
      onboarding =
        Jason.encode!([
          KanbanWeb.API.Agent.SchemaDoc.schema(),
          KanbanWeb.API.Agent.EndpointDocs.endpoints()
        ])

      assert old_limits(onboarding) == []
      assert old_limits(File.read!("priv/openapi/stride-api.json")) == []
    end

    test "the PATCH doc refuses parent_goal and parent_id with a 422" do
      refused = section(@patch_doc, "### Fields this endpoint will not change")

      assert refused =~ "Naming any field below returns **422** and applies **nothing**"
      assert refused =~ ~r/^\| `identifier`, `parent_id`,.*\*\*cannot be reparented\*\*/m
      assert refused =~ ~r/^\| `parent_goal` \|.*It cannot move a task to another goal/m
    end
  end
end
