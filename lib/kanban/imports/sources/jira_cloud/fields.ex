defmodule Kanban.Imports.Sources.JiraCloud.Fields do
  @moduledoc """
  Reads Jira's field catalogue (`GET /rest/api/3/field`) and priority list
  (`GET /rest/api/3/priority/search`) for the normaliser
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 8, 10.4 and 10.5).

  Story points live in a custom field whose id differs per site, so it is
  found by name: a number field named *Story Points* or *Story point
  estimate* (case and surrounding spaces ignored). A site can have both, and
  often only one carries values, so `story_points_fields/1` returns every
  candidate, *Story Points* first, and the normaliser takes the first one an
  issue fills.

  Everything here is pure: nothing fetches, raises on a malformed catalogue,
  or turns a value into an atom. Field ids are kept only when they have the
  shape Jira gives them.
  """

  @story_point_names ["story points", "story point estimate"]
  @sprint_schema "com.pyxis.greenhopper.jira:gh-sprint"
  @field_id ~r/\A(customfield_[0-9]{1,18}|[a-z][A-Za-z0-9_]{0,63})\z/
  @custom_field_id ~r/\Acustomfield_[0-9]{1,18}\z/
  @priority_id ~r/\A[0-9]{1,18}\z/

  @typedoc "A field's name and schema type, keyed by field id."
  @type index :: %{optional(String.t()) => %{name: String.t() | nil, type: String.t() | nil}}

  @doc """
  Returns the ids of the catalogue's story-point fields, *Story Points*
  before *Story point estimate*, each group in catalogue order.

      iex> Kanban.Imports.Sources.JiraCloud.Fields.story_points_fields([
      ...>   %{"id" => "customfield_2", "name" => "Story point estimate", "schema" => %{"type" => "number"}},
      ...>   %{"id" => "customfield_1", "name" => "Story Points", "schema" => %{"type" => "number"}}
      ...> ])
      ["customfield_1", "customfield_2"]
  """
  @spec story_points_fields(term()) :: [String.t()]
  def story_points_fields(catalogue) when is_list(catalogue) do
    Enum.flat_map(@story_point_names, fn name ->
      for %{"id" => id} = field <- catalogue,
          story_point_field?(field, name),
          do: id
    end)
  end

  def story_points_fields(_catalogue), do: []

  @doc """
  Returns the story-point field to propose to the importer (section 10.5),
  or `nil` when the catalogue has none.
  """
  @spec story_points_field(term()) :: String.t() | nil
  def story_points_field(catalogue), do: catalogue |> story_points_fields() |> List.first()

  @doc """
  Returns the id of the Jira Software sprint field, or `nil`.
  """
  @spec sprint_field(term()) :: String.t() | nil
  def sprint_field(catalogue) when is_list(catalogue) do
    Enum.find_value(catalogue, fn
      %{"id" => id, "schema" => %{"custom" => @sprint_schema}} when is_binary(id) ->
        if Regex.match?(@custom_field_id, id), do: id

      _field ->
        nil
    end)
  end

  def sprint_field(_catalogue), do: nil

  @doc """
  Returns each field's name and schema type, keyed by field id. Entries
  without a well-formed id are left out.
  """
  @spec index(term()) :: index()
  def index(catalogue) when is_list(catalogue) do
    for %{"id" => id} = field <- catalogue, field_id?(id), into: %{} do
      {id, %{name: string(field["name"]), type: schema_type(field["schema"])}}
    end
  end

  def index(_catalogue), do: %{}

  @doc """
  Returns each priority's rank, 1 for the first in the site's order, keyed
  by priority id. Pass the `values` list of the priority search response.

      iex> Kanban.Imports.Sources.JiraCloud.Fields.priority_ranks([
      ...>   %{"id" => "1", "name" => "Highest"},
      ...>   %{"id" => "2", "name" => "High"}
      ...> ])
      %{"1" => 1, "2" => 2}
  """
  @spec priority_ranks(term()) :: %{optional(String.t()) => pos_integer()}
  def priority_ranks(values) when is_list(values) do
    values
    |> Enum.filter(&match?(%{"id" => id} when is_binary(id), &1))
    |> Enum.map(& &1["id"])
    |> Enum.filter(&Regex.match?(@priority_id, &1))
    |> Enum.uniq()
    |> Enum.with_index(1)
    |> Map.new()
  end

  def priority_ranks(_values), do: %{}

  # -- helpers ----------------------------------------------------------------

  defp story_point_field?(
         %{"id" => id, "name" => name, "schema" => %{"type" => "number"}},
         wanted
       )
       when is_binary(id) and is_binary(name) do
    Regex.match?(@custom_field_id, id) and normalise_name(name) == wanted
  end

  defp story_point_field?(_field, _wanted), do: false

  defp normalise_name(name), do: name |> String.trim() |> String.downcase()

  defp field_id?(id) when is_binary(id), do: Regex.match?(@field_id, id)
  defp field_id?(_id), do: false

  defp schema_type(%{"type" => type}) when is_binary(type), do: type
  defp schema_type(_schema), do: nil

  defp string(value) when is_binary(value), do: value
  defp string(_value), do: nil
end
