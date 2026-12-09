defmodule Kanban.Mobile.KotlinContractTest do
  use ExUnit.Case, async: true

  alias Kanban.Mobile.ApiContract
  alias Kanban.Mobile.KotlinContract

  @root Path.expand("../../..", __DIR__)
  @refresh_hint "run MIX_ENV=test mix mobile.api and commit the result"

  describe "the committed document" do
    test "matches the contract" do
      assert committed() == KotlinContract.derive!(source()), @refresh_hint
    end

    test "names every operation the app calls and no other" do
      contract = Jason.decode!(source())
      derived = Jason.decode!(committed())

      app_operations =
        for {path, method, operation} <- operations(contract),
            Enum.any?(operation["tags"] || [], &(&1 in KotlinContract.app_tags())),
            do: {path, method, operation["operationId"]}

      assert length(app_operations) > 20
      assert derived |> operations() |> ids() |> Enum.sort() == Enum.sort(app_operations)
      assert length(operations(contract)) > length(app_operations)
    end

    test "keeps the operation every shared fixture is named for" do
      derived_ids =
        for {_path, _method, op} <- operations(Jason.decode!(committed())), do: op["operationId"]

      fixtures =
        @root
        |> Path.join("mobile/shared/fixtures/*.json")
        |> Path.wildcard()
        |> Enum.map(&Path.basename(&1, ".json"))

      assert fixtures != []
      assert fixtures -- derived_ids == []
    end

    test "keeps every component an operation reaches and leaves out the rest" do
      contract = Jason.decode!(source())
      derived = Jason.decode!(committed())

      assert schemas(derived)["MeResponse"] == schemas(contract)["MeResponse"]
      assert map_size(schemas(derived)) < map_size(schemas(contract))

      for {kind, entries} <- derived["components"], name <- Map.keys(entries) do
        assert Map.has_key?(contract["components"][kind], name), "#{kind}/#{name}"
      end

      assert derived["components"]["securitySchemes"] ==
               contract["components"]["securitySchemes"]
    end

    for {shape, name} <- [
          open_object: "additionalProperties: true objects",
          several_types: "type lists with several types besides null"
        ] do
      @shape shape

      test "has no #{name}, which the Kotlin generator cannot compile, though the contract has some" do
        contract = Jason.decode!(source())
        derived = Jason.decode!(committed())

        assert find(schemas(contract), &misread?(@shape, &1)) != []
        assert find(derived, &misread?(@shape, &1)) == []
      end
    end
  end

  describe "derive!/1" do
    test "keeps the key order and ends in a newline" do
      json =
        ~s({"paths": {}, "openapi": "3.1.0", "components": {"schemas": {}}, "info": {"b": 1, "a": 2}})

      derived = KotlinContract.derive!(json)

      assert String.ends_with?(derived, "}\n")

      assert derived
             |> Jason.decode!(objects: :ordered_objects)
             |> Map.get(:values)
             |> Enum.map(&elem(&1, 0)) == ["paths", "openapi", "components", "info"]

      assert derived =~ ~r/"b": 1,\s+"a": 2/
    end

    test "an operation without an app tag goes, and so does a path left with none" do
      paths = %{
        "/api/me" => %{
          "parameters" => [],
          "get" => operation("getMe", ["Mobile"]),
          "post" => operation("postMe", ["Tasks"])
        },
        "/oauth/token" => %{"post" => operation("oauthToken", ["OAuth"])},
        "/api/tasks" => %{"get" => operation("listTasks", ["Tasks"])},
        "/api/untagged" => %{"get" => "untagged" |> operation([]) |> Map.delete("tags")},
        "/api/unnamed" => %{"get" => %{"responses" => %{}}, "summary" => "No operationId"}
      }

      derived = derive(%{"paths" => paths, "components" => %{}})["paths"]

      assert Map.keys(derived) == ["/api/me", "/oauth/token"]
      assert Map.keys(derived["/api/me"]) == ["get", "parameters"]
    end

    test "only the components an app operation reaches stay, through every kind of reference" do
      components = %{
        "schemas" => %{
          "Body" => %{"type" => "object", "properties" => %{"inner" => ref("schemas/Inner")}},
          "Inner" => %{"type" => "array", "items" => ref("schemas/Leaf")},
          "Leaf" => %{"type" => "string"},
          "FromHeader" => %{"type" => "string"},
          "FromParameter" => %{"type" => "integer"},
          "Unused" => %{"type" => "object"},
          "OtherBody" => %{"type" => "object"}
        },
        "responses" => %{
          "Refused" => %{"headers" => %{"X-Why" => ref("headers/Why")}},
          "Unused" => %{"description" => "no"}
        },
        "headers" => %{"Why" => %{"schema" => ref("schemas/FromHeader")}},
        "parameters" => %{
          "Page" => %{"name" => "page", "schema" => ref("schemas/FromParameter")},
          "Unused" => %{"name" => "x"}
        },
        "securitySchemes" => %{"deviceAuth" => %{"type" => "http"}}
      }

      app =
        "getMe"
        |> operation(["Mobile"])
        |> Map.put("parameters", [ref("parameters/Page")])
        |> Map.put("responses", %{
          "200" => content(ref("schemas/Body")),
          "422" => ref("responses/Refused")
        })

      other =
        "listTasks"
        |> operation(["Tasks"])
        |> Map.put("responses", %{"200" => content(ref("schemas/OtherBody"))})

      derived =
        derive(%{
          "paths" => %{"/api/me" => %{"get" => app}, "/api/tasks" => %{"get" => other}},
          "components" => components
        })["components"]

      assert derived["schemas"] |> Map.keys() |> Enum.sort() ==
               ~w(Body FromHeader FromParameter Inner Leaf)

      assert Map.keys(derived["responses"]) == ["Refused"]
      assert Map.keys(derived["headers"]) == ["Why"]
      assert Map.keys(derived["parameters"]) == ["Page"]
      assert derived["securitySchemes"] == components["securitySchemes"]
    end

    test "a schema that refers to itself is read once" do
      schema = %{"type" => "object", "properties" => %{"parent" => ref("schemas/Body")}}

      assert derive_schemas(%{"Body" => schema})["Body"] == schema
    end

    test "additionalProperties true is removed, and a schema for it stays" do
      properties = %{
        "open" => %{"type" => "object", "additionalProperties" => true},
        "typed" => %{"type" => "object", "additionalProperties" => %{"type" => "string"}},
        "closed" => %{"type" => "object", "additionalProperties" => false}
      }

      body = %{"type" => "object", "additionalProperties" => true, "properties" => properties}
      derived = derive_schemas(%{"Body" => body})["Body"]

      assert Map.delete(derived, "properties") == %{"type" => "object"}
      assert derived["properties"]["open"] == %{"type" => "object"}
      assert derived["properties"]["typed"] == properties["typed"]
      assert derived["properties"]["closed"] == properties["closed"]
    end

    test "a schema with several types besides null accepts any value" do
      derived =
        derive_schemas(%{
          "Body" => %{
            "type" => "object",
            "properties" => %{
              "documentation" => %{
                "type" => ["string", "array", "object", "null"],
                "items" => %{"type" => "string"},
                "description" => "where to read more"
              },
              "name" => %{"type" => ["string", "null"]}
            }
          }
        })["Body"]

      assert derived["properties"]["documentation"] == %{"description" => "where to read more"}
      assert derived["properties"]["name"] == %{"type" => ["string", "null"]}
    end

    test "examples, defaults and enums are data and stay as they are" do
      schema = %{
        "type" => "object",
        "example" => %{"type" => ["string", "array"], "additionalProperties" => true},
        "default" => %{"additionalProperties" => true},
        "enum" => [%{"type" => ["string", "integer"]}]
      }

      assert derive_schemas(%{"Body" => schema})["Body"] == schema
    end
  end

  defp source, do: @root |> Path.join(ApiContract.source_path()) |> File.read!()
  defp committed, do: @root |> Path.join(KotlinContract.output_path()) |> File.read!()
  defp schemas(contract), do: contract["components"]["schemas"]

  defp operations(contract) do
    for {path, item} <- contract["paths"],
        {method, %{"operationId" => _} = operation} <- item,
        do: {path, method, operation}
  end

  defp ids(operations),
    do: for({path, method, op} <- operations, do: {path, method, op["operationId"]})

  defp misread?(:open_object, schema), do: schema["additionalProperties"] == true

  defp misread?(:several_types, %{"type" => types}) when is_list(types),
    do: length(types -- ["null"]) > 1

  defp misread?(:several_types, _schema), do: false

  # Every map below `value` (itself included) that `match?` accepts.
  defp find(value, match?) when is_map(value) do
    own = if match?.(value), do: [value], else: []
    own ++ (value |> Map.values() |> Enum.flat_map(&find(&1, match?)))
  end

  defp find(value, match?) when is_list(value), do: Enum.flat_map(value, &find(&1, match?))
  defp find(_value, _match?), do: []

  defp ref(pointer), do: %{"$ref" => "#/components/" <> pointer}

  defp content(schema),
    do: %{"description" => "OK", "content" => %{"application/json" => %{"schema" => schema}}}

  defp operation(id, tags),
    do: %{
      "operationId" => id,
      "tags" => tags,
      "responses" => %{"204" => %{"description" => "OK"}}
    }

  defp derive(contract),
    do: contract |> Jason.encode!() |> KotlinContract.derive!() |> Jason.decode!()

  # Derives a contract whose one app operation returns `Body`.
  defp derive_schemas(schemas) do
    app =
      "getMe"
      |> operation(["Mobile"])
      |> Map.put("responses", %{"200" => content(ref("schemas/Body"))})

    derive(%{"paths" => %{"/api/me" => %{"get" => app}}, "components" => %{"schemas" => schemas}})[
      "components"
    ]["schemas"]
  end
end
