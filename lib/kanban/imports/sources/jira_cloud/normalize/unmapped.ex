defmodule Kanban.Imports.Sources.JiraCloud.Normalize.Unmapped do
  @moduledoc """
  Builds `Kanban.Imports.Item`'s `fields` map: every issue field the
  standard mapping does not read, keyed by field id, with its catalogue name
  and type (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 8, 11, 12 and
  20). Custom field mapping reads it, and the unmapped data kept on the
  import link is written from it.

  Each value is kept as Jira sent it, with two things taken out first,
  because section 12 shows unmapped data on the task:

    * the text of anything Jira restricts. Any object with a `visibility`
      (a worklog entry visible only to a group or project role, like a
      restricted comment) loses its `comment` and `body`, and so does a
      service-desk internal note (`jsdPublic: false`). The rest of the entry,
      such as the time logged, is kept;
    * every `emailAddress`. Addresses are read only from the assignee,
      reporter and creator, which is all the people matching needs
      (section 15), so a user inside a custom field or a worklog keeps its
      account id and name but not its address.

  Another issue inside a value (a sub-task, a *Parent Link*, an epic, one an
  issue picker holds) keeps only its id and key. Jira puts its title there too,
  and it may be restricted, or left out of the import, while this one is not. An
  issue is an object with an issue key, or with a `summary` in its `fields`.

  `issuerestriction`, who a *Restrict to* issue is limited to, is not kept:
  `Kanban.Imports.Item`'s `restricted?` says all the import needs.

  Nesting deeper than 64 levels is cut off and replaced with `nil`, so a
  hostile document cannot make the walk arbitrarily deep.
  """

  alias Kanban.Imports.Sources.JiraCloud

  @mapped_fields ~w(summary description issuetype status resolution priority
    labels components fixVersions assignee reporter creator parent security
    created updated resolutiondate duedate issuelinks comment attachment
    timeoriginalestimate project)
  @dropped_fields ~w(watches votes lastViewed aggregateprogress
    aggregatetimeestimate aggregatetimeoriginalestimate aggregatetimespent
    progress workratio issuerestriction)
  @restricted_text ~w(comment body)
  @max_depth 64

  @typedoc "A field's catalogue name and type, keyed by field id."
  @type index :: %{optional(String.t()) => %{name: String.t() | nil, type: String.t() | nil}}

  @doc """
  Returns the issue's unmapped, non-empty fields as
  `%{id => %{name, type, value}}`. A field missing from `index` gets a `nil`
  name and type.

      iex> Kanban.Imports.Sources.JiraCloud.Normalize.Unmapped.fields(
      ...>   %{"summary" => "Mapped", "customfield_1" => 3, "customfield_2" => nil},
      ...>   %{"customfield_1" => %{name: "Size", type: "number"}}
      ...> )
      %{"customfield_1" => %{name: "Size", type: "number", value: 3}}
  """
  @spec fields(map(), index()) :: %{optional(String.t()) => map()}
  def fields(fields, index) when is_map(fields) and is_map(index) do
    for {id, value} <- fields, unmapped?(id, value), into: %{} do
      meta = Map.get(index, id, %{name: nil, type: nil})
      {id, Map.put(meta, :value, scrub(value, 0))}
    end
  end

  defp unmapped?(id, value) when is_binary(id) do
    id not in @mapped_fields and id not in @dropped_fields and present?(value)
  end

  defp unmapped?(_id, _value), do: false

  defp present?(nil), do: false
  defp present?([]), do: false
  defp present?(value) when is_map(value), do: map_size(value) > 0
  defp present?(_value), do: true

  # -- scrubbing --------------------------------------------------------------

  defp scrub(_value, depth) when depth > @max_depth, do: nil

  defp scrub(%{} = map, depth) do
    map
    |> own()
    |> Map.delete("emailAddress")
    |> drop_restricted_text()
    |> Map.new(fn {key, value} -> {key, scrub(value, depth + 1)} end)
  end

  defp scrub(list, depth) when is_list(list), do: Enum.map(list, &scrub(&1, depth + 1))
  defp scrub(value, _depth), do: value

  # Of another issue, only which one it is.
  defp own(map), do: if(issue?(map), do: Map.take(map, ["id", "key"]), else: map)

  defp issue?(%{"fields" => %{"summary" => _title}}), do: true
  defp issue?(%{"key" => key}), do: JiraCloud.issue_key?(key)
  defp issue?(_map), do: false

  defp drop_restricted_text(%{"visibility" => %{}} = map), do: Map.drop(map, @restricted_text)
  defp drop_restricted_text(%{"jsdPublic" => false} = map), do: Map.drop(map, @restricted_text)
  defp drop_restricted_text(map), do: map
end
