defmodule Kanban.Mobile.KotlinContract do
  @moduledoc """
  Derives the OpenAPI document the Android app generates its Kotlin client from
  (W2826). `mix mobile.api` writes it to
  `mobile/android/core/network/openapi.json`, where core:network's
  `stride.android.openapi` convention plugin runs openapi-generator's `kotlin`
  generator (OkHttp and kotlinx.serialization) on it at build time.

  The contract itself stays strict, because the server's tests check responses
  against it. This copy only narrows and loosens what the Kotlin generator
  would otherwise turn into code that does not compile or does not decode.
  `derive!/1` makes four changes, and leaves everything else and the key order
  as they are:

    * **Only the app's operations stay**: those tagged `Mobile` or `OAuth`, as
      the iOS generator's filter keeps. A path with none of them goes. The
      generator writes a model for every schema in the document, and some of
      the others (MCP's messages, the task-completion request) do not compile
      as Kotlin.
    * **Only the components those operations reach stay**: schemas,
      parameters, responses and headers. Security schemes stay as they are.
    * **`additionalProperties: true` is removed.** The generator makes such a
      class extend `HashMap`, which does not compile with kotlinx.serialization,
      and the client ignores unknown keys anyway.
    * **A type list with several types besides `null`** loses its `type` and
      `items`, so any JSON value decodes. The generator maps such a schema to
      `JsonElement` through the plugin's `AnyType` mapping; left alone it
      writes an empty class that refuses a string or a list.

  Unknown enum values, unknown keys and the decisions `details` union are the
  plugin's job, through generator options, not this document's.
  """

  alias Jason.OrderedObject

  @output_path "mobile/android/core/network/openapi.json"
  @app_tags ~w(Mobile OAuth)
  @pruned_components ~w(schemas parameters responses headers)
  @methods ~w(get put post delete options head patch trace)
  # Values under these keys are data, not schemas.
  @data_keys ~w(const default enum example examples)

  @doc "The document core:network's build reads, relative to the project root."
  @spec output_path() :: String.t()
  def output_path, do: @output_path

  @doc "The operation tags the app's client is generated for."
  @spec app_tags() :: [String.t()]
  def app_tags, do: @app_tags

  @doc """
  Derives the document from the contract's JSON, in the contract's key order.
  """
  @spec derive!(String.t()) :: String.t()
  def derive!(json) when is_binary(json) do
    derived =
      json
      |> Jason.decode!(objects: :ordered_objects)
      |> update("paths", &app_paths/1)
      |> prune_components()
      |> loosen()

    Jason.encode!(derived, pretty: true) <> "\n"
  end

  defp app_paths(%OrderedObject{values: paths}) do
    kept =
      for {path, %OrderedObject{values: item}} <- paths,
          kept_item = Enum.filter(item, &kept_entry?/1),
          Enum.any?(kept_item, &operation?/1),
          do: {path, %OrderedObject{values: kept_item}}

    %OrderedObject{values: kept}
  end

  # Path-level entries that are not operations (parameters, summary) stay.
  defp kept_entry?({method, entry}) when method in @methods, do: app_operation?(entry)
  defp kept_entry?(_pair), do: true

  defp operation?({key, _entry}), do: key in @methods

  defp app_operation?(entry), do: entry["tags"] |> List.wrap() |> Enum.any?(&(&1 in @app_tags))

  defp prune_components(contract) do
    components = contract["components"] || %OrderedObject{values: []}
    reached = contract["paths"] |> refs() |> close(components, MapSet.new())

    update(contract, "components", fn %OrderedObject{values: kinds} ->
      %OrderedObject{values: Enum.map(kinds, &prune_kind(&1, reached))}
    end)
  end

  defp prune_kind({kind, %OrderedObject{values: entries}}, reached)
       when kind in @pruned_components do
    kept = for {name, value} <- entries, MapSet.member?(reached, {kind, name}), do: {name, value}
    {kind, %OrderedObject{values: kept}}
  end

  defp prune_kind(pair, _reached), do: pair

  defp close([], _components, seen), do: seen

  defp close([{kind, name} = ref | rest], components, seen) do
    if MapSet.member?(seen, ref) do
      close(rest, components, seen)
    else
      target = components[kind][name]
      close(refs(target) ++ rest, components, MapSet.put(seen, ref))
    end
  end

  defp refs(%OrderedObject{values: values}) do
    case List.keyfind(values, "$ref", 0) do
      {"$ref", "#/components/" <> pointer} ->
        [kind, name] = String.split(pointer, "/", parts: 2)
        [{kind, name}]

      _ ->
        Enum.flat_map(values, fn {_key, value} -> refs(value) end)
    end
  end

  defp refs(list) when is_list(list), do: Enum.flat_map(list, &refs/1)
  defp refs(_value), do: []

  defp loosen(%OrderedObject{values: values} = object) do
    loosened =
      values
      |> Enum.reject(&(&1 == {"additionalProperties", true}))
      |> Enum.map(&loosen_entry/1)
      |> any_value()

    %{object | values: loosened}
  end

  defp loosen(list) when is_list(list), do: Enum.map(list, &loosen/1)
  defp loosen(value), do: value

  defp loosen_entry({key, value}) when key in @data_keys, do: {key, value}
  defp loosen_entry({key, value}), do: {key, loosen(value)}

  defp any_value(values) do
    if several_types?(List.keyfind(values, "type", 0)),
      do: Enum.reject(values, fn {key, _value} -> key in ~w(type items) end),
      else: values
  end

  defp several_types?({"type", types}) when is_list(types), do: length(types -- ["null"]) > 1
  defp several_types?(_type), do: false

  defp update(%OrderedObject{values: values}, key, fun) do
    %OrderedObject{
      values: Enum.map(values, fn {k, v} -> {k, if(k == key, do: fun.(v), else: v)} end)
    }
  end
end
