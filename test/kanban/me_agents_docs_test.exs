defmodule Kanban.MeAgentsDocsTest do
  @moduledoc """
  Keeps `docs/api/me_agents.md` and the OpenAPI contract
  (`priv/openapi/stride-api.json`) in agreement for `GET /api/me/agents`
  (W3173): the page's response example must validate strictly against the
  `MeAgentsResponse` schema, so a key the schema requires cannot be missing
  from the example and a key it does not declare cannot appear in it, and the
  page's `### agents` section must name every `MeAgent` key, and its
  `current_tasks` bullet every key of a `current_tasks` item.
  """
  use ExUnit.Case, async: true

  alias KanbanWeb.API.OpenApiSpec
  alias KanbanWeb.OpenApiSchemaValidator

  @doc_path Path.expand("../../docs/api/me_agents.md", __DIR__)

  setup_all do
    spec = OpenApiSpec.path() |> File.read!() |> Jason.decode!()
    %{spec: spec, doc: File.read!(@doc_path)}
  end

  test "the GET /api/me/agents response example validates against MeAgentsResponse",
       %{spec: spec, doc: doc} do
    example = doc |> response_example() |> Jason.decode!()

    assert [%{"current_tasks" => [_ | _]}] = example["data"]["agents"],
           "the example shows an agent holding a task"

    assert :ok ==
             OpenApiSchemaValidator.validate(
               example,
               %{"$ref" => "#/components/schemas/MeAgentsResponse"},
               spec,
               strict: true
             )
  end

  test "the agents section documents every MeAgent key", %{spec: spec, doc: doc} do
    named = doc |> agents_section() |> code_names()

    # Guards against a parse that finds nothing and passes.
    assert "current_tasks" in named

    keys = spec |> schema_keys("MeAgent") |> Enum.reject(&(&1 == "name"))
    assert Enum.reject(keys, &(&1 in named)) == []
  end

  test "the current_tasks bullet names every MeAgentHeldTask key", %{spec: spec, doc: doc} do
    [bullet] = Regex.run(~r/^- `current_tasks`.*?(?=^- `)/ms, agents_section(doc))
    named = code_names(bullet)

    assert spec |> schema_keys("MeAgentHeldTask") |> Enum.reject(&(&1 in named)) == []
  end

  defp schema_keys(spec, name),
    do: spec |> get_in(["components", "schemas", name, "properties"]) |> Map.keys()

  defp response_example(doc) do
    [_, after_heading] = String.split(doc, "## GET /api/me/agents\n", parts: 2)
    [_, json] = Regex.run(~r/```json\n(.*?)\n```/s, after_heading)
    json
  end

  defp agents_section(doc) do
    [_, section] = Regex.run(~r/^### agents\n(.*?)(?=^### )/ms, doc)
    section
  end

  # Every name the text sets in code type, such as `current_tasks`.
  defp code_names(text),
    do: ~r/`(\w+)`/ |> Regex.scan(text) |> Enum.map(fn [_, key] -> key end)
end
